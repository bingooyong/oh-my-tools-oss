#!/usr/bin/env python3
"""Record lsof's byte contract using only a finite, test-owned TCP helper.

Every lsof query is AND-constrained to the owned child PID. The helper closes
its sockets on stdin EOF or after 30 seconds; this script never sends signals.
"""

import argparse
import base64
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import platform
import select
import subprocess
import sys
import time


HELPER = r"""
import json, os, select, socket, sys
listeners = []
for family, host in [(socket.AF_INET, '127.0.0.1'), (socket.AF_INET6, '::1')]:
    listener = socket.socket(family, socket.SOCK_STREAM)
    if family == socket.AF_INET6:
        listener.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
    listener.bind((host, 0))
    listener.listen(4)
    listeners.append(listener)
client = socket.create_connection(listeners[0].getsockname())
accepted, _ = listeners[0].accept()
print(json.dumps({'pid': os.getpid(), 'uid': os.getuid(), 'sockets': [
    {'fd': item.fileno(), 'address': item.getsockname()[0],
     'port': item.getsockname()[1], 'family': 'IPv4' if item.family == socket.AF_INET else 'IPv6'}
    for item in listeners], 'establishedFDs': [client.fileno(), accepted.fileno()]}), flush=True)
if select.select([sys.stdin], [], [], 25)[0]:
    sys.stdin.readline()
for item in [client, accepted, *listeners]:
    item.close()
print('closed', flush=True)
select.select([sys.stdin], [], [], 5)
"""


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output-dir", type=Path, default=root / "docs/evidence/Ports/lsof"
    )
    options = parser.parse_args()
    destination = options.output_dir.resolve()
    destination.mkdir(parents=True, exist_ok=True)
    candidate = ["-nP", "+c", "0", "-iTCP", "-sTCP:LISTEN", "-Ts", "-F0pcuftPnT"]
    child = subprocess.Popen(
        [sys.executable, "-I", "-c", HELPER],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    records = []
    try:
        if not select.select([child.stdout], [], [], 5)[0]:
            raise RuntimeError("Finite listener helper did not become ready")
        owned = json.loads(child.stdout.readline())
        assert owned["pid"] == child.pid
        assert all(item["port"] != 3080 for item in owned["sockets"])
        query = ["/usr/sbin/lsof", *candidate, "-a", "-p", str(child.pid)]
        started = time.monotonic()
        observed = subprocess.run(query, capture_output=True, timeout=5, check=False)
        elapsed = time.monotonic() - started
        assert observed.returncode == 0 and not observed.stderr
        assert f"p{child.pid}\x00".encode() in observed.stdout
        assert f"u{owned['uid']}\x00".encode() in observed.stdout
        assert b"\x00c" in observed.stdout
        assert observed.stdout.endswith(b"\x00\n")
        assert observed.stdout.count(b"ST=LISTEN\x00") == 2
        assert b"ESTABLISHED" not in observed.stdout
        for item in owned["sockets"]:
            assert f"f{item['fd']}\x00".encode() in observed.stdout
            assert f"t{item['family']}\x00".encode() in observed.stdout
            endpoint = (
                f"[{item['address']}]:{item['port']}"
                if item["family"] == "IPv6"
                else f"{item['address']}:{item['port']}"
            )
            assert ("n" + endpoint + "\x00").encode() in observed.stdout
        for fd in owned["establishedFDs"]:
            assert f"f{fd}\x00".encode() not in observed.stdout
        records.append(
            {
                "command": query,
                "exitCode": observed.returncode,
                "elapsedSeconds": elapsed,
                "stdoutBase64": base64.b64encode(observed.stdout).decode(),
                "stderrBytes": len(observed.stderr),
            }
        )
        # Cooperatively close listeners while holding the same living PID.
        child.stdin.write("close\n")
        child.stdin.flush()
        assert select.select([child.stdout], [], [], 5)[0]
        assert child.stdout.readline().strip() == "closed"
        assert child.poll() is None
        empty = subprocess.run(query, capture_output=True, timeout=5, check=False)
        assert empty.returncode == 1 and not empty.stdout and not empty.stderr
        assert child.poll() is None
        records.append(
            {
                "command": query,
                "exitCode": empty.returncode,
                "stdoutBytes": 0,
                "stderrBytes": 0,
                "afterOwnedListenersClosed": True,
                "sameHelperStillAlive": True,
            }
        )
        child.stdin.close()
        child.wait(timeout=10)
        version = subprocess.run(
            ["/usr/sbin/lsof", "-v"], capture_output=True, text=True, check=True
        )
        version_line = next(
            line.strip()
            for line in (version.stdout + version.stderr).splitlines()
            if "revision:" in line
        )
        report = {
            "status": "PASS",
            "utc": datetime.now(timezone.utc).isoformat(),
            "os": platform.platform(),
            "arch": platform.machine(),
            "lsofVersion": version_line,
            "sourceHash": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
            "scope": "owned-helper-only",
            "ownedHelper": owned,
            "helperExitCode": child.returncode,
            "signalsSent": 0,
            "checks": [
                "NUL fields and LF sets",
                "numeric UID and complete command field",
                "IPv4 and IPv6 dynamic loopback listeners",
                "retained numeric file descriptors",
                "ESTABLISHED sockets excluded",
                "exit1 and both streams empty with living owned helper after socket close",
            ],
            "observations": records,
        }
        (destination / "result.json").write_text(json.dumps(report, indent=2) + "\n")
        print(json.dumps(report, indent=2))
    finally:
        if child.stdin and not child.stdin.closed:
            child.stdin.close()
        child.wait(timeout=35)


if __name__ == "__main__":
    main()
