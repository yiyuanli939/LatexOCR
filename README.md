# LatexOCR

LatexOCR turns a picture of an equation into editable LaTeX on an Apple silicon Mac. Press **Control–Command–M**, drag around the equation, and paste the result. Recognition and rendering run on your Mac.

**[Download LatexOCR 0.4.0 for Mac (ZIP)](https://github.com/yiyuanli939/LatexOCR/releases/download/v0.4.0/LatexOCR-0.4.0-macOS-arm64-notarized.zip)** · Apple silicon · macOS 15 or later · [SHA-256](https://github.com/yiyuanli939/LatexOCR/releases/download/v0.4.0/LatexOCR-0.4.0-macOS-arm64-notarized.zip.sha256) · [Release notes](https://github.com/yiyuanli939/LatexOCR/releases/tag/v0.4.0)

This pre-release is signed with Developer ID and notarized by Apple. Choose the **-notarized.zip** file on the release page. The older ZIP has no notarization ticket.

此预发布版已通过 Apple 公证。请下载带 **-notarized.zip** 后缀的文件，解压后将 **LatexOCR.app** 拖入“应用程序”文件夹。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/preview-dark.png">
  <img src="Docs/preview.png" alt="An integral above its editable LaTeX, with the copied indicator" width="536">
</picture>

## Get started

1. Unzip the macOS release, move **LatexOCR.app** to Applications and open it. Start with GLM-OCR 8-bit (1.6 GB) or pick another local model. The app stays in the menu bar under the function symbol.
2. Click **Capture** or press **⌃⌘M**. For the first screen capture, allow LatexOCR under **System Settings → Privacy & Security → Screen & System Audio Recording**. Quit and reopen the app if macOS asks. Opening an image file and recognizing a clipboard image work without screen access.
3. Drag around a single equation on one display. Leave a small margin. Release to read the selected pixels. Press Escape, right-click, or use the shortcut again to cancel.
4. The panel appears beside your selection when space allows. Paste with **⌘V** when you see **Copied**. Compare **Original** and **Preview**, edit the source, and press **⌘Return** to copy changes. A warning, cancellation, or a newer clipboard item prevents automatic copying.

Use **Settings → General** to change the shortcut or hide the panel two seconds after a successful screen capture. Moving the pointer over the panel or clicking it keeps it open. Use the **ƒ(x)** menu to reopen it. If another utility already owns ⌃⌘M, choose another shortcut or quit the other utility. LatexOCR retries registration when it quits.

Close the panel to leave recognition available. Choose **Quit LatexOCR** in the **…** menu or the menu bar to exit.

## Choose a model

One download is enough. In **Settings → Models**, choose **First read** for new captures and **Retry with** for a second opinion. You can use the same model twice with different image settings. You can also change the first model from the capture panel.

| Model | Download | CLI identifier |
| --- | ---: | --- |
| [GLM-OCR 8-bit](https://huggingface.co/mlx-community/GLM-OCR-8bit) | 1.6 GB | `glm` |
| [GLM-OCR BF16](https://huggingface.co/mlx-community/GLM-OCR-bf16) | 2.2 GB | `glm-bf16` |
| [Qwen3-VL 2B, 4-bit](https://huggingface.co/mlx-community/Qwen3-VL-2B-Instruct-4bit) | 1.8 GB | `qwen` |
| [Qwen3-VL 4B, 4-bit](https://huggingface.co/mlx-community/Qwen3-VL-4B-Instruct-4bit) | 3.1 GB | `qwen-4b` |
| [PaddleOCR-VL 1.8 8-bit](https://huggingface.co/mlx-community/PaddleOCR-VL-1.8-8bit) | 1.1 GB | `paddle` |
| [PaddleOCR-VL 1.8 BF16](https://huggingface.co/mlx-community/PaddleOCR-VL-1.8-bf16) | 1.8 GB | `paddle-bf16` |

PaddleOCR-VL 1.8 8-bit is the smallest download. The BF16 version uses higher-precision weights. To compare them on the same screenshot, set **First read** to PaddleOCR-VL 1.8 8-bit and **Retry with** to PaddleOCR-VL 1.8 BF16.

Use **Retry** to read the same crop again. Open its menu to choose any installed model for just that crop. If the LaTeX differs, **Switch result** compares the two versions. Manual retries leave the clipboard alone until you click **Copy**.

When automatic retry is enabled, LatexOCR shows the first result while it checks questionable readings. Edit, copy, or press **Stop** to keep that result. When the selection looks like ordinary text, LatexOCR shows the original and skips the second pass. These checks can miss small but important differences, such as a missing minus sign.

## Output and privacy

- Choose plain LaTeX, inline Markdown math, or display Markdown math. The **…** menu also copies MathML and exports an editable Word equation as a DOCX. Word export uses the converter in a local installation of Microsoft Word in Applications.
- Optional history keeps the latest 30 formulas in a local JSON file. It starts off. Turning it off clears the file. Captures stay in memory and are never included in history.
- Models and history live under `~/Library/Application Support/LatexOCR/`. Model downloads use pinned Hugging Face revisions and SHA-256 checksums. The bundled KaTeX renderer works offline. No account, Python runtime, API key, or cloud OCR service is required.
- Recognition is optimized for cropped equations. Check signs, exponents, handwritten symbols and line breaks. A successful render or a similar layout cannot establish mathematical correctness. Review generated TeX before compiling it.

## Build from source

Use Apple silicon, macOS 15 or newer and Xcode with Swift 6.2 or newer. The project was tested with Xcode 26.3. Install the Metal toolchain if `xcrun metal --version` fails.

```sh
xcodebuild -downloadComponent MetalToolchain
make run
```

You can also open `LatexOCR.xcodeproj` in Xcode and run the LatexOCR scheme. The first build fetches the pinned Swift packages. The checked-in project is generated from `project.yml`. After adding Swift source files or changing the project specification, run `xcodegen generate`.

`make build` creates a locally signed app at `~/Library/Developer/Xcode/DerivedData/LatexOCR-local/Build/Products/Release/LatexOCR.app`. Keep the build directory outside synced Documents folders because sync metadata can interfere with code signing. The local build has no Developer ID signature or notarization.

## Command line and tests

```sh
make build
app="$HOME/Library/Developer/Xcode/DerivedData/LatexOCR-local/Build/Products/Release/LatexOCR.app/Contents/MacOS/LatexOCR"
"$app" --list-models
"$app" --download
"$app" --recognize Benchmarks/images/integral.png Benchmarks/images/matrix.png
"$app" --model qwen --download
"$app" --model qwen --recognize Benchmarks/images/integral.png
"$app" --model paddle --download
"$app" --model paddle --recognize Benchmarks/images/integral.png
"$app" --model paddle-bf16 --download
"$app" --model paddle-bf16 --recognize Benchmarks/images/integral.png
make test
make benchmark
```

The CLI emits one JSON object per image. It measures image decoding, preprocessing, inference and LaTeX cleanup. The GUI adds the preview, visual check, optional second pass and clipboard. The CLI defaults to `glm` regardless of the GUI preference. The older `--download-qwen` and `--recognize-qwen` commands still work.

The XCTest suite uses private pasteboards. Model integration tests skip when the corresponding weights are absent. Word tests require a local Word installation. The [benchmark](Benchmarks/README.md) contains 16 typeset cases plus a warmup and supports local comparison with saved Mathpix predictions. These small regression tests do not establish superiority over Mathpix.

## Implementation

- AppKit and [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) handle global shortcuts and selection. ScreenCaptureKit prepares the display list while you drag, then takes one image of the chosen rectangle at display resolution.
- GLM-OCR and Qwen3-VL run through [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm). PaddleOCR-VL 1.8 uses a native [MLX Swift](https://github.com/ml-explore/mlx-swift) implementation of the vision encoder, projector and ERNIE decoder, based on the [MLX-VLM reference](https://github.com/Blaizzy/mlx-vlm/tree/main/mlx_vlm/models/paddleocr_vl). Each crop starts a fresh prompt. The app can reuse the weights of the current first and retry models.
- A local WebKit view renders KaTeX with trusted commands disabled. A comparison of the ink layout at two scales helps rank alternative outputs. Edits are rendered without rewriting the user's input.
- Swift package licenses are in [ThirdPartyNotices.txt](Resources/ThirdPartyNotices.txt). KaTeX 0.19.1 includes its [license](Resources/KaTeX/LICENSE). Model weights are downloaded separately.
