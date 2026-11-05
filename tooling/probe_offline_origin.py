"""One bounded provider transfer; credentials only from the process environment.

No video file is written, no concurrent requests, retry, range or speed bypass.
The report never includes URLs, credentials, raw headers or exception messages.
"""
from __future__ import annotations

import datetime as dt
import json
import os
from pathlib import Path
import re
import socket
import time
import urllib.error
import urllib.parse
import urllib.request


class ProbeFailure(Exception):
    pass


_PUBLIC_HEADERS = {"Accept": "*/*", "Accept-Encoding": "identity",
                   "User-Agent": "NEXO", "Connection": "close"}


class BoundedRedirect(urllib.request.HTTPRedirectHandler):
    def __init__(self):
        super().__init__()
        self.count = 0

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        target = urllib.parse.urlsplit(newurl)
        if self.count >= 3 or target.scheme not in ("http", "https") or target.username or target.password:
            raise ProbeFailure("redirect_chain_limit_or_unsafe_scheme")
        self.count += 1
        # A new request: never forward Authorization, Cookie or caller headers
        # across hosts. Location/token stays only in memory.
        return urllib.request.Request(newurl, headers=_PUBLIC_HEADERS, method="GET")


def neutral(value):
    return re.sub(r"https?://\S+", "[URL REDACTED]", str(value or ""))[:200]


class Probe:
    def __init__(self):
        self.base = os.environ.get("NEXO_OFFLINE_ORIGIN_BASE", "").rstrip("/")
        self.user = os.environ.get("NEXO_OFFLINE_ORIGIN_USER", "")
        self.password = os.environ.get("NEXO_OFFLINE_ORIGIN_PASSWORD", "")
        parsed = urllib.parse.urlsplit(self.base)
        if (parsed.scheme not in ("http", "https") or not parsed.hostname or
                parsed.username or parsed.password or parsed.query or parsed.fragment or
                not self.user or not self.password):
            raise ProbeFailure("configuration_required")
        self.redirect = BoundedRedirect()
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), self.redirect)
        self.api_requests = 0
        self.stream_requests = 0
        self.report = {"schema": 1, "startedUtc": dt.datetime.now(dt.timezone.utc).isoformat(),
                       "scope": "one internal-origin client transfer, without file writes",
                       "streamByteLimit": 256 * 1024 * 1024, "streamTimeLimitSeconds": 180,
                       "credentialsPersisted": False, "videoFileWritten": False,
                       "redirectLimit": 3, "retries": 0,
                       "limitations": [
                           "No file sink: isolates origin/network read throughput from app/device storage.",
                           "This internal source does not establish the external provider's behavior.",
                           "Server active_cons is the account's reported count, not a local TCP census."]}

    def open(self, url, timeout=8):
        request = urllib.request.Request(url, headers=_PUBLIC_HEADERS)
        try:
            return self.opener.open(request, timeout=timeout)
        except urllib.error.HTTPError as error:
            status = error.code
            error.close()
            raise ProbeFailure(f"http_{status}") from None
        except ProbeFailure:
            raise
        except (urllib.error.URLError, OSError):
            raise ProbeFailure("network_unavailable") from None

    def api(self, action=None, **parameters):
        query = {"username": self.user, "password": self.password}
        if action:
            query["action"] = action
        query.update(parameters)
        self.api_requests += 1
        with self.open(self.base + "/player_api.php?" + urllib.parse.urlencode(query)) as response:
            data = response.read(4 * 1024 * 1024 + 1)
            if len(data) > 4 * 1024 * 1024:
                raise ProbeFailure("metadata_size_limit")
        try:
            return json.loads(data)
        except (ValueError, UnicodeError):
            raise ProbeFailure("metadata_not_json") from None

    def account(self):
        result = self.api()
        info = result.get("user_info", {}) if isinstance(result, dict) else {}
        return {"authActive": str(info.get("auth")) == "1" and
                str(info.get("status", "")).lower() == "active",
                "activeConnections": self.number(info.get("active_cons")),
                "maxConnections": self.number(info.get("max_connections"))}

    @staticmethod
    def number(value):
        try:
            return int(value)
        except (TypeError, ValueError):
            return None

    @staticmethod
    def duration(episode):
        info = episode.get("info") or {}
        if not isinstance(info, dict):
            return None
        seconds = Probe.number(info.get("duration_secs"))
        if seconds and seconds > 0:
            return seconds
        pieces = str(info.get("duration", "")).split(":")
        if len(pieces) in (2, 3) and all(part.isdigit() for part in pieces):
            total = 0
            for part in pieces:
                total = total * 60 + int(part)
            return total or None
        return None

    def choose_episode(self):
        known_id = os.environ.get("NEXO_OFFLINE_ORIGIN_EPISODE_ID", "")
        if known_id:
            extension = os.environ.get("NEXO_OFFLINE_ORIGIN_EPISODE_EXTENSION", "mp4")
            if not known_id.isdigit() or extension not in {"mp4", "mkv", "m4v", "avi", "webm", "ts"}:
                raise ProbeFailure("invalid_known_content")
            self.report["content"] = {"type": "episode", "id": known_id,
                                      "extension": extension, "reusesPriorMetadata": True}
            return self.stream_url(known_id, extension)
        categories = self.api("get_series_categories")
        if not isinstance(categories, list) or not categories:
            raise ProbeFailure("no_series_categories")
        valid = [row for row in categories if isinstance(row, dict) and
                 str(row.get("category_id", "")).isdigit()]
        if not valid:
            raise ProbeFailure("no_accessible_category")
        category = next((row for row in valid if re.search(
            "anime|animac|infantil", str(row.get("category_name", "")), re.I)), valid[0])
        series = self.api("get_series", category_id=category["category_id"])
        if not isinstance(series, list):
            raise ProbeFailure("series_catalog_not_list")
        selected = next((row for row in series if isinstance(row, dict) and
                         str(row.get("series_id", "")).isdigit()), None)
        if selected is None:
            raise ProbeFailure("category_has_no_accessible_series")
        info = self.api("get_series_info", series_id=selected["series_id"])
        episodes = info.get("episodes", {}) if isinstance(info, dict) else {}
        if not isinstance(episodes, dict):
            raise ProbeFailure("episodes_not_grouped")
        options = []
        for season, rows in episodes.items():
            if not isinstance(rows, list) or str(season) == "0":
                continue
            for episode in rows:
                if not isinstance(episode, dict) or not str(episode.get("id", "")).isdigit():
                    continue
                extension = str(episode.get("container_extension", "")).lower()
                if extension not in {"mp4", "mkv", "m4v", "avi", "webm", "ts"}:
                    continue
                duration = self.duration(episode)
                priority = 0 if duration and 600 <= duration <= 1800 else 1 if duration and duration >= 600 else 2
                options.append((priority, duration or 1_000_000, str(episode["id"]),
                                str(season), episode, extension))
        if not options:
            raise ProbeFailure("no_accessible_direct_episode")
        _, _, content_id, season, episode, extension = min(options, key=lambda row: row[:3])
        self.report["content"] = {"type": "episode", "seriesTitle": neutral(selected.get("name")),
                                  "title": neutral(episode.get("title")),
                                  "id": content_id, "season": season,
                                  "durationSeconds": self.duration(episode), "extension": extension}
        return self.stream_url(content_id, extension)

    def stream_url(self, content_id, extension):
        return (self.base + "/series/" + urllib.parse.quote(self.user, safe="") + "/" +
                urllib.parse.quote(self.password, safe="") + "/" + content_id + "." + extension)

    def transfer(self, url):
        requested = time.monotonic()
        self.stream_requests += 1
        with self.open(url) as response:
            declared = self.number(response.headers.get("Content-Length"))
            mime = response.headers.get("Content-Type", "").lower()
            if any(word in mime for word in ("html", "json", "mpegurl", "dash+xml")):
                raise ProbeFailure("not_direct_media")
            started = time.monotonic()
            transfer = {"headersElapsedMs": (started - requested) * 1000,
                        "headersUtc": dt.datetime.now(dt.timezone.utc).isoformat(),
                        "source": "[URL REDACTED]",
                        "declaredBytes": declared, "receivedBytes": 0, "intervals": [],
                        "byteIntervals32MiB": [],
                        "timeIntervals10Seconds": [],
                        "bytesPerReadLimit": 256 * 1024, "complete": False}
            self.report["transfer"] = transfer
            deadline = started + 180
            received = 0
            previous_bytes = 0
            previous_time = started
            intervals = transfer["intervals"]
            byte_intervals = transfer["byteIntervals32MiB"]
            previous_byte_time = started
            previous_byte_count = 0
            previous_sample_time = started
            previous_sample_bytes = 0
            while received < self.report["streamByteLimit"]:
                now = time.monotonic()
                if now >= deadline:
                    transfer["stopReason"] = "time_limit"
                    break
                # Bound the last blocking read to the remaining time budget.
                raw = getattr(getattr(response, "fp", None), "raw", None)
                stream_socket = getattr(raw, "_sock", None)
                if stream_socket is not None:
                    stream_socket.settimeout(min(5, deadline - now))
                try:
                    data = response.read1(min(256 * 1024, self.report["streamByteLimit"] - received))
                except (socket.timeout, TimeoutError):
                    transfer["stopReason"] = "time_limit" if time.monotonic() >= deadline - .01 else "read_timeout"
                    break
                if not data:
                    transfer["complete"] = declared is None or declared == received
                    transfer["stopReason"] = "eof" if transfer["complete"] else "truncated_eof"
                    break
                if received == 0:
                    prefix = data[:512].lstrip().lower()
                    if prefix.startswith((b"<html", b"<!doctype", b"#extm3u", b"<?xml")):
                        raise ProbeFailure("not_direct_media_payload")
                received += len(data)
                now = time.monotonic()
                if declared and len(intervals) < 5 and received >= declared * (len(intervals) + 1) / 5:
                    intervals.append({"thresholdPercent": (len(intervals) + 1) * 20,
                        "thresholdBytes": (declared * (len(intervals) + 1) + 4) // 5,
                        "startReceivedBytes": previous_bytes, "endReceivedBytes": received,
                        "startElapsedSeconds": previous_time - started,
                        "endElapsedSeconds": now - started, "intervalElapsedSeconds": now - previous_time,
                        "receivedBytes": received, "elapsedSeconds": now - started,
                        "intervalMiBPerSecond": (received - previous_bytes) / 1048576 / (now - previous_time)})
                    previous_bytes, previous_time = received, now
                if received >= (len(byte_intervals) + 1) * 32 * 1024 * 1024:
                    byte_intervals.append({"receivedBytes": received, "elapsedSeconds": now - started,
                        "intervalMiBPerSecond": (received - previous_byte_count) / 1048576 / (now - previous_byte_time)})
                    previous_byte_count, previous_byte_time = received, now
                if now - previous_sample_time >= 10:
                    transfer["timeIntervals10Seconds"].append({"receivedBytes": received,
                        "elapsedSeconds": now - started,
                        "intervalMiBPerSecond": (received - previous_sample_bytes) / 1048576 / (now - previous_sample_time)})
                    previous_sample_bytes, previous_sample_time = received, now
                transfer["receivedBytes"] = received
                if declared and received == declared:
                    transfer["complete"] = True
                    transfer["stopReason"] = "content_length_reached"
                    break
            else:
                transfer["stopReason"] = "byte_limit"
            finished = time.monotonic()
            transfer.update({"elapsedSeconds": finished - started,
                "meanMiBPerSecond": received / 1048576 / (finished - started),
                "receivedPercent": 100 * received / declared if declared else None,
                "lastPartialInterval": {"bytes": received - previous_bytes,
                    "elapsedSeconds": finished - previous_time,
                    "MiBPerSecond": (received - previous_bytes) / 1048576 / (finished - previous_time)}})
        transfer["responseClosed"] = True
        transfer["responseClosedUtc"] = dt.datetime.now(dt.timezone.utc).isoformat()

    def run(self):
        before = self.account()
        self.report["accountBefore"] = before
        if not before["authActive"] or before["activeConnections"] != 0:
            raise ProbeFailure("account_not_active_or_not_idle")
        try:
            self.transfer(self.choose_episode())
            self.report["status"] = "measured"
        finally:
            # One gentle observation after closing the only stream. A second
            # observation is allowed only if the server still reports a slot.
            time.sleep(1)
            after = self.account()
            if after["activeConnections"] not in (0, None):
                time.sleep(2)
                after = self.account()
            self.report["accountAfter"] = after


def main():
    probe = None
    try:
        probe = Probe()
        probe.run()
    except ProbeFailure as error:
        if probe is None:
            print(json.dumps({"status": "not_run", "reason": str(error)}))
            return 1
        probe.report.update({"status": "stopped", "reason": str(error)})
    except Exception as error:
        if probe is None:
            print(json.dumps({"status": "not_run", "reason": type(error).__name__}))
            return 1
        probe.report.update({"status": "stopped", "reason": type(error).__name__})
    probe.report.update({"finishedUtc": dt.datetime.now(dt.timezone.utc).isoformat(),
                         "apiRequestCount": probe.api_requests,
                         "streamRequestCount": probe.stream_requests,
                         "httpRedirectCount": probe.redirect.count})
    destination = Path(os.environ.get("NEXO_OFFLINE_ORIGIN_OUTPUT", ".logs/offline_origin.json"))
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(json.dumps(probe.report, indent=2, ensure_ascii=False), encoding="utf-8")
    print(json.dumps(probe.report, ensure_ascii=False))
    return 0 if probe.report.get("status") == "measured" else 1


if __name__ == "__main__":
    raise SystemExit(main())
