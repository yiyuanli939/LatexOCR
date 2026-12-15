# OCR latency and memory

## 0.6.1 release verification

On December 15, 2026, Xcode 27.3 ran 75 tests on a 24 GiB M4 Pro
with macOS 27.2.1. All passed. Tests covered switching languages with
Settings open, retaining the current equation, and adapting pasteboard
formats without overwriting more recent clipboard content.

The following measurements use the command-line executable extracted from
the signed and notarized 0.6.1 ZIP (build 9). They exclude screen capture
and the preview window. The default PaddleOCR-VL 1.8 8-bit model matched
14 of 16 [fixtures](README.md) after normalization. The two differences
were the formatting of the condition in `piecewise` and the use of
`array` in place of `aligned`. The expressions and inequalities matched.
The median across the 16 timed cases was 250 ms and the 95th percentile
was 329 ms. This set is too small to estimate accuracy on new documents.

In a separate run, each model read the same integral six times in a fresh
process. Times are in milliseconds. Memory is in MiB. The peak includes
MLX allocations. The last column measures live MLX buffers immediately
after unloading, rounded to the nearest MiB.

| PaddleOCR-VL 1.8 | First read | Median of next five | Peak process footprint | MLX after unload |
| --- | ---: | ---: | ---: | ---: |
| 8-bit | 382 | 252 | 1876 | 0 |
| BF16 | 863 | 297 | 2551 | 0 |

## 0.5.0 verification scope

Tested on December 15, 2026 on a 24 GiB M4 Pro running macOS 27.2.1.
Xcode 27.3 ran all 63 XCTest cases without failures or skips. Tests exercised
six installed model configurations, native Paddle recognition with BF16
retry, image limits, stale capture callbacks, cancellation during model
switches, clipboard ownership, pressure during inference, and rendering.
Light and dark panel snapshots are stored as XCTest attachments.

In the installed app, pressing ⌃⌘M in the main window opened the selection
overlay. A second press cancelled it. The capture button and Escape also
worked. The Quit command closed the app. Model preferences survived restart.
The Developer ID signature and SHA-256 checksum were verified on the local
package. The executable extracted from it matched the installed executable.

Cross-application hot keys, multiple physical displays, a fresh screen
permission grant, machines with lower RAM and multi-hour usage still need
hardware coverage. Display changes, access denial and constrained-memory
decisions have automated tests. The local 0.5.0 package has no notarization
ticket.

## Repeat the measurement

Build a Release binary on an Apple silicon Mac. Install the models you want to
measure first. The profiler uses only bundled test images and installed weights.
It does not request screen access, read the clipboard, or download models.

```sh
make build
mkdir -p .build
app="$HOME/Library/Developer/Xcode/DerivedData/LatexOCR-local/Build/Products/Release/LatexOCR.app/Contents/MacOS/LatexOCR"
python3 Benchmarks/profile.py "$app" --save .build/profile-release.json
python3 Benchmarks/profile.py "$app" --model paddle --runs 36 \
  --case integral --case matrix --case dark-integral --save .build/profile-soak.json
```

The first command after setup runs one fresh process per installed model. Each
process reads the integral six times with the same engine. Use repeated
`--model` flags to select a subset. The second command alternates three crops
to exercise different image sizes and output lengths. For longer runs, raise
`--timeout` above the expected total seconds per model. Any missing result,
recognition error, or missing counter makes the runner exit unsuccessfully.

For direct CLI use, invoke the executable with
`--model paddle --profile IMAGE [IMAGE ...]`. It writes one JSON line per
image, followed by a final release sample. Successful records omit the input
path and expression. Raw memory counters are bytes.

## Reading the results

| Column | Meaning |
| --- | --- |
| Cold | First read in a new process, including image decode, model initialization, inference, and LaTeX cleanup. The OS disk and shader caches may already be warm. |
| Warm50 / Warm95 | Median and nearest-rank 95th percentile of subsequent reads, in milliseconds. Five warm samples give a rough comparison and the 95th percentile is simply the slowest. |
| Foot / Peak | macOS physical footprint at the last read and process high-water mark through that read, in MiB. |
| Delta | Change in process footprint from the first warm read to the last. Compare like-sized inputs before attributing this to retained memory. |
| Active / Cache | Live MLX buffers and recyclable MLX buffers after the last read, in MiB. |
| MLXmax | Peak live MLX allocation across the process, in MiB. |
| RelFoot / RelMLX | Physical footprint and active MLX buffers immediately after dropping the engine, synchronizing the GPU stream and clearing the MLX buffer cache. |

On Apple silicon, the MLX buffers and the process physical footprint overlap.
Adding the numbers double-counts memory. MLX reports allocator usage, which
excludes some driver and application allocations. The profiler obtains the
process footprint from Darwin's TASK_VM_INFO. The release sample deliberately
requests cleanup and can include framework caches or pending work.

These measurements isolate recognition. They exclude screen capture, editor
rendering, WebKit helpers, and overlapping model loads during a GUI retry.
For an idle-memory check in the app, capture an equation, retry with another
model, close the panel, and track the app and WebKit helpers in Activity Monitor
through the idle period. Repeat with the same crops. A growing steady-state
footprint over several identical cycles merits investigation. A high peak
alone cannot establish a leak. Use the [formula benchmark](README.md) to
check recognition quality separately.

## 0.5.0 development measurements

On December 15, 2026 the two profiler commands above ran on an M4 Pro with
24 GiB unified memory and macOS 27.2.1. All six models completed the six
integral reads. Each row represents one process. Latencies are in milliseconds
and all memory columns are in MiB.

| Model | Cold | Warm50 | Warm95 | Foot | Peak | Delta | Active | Cache | MLXmax | RelFoot |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| GLM-OCR 8-bit | 1134 | 233 | 237 | 1795 | 2121 | +6.5 | 1511 | 96 | 1905 | 1149 |
| GLM-OCR BF16 | 1283 | 331 | 334 | 2394 | 2729 | +1.4 | 2112 | 96 | 2506 | 1607 |
| Qwen3-VL 2B | 2540 | 737 | 758 | 2063 | 2935 | +11.3 | 1699 | 97 | 2638 | 1009 |
| Qwen3-VL 4B | 2415 | 1532 | 1755 | 3316 | 4046 | +1.8 | 2952 | 97 | 3893 | 1220 |
| PaddleOCR-VL 1.8 8-bit | 578 | 237 | 264 | 1328 | 1864 | −2.5 | 1040 | 96 | 1638 | 1035 |
| PaddleOCR-VL 1.8 BF16 | 833 | 279 | 315 | 2007 | 2548 | −7.8 | 1728 | 96 | 2327 | 1664 |

Paddle 8-bit had the lowest footprint and fastest first read. GLM 8-bit had
the shortest warm median. The Qwen 4B warm median increased from 1283 to
1532 ms versus the earlier run. Repeat both builds with the same harness
before attributing the difference to a code change. The earlier peak
measurement covered the entire process lifetime through exit.

In the separate 36-read Paddle 8-bit run, three fixtures alternated for
12 rounds. The first read took 639 ms. The remaining 35 reads had a median of
247 ms and a 95th percentile of 276 ms. Warm footprint ranged from 1320 to
1331 MiB, with a 1910 MiB process peak. From the first to the last warm read
of each fixture, footprint changed by −4.0 MiB for the integral, −0.4 MiB for
the matrix and +1.6 MiB for the dark integral. This short run tests reuse of
one model. It does not cover repeated loading or hours of use.

## Check memory after unloading

Immediately after teardown, the six isolated runs had 20–4080 bytes of active
MLX buffers and zero bytes of MLX cache. Their process footprints were still
1009–1664 MiB. The 36-read run showed 32 bytes active, zero cache and a
1076 MiB process footprint. One immediate sample cannot determine how much
memory remains after the process idles.

In mlx-swift 0.31.4, `Source/Cmlx/mlx/mlx/backend/metal/allocator.cpp`
decrements active bytes before releasing a Metal buffer. Clearing the cache
drains the allocator's recyclable buffers. Its 96 MiB target can be exceeded
by the last buffer added before the next allocation. The process-wide Metal
device in `device.cpp` also caches libraries and pipelines. These counters
alone cannot identify the owner of the remaining footprint.

To isolate repeated loads, keep one process alive with a single decoded
fixture. Repeat with `paddle-bf16` or `qwen-4b` to compare larger weights.

```sh
"$app" --model paddle --profile-cycles 10 Benchmarks/images/integral.png \
  > .build/profile-cycles.jsonl
```

Cycle 0 records a baseline. Each subsequent cycle loads a fresh engine,
recognizes once, drops the engine, synchronizes and clears the cache once.
Each `released` sample includes the target `delayMs` since that cleanup.
Compare the 500 ms reading across all ten cycles. The final cycle also
samples at 100, 2000 and 5000 ms to show delayed changes. Later samples
leave the GPU and cache alone. The peak counters cover the entire process.

Inspect `metalAllocated` (Metal device allocations), `resident` and
`compressed` alongside `footprint` and MLX, all in bytes. These measurements
overlap. If the 500 ms footprint rises steadily or stays high at five seconds,
use Instruments VM Tracker and Metal System Trace to locate retained regions
and compare with the GUI after its idle timer fires.

### Observed unloading times

The 0.5.0 Release build ran ten Paddle 8-bit cycles and three Qwen 4B cycles
on the same Mac. Values below are in MiB for each model's final cycle.
Footprint is sampled after recognition, immediately after the purge and at
the specified offsets. Metal columns use the device's currentAllocatedSize.

| Model | Read | 0 ms | 100 ms | 500 ms | 2 s | 5 s | Metal at read | Metal at 5 s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Paddle 8-bit | 1356.6 | 1147.5 | 284.7 | 215.0 | 107.2 | 107.2 | 1138.0 | 1.7 |
| Qwen 4B | 3372.8 | 2112.3 | 267.3 | 267.3 | 175.1 | 175.0 | 3057.3 | 9.3 |

Paddle's 500 ms sample ranged from 212.7 to 215.0 MiB over cycles 4–10.
The Metal allocations had already dropped to 1.7 MiB at the final 0 ms
sample. The process footprint fell more slowly. These CLI runs do not
establish long-term GUI memory use or rule out all leaks.

The separate 16-case regression run with the default Paddle model returned
14 normalized exact matches. The piecewise and aligned examples used
different LaTeX markup. The final signed ZIP was extracted to a fresh
directory and tested without an explicit model flag. It selected Paddle
8-bit, matched the same 14 cases, and took 240 ms at the median and 316 ms
at p95. That run excluded a 2252 ms warmup. This small typeset set does not
measure general OCR accuracy.

### App window checks

In the installed signed build, opening capture and cancelling with Escape
left the primary Paddle model warm. The Models pane reported 1259 MiB for
the app, 1040 MiB active in MLX and 96 MiB cached. After selecting **Free
memory** and allowing the counters to refresh, it reported 123 MiB, less
than 1 MiB and 0 MiB respectively.

In the final installed build, opening and cancelling a selection with ⌃⌘M
warmed Paddle. The Models pane stayed visible without user interaction.
Using the default two-minute idle policy, the app footprint fell from 1258
to 70 MiB, MLX active buffers from 1040 to less than 1 MiB, and MLX cache
from 96 to 0 MiB. The process used 0.21 seconds of CPU time across a
100-second sampling interval that included unloading. The app had not yet
rendered a formula in that session.

A separate Debug XCTest opened the integral fixture, rendered and edited it,
and switched to the Models pane. The app process measured 1418 MiB before
manual release and 273 MiB after 600 ms. Metal allocations dropped from
1145 MiB to 9 MiB. These readings include the test host and exclude separate
WebKit processes. Total system memory usage can be higher.

## Baseline for version 0.4.0

Measured on December 15, 2026 on a Mac with M4 Pro, 24 GiB unified memory and
macOS 27.2.1. The Developer ID signed, notarized release predates the profiler.
For each model, a new process recognized the same integral six times. All 36
reads returned an expression containing the integral result. Each row reports
one run. Use the numbers as a reference for this machine.

| Model | First read (ms) | Warm median (ms) | Peak physical footprint (MiB) |
| --- | ---: | ---: | ---: |
| GLM-OCR 8-bit | 1288 | 232 | 2259 |
| GLM-OCR BF16 | 1457 | 325 | 2903 |
| Qwen3-VL 2B | 1402 | 735 | 3198 |
| Qwen3-VL 4B | 3022 | 1283 | 4624 |
| PaddleOCR-VL 1.8 8-bit | 417 | 236 | 2025 |
| PaddleOCR-VL 1.8 BF16 | 605 | 276 | 2744 |

GLM-OCR and PaddleOCR-VL 8-bit had similar warm medians. On this run Paddle
8-bit had the shortest first read and lowest peak. The 4B model's peak was
about 4.5 GiB on its own, so retaining a second reader can consume substantial
additional memory. Exact paired-model usage requires a separate GUI measurement.

Reproduce one row with the original 0.4.0 executable in the shell variable
`app`. Change the slug to repeat with another model.

```sh
img=Benchmarks/images/integral.png
/usr/bin/time -l "$app" --model paddle --recognize "$img" "$img" "$img" "$img" "$img" "$img"
```

Take the first duration and the median of the remaining five JSON durations.
Divide the macOS time utility's “peak memory footprint” by 1,048,576 for MiB.
This lifetime peak can include work after the final read. The maximum
resident set has different accounting and can be substantially lower.
