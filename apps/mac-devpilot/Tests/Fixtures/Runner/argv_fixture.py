#!/usr/bin/env python3
"""Finite argv fixture; it neither listens on a port nor launches child processes."""

import json
import os
from pathlib import Path
import sys
import time


def main():
    if len(sys.argv) < 3:
        return 64
    os.umask(0o077)
    receipt, release = map(Path, sys.argv[1:3])
    started = time.monotonic()
    body = {
        "pid": os.getpid(),
        "uid": os.getuid(),
        "cwd": str(Path.cwd().resolve()),
        "arguments": sys.argv[3:],
    }
    # The driver creates a private directory, and every helper owns a distinct receipt.
    with receipt.open("x", encoding="utf-8") as output:
        json.dump(body, output)
    while not release.exists() and time.monotonic() - started < 15:
        time.sleep(0.025)
    return 0


if __name__ == "__main__":
    sys.exit(main())
