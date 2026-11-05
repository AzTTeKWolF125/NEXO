"""Summarize RO Android captures. Native View timing is never Flutter/GPU timing."""
from __future__ import annotations

import argparse
import csv
import json
import math
import re
from pathlib import Path

INVALID_TIME = 9_000_000_000_000_000_000


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8-sig")


def frames(text: str) -> list[dict]:
    window = "unknown_native_window"
    header = None
    result = []
    for raw in text.splitlines():
        line = raw.strip()
        if line.startswith("Window:"):
            window = line.partition(":")[2].strip()
        if line.startswith("Flags,") and "IntendedVsync" in line:
            header = [cell.strip() for cell in next(csv.reader([line])) if cell.strip()]
            continue
        if header is None or not re.match(r"^\d+,", line):
            continue
        cells = [cell.strip() for cell in next(csv.reader([line])) if cell.strip()]
        if len(cells) != len(header):
            continue
        try:
            row = dict(zip(header, map(int, cells)))
        except ValueError:
            continue
        start, end = row.get("IntendedVsync", 0), row.get("FrameCompleted", 0)
        if row.get("Flags") != 0 or not 0 < start <= end < INVALID_TIME:
            continue
        result.append({"key": (window, start), "window": window,
                       "durationMs": (end - start) / 1e6,
                       "missedNativeDeadline": (end > row["FrameDeadline"]
                           if start < row.get("FrameDeadline", 0) < INVALID_TIME else None)})
    return result


def numbers(values: list[float]) -> dict | None:
    if not values:
        return None
    ordered = sorted(values)
    return {"samples": len(values), "min": min(values), "mean": sum(values) / len(values),
            "p50": ordered[math.ceil(len(values) * .50) - 1],
            "p95": ordered[math.ceil(len(values) * .95) - 1], "max": max(values)}


def memory(text: str) -> dict:
    patterns = {"totalPssKb": r"TOTAL PSS:\s*(\d+)",
                "totalRssKb": r"TOTAL RSS:\s*(\d+)",
                "graphicsPssKb": r"(?m)^\s*Graphics:\s*(\d+)",
                "nativeHeapPssKb": r"(?m)^\s*Native Heap:\s*(\d+)",
                "javaHeapPssKb": r"(?m)^\s*Java Heap:\s*(\d+)",
                "glMtrackPssKb": r"(?m)^\s*GL mtrack\s+(\d+)",
                "eglMtrackPssKb": r"(?m)^\s*EGL mtrack\s+(\d+)"}
    out = {}
    for field, pattern in patterns.items():
        match = re.search(pattern, text)
        out[field] = int(match.group(1)) if match else None
    if out["totalPssKb"] is None:
        old_total = re.search(r"(?m)^\s*TOTAL\s+(\d+)\s+\d+", text)
        if old_total:
            out["totalPssKb"] = int(old_total.group(1))
    return out


def process_cpu(samples: list[dict], clock_hz: int | None = None) -> dict:
    intervals = []
    rejected = 0
    for previous, current in zip(samples, samples[1:]):
        if (not previous.get("available") or not current.get("available") or
            previous.get("pid") != current.get("pid") or
            previous.get("processStartTicks") != current.get("processStartTicks")):
            rejected += 1
            continue
        process = current["processTicks"] - previous["processTicks"]
        total = current["totalCpuTicks"] - previous["totalCpuTicks"]
        elapsed = current["hostElapsedMs"] - previous["hostElapsedMs"]
        cores = current.get("cpuCoreCount", 0)
        if process < 0 or total <= 0 or elapsed <= 0 or cores <= 0 or cores != previous.get("cpuCoreCount"):
            rejected += 1
            continue
        intervals.append({"cpuPercentOfOneCore": 100 * cores * process / total,
                          "hostIntervalMs": elapsed,
                          "cpuWallCrossCheckPercentOfOneCore": (100000 * process / clock_hz / elapsed
                              if clock_hz and clock_hz > 0 else None)})
    return {"available": bool(intervals), "method": "proc_tick_delta_between_samples",
            "cpuPercentOfOneCore": numbers([row["cpuPercentOfOneCore"] for row in intervals]),
            "validIntervals": intervals, "rejectedIntervals": rejected,
            "scope": "Current process CPU across sample intervals;100% means one core, may exceed100%; NOT GPU time"}


def summarize(folder: Path) -> dict:
    manifest = json.loads(read_text(folder / "manifest.json"))
    baseline = {row["key"] for row in frames(read_text(folder / "baseline_gfxinfo.txt"))}
    unique = {}
    ring_counts = []
    for file in sorted(folder.glob("gfx_*.txt")):
        rows = frames(read_text(file))
        ring_counts.append(len(rows))
        for row in rows:
            if row["key"] not in baseline:
                unique[row["key"]] = row
    rows = list(unique.values())
    counter_files = [folder / "baseline_gfxinfo.txt", *sorted(folder.glob("gfx_*.txt"))]
    rendered = []
    for file in counter_files:
        match = re.search(r"Total frames rendered:\s*(\d+)", read_text(file))
        rendered.append(int(match.group(1)) if match else None)
    cpu = []
    cpu_observations = []
    package = re.escape(manifest.get("package", "com.nexo.player.dev"))
    for file in sorted(folder.glob("cpu_*.txt")):
        text = read_text(file)
        match = re.search(rf"(?m)^\s*([\d.]+)%\s+\d+/{package}:", text)
        window = re.search(r"CPU usage from (\d+)ms to (\d+)ms ago", text)
        if match:
            start_age, end_age = (map(int, window.groups()) if window else (None, None))
            sample_index = re.fullmatch(r"cpu_(\d+)\.txt", file.name)
            elapsed = (manifest.get("durationActualMs", 0) if file.name == "cpu_final.txt" else
                       next((s.get("elapsedMs", 0) + s.get("readCostMs", 0)
                             for s in manifest.get("samples", [])
                             if sample_index and s.get("index") == int(sample_index.group(1))), 0))
            # cpuinfo can repeat an old multi-minute cached window. Never
            # present that unchanged number as CPU measured during this run.
            current = (start_age is not None and end_age is not None and
                       end_age <= 5000 and start_age <= elapsed)
            cpu_observations.append({"file": file.name, "reportedPercent": float(match.group(1)),
                                     "windowStartAgeMs": start_age, "windowEndAgeMs": end_age,
                                     "freshWindowContainedByCaptureLength": current})
            if current:
                cpu.append(float(match.group(1)))
    memfiles = sorted(folder.glob("mem_*.txt"))
    mem = [memory(read_text(file)) for file in memfiles]
    memstats = {field: numbers([row[field] for row in mem if row[field] is not None])
                for field in (mem[0] if mem else {})}
    process_ticks = [json.loads(read_text(file)) for file in sorted(folder.glob("ticks_*.json"))]
    native_deadlines = [row["missedNativeDeadline"] for row in rows
                        if row["missedNativeDeadline"] is not None]
    hz = manifest.get("assumedDisplayHz", 60)
    warnings = [
        "gfxinfo measures Android View/HWUI windows; Flutter SurfaceView and native video surfaces are not equivalent.",
        "Native View timing and Graphics PSS are NOT GPU jank, Flutter raster time, decoder FPS, or total GPU memory.",
        "framestats is a bounded recent ring, often around128 frames; polling can miss overwritten rows.",
        "No reset/input/install/force-stop or cache mutation occurred in this collector.",
        "Read sampling itself adds overhead; use the same interval/scenario/cache/thermal state for both builds.",
    ]
    if not rows:
        warnings.append("No new valid native View frames: timing is unavailable, not zero jank.")
    if cpu_observations and not cpu:
        warnings.append("Android cpuinfo windows are stale/too wide for this capture; current CPU is unavailable, not the cached reported percent.")
    if manifest.get("status") != "complete" or not manifest.get("processStable"):
        warnings.append("Incomplete or changed-process run; do not treat as a valid comparison.")
    return {"manifest": manifest, "nativeViewTiming": {
        "available": bool(rows), "baselineRowsExcluded": len(baseline),
        "uniqueNewSampledFrames": len(rows), "validRowsPerSnapshot": ring_counts,
        "nativeViewRenderedCounterStart": rendered[0],
        "nativeViewRenderedCounterEnd": rendered[-1],
        "nativeViewRenderedCounterDelta": (rendered[-1] - rendered[0]
            if rendered[0] is not None and rendered[-1] is not None and rendered[-1] >= rendered[0] else None),
        "frameCompletionDurationMs": numbers([row["durationMs"] for row in rows]),
        "framesWithNativeDeadline": len(native_deadlines),
        "nativeDeadlineMissCount": sum(native_deadlines) if native_deadlines else None,
        "durationOverAssumedRefreshBudgetCount": sum(row["durationMs"] > 1000 / hz for row in rows) if rows else None,
        "refreshHzIsOperatorAssumption": True,
        "isFlutterTiming": False, "isGpuJankMeasurement": False,
    }, "processCpu": process_cpu(process_ticks, manifest.get("clockTicksPerSecond")),
        "appCpuPercentReportedByAndroid": numbers(cpu),
        "cpuWindowObservations": cpu_observations,
        "cpuScope": "dumpsys cpuinfo window averages for this PID; not per-frame or GPU time; may exceed100% on multiple cores",
        "memoryKb": memstats,
        "memoryLastMinusFirstKb": {field: (mem[-1][field] - mem[0][field]
            if mem and mem[0][field] is not None and mem[-1][field] is not None else None)
            for field in memstats},
        "flutterFrameTiming": {"available": False,
            "reason": "No Flutter FrameTiming/profile timeline source was collected; do not substitute gfxinfo."},
        "warnings": warnings}


def compare(before: dict, after: dict) -> dict:
    required_equal = ["schema", "deviceSerialHash", "model", "sdk", "abi", "scenario", "cacheState", "buildMode", "assumedDisplayHz", "intervalMs"]
    mismatches = [field for field in required_equal
                  if before["manifest"].get(field) != after["manifest"].get(field)]
    valid = all(s["manifest"].get("status") == "complete" and s["manifest"].get("processStable")
                for s in (before, after))
    delta = {}
    for field, stats in before["memoryKb"].items():
        other = after["memoryKb"].get(field)
        delta[field] = ({key: other[key] - stats[key] for key in ("mean", "max")}
                        if stats and other else None)
    first_cpu = before.get("processCpu", {}).get("cpuPercentOfOneCore")
    last_cpu = after.get("processCpu", {}).get("cpuPercentOfOneCore")
    return {"beforeVersion": before["manifest"].get("versionCode"),
            "afterVersion": after["manifest"].get("versionCode"),
            "metadataComparable": not mismatches and valid, "mismatchedFields": mismatches,
            "memoryDeltaAfterMinusBeforeKb": delta,
            "processCpuDeltaAfterMinusBeforePercentagePoints": (
                {key: last_cpu[key] - first_cpu[key] for key in ("mean", "max")}
                if first_cpu and last_cpu else None),
            "flutterJankComparisonAvailable": False,
            "verdict": "Resource comparison only; no Flutter/GPU smoothness conclusion without profile FrameTiming evidence.",
            "before": before, "after": after}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path)
    parser.add_argument("--compare", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    summary = summarize(args.run)
    if args.compare:
        summary = compare(summary, summarize(args.compare))
    target = args.output or (args.run / ("comparison.json" if args.compare else "summary.json"))
    target.write_text(json.dumps(summary, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"Saved {target}; native View metrics are not Flutter/GPU timings.")


if __name__ == "__main__":
    main()
