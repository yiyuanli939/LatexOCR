import AppKit
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Workspace: ObservableObject {
    enum Page { case formula, settings, models, history }
    enum Job: Equatable { case downloading, reading, retrying }
    struct Candidate {
        let latex: String
        let preview: FormulaPreview?
        let warning: String?
        let similarity: Double?
        let reader: ModelStore.Model?

        func preferred(over other: Candidate) -> Bool {
            if (warning == nil) != (other.warning == nil) { return warning == nil }
            return (similarity ?? 0) > (other.similarity ?? 0) + 0.05
        }
    }

    typealias Model = ModelStore.Model
    private var engines: [Model: RecognitionEngine] = [:]
    private lazy var renderer = FormulaRenderer()
    private let capture = RegionCapture()
    private var jobTask: Task<Void, Never>?
    private var warmTask: Task<Void, Never>?
    private var editTask: Task<Void, Never>?
    private var selectionTask: Task<Void, Never>?
    private let clipboard: NSPasteboard
    private let defaults: UserDefaults
    var showWindow: (_ activate: Bool) -> Void = { _ in }
    var hideWindow: () -> Bool = { false }
    var placeResult: (CGRect) -> Void = { _ in }
    var didCopyCapture: () -> Void = {}

    @Published var page: Page = .formula
    @Published private(set) var job: Job?
    @Published private(set) var progress: Double = 0
    @Published private(set) var models: ModelSelection
    var ready: Bool { !models.installed.isEmpty }
    @Published private(set) var downloading: Model = .glm
    @Published private(set) var reading: Model = .glm
    @Published private(set) var editing = false
    @Published private(set) var source: CGImage?
    @Published private(set) var preview: FormulaPreview?
    @Published private(set) var latex = ""
    @Published private(set) var warning: String?
    @Published private(set) var error: String?
    @Published private(set) var permissionDenied = false
    @Published private(set) var copied = false
    @Published private(set) var elapsed: TimeInterval?
    @Published private(set) var history: FormulaHistory
    @Published private(set) var shortcut = ""
    @Published private(set) var conflict = false
    @Published private(set) var alternate: Candidate?
    @Published var showOriginal = false
    @Published var format: FormulaFormat {
        didSet {
            defaults.set(format.rawValue, forKey: "format")
            copied = false
        }
    }
    @Published var autoCopy: Bool {
        didSet { defaults.set(autoCopy, forKey: "autoCopy") }
    }
    @Published var keepHistory: Bool {
        didSet {
            defaults.set(keepHistory, forKey: "keepHistory")
            if !keepHistory { clearHistory() }
        }
    }
    @Published var autoRetry: Bool {
        didSet { defaults.set(autoRetry, forKey: "autoRetry") }
    }
    @Published var hideAfterCopy: Bool {
        didSet { defaults.set(hideAfterCopy, forKey: "hideAfterCopy") }
    }
    private var checking = false
    private var copiedStamp: Int?
    private var current: Candidate?
    var readerName: String { current?.reader?.title ?? "Edited" }
    var copyReady: Bool { !latex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var hasResult: Bool { source != nil || editing }
    var canExport: Bool { current?.preview?.mathML.isEmpty == false }

    init(clipboard: NSPasteboard = .general, defaults: UserDefaults = .standard,
         history: FormulaHistory = FormulaHistory()) {
        self.clipboard = clipboard
        self.defaults = defaults
        self.history = history
        models = ModelSelection(defaults: defaults,
                                installed: Model.allCases.filter { ModelStore(model: $0).installed })
        autoCopy = defaults.object(forKey: "autoCopy") as? Bool ?? true
        autoRetry = defaults.object(forKey: "autoRetry") as? Bool ?? true
        hideAfterCopy = defaults.bool(forKey: "hideAfterCopy")
        keepHistory = defaults.bool(forKey: "keepHistory")
        format = FormulaFormat(rawValue: defaults.string(forKey: "format") ?? "") ?? .latex
    }

    func refreshShortcut() {
        let key = KeyboardShortcuts.getShortcut(for: .captureFormula)
        if key != nil && !KeyboardShortcuts.isEnabled(for: .captureFormula) {
            KeyboardShortcuts.enable(.captureFormula)
        }
        shortcut = key?.description ?? ""
        conflict = key != nil && !KeyboardShortcuts.isEnabled(for: .captureFormula)
    }

    func selectPrimary(_ model: Model) {
        guard job == nil else { return }
        models.selectPrimary(model)
        trimEngines()
        warmUp()
    }

    func selectRetry(_ model: Model) {
        guard job == nil else { return }
        models.selectRetry(model)
        trimEngines()
    }

    private func trimEngines() {
        engines = engines.filter { $0.key == models.primary || $0.key == models.retry }
    }

    private func engine(for model: Model) -> RecognitionEngine {
        if let existing = engines[model] { return existing }
        let reader = RecognitionEngine(store: ModelStore(model: model))
        if model == models.primary || model == models.retry {
            engines[model] = reader
        }
        return reader
    }

    func warmUp() {
        guard ready else { return }
        _ = renderer
        let engine = engine(for: models.primary)
        warmTask?.cancel()
        warmTask = Task(priority: .utility) {
            do {
                try await engine.load()
                if job == nil { await engine.prime() }
            } catch {
                if !Task.isCancelled && models.primary == engine.store.model { self.error = error.localizedDescription }
            }
        }
    }

    func install(_ model: Model) {
        guard job == nil else { return }
        let target = ModelStore(model: model)
        downloading = target.model
        progress = 0
        error = nil
        job = .downloading
        jobTask = Task {
            do {
                try await target.download { [weak self] value in
                    Task { @MainActor in
                        if self?.job == .downloading && self?.downloading == model { self?.progress = value }
                    }
                }
                try Task.checkCancellation()
                guard target.installed else { throw RecognitionError.missingModel }
                let firstInstall = !ready
                models.didInstall(model)
                engines[model] = nil
                if firstInstall { page = .formula }
                if model == models.primary { warmUp() }
            } catch {
                if Task.isCancelled { return }
                self.error = error.localizedDescription
            }
            job = nil
        }
    }

    func snip() {
        guard ready, job != .downloading else { page = .formula; showWindow(true); return }
        if let selectionTask { selectionTask.cancel(); capture.cancel(); return }
        cancelJob()
        let wasVisible = hideWindow()
        selectionTask = Task {
            defer { selectionTask = nil }
            do {
                if let image = try await capture.select(), !Task.isCancelled {
                    if let rect = capture.lastScreenRect { placeResult(rect) }
                    recognize(image, fromCapture: true)
                } else if wasVisible { showWindow(false) }
            } catch {
                if Task.isCancelled {
                    if wasVisible { showWindow(false) }
                    return
                }
                showError(error.localizedDescription, permission: error as? CaptureError == .permissionDenied)
            }
        }
    }

    func openFile() {
        guard ready, job != .downloading else { page = .formula; showWindow(true); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            do { recognize(try ImagePreprocessor.read(url)) }
            catch { showError(error.localizedDescription) }
        }
    }

    func pasteImage() {
        guard ready, job != .downloading else { page = .formula; showWindow(true); return }
        guard let image = NSImage(pasteboard: clipboard),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { showError("Copy an image to the clipboard first."); return }
        recognize(cg)
    }

    func exportWord() {
        guard let mathML = current?.preview?.mathML, !mathML.isEmpty else { return }
        let dialog = NSSavePanel()
        dialog.nameFieldStringValue = "Equation.docx"
        dialog.allowedContentTypes = [UTType(filenameExtension: "docx") ?? .data]
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        do { try WordExporter.export(mathML: mathML, to: url) }
        catch { showError(error.localizedDescription) }
    }

    func dismissError() {
        error = nil
        permissionDenied = false
    }

    func cancelJob() {
        jobTask?.cancel()
        jobTask = nil
        checking = false
        if job == .reading && current == nil { source = nil }
        job = nil
    }

    private func showError(_ message: String, permission: Bool = false) {
        page = .formula
        error = message
        permissionDenied = permission
        showWindow(true)
    }

    func recognize(_ image: CGImage, retry: Bool = false, with override: Model? = nil, fromCapture: Bool = false) {
        warmTask?.cancel()
        cancelJob()
        editTask?.cancel()
        dismissError()
        page = .formula
        if !retry {
            editing = false
            source = image
            latex = ""
            preview = nil
            current = nil
            alternate = nil
            warning = nil
            elapsed = nil
        }
        copied = false
        if !retry { showOriginal = false }
        let selected = override ?? (retry ? models.retry : models.primary)
        reading = selected
        job = retry ? .retrying : .reading
        let clipboardStamp = clipboard.changeCount
        showWindow(false)
        jobTask = Task {
            let start = CFAbsoluteTimeGetCurrent()
            do {
                var best = try await read(image, model: selected, retry: retry)
                try Task.checkCancellation()
                if retry {
                    if current?.latex != best.latex { alternate = current }
                } else if autoRetry && Self.needsSecondRead(best) {
                    // Keep the first response usable while a second model is loading.
                    apply(best)
                    elapsed = CFAbsoluteTimeGetCurrent() - start
                    checking = true
                    job = .retrying
                    if let second = try? await read(image, model: models.retry, retry: true), second.latex != best.latex {
                        try Task.checkCancellation()
                        alternate = second
                        if second.preferred(over: best) { alternate = best; best = second }
                    }
                }
                try Task.checkCancellation()
                let preserveOriginal = checking && showOriginal
                checking = false
                apply(best)
                if preserveOriginal { showOriginal = true }
                elapsed = CFAbsoluteTimeGetCurrent() - start
                job = nil
                if warning == nil {
                    if autoCopy && !retry && clipboard.changeCount == clipboardStamp {
                        copy()
                        if copied && fromCapture && hideAfterCopy { didCopyCapture() }
                    }
                    else if keepHistory { record() }
                }
            } catch {
                guard !Task.isCancelled else { return }
                checking = false
                job = nil
                self.error = error.localizedDescription
            }
        }
    }

    static func needsSecondRead(_ candidate: Candidate) -> Bool {
        !FormulaCleaner.looksLikeProse(candidate.latex) &&
            (candidate.warning != nil || (candidate.similarity ?? 1) < 0.70)
    }

    private func read(_ image: CGImage, model: Model, retry: Bool) async throws -> Candidate {
        reading = model
        let detailed = retry ? (!model.prefersDetailed || model != models.primary) : model.prefersDetailed
        let text = try await engine(for: model).recognize(image, detailed: detailed)
        try Task.checkCancellation()
        return await evaluate(text, image: image, reader: model)
    }

    private func evaluate(_ text: String, image: CGImage?, reader: ModelStore.Model? = nil) async -> Candidate {
        let prose = reader != nil && FormulaCleaner.looksLikeProse(text)
        let check = FormulaCleaner.warning(for: text) ??
            (prose ? "This looks like text. Try selecting only the equation." : nil)
        do {
            let rendered = try await renderer.render(text)
            let similarity = image.flatMap { VisualVerifier.similarity(source: $0, rendered: rendered.image) }
            return Candidate(latex: text, preview: rendered, warning: check, similarity: similarity, reader: reader)
        } catch {
            return Candidate(latex: text, preview: nil, warning: check ?? error.localizedDescription,
                             similarity: nil, reader: reader)
        }
    }

    private func apply(_ candidate: Candidate) {
        current = candidate
        latex = candidate.latex
        preview = candidate.preview
        warning = candidate.warning
        if warning == nil, let similarity = candidate.similarity, similarity < 0.55 {
            warning = "Check the original. The layout looks different."
        }
        copied = false
        showOriginal = candidate.reader != nil && FormulaCleaner.looksLikeProse(candidate.latex)
    }

    func switchResult() {
        guard let alternate else { return }
        if job == .retrying { cancelJob() }
        self.alternate = current
        apply(alternate)
        elapsed = nil
    }

    func edit(_ text: String) {
        if job == .retrying { cancelJob() }
        editTask?.cancel()
        editing = true
        latex = text
        alternate = nil
        current = nil
        if text.isEmpty { preview = nil }
        elapsed = nil
        showOriginal = false
        warning = nil
        copied = false
        guard !text.isEmpty else { return }
        editTask = Task {
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            let value = await evaluate(text, image: nil)
            guard !Task.isCancelled else { return }
            apply(value)
        }
    }

    func copy(mathML: Bool = false) {
        guard copyReady else { return }
        if job == .retrying { cancelJob() }
        let value = mathML ? (current?.preview?.mathML ?? "") : format.format(latex)
        guard !value.isEmpty else { return }
        clipboard.clearContents()
        copied = clipboard.setString(value, forType: .string)
        copiedStamp = copied ? clipboard.changeCount : nil
        if !copied { error = "The clipboard is unavailable. Try copying again." }
        if keepHistory && copied { record() }
    }

    func chooseFormat(_ newFormat: FormulaFormat) {
        // Changing the format of our own auto-copy updates it for immediate paste.
        // Never replace something the user copied in another app.
        let replace = autoCopy && copied && warning == nil && copiedStamp == clipboard.changeCount
        format = newFormat
        if replace { copy() }
    }

    func refreshCopyState() {
        if copied && copiedStamp != clipboard.changeCount { copied = false }
    }

    private func record() {
        do { try history.record(latex) }
        catch { self.error = "Couldn’t save formula history." }
    }

    func clearHistory() {
        do { try history.clear() }
        catch { self.error = "Couldn’t clear formula history." }
    }

    func restore(_ text: String) {
        cancelJob()
        dismissError()
        page = .formula
        elapsed = nil
        source = nil
        showOriginal = false
        edit(text)
    }
}
