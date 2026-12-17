# LatexOCR

[English](README.md) · 简体中文

按 **⌃⌘M**（Control–Command–M），框选一个公式。识别完成后，按 **⌘V** 粘贴。识别和预览都在 Mac 上完成，下载模型后可以离线使用。

**[下载 Mac 版 0.6.6（ZIP）](https://github.com/yiyuanli939/LatexOCR/releases/download/v0.6.6/LatexOCR-0.6.6-macOS-arm64.zip)** · [SHA-256 校验值](https://github.com/yiyuanli939/LatexOCR/releases/download/v0.6.6/LatexOCR-0.6.6-macOS-arm64.zip.sha256) · [版本说明](https://github.com/yiyuanli939/LatexOCR/releases/tag/v0.6.6)

适用于搭载 Apple 芯片、运行 macOS 15 或更高版本的 Mac。应用已用 Developer ID 签名并通过 Apple 公证。

**如果你还在用 0.6.1 或更早版本**，请手动下载 0.6.6，退出 LatexOCR，再替换「应用程序」中的旧版。自动更新从 0.6.2 开始提供。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/preview-zh-dark.png">
  <img src="Docs/preview-zh.png" alt="LatexOCR 的积分公式预览和带美元符号的行内 LaTeX" width="592">
</picture>

## 安装与截图

1. 解压后将 **LatexOCR.app** 拖进「应用程序」，打开并下载一个模型。默认的 **PaddleOCR-VL 1.8 8-bit** 体积最小（1.1 GB）。
2. 按 **⌃⌘M**。如需授权，前往「系统设置 → 隐私与安全 → 录屏与系统录音」允许 LatexOCR 录屏。切回 LatexOCR 后，应用会重新检查权限。如果 macOS 提示退出并重新打开，请按提示操作。
3. 在同一块屏幕上框选一个公式，四周稍留空白。松开鼠标开始识别。
4. 看到「已复制」后，切回编辑器粘贴。按 **⌘1** 可以对照原图，尤其留意负号和上下标。如果改了 LaTeX，按 **⌘Return** 复制修改后的公式。

如果公式有警告，或者你在识别时复制了其他内容，LatexOCR 会跳过自动复制。

**复制原图（0.6.6）**　点「显示原图」或按 **⌘1**，再点「复制原图」或按 **⌘Return**。也可以点一下原图，按 **⌘C**。复制的 PNG 会保留截图或导入图片的背景和颜色。点「显示公式」或选择任一公式格式，就能继续复制公式。格式栏的「PNG」仍会生成透明背景的排版公式图。

**没有录屏权限时**，按 macOS 自带的 **⌃⇧⌘4** 框选公式，截图会复制到剪贴板。点菜单栏的 **ƒ(x) → 粘贴图像** 即可识别，也可以直接打开图片文件。

拖动窗口边缘或四角可以调整大小，公式预览和源码编辑区会一起变化。下次打开时会沿用上次调整的尺寸。选择 **ƒ(x) → 恢复默认窗口大小** 可以还原。

点右上角「…」旁的 **−**、点黄色按钮或按 **⌘M**，都能把窗口收进菜单栏，保留当前公式。选择 **ƒ(x) → 显示 LatexOCR** 可以回到这条公式。也可以直接按 **⌃⌘M** 框选下一条，按 **Esc** 取消框选。

如果快捷键冲突，可在「设置 → 截图快捷键」中更改。界面语言默认跟随系统。可在「设置 → 语言」里切换简体中文和英文，无需重启。

## 更新

默认情况下，LatexOCR 运行时会通过 Sparkle 每天检查一次更新。发现新版本后，应用会在后台自动下载，通常在你选择 **ƒ(x) → 退出 LatexOCR** 时安装。可以在「设置」中关闭自动更新。要手动检查，请在菜单栏的 **ƒ(x)** 或「设置」中选择「检查更新…」。

## 智能复制

智能复制默认开启。例如，从 PDF 截取公式后，切到 Obsidian 会得到行内公式，切到 Notion 则会得到不带美元符号的 LaTeX。你可以在识别时切换应用，也可以等到自动复制后再切换。

自动复制后的 30 秒内，只有第一次切换应用会调整格式。编辑公式、手动复制或复制其他内容后，格式就不再自动改变。

| 粘贴到 | 默认复制格式 |
| --- | --- |
| Notion 桌面版 | 纯 LaTeX。在 Notion 中按 **⌘⇧E** 或输入 `/math` 打开[公式编辑框](https://www.notion.com/help/math-equations)，再粘贴。 |
| Obsidian | 行内公式，例如 `$a^2$` |
| Typora | 行间公式，上下各一行 `$$` |
| TeXShop | 纯 LaTeX |
| Microsoft Word | MathML 文本 |
| Keynote、PowerPoint | 透明背景的黑色公式 PNG |
| 其他应用 | 你设置的默认格式，初始为纯 LaTeX |

在「设置 → 智能复制 → 按应用设置…」中，可以修改规则、添加应用，或关闭首次切换时的自动调整。规则按应用标识符匹配，同一浏览器的所有标签页共用一条规则，网页版 Notion 也一样。

识别后，在「复制」旁选择 **LaTeX、行内、行间、纯文本、MathML 或 PNG**。下方文本框显示实际复制的内容。「行内」给源码加上 `$…$`，「行间」在源码上下各加一行 `$$`。「纯文本」把公式转成 `E = mc²` 这样的文字，多行正文保留换行。选择 PNG 可查看透明背景和图片尺寸。

点「编辑源码」修改 LaTeX，再点「查看输出」核对结果。切换格式会保留编辑内容，无需重新识别。遇到无法转成纯文本的符号或排版，可以改用 LaTeX。开启自动复制后，只有剪贴板里仍是这条结果时，切换格式才会同步更新剪贴板。也可以点「复制」或按 **⌘Return**。

同一段中文在[行间模式](Docs/output-display-zh.png)下保留 `aligned` 环境和两行 `$$`。切到[纯文本](Docs/output-text-zh.png)，只复制正文和换行。

开启智能复制时，手动选择只对这条公式生效。点 PNG 旁的下拉箭头，可以为当前应用记住格式，也可以恢复智能复制。关闭智能复制时，所选格式会成为默认值。若「应用程序」中已安装 Microsoft Word，选择「导出 Word 公式…」即可利用 Word 自带的转换器生成含可编辑公式的 DOCX 文件。

## 模型与内存

在「模型」中选择主模型和重试模型。只安装了一个模型时，点「重试」会调整原图尺寸后重新识别。安装多个模型后，也可以从「重试」旁的菜单临时换一个模型，不影响默认设置。

- **恢复默认模型**会检查排在最前面的两款 PaddleOCR-VL 1.8，重新下载缺失或损坏的文件（最多 2.9 GB）。两款都装好后，用 8-bit 识别、BF16 重试。其他模型保留。
- **从本地导入**时，选择下表中一款模型的完整文件夹。权重、分词器和配置文件需与[指定版本](Sources/Engine/ModelStore.swift)一致，不能用符号链接。应用会复制文件，逐一通过 SHA-256 校验后再安装，原文件夹不变。
- 点模型右侧的**废纸篓**，确认后将本机副本移到废纸篓。移除主模型时会切换到其他已安装的模型。即使全部移除，当前公式仍可编辑和复制。想重新安装，点「下载」即可。

[使用帮助](Docs/Support.md#简体中文) · [隐私政策](Docs/Privacy.md#简体中文)

| 模型 | 下载大小 | 命令行名称 |
| --- | ---: | --- |
| [PaddleOCR-VL 1.8 8-bit](https://huggingface.co/mlx-community/PaddleOCR-VL-1.8-8bit) | 1.1 GB | `paddle` |
| [PaddleOCR-VL 1.8 BF16](https://huggingface.co/mlx-community/PaddleOCR-VL-1.8-bf16) | 1.8 GB | `paddle-bf16` |
| [GLM-OCR 8-bit](https://huggingface.co/mlx-community/GLM-OCR-8bit) | 1.6 GB | `glm` |
| [GLM-OCR BF16](https://huggingface.co/mlx-community/GLM-OCR-bf16) | 2.2 GB | `glm-bf16` |
| [Qwen3-VL 2B 4-bit](https://huggingface.co/mlx-community/Qwen3-VL-2B-Instruct-4bit) | 1.8 GB | `qwen` |
| [Qwen3-VL 4B 4-bit](https://huggingface.co/mlx-community/Qwen3-VL-4B-Instruct-4bit) | 3.1 GB | `qwen-4b` |

主模型默认空闲两分钟后从内存中卸载。可以在「设置 → 释放模型内存」中调整等待时间，也可以点「模型 → 释放内存」立即卸载，当前公式会保留。下次截图时会重新加载模型。

Apple 芯片的 CPU 和 GPU 共用内存。「模型」页的 MLX 用量和应用内存有重叠，直接相加会重复计算。详见[识别耗时与内存实测](Benchmarks/Performance.md)。

## 隐私

公式识别和内置的 KaTeX 预览都可离线使用。检查和下载应用更新只访问 GitHub。模型文件从 Hugging Face 单独下载，LatexOCR 会核对指定版本的 SHA-256 校验值。无需账号或 API 密钥。

历史记录默认关闭。开启后，应用会将最近 30 个 LaTeX 公式保存在 `~/Library/Application Support/LatexOCR/history.json`，截图只留在内存中。关闭历史记录会删除已保存的公式。模型文件也在同一目录下。

## 从源码构建

使用带有 Swift 6.2 或更高版本的 Xcode。若 `xcrun metal --version` 运行失败，请执行 `xcodebuild -downloadComponent MetalToolchain` 安装 Metal 工具链。

在仓库根目录运行 `make run`，或用 Xcode 打开 `LatexOCR.xcodeproj`，选择 LatexOCR 方案并运行。首次构建会下载 Swift 依赖包。本地构建使用临时签名（ad hoc）。

**LatexOCR Debug** 使用独立的偏好设置和录屏权限，不检查正式版更新。如果正式版已在运行，调试版会直接退出，避免抢占截图快捷键。测试调试版界面前，请先保存当前公式并退出正式版。单元测试和命令行工具可以照常运行。

[签名、公证和打包步骤（英文）](Docs/Distribution.md)

## 命令行与测试

```sh
make build
app="$HOME/Library/Developer/Xcode/DerivedData/LatexOCR-local/Build/Products/Release/LatexOCR.app/Contents/MacOS/LatexOCR"
"$app" --list-models
"$app" --model paddle --download
"$app" --model paddle --recognize Benchmarks/images/integral.png
make test
make benchmark
```

命令行默认使用 `paddle`，与图形界面的模型选择相互独立。`--recognize` 为每张图片输出一行 JSON。测试会跳过未安装的模型。[16 个样例的识别测试](Benchmarks/README.md)需要 Python 3.9 或更高版本。

## 许可证

[第三方组件声明](Resources/ThirdPartyNotices.txt) · [KaTeX 许可证](Resources/KaTeX/LICENSE)

各模型的许可条款见上表链接。仓库目前未单独提供 LatexOCR 源码的许可证文件。
