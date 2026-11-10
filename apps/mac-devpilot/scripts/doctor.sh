#!/bin/bash
set -euo pipefail

if [[ $# -gt 0 ]]; then
  if [[ "$1" == "--help" && $# -eq 1 ]]; then
    printf '%s\n' 'Usage: doctor.sh — read-only tool discovery; never starts or stops services.'
    exit 0
  fi
  printf '%s\n' 'doctor.sh accepts only --help.' >&2
  exit 64
fi

python3 - <<'PY'
import json
import shutil
import subprocess
import sys

required_missing = False
for name, arguments, required in [
    ("sw_vers", [], True),
    ("xcodebuild", ["-version"], True),
    ("swift", ["--version"], True),
    ("colima", ["version"], False),
    ("tmux", ["-V"], False),
    ("pnpm", ["--version"], False),
    ("node", ["--version"], False),
]:
    executable = shutil.which(name)
    row = {"tool": name, "path": executable, "requiredForBuild": required}
    if executable is None:
        row.update(status="NOT_INSTALLED", exitCode=None)
        required_missing |= required
    else:
        try:
            result = subprocess.run([executable, *arguments], capture_output=True, text=True, timeout=20)
            row.update(status="AVAILABLE" if result.returncode == 0 else "ERROR", exitCode=result.returncode,
                       version=(result.stdout + result.stderr).strip()[:2048])
            required_missing |= required and result.returncode != 0
        except (OSError, subprocess.TimeoutExpired) as error:
            row.update(status="ERROR", exitCode=None, error=type(error).__name__)
            required_missing |= required
    print(json.dumps(row, ensure_ascii=False))
sys.exit(1 if required_missing else 0)
PY
