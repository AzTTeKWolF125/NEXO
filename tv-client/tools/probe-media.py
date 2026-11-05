"""Read authorized test-account config from stdin; export only media facts.

Usage: pipe JSON {"server":...,"username":...,"password":...,"ffmpeg":...}
to this script. Credentials stay in memory. The child ffmpeg process receives a
URL argument (visible to local process administrators), never a shell command.
No raw stderr, URLs, titles, credentials or provider response bodies are saved.
This PC decoder probe does not qualify webOS/Tizen playback or XUI Kill behavior.
"""
from __future__ import annotations

import datetime
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "artifacts" / "media-provider-results.json"
MAX_RESPONSE_BYTES = 4_000_000
SAFE_CODEC = re.compile(r"^[A-Za-z0-9_]{1,32}$")
SAFE_LANGUAGE = re.compile(r"^[A-Za-z0-9_-]{1,16}$")
PROFILES = {"baseline", "constrained baseline", "main", "high", "high 10", "high 4:2:2",
            "high 4:4:4 predictive", "main 10", "simple", "advanced simple", "lc", "he-aac", "he-aacv2"}


class ProbeFailure(Exception):
    def __init__(self, code: str):
        self.code = code


def find_ffmpeg(config: dict) -> str:
    candidates = [config.get("ffmpeg"), shutil.which("ffmpeg")]
    local = os.environ.get("LOCALAPPDATA")
    if local:
        candidates.append(str(Path(local) / "Programs/aTube Catcher/resources/ffmpeg/win-x64/ffmpeg.exe"))
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise ProbeFailure("ffmpeg_unavailable")


def safe_text(raw: bytes | str | None) -> str:
    if isinstance(raw, bytes):
        return raw.decode("utf-8", errors="replace")
    return raw or ""


def parse_media(stderr: str) -> dict:
    # Output codecs are the null muxer's decoded formats, not the input codecs.
    source = stderr.split("Output #", 1)[0].split("Stream mapping:", 1)[0]
    streams = []
    pattern = re.compile(r"Stream #\d+:(\d+)(?:\[[^\]]*\])?(?:\(([^)]+)\))?:\s*(Video|Audio|Subtitle):\s*([A-Za-z0-9_]+)(.*)")
    for match in pattern.finditer(source):
        index, language, kind, codec, detail = match.groups()
        item = {"inputStreamIndex": int(index), "type": kind.lower(),
                "codec": codec.lower() if SAFE_CODEC.fullmatch(codec) else "unknown"}
        if language and SAFE_LANGUAGE.fullmatch(language):
            item["language"] = language.lower()
        profile = re.match(r"\s*\(([^)]+)\)", detail)
        if profile and profile[1].lower() in PROFILES:
            item["profile"] = profile[1]
        if kind == "Video":
            dimensions = re.search(r"\b(\d{2,5})x(\d{2,5})\b", detail)
            if dimensions:
                width, height = map(int, dimensions.groups())
                if width <= 16384 and height <= 16384:
                    item.update(width=width, height=height)
            fps = re.search(r"\b(\d+(?:\.\d+)?)\s*fps\b", detail)
            if fps and float(fps[1]) <= 240:
                item["frameRate"] = float(fps[1])
        if kind == "Audio":
            rate = re.search(r"\b(\d{4,6}) Hz\b", detail)
            if rate:
                item["sampleRateHz"] = int(rate[1])
            channels = re.search(r"\b(mono|stereo|5\.1|7\.1|\d{1,2} channels)\b", detail)
            if channels:
                item["channelLayout"] = channels[1]
        streams.append(item)
    container = re.search(r"Input #\d+, ([a-zA-Z0-9_,]+), from", source)
    result = {"streams": streams, "subtitleEnumerationComplete": False,
              "streamIndexesAreTVTrackIDs": False}
    if container:
        result["demuxer"] = container[1]
    return result


def error_code(stderr: str, timed_out: bool, returncode: int | None) -> str | None:
    if re.search(r"(?:HTTP error |Server returned |HTTP/[0-9.]+ )(?:401|403)\b|401 Unauthorized|403 Forbidden", stderr, re.I):
        return "http_authorization_rejected"
    if timed_out:
        return "process_timeout"
    if returncode == 0:
        return None
    if re.search(r"(?:HTTP error |Server returned |HTTP/[0-9.]+ )404\b|404 Not Found", stderr, re.I):
        return "http_not_found"
    if re.search(r"Connection refused|Connection timed out|Network is unreachable|I/O error", stderr, re.I):
        return "network_or_transport_error"
    if re.search(r"Decoder .*not found|Unknown decoder|Error while decoding|Error decoding|Invalid data found", stderr, re.I):
        return "decode_or_format_error"
    return "process_failed"


def ffmpeg_diagnostics(stderr: str) -> list[str]:
    patterns = {
        "hls_extension_restriction": r"allowed_extensions|allowed_segment_extensions|extension_picky|extension.*(?:blocked|not.*allowed|mismatch)",
        "hls_segment_load_failed": r"Error when loading first segment|Failed to open segment|Unable to open.*segment",
        "protocol_whitelist_restriction": r"Protocol.*not on whitelist|protocol_whitelist|Protocol not found",
        "tls_certificate_error": r"certificate.*(?:failed|invalid)|unable to get local issuer",
        "invalid_input_data": r"Invalid data found when processing input",
        "http_404": r"HTTP error 404|Server returned 404",
        "http_401_403": r"HTTP error (?:401|403)|Server returned (?:401|403)",
    }
    return [code for code, pattern in patterns.items() if re.search(pattern, stderr, re.I)]


def hls_http_diagnostic(url: str) -> dict:
    def read_prefix(target: str, limit: int):
        request = urllib.request.Request(target, headers={"Range": f"bytes=0-{limit - 1}"})
        with urllib.request.urlopen(request, timeout=8) as response:
            return response.status, response.headers.get_content_type(), response.geturl(), response.read(limit)
    result = {"probe": "bounded HTTP prefixes only; no segment URL or token exported"}
    try:
        status, content_type, final_url, data = read_prefix(url, 16384)
        manifest = data.decode("utf-8-sig", errors="replace")
        known_types = {"application/x-mpegurl", "application/vnd.apple.mpegurl", "video/mp2t", "application/octet-stream", "text/plain", "text/html"}
        result.update(manifestHttpStatus=status, manifestContentType=content_type if content_type in known_types else "other",
                      manifestRedirected=final_url != url, validExtm3uHeader=manifest.startswith("#EXTM3U"),
                      manifestPrefixBytes=len(data), tags=sorted(set(re.findall(r"(?m)^#([A-Z0-9-]+)", manifest))))
        if not manifest.startswith("#EXTM3U"):
            return result
        lines = [line.strip() for line in manifest.splitlines() if line.strip() and not line.startswith("#")]
        result["resourceLinesInPrefix"] = len(lines)
        if not lines:
            return result
        resource = urllib.parse.urljoin(final_url, lines[0])
        extension = Path(urllib.parse.urlsplit(resource).path).suffix.lower().lstrip(".")
        result["firstResourcePathExtension"] = extension if re.fullmatch(r"[a-z0-9]{1,8}", extension) else "none_or_nonstandard"
        status, content_type, resource_final, payload = read_prefix(resource, 65536)
        result.update(firstResourceHttpStatus=status, firstResourceContentType=content_type if content_type in known_types else "other",
                      firstResourceRedirected=resource_final != resource, firstResourcePrefixBytes=len(payload),
                      firstResourceMpegTsSync=any(payload[offset:offset+1] == b"G" and payload[offset+188:offset+189] == b"G" for offset in range(min(188, max(0, len(payload)-188)))),
                      firstResourceLooksHtml=payload.lstrip().lower().startswith((b"<!doctype html", b"<html")),
                      firstResourceLooksNestedManifest=payload.startswith(b"#EXTM3U"))
    except urllib.error.HTTPError as failure:
        result.update(result="http_error", httpStatus=failure.code)
    except (urllib.error.URLError, TimeoutError, OSError):
        result["result"] = "network_or_transport_error"
    except Exception:
        result["result"] = "diagnostic_internal_error"
    return result


def media_probe(executable: str, url: str, sample_kind: str, extension: str, hls_extension_diagnostic: bool = False) -> dict:
    args = [executable, "-hide_banner", "-nostdin", "-nostats", "-loglevel", "info",
            "-rw_timeout", "8000000", "-analyzeduration", "2000000", "-probesize", "1000000",
            *(["-allowed_extensions", "ALL", "-allowed_segment_extensions", "ALL", "-extension_picky", "0"] if hls_extension_diagnostic else []),
            "-i", url, "-map", "0:v:0?", "-map", "0:a:0?", "-t", "5", "-f", "null", os.devnull]
    started = time.monotonic()
    timed_out, returncode, stderr = False, None, ""
    try:
        completed = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, timeout=18, check=False)
        returncode, stderr = completed.returncode, safe_text(completed.stderr)
    except subprocess.TimeoutExpired as failure:
        timed_out, stderr = True, safe_text(failure.stderr)
    except OSError:
        return {"sample": sample_kind, "requestedExtension": extension, "result": "process_unavailable",
                "physicalTVTested": False}
    result = parse_media(stderr)
    result.update(sample=sample_kind, requestedExtension=extension,
                  processElapsedMs=round((time.monotonic() - started) * 1000),
                  requestedMediaSeconds=5, physicalTVTested=False,
                  decoder="PC ffmpeg software; not a TV decoder", decodedTracks="first video and first audio only")
    progress = re.findall(r"\btime=(\d+):(\d+):(\d+(?:\.\d+)?)", stderr)
    if progress:
        hours, minutes, seconds = progress[-1]
        result["reportedOutputMediaSeconds"] = round(int(hours) * 3600 + int(minutes) * 60 + float(seconds), 3)
    frames = re.findall(r"\bframe=\s*(\d+)", stderr)
    if frames:
        result["reportedOutputFrames"] = int(frames[-1])
    failure = error_code(stderr, timed_out, returncode)
    result["result"] = "decoded_sample" if failure is None else failure
    result["decodeSamplePassed"] = failure is None and bool(result["streams"])
    result["diagnosticFlags"] = ffmpeg_diagnostics(stderr)
    if hls_extension_diagnostic:
        result["diagnosticOnlyRelaxedHlsExtensionChecks"] = True
    # stderr is intentionally discarded, including URLs printed by HLS demuxers.
    return result


def main() -> int:
    output = OUTPUT
    report = {"dateUTC": datetime.datetime.now(datetime.timezone.utc).isoformat(),
              "environment": "PC ffmpeg / authorized provider samples", "physicalTVTested": False,
              "xuiAdministrativeKillTested": False, "concurrentMediaProbes": 1,
              "automaticReconnect": False, "samples": [], "catalogChecks": [],
              "limitations": ["Short PC samples do not demonstrate LG/Samsung decoder support or prolonged stability.",
                              "Input stream indexes are not TV audio/subtitle identifiers.",
                              "Subtitle absence in this short probe does not prove a source has no subtitles.",
                              "URLs exist in child process arguments, visible locally to process administrators; they are never exported."]}
    try:
        config = json.loads(sys.stdin.read(65536))
        only_hls = config.get("diagnostic") == "hls"
        if only_hls:
            output = ROOT / "artifacts" / "media-hls-diagnostic.json"
        executable = find_ffmpeg(config)
        server = str(config.get("server", "")).rstrip("/")
        username, password = str(config.get("username", "")), str(config.get("password", ""))
        parsed = urllib.parse.urlsplit(server)
        if parsed.scheme not in ("http", "https") or not parsed.hostname or parsed.username or parsed.password or not username or not password:
            raise ProbeFailure("invalid_stdin_config")
        version = subprocess.run([executable, "-version"], capture_output=True, timeout=5, check=False)
        first_line = safe_text(version.stdout).splitlines()[0]
        match = re.match(r"ffmpeg version ([A-Za-z0-9_.+\-]+)", first_line)
        report["ffmpegVersion"] = match[1] if match else "unknown"
        def api(action: str = "", **parameters):
            query = {"username": username, "password": password}
            if action:
                query["action"] = action
            query.update(parameters)
            request = urllib.request.Request(server + "/player_api.php?" + urllib.parse.urlencode(query),
                                             headers={"Accept": "application/json"})
            try:
                with urllib.request.urlopen(request, timeout=10) as response:
                    body = response.read(MAX_RESPONSE_BYTES + 1)
            except urllib.error.HTTPError as failure:
                raise ProbeFailure("api_authorization_rejected" if failure.code in (401, 403) else "api_http_error") from None
            except (urllib.error.URLError, TimeoutError, OSError):
                raise ProbeFailure("api_network_error") from None
            if len(body) > MAX_RESPONSE_BYTES:
                raise ProbeFailure("api_response_limit")
            try:
                return json.loads(body)
            except (ValueError, UnicodeError):
                raise ProbeFailure("api_invalid_response") from None

        account = api().get("user_info", {})
        if str(account.get("auth")) != "1" or str(account.get("status", "")).lower() != "active":
            raise ProbeFailure("api_authorization_rejected")
        formats = [value for value in account.get("allowed_output_formats", []) if value in ("m3u8", "ts", "rtmp")]
        report["advertisedLiveFormats"] = formats
        selected = {}
        for kind in (("live",) if only_hls else ("live", "vod", "series")):
            categories = api("get_" + kind + "_categories")
            if not isinstance(categories, list) or not categories:
                report["catalogChecks"].append({"kind": kind, "result": "no_categories"})
                continue
            category_id = categories[0].get("category_id")
            action = "get_series" if kind == "series" else "get_" + kind + "_streams"
            records = api(action, category_id=str(category_id))
            if not isinstance(records, list) or not records:
                report["catalogChecks"].append({"kind": kind, "result": "first_category_empty"})
                continue
            item = records[0]
            selected[kind] = item
            report["catalogChecks"].append({"kind": kind, "result": "sample_selected", "scope": "first category only"})

        def source_url(kind: str, item: dict, extension: str) -> str:
            identifier = str(item.get("stream_id") or item.get("id") or "")
            if not re.fullmatch(r"[A-Za-z0-9_-]+", identifier):
                raise ProbeFailure("invalid_stream_identifier")
            components = [username, password, identifier]
            return server + "/" + kind + "/" + "/".join(urllib.parse.quote(value, safe="") for value in components) + "." + extension

        if "live" in selected:
            for extension in (("m3u8",) if only_hls else ("m3u8", "ts")):
                if extension not in formats:
                    report["samples"].append({"sample": "live_" + extension, "result": "not_advertised_not_requested"})
                    continue
                url = source_url("live", selected["live"], extension)
                result = media_probe(executable, url, "live_" + extension, extension)
                report["samples"].append(result)
                if result["result"] == "http_authorization_rejected":
                    raise ProbeFailure("media_authorization_rejected_stopped")
                if only_hls:
                    report["hlsHttpDiagnostic"] = hls_http_diagnostic(url)
                    if "hls_extension_restriction" in result.get("diagnosticFlags", []):
                        report["samples"].append(media_probe(executable, url, "hls_explicit_extension_diagnostic", extension, True))
                        report["diagnosticReopen"] = "Explicit investigation after default FFmpeg extension rejection; not app automatic recovery."
        if "vod" in selected:
            extension = str(selected["vod"].get("container_extension") or "mp4").lower()
            if not re.fullmatch(r"[a-z0-9]{1,8}", extension):
                raise ProbeFailure("invalid_container_extension")
            result = media_probe(executable, source_url("movie", selected["vod"], extension), "vod", extension)
            report["samples"].append(result)
        if "series" in selected:
            info = api("get_series_info", series_id=str(selected["series"].get("series_id", "")))
            episodes = info.get("episodes", {}) if isinstance(info, dict) else {}
            report["seriesMetadata"] = {"result": "episode_groups_present" if isinstance(episodes, dict) and episodes else "no_episode_groups",
                                        "decodeTested": False, "seasonsCount": len(episodes) if isinstance(episodes, dict) else 0}
        report["result"] = "completed"
    except ProbeFailure as failure:
        report["result"] = "stopped"
        report["error"] = failure.code
    except Exception:
        # Even exception messages can contain credentials/URLs: never serialize.
        report["result"] = "stopped"
        report["error"] = "probe_internal_error"
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(json.dumps(report, ensure_ascii=False))
    return 0 if report["result"] == "completed" else 1


if __name__ == "__main__":
    raise SystemExit(main())
