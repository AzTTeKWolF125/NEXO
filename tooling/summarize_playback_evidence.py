"""Summarize an existing sanitized logcat capture; no device or network access.

Only named numeric/boolean native fields are exported. Raw messages, URLs,
credentials, server names and channel titles are never copied to the report.
"""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import re
import statistics
import tempfile


LINE = re.compile(r"^(\d{2}-\d{2})\s+(\d{2}:\d{2}:\d{2}\.\d+)\s+"
                  r"(\d+)\s+(\d+)\s+[VDIWEF]\s+([^:]+):\s*(.*)$")
HEALTH_FIELDS = ("positionMs", "live", "playing", "outputFps", "decodeFps", "speed",
                 "requestedSpeed", "latencyDisabled", "videoCacheMs", "audioCacheMs",
                 "tcpBytesPerSec", "buffering", "bufferCount", "bufferedMs",
                 "probeCopies", "resumeSeekPending", "resumeSeekRawPositionMs")


def numeric_fields(body, names):
    result = {}
    for name in names:
        match = re.search(r"\b" + name + r"=([^\s]+)", body)
        if not match:
            continue
        value = match[1].removesuffix("ms").rstrip(",")
        if value in ("true", "false"):
            result[name] = value == "true"
            continue
        try:
            number = float(value)
            result[name] = (int(number) if number.is_integer() else number) if math.isfinite(number) else None
        except ValueError:
            continue
    return result


def distribution(values):
    values = sorted(value for value in values if value is not None)
    if not values:
        return {"count": 0}
    return {"count": len(values), "minimum": values[0], "median": statistics.median(values),
            "p95NearestRank": values[math.ceil(len(values) * 0.95) - 1], "maximum": values[-1]}


def summarize(text, year, app_pid=None):
    records, opens, releases, closes, health, speeds, buffers, resumes = [], [], [], [], [], [], [], []
    attempts, current_attempt = [], {}
    current, scheduled = {}, {}
    for line_number, line in enumerate(text.splitlines(), 1):
        match = LINE.match(line)
        if not match or match[5].strip() not in ("NEXOVIDEO", "NexoStreamSocket", "NexoExoEngine"):
            continue
        pid = int(match[3])
        if app_pid is not None and pid != app_pid:
            continue
        timestamp = datetime.strptime(f"{year}-{match[1]} {match[2]}", "%Y-%m-%d %H:%M:%S.%f")
        body = match[6]
        event = {"line": line_number, "deviceLocalTime": timestamp.isoformat(timespec="milliseconds"), "pid": pid}
        if pid in current:
            event["openIndex"] = current[pid]["openIndex"]
        if pid in current_attempt:
            event["attemptIndex"] = current_attempt[pid]["attemptIndex"]
        fields = numeric_fields
        if body.startswith("open request serial="):
            current_attempt.pop(pid, None)
            event.pop("attemptIndex", None)
            event.update(fields(body, ("serial", "live")))
            event["openIndex"] = len(opens) + 1
            event.update({"firstFrames": [], "releaseGates": []})
            opens.append(event)
            current[pid] = event
        elif body.startswith("open candidate="):
            event.update(fields(body, ("candidate", "live")))
            event["attemptIndex"] = len(attempts) + 1
            event["firstFrames"] = []
            attempts.append(event)
            current_attempt[pid] = event
        elif body.startswith("open release gate passed serial="):
            event.update(fields(body, ("serial", "pending", "wait")))
            if pid in current and event.get("serial") == current[pid].get("serial"):
                current[pid]["releaseGates"].append(event)
        elif "first frame elapsed=" in body:
            event.update(fields(body, ("elapsed", "requestElapsed", "afterPrepared", "live")))
            decoder = re.search(r"\bdecoder=(mediacodec|avcodec|hardware|software|unknown)\b", body)
            if decoder:
                event["decoder"] = decoder[1]
            if pid in current:
                event["firstFrameForRequest"] = not current[pid]["firstFrames"]
                current[pid]["firstFrames"].append(event)
            if pid in current_attempt:
                current_attempt[pid]["firstFrames"].append(event)
        elif body.startswith("session native release scheduled id="):
            event.update(fields(body, ("id", "replacement")))
            release = {"id": event["id"], "pid": pid, "scheduled": event, "completed": None}
            scheduled[(pid, event["id"])] = release
            releases.append(release)
        elif body.startswith("session release completed id="):
            event.update(fields(body, ("id", "success", "elapsed", "pending")))
            release = scheduled.get((pid, event["id"]))
            if release is not None:
                release["completed"] = event
            else:
                releases.append({"id": event["id"], "pid": pid, "scheduled": None, "completed": event})
        elif body.startswith("data transport closed session="):
            event.update(fields(body, ("session", "inode", "poll", "exact")))
            closes.append(event)
        elif body.startswith("shutdown signalled="):
            event.update(fields(body, ("signalled", "tracked", "exact")))
            event["kind"] = "socketShutdown"
        elif body.startswith("health positionMs="):
            event.update(fields(body, HEALTH_FIELDS))
            health.append(event)
        elif body.startswith("live latency speed="):
            event.update(fields(body, ("speed", "localQueueControl")))
            speeds.append(event)
        elif body.startswith("buffer start ") or body.startswith("buffer end "):
            event.update(fields(body, ("live", "positionMs", "videoCacheMs", "audioCacheMs", "elapsedMs", "count")))
            event["started"] = body.startswith("buffer start ")
            buffers.append(event)
        elif body.startswith("resume seek verified targetMs="):
            event.update(fields(body, ("targetMs", "actualMs")))
            event["deltaMs"] = event["actualMs"] - event["targetMs"]
            resumes.append(event)
        else:
            continue
        records.append(event)

    def delta(first, second):
        if first is None or second is None:
            return None
        value = (datetime.fromisoformat(second["deviceLocalTime"]) -
                 datetime.fromisoformat(first["deviceLocalTime"])).total_seconds() * 1000
        return round(value, 3) if value >= 0 else None

    for close in closes:
        next_boundaries = [event["line"] for event in opens + closes
                           if event["pid"] == close["pid"] and event["line"] > close["line"]]
        boundary = min(next_boundaries, default=math.inf)
        shutdown = next((event for event in records if event["pid"] == close["pid"] and
                         close["line"] < event["line"] < boundary and event.get("kind") == "socketShutdown"), None)
        release = next((event for event in releases if event["pid"] == close["pid"] and
                        event["scheduled"] is not None and
                        close["line"] < event["scheduled"]["line"] < boundary), None)
        close["shutdown"] = shutdown
        close["releaseId"] = release["id"] if release else None
        close["transportToShutdownMs"] = delta(close, shutdown)
        close["transportToReleaseScheduledMs"] = delta(close, release["scheduled"] if release else None)
        close["transportToReleaseCompletedMs"] = delta(close, release["completed"] if release else None)
        completion = release["completed"] if release else None
        close["nativeReleaseElapsedMs"] = completion.get("elapsed") if completion else None
        close["pendingAfterRelease"] = completion.get("pending") if completion else None

    pauses, active_pause = [], {}
    for event in health:
        key = (event["pid"], event.get("openIndex"), event.get("attemptIndex"))
        if event.get("playing") is not False:
            active_pause.pop(key, None)
            continue
        pause = active_pause.get(key)
        if pause is None:
            pause = {"pid": key[0], "openIndex": key[1], "attemptIndex": key[2], "samples": []}
            pauses.append(pause)
            active_pause[key] = pause
        pause["samples"].append(event)
    for pause in pauses:
        positions = [event["positionMs"] for event in pause["samples"] if "positionMs" in event]
        pause.update({"sampleCount": len(pause["samples"]), "positionsMs": sorted(set(positions)),
                      "allSampledPositionsEqual": len(positions) >= 2 and len(set(positions)) == 1,
                      "sampledWindowMs": delta(pause["samples"][0], pause["samples"][-1]),
                      "maximumSampleGapMs": max((delta(a, b) or 0 for a, b in
                          zip(pause["samples"], pause["samples"][1:])), default=0)})
    for opening in opens:
        key = opening["openIndex"]
        opening["healthSamples"] = [event for event in health if event.get("openIndex") == key]
        opening["bufferTransitions"] = [event for event in buffers if event.get("openIndex") == key]
        opening["speedTransitions"] = [event for event in speeds if event.get("openIndex") == key]
        opening["verifiedResumes"] = [event for event in resumes if event.get("openIndex") == key]
        opening["nativeAttemptIndexes"] = [event["attemptIndex"] for event in attempts if event.get("openIndex") == key]
    for attempt in attempts:
        key = attempt["attemptIndex"]
        attempt["healthSamples"] = [event for event in health if event.get("attemptIndex") == key]
        attempt["verifiedResumes"] = [event for event in resumes if event.get("attemptIndex") == key]

    return {
        "schemaVersion": 1,
        "counts": {"opens": len(opens), "nativeOpenAttempts": len(attempts),
                   "firstFrames": sum(len(item["firstFrames"]) for item in opens),
                   "releaseSchedules": sum(item["scheduled"] is not None for item in releases),
                   "releaseCompletions": sum(item["completed"] is not None for item in releases),
                   "transportCloses": len(closes), "healthSamples": len(health),
                   "bufferStarts": sum(item["started"] for item in buffers),
                   "verifiedResumes": len(resumes), "speedTransitions": len(speeds)},
        "requestToFirstFrameMs": distribution(event.get("requestElapsed") for item in opens for event in item["firstFrames"][:1]),
        "nativeOpenToFirstFrameMs": distribution(event.get("elapsed") for item in attempts for event in item["firstFrames"][:1]),
        "nativeReleaseMs": distribution(item["completed"].get("elapsed") for item in releases if item["completed"]),
        "transportToReleaseCompletedMs": distribution(item.get("transportToReleaseCompletedMs") for item in closes),
        "speedSamples": distribution(event.get("speed") for event in health),
        "openings": opens, "nativeOpenAttempts": attempts, "releases": releases,
        "transportClosures": closes, "pausedSampleWindows": pauses,
        "unassignedHealthSamples": [event for event in health if "openIndex" not in event],
        "limitations": [
            "Times are device-local logcat wall-clock values; no UTC/NTP correction is applied.",
            "Transport-to-release timing starts at the observed socket close, not the administrator's Kill click.",
            "Sample windows do not prove uninterrupted playback or pause between samples.",
            "Request-to-first-frame statistics use each request's initial frame; recovery requestElapsed includes time since the original intent.",
            "A verified-resume log is engine evidence, not independent visual PTS measurement.",
            "Local cache and playback speed do not establish broadcaster-to-display latency or compliance with 25 seconds.",
            "The input may be an unfinished capture; absent events remain absent, not successful.",
        ],
    }


def self_test():
    def line(time, text):
        return f"10-28 {time} 100 100 I NEXOVIDEO: {text}"
    data = "\n".join((
        line("15:00:00.000", "open request serial=1 live=true"),
        line("15:00:00.001", "open candidate=0 live=true"),
        line("15:00:01.000", "first frame elapsed=998ms requestElapsed=1000ms live=true"),
        line("15:00:02.000", "data transport closed session=4 inode=123 poll=8193 exact=true"),
        line("15:00:02.042", "shutdown signalled=1 tracked=1 exact=true"),
        line("15:00:02.043", "session native release scheduled id=1 replacement=true"),
        line("15:00:02.237", "session release completed id=1 success=true elapsed=194ms pending=0"),
        line("15:00:03.000", "open request serial=3 live=false"),
        line("15:00:03.001", "open candidate=0 live=false"),
        line("15:00:04.000", "resume seek verified targetMs=2104000 actualMs=2104019"),
        line("15:00:04.001", "first frame elapsed=1000ms requestElapsed=1001ms live=false"),
        line("15:00:05.000", "health positionMs=2168264 playing=false speed=1.0"),
        line("15:00:20.000", "health positionMs=2168264 playing=false speed=1.0"),
    ))
    result = summarize(data, 2026)
    assert result["transportClosures"][0]["transportToReleaseCompletedMs"] == 237
    assert result["openings"][1]["verifiedResumes"][0]["deltaMs"] == 19
    assert result["pausedSampleWindows"][0]["allSampledPositionsEqual"]
    boundary = "\n".join((line("15:00:00.000", "data transport closed session=1 inode=1 poll=8193 exact=true"),
                           line("15:00:00.050", "open request serial=2 live=true"),
                           line("15:00:00.060", "shutdown signalled=1 tracked=1 exact=true")))
    assert summarize(boundary, 2026)["transportClosures"][0]["shutdown"] is None
    recovered = summarize(data + "\n" + "\n".join((
        line("15:05:00.000", "open candidate=0 live=false"),
        line("15:05:01.000", "first frame elapsed=1000ms requestElapsed=298000ms live=false"),
        line("15:05:02.000", "open candidate=0 live=false"),
        line("15:05:03.000", "first frame elapsed=1000ms requestElapsed=300000ms live=false"),
    )), 2026)
    assert recovered["requestToFirstFrameMs"]["count"] == 2
    assert recovered["requestToFirstFrameMs"]["maximum"] == 1001
    assert recovered["nativeOpenToFirstFrameMs"]["maximum"] == 1000
    print("5 parser scenarios passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--log", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--year", type=int, default=datetime.now().year)
    parser.add_argument("--pid", type=int)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    if args.log is None or args.output is None:
        parser.error("Provide --log and --output, or --self-test")
    if args.log.resolve() == args.output.resolve():
        parser.error("The output must not overwrite the input capture")
    before = args.log.stat()
    raw = args.log.read_bytes()
    after = args.log.stat()
    text = raw.decode("utf-8-sig", errors="replace")
    unfinished_tail = bool(text) and not text.endswith(("\n", "\r"))
    if unfinished_tail:
        # A concurrent writer may have flushed only half of an event's fields.
        text = text[:text.rfind("\n") + 1]
    result = summarize(text, args.year, args.pid)
    result.update({"analyzedUtc": datetime.now(timezone.utc).isoformat(), "inputLog": str(args.log.resolve()),
                   "inputBytesRead": len(raw), "inputSha256": hashlib.sha256(raw).hexdigest(),
                   "ignoredUnterminatedTailLine": unfinished_tail,
                   "inputChangedWhileReading": (before.st_mtime_ns, before.st_size) != (after.st_mtime_ns, after.st_size)})
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=args.output.parent, delete=False,
                                     prefix=args.output.name + ".", suffix=".tmp") as handle:
        json.dump(result, handle, ensure_ascii=False, indent=2, allow_nan=False)
        temporary = handle.name
    os.replace(temporary, args.output)
    print(json.dumps({"output": str(args.output.resolve()), **result["counts"],
                      "transportToReleaseCompletedMs": result["transportToReleaseCompletedMs"]}))


if __name__ == "__main__":
    main()
