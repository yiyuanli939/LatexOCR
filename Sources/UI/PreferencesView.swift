import SwiftUI
import KeyboardShortcuts

struct PreferencesView: View {
    @ObservedObject var model: Workspace

    var body: some View {
        VStack(spacing: 0) {
            Picker("Settings", selection: $model.page) {
                Text("General").tag(Workspace.Page.settings)
                Text("Models").tag(Workspace.Page.models)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 218).padding(.bottom, 4)
            if model.page == .models {
                ScrollView { models }.scrollBounceBehavior(.basedOnSize)
            } else {
                Form { general }.formStyle(.grouped)
            }
        }.onAppear { model.refreshShortcut() }
    }

    @ViewBuilder private var general: some View {
        Section {
            HStack {
                Text("Capture shortcut")
                Spacer()
                KeyboardShortcuts.Recorder(for: .captureFormula) { _ in
                    DispatchQueue.main.async { model.refreshShortcut() }
                }
                Button("Reset") {
                    KeyboardShortcuts.reset(.captureFormula)
                    model.refreshShortcut()
                }
            }
            if model.conflict {
                Text("Another app uses \(model.shortcut). Quit it or record a different shortcut.")
                    .foregroundStyle(.orange)
            }
        }
        Section {
            Toggle("Copy results automatically", isOn: $model.autoCopy)
            Toggle("Hide the panel two seconds after a snip is copied", isOn: $model.hideAfterCopy)
                .disabled(!model.autoCopy)
            Toggle("Retry uncertain results automatically", isOn: $model.autoRetry)
            Picker("Copy format", selection: $model.format) {
                ForEach(FormulaFormat.allCases) { option in Text(option.title).tag(option) }
            }
        }
        Section {
            Toggle("Save the last 30 formulas on this Mac", isOn: $model.keepHistory)
            Text("Only LaTeX is saved. Turning this off clears your saved formulas.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var models: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.ready {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("First read").font(.callout.weight(.medium))
                        Picker("First read", selection: Binding(get: { model.models.primary }, set: model.selectPrimary)) {
                            ForEach(model.models.installed, id: \.self) { Text($0.title).tag($0) }
                        }.labelsHidden()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Retry with").font(.callout.weight(.medium))
                        Picker("Retry with", selection: Binding(get: { model.models.retry }, set: model.selectRetry)) {
                            Text("Same model, rescaled image").tag(model.models.primary)
                            ForEach(model.models.installed.filter { $0 != model.models.primary }, id: \.self) {
                                Text($0.title).tag($0)
                            }
                        }.labelsHidden()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.disabled(model.job != nil)
            }
            VStack(spacing: 0) {
                ForEach(ModelStore.Model.allCases, id: \.self) { reader in
                    if reader != ModelStore.Model.allCases.first {
                        Divider().padding(.leading, 23)
                    }
                    modelRow(reader)
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 3).sheetSurface()
            if let error = model.error {
                Text(error).font(.callout).foregroundStyle(.orange)
            } else {
                Text("Models download from Hugging Face. Recognition runs on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }

    private func modelRow(_ reader: ModelStore.Model) -> some View {
        let installed = model.models.installed.contains(reader)
        return HStack(spacing: 9) {
            Image(systemName: installed ? "checkmark.circle.fill" : "arrow.down.circle")
                .foregroundStyle(installed ? Color.green : Color.secondary)
                .accessibilityLabel(installed ? "Installed" : "Available")
            Text(reader.title)
            Spacer()
            if model.job == .downloading && model.downloading == reader {
                ProgressView(value: model.progress).frame(width: 88)
                Button("Cancel", action: model.cancelJob)
            } else {
                Text(reader.sizeLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button(installed ? "Verify" : "Download") { model.install(reader) }
                    .disabled(model.job != nil)
                    .accessibilityLabel((installed ? "Verify " : "Download ") + reader.title)
                    .frame(width: 75, alignment: .trailing)
            }
        }.frame(minHeight: 30).buttonStyle(.link).controlSize(.small)
    }
}

struct HistoryView: View {
    @ObservedObject var model: Workspace
    @State private var confirm = false
    var body: some View {
        if !model.keepHistory {
            ContentUnavailableView {
                Label("History is off", systemImage: "clock.arrow.circlepath")
            } description: {
                Text("Enable local history to reuse your last 30 formulas.")
            } actions: {
                Button("Open Settings") { model.page = .settings }
            }
        } else if model.history.items.isEmpty {
            ContentUnavailableView("No saved formulas", systemImage: "function",
                                   description: Text("Recognized equations will appear here."))
        } else {
            VStack {
                List(model.history.items, id: \.self) { latex in
                    Button { model.restore(latex) } label: {
                        HStack {
                            Text(latex).font(.system(.body, design: .monospaced)).lineLimit(2)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.contentShape(Rectangle()).padding(.vertical, 6)
                    }.buttonStyle(.plain)
                }
                Button("Clear history…", role: .destructive) { confirm = true }
                    .padding(.bottom, 12)
                    .confirmationDialog("Clear saved formulas?", isPresented: $confirm) {
                        Button("Clear history", role: .destructive, action: model.clearHistory)
                    }
            }
        }
    }
}
