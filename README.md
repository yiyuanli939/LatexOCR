# LatexOCR

English · [简体中文](README.zh-CN.md)

Press **⌃⌘M** (Control–Command–M), drag around an equation, then paste with **⌘V**. Recognition and preview run on your Mac. Once you download a model, you can work offline.

**[Download 0.6.6 for Mac (ZIP)](https://github.com/yiyuanli939/LatexOCR/releases/download/v0.6.6/LatexOCR-0.6.6-macOS-arm64.zip)** · [SHA-256](https://github.com/yiyuanli939/LatexOCR/releases/download/v0.6.6/LatexOCR-0.6.6-macOS-arm64.zip.sha256) · [Release notes](https://github.com/yiyuanli939/LatexOCR/releases/tag/v0.6.6)

Requires Apple silicon and macOS 15 or later. Signed with Developer ID and notarized by Apple.

**Upgrading from 0.6.1 or earlier?** Download 0.6.6 manually, quit LatexOCR and replace the app in Applications. Automatic updates start with 0.6.2.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/preview-dark.png">
  <img src="Docs/preview.png" alt="LatexOCR showing an integral and its editable LaTeX source" width="592">
</picture>

## Install and capture

1. Unzip the download, move **LatexOCR.app** to Applications, then open it. Download one model. The default, **PaddleOCR-VL 1.8 8-bit**, is the smallest at 1.1 GB.
2. Press **⌃⌘M**. If prompted, allow LatexOCR in **System Settings → Privacy & Security → Screen & System Audio Recording**. Switch back to LatexOCR to recheck access. If macOS asks you to quit and reopen the app, follow that prompt.
3. Frame one equation on a single display, leaving a little space around it. Release the mouse button to start recognition.
4. When **Copied** appears, paste into your editor. Use **⌘1** to compare the preview with the original. Check minus signs and exponents, edit the LaTeX if needed, then press **⌘Return** to copy your changes.

Warnings and newer clipboard contents block automatic copying.

**Copy the original image (0.6.6)** — Click **Show original** or press **⌘1**, then click **Copy original** or press **⌘Return**. You can also click the image and press **⌘C**. This copies the screenshot or imported image as a PNG with its background and colors. Choose **Show formula** or a format to return to formula copying. The **PNG** format still produces a typeset equation with a transparent background.

**Without screen access**, use the macOS shortcut **⌃⇧⌘4** and drag around the equation to copy a screenshot. Choose **ƒ(x) → Paste Image** in the menu bar, or open an image file in LatexOCR.

Drag any edge or corner to resize the window. Both the preview and the source editor grow with it. LatexOCR remembers the size. To reset it, choose **ƒ(x) → Restore Default Window Size**.

Click **−** next to **…**, click the yellow window button or press **⌘M** to minimize to the menu bar. Your current formula stays in the panel. Choose **ƒ(x) → Show LatexOCR** to return to it, or press **⌃⌘M** to select another equation directly. Press **Esc** while selecting to cancel.

Change **Settings → Capture shortcut** if another app uses ⌃⌘M. The interface follows macOS by default. **Settings → Language** offers **System**, **English** and **简体中文**.

## Updates

By default, Sparkle checks for updates daily while LatexOCR is running. It downloads available updates in the background and normally installs them when you choose **ƒ(x) → Quit LatexOCR**. You can turn off automatic updates in **Settings**. To check manually, choose **Check for Updates…** in the **ƒ(x)** menu or in **Settings**.

## Smart Copy

Smart Copy is on by default. If you capture from a PDF, switch to your editor during recognition or within 30 seconds of automatic copying. The first switch after copying can update the format once. Editing the result, copying manually or copying something else stops that update.

| Destination | Clipboard format |
| --- | --- |
| Notion desktop | Plain LaTeX. Open an [equation](https://www.notion.com/help/math-equations) with **⌘⇧E** or `/math`, then paste. |
| Obsidian | Inline math, e.g. `$a^2$` |
| Typora | Display math with `$$` on separate lines |
| TeXShop | Plain LaTeX |
| Microsoft Word | MathML text |
| Keynote, PowerPoint | Black formula on a transparent PNG |
| Other apps | Your default format, initially plain LaTeX |

Use **Settings → Smart Copy → App formats…** to change a rule, add an app or turn off adaptation on the first switch. Rules use app identifiers. All tabs in a browser share one rule, including Notion on the web.

After recognition, select **LaTeX**, **Inline**, **Display**, **Text**, **MathML** or **PNG** beside **Copy**. The output pane shows what you’ll paste. **Inline** wraps the source in `$…$`. **Display** puts `$$` on separate lines above and below it. **Text** converts math to readable Unicode, such as `E = mc²`, and preserves line breaks in aligned text. **PNG** previews the transparent image and shows its pixel dimensions.

Use **Edit LaTeX** to change the source, then **Show output** to check the result. Switching formats keeps your edits and doesn’t rerun recognition. If a symbol or layout can’t be converted to plain text, use LaTeX. With auto-copy on, switching formats updates the clipboard only while it still holds the copied result. Otherwise, click **Copy** or press **⌘Return**.

With Smart Copy on, the choice applies to the current result. Use the down arrow beside **PNG** to save a rule for the app or return to Smart Copy. With Smart Copy off, your selection becomes the default. **Export Word Equation…** creates an editable DOCX using the converter in Microsoft Word installed in Applications.

## Models and memory

In **Models**, choose a primary model and a model for retries. With one model installed, **Retry** rescales the same crop. With several, the menu beside **Retry** lets you try another model without changing your defaults.

- **Restore defaults…** checks PaddleOCR-VL 1.8 8-bit and BF16, downloads missing or damaged files (up to 2.9 GB), then sets 8-bit as primary and BF16 for retries. Other models stay installed.
- **Import folder…** copies a complete, unpacked folder for one of the models below. Use regular files from the [pinned revision](Sources/Engine/ModelStore.swift), including the tokenizer and configuration. The app verifies SHA-256 before replacing its copy. It leaves your source folder alone.
- The **Trash** button removes the local copy after confirmation. If you remove the primary model, LatexOCR switches to another installed model. With none installed, you can still edit and copy the current result. Choose **Download** to reinstall.

[Help and support](Docs/Support.md) · [Privacy policy](Docs/Privacy.md)

| Model | Download | CLI name |
| --- | ---: | --- |
| [PaddleOCR-VL 1.8 8-bit](https://huggingface.co/mlx-community/PaddleOCR-VL-1.8-8bit) | 1.1 GB | `paddle` |
| [PaddleOCR-VL 1.8 BF16](https://huggingface.co/mlx-community/PaddleOCR-VL-1.8-bf16) | 1.8 GB | `paddle-bf16` |
| [GLM-OCR 8-bit](https://huggingface.co/mlx-community/GLM-OCR-8bit) | 1.6 GB | `glm` |
| [GLM-OCR BF16](https://huggingface.co/mlx-community/GLM-OCR-bf16) | 2.2 GB | `glm-bf16` |
| [Qwen3-VL 2B 4-bit](https://huggingface.co/mlx-community/Qwen3-VL-2B-Instruct-4bit) | 1.8 GB | `qwen` |
| [Qwen3-VL 4B 4-bit](https://huggingface.co/mlx-community/Qwen3-VL-4B-Instruct-4bit) | 3.1 GB | `qwen-4b` |

The primary model unloads after two idle minutes by default. Change the interval in **Settings → Release model memory** or choose **Models → Free memory** to unload it immediately and keep the current formula. The next capture reloads the weights.

Apple silicon shares memory between the CPU and GPU. Adding the MLX counters to app memory would count some allocations twice. See [latency and memory measurements](Benchmarks/Performance.md).

## Privacy

Recognition and the bundled KaTeX preview work offline. App update checks and downloads use GitHub only. Model files download separately from Hugging Face at pinned revisions, and LatexOCR verifies their SHA-256 checksums. No account or API key is required.

History is off by default. If enabled, it saves up to 30 LaTeX formulas in `~/Library/Application Support/LatexOCR/history.json`. Screenshots stay in memory. Turning history off deletes the saved formulas. Model files live in the same support directory.

## Build from source

Use Xcode with Swift 6.2 or later. If `xcrun metal --version` fails, install the Metal toolchain with `xcodebuild -downloadComponent MetalToolchain`.

Run `make run` from the repository root, or open `LatexOCR.xcodeproj` and run the LatexOCR scheme. The first build fetches Swift packages. Local builds use an ad hoc signature.

**LatexOCR Debug** has separate preferences and screen recording permission. It skips update checks and exits if the release app is already running so they don’t compete for the capture shortcut. Save any edits and quit the release app before testing the Debug interface. Unit tests and command-line tools can run alongside it.

[How to sign, notarize and package the app](Docs/Distribution.md)

## Command line and tests

```sh
make build
app="$HOME/Library/Developer/Xcode/DerivedData/LatexOCR-local/Build/Products/Release/LatexOCR.app/Contents/MacOS/LatexOCR"
"$app" --list-models
"$app" --model paddle --download
"$app" --model paddle --recognize Benchmarks/images/integral.png
make test
make benchmark
```

The CLI defaults to `paddle` independently of the app setting. `--recognize` writes one JSON object per image. Model tests skip missing weights. The [16-case benchmark](Benchmarks/README.md) uses Python 3.9 or later.

## Licenses

[Third-party notices](Resources/ThirdPartyNotices.txt) · [KaTeX license](Resources/KaTeX/LICENSE)

See each model page for its license. This repository currently has no separate license file for the LatexOCR source.
