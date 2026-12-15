import SwiftUI
import KeyboardShortcuts

struct PreferencesView: View {
    @ObservedObject var model: Workspace

    var body: some View {
        Form {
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
                    Text("Shortcut in use. Quit Mathpix or choose another shortcut.")
                        .foregroundStyle(.orange)
                }
            }
            Section("Local models") {
                if model.ready {
                    Picker("First read", selection: Binding(get: { model.models.primary }, set: model.selectPrimary)) {
                        ForEach(model.models.installed, id: \.self) { Text($0.title).tag($0) }
                    }
                    .disabled(model.job != nil)
                    Picker("Retry with", selection: Binding(get: { model.models.retry }, set: model.selectRetry)) {
                        Text("Same model, different image settings").tag(model.models.primary)
                        ForEach(model.models.installed.filter { $0 != model.models.primary }, id: \.self) {
                            Text($0.title).tag($0)
                        }
                    }
                    .disabled(model.job != nil)
                }
                ForEach(ModelStore.Model.allCases, id: \.self) { reader in
                    HStack {
                        let installed = model.models.installed.contains(reader)
                        Image(systemName: installed ? "checkmark.circle.fill" : "arrow.down.circle")
                            .foregroundStyle(installed ? Color.green : Color.secondary)
                        Text(reader.title)
                        Text(reader.sizeLabel).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if model.job == .downloading && model.downloading == reader {
                            ProgressView(value: model.progress).frame(width: 90)
                            Button("Cancel", action: model.cancelJob)
                        } else {
                            Button(installed ? "Verify" : "Download") { model.install(reader) }
                                .disabled(model.job != nil)
                        }
                    }
                }
                if let error = model.error {
                    Text(error).font(.callout).foregroundStyle(.orange)
                }
            }
            Section {
                Toggle("Copy results automatically", isOn: $model.autoCopy)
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
        .formStyle(.grouped)
        .onAppear { model.refreshShortcut() }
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
