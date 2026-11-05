"""Generate owned synthetic AVC/AAC controls locally; no provider requests.

Artifacts are ignored, reproducible diagnostic fixtures, never release assets.
"""
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("media_probe_helpers", Path(__file__).with_name("probe-media.py"))
helpers = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helpers)


def flatten_hls(source, mode):
    """Diagnostic loopback servers may deliberately accept only basenames."""
    prefix = "control-" + mode
    manifest = (source / "control.m3u8").read_text(encoding="ascii")
    manifest = re.sub(r"segment-(\d{3})\.ts", lambda match: prefix + "-" + match[1] + ".ts", manifest)
    (ROOT / "artifacts" / (prefix + ".m3u8")).write_text(manifest, encoding="ascii")
    for segment in source.glob("segment-*.ts"):
        if re.fullmatch(r"segment-\d{3}\.ts", segment.name):
            shutil.copyfile(segment, ROOT / "artifacts" / (prefix + "-" + segment.name.removeprefix("segment-")))
    if (source / "control.mp4").exists():
        shutil.copyfile(source / "control.mp4", ROOT / "artifacts" / (prefix + ".mp4"))


def main():
    output = ROOT / "artifacts"
    output.mkdir(parents=True, exist_ok=True)
    try:
        executable = helpers.find_ffmpeg({})
        args = [executable, "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
                "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=30",
                "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000", "-t", "30",
                "-c:v", "libx264", "-threads", "1", "-pix_fmt", "yuv420p", "-profile:v", "main",
                "-g", "60", "-keyint_min", "60", "-sc_threshold", "0", "-c:a", "aac", "-movflags", "+faststart",
                str(output / "control-h264-aac.mp4")]
        result = subprocess.run(args, capture_output=True, timeout=30, check=False)
        if result.returncode: raise RuntimeError()
        args = [executable, "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-i", str(output / "control-h264-aac.mp4"),
                "-c", "copy", "-hls_time", "2", "-hls_playlist_type", "vod", "-hls_segment_filename", str(output / "control-hls-%03d.ts"), str(output / "control.m3u8")]
        result = subprocess.run(args, capture_output=True, timeout=15, check=False)
        if result.returncode: raise RuntimeError()
        report = {"result": "generated", "source": "synthetic test pattern and 440Hz sine", "providerConnected": False,
                  "durationSeconds": 30, "videoCodec": "h264 Main 640x360 30fps", "audioCodec": "aac 48000Hz",
                  "formats": ["MP4", "HLS MPEG-TS segments"]}
    except Exception:
        report = {"result": "control_generation_failed", "providerConnected": False}
    print(json.dumps(report))
    return 0 if report["result"] == "generated" else 1


def interlace_pair():
    report = {"result": "started", "providerConnected": False, "source": "owned synthetic test pattern and AAC sine", "samples": []}
    try:
        executable = helpers.find_ffmpeg({})
        for mode in ("progressive", "interlaced"):
            output = ROOT / "artifacts" / ("control-" + mode)
            output.mkdir(parents=True, exist_ok=True)
            mp4 = output / "control.mp4"
            args = [executable, "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=640x480:rate=30",
                    "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000", "-t", "30", "-c:v", "libx264", "-threads", "1",
                    "-pix_fmt", "yuv420p", "-profile:v", "main", "-g", "60", "-keyint_min", "60", "-sc_threshold", "0"]
            args += ["-flags", "+ilme+ildct", "-x264-params", "tff=1"] if mode == "interlaced" else ["-x264-params", "interlaced=0"]
            args += ["-c:a", "aac", "-movflags", "+faststart", str(mp4)]
            if subprocess.run(args, capture_output=True, timeout=30, check=False).returncode: raise RuntimeError()
            args = [executable, "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-i", str(mp4), "-c", "copy", "-hls_time", "2",
                    "-hls_playlist_type", "vod", "-hls_segment_filename", str(output / "segment-%03d.ts"), str(output / "control.m3u8")]
            if subprocess.run(args, capture_output=True, timeout=15, check=False).returncode: raise RuntimeError()
            flatten_hls(output, mode)
            trace = subprocess.run([executable, "-hide_banner", "-nostdin", "-loglevel", "info", "-i", str(mp4), "-map", "0:v:0", "-c:v", "copy",
                                    "-bsf:v", "trace_headers", "-frames:v", "1", "-f", "null", os.devnull], capture_output=True, timeout=10, check=False)
            text = helpers.safe_text(trace.stderr)
            flags = {}
            for name in ("profile_idc", "level_idc", "frame_mbs_only_flag", "mb_adaptive_frame_field_flag"):
                match = re.search(r"\b" + name + r"\s+[^\n]*?=\s*(\d+)", text)
                if match: flags[name] = int(match[1])
            report["samples"].append({"mode": mode, "video": "AVC Main 640x480 30fps", "audio": "AAC 48000Hz", "durationSeconds": 30,
                                      "spsFlags": flags, "formats": ["MP4", "HLS MPEG-TS"], "generatedOnlyNotPlaybackTested": True})
        report["result"] = "generated_pair"
    except Exception:
        report["result"] = "pair_generation_failed"
    (ROOT / "artifacts" / "control-interlace-pair.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report))
    return 0 if report["result"] == "generated_pair" else 1


def offset_control():
    """Isolate a large TS PTS origin without changing elementary AVC/AAC data."""
    output = ROOT / "artifacts" / "control-offset"
    output.mkdir(parents=True, exist_ok=True)
    report = {"result": "generation_failed", "providerConnected": False,
              "source": "owned synthetic progressive AVC Main/AAC sine control",
              "generatedOnlyNotPlaybackTested": True}
    try:
        executable = helpers.find_ffmpeg({})
        source = ROOT / "artifacts" / "control-h264-aac.mp4"
        if not source.exists() and main(): raise RuntimeError()
        args = [executable, "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-i", str(source), "-c", "copy",
                "-output_ts_offset", "27088", "-hls_time", "2", "-hls_playlist_type", "vod",
                "-hls_segment_filename", str(output / "segment-%03d.ts"), str(output / "control.m3u8")]
        if subprocess.run(args, capture_output=True, timeout=15, check=False).returncode: raise RuntimeError()
        flatten_hls(output, "offset")
        probe = subprocess.run([executable, "-hide_banner", "-nostdin", "-i", str(output / "segment-000.ts"), "-t", "0",
                                "-f", "null", os.devnull], capture_output=True, timeout=5, check=False)
        match = re.search(r"start: ([\d.]+)", helpers.safe_text(probe.stderr))
        report.update(result="generated", durationSeconds=30, requestedTimestampOffsetSeconds=27088,
                      transportStreamStartSeconds=float(match[1]) if match else None)
    except Exception:
        pass
    (output / "facts.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report))
    return 0 if report["result"] == "generated" else 1


if __name__ == "__main__":
    raise SystemExit(interlace_pair() if sys.argv[1:] == ["--interlace-pair"] else offset_control() if sys.argv[1:] == ["--offset-control"] else main())
