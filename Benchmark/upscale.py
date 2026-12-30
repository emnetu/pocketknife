#!/usr/bin/env python3
"""Times each upscaling model on one 960 x 540 picture enlarged to 4K (3840 x 2160).

    Benchmark/upscale.py [--rounds N] [--models FOLDER] [--only fast,true,detail]

FOLDER is where the app keeps downloaded models. Models that aren't there are left out. The picture is made
here, the same one every time: the time depends on its size, not on what it shows. Each run is a fresh start of
the helper, the order is shuffled every round, and every timing goes to Benchmark/upscale.json.
"""
import argparse, glob, json, os, platform, random, statistics, subprocess, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(HERE)
args = argparse.ArgumentParser(); args.add_argument("--rounds", type=int, default=3); args.add_argument("--only", default="fast,true,detail")
args.add_argument("--models", default=os.path.expanduser("~/Library/Application Support/Pocketknife/Models")); args = args.parse_args()
W, H, OUT = 960, 540, (3840, 2160); rng = random.Random(20261229); helper = os.path.join(ROOT, "Vendor/upscaler/pkupscale")

def files(model):
    if model == "fast": return "realplksr", {"model": [os.path.join(ROOT, "Vendor/upscaler/fast.safetensors")]}
    folder, roles = os.path.join(args.models, model), ["transformer", "vae"] + (["prompt"] if model == "true" else [])
    return {"true": "seedvr2", "detail": "kandinsky-flash"}[model], {r: sorted(glob.glob(os.path.join(folder, r + "*.safetensors"))) for r in roles}
def ask(name): return subprocess.run(["sysctl", "-n", name], capture_output=True, text=True).stdout.strip()

models = [m for m in args.only.split(",") if all(files(m)[1].values())]
runs = {m: [] for m in models}
with tempfile.TemporaryDirectory() as folder:
    source, made = os.path.join(folder, "in.rgb"), os.path.join(folder, "out.rgb")
    with open(source, "wb") as f: f.write(bytes(v for y in range(H) for x in range(W) for v in ((x * 255 // W) ^ (y & 31), (y * 255 // H), ((x // 24 + y // 24) % 2) * 180 + 30)))
    for _ in range(args.rounds):
        for model in rng.sample(models, len(models)):
            family, parts = files(model); load = os.getloadavg()[0]; began = time.monotonic()
            r = subprocess.run([helper, json.dumps(dict(family=family, files=parts, input=source, width=W, height=H, output=made, toWidth=OUT[0], toHeight=OUT[1]))], capture_output=True, text=True, check=True)
            last = json.loads(r.stdout.strip().splitlines()[-1]); assert os.path.getsize(made) == OUT[0] * OUT[1] * 3
            runs[model].append({"seconds": round(time.monotonic() - began, 2), "peakGB": round(last["peak"] / 1e9, 2), "loadBefore": round(load, 2)}); print(model, runs[model][-1], flush=True)
result = {"mac": ask("machdep.cpu.brand_string"), "memoryGB": int(ask("hw.memsize")) // 2**30, "macOS": platform.mac_ver()[0], "from": [W, H], "to": OUT, "runs": runs,
          "median": {m: statistics.median(x["seconds"] for x in r) for m, r in runs.items()}}
json.dump(result, open(os.path.join(HERE, "upscale.json"), "w"), indent=1); print(result["median"])
