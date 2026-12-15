# Formula recognition benchmark

Run the checked-in PNGs through one LatexOCR process with Python 3.9 or later.
From the repository root, point the runner at the executable inside the built app.

```sh
make build
mkdir -p .build
app="$HOME/Library/Developer/Xcode/DerivedData/LatexOCR-local/Build/Products/Release/LatexOCR.app/Contents/MacOS/LatexOCR"
python3 Benchmarks/run.py "$app" --save .build/predictions.json
```

Change `Release` to `Debug` for a debug build. The runner uses only the Python
standard library. It calls `--recognize` on image files and needs no access to
your display or clipboard.

## Choose a model

Omit `--model` to use the app's default. To test another installed model,
replace `SLUG` below with its identifier from the model list.

```sh
"$app" --list-models
python3 Benchmarks/run.py "$app" --model SLUG --save .build/alternate.json --compare .build/predictions.json
```

The report names the selected model. When you pass `--model`, the predictions
file also records the slug under `_model`. A later `--compare` run displays
that identifier and excludes it from scoring. Files saved without a model
selection keep the original case-only format.

## Read the results

The first image warms up the model. Its reported time is separate from the
median and nearest-rank p95 for the 16 scored cases. With 16 observations,
p95 is the slowest successful case. Total wall time covers the entire CLI run.
These timings do not include dragging a selection or interacting with a preview.

The runner compares LaTeX tokens after removing common math delimiters, spacing
commands, whitespace, `\left` and `\right`. It treats `\dfrac` and `\tfrac` as
`\frac` and ignores braces around single-token scripts. Review the printed
differences. Equivalent expressions can use different notation, such as
`pmatrix` versus an array inside parentheses. Whitespace changes in text can
also go undetected. A failed recognition counts as a mismatch, is excluded from
latency statistics, and produces a nonzero exit code.

The fixtures cover 11 distinct typeset equations and five variants with dark
backgrounds, reduced resolution, or both. The repeated formulas help isolate
these effects. This is a regression check. Handwriting, scans, unfamiliar
fonts and real screenshots need a larger, independently labeled evaluation.

## Compare saved predictions

Supply a JSON object with one LaTeX string for every scored ID in
[`cases.json`](cases.json). Use `null` for recognition failures. The keys are
PNG filenames without the extension, such as `scripts` and `dark-integral`.
The `--save` option writes this same format. Use a previous build's output or
independently collected Mathpix transcriptions of the **same** images.

```sh
python3 Benchmarks/run.py "$app" --compare .build/mathpix.json
```

The runner reads the comparison file locally and makes no API requests.

## Regenerate the fixtures

Only regeneration requires `pdflatex` (with standalone, amsmath, amssymb and
xcolor) and Poppler's `pdftoppm`. From the repository root, run
`python3 Benchmarks/render.py`. The trusted TeX source, resolution and dark
mode setting come from `cases.json`. The checked-in PNGs were generated with
TeX Live 2025 and Poppler 26.11. Rasterization may vary with tool versions.
