import SwiftUI

struct WorkspaceView: View {
    static let size = CGSize(width: 536, height: 386)
    @ObservedObject var model: Workspace
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var firstDownload = ModelStore.Model.glm

    private var title: String {
        switch model.page {
        case .formula: return "LatexOCR"
        case .settings, .models: return "Settings"
        case .history: return "History"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                switch model.page {
                case .settings, .models: PreferencesView(model: model)
                case .history: HistoryView(model: model)
                case .formula:
                    VStack(spacing: 10) {
                        if let error = model.error {
                            notice(error, isError: true)
                        }
                        if !model.ready || model.job == .downloading {
                            download
                        } else if !model.hasResult {
                            welcome
                        } else {
                            result
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 15)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(Ink.accent)
        .ignoresSafeArea()
        .onExitCommand {
            if model.job != nil { model.cancelJob() }
            else if model.page != .formula { model.page = .formula }
            else { _ = model.hideWindow() }
        }
    }

    private var header: some View {
        HStack(spacing: 1) {
            Spacer()
            if model.page == .formula {
                Button { model.page = .history } label: {
                    Image(systemName: "clock.arrow.circlepath")
                }.help("History").accessibilityLabel("History")
                Button { model.page = .settings } label: {
                    Image(systemName: "gearshape")
                }.help("Settings").accessibilityLabel("Settings")
                Menu {
                    Button("Open Image…", systemImage: "photo", action: model.openFile).keyboardShortcut("o")
                    Button("Paste Image", systemImage: "doc.on.clipboard", action: model.pasteImage)
                    Divider()
                    Button("Copy MathML", systemImage: "doc.on.doc") { model.copy(mathML: true) }
                        .disabled(!model.canExport)
                    Button("Export Word Equation…", systemImage: "square.and.arrow.up", action: model.exportWord)
                        .disabled(!WordExporter.available || !model.canExport)
                        .help("Requires Microsoft Word in Applications")
                    Divider()
                    Button("Manage Models…", systemImage: "cpu") { model.page = .models }
                    Button("Quit LatexOCR", systemImage: "power") { NSApp.terminate(nil) }
                        .keyboardShortcut("q")
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 14)).frame(width: 26, height: 26)
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("More actions").accessibilityLabel("More actions")
            } else {
                Button("Done") { model.page = .formula }
                    .buttonStyle(PanelButton(kind: .secondary, compact: true))
            }
        }
        .buttonStyle(PanelButton(compact: true))
        .padding(.horizontal, 15).frame(height: 48)
        .overlay {
            HStack(spacing: 5) {
                if model.page == .formula {
                    Image(systemName: "function").foregroundStyle(Ink.accent).fontWeight(.bold)
                }
                Text(title).font(.system(size: 14, weight: .semibold))
            }.allowsHitTesting(false)
        }
    }

    private func notice(_ text: String, isError: Bool = false) -> some View {
        HStack(spacing: 7) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isError ? Color.red : Color.orange)
            Text(text).font(.system(size: 12)).lineLimit(3).help(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if isError && model.permissionDenied {
                Button("Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }.buttonStyle(.link)
            }
            if isError {
                Button(action: model.dismissError) { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("Dismiss")
            } else if model.source != nil, model.preview != nil, !model.showOriginal {
                Button("Original") { model.showOriginal = true }.buttonStyle(.link)
            }
        }
        .padding(.vertical, 7).padding(.horizontal, 12)
        .background((isError ? Color.red : .orange).opacity(0.09),
                    in: RoundedRectangle(cornerRadius: isError ? 10 : 0))
    }

    private var captureButton: some View {
        Button(action: model.snip) {
            HStack(spacing: 7) {
                Image(systemName: "viewfinder").fontWeight(.semibold)
                Text("Capture")
                if !model.conflict, !model.shortcut.isEmpty {
                    Text(model.shortcut).font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 5).frame(height: 19)
                        .background((model.hasResult ? Ink.soft : Color.white.opacity(0.17)),
                                    in: RoundedRectangle(cornerRadius: 5))
                }
            }
        }
        .buttonStyle(PanelButton(kind: model.hasResult ? .secondary : .primary))
        .help("Capture a new equation \(model.shortcut)")
    }

    private var welcome: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                CaptureArtwork().frame(minHeight: 82, maxHeight: 140)
                Text("Capture an equation").font(.system(size: 22, weight: .semibold)).padding(.top, 15)
                if model.conflict {
                    Button("\(model.shortcut) is in use. Choose another shortcut.") { model.page = .settings }
                        .buttonStyle(.link).padding(.top, 7)
                } else {
                    Text("Drag around a formula to get editable LaTeX.")
                        .foregroundStyle(.secondary).padding(.top, 7)
                }
                HStack(spacing: 12) {
                    captureButton.keyboardShortcut(.return, modifiers: [])
                    Button("Open image…", action: model.openFile).buttonStyle(PanelButton())
                    Button("Paste image", action: model.pasteImage).keyboardShortcut("v").buttonStyle(PanelButton())
                }.padding(.top, 20)
                Spacer(minLength: 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .sheetSurface()
            HStack {
                Label("On this Mac", systemImage: "lock").foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Picker("First read", selection: Binding(get: { model.models.primary }, set: model.selectPrimary)) {
                        ForEach(model.models.installed, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.inline)
                    Divider()
                    Button("Manage Models…") { model.page = .models }
                } label: {
                    Label(model.models.primary.title, systemImage: "cpu")
                }.menuStyle(.borderlessButton).fixedSize()
            }.font(.system(size: 12)).padding(.horizontal, 4).frame(height: 26)
        }
    }

    private var download: some View {
        VStack(spacing: 12) {
            CaptureArtwork().frame(minHeight: 72, maxHeight: 115)
            Text("Set up local recognition").font(.title2.bold())
            Text("Download a model from Hugging Face.\nYour screenshots stay on this Mac.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            if model.job == .downloading {
                Text(model.downloading.title).fontWeight(.medium)
                ProgressView(value: model.progress).frame(width: 280)
                HStack {
                    Text(model.progress >= 1 ? "Verifying files…" : model.progress.formatted(.percent))
                    Button("Cancel", action: model.cancelJob).buttonStyle(.link)
                }
            } else {
                Picker("Model", selection: $firstDownload) {
                    ForEach(ModelStore.Model.allCases, id: \.self) { reader in
                        Text(reader.title + (reader == .glm ? " (recommended)" : "")).tag(reader)
                    }
                }.fixedSize()
                Button("Download · \(firstDownload.sizeLabel)") { model.install(firstDownload) }
                    .buttonStyle(PanelButton(kind: .primary))
            }
            Spacer(minLength: 10)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).sheetSurface()
    }

    private var result: some View {
        VStack(spacing: 13) {
            VStack(spacing: 0) {
                preview
                Rectangle().fill(Ink.line).frame(height: 1)
                if let warning = model.warning { notice(warning) }
                if model.job == .reading {
                    progress
                } else {
                    editor
                }
            }
            .sheetSurface()
            HStack(spacing: 10) {
                captureButton
                Spacer()
                Menu {
                    Picker("Copy as", selection: Binding(get: { model.format }, set: model.chooseFormat)) {
                        ForEach(FormulaFormat.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.inline)
                    Divider()
                    Button("Copy MathML") { model.copy(mathML: true) }.disabled(!model.canExport)
                    Button("Export Word Equation…", action: model.exportWord)
                        .disabled(!WordExporter.available || !model.canExport)
                } label: { Text(model.format.title).font(.system(size: 12, weight: .medium)) }
                    .menuStyle(.borderlessButton).fixedSize().help("Copy format")
                Button { model.copy() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: model.copied ? "checkmark" : "doc.on.doc")
                        Text(model.copied ? "Copied" : "Copy")
                    }.frame(minWidth: 70)
                }
                .buttonStyle(PanelButton(kind: model.copied ? .success : .primary))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.copyReady)
                .help("Copy \(model.format.title)  ⌘↩")
            }
        }
    }

    private var preview: some View {
        VStack(spacing: 2) {
            HStack(spacing: 7) {
                if model.source != nil, model.preview != nil {
                    HStack(spacing: 1) {
                        tab("Preview", original: false)
                        tab("Original", original: true)
                    }
                    .padding(2).background(Ink.soft, in: RoundedRectangle(cornerRadius: 9))
                } else {
                    Label(model.source == nil ? "Preview" : "Original",
                          systemImage: model.source == nil ? "function" : "photo").foregroundStyle(.secondary)
                }
                Spacer()
                if let elapsed = model.elapsed {
                    Text(model.readerName)
                    Text("·")
                    Text("\(elapsed, specifier: "%.2f") s").monospacedDigit()
                } else if model.job == .reading {
                    Text(model.reading.title)
                }
            }
            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).frame(height: 30)
            .padding(.top, 10)
            GeometryReader { geometry in
                ZStack {
                    if !model.showOriginal, let image = model.preview?.ink {
                        Image(decorative: image, scale: 2).renderingMode(.template)
                            .resizable().interpolation(.high).scaledToFit()
                            .frame(maxWidth: max(110, CGFloat(image.width) * 0.72),
                                   maxHeight: max(60, CGFloat(image.height) * 0.72))
                            .foregroundStyle(scheme == .dark ? Color.white : Color(red: 0.05, green: 0.06, blue: 0.14))
                            .accessibilityLabel("Rendered formula")
                    } else if let source = model.source {
                        Image(decorative: source, scale: 1).resizable().interpolation(.high).scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .accessibilityLabel("Original selection")
                    } else {
                        Text(model.latex.isEmpty ? "Enter LaTeX below" : "Preview unavailable")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .padding(.horizontal, 22).padding(.top, 4).padding(.bottom, 15)
        }
        .frame(height: model.error != nil ? 96 : model.warning != nil ? 132 : 160)
        .background(GraphPaper()).compositingGroup()
    }

    private func tab(_ title: String, original: Bool) -> some View {
        let selected = model.showOriginal == original
        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.13)) { model.showOriginal = original }
        } label: {
            Text(title).font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.primary : .secondary)
                .padding(.horizontal, 9).frame(height: 23)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 7).fill(Ink.surface)
                            .shadow(color: .black.opacity(0.11), radius: 1.3, y: 1)
                    }
                }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var progress: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Reading equation…").fontWeight(.medium)
            }
            Button("Cancel", action: model.cancelJob).buttonStyle(.link)
        }
        .frame(maxWidth: .infinity, minHeight: 72, maxHeight: .infinity)
    }

    private var editor: some View {
        VStack(spacing: 6) {
            HStack(spacing: 3) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .foregroundStyle(Ink.accent).fontWeight(.semibold)
                Text("LaTeX").font(.system(size: 12, weight: .semibold)).padding(.leading, 3)
                Spacer()
                if model.job == .retrying {
                    ProgressView().controlSize(.mini)
                    Text("Checking \(model.reading.title)…").font(.caption).foregroundStyle(.secondary)
                    Button("Stop", action: model.cancelJob).buttonStyle(PanelButton(compact: true))
                } else {
                    if model.alternate != nil {
                        Button { model.switchResult() } label: {
                            Label("Switch result", systemImage: "arrow.left.arrow.right")
                        }.buttonStyle(PanelButton(compact: true))
                    }
                    if let source = model.source {
                        HStack(spacing: 0) {
                            Button { model.recognize(source, retry: true) } label: {
                                Label("Retry", systemImage: "arrow.clockwise")
                            }.buttonStyle(PanelButton(compact: true))
                                .help("Retry with \(model.models.retry.title)")
                            Menu {
                                ForEach(model.models.installed, id: \.self) { reader in
                                    Button(reader.title) { model.recognize(source, retry: true, with: reader) }
                                }
                                Divider()
                                Button("Manage Models…") { model.page = .models }
                            } label: {
                                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 19, height: 23)
                            }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .accessibilityLabel("Retry with another model").help("Retry with another model")
                        }
                    }
                }
            }.frame(height: 26)
            SourceEditor(text: Binding(get: { model.latex }, set: model.edit))
                .frame(minHeight: 38, maxHeight: .infinity)
        }
        .padding(.horizontal, 16).padding(.top, 9).padding(.bottom, 13)
    }
}
