"""Read-only cumulative process CPU/RSS sampler; ps CPU time has 10 ms precision."""
import argparse
import csv
import datetime
import json
from pathlib import Path
import statistics
import subprocess
import time

parser = argparse.ArgumentParser()
parser.add_argument("pid", type=int)
parser.add_argument("output", type=Path)
parser.add_argument("--seconds", type=float, default=600)
args = parser.parse_args()
args.output.parent.mkdir(parents=True, exist_ok=True)


def read():
    result = subprocess.run(
        ["/bin/ps", "-ww", "-p", str(args.pid), "-o", "time=,rss=,stat=,lstart="],
        check=True, capture_output=True, text=True,
    ).stdout.split()
    parts = result[0].split(":")
    cpu = sum(float(x) * 60**i for i, x in enumerate(reversed(parts)))
    if "T" in result[2]:
        raise RuntimeError("Target is stopped; CPU measurement is invalid")
    return time.monotonic(), cpu, int(result[1]), " ".join(result[3:])


started_utc = datetime.datetime.now(datetime.timezone.utc).isoformat()
initial = previous = read()
samples = []
with args.output.open("w") as output:
    writer = csv.writer(output, lineterminator="\n")
    writer.writerow(["elapsed_s", "cpu_percent", "rss_kib", "cumulative_cpu_s"])
    while previous[0] - initial[0] < args.seconds:
        time.sleep(0.15)
        current = read()
        if current[3] != initial[3]:
            raise RuntimeError("PID identity changed")
        cpu = 100 * (current[1] - previous[1]) / (current[0] - previous[0])
        elapsed = current[0] - initial[0]
        samples.append((elapsed, cpu, current[2]))
        writer.writerow([round(elapsed, 4), round(cpu, 4), current[2], current[1]])
        output.flush()
        previous = current

edges = [s[0] for i, s in enumerate(samples) if s[1] >= 20 and (i == 0 or samples[i-1][1] < 20)]
intervals = [b-a for a, b in zip(edges, edges[1:])]
summary = {
    "pid": args.pid, "process_started": initial[3], "started_utc": started_utc,
    "duration_s": previous[0] - initial[0], "sample_count": len(samples),
    "cpu_mean_percent": 100 * (previous[1] - initial[1]) / (previous[0] - initial[0]),
    "cpu_peak_percent": max(s[1] for s in samples),
    "cpu_p95_percent": sorted(s[1] for s in samples)[int(len(samples)*0.95)],
    "rss_initial_kib": initial[2], "rss_final_kib": previous[2],
    "rss_peak_kib": max(s[2] for s in samples), "rise_edges_at_20_percent": len(edges),
    "rise_interval_median_s": statistics.median(intervals) if intervals else None,
    "method": "Delta cumulative process CPU / monotonic wall time; 0.15 s sleep; ps CPU time quantized to 10 ms; whole process bounds main-thread CPU",
}
args.output.with_suffix(".json").write_text(json.dumps(summary, indent=2)+"\n")
print(json.dumps(summary, indent=2))
