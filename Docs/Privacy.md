# LatexOCR Privacy Policy

[简体中文](#简体中文) · [Support](Support.md)

LatexOCR recognizes equations and renders previews on your Mac. It does not upload images, equations or clipboard contents. It has no account system, ads, analytics or tracking.

## Images and screen access

When you finish selecting a region, LatexOCR takes a still image of that area. It does not record video or audio. The current image stays in memory for comparison and retries. Quitting the app clears it. You can revoke access in **System Settings → Privacy & Security → Screen & System Audio Recording**. Opening or pasting an image still works.

## Clipboard and local storage

- **Clipboard.** Paste Image reads the image or file reference you choose to paste. Automatic copying is on by default. LatexOCR checks whether the clipboard changed before replacing its contents. Copied results are available to other apps through the system clipboard. Turn off automatic copying in **Settings** or copy something else to replace a result.
- **Smart Copy.** To choose a format, LatexOCR checks which app is active. Custom rules store app identifiers and formats on your Mac. It keeps no app-switching history. You can edit the rules or disable Smart Copy in **Settings**.
- **History.** History is off by default. If enabled, it stores up to 30 LaTeX formulas locally, without images. Choose **History → Clear history** or turn history off to delete them. This leaves the current result, clipboard and files you saved separately intact.
- **Models.** Model files stay on your Mac until you remove them in **Models**. Removing an imported model leaves your original folder intact.

## Network access and support

Model downloads and repairs request specific files from [Hugging Face](https://huggingface.co/privacy) and its delivery providers. You can also import a matching local folder. Once a model is installed, recognition works offline.

The Mac App Store edition gets updates from [Apple](https://www.apple.com/legal/privacy/). The GitHub edition uses Sparkle to check for and download updates from [GitHub](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement). You can disable these automatic checks in **Settings**. Download providers receive ordinary request information, such as your IP address and the requested file.

The developer has no server copy of your formulas to delete. For privacy questions, use [Support](Support.md). GitHub issues are public. Please leave out personal details and private images.

## 简体中文

LatexOCR 在 Mac 上识别公式、生成预览，不会上传图片、公式或剪贴板内容。应用无需账号，不含广告、使用统计或跟踪功能。

### 图片与录屏权限

完成框选后，LatexOCR 只截取选区内的一张静态图片，不录制视频或声音。当前图片保留在内存中，供你对照和重试，退出应用后清除。你可以在「系统设置 → 隐私与安全 → 录屏与系统录音」中撤销权限，之后仍能打开或粘贴图片。

### 剪贴板与本机存储

- **剪贴板**　选择「粘贴图像」时，应用会读取你粘贴的图片或文件路径。自动复制默认开启，写入前会检查剪贴板是否有变化。其他应用可通过系统剪贴板读取复制的结果。你可以在「设置」中关闭自动复制，或复制其他内容替换当前结果。
- **智能复制**　应用根据当前使用的程序选择复制格式。自定义规则在本机保存应用标识符和格式，不记录应用切换历史。你可以在「设置」中修改规则或关闭智能复制。
- **历史记录**　默认关闭。开启后，本机最多保留最近 30 条 LaTeX 源码，不保存原图。在「历史记录」中点「清空记录」，或关闭历史记录，即可删除这些源码。当前结果、剪贴板和另存的文件不受影响。
- **模型**　模型文件保存在本机，可在「模型」页移除。移除导入的模型会保留原始文件夹。

### 网络访问与联系

下载或修复模型时，应用会向 [Hugging Face](https://huggingface.co/privacy) 及其分发服务请求指定文件。你也可以从本地导入匹配的模型文件夹。安装好模型后，识别可以离线进行。

Mac App Store 版通过 [Apple](https://www.apple.com/legal/privacy/) 更新。GitHub 版通过 Sparkle 从 [GitHub](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) 检查和下载更新，可在「设置」中关闭自动检查。下载服务会收到 IP 地址、请求的文件名等常规网络请求信息。

开发者的服务器上没有你的公式副本。如有隐私问题，请通过[支持页面](Support.md#简体中文)联系。GitHub 讨论内容对外公开，请勿附上个人信息或私人图片。
