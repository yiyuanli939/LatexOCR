import SwiftUI
import UniformTypeIdentifiers

/// Use the Edit menu's copy: responder so a text selection still gets ⌘C
/// when the user moves back to the source editor.
struct OriginalImageSelection: NSViewRepresentable {
    let copyImage: () -> Void

    func makeNSView(context: Context) -> SelectionView { SelectionView() }

    func updateNSView(_ view: SelectionView, context: Context) {
        view.copyImage = copyImage
    }

    final class SelectionView: NSView {
        var copyImage: (() -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
        }

        @objc func copy(_ sender: Any?) { copyImage?() }

        override func menu(for event: NSEvent) -> NSMenu {
            let menu = NSMenu()
            menu.addItem(withTitle: L("Copy original image", "复制原图"),
                         action: #selector(copy(_:)), keyEquivalent: "").target = self
            return menu
        }
    }
}

struct WorkspaceView: View {
    static let size = CGSize(width: 592, height: 424)
    static let minimumSize = CGSize(width: 500, height: 370)
    @ObservedObject var model: Workspace
    @State private var firstDownload = ModelStore.Model.preferred
    @State private var dropping = false
    @State private var enlarged = false
    @State private var editingSource = false
    @Namespace private var underline
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            navigation
            Hairline()
            if let message = model.error { notice(message, isError: true) }
            Group {
                switch model.page {
                case .history: HistoryView(model: model)
                case .settings, .models: PreferencesView(model: model)
                case .formula:
                    if model.job == .downloading || (!model.ready && (!model.hasResult || model.atStart)) { setup }
                    else if model.job == .importing { busy(L("Opening image", "正在打开图像")) }
                    else if model.hasResult && !model.atStart { result }
                    else { start }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(\.locale, Locale(identifier: L("en", "zh-Hans")))
        .buttonStyle(InkButton())
        .frame(minWidth: Self.minimumSize.width, idealWidth: Self.size.width, maxWidth: .infinity,
               minHeight: Self.minimumSize.height, idealHeight: Self.size.height, maxHeight: .infinity)
        .background(Ink.paper).foregroundStyle(Ink.text).tint(Ink.jade)
        .ignoresSafeArea()
        .onExitCommand {
            if enlarged { enlarged = false }
            else if model.job != nil { model.cancelJob() }
            else if model.page != .formula { model.page = .formula }
            else { model.minimizeToMenuBar() }
        }
        .onChange(of: model.job) { _, job in
            if job != nil { enlarged = false; editingSource = false }
        }
        .onChange(of: model.format) { _, _ in
            editingSource = false
            enlarged = false
            if model.preview != nil { model.showOriginal = false }
        }
        .onChange(of: model.atStart) { _, _ in editingSource = false }
        .onChange(of: model.page) { _, _ in editingSource = false }
        .onChange(of: model.preview == nil) { _, empty in if empty { enlarged = false } }
        .onChange(of: model.showOriginal) { _, original in
            if !original && model.preview == nil { enlarged = false }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard model.ready, model.job != .downloading, urls.count == 1,
                  let url = urls.first, url.isFileURL else { return false }
            model.openImage(url)
            return true
        } isTargeted: { dropping = $0 }
        .overlay {
            if dropping, model.ready, model.job != .downloading {
                RoundedRectangle(cornerRadius: 16).strokeBorder(Ink.jade, lineWidth: 2)
                    .padding(5).allowsHitTesting(false)
            }
        }
    }

    private var navigation: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 92)
            Spacer(minLength: 0)
            HStack(spacing: 21) {
                section(L("Equation", "公式"), .formula)
                section(L("History", "历史记录"), .history)
                section(L("Models", "模型"), .models)
                section(L("Settings", "设置"), .settings)
            }
            Spacer(minLength: 0)
            Button(action: model.minimizeToMenuBar) {
                Image(systemName: "minus")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 20, height: 30).contentShape(Rectangle())
            }
            .accessibilityLabel(L("Minimize to Menu Bar", "最小化到菜单栏"))
            .help(L("Minimize to Menu Bar  ⌘M", "最小化到菜单栏  ⌘M"))
            Menu {
                Button(L("Capture Equation", "截取公式"), systemImage: "viewfinder", action: model.snip)
                    .disabled(!model.ready)
                Button(L("Open Image…", "打开图像…"), systemImage: "folder", action: model.openFile)
                    .keyboardShortcut("o").disabled(!model.ready)
                Button(L("Paste Image", "粘贴图像"), systemImage: "doc.on.clipboard", action: model.pasteImage)
                    .disabled(!model.ready)
                if model.hasResult && model.job == nil {
                    Button(model.atStart ? L("Back to Equation", "返回公式") : L("Show Start Page", "显示首页")) {
                        model.atStart.toggle()
                        model.page = .formula
                    }
                }
                Divider()
                exportOptions
                Divider()
                Button(L("Minimize to Menu Bar", "最小化到菜单栏"), systemImage: "minus", action: model.minimizeToMenuBar)
                    .keyboardShortcut("m")
                Button(L("Quit LatexOCR", "退出 LatexOCR"), systemImage: "power") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                    .frame(width: 33, height: 28).contentShape(Rectangle())
            }.inkMenu().accessibilityLabel(L("More actions", "更多操作")).help(L("More actions", "更多操作"))
                .frame(width: 42, alignment: .trailing).padding(.trailing, 14)
        }.frame(height: 49)
    }

    @ViewBuilder private var exportOptions: some View {
        Button(L("Copy MathML", "复制 MathML"), systemImage: "doc.on.doc") { model.copy(mathML: true) }
            .disabled(!model.canExport)
        #if !MAC_APP_STORE
        Button(L("Export Word Equation…", "导出 Word 公式…"), systemImage: "doc.badge.arrow.up", action: model.exportWord)
            .disabled(!WordExporter.available || !model.canExport)
            .help(L("Requires Microsoft Word in Applications", "需在“应用程序”中安装 Microsoft Word"))
        #endif
    }

    private func section(_ label: String, _ page: Workspace.Page) -> some View {
        let selected = model.page == page
        return Button {
            if model.page == page && page == .formula && model.job == nil { model.atStart = false }
            model.page = page
            enlarged = false
        } label: {
            Text(label)
                .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Ink.text : Ink.quiet)
                .fixedSize().padding(.horizontal, 2).frame(height: 49)
                .contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    if selected {
                        Rectangle().fill(Ink.accent).frame(height: 2)
                            .matchedGeometryEffect(id: "section", in: underline)
                    }
                }
        }.buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.page)
    }

    private var start: some View {
        VStack(spacing: 0) {
            Spacer()
            TeXMark(size: 54, full: true).padding(.bottom, 13)
            Text(L("Turn an equation into editable LaTeX.", "将公式转为可编辑的 LaTeX"))
                .font(Ink.roman(17)).foregroundStyle(Ink.quiet)
            Spacer().frame(maxHeight: 32)
            capture(large: true).keyboardShortcut(.return, modifiers: [])
            HStack(spacing: 7) {
                Button(L("Open image", "打开图像"), systemImage: "folder", action: model.openFile)
                    .help(L("Open an image file  ⌘O", "打开图像文件  ⌘O"))
                Rectangle().fill(Ink.line).frame(width: 1, height: 12)
                Button(L("Paste image", "粘贴图像"), systemImage: "doc.on.clipboard", action: model.pasteImage)
                    .keyboardShortcut("v").help(L("Paste an image  ⌘V", "粘贴图像  ⌘V"))
            }.padding(.top, 9)
            if model.conflict {
                Button(L("\(model.shortcut) is in use. Change shortcut…", "\(model.shortcut) 已被占用。更改快捷键…")) {
                    model.page = .settings
                }.buttonStyle(.link).foregroundStyle(Ink.accent)
            }
            Spacer()
            Hairline()
            HStack(spacing: 5) {
                modelPicker
                Spacer()
                if model.hasResult {
                    Button(L("Back to equation", "返回公式"), systemImage: "arrow.uturn.backward") { model.atStart = false }
                } else {
                    Label(L("Runs locally", "本机识别"), systemImage: "lock").font(.system(size: 11.5)).foregroundStyle(Ink.quiet)
                }
            }.padding(.horizontal, 22).frame(height: 47)
        }
    }

    private var modelPicker: some View {
        Menu {
            Picker(L("Primary model", "主模型"), selection: Binding(get: { model.models.primary }, set: model.selectPrimary)) {
                ForEach(model.models.installed, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.inline)
            Divider()
            Button(L("Manage Models…", "管理模型…")) { model.page = .models }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "cpu")
                Text(model.models.primary.title)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium))
            }.font(.system(size: 12, weight: .medium)).frame(height: 28)
        }.inkMenu().help(L("Choose the model for new captures", "选择截取公式时使用的模型"))
    }

    private func capture(large: Bool, compact: Bool = false, showKey: Bool = true) -> some View {
        Button(action: model.snip) {
            HStack(spacing: large ? 10 : 7) {
                Image(systemName: "viewfinder").font(.system(size: large ? 17 : 14, weight: .medium))
                if !compact { Text(large ? L("Capture equation", "截取公式") : L("Capture", "截取")) }
                if showKey, !model.conflict, !model.shortcut.isEmpty {
                    KeyHint(text: model.shortcut).padding(.leading, large ? 12 : 0)
                }
            }
        }.buttonStyle(InkButton(kind: large ? .main : .tool, large: large))
            .accessibilityLabel(L("Capture equation", "截取公式"))
            .help(L("Select a new equation \(model.shortcut)", "截取新公式  \(model.shortcut)"))
    }

    private var setup: some View {
        VStack(spacing: 12) {
            if model.error == nil { TeXMark(size: 39, full: true) }
            if model.job == .downloading {
                ModelProgress(model: model)
            } else {
                Text(L("Choose one model for offline recognition.", "选择离线识别模型")).font(Ink.roman(18))
                Picker(L("Model", "模型"), selection: $firstDownload) {
                    ForEach(ModelStore.Model.allCases, id: \.self) { reader in
                        Text(reader.title + (reader == .preferred ? L(" (recommended)", "（推荐）") : "")).tag(reader)
                    }
                }.labelsHidden().frame(width: 300)
                Button(L("Download · \(firstDownload.sizeLabel)", "下载 · \(firstDownload.sizeLabel)")) { model.install(firstDownload) }
                    .buttonStyle(InkButton(kind: .main))
                ModelActions(model: model)
                Text(L("Downloads from Hugging Face. Images stay on your Mac.", "模型从 Hugging Face 下载，图像仅在本机处理。"))
                    .font(.caption).foregroundStyle(Ink.quiet)
            }
        }
    }

    private var result: some View {
        VStack(spacing: 0) {
            if let warning = model.warning { notice(warning) }
            HStack(spacing: 4) {
                if model.job != .reading {
                    Button { model.atStart = true } label: {
                        Image(systemName: "chevron.left").fontWeight(.medium)
                    }.accessibilityLabel(L("Start page", "首页"))
                        .help(L("Return to start without clearing this equation", "返回首页并保留当前公式"))
                        .disabled(model.job != nil)
                }
                if let time = model.elapsed {
                    Text(model.readerName)
                    Text("·")
                    Text(time < 1 ? "\(Int(time * 1000)) " + L("ms", "毫秒") : String(format: L("%.2f s", "%.2f 秒"), time))
                        .monospacedDigit()
                } else if model.job == .reading {
                    Text(model.reading.title).padding(.leading, 8)
                } else { Text(model.readerName) }
                Spacer(minLength: 0)
                if model.source != nil && (model.editing || !model.latex.isEmpty) {
                    let back = model.preview == nil ? L("Back to source", "返回源码") : L("Show formula", "显示公式")
                    Button(model.showOriginal ? back : L("Show original", "显示原图"),
                           systemImage: model.showOriginal ? "function" : "photo") {
                        model.showOriginal.toggle()
                    }.keyboardShortcut("1", modifiers: .command)
                }
                if model.job != .reading, model.preview != nil || model.originalImage != nil {
                    let label = enlarged ? L("Exit expanded view", "收起预览") : L("Expand preview", "展开预览")
                    Button { enlarged.toggle() } label: {
                        Image(systemName: enlarged ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }.accessibilityLabel(label).help(label)
                }
            }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.quiet)
                .padding(.horizontal, 16).frame(height: 38)
            GeometryReader { area in
                VStack(spacing: 0) {
                    formula
                    if !enlarged {
                        Hairline().padding(.horizontal, 24)
                        if model.job == .reading {
                            busy(L("Recognizing equation", "正在识别公式"))
                        } else {
                            // Leave room for both delimiter lines and a wrapped
                            // expression, including in the smallest panel.
                            let height = area.size.height * 0.48
                            let display = model.format == .display && !editingSource
                            editor.frame(height: display ? min(max(140, height + 20), max(88, area.size.height - 64))
                                                         : max(88, height))
                        }
                    }
                }
                .frame(width: area.size.width, height: area.size.height)
            }
            Hairline()
            actions
        }
        .task(id: model.inlineRequest) { await model.prepareInlinePreview() }
    }

    private var formula: some View {
        ZStack {
            if !model.showOriginal, let image = model.previewInk {
                GeometryReader { area in
                    let scale = enlarged ? 1.4 : min(1.2, max(0.69, area.size.height / 180))
                    let png = model.format == .png
                    Image(decorative: image, scale: 2).renderingMode(png ? .original : .template)
                        .resizable().interpolation(.high).scaledToFit()
                        .background { if png { transparencyGrid } }
                        .frame(maxWidth: max(92, CGFloat(image.width) * scale),
                               maxHeight: max(50, CGFloat(image.height) * scale))
                        .frame(width: area.size.width, height: area.size.height)
                        .foregroundStyle(Ink.text).accessibilityLabel(model.latex)
                }
            } else if let source = model.originalImage {
                Image(decorative: source, scale: 1).resizable().interpolation(.high).scaledToFit()
                    .overlay {
                        OriginalImageSelection {
                            guard model.originalImage === source else { return }
                            model.copy()
                        }
                    }
                    .accessibilityLabel(L("Original selection", "原始选区"))
                    .help(L("Copy original image  ⌘C", "复制原图  ⌘C"))
            } else {
                let status = model.warning == nil ? L("Typesetting…", "正在排版…") : L("Preview unavailable", "无法预览")
                Text(model.latex.isEmpty ? L("Enter LaTeX below", "在下方输入 LaTeX") : status)
                    .font(Ink.roman(17)).foregroundStyle(Ink.quiet)
            }
        }
        .padding(.horizontal, 24).padding(.top, 3).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var transparencyGrid: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            let side: CGFloat = 8
            var squares = Path()
            for row in 0..<Int(ceil(size.height / side)) {
                for col in stride(from: row % 2, to: Int(ceil(size.width / side)), by: 2) {
                    squares.addRect(CGRect(x: CGFloat(col) * side, y: CGFloat(row) * side, width: side, height: side))
                }
            }
            context.fill(squares, with: .color(.black.opacity(0.07)))
        }.clipShape(RoundedRectangle(cornerRadius: 4)).accessibilityHidden(true)
    }

    private var hasTextOutput: Bool { model.format != .latex && model.format != .png }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                if hasTextOutput && !editingSource {
                    Text(model.format.title).font(.system(size: 12, weight: .semibold))
                } else {
                    TeXMark(size: 17)
                }
                if let hint = outputHint {
                    Text("· " + hint).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .foregroundStyle(Ink.jade).help(hint)
                }
                if hasTextOutput {
                    Button(editingSource ? L("Show output", "查看输出") : L("Edit LaTeX", "编辑源码"),
                           systemImage: editingSource ? "arrow.uturn.backward" : "pencil") {
                        editingSource.toggle()
                    }.fixedSize()
                }
                Spacer(minLength: 0)
                if model.job == .retrying {
                    ProgressView().controlSize(.small)
                    Text(L("Checking \(model.reading.title)", "正在用 \(model.reading.title) 复核"))
                        .font(.caption).foregroundStyle(Ink.quiet)
                    Button(L("Stop", "停止"), action: model.cancelJob)
                } else {
                    if model.alternate != nil {
                        Button(L("Switch result", "切换结果"), systemImage: "arrow.left.arrow.right", action: model.switchResult)
                    }
                    if model.ready, let source = model.source {
                        Button(L("Retry", "重试"), systemImage: "arrow.clockwise") { model.recognize(source, retry: true) }
                            .help(L("Retry with \(model.models.retry.title)", "用 \(model.models.retry.title) 重试"))
                        let retryLabel = L("Retry with another model", "使用其他模型重试")
                        Menu {
                            ForEach(model.models.installed, id: \.self) { reader in
                                Button(reader.title) { model.recognize(source, retry: true, with: reader) }
                            }
                            Divider()
                            Button(L("Manage Models…", "管理模型…")) { model.page = .models }
                        } label: {
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                                .frame(width: 20, height: 26).contentShape(Rectangle())
                        }.inkMenu().accessibilityLabel(retryLabel).help(retryLabel)
                    }
                }
            }.frame(height: 30)
            Group {
                if hasTextOutput && !editingSource {
                    if let output = model.outputText {
                        SourceEditor(text: .constant(output), output: model.format)
                            .id(model.format)
                    } else {
                        Text(unavailableOutput).font(.system(size: 13)).foregroundStyle(Ink.quiet)
                    }
                } else {
                    SourceEditor(text: Binding(get: { model.latex }, set: model.edit))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 12)
    }

    private var unavailableOutput: String {
        if model.latex.isEmpty { return L("Edit the LaTeX to enter a formula.", "点「编辑源码」输入公式。") }
        if model.preview == nil && model.warning == nil { return L("Typesetting…", "正在排版…") }
        return L("This expression can’t be copied as \(model.format.title). Try LaTeX.",
                 "这条公式无法转为\(model.format.title)，可以复制 LaTeX。")
    }

    private var outputHint: String? {
        if let image = model.originalImage {
            return L("Original", "原图") + " · \(image.width) × \(image.height) px"
        }
        if model.format == .png, let image = model.preview?.ink {
            return "PNG · \(image.width) × \(image.height) px"
        }
        if editingSource && hasTextOutput { return model.format.shortTitle }
        if model.smartCopy.enabled, model.temporaryFormat == nil, let app = model.copyApp,
           model.smartCopy.rule(for: app) != nil {
            return app.name
        }
        return nil
    }

    private var formatOptions: some View {
        Menu {
            if model.smartCopy.enabled {
                if let app = model.copyApp {
                    Button(L("Remember \(model.format.title) for \(app.name)",
                             "在 \(app.name) 中始终使用 \(model.format.title)")) {
                        model.setRule(model.format, for: app)
                    }
                }
                if model.temporaryFormat != nil {
                    Button(L("Use Smart Copy", "使用智能复制"), action: model.useAutomaticFormat)
                }
                Divider()
            }
            #if !MAC_APP_STORE
            Button(L("Export Word Equation…", "导出 Word 公式…"), systemImage: "doc.badge.arrow.up", action: model.exportWord)
                .disabled(!WordExporter.available || !model.canExport)
            #endif
            Button(L("Copy Settings…", "复制设置…")) { model.page = .settings }
        } label: {
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                .frame(width: 24, height: 28).contentShape(Rectangle())
        }
        .inkMenu()
        .accessibilityLabel(L("More copy options", "更多复制选项"))
        .help(L("More copy options", "更多复制选项"))
    }

    private func formatBar(compact: Bool) -> some View {
        HStack(spacing: 1) {
            ForEach(FormulaFormat.allCases) { option in
                let selected = !model.showOriginal && model.format == option
                Button {
                    editingSource = false
                    enlarged = false
                    model.chooseFormat(option)
                } label: {
                    Text(option.shortTitle)
                        .font(.system(size: 12, weight: .medium))
                        .fixedSize().padding(.horizontal, compact ? 5 : 7).frame(height: 28)
                        .foregroundStyle(selected ? Ink.jade : Ink.quiet)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Ink.paper).strokeBorder(Ink.line, lineWidth: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!model.canCopy(option))
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(option.title)
            }
            Rectangle().fill(Ink.line).frame(width: 1, height: 14).padding(.horizontal, 2)
            formatOptions
        }
        .padding(3)
        .background(Ink.hover, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Copy format", "复制格式"))
    }

    private var actions: some View {
        GeometryReader { area in
            let original = model.showOriginal
            let compact = area.size.width < (original ? 584 : 564)
            let showCopyKey = area.size.width >= (original ? 644 : 624)
            HStack(spacing: 8) {
                capture(large: false, compact: compact, showKey: area.size.width >= 720)
                Spacer(minLength: 0)
                formatBar(compact: compact)
                Button { model.copy() } label: {
                    HStack(spacing: 7) {
                        if model.copied {
                            Image(systemName: "checkmark")
                            Text(L("Copied", "已复制"))
                        } else if original {
                            Text(L("Copy original", "复制原图"))
                        } else {
                            Image(systemName: "doc.on.doc")
                            Text(L("Copy", "复制"))
                        }
                        if showCopyKey && !model.copied { KeyHint(text: "⌘↩") }
                    }.fixedSize().frame(minWidth: showCopyKey ? 96 : 64)
                }.buttonStyle(InkButton(kind: model.copied ? .success : .main))
                    .keyboardShortcut(.return, modifiers: .command)
                    .help(original ? L("Copy original image  ⌘↩", "复制原图  ⌘↩")
                                   : L("Copy as \(model.format.title)  ⌘↩", "复制为\(model.format.title)  ⌘↩"))
                    .disabled(!model.copyReady)
            }
            .padding(.horizontal, compact ? 12 : 17)
            .frame(width: area.size.width, height: area.size.height)
        }.frame(height: 61).background(Ink.soft)
    }

    private func busy(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(Ink.quiet)
            Button(L("Cancel", "取消"), action: model.cancelJob)
        }.frame(maxWidth: .infinity, minHeight: 75)
    }

    private func notice(_ text: String, isError: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.circle" : "exclamationmark.triangle")
            if isError && model.permissionDenied {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Allow screen recording to capture an equation.", "允许录屏后即可框选公式。"))
                    Text(L("Or press ⌃⇧⌘4, then paste the image here.", "也可按 ⌃⇧⌘4 截图，再回到这里粘贴。"))
                        .font(.caption).foregroundStyle(Ink.quiet)
                }.font(.system(size: 12)).help(text)
            } else {
                Text(text).font(.system(size: 12)).lineLimit(3).help(text).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if isError && model.permissionDenied {
                Button(L("Settings…", "系统设置…")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button(L("Restart", "重启应用"), action: model.requestRestart)
                    .help(L("Restart LatexOCR if macOS requires it after granting access.", "如果授权后系统要求重新打开应用，请点这里。"))
                    .disabled(model.job != nil)
            }
            if isError {
                Button(action: model.dismissError) { Image(systemName: "xmark") }.accessibilityLabel(L("Dismiss", "关闭提示"))
            }
        }
        .foregroundStyle(Ink.accent).padding(.vertical, 5).padding(.horizontal, 20)
        .background(Ink.accent.opacity(0.065))
    }
}
