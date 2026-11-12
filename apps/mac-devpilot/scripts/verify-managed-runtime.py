#!/usr/bin/env python3
"""Verify generic Runner lifecycle in an owned bundle/private tmux socket.

Requires a freshly built DevPilotCore Debug static library. Uses finite temporary
Node/Python listeners on dynamically selected ports, never production services.
"""

import argparse
import json
import os
from pathlib import Path
import platform
import shutil
import socket
import subprocess
import sys
import time
import uuid


def available_port():
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    if port == 3080:
        return available_port()
    return port


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output-dir", type=Path, default=root / "build/evidence/managed-runtime"
    )
    args = parser.parse_args()
    products = root / "Packages/DevPilotCore/.build/out/Products/Debug"
    if not (products / "libDevPilotCore.a").is_file():
        parser.error("Build DevPilotCore Debug static library first.")
    tmux = shutil.which("tmux")
    node = shutil.which("node")
    if not tmux or not node:
        parser.error("The isolated integration requires tmux and Node.")
    stage = root / "build" / ("ManagedRuntime-" + uuid.uuid4().hex)
    stage.mkdir(mode=0o700)
    app = stage / "Fixture.app"
    host = app / "Contents/MacOS/MacDevPilot"
    runner = app / "Contents/Helpers/DevPilotRunner"
    host.parent.mkdir(parents=True)
    runner.parent.mkdir(parents=True)
    headers = root / "Packages/DevPilotCore/.build/checkouts/Yams/Sources/CYaml/include"
    common = [
        "xcrun",
        "swiftc",
        "-swift-version",
        "6",
        "-warnings-as-errors",
        "-target",
        platform.machine() + "-apple-macos14.0",
        "-I",
        str(products),
        "-L",
        str(products),
        "-lDevPilotCore",
        "-I",
        str(headers),
        "-Xcc",
        "-fmodule-map-file=" + str(headers / "module.modulemap"),
    ]
    subprocess.run(
        common + [str(root / "Tools/DevPilotRunner/main.swift"), "-o", str(runner)],
        check=True,
    )
    subprocess.run(
        common
        + [
            "-parse-as-library",
            str(root / "Tests/ManagedRuntimeHarness/ManagedRuntimeHarness.swift"),
            "-o",
            str(host),
        ],
        check=True,
    )
    for executable in [host, runner]:
        subprocess.run(
            ["codesign", "--force", "--sign", "-", "--timestamp=none", str(executable)],
            check=True,
        )
    # A same-UID process at the socket is not the expected bundled host.
    attack_id = str(uuid.uuid4())
    attack_directory = Path(f"/private/tmp/dp-{os.getuid()}-{attack_id}")
    attack_directory.mkdir(mode=0o700)
    attack_path = attack_directory / "s"
    try:
        with socket.socket(socket.AF_UNIX) as server:
            server.bind(str(attack_path))
            attack_path.chmod(0o600)
            server.listen(1)
            server.settimeout(3)
            intruder = subprocess.Popen(
                [
                    str(runner),
                    "--managed-launch",
                    attack_id,
                    "--socket",
                    str(attack_path),
                ],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            connection, _ = server.accept()
            with connection:
                connection.settimeout(3)
                assert connection.recv(1) == b"", (
                    "Runner accepted the untrusted same-UID host"
                )
            assert intruder.wait(timeout=3) == 64
    finally:
        attack_path.unlink(missing_ok=True)
        attack_directory.rmdir()
    (
        stage / "server.py"
    ).write_text("""import http.server, os, signal, sys, threading, time
assert sys.argv[3:] == [";", "$(touch INJECTION)"]
assert os.environ["FIXTURE_LITERAL"] == "$(unexpanded)"
assert "PNPM_HOME" not in os.environ
started = time.monotonic()
class Handler(http.server.BaseHTTPRequestHandler):
    def do_HEAD(self):
        self.send_response(204 if self.path == "/fixture" and time.monotonic() - started >= 1 else 503); self.end_headers()
    def log_message(self, *_): pass
server = http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), Handler)
server.timeout = 0.1
finish = time.monotonic() + 30
try:
    while time.monotonic() < finish and not os.path.exists(sys.argv[2]): server.handle_request()
except KeyboardInterrupt: pass
finally: server.server_close()
""")
    (stage / "server.js").write_text("""const http = require('http');
const fs = require('fs');
if (JSON.stringify(process.argv.slice(4)) !== JSON.stringify([';', '$(touch INJECTION)'])) process.exit(64);
if (process.env.FIXTURE_LITERAL !== '$(unexpanded)' || process.env.PNPM_HOME) process.exit(65);
const server = http.createServer((req, res) => { res.writeHead(req.url === '/fixture' ? 204 : 404); res.end(); });
server.listen(Number(process.argv[2]), '127.0.0.1');
const check = setInterval(() => { if (fs.existsSync(process.argv[3])) finish(); }, 100);
const timeout = setTimeout(finish, 30000);
function finish() { clearInterval(check); clearTimeout(timeout); server.close(() => process.exit(0)); }
process.on('SIGINT', finish);
""")
    ports = [available_port(), available_port()]
    while ports[0] == ports[1]:
        ports[1] = available_port()
    environment = {
        "PATH": "/opt/homebrew/bin:/usr/bin:/bin",
        "HOME": str(stage),
        "TMPDIR": str(stage),
        "LANG": "C",
    }
    try:
        result = subprocess.run(
            [
                str(host),
                str(stage),
                tmux,
                str(Path(sys.executable).resolve()),
                node,
                *map(str, ports),
            ],
            env=environment,
            capture_output=True,
            text=True,
            timeout=90,
        )
        if result.returncode:
            raise RuntimeError(
                f"Harness exit {result.returncode}: {result.stderr[-2000:]} (evidence {stage})"
            )
        report = json.loads((stage / "result.json").read_text())
        assert not report.pop("real-user-services-touched")
        assert all(report.values()), report
        report["real-user-services-touched"] = False
        report["same-uid-wrong-host-refused"] = True
        report["delayed-health-ready"] = True
        report["stage"] = str(stage)
        report["ports"] = ports
        destination = args.output_dir.resolve()
        destination.mkdir(parents=True, exist_ok=True)
        (destination / "result.json").write_text(json.dumps(report, indent=2) + "\n")
        print(json.dumps(report, indent=2))
    finally:
        for name in ["python", "node", "timeout"]:
            (stage / (name + ".release")).touch()
        # Finite fixture expiry also handles an interrupted host. No cleanup kill.
        time.sleep(0.2)


if __name__ == "__main__":
    main()
