import SwiftUI

struct WorkspaceView: View {
    @ObservedObject var model: Workspace
    @State private var firstDownload = ModelStore.Model.glm
    private let indigo = Color(red: 0.34, green: 0.32, blue: 0.86)

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                switch model.page {
                case .settings: PreferencesView(model: model)
                case .history: HistoryView(model: model)
                case .formula:
                    VStack(spacing: 12) {
                        if let error = model.error {
                            message(error, permission: model.permissionDenied)
                        }
                        if !model.ready || model.job == .downloading {
                            download
                        } else if model.job != nil {
                            working
                        } else if model.source == nil && !model.editing {
                            welcome
                        } else {
                            result
                        }
                    }
                    .padding(18)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 558, height: 458)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
        .tint(indigo)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Spacer()
            Button { model.page = model.page == .history ? .formula : .history } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(model.page == .history ? indigo : .secondary)
            }
            .help("Formula history")
            Button { model.page = model.page == .settings ? .formula : .settings } label: {
                Image(systemName: "gearshape")
                    .foregroundStyle(model.page == .settings ? indigo : .secondary)
            }
            .help("Settings")
            if model.page != .formula {
                Button("Done") { model.page = .formula }.fontWeight(.medium)
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 14, weight: .medium))
        .padding(.horizontal, 19)
        .frame(height: 45)
        .overlay {
            Text(model.page == .settings ? "Settings" : (model.page == .history ? "History" : "LatexOCR"))
                .font(.system(size: 14, weight: .semibold))
        }
    }

    private func message(_ text: String, permission: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).font(.callout).lineLimit(3).help(text)
            Spacer(minLength: 0)
            if permission {
                Button("Open Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            if text == model.error {
                Button(action: model.dismissError) { Image(systemName: "xmark") }.buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
    }

    private var logo: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable().aspectRatio(contentMode: .fit).frame(width: 84, height: 84)
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            logo
            Text("Capture an equation").font(.system(size: 23, weight: .semibold))
            Text("Drag around a formula to turn it into editable LaTeX.")
                .foregroundStyle(.secondary)
            if model.conflict {
                Button("Shortcut in use. Choose another in Settings.") { model.page = .settings }
                    .buttonStyle(.link)
            }
            Button(action: model.snip) {
                HStack(spacing: 12) {
                    Label("Capture", systemImage: "viewfinder")
                    if !model.conflict && !model.shortcut.isEmpty {
                        Text(model.shortcut).fontWeight(.medium).opacity(0.8)
                    }
                }.padding(.horizontal, 14)
            }
            .controlSize(.large).buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: [])
            HStack(spacing: 24) {
                Button("Open image…", action: model.openFile).keyboardShortcut("o")
                Button("Paste image", action: model.pasteImage).keyboardShortcut("v")
            }.buttonStyle(.link)
            Spacer(minLength: 0)
            Menu {
                Picker("First read", selection: Binding(get: { model.models.primary }, set: model.selectPrimary)) {
                    ForEach(model.models.installed, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.inline)
                Divider()
                Button("Manage models…") { model.page = .settings }
            } label: {
                Label("\(model.models.primary.title) · On this Mac", systemImage: "lock")
            }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var download: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            logo
            Text("Set up local recognition").font(.title2.bold())
            Text("Download a model once from Hugging Face.\nYour screenshots stay on this Mac.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            if model.job == .downloading {
                Text(model.downloading.title).fontWeight(.medium)
                ProgressView(value: model.progress).frame(width: 280)
                HStack {
                    Text(model.progress >= 1 ? "Verifying files…" : model.progress.formatted(.percent))
                    Button("Cancel", action: model.cancelJob)
                }
            } else {
                Picker("Model", selection: $firstDownload) {
                    ForEach(ModelStore.Model.allCases, id: \.self) { reader in
                        Text(reader.title + (reader == .glm ? " (recommended)" : "")).tag(reader)
                    }
                }.fixedSize()
                Button("Download · \(firstDownload.sizeLabel)") { model.install(firstDownload) }
                    .controlSize(.large).buttonStyle(.borderedProminent)
            }
            Spacer(minLength: 0)
        }
    }

    private var working: some View {
        VStack(spacing: 16) {
            Spacer()
            if let image = model.source {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .frame(maxWidth: 448, maxHeight: 132)
            }
            ProgressView().controlSize(.small)
            Text(model.job == .retrying ? "Checking with \(model.reading.title)…" : "Reading with \(model.reading.title)…")
                .foregroundStyle(.secondary)
            Button("Cancel", action: model.cancelJob).keyboardShortcut(.cancelAction)
            Spacer()
        }
    }

    private var result: some View {
        VStack(spacing: 10) {
            HStack {
                if model.source != nil && model.preview != nil {
                    Picker("Show", selection: $model.showOriginal) {
                        Text("Preview").tag(false)
                        Text("Original").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 156)
                } else {
                    Text(model.preview == nil ? "Original" : "Preview").fontWeight(.medium)
                }
                Spacer()
                if let elapsed = model.elapsed {
                    Text("\(model.readerName)  ·  \(elapsed, specifier: "%.2f") s")
                        .foregroundStyle(.secondary).font(.caption.monospacedDigit())
                }
            }
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(.white)
                if let cg = (model.showOriginal ? model.source : model.preview?.image) ?? model.source {
                    Image(decorative: cg, scale: 1).resizable().scaledToFit()
                        .padding(12).accessibilityLabel("Formula")
                } else {
                    Text("Type a formula below").foregroundStyle(.gray)
                }
            }
            .frame(minHeight: 50, maxHeight: 139)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.black.opacity(0.08), lineWidth: 1))
            if let warning = model.warning { message(warning) }
            HStack {
                Text("LaTeX").font(.callout.weight(.semibold))
                Spacer()
                if model.alternate != nil {
                    Button("Switch result", action: model.switchResult).buttonStyle(.link)
                }
                if let source = model.source {
                    Menu {
                        ForEach(model.models.installed, id: \.self) { reader in
                            Button(reader.title) { model.recognize(source, retry: true, with: reader) }
                        }
                        Divider()
                        Button("Manage models…") { model.page = .settings }
                    } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                    } primaryAction: {
                        model.recognize(source, retry: true)
                    }
                    .fixedSize().help("Retry with \(model.models.retry.title) or choose another local model")
                }
            }
            TextEditor(text: Binding(get: { model.latex }, set: model.edit))
                .font(.system(size: 14, design: .monospaced))
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .padding(8).frame(minHeight: 48, idealHeight: 82, maxHeight: .infinity)
                .background(.background, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.12)))
            HStack(spacing: 10) {
                Button(action: model.snip) { Label("Capture", systemImage: "viewfinder") }
                    .help("Capture a new formula \(model.shortcut)")
                Menu {
                    Button("Open Image…", action: model.openFile)
                    Button("Recognize Clipboard Image", action: model.pasteImage)
                    Divider()
                    Button("Copy MathML") { model.copy(mathML: true) }
                        .disabled(model.preview?.mathML.isEmpty != false)
                    Button("Export Word Equation…", action: model.exportWord)
                        .disabled(!WordExporter.available || model.preview?.mathML.isEmpty != false)
                        .help("Save an editable .docx equation using Microsoft Word’s local converter")
                } label: { Image(systemName: "ellipsis") }
                .menuIndicator(.hidden).fixedSize().accessibilityLabel("More actions")
                Spacer()
                Picker("Copy format", selection: $model.format) {
                    ForEach(FormulaFormat.allCases) { option in Text(option.title).tag(option) }
                }.labelsHidden().fixedSize()
                Button { model.copy() } label: {
                    Label(model.copied ? "Copied" : "Copy", systemImage: model.copied ? "checkmark" : "doc.on.doc")
                        .frame(minWidth: 68)
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                .disabled(model.latex.isEmpty)
            }
            .controlSize(.large)
        }
    }
}
