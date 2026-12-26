import csv
from pathlib import Path
from statistics import median
from sys import argv

root = Path(argv[1])
print("TIFF width  Variant     MiB  Peak MiB  Settled MiB  Save ms  Restore ms  Small ms  Preview ms")
for width in (1920, 3840, 5120):
    expected = None
    for mode in ("first", "current"):
        samples = []
        for path in sorted(root.glob(f"{width}-*-{mode}.csv")):
            with path.open() as handle:
                rows = list(csv.DictReader(handle))
            assert all(int(r["width"]) == width for r in rows)
            data = {r["phase"]: r for r in rows}
            assert "settled" in data
            n = int(data["fixture"]["bytes"])
            expected = n if expected is None else expected
            assert n == expected == int(data["restore"]["bytes"])

            def time(key):
                return median(int(r["ns"]) for r in rows if r["phase"] == key) / 1e6

            samples.append((n / 2**20, int(data["settled"]["peak"]) / 2**20,
                            int(data["settled"]["footprint"]) / 2**20, time("write"),
                            time("restore"), time("preview_76"), time("preview_900")))
        if len(samples) != 4:
            raise ValueError("Expected four separate launches per version and width")
        stats = list(map(median, zip(*samples)))
        print(f"{width:>10}  {mode:<7} {stats[0]:6.2f} {stats[1]:9.2f} {stats[2]:12.2f} "
              f"{stats[3]:8.2f} {stats[4]:11.2f} {stats[5]:9.2f} {stats[6]:11.2f}")
