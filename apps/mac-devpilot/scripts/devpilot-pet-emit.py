#!/usr/bin/env python3
"""Publish one external agent status snapshot for the MacDevPilot desktop pet.

The emitter is opt-in and read-only from the agent's point of view: it writes a
single small JSON file (``radar.v1.json``) inside MacDevPilot's private
application support directory and never touches any agent configuration. That keeps
the ``Q-11`` rule intact -- no silent edits to ``~/.claude`` / ``~/.codex`` /
``~/.hermes`` and no background process left behind.

The payload carries nothing but bounded metadata: a stable task id, an agent kind
and one of five states. Prompts, file paths, log lines, commands and secrets are
rejected by the argument grammar before anything is written.

Usage:
    devpilot-pet-emit.py --agent codex --task task_1 --state working
    devpilot-pet-emit.py --agent claude --state idle
    devpilot-pet-emit.py --clear
    devpilot-pet-emit.py --path /tmp/radar.v1.json --agent orca --state waitingOnHuman

Exit codes:
    0   snapshot written
    64  usage or validation error
    65  refused (symlink, unsafe path, payload too large)
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import sys
import time


SCHEMA_VERSION = 1
MAX_BYTES = 65_536
MAX_AGENTS = 64
MIN_TTL = 1
MAX_TTL = 600
DEFAULT_TTL = 120

AGENT_PATTERN = re.compile(r"^[a-z0-9_-]{1,24}$")
TASK_PATTERN = re.compile(r"^[A-Za-z0-9._-]{1,48}$")

STATE_IDLE = "idle"
STATES = ("idle", "working", "waitingOnHuman", "succeeded", "failed")
TOTAL_KEYS = ("working", "waitingOnHuman", "succeeded", "failed")

DEFAULT_RELATIVE_PATH = Path("Library/Application Support/MacDevPilot/AgentStatus/radar.v1.json")

EXIT_OK = 0
EXIT_USAGE = 64
EXIT_REFUSED = 65


class UsageError(Exception):
    """Invalid arguments (exit code 64)."""


class Refusal(Exception):
    """The write was refused for a safety reason (exit code 65)."""


class _Parser(argparse.ArgumentParser):
    """Argument parser that reports usage problems with the sysexits style code 64."""

    def error(self, message):  # noqa: D102 - argparse override
        self.exit(EXIT_USAGE, f"{self.prog}: error: {message}\n")


# --------------------------------------------------------------------------------------
# Path handling
# --------------------------------------------------------------------------------------


def default_path() -> Path:
    """Return the default snapshot location inside the user's application support dir."""
    return Path.home() / DEFAULT_RELATIVE_PATH


def resolve_target(raw: str | None) -> Path:
    """Resolve the caller supplied target path."""
    if raw is None:
        return default_path()
    return Path(raw).expanduser()


def ensure_parent(parent: Path) -> None:
    """Create the parent directory with mode 0700 and refuse symlinked parents."""
    if parent.is_symlink():
        raise Refusal(f"refusing to write through a symlinked parent directory: {parent}")
    if parent.exists():
        if not parent.is_dir():
            raise Refusal(f"parent path is not a directory: {parent}")
        return

    missing = []
    current = parent
    while not current.exists() and current != current.parent:
        missing.append(current)
        current = current.parent
    for directory in reversed(missing):
        try:
            os.mkdir(directory, 0o700)
        except FileExistsError:
            raise Refusal(f"parent directory disappeared while creating it: {directory}")
        os.chmod(directory, 0o700)


def assert_safe_target(target: Path) -> None:
    """Refuse symlinked or non-regular targets."""
    if target.is_symlink():
        raise Refusal(f"refusing to replace a symlinked target: {target}")
    if target.exists() and not target.is_file():
        raise Refusal(f"refusing to replace a non-regular file: {target}")


# --------------------------------------------------------------------------------------
# Payload
# --------------------------------------------------------------------------------------


def validate_agent(value: str) -> str:
    """Validate an agent kind such as ``codex`` or ``orca``."""
    if not AGENT_PATTERN.match(value):
        raise UsageError(
            f"invalid --agent {value!r}: expected lowercase letters, digits, '-' or '_' (1-24 chars)"
        )
    return value


def validate_task(value: str) -> str:
    """Validate a stable task id."""
    if not TASK_PATTERN.match(value):
        raise UsageError(
            f"invalid --task {value!r}: expected letters, digits, '.', '_' or '-' (1-48 chars)"
        )
    return value


def validate_state(value: str) -> str:
    """Validate one of the five supported agent states."""
    if value not in STATES:
        raise UsageError(f"invalid --state {value!r}: expected one of {', '.join(STATES)}")
    return value


def clamp_ttl(value: int) -> int:
    """Clamp the TTL into the supported window."""
    return max(MIN_TTL, min(MAX_TTL, value))


def load_agents(target: Path, now: float, ttl: int):
    """Load the currently published agents, dropping stale or malformed entries."""
    try:
        raw = target.read_bytes()
    except (FileNotFoundError, NotADirectoryError, IsADirectoryError):
        return []
    except OSError:
        return []
    if len(raw) > MAX_BYTES:
        return []
    try:
        payload = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return []
    if not isinstance(payload, dict) or payload.get("schemaVersion") != SCHEMA_VERSION:
        return []
    updated = payload.get("updatedAtUnix")
    if not isinstance(updated, (int, float)) or isinstance(updated, bool):
        return []
    if now - float(updated) > ttl:
        return []
    entries = payload.get("agents")
    if not isinstance(entries, list):
        return []
    cleaned = []
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        identifier = entry.get("id")
        kind = entry.get("kind")
        state = entry.get("state")
        if not isinstance(identifier, str) or not TASK_PATTERN.match(identifier):
            continue
        if not isinstance(kind, str) or not AGENT_PATTERN.match(kind):
            continue
        if state not in STATES:
            continue
        cleaned.append({"id": identifier, "kind": kind, "state": state})
    return cleaned


def build_payload(agents, ttl: int, overrides, now: float) -> dict:
    """Build the exact ``radar.v1.json`` document."""
    totals = {key: 0 for key in TOTAL_KEYS}
    for entry in agents:
        state = entry.get("state")
        if state in totals:
            totals[state] += 1
    for key, value in overrides.items():
        if value is not None:
            totals[key] = value
    return {
        "schemaVersion": SCHEMA_VERSION,
        "updatedAtUnix": now,
        "ttlSeconds": ttl,
        "agents": agents,
        "totals": totals,
    }


def encode_payload(payload: dict) -> bytes:
    """Serialise the payload and enforce the byte ceiling."""
    data = json.dumps(payload, indent=2, ensure_ascii=False).encode("utf-8") + b"\n"
    if len(data) > MAX_BYTES:
        raise Refusal(f"snapshot would be {len(data)} bytes, above the {MAX_BYTES} byte ceiling")
    return data


def write_snapshot(target: Path, data: bytes) -> None:
    """Atomically publish the snapshot with a 0600 temporary file in the same directory."""
    parent = target.parent
    ensure_parent(parent)
    assert_safe_target(target)

    temporary = parent / f".{target.name}.{os.getpid()}.{os.urandom(4).hex()}.tmp"
    descriptor = os.open(temporary, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    try:
        os.fchmod(descriptor, 0o600)
        with os.fdopen(descriptor, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        descriptor = -1
    finally:
        if descriptor != -1:
            os.close(descriptor)
            try:
                os.unlink(temporary)
            except FileNotFoundError:
                pass
    try:
        os.replace(temporary, target)
    except OSError:
        try:
            os.unlink(temporary)
        except FileNotFoundError:
            pass
        raise
    directory = os.open(parent, os.O_RDONLY)
    try:
        os.fsync(directory)
    except OSError:
        pass
    finally:
        os.close(directory)


# --------------------------------------------------------------------------------------
# CLI
# --------------------------------------------------------------------------------------


def build_parser() -> _Parser:
    """Build the command line parser."""
    parser = _Parser(
        prog="devpilot-pet-emit.py",
        description="Publish one external agent status snapshot for the MacDevPilot desktop pet.",
    )
    parser.add_argument("--agent", help="agent kind, e.g. codex / claude / orca / gemini / hermes")
    parser.add_argument("--task", help="stable task id (defaults to the agent name)")
    parser.add_argument(
        "--state",
        choices=list(STATES),
        help="agent state: idle, working, waitingOnHuman, succeeded or failed",
    )
    parser.add_argument("--path", help="override the snapshot path (useful for isolated testing)")
    parser.add_argument("--ttl", type=int, default=DEFAULT_TTL, help=f"TTL in seconds (1-{MAX_TTL})")
    parser.add_argument("--clear", action="store_true", help="publish an empty idle snapshot")
    parser.add_argument("--working", type=int, help="override the working total")
    parser.add_argument("--waiting", type=int, help="override the waitingOnHuman total")
    parser.add_argument("--succeeded", type=int, help="override the succeeded total")
    parser.add_argument("--failed", type=int, help="override the failed total")
    parser.add_argument("--print", action="store_true", help="print the published JSON to stdout")
    return parser


def collect_overrides(args) -> dict:
    """Map the aggregate override flags onto the totals keys."""
    overrides = {}
    for key, value in (
        ("working", args.working),
        ("waitingOnHuman", args.waiting),
        ("succeeded", args.succeeded),
        ("failed", args.failed),
    ):
        if value is None:
            continue
        if value < 0 or value > 9999:
            raise UsageError(f"invalid --{key} total {value}: expected 0-9999")
        overrides[key] = value
    return overrides


def run(args) -> int:
    """Execute the emitter with already validated arguments."""
    target = resolve_target(args.path)
    ttl = clamp_ttl(args.ttl)
    now = time.time()

    if args.clear:
        agents = []
    else:
        if not args.agent:
            raise UsageError("--agent is required unless --clear is used")
        if not args.state:
            raise UsageError("--state is required unless --clear is used")
        agent = validate_agent(args.agent)
        task = validate_task(args.task if args.task else args.agent)
        state = validate_state(args.state)
        agents = [entry for entry in load_agents(target, now, ttl) if entry["id"] != task]
        agents.append({"id": task, "kind": agent, "state": state})
        if len(agents) > MAX_AGENTS:
            agents = agents[-MAX_AGENTS:]

    payload = build_payload(agents, ttl, collect_overrides(args), now)
    data = encode_payload(payload)
    write_snapshot(target, data)
    if args.print:
        sys.stdout.write(data.decode("utf-8"))
    else:
        totals = payload["totals"]
        summary = " ".join(f"{key}={totals[key]}" for key in TOTAL_KEYS)
        sys.stdout.write(f"radar.v1.json updated: agents={len(agents)} {summary}\n")
    return EXIT_OK


def main(argv=None) -> int:
    """Entry point used by both the CLI and the unit tests."""
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return run(args)
    except UsageError as error:
        sys.stderr.write(f"devpilot-pet-emit.py: error: {error}\n")
        return EXIT_USAGE
    except Refusal as error:
        sys.stderr.write(f"devpilot-pet-emit.py: refused: {error}\n")
        return EXIT_REFUSED
    except OSError as error:
        sys.stderr.write(f"devpilot-pet-emit.py: error: {error}\n")
        return EXIT_REFUSED


if __name__ == "__main__":
    sys.exit(main())
