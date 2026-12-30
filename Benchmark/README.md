# Benchmark

`Benchmark/run.py` builds the same 12,006 files every time (577 MB, about a fifth of them exact copies) and runs each tool on them in a shuffled order. `results.json` holds every timing.

Measured on 29 December 2026: Apple M3 Pro, macOS 26.2, warm disk cache, 7 rounds.

| Job | Tool | Median | Range |
| --- | --- | --- | --- |
| Find duplicates | Blood helper | 0.445 s | 0.305 to 0.681 s |
| | Swift scanner | 1.400 s | 1.192 to 1.442 s |
| | fdupes 2.5.2 | 2.221 s | 1.835 to 2.298 s |
| Measure folders | Blood helper | 0.038 s | 0.025 to 0.045 s |
| | `du -sk` | 0.049 s | 0.037 to 0.090 s |
| | Swift scanner | 0.147 s | 0.135 to 0.186 s |

Every tool found the same 1,725 groups and 4,569 files, and the same total size.

## What this does and doesn't show

- On this data the Blood helper found duplicates about 3 times as fast as our Swift scanner and about 5 times as fast as fdupes. For measuring folders its range overlaps `du`'s, so call that even.
- It isn't language against language. The Blood helper reads files in parallel and hashes with BLAKE3. The Swift scanner uses one thread and SHA-256, and fdupes uses one thread and MD5.
- Everything was already in memory. On a first scan the disk matters more, and that wasn't measured.
- The Mac was in normal use at the time, with other work running.

Run it yourself:

```bash
Scripts/build-blood.sh
swift build -c release --product ScanBench
Benchmark/run.py --fdupes "$(which fdupes)"
```

# Upscaling

`Benchmark/upscale.py` enlarges one 960 x 540 picture to 4K (3840 x 2160) with each model, starting the helper afresh every time, in a shuffled order. `upscale.json` holds every timing.

Measured on 29 December 2026: Apple M3 Pro with 18 graphics cores and 18 GB, macOS 27.3.1, on battery, 3 rounds.

| Model | Median | Range | Most memory held |
| --- | --- | --- | --- |
| Fast (RealPLKSR) | 3.2 s | 3.1 to 3.3 s | 1.0 GB |
| True to original (SeedVR2 3B, 4 bits) | 54.7 s | 53.9 to 54.9 s | 7.3 GB |
| Most detail (Kandinsky ImageSR 2.0 Flash, 4 bits) | 53.0 s | 52.5 to 55.9 s | 6.1 GB |

- The Mac was in normal use, with a few apps open. Earlier single runs, with more going on, took up to 63 seconds.
- Reading and saving the picture in the app isn't included. That adds about a second.
- A picture's time depends on its final size. "4K" sets the longest side, so a 4:5 portrait has 42% more to make than a 16:9 picture and takes that much longer.
- Only this Mac was measured. What the app says on others is worked out from the graphics power Apple publishes, until that Mac has run the model itself.

```bash
Scripts/build-upscaler.sh
Benchmark/upscale.py
```

It times the larger models only if you have downloaded them in the app.
