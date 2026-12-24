"""Check scan.sh output against the fixed public or generated score manifests."""

import argparse
import csv
import hashlib
import itertools
import re
import subprocess
from collections import Counter
from pathlib import Path


def references(kind="public"):
    manifest = {"public": "scores.tsv", "independent": "independent.tsv"}[kind]
    with Path(__file__).with_name(manifest).open(encoding="utf-8") as stream:
        yield from csv.DictReader(stream, delimiter="\t")


def jump_orders():
    """Keep the original 71-order benchmark independently reproducible."""
    scores = {r["id"]: r for r in references()}
    orders = {}
    with Path(__file__).with_name("directions.tsv").open(encoding="utf-8") as stream:
        for item in csv.DictReader(stream, delimiter="\t"):
            name = item["id"]
            if name in orders or scores[name]["excluded"] != "jump":
                raise ValueError(f"Duplicate or ineligible jump score: {name}")
            last, fine = int(item["last_system"]), int(item["fine_system"])
            visits = list(map(int, item["order"].split(",")))
            if (
                last != int(scores[name]["systems"])
                or not 0 < fine < last
                or visits[-fine - 1 :] != [last, *range(1, fine + 1)]
            ):
                raise ValueError(f"Invalid return pass: {name}")
            orders[name] = item["order"]
    return orders


def fetch(directory, kind):
    """Download public references only on request. Never overwrite existing files."""
    directory.mkdir(exist_ok=True, parents=True)
    for item in references(kind):
        path = directory / (item["id"] + ".pdf")
        if path.exists():
            data = path.read_bytes()
        else:
            url = item["url"]
            if not url.startswith("https://www.mutopiaproject.org/ftp/"):
                raise ValueError(f"Unexpected source for {path.name}")
            data = subprocess.check_output(["curl", "-fsS", "--retry", "2", "--max-time", "30", url])
        if hashlib.sha256(data).hexdigest() != item["sha256"]:
            raise ValueError(f"Unexpected SHA-256 for {path.name}. Check its edition before scoring.")
        if not path.exists():
            with path.open("xb") as stream:
                stream.write(data)
    print(f"Verified all public PDF hashes in {directory}")


def generated(kind):
    if kind == "alpha":
        marks = {"plain": ("", ""), "span": ("S", "E"), "inner": ("S", "E"), "both": ("SB", "E")}
        for style, strings, width, pattern in itertools.product(
            ("paired", "score", "tab"), (4, 6), (760, 920, 1100, 1280, 1440), marks
        ):
            for row, signs in enumerate(marks[pattern], 1):
                yield f"{style}-{strings}-{width}-{pattern}-{row}", signs
    else:
        fonts = ("Leipzig", "Bravura", "Leland", "Gootville", "Petaluma")
        for font, lines, variant, pattern in itertools.product(fonts, (4, 5, 6), range(4), ("rep", "plain")):
            yield f"{font}-{lines}-{variant}-{pattern}", "SBE" if pattern == "rep" else ""


def results(path):
    found = {}
    with path.open(encoding="utf-8") as stream:
        for record in csv.reader(stream, delimiter="\t"):
            name, _, _, count, systems, rows, order, owners = record
            if name in found:
                raise ValueError(f"Duplicate reading for {name}")
            actual = re.sub("[^SBE]", "", rows)
            positions = [f"{i}{s}" for i, group in enumerate(systems.split(","), 1) for s in group if s in "SBE"]
            found[name] = (int(count), positions, actual, order, owners.split(",") if owners else [])
    return found


def evaluate(path, kind, details, include_jumps=False):
    readings = results(path)
    print(path)
    totals = Counter()
    groups = {}
    jumps = jump_orders() if include_jumps else {}
    jump_hits = 0
    if kind in ("public", "independent"):
        cases = [(r["set"], r["id"], int(r["systems"]), r["signs"].split(), r["order"]) for r in references(kind)]
    else:
        cases = [(kind, name, 1, ["1" + s for s in marks], "") for name, marks in generated(kind)]
    for group, name, expected_count, expected, order in cases:
        if name not in readings:
            raise ValueError(f"Missing {name} in {path}")
        count, positions, actual, played, owners = readings.pop(name)
        if name in jumps:
            order = jumps[name]
            jump_hits += int(order == played)
        expected_string = "".join(m[-1] for m in expected)
        # Count marks by system and class. Also check left-to-right order and
        # the actual row-level signs separately from the playback projection.
        a, b = Counter(positions), Counter(expected)
        correct = positions == expected and actual == expected_string and count == expected_count
        split = count == expected_count and len(set(owners)) == count
        if details and (not correct or not split or (order and order != played)):
            print(f"  {group}/{name}: signs {positions} vs {expected}, row signs {actual!r}, owners {owners}")
            if order and order != played:
                print(f"    played {played} vs {order}")
        scores = Counter(
            files=1,
            exact=correct,
            split=split,
            evaluated=bool(order),
            route=bool(order) and order == played,
            tp=sum((a & b).values()),
            fp=sum((a - b).values()),
            fn=sum((b - a).values()),
        )
        totals.update(scores)
        groups.setdefault(group, Counter()).update(scores)
    if readings:
        raise ValueError(f"Unexpected IDs in {path}: {sorted(readings)[:5]}")
    if jumps:
        print(f"  D.C. through Fine: {jump_hits}/{len(jumps)}")
    if len(groups) > 1:
        groups["all"] = totals
    for group, c in groups.items():
        route = f"  projected-order={c['route']}/{c['evaluated']}" if c["evaluated"] else ""
        print(
            f"  {group}  signs={c['exact']}/{c['files']}  TP={c['tp']} FP={c['fp']} FN={c['fn']}"
            f"  separate={c['split']}/{c['files']}{route}"
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fetch", type=Path, help="download and verify the public PDFs in this directory")
    parser.add_argument("--details", action="store_true", help="show mismatched file IDs and readings")
    parser.add_argument("--include-jumps", action="store_true", help="also score D.C. / Fine on the public editions")
    parser.add_argument("--kind", choices=("public", "independent", "alpha", "verovio"), default="public")
    parser.add_argument("readings", nargs="*", type=Path)
    args = parser.parse_args()
    if not args.readings and not args.fetch:
        parser.error("pass at least one scan TSV or --fetch DIR")
    if args.include_jumps and args.kind != "public":
        parser.error("--include-jumps applies to public scores only")
    if args.fetch:
        if args.kind not in ("public", "independent"):
            parser.error("--fetch only downloads public or independent scores")
        fetch(args.fetch, args.kind)
    for path in args.readings:
        evaluate(path, args.kind, args.details, args.include_jumps)


if __name__ == "__main__":
    main()
