import SwiftUI
import UniformTypeIdentifiers
import KeyboardShortcuts

struct PreferencesView: View {
    @ObservedObject var model: Workspace
    @State private var metrics: [String: Int] = [:]
    @State private var confirmClear = false
    @State private var showFormats = false
    @State private var invalidApp = false
    @State private var editingApp: CopyApp?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if model.page == .models { models }
                else if showFormats { formats }
                // Native pop-up menus cache the titles of unchanged ForEach items.
                // Rebuild the settings controls in place when the language changes.
                else { general.id(model.language) }
            }.padding(.horizontal, 26).padding(.vertical, 15)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { model.refreshShortcut() }
        .onChange(of: model.page) { _, _ in showFormats = false }
        .alert(L("Select a different application", "请选择其他应用"), isPresented: $invalidApp) { Button(L("OK", "好")) {} }
        .confirmationDialog(L("Choose a copy format for ", "选择复制格式 · ") + (editingApp?.name ?? ""),
                            isPresented: Binding(get: { editingApp != nil }, set: { if !$0 { editingApp = nil } }),
                            titleVisibility: .visible, presenting: editingApp) { app in
            ForEach(FormulaFormat.allCases) { format in
                Button(format.title) { model.setRule(format, for: app) }
            }
            Button(L("Use default", "使用默认格式")) { model.setRule(nil, for: app) }
        }
        .task(id: model.page == .models && model.panelVisible) {
            guard model.page == .models, model.panelVisible else { return }
            model.refreshModelSizes()
            while !Task.isCancelled {
                metrics = ResourceMetrics.sample()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    @ViewBuilder private var general: some View {
        row(L("Language", "语言")) {
            Picker(L("Language", "语言"), selection: $model.language) {
                ForEach(AppLanguage.allCases, id: \.self) { language in
                    Text(language.title).tag(language)
                }
            }.labelsHidden().fixedSize()
        }
        row(L("Capture shortcut", "截图快捷键")) {
            KeyboardShortcuts.Recorder(for: .captureFormula) { _ in
                DispatchQueue.main.async { model.refreshShortcut() }
            }
            Button(L("Reset", "还原")) {
                KeyboardShortcuts.reset(.captureFormula)
                model.refreshShortcut()
            }
        }
        if model.conflict {
            Text(L("Another app uses \(model.shortcut). Quit it or record a different shortcut.", "\(model.shortcut) 已被其他应用占用。请换一个快捷键，或退出占用它的应用。"))
                .foregroundStyle(Ink.accent).font(.caption)
        }
        row(L("Default copy format", "默认复制格式")) {
            Picker(L("Default copy format", "默认复制格式"), selection: Binding(get: { model.smartCopy.fallback }, set: model.setDefaultFormat)) {
                ForEach(FormulaFormat.allCases) { option in Text(option.title).tag(option) }
            }.labelsHidden().fixedSize()
        }
        row(L("Smart Copy", "智能复制")) {
            Button(L("App formats…", "按应用设置…")) { showFormats = true }.disabled(!model.smartCopy.enabled)
            Toggle(L("Smart Copy", "智能复制"), isOn: Binding(get: { model.smartCopy.enabled }, set: model.setSmartCopy))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        toggle(L("Auto-copy results without warnings", "无警告时自动复制公式"), $model.autoCopy)
        toggle(L("Hide two seconds after copying a capture", "复制截图中的公式 2 秒后隐藏窗口"), $model.hideAfterCopy)
            .disabled(!model.autoCopy)
        toggle(L("Auto-retry LaTeX and preview errors", "LaTeX 或预览出错时自动重试"), $model.autoRetry)
        row(L("Release model memory", "释放模型内存")) {
            Picker(L("Release model memory", "释放模型内存"), selection: $model.lifetime) {
                ForEach(ModelResidency.Interval.allCases, id: \.self) { interval in
                    Text(interval.title).tag(interval)
                }
            }.labelsHidden().fixedSize()
        }
        row(L("Keep the last 30 formulas on this Mac", "在本机保留最近 30 个公式")) {
            Toggle(L("Save history", "保留历史记录"), isOn: Binding(get: { model.keepHistory }, set: { value in
                if !value && !model.history.items.isEmpty { confirmClear = true }
                else { model.keepHistory = value }
            })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                .confirmationDialog(L("Turn off history and delete saved formulas?", "关闭历史记录并删除已保存的公式？"), isPresented: $confirmClear) {
                    Button(L("Turn Off and Delete", "关闭并删除"), role: .destructive) { model.keepHistory = false }
                }
        }
        Text(L("Only LaTeX is saved. Images stay in memory. Turning history off deletes saved formulas.", "只保留 LaTeX 源码，不保存截图。关闭历史记录会删除已保存的公式。"))
            .font(.caption).foregroundStyle(Ink.quiet).padding(.top, 10).fixedSize(horizontal: false, vertical: true)
        #if !MAC_APP_STORE && !DEBUG
        UpdatePreferences(updates: model.updates).padding(.top, 15)
        #endif
        HStack(spacing: 20) {
            Link(L("Privacy policy", "隐私政策"), destination: URL(string: "https://github.com/yiyuanli939/LatexOCR/blob/main/Docs/Privacy.md")!)
            Link(L("Help and support", "使用帮助"), destination: URL(string: "https://github.com/yiyuanli939/LatexOCR/blob/main/Docs/Support.md")!)
        }.font(.caption).padding(.top, 14)
    }

    @ViewBuilder private var formats: some View {
        HStack(spacing: 8) {
            Button(L("Settings", "设置"), systemImage: "chevron.left") { showFormats = false }
            Spacer()
            Text(L("Smart Copy", "智能复制")).font(Ink.roman(21))
            Spacer()
            Button(L("Add app…", "添加应用…"), systemImage: "plus", action: addApp)
        }.frame(height: 35)
        toggle(L("Adapt on the first app switch", "首次切换应用时调整复制格式"), Binding(get: { model.smartCopy.followSwitch },
                                                         set: model.setFollowSwitch))
        Text(L("For 30 seconds after auto-copy, switching apps can update the format once. Copying anything else stops it.", "仅在自动复制后的 30 秒内生效。复制其他内容后，剪贴板不会再变动。"))
            .font(.caption).foregroundStyle(Ink.quiet).fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 7)
        Hairline()
        ForEach(model.smartCopy.apps) { app in
            HStack(spacing: 6) {
                Text(app.name).font(.system(size: 13, weight: .medium)).lineLimit(1).help(app.id)
                if app.id == "notion.id", model.smartCopy.rule(for: app) == .latex {
                    Text(L("⌘⇧E  or  /math", "⌘⇧E 或 /math")).font(.caption).foregroundStyle(Ink.quiet)
                        .help(L("Open an equation in Notion, then paste the LaTeX.", "在 Notion 中打开公式输入框，再粘贴 LaTeX。"))
                }
                Spacer()
                if model.smartCopy.overrides[app.id] != nil {
                    let preset = SmartCopy.presets.contains { $0.app.id == app.id }
                    Button(preset ? L("Reset", "还原") : L("Remove", "移除")) { model.resetRule(for: app) }
                        .accessibilityLabel((preset ? L("Reset ", "还原 ") : L("Remove ", "移除 ")) + app.name)
                }
                Menu {
                    Picker(app.name, selection: Binding(get: { model.smartCopy.rule(for: app) },
                                                        set: { model.setRule($0, for: app) })) {
                        Text(L("Use default", "使用默认格式")).tag(FormulaFormat?.none)
                        ForEach(FormulaFormat.allCases) { format in Text(format.title).tag(Optional(format)) }
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing: 6) {
                        Text(model.smartCopy.rule(for: app)?.title ?? L("Use default", "使用默认格式"))
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
                    }.font(.system(size: 12.5, weight: .medium))
                }.inkMenu().accessibilityLabel(L("Copy format for ", "复制格式 · ") + app.name)
                    .accessibilityValue(model.smartCopy.rule(for: app)?.title ?? L("Use default", "使用默认格式"))
                    .frame(minWidth: 140, minHeight: 29, alignment: .trailing)
            }.frame(height: 32)
            Hairline()
        }
        Text(L("Apps without a rule use the default format. All tabs of a browser share one rule.", "未设置的应用使用默认格式。同一浏览器的所有标签页共用一种格式。"))
            .font(.caption).foregroundStyle(Ink.quiet).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.title = L("Choose an app for Smart Copy", "选择使用智能复制的应用")
        panel.prompt = L("Add", "添加")
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let identifier = Bundle(url: url)?.bundleIdentifier,
              !identifier.isEmpty, identifier != Bundle.main.bundleIdentifier else {
            invalidApp = true
            return
        }
        let app = CopyApp(id: identifier, name: url.deletingPathExtension().lastPathComponent)
        editingApp = app
    }


    private func toggle(_ title: String, _ binding: Binding<Bool>) -> some View {
        row(title) {
            Toggle(title, isOn: binding).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }

    private func row<Control: View>(_ title: String, @ViewBuilder _ control: () -> Control) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 13))
                Spacer()
                control()
            }.frame(minHeight: 35)
            Hairline()
        }
    }

    @ViewBuilder private var models: some View {
        if model.ready {
            HStack(spacing: 22) {
                choice(L("Primary model", "主模型"), selection: Binding(get: { model.models.primary }, set: model.selectPrimary))
                choice(L("Retry with", "重试模型"), selection: Binding(get: { model.models.retry }, set: model.selectRetry), retry: true)
            }.disabled(model.job != nil).padding(.bottom, 12)
        }
        HStack {
            if model.modelOperation != nil {
                ModelProgress(model: model)
            } else {
                Text(model.restoredDefaults ? L("Defaults restored", "已恢复默认模型") : L("Model library", "本地模型"))
                    .inkCaption()
                Spacer(minLength: 2)
                ModelActions(model: model)
            }
        }.frame(minHeight: 33)
        Hairline()
        ForEach(ModelSelection.defaultModels, id: \.self) { reader in
            modelRow(reader)
            Hairline()
        }
        Text(L("Other models", "其他模型")).inkCaption().padding(.top, 12).padding(.bottom, 3)
        ForEach(ModelStore.Model.allCases.filter { !$0.isPaddle }, id: \.self) { reader in
            modelRow(reader)
            Hairline()
        }
        HStack(spacing: 12) {
            stat(L("App memory", "应用内存"), "footprint")
            stat(L("MLX active", "MLX 已用"), "mlxActive")
            stat(L("MLX cache", "MLX 缓存"), "mlxCache")
            Spacer(minLength: 0)
            Button(L("Free memory", "释放内存"), action: model.releaseMemory)
                .disabled(model.job != nil)
                .help(L("Unload the model. The next recognition loads it again.", "卸载模型，下次识别时重新加载。"))
        }.padding(.top, 12)
        Text(L("MLX uses shared memory included in app memory. Models download from Hugging Face.", "应用内存已包含 MLX 使用的共享内存。模型从 Hugging Face 下载。"))
            .font(.caption).foregroundStyle(Ink.quiet).padding(.top, 8).fixedSize(horizontal: false, vertical: true)
    }

    private func stat(_ label: String, _ key: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(Ink.quiet)
            Text(metrics[key].map { bytes in
                if bytes == 0 { return "0 MiB" }
                if bytes < 1 << 20 { return "< 1 MiB" }
                return String(format: "%.0f MiB", Double(bytes) / 1_048_576)
            } ?? "—")
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
        }.frame(minWidth: 84, alignment: .leading)
    }

    private func choice(_ title: String, selection: Binding<Workspace.Model>, retry: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).inkCaption()
            Menu {
                Picker(title, selection: selection) {
                    ForEach(model.models.installed, id: \.self) { reader in
                        Text(retry && reader == model.models.primary ? L("Same model, rescaled image", "沿用主模型，调整图像尺寸") : reader.title)
                            .tag(reader)
                    }
                }.pickerStyle(.inline)
            } label: {
                HStack(spacing: 6) {
                    Text(retry && selection.wrappedValue == model.models.primary ?
                         L("Same model, rescaled image", "沿用主模型，调整图像尺寸") : selection.wrappedValue.title)
                        .font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
                }.foregroundStyle(Ink.text).padding(.horizontal, 10).frame(height: 29).background(
                    RoundedRectangle(cornerRadius: 5).fill(Ink.soft).strokeBorder(Ink.line, lineWidth: 0.5)
                ).contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).accessibilityLabel(title)
                .accessibilityValue(selection.wrappedValue.title)

        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func modelRow(_ reader: ModelStore.Model) -> some View {
        let installed = model.models.installed.contains(reader)
        let size = model.modelSizes[reader] ?? 0
        let verified = model.verifiedModel == reader || (reader.isPaddle && model.restoredDefaults)
        return HStack(spacing: 8) {
            Image(systemName: installed ? "checkmark" : "arrow.down.to.line")
                .foregroundStyle(installed ? Ink.jade : Ink.quiet).font(.system(size: 12, weight: .medium))
                .frame(width: 15).accessibilityLabel(installed ? L("Installed", "已安装") : L("Available", "可下载"))
            Text(reader.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            if reader == .preferred {
                Text(L("Default", "默认")).font(.caption).foregroundStyle(Ink.jade)
            }
            Spacer(minLength: 0)
            Text(reader.sizeLabel).font(.system(size: 12).monospacedDigit()).foregroundStyle(Ink.quiet)
            Button(verified ? L("Verified", "已验证") : installed ? L("Verify", "验证") : L("Download", "下载")) {
                model.install(reader)
            }
            .disabled(model.job != nil)
            .accessibilityLabel((installed ? L("Verify ", "验证 ") : L("Download ", "下载 ")) + reader.title)
            .frame(width: 84, alignment: .trailing)
            Button { confirmRemoval(reader, size: size) } label: {
                Image(systemName: "trash").frame(width: 24, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Ink.quiet)
            .disabled(model.job != nil || size == 0).opacity(size == 0 ? 0 : 1)
            .accessibilityHidden(size == 0)
            .help(L("Move \(reader.title) to the Trash", "将 \(reader.title) 移到废纸篓"))
            .accessibilityLabel(L("Remove \(reader.title)", "移除 \(reader.title)"))
        }.frame(height: 35)
    }

    private func confirmRemoval(_ reader: Workspace.Model, size: Int64) {
        let bytes = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        let alert = NSAlert()
        alert.messageText = L("Remove \(reader.title)?", "移除 \(reader.title)？")
        var message = L("Move \(bytes) to the Trash. You can download this model again.",
                        "将 \(bytes) 的本地文件移到废纸篓。之后可以重新下载。")
        if model.models.primary == reader && model.models.installed.contains(reader) {
            if let next = model.models.installed.first(where: { $0 != reader }) {
                message += L(" \(next.title) will become the primary model.", "主模型将切换为 \(next.title)。")
            } else {
                message += L(" Install a model to recognize new images.", "再次识别前需要安装模型。")
            }
        }
        alert.informativeText = message
        alert.addButton(withTitle: L("Cancel", "取消")).keyEquivalent = "\r"
        alert.addButton(withTitle: L("Move to Trash", "移到废纸篓")).hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn { model.removeModel(reader) }
    }
}

struct ModelActions: View {
    @ObservedObject var model: Workspace
    @State private var confirmRestore = false

    var body: some View {
        HStack(spacing: 10) {
            Button(L("Import folder…", "从本地导入…"), systemImage: "folder") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.allowsMultipleSelection = false
                panel.resolvesAliases = false
                panel.prompt = L("Import", "导入")
                panel.message = L("Choose a complete folder for one listed model. Files are copied and verified on this Mac.",
                                  "请选择列表中某个模型的完整文件夹。应用会在本机复制并校验文件。")
                if panel.runModal() == .OK, let url = panel.url { model.importModel(from: url) }
            }
            Button(L("Restore defaults…", "恢复默认模型…"), systemImage: "arrow.counterclockwise") { confirmRestore = true }
                .alert(L("Restore both PaddleOCR models?", "恢复两款 PaddleOCR 模型？"), isPresented: $confirmRestore) {
                    Button(L("Restore", "恢复"), action: model.restoreDefaultModels)
                    Button(L("Cancel", "取消"), role: .cancel) {}
                } message: {
                    Text(L("Download missing or damaged files from Hugging Face (up to 2.9 GB). Use 8-bit as primary and BF16 for retries. Other models stay installed.",
                           "从 Hugging Face 重新下载缺失或损坏的文件（最多 2.9 GB）。恢复后用 8-bit 识别、BF16 重试。其他模型会保留。"))
                }
        }.disabled(model.job != nil)
    }
}

struct ModelProgress: View {
    @ObservedObject var model: Workspace
    var body: some View {
        if let operation = model.modelOperation {
            let title = operation.title(for: model.downloading)
            Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.88)
            if operation != .remove {
                ProgressView(value: model.progress).frame(minWidth: 44, maxWidth: 110).accessibilityLabel(title)
                Text(model.progress.formatted(.percent)).font(.caption.monospacedDigit())
                Button(L("Cancel", "取消"), action: model.cancelJob)
            }
        }
    }
}

struct HistoryView: View {
    @ObservedObject var model: Workspace
    @State private var confirm = false
    var body: some View {
        if !model.keepHistory || model.history.items.isEmpty {
            VStack(spacing: 12) {
                Text(model.keepHistory ? L("No saved equations", "暂无历史记录") : L("History is off", "历史记录已关闭")).font(Ink.roman(28))
                Text(model.keepHistory ? L("Your next saved formula will appear here.", "保存的公式会显示在这里。") :
                        L("Save the last 30 formulas on this Mac to use them again.", "开启后可在这台 Mac 上查看和复用最近 30 条公式。"))
                    .font(.system(size: 13)).foregroundStyle(Ink.quiet)
                Button(model.keepHistory ? L("Back to equation", "返回公式") : L("Open settings", "打开设置")) {
                    model.page = model.keepHistory ? .formula : .settings
                }.buttonStyle(InkButton(kind: .main)).padding(.top, 10)
            }
        } else {
            VStack(spacing: 0) {
                HStack {
                    Text(L("Saved equations", "历史记录")).font(Ink.roman(21))
                    Spacer()
                    Button(L("Clear history…", "清空记录…")) { confirm = true }
                        .confirmationDialog(L("Delete all saved formulas?", "删除所有已保存的公式？"), isPresented: $confirm) {
                            Button(L("Clear history", "清空记录"), role: .destructive, action: model.clearHistory)
                        }
                }.padding(.horizontal, 22).frame(height: 50)
                Hairline()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(model.history.items.enumerated()), id: \.offset) { i, latex in
                            Button { model.restore(latex) } label: {
                                HStack(spacing: 14) {
                                    Text("(\(i + 1))").font(Ink.roman(16)).foregroundStyle(Ink.accent)
                                        .frame(width: 29, alignment: .leading)
                                    Text(latex).font(.system(size: 13, design: .monospaced))
                                        .foregroundStyle(Ink.text).lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer()
                                    Image(systemName: "arrow.up.left")
                                }.frame(minHeight: 48).padding(.vertical, 3).contentShape(Rectangle())
                            }.disabled(model.job == .downloading)
                            Hairline()
                        }
                    }.padding(.horizontal, 16)
                }
            }
        }
    }
}

#if !MAC_APP_STORE
private struct UpdatePreferences: View {
    @ObservedObject var updates: AppUpdates

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Hairline()
            HStack {
                Text("LatexOCR " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                Button(updates.pending ? L("Update LatexOCR…", "更新 LatexOCR…") : L("Check for Updates…", "检查更新…"),
                       action: updates.check).disabled(!updates.canCheck)
            }
            Toggle(L("Check daily for updates", "每天自动检查更新"),
                   isOn: Binding(get: { updates.checks }, set: updates.setChecks))
            Toggle(L("Download updates and install on quit", "自动下载更新，退出时安装"),
                   isOn: Binding(get: { updates.checks && updates.downloads }, set: updates.setDownloads))
                .disabled(!updates.checks)
            Text(L("Updates come from GitHub. Models are downloaded separately.",
                   "应用更新来自 GitHub，识别模型单独下载。"))
                .font(.caption).foregroundStyle(Ink.quiet)
        }.font(.system(size: 13)).toggleStyle(.switch).controlSize(.small)
    }
}
#endif
