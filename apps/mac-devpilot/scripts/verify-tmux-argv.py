#!/usr/bin/env python3
"""Verify tmux argv semantics using only a private socket and finite test helpers.

This is a command-boundary experiment, not production Runner/lifecycle acceptance.
No shell commands, user services, real service ports, signals or kill commands run.
"""

import datetime
import json
import os
from pathlib import Path
import platform
import pwd
import subprocess
import sys
import tempfile
import time
import uuid


class VerificationFailure(Exception):
    pass


def require(condition, message):
    if not condition:
        raise VerificationFailure(message)


def tmux_path():
    for directory in ("/opt/homebrew/bin", "/usr/local/bin"):
        candidate = Path(directory) / "tmux"
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return candidate.resolve()
    raise VerificationFailure("tmux is unavailable in the explicit search directories")


class IsolatedTmux:
    def __init__(self, executable, root):
        self.root = root.resolve()
        self.deadline = time.monotonic() + 35
        self.socket = "devpilot-it-" + uuid.uuid4().hex
        self.prefix = [str(executable), "-f", "/dev/null", "-L", self.socket]
        username = pwd.getpwuid(os.getuid()).pw_name
        self.environment = {
            "HOME": str(self.root),
            "TMPDIR": str(self.root),
            "TMUX_TMPDIR": str(self.root),
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "USER": username,
            "LOGNAME": username,
            "LANG": "C",
            "LC_ALL": "C",
            "TERM": "xterm-256color",
        }
        self.fixture = (
            Path(__file__).resolve().parents[1]
            / "Tests/Fixtures/Runner/argv_fixture.py"
        )
        self.requests = []

    def run(self, *arguments, check=True):
        remaining = self.deadline - time.monotonic()
        require(remaining > 0, "isolated verification deadline exceeded")
        result = subprocess.run(
            [*self.prefix, *arguments],
            cwd=self.root,
            env=self.environment,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=min(3, remaining),
            check=False,
        )
        if check:
            require(result.returncode == 0, f"tmux {arguments[0]} failed")
        return result

    def start(self, name, arguments, suffix="", check=True):
        receipt = self.root / f"{name}{suffix}.json"
        release = self.root / f"{name}{suffix}.release"
        self.requests.append((name, receipt, release))
        result = self.run(
            "new-session",
            "-d",
            "-s",
            name,
            "-c",
            str(self.root),
            "--",
            sys.executable,
            "-I",
            str(self.fixture),
            str(receipt),
            str(release),
            *arguments,
            check=check,
        )
        return receipt, result

    def receipt(self, path):
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline:
            try:
                body = json.loads(path.read_text(encoding="utf-8"))
                require(body["uid"] == os.getuid(), "fixture UID changed")
                require(body["cwd"] == str(self.root), "fixture cwd changed")
                require(body["pid"] > 1, "fixture PID is invalid")
                return body
            except (FileNotFoundError, json.JSONDecodeError):
                time.sleep(0.025)
        raise VerificationFailure("fixture did not produce its receipt")

    def pane(self, name, receipt):
        result = self.run(
            "list-panes",
            "-t",
            "=" + name,
            "-F",
            "#{session_id}|#{session_name}|#{pane_id}|#{pane_pid}",
        )
        rows = result.stdout.strip().splitlines()
        require(len(rows) == 1, "expected one fixture pane")
        fields = rows[0].split("|")
        require(len(fields) == 4, f"unexpected pane query format: {rows[0]!r}")
        session_id, session_name, pane_id, pid = fields
        require(session_id.startswith("$"), "missing session id")
        require(session_name == name, "exact query selected another session")
        require(pane_id.startswith("%"), "missing pane id")
        require(
            int(pid) == receipt["pid"], "tmux pane PID is not the direct helper PID"
        )
        return fields

    def close(self):
        # Only fixture-owned private release files are written. Helpers also have a
        # 15-second natural deadline, including when receipt verification failed.
        self.deadline = time.monotonic() + 17
        for _, _, release in self.requests:
            release.touch(exist_ok=True)
        while time.monotonic() < self.deadline:
            result = self.run("-N", "list-sessions", check=False)
            if result.returncode == 1 and (
                "no server running" in result.stderr
                or "No such file or directory" in result.stderr
            ):
                return
            require(result.returncode == 0, "could not verify isolated server exit")
            time.sleep(0.05)
        raise VerificationFailure(
            "isolated fixtures did not finish before their deadline"
        )


def verify(tmux):
    checks = []
    sentinel = tmux.root / "must-not-exist"
    literal_arguments = [
        "two words",
        "$(touch " + str(sentinel) + ")",
        "quotes'\"remain",
        "$HOME",
        "literal;value",
        "*?[glob]",
        "",
    ]
    primary_path, _ = tmux.start("dp05-primary", literal_arguments)
    primary = tmux.receipt(primary_path)
    require(primary["arguments"] == literal_arguments, "literal argv was modified")
    require(not sentinel.exists(), "shell-shaped fixture argument was evaluated")
    primary_identity = tmux.pane("dp05-primary", primary)
    checks.extend(["literal argv", "no shell expansion", "direct helper pane PID"])

    tab_format = tmux.run(
        "list-panes", "-t", "=dp05-primary", "-F", "#{session_id}\t#{session_name}"
    ).stdout.rstrip("\n")
    require(
        tab_format == primary_identity[0] + "_dp05-primary",
        "literal TAB format behavior changed; review the parser contract",
    )
    checks.append("literal TAB format characters are sanitized by tmux")

    rejected_path, duplicate = tmux.start(
        "dp05-primary", ["duplicate"], suffix="-duplicate", check=False
    )
    require(duplicate.returncode != 0, "duplicate-name creation must fail")
    require(
        not rejected_path.exists(), "duplicate-name creation launched another helper"
    )
    require(
        tmux.pane("dp05-primary", primary) == primary_identity,
        "duplicate-name request changed the original fixture",
    )
    checks.append("duplicate-name refusal preserves original")

    prefix_path, _ = tmux.start("dp05-prefix-extra", ["prefix fixture"])
    prefix = tmux.receipt(prefix_path)
    prefix_identity = tmux.pane("dp05-prefix-extra", prefix)
    require(
        tmux.run("has-session", "-t", "=dp05-prefix", check=False).returncode == 1,
        "exact absent session unexpectedly matched a prefix",
    )
    require(
        tmux.run("has-session", "-t", "dp05-prefix", check=False).returncode == 0,
        "bare target no longer demonstrates documented prefix matching",
    )
    require(
        tmux.pane("dp05-prefix-extra", prefix) == prefix_identity,
        "read-only prefix probes changed the external fixture",
    )
    checks.extend(["exact versus prefix match", "external prefix fixture survives"])

    # A standalone semicolon belongs to tmux's own command-list grammar, even
    # though no shell runs. Probe with a harmless display command on our socket.
    marker = "DP05_SYNTHETIC_COMMAND_SEPARATOR"
    separator_path, separator = tmux.start(
        "dp05-separator", ["before", ";", "display-message", "-p", marker]
    )
    separator_receipt = tmux.receipt(separator_path)
    tmux.pane("dp05-separator", separator_receipt)
    require(separator_receipt["arguments"] == ["before"], "separator behavior changed")
    require(
        separator.stdout.strip() == marker, "tmux did not consume its command separator"
    )
    checks.append("standalone semicolon is a tmux separator")
    return checks


def main():
    if len(sys.argv) != 1:
        print("usage: verify-tmux-argv.py", file=sys.stderr)
        return 64
    started = datetime.datetime.now(datetime.timezone.utc).isoformat()
    os.umask(0o077)
    clock = time.monotonic()
    report = {"scope": "isolated tmux argv only", "startedAtUTC": started}
    try:
        executable = tmux_path()
        # A short private root also keeps the Unix socket path below macOS's limit.
        with tempfile.TemporaryDirectory(prefix="dp05-", dir="/tmp") as directory:
            root = Path(directory)
            os.chmod(root, 0o700)
            tmux = IsolatedTmux(executable, root)
            version = tmux.run("-V").stdout.strip()
            try:
                checks = verify(tmux)
            finally:
                tmux.close()
            checks.append("test helpers and isolated server exit naturally")
            report.update(
                {
                    "result": "PASS",
                    "tmuxVersion": version,
                    "tmuxPath": str(executable),
                    "socketName": tmux.socket,
                    "os": platform.mac_ver()[0],
                    "arch": platform.machine(),
                    "checksPassed": len(checks),
                    "checks": checks,
                    "standaloneSemicolon": "interpreted by tmux, not safe as raw argv",
                    "productionLifecycleVerified": False,
                }
            )
        code = 0
    except (
        OSError,
        ValueError,
        subprocess.SubprocessError,
        VerificationFailure,
    ) as error:
        report.update({"result": "FAIL", "error": str(error)})
        code = 1
    report["durationSeconds"] = round(time.monotonic() - clock, 3)
    print(json.dumps(report, indent=2))
    return code


if __name__ == "__main__":
    sys.exit(main())
