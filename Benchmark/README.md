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
