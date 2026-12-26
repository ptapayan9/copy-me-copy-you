import csv
from collections import defaultdict
from pathlib import Path
from statistics import median
from sys import argv


def p95(values):
    return sorted(values)[(len(values) * 95 - 1) // 100]


folder = Path(argv[1])
for seed in (73, 91483):
    measurements = defaultdict(lambda: defaultdict(list))
    reference = None
    for i, mode in enumerate(("first", "current", "current", "first"), 1):
        with (folder / f"{seed}-{i}-{mode}.csv").open() as handle:
            rows = list(csv.DictReader(handle))
        signature = []
        for row in rows:
            if row["mode"] != mode or int(row["ns"]) < (1 if row["task"].startswith("batch_") else 0):
                raise ValueError(row)
            signature.append(tuple(row[k] for k in ("task", "rows", "trial", "count", "signature")))
            if row["task"].startswith("batch_"):
                measurements[int(row["rows"]), row["task"]][mode].append(int(row["ns"]) / int(row["count"]))
        if reference is None:
            reference = signature
        if reference != signature or len(rows) != 2160:
            raise ValueError(f"Mismatched answers for {seed}/{i}")
    print(f"Seed {seed} • all {len(reference)} records agree across four passes")
    print("Rows  Task              First p50    Final p50     Ratio       First p95    Final p95    ns/search")
    for (n, task), samples in sorted(measurements.items()):
        a, b = samples["first"], samples["current"]
        if len(a) != 40 or len(b) != 40:
            raise ValueError("incomplete timing")
        print(f"{n:5d} {task:16s} {median(a):11.1f} {median(b):11.1f} {median(a) / median(b):10.2f}×   {p95(a):11.1f} {p95(b):11.1f}")
