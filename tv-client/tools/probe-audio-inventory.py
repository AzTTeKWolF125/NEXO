"""Bounded authorized-provider codec inventory. Config only from stdin.
No media is saved or played, FFmpeg -t 0 reads headers; at most one probe at once.
Raw URLs/FFmpeg diagnostics remain in memory and are never exported.
"""
import datetime
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import urllib.parse
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("media_probe_helpers", Path(__file__).with_name("probe-media.py"))
helpers = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helpers)

def main():
    report = {"environment": "PC FFmpeg metadata-only inventory", "dateUTC": datetime.datetime.now(datetime.timezone.utc).isoformat(),
              "physicalTVTested": False, "decodedOrPlayed": False, "concurrentMediaProbes": 1,
              "categoryBudget": 7, "samplesPerCategoryBudget": 2, "samples": [], "credentialsExported": False}
    try:
        config = json.loads(sys.stdin.read(16384))
        base = str(config.get("server", "")).rstrip("/")
        user, password = str(config.get("username", "")), str(config.get("password", ""))
        url = urllib.parse.urlsplit(base)
        if url.scheme not in ("http", "https") or not url.hostname or url.username or url.password or not user or not password:
            raise ValueError()
        ffmpeg = helpers.find_ffmpeg(config)
        def api(action="", **params):
            query = {"username": user, "password": password}
            if action: query["action"] = action
            query.update(params)
            with urllib.request.urlopen(base + "/player_api.php?" + urllib.parse.urlencode(query), timeout=8) as response:
                data = response.read(4000001)
            if len(data) > 4000000: raise ValueError()
            return json.loads(data)
        def label(value):
            return str(value or "").replace(user, "[redacted]").replace(password, "[redacted]")[:80]
        account = api().get("user_info", {})
        if str(account.get("auth")) != "1" or str(account.get("status", "")).lower() != "active":
            report["result"] = "authorization_rejected"
        else:
            categories = api("get_live_categories")
            if not isinstance(categories, list): raise ValueError()
            report["categoryCount"] = len(categories)
            aac = 0
            for category in categories[:7]:
                category_id = str(category.get("category_id", ""))
                if not re.fullmatch(r"[\w-]{1,96}", category_id): continue
                records = api("get_live_streams", category_id=category_id)
                if not isinstance(records, list): continue
                for item in records[:2]:
                    stream_id = str(item.get("stream_id", ""))
                    if not re.fullmatch(r"[\w-]{1,96}", stream_id): continue
                    source = base + "/live/" + "/".join(urllib.parse.quote(v, safe="") for v in (user, password, stream_id)) + ".ts"
                    args = [ffmpeg, "-hide_banner", "-nostdin", "-nostats", "-loglevel", "info", "-rw_timeout", "6000000", "-analyzeduration", "1000000",
                            "-probesize", "500000", "-i", source, "-map", "0:a:0?", "-vn", "-c:a", "copy", "-t", "0", "-f", "null", os.devnull]
                    started, diagnostics, timed_out = time.monotonic(), "", False
                    try:
                        done = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=8, check=False)
                        diagnostics = helpers.safe_text(done.stderr)
                    except subprocess.TimeoutExpired as failure:
                        timed_out, diagnostics = True, helpers.safe_text(failure.stderr)
                    media = helpers.parse_media(diagnostics)
                    media.update(categoryId=category_id, categoryLabel=label(category.get("category_name")), streamId=stream_id, channelLabel=label(item.get("name")),
                                 processElapsedMs=round((time.monotonic() - started) * 1000), timedOut=timed_out, metadataOnly=True)
                    media["aacReported"] = any(s.get("type") == "audio" and s.get("codec") == "aac" for s in media.get("streams", []))
                    report["samples"].append(media)
                    if media["aacReported"]: aac += 1
                    if aac >= 2: break
                if aac >= 2: break
            report["aacCandidatesFound"] = aac
            report["result"] = "bounded_inventory_completed"
    except Exception:
        report["result"] = "bounded_inventory_stopped_safe_error"
    output = ROOT / "artifacts" / "provider-audio-inventory.json"
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(json.dumps(report, ensure_ascii=False))
    return 0 if report["result"] == "bounded_inventory_completed" else 1

if __name__ == "__main__":
    raise SystemExit(main())

