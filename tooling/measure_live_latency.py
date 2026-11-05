"""Offline arithmetic for captured live-video clocks; never contacts a provider.

The input program clock must describe content time, not an app/EPG overlay.
Clock precision is treated as a truncation interval, never as exact seconds.
"""

import argparse
from datetime import datetime, timedelta, timezone
import json
import math


def absolute_time(text):
    value = datetime.fromisoformat(text.replace("Z", "+00:00"))
    if value.utcoffset() is None:
        raise argparse.ArgumentTypeError("Include an explicit UTC offset or Z")
    return value.astimezone(timezone.utc)


def capture_bounds(capture, correction_seconds=0, duration_ms=0,
                   timestamp_position="end"):
    corrected = capture + timedelta(seconds=correction_seconds)
    duration = timedelta(milliseconds=duration_ms)
    if timestamp_position == "start":
        return corrected, corrected + duration
    if timestamp_position == "midpoint":
        return corrected - duration / 2, corrected + duration / 2
    return corrected - duration, corrected


def latency_bounds(capture, program, precision, error_ms,
                   correction_seconds=0, duration_ms=0,
                   timestamp_position="end"):
    error = error_ms / 1000
    start, end = capture_bounds(capture, correction_seconds, duration_ms,
                                timestamp_position)
    return ((start - program).total_seconds() - precision - error,
            (end - program).total_seconds() + error)


def self_test():
    capture = absolute_time("2026-10-29T00:00:10.250Z")
    content = absolute_time("2026-10-28T18:59:50-05:00")
    assert latency_bounds(capture, content, 1, 0) == (19.25, 20.25)
    assert latency_bounds(capture, content, 60, 250) == (-40.0, 20.5)
    assert latency_bounds(capture, content, 0, 250) == (20.0, 20.5)
    corrected = latency_bounds(capture, content, 0, 0, -5.005, 1000)
    assert math.isclose(corrected[0], 14.245)
    assert math.isclose(corrected[1], 15.245)
    positive = latency_bounds(capture, content, 0, 0, 5.005, 1000, "start")
    assert math.isclose(positive[0], 25.255)
    assert math.isclose(positive[1], 26.255)
    assert latency_bounds(capture, content, 0, 0, 0, 1000,
                          "midpoint") == (19.75, 20.75)
    try:
        absolute_time("2026-10-28T19:00:00")
    except argparse.ArgumentTypeError:
        pass
    else:
        raise AssertionError("Ambiguous time zone was accepted")
    print("7 offline clock checks passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--capture-utc", type=absolute_time)
    parser.add_argument("--program-time", type=absolute_time)
    parser.add_argument("--precision", choices=["exact", "second", "minute"],
                        default="second")
    parser.add_argument("--reference-error-ms", type=float, default=0,
                        help="Residual clock/program-clock error, excluding capture duration")
    parser.add_argument("--reference-correction-seconds", type=float, default=0,
                        help="ADD this signed value to PC timestamps; PC 5s fast => -5")
    parser.add_argument("--capture-duration-ms", type=float, default=0,
                        help="Interval containing acquisition; also works for rollover brackets")
    parser.add_argument("--capture-timestamp-position",
                        choices=["start", "midpoint", "end"], default="end",
                        help="Which edge --capture-utc describes (default: end)")
    parser.add_argument("--reference-clock-verified", action="store_true")
    parser.add_argument("--limit-seconds", type=float, default=25)
    parser.add_argument("--clock", action="store_true",
                        help="Print one local UTC / Ecuador-mainland snapshot")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    numeric = (args.reference_error_ms, args.limit_seconds,
               args.reference_correction_seconds, args.capture_duration_ms)
    if not all(math.isfinite(value) for value in numeric):
        parser.error("Corrections, uncertainties and limits must be finite")
    if min(args.reference_error_ms, args.limit_seconds,
           args.capture_duration_ms) < 0:
        parser.error("Uncertainty, duration and limit must be nonnegative")
    if args.clock:
        raw = datetime.now(timezone.utc)
        now = raw + timedelta(seconds=args.reference_correction_seconds)
        print(json.dumps({
            "raw_pc_utc": raw.isoformat(timespec="milliseconds"),
            "utc": now.isoformat(timespec="milliseconds"),
            "ecuador_mainland": now.astimezone(
                timezone(timedelta(hours=-5))).isoformat(timespec="milliseconds"),
            "reference_correction_seconds": args.reference_correction_seconds,
            "note": "PC clock plus explicit correction; synchronization is NOT checked",
        }))
        return
    if args.capture_utc is None or args.program_time is None:
        parser.error("Provide --capture-utc and --program-time, or --clock")
    precision = {"exact": 0, "second": 1, "minute": 60}[args.precision]
    lower, upper = latency_bounds(args.capture_utc, args.program_time,
                                  precision, args.reference_error_ms,
                                  args.reference_correction_seconds,
                                  args.capture_duration_ms,
                                  args.capture_timestamp_position)
    start, end = capture_bounds(args.capture_utc,
                                args.reference_correction_seconds,
                                args.capture_duration_ms,
                                args.capture_timestamp_position)
    verdict = "inconclusive"
    if args.reference_clock_verified:
        if upper < 0:
            verdict = "invalid_clock_or_program_timestamp"
        elif upper <= args.limit_seconds:
            verdict = "within_limit"
        elif lower > args.limit_seconds:
            verdict = "exceeds_limit"
    else:
        verdict = "unverified_reference_clock"
    print(json.dumps({
        "latency_lower_seconds": round(lower, 3),
        "latency_upper_seconds": round(upper, 3),
        "program_clock_precision_seconds": precision,
        "uncertainty_ms": args.reference_error_ms,
        "reference_correction_seconds": args.reference_correction_seconds,
        "capture_duration_ms": args.capture_duration_ms,
        "corrected_capture_start_utc": start.isoformat(timespec="milliseconds"),
        "corrected_capture_end_utc": end.isoformat(timespec="milliseconds"),
        "reference_clock_verified": args.reference_clock_verified,
        "limit_seconds": args.limit_seconds,
        "verdict": verdict,
    }))


if __name__ == "__main__":
    main()
