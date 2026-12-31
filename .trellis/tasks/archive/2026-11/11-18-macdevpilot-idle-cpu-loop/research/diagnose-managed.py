"""Bounded LLDB diagnosis of the already-built, isolated managed-runtime fixture.

No compilation, product edits, GUI actions, or production process/service actions.
Run only after live idle sampling finishes. All generated data stays in a fresh
0700 /private/tmp directory; fixture listeners self-expire after 30 seconds.
"""
import argparse
import json
import os
from pathlib import Path
import shutil
import signal
import socket
import subprocess
import sys
import tempfile


DRIVER = r'''
import json
from pathlib import Path
import subprocess
import lldb

CONFIG = __CONFIG__


def emit(value):
    print("MANAGED_DIAGNOSTIC " + json.dumps(value), flush=True)


def evaluate(frame, expression):
    options = lldb.SBExpressionOptions()
    options.SetLanguage(lldb.eLanguageTypeSwift)
    options.SetTimeoutInMicroSeconds(500000)
    options.SetIgnoreBreakpoints(True)
    options.SetUnwindOnError(True)
    value = frame.EvaluateExpression(expression, options)
    if value.GetError().Fail():
        return {"unavailable": value.GetError().GetCString()}
    return value.GetSummary() or value.GetValue() or {"type": value.GetTypeName()}


def run(debugger):
    debugger.SetAsync(False)
    target = debugger.CreateTarget(CONFIG["host"])
    if not target.IsValid():
        raise RuntimeError("Cannot create synthetic target")
    expressions = {
        555: ["scan.isStale", "String(describing: scan.result.scope)",
              "String(describing: scan.result.status)",
              'scan.result.issues.map { $0.rawValue }.joined(separator: ",")'],
        628: ["output.truncated", "output.outputIncomplete", "output.cleanupPending",
              "String(describing: output.termination)"],
        634: ["output.truncated", "output.outputIncomplete", "output.cleanupPending",
              "String(describing: output.termination)", "output.stderr.isEmpty"],
        180: ["submitted", "reason.rawValue"],
    }
    points = {}
    for line in expressions:
        breakpoint = target.BreakpointCreateByLocation(CONFIG["source"], line)
        points[breakpoint.GetID()] = line
        emit({"breakpoint_line": line, "locations": breakpoint.GetNumLocations()})
    if not all(target.FindBreakpointByID(i).GetNumLocations() for i in points):
        emit({"result": "UNAVAILABLE", "reason": "Missing source breakpoint debug locations"})
        return
    launch = lldb.SBLaunchInfo(CONFIG["arguments"])
    launch.SetEnvironmentEntries([k + "=" + v for k, v in CONFIG["environment"].items()], False)
    launch.SetWorkingDirectory(CONFIG["stage"])
    launch.SetLaunchFlags(launch.GetLaunchFlags() | lldb.eLaunchFlagStopAtEntry)
    error = lldb.SBError()
    process = target.Launch(launch, error)
    if error.Fail() or not process.IsValid():
        emit({"result": "UNAVAILABLE", "reason": "Synthetic launch failed", "error": error.GetCString()})
        return
    pid = process.GetProcessID()
    birth = subprocess.run(["/bin/ps", "-p", str(pid), "-o", "lstart="],
                           capture_output=True, text=True, check=True).stdout.strip()
    Path(CONFIG["stage"], "host-identity.json").write_text(json.dumps({"pid": pid, "birth": birth}))
    emit({"owned_synthetic_host_pid": pid})
    hit_count = 0
    for _ in range(13):
        if process.GetState() == lldb.eStateExited:
            break
        if process.GetState() != lldb.eStateStopped:
            emit({"unexpected_process_state": process.GetState()})
            break
        continuation_error = process.Continue()
        if continuation_error.Fail():
            emit({"continue_error": continuation_error.GetCString()})
            break
        for thread in process:
            if thread.GetStopReason() != lldb.eStopReasonBreakpoint:
                continue
            line = points.get(thread.GetStopReasonDataAtIndex(0))
            if line is None:
                continue
            hit_count += 1
            frame = thread.GetFrameAtIndex(0)
            # Whitelist scalars/enums only: never dump scan sockets, raw output,
            # service definitions, arguments, environment, or authorization data.
            values = {expression: evaluate(frame, expression) for expression in expressions[line]}
            stack = []
            for entry in list(thread)[:16]:
                location = entry.GetLineEntry()
                stack.append({"function": entry.GetDisplayFunctionName(),
                              "file": location.GetFileSpec().GetFilename(),
                              "line": location.GetLine()})
            emit({"hit": hit_count, "breakpoint_line": line, "values": values, "backtrace": stack})
    completed = process.GetState() == lldb.eStateExited
    result = {"result": "COMPLETED" if completed else "STOP_LIMIT",
              "host_exit": process.GetExitStatus() if completed else None,
              "breakpoint_hits": hit_count}
    if not completed:
        process.Kill()  # This SBProcess is exclusively the synthetic target we launched.
    Path(CONFIG["stage"], "diagnostic-result.json").write_text(json.dumps(result, indent=2) + "\n")
    emit(result)


def __lldb_init_module(debugger, _):
    run(debugger)
'''


def port():
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        return listener.getsockname()[1]


def cleanup_owned_host(stage, host):
    identity_path = stage / "host-identity.json"
    if not identity_path.is_file():
        return
    identity = json.loads(identity_path.read_text())
    pid = identity["pid"]
    result = subprocess.run(["/bin/ps", "-ww", "-p", str(pid), "-o", "lstart=,comm="],
                            capture_output=True, text=True)
    fields = result.stdout.strip()
    if fields.startswith(identity["birth"]) and fields.endswith(str(host)):
        try:
            os.kill(pid, signal.SIGKILL)  # Exact identity of this run's synthetic host only.
        except ProcessLookupError:
            pass


def main():
    repository = Path(__file__).resolve().parents[4]
    app_root = repository / "apps/mac-devpilot"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fixture", type=Path,
                        default=app_root / "build/ManagedRuntime-eea0de767cb941a9b701469563211dc9")
    parser.add_argument("--python", type=Path, default=Path(sys.executable))
    args = parser.parse_args()
    fixture = args.fixture.resolve()
    if fixture.parent != (app_root / "build").resolve() or not fixture.name.startswith("ManagedRuntime-"):
        parser.error("Fixture must be an existing ManagedRuntime-* directory in this app's build tree")
    host = fixture / "Fixture.app/Contents/MacOS/MacDevPilot"
    runner = fixture / "Fixture.app/Contents/Helpers/DevPilotRunner"
    for required in [host, runner, fixture / "server.py", fixture / "server.js", args.python]:
        if not required.is_file():
            parser.error("Missing fixture file: " + str(required))
    tmux, node = shutil.which("tmux"), shutil.which("node")
    if not tmux or not node:
        parser.error("tmux and Node are required for this synthetic fixture")
    stage = Path(tempfile.mkdtemp(prefix="dp-managed-diagnose-", dir="/private/tmp"))
    stage.chmod(0o700)
    for name in ["server.py", "server.js"]:
        shutil.copyfile(fixture / name, stage / name)
    ports = [port(), port()]
    while 3080 in ports or ports[0] == ports[1]:
        ports = [port(), port()]
    config = {
        "host": str(host), "stage": str(stage),
        "source": str(app_root / "Packages/DevPilotCore/Sources/DevPilotCore/ManagedTmuxController.swift"),
        "arguments": [str(stage), str(Path(tmux).resolve()), str(args.python.resolve()),
                      str(Path(node).resolve()), *map(str, ports)],
        "environment": {"PATH": "/opt/homebrew/bin:/usr/bin:/bin", "HOME": str(stage),
                        "TMPDIR": str(stage), "LANG": "C"},
    }
    driver = stage / "driver.py"
    driver.write_text(DRIVER.replace("__CONFIG__", repr(config)))
    commands = stage / "commands.lldb"
    commands.write_text('command script import "' + str(driver) + '"\nquit\n')
    print(json.dumps({"stage": str(stage), "ports": ports, "timeout_seconds": 85}), flush=True)
    try:
        with (stage / "lldb.txt").open("w") as output:
            result = subprocess.run(["/usr/bin/xcrun", "lldb", "-b", "-Q", "-s", str(commands)],
                                    stdout=output, stderr=subprocess.STDOUT, timeout=85)
        report = stage / "diagnostic-result.json"
        summary = json.loads(report.read_text()) if report.is_file() else {"result": "UNAVAILABLE"}
        print(json.dumps({"lldb_exit": result.returncode, "stage": str(stage), **summary}, indent=2))
        return 0 if result.returncode == 0 and summary.get("result") == "COMPLETED" else 2
    except subprocess.TimeoutExpired:
        print(json.dumps({"result": "TIMEOUT", "stage": str(stage)}), flush=True)
        return 124
    finally:
        for name in ["python", "node", "timeout"]:
            (stage / (name + ".release")).touch()
        cleanup_owned_host(stage, host)


if __name__ == "__main__":
    raise SystemExit(main())
