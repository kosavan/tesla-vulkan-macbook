#!/usr/bin/env python3
"""Summarize a TVK_FRAME_TIMES trace. This is submit cadence, not scanout."""
import argparse
import math
import statistics
from pathlib import Path


def summarize(samples):
    gaps = [b - a for a, b in zip(samples, samples[1:])]
    if not gaps or min(gaps) <= 0:
        raise ValueError("need at least two strictly increasing timestamps")
    ordered = sorted(gaps)
    return {
        "presents": len(samples),
        "seconds": sum(gaps) / 1e9,
        "calls_per_second": 1e9 / statistics.mean(gaps),
        "median_ms": statistics.median(gaps) / 1e6,
        "p95_ms": ordered[math.ceil(0.95 * len(gaps)) - 1] / 1e6,
        "max_ms": max(gaps) / 1e6,
    }


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("trace", type=Path)
    cli.add_argument("--last", type=int, help="last N successful presents")
    args = cli.parse_args()
    try:
        samples = [int(x) for x in args.trace.read_text(encoding="ascii").splitlines()]
        if args.last is not None:
            if not 2 <= args.last <= len(samples):
                raise ValueError("--last must be between 2 and the sample count")
            samples = samples[-args.last:]
        for key, value in summarize(samples).items():
            print(f"{key} {value:.3f}" if isinstance(value, float) else f"{key} {value}")
    except (OSError, ValueError) as error:
        cli.error(str(error))
