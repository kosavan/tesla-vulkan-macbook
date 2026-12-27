#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""A CPU budget and a warning for the experimental Horizon session only."""
from pathlib import Path
import subprocess
import sys
import time

UNIT = "horizon-tesla-macbook.service"


def notify(message):
    subprocess.run(["notify-send", "-u", "normal", "-t", "9000", "MacBook", message],
                   check=False, capture_output=True)


def temperatures():
    paths = {p.read_text().strip(): p.parent for p in Path("/sys/class/hwmon").glob("hwmon*/name")}
    cpu = max(int(p.read_text()) for p in paths["coretemp"].glob("temp*_input"))
    gpu = int((paths["nouveau"] / "temp1_input").read_text())
    return cpu // 1000, gpu // 1000


def budget(hotter, previous):
    if hotter >= 89:
        return 95
    if hotter >= 85:
        return min(previous, 140)
    if hotter <= 80:
        return 185
    if hotter <= 83:
        return max(previous, 140)
    return previous


def monitor():
    previous, warned, failed = 185, False, False
    while subprocess.run(["systemctl", "--user", "is-active", "--quiet", UNIT]).returncode == 0:
        try:
            cpu, gpu = temperatures()
            hot = max(cpu, gpu)
            quota = budget(hot, previous)
            if hot >= 88 and not warned:
                notify(f"CPU {cpu} °C, GPU {gpu} °C. Сохрани игру и выйди для охлаждения.")
                warned = True
            elif hot < 80:
                warned = False
        except (OSError, KeyError, ValueError):
            quota = 95
            if not warned:
                notify("Датчики недоступны. Сохрани игру и выйди.")
            warned = True
        if quota != previous:
            cmd = ["systemctl", "--user", "set-property", "--runtime", UNIT, f"CPUQuota={quota}%"]
            if subprocess.run(cmd, capture_output=True).returncode == 0:
                previous = quota
            elif not failed:
                notify("Не удалось ограничить нагрузку Horizon. Сохрани игру и выйди.")
                failed = True
        time.sleep(3)


if __name__ == "__main__":
    if sys.argv[1:] == ["--check"]:
        print("CPU/GPU °C", *temperatures())
    elif len(sys.argv) == 1:
        monitor()
    else:
        sys.exit("Usage: watch.py [--check]")
