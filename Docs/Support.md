# LatexOCR Support

[简体中文](#简体中文) · [Privacy policy](Privacy.md)

[Report a problem or request a feature](https://github.com/yiyuanli939/LatexOCR/issues/new) · [Browse existing reports](https://github.com/yiyuanli939/LatexOCR/issues)

Please include your macOS version, LatexOCR version, model name and the steps that led to the problem. Reports are public. Leave out personal information, private documents and screenshots of your desktop.

## Getting started

LatexOCR requires a Mac with Apple silicon and macOS 15 or later. Install one model to begin. PaddleOCR-VL 1.8 8-bit is the smallest download at about 1.1 GB.

Press **Control–Command–M**, drag around one equation and release. Press **Esc** to cancel. When you see **Copied**, paste into your editor with **Command–V**. To check recognition without screen access, save this [sample equation](../Benchmarks/images/integral.png) and open it in LatexOCR.

## Common questions

- **No crosshair?** Check **Settings → Capture shortcut** for a conflict. In **System Settings → Privacy & Security → Screen & System Audio Recording**, allow LatexOCR and switch back to the app. If macOS asks you to reopen it, copy any unsaved edits first.
- **Wrong format?** Select a format beside **Copy**, then copy again. To change a rule, open **Settings → Smart Copy → App formats**.
- **Missing model?** In **Models**, download it again or import an unpacked folder matching a listed model. Choose **Restore defaults…** to check both PaddleOCR models and download missing or damaged files. This sets 8-bit as the primary model and BF16 for retries.
- **Window hidden?** Choose **ƒ(x) → Show LatexOCR** in the menu bar. **Command–M** hides the window and keeps the current result.

## 简体中文

[反馈问题或建议](https://github.com/yiyuanli939/LatexOCR/issues/new) · [查看已有反馈](https://github.com/yiyuanli939/LatexOCR/issues) · [隐私政策](Privacy.md#简体中文)

请写明 macOS 版本、LatexOCR 版本、模型名称和复现步骤。反馈内容公开可见，请勿附上个人信息、私人文档或桌面截图。

### 初次使用

需要搭载 Apple 芯片、运行 macOS 15 或更高版本的 Mac。先安装一个模型。PaddleOCR-VL 1.8 8-bit 的下载量最小，约 1.1 GB。

按 **⌃⌘M** 框选一个公式，松开鼠标即可识别。按 **Esc** 取消。看到「已复制」后，按 **⌘V** 粘贴到编辑器。没有录屏权限时，可以保存这张[示例公式图](../Benchmarks/images/integral.png)，再用 LatexOCR 打开。

### 常见问题

- **按快捷键没有反应？** 在「设置 → 截图快捷键」中检查是否冲突。前往「系统设置 → 隐私与安全 → 录屏与系统录音」允许 LatexOCR 录屏，再切回应用。如果系统要求重启应用，请先复制尚未保存的修改。
- **粘贴的格式不对？** 在「复制」旁选择格式后重新复制。要修改默认规则，请打开「设置 → 智能复制 → 按应用设置」。
- **模型被移除了？** 在「模型」页重新下载，或导入与列表中某款模型匹配的已解压文件夹。「恢复默认模型」会检查两款 PaddleOCR，补齐缺失或损坏的文件，将 8-bit 设为主模型、BF16 设为重试模型。
- **找不到窗口？** 在菜单栏选择「ƒ(x) → 显示 LatexOCR」。按 **⌘M** 可收起窗口，保留当前结果。
