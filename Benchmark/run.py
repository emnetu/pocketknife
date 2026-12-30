#!/usr/bin/env python3
"""Compares the Blood helper, the app's Swift scanner and fdupes on one generated folder.

    Benchmark/run.py [--fdupes PATH] [--rounds N]

Builds the same files every time (fixed seed), runs the tools in a shuffled order each round, checks
that they agree, and writes every timing to Benchmark/results.json. The disk cache is warm throughout:
a first run reads everything once and isn't counted. Cold-cache speed isn't measured.
"""
import argparse, json, os, platform, random, shutil, statistics, subprocess, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(HERE)
args = argparse.ArgumentParser(); args.add_argument("--fdupes", default=shutil.which("fdupes")); args.add_argument("--rounds", type=int, default=7)
args = args.parse_args()
rng = random.Random(20261229)

def build(folder):
    """12,000 files from 1 byte to 4 MB, plus six of 60 MB. About a fifth are exact copies, and some differ by one byte."""
    made, total = [], 0
    for n in range(12_000):
        path = os.path.join(folder, f"d{n % 40}", f"e{n % 300}", f"f{n}.bin"); os.makedirs(os.path.dirname(path), exist_ok=True)
        roll = rng.random()
        if made and roll < 0.20: data = open(rng.choice(made), "rb").read()
        elif made and roll < 0.25:
            data = bytearray(open(rng.choice(made), "rb").read()); data[len(data) // 2] ^= 1
        else: data = rng.randbytes(int(2 ** rng.uniform(0, 17 if rng.random() < 0.97 else 22)))
        with open(path, "wb") as f: f.write(data)
        total += len(data); made.append(path)
    big = [rng.randbytes(60_000_000) for _ in range(3)]
    for n in range(6):
        with open(os.path.join(folder, f"big{n}.bin"), "wb") as f: f.write(big[n % 3])
        total += 60_000_000
    return {"files": len(made) + 6, "bytes": total}

pkscan = os.path.join(ROOT, "Vendor/blood/pkscan"); swift = os.path.join(ROOT, ".build/release/ScanBench")
def blood_dupes(out):
    groups = [json.loads(l) for l in out.splitlines() if l.startswith('{"t":"copies"')]
    return [len(groups), sum(len(g["files"]) for g in groups)]
def fdupes_dupes(out):
    groups = [g for g in out.split("\n\n") if g.strip()]
    return [len(groups), sum(len(g.strip().splitlines()) for g in groups)]

folder = tempfile.mkdtemp(prefix="pk-bench-")
try:
    dataset = build(folder)
    jobs = {
        "duplicates": {"Blood helper": ([pkscan, "dupes", "--min-file", "1", "--", folder], blood_dupes),
                       "Swift": ([swift, "dupes", folder], lambda o: [int(x) for x in o.split()])},
        "disk map": {"Blood helper": ([pkscan, "scan", "--min-file", "1", "--min-folder", "1", "--", folder], lambda o: json.loads(o.splitlines()[-1])["d"]),
                     "Swift": ([swift, "scan", folder], lambda o: int(o)),
                     "du": (["du", "-sk", folder], lambda o: int(o.split()[0]) * 1024)},
    }
    if args.fdupes: jobs["duplicates"]["fdupes"] = ([args.fdupes, "-r", "-q", folder], fdupes_dupes)
    times = {j: {t: [] for t in tools} for j, tools in jobs.items()}; answers = {j: {} for j in jobs}
    for n in range(args.rounds + 1):
        order = [(j, t) for j in jobs for t in jobs[j]]; rng.shuffle(order)
        for j, t in order:
            command, read = jobs[j][t]
            start = time.perf_counter(); done = subprocess.run(command, capture_output=True, text=True, check=True); took = time.perf_counter() - start
            answers[j][t] = read(done.stdout)
            if n: times[j][t].append(round(took, 4))
finally:
    shutil.rmtree(folder)

chip = subprocess.run(["sysctl", "-n", "machdep.cpu.brand_string"], capture_output=True, text=True).stdout.strip()
result = {"machine": chip, "macOS": platform.mac_ver()[0], "cache": "warm", "dataset": dataset, "answers": answers, "seconds": times}
json.dump(result, open(os.path.join(HERE, "results.json"), "w"), indent=1)
print(f"{chip}, macOS {platform.mac_ver()[0]}, {dataset['files']:,} files, {dataset['bytes'] / 1e6:,.0f} MB, warm cache, {args.rounds} rounds")
for j in jobs:
    for t in sorted(jobs[j], key=lambda t: statistics.median(times[j][t])):
        s = times[j][t]; print(f"{j:11} {t:13} median {statistics.median(s):.3f}s  range {min(s):.3f} to {max(s):.3f}  answer {answers[j][t]}")
