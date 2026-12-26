import csv
from collections import defaultdict
from pathlib import Path
from statistics import median
from sys import argv


def report(path):
    samples = defaultdict(list)
    saved = {}
    with path.open() as source:
        for row in csv.DictReader(source):
            key = row["metric"]
            n = int(row["value"])
            samples[key].append(n)
            if key == "saved_of_20":
                saved[int(row["index"])] = n
    if len(samples["open_ns"]) != 36 or len(samples["search_ui_ns"]) != 36 or len(saved) != 5:
        raise ValueError(f"Incomplete profile in {path}")
    print(path.name)
    for name in ("load_10000", "cold_open", "open", "present", "search_ui", "capture_and_open", "reopen_after_idle"):
        ms = sorted(n / 1e6 for n in samples[name + "_ns"])
        if ms:
            end = f"  p95 {ms[(len(ms) * 95 - 1) // 100]:7.3f} ms" if len(ms) > 1 else ""
            print(f"  {name:<20} {len(ms):>2}x  median {median(ms):7.3f} ms{end}")
    for key, vals in samples.items():
        if key.endswith("_footprint") and len(vals) == 1:
            print(f"  {key[:-10]:<20} {vals[0] / 2**20:7.2f} MiB")
        if key.endswith("_cpu_ns"):
            base = key[:-7]
            print(f"  {base + ' CPU':<20} {100 * vals[0] / samples[base + '_wall_ns'][0]:7.3f}% of one core")
    print("  " + "    ".join(f"{k} ms {v}/20" for k, v in saved.items()))


for name in argv[1:]:
    report(Path(name))
