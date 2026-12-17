import AppKit
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Workspace: ObservableObject {
    enum Page { case formula, settings, models, history }
    enum Job: Equatable { case downloading, importing, reading, retrying }
    struct Candidate {
        let latex: String
        let preview: FormulaPreview?
        let reader: ModelStore.Model?
        let prefersOriginal: Bool
        private let message: (() -> String?)?
        var warning: String? { message?() }

        init(latex: String, preview: FormulaPreview?, warning: @escaping @autoclosure () -> String?,
             reader: ModelStore.Model?) {
            self.latex = latex
            self.preview = preview
            self.reader = reader
            prefersOriginal = reader != nil && (preview == nil || FormulaCleaner.looksLikeProse(latex))
            // Retain a translation only for results that actually need one.
            message = warning() == nil ? nil : warning
        }

        func preferred(over other: Candidate) -> Bool {
            // A clean primary result wins ties regardless of typesetting.
            warning == nil && other.warning != nil
        }
    }

    typealias Model = ModelStore.Model
    private let residency = ModelResidency()
    private var renderer: FormulaRenderer?
    private var pipeline: Task<Void, Never>?
    private var releaseAfterRead = false
    private var operationID = UUID()
    private var downloadID = UUID()
    var retainedReader: Model? { residency.retained }
    @Published var lifetime: ModelResidency.Interval {
        didSet {
            defaults.set(lifetime.rawValue, forKey: "modelLifetime")
            if job == nil { residency.idle(lifetime) }
        }
    }
    @Published var atStart = false
    @Published var panelVisible = true
    @Published private(set) var verifiedModel: Model?
    @Published private(set) var modelOperation: ModelOperation?
    @Published private(set) var restoredDefaults = false
    @Published private(set) var modelSizes: [Model: Int64] = [:]
    private let performModelOperation: ModelOperation.Execute
    #if !MAC_APP_STORE
    let updates = AppUpdates()
    #endif
    private let capture = RegionCapture()
    private let shortcutGate = CaptureShortcutGate()
    private var selectionID: UUID?
    private var restoreAfterCancel = false
    private var minimized = false
    var requestRestart: () -> Void = {}
    var capturing: Bool { selectionID != nil }
    private var jobTask: Task<Void, Never>?
    private var editTask: Task<Void, Never>?
    private var selectionTask: Task<Void, Never>?
    private let clipboard: NSPasteboard
    private let defaults: UserDefaults
    var showWindow: (_ activate: Bool) -> Void = { _ in }
    var hideWindow: () -> Bool = { false }
    var placeResult: (CGRect) -> Void = { _ in }
    var didCopyCapture: () -> Void = {}

    var languageChanged: () -> Void = {}
    @Published var language: AppLanguage {
        didSet {
            guard language != oldValue else { return }
            defaults.set(language.rawValue, forKey: "interfaceLanguage")
            language.activate()
            if warning != nil { warning = current?.warning ?? tooLongMessage }
            languageChanged()
        }
    }
    @Published var page: Page = .formula
    @Published private(set) var job: Job?
    @Published private(set) var progress: Double = 0
    @Published private(set) var models: ModelSelection
    var ready: Bool { !models.installed.isEmpty }
    @Published private(set) var downloading: Model = .preferred
    @Published private(set) var reading: Model = .preferred
    @Published private(set) var editing = false
    @Published private(set) var source: CGImage?
    var preview: FormulaPreview? { current?.preview }
    @Published private var inlineInk: CGImage?
    @Published private(set) var latex = ""
    @Published private(set) var warning: String?
    @Published private var errorMessage: (() -> String)?
    var error: String? { errorMessage?() }
    @Published private(set) var permissionDenied = false
    private enum CopyTarget { case formula, original }
    @Published private var lastCopy: (target: CopyTarget, stamp: Int)?
    var copied: Bool { lastCopy?.target == (showOriginal ? .original : .formula) }
    @Published private(set) var elapsed: TimeInterval?
    @Published private(set) var history: FormulaHistory
    @Published private(set) var shortcut = ""
    @Published private(set) var conflict = false
    @Published private(set) var alternate: Candidate?
    // Follow the current result until the user explicitly chooses a view.
    @Published private var originalChoice: Bool?
    var showOriginal: Bool {
        get { source != nil && (originalChoice ?? current?.prefersOriginal ?? !editing) }
        set { originalChoice = newValue }
    }
    var originalImage: CGImage? { showOriginal ? source : nil }
    @Published private(set) var smartCopy: SmartCopy
    @Published private(set) var copyApp: CopyApp?
    @Published private(set) var temporaryFormat: FormulaFormat?
    private var activeApp: CopyApp?
    private var switchDeadline: ContinuousClock.Instant?
    var format: FormulaFormat { temporaryFormat ?? smartCopy.format(for: copyApp) }
    var outputText: String? { format.format(latex, preview: preview) }
    var previewInk: CGImage? { format == .inline ? inlineInk ?? preview?.ink : preview?.ink }

    // Inline limits and fractions have different metrics. Typeset only when
    // visible, sharing the renderer after the canonical preview has finished.
    var inlineRequest: String? {
        guard format == .inline, job == nil, !showOriginal, preview != nil, inlineInk == nil else { return nil }
        return latex
    }

    func prepareInlinePreview() async {
        guard let request = inlineRequest, let base = preview?.ink else { return }
        let view = renderer ?? FormulaRenderer()
        guard let image = try? await view.render(request, displayMode: false).ink,
              !Task.isCancelled, preview?.ink === base, inlineRequest == request else { return }
        inlineInk = image
    }
    @Published var autoCopy: Bool {
        didSet {
            if !autoCopy { switchDeadline = nil }
            defaults.set(autoCopy, forKey: "autoCopy")
        }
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
    @Published private var current: Candidate? {
        didSet { if inlineInk != nil { inlineInk = nil } }
    }
    var readerName: String { current?.reader?.title ?? (editing ? L("Edited", "已编辑") : reading.title) }
    var copyReady: Bool { showOriginal || canCopy(format) }
    func canCopy(_ choice: FormulaFormat) -> Bool {
        guard !latex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch choice {
        case .latex, .inline, .display: return true
        case .plainText: return preview?.plainText.isEmpty == false
        case .mathML: return canExport
        case .png: return current?.preview != nil
        }
    }
    var hasResult: Bool { source != nil || editing }
    var canExport: Bool { current?.preview?.mathML.isEmpty == false }

    init(clipboard: NSPasteboard = .general, defaults: UserDefaults = .standard,
         history: FormulaHistory = FormulaHistory(),
         installedModels: [Model]? = nil,
         performModelOperation: @escaping ModelOperation.Execute = ModelOperation.perform) {
        self.performModelOperation = performModelOperation
        self.clipboard = clipboard
        self.defaults = defaults
        self.history = history
        language = .preference(in: defaults)
        lifetime = ModelResidency.Interval(rawValue: defaults.object(forKey: "modelLifetime") as? Int ?? 120) ?? .short
        models = ModelSelection(defaults: defaults,
                                installed: installedModels ?? Model.allCases.filter { ModelStore(model: $0).installed })
        autoCopy = defaults.object(forKey: "autoCopy") as? Bool ?? true
        autoRetry = defaults.object(forKey: "autoRetry") as? Bool ?? true
        hideAfterCopy = defaults.bool(forKey: "hideAfterCopy")
        keepHistory = defaults.bool(forKey: "keepHistory")
        smartCopy = SmartCopy(defaults: defaults)
    }

    func refreshShortcut() {
        let key = KeyboardShortcuts.getShortcut(for: .captureFormula)
        if key != nil && !KeyboardShortcuts.isEnabled(for: .captureFormula) {
            KeyboardShortcuts.enable(.captureFormula)
        }
        let name = key?.description ?? ""
        let unavailable = key != nil && !KeyboardShortcuts.isEnabled(for: .captureFormula)
        if shortcut != name { shortcut = name }
        if conflict != unavailable { conflict = unavailable }
    }

    func selectPrimary(_ model: Model) {
        guard job == nil, model != models.primary, models.installed.contains(model) else { return }
        restoredDefaults = false
        releaseMemory()
        models.selectPrimary(model)
        if lifetime == .always { warmUp() }
    }

    func selectRetry(_ model: Model) {
        guard job == nil else { return }
        restoredDefaults = false
        models.selectRetry(model)
    }

    /// A cancelled Metal task may still be draining its command buffer. Chain
    /// jobs across readers too, so rapid retries do not stack model loads.
    private func schedule(_ action: @escaping @MainActor () async -> Void) {
        let previous = pipeline
        previous?.cancel()
        let id = UUID()
        operationID = id
        pipeline = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if !Task.isCancelled { await action() }
            guard self.operationID == id else { return }
            self.pipeline = nil
            if self.releaseAfterRead {
                self.releaseAfterRead = false
                self.releaseMemory()
            } else {
                self.residency.idle(self.lifetime)
            }
        }
    }

    func releaseMemory() {
        if job == .reading || job == .retrying {
            releaseAfterRead = true
            return
        }
        pipeline?.cancel()
        residency.release()
        ModelResidency.recycle()
        if editTask == nil { renderer = nil }
    }

    func warmUp() {
        // In per-read mode priming would immediately unload the model while
        // the user drags, then load it a second time on mouse-up.
        guard ready, job == nil, lifetime != .immediate else { return }
        let selected = models.primary
        schedule { [weak self] in
            guard let self else { return }
            let engine = self.residency.borrow(selected, primary: selected)
            do {
                try await engine.load()
                if !Task.isCancelled { await engine.prime() }
            } catch {
                if !Task.isCancelled && self.models.primary == selected { self.errorMessage = { error.localizedDescription } }
            }
        }
    }

    func refreshModelSizes() {
        modelSizes = Dictionary(uniqueKeysWithValues: Model.allCases.map { ($0, ModelStore(model: $0).localSize) })
    }

    func install(_ model: Model) {
        manage(models.installed.contains(model) ? .verify : .download, [model])
    }

    func restoreDefaultModels() {
        manage(.restore, ModelSelection.defaultModels)
    }

    func removeModel(_ model: Model) {
        manage(.remove, [model])
    }

    func importModel(from url: URL) {
        guard job == nil, url.isFileURL else { return }
        // File sizes only select the manifest. The importer verifies every byte of its staged copy.
        guard let model = Model.allCases.first(where: { ModelStore(model: $0, directory: url).installed }) else {
            url.stopAccessingSecurityScopedResource()
            dismissError()
            errorMessage = { L("Choose the complete folder for a listed model, including its weights, tokenizer and configuration.",
                               "请选择列表中某个模型的完整文件夹，包含权重、分词器和配置文件。") }
            return
        }
        manage(.importFolder(url), [model])
    }

    private func manage(_ operation: ModelOperation, _ targets: [Model]) {
        guard job == nil, !capturing, let first = targets.first else { return }
        let wasEmpty = !ready
        let old = pipeline
        let previous = models.primary
        if targets.contains(previous) { releaseMemory() }
        switchDeadline = nil
        verifiedModel = nil
        restoredDefaults = false
        modelOperation = operation
        downloading = first
        progress = 0
        dismissError()
        job = .downloading
        jobTask = Task { [self] in
            await old?.value
            defer {
                if case .importFolder(let url) = operation { url.stopAccessingSecurityScopedResource() }
                refreshModelSizes()
                modelOperation = nil
                jobTask = nil
                job = nil
                if lifetime == .always && (targets.contains(previous) || previous != models.primary || wasEmpty) {
                    warmUp()
                }
            }
            do {
                for model in targets {
                    try Task.checkCancellation()
                    let id = UUID()
                    downloadID = id
                    downloading = model
                    progress = 0
                    try await performModelOperation(operation, model) { [weak self] value in
                        Task { @MainActor [weak self] in
                            guard let self, self.job == .downloading, self.downloadID == id else { return }
                            self.progress = max(self.progress, min(value, 1))
                        }
                    }
                    // A late cancel must not hide a completed on-disk change.
                    if operation == .remove { models.didRemove(model) }
                    else {
                        models.didInstall(model, chooseRetry: operation != .restore)
                        verifiedModel = model
                    }
                }
                if operation == .restore {
                    try Task.checkCancellation()
                    models.restoreDefaults()
                    restoredDefaults = true
                }
                if wasEmpty && ready { page = .formula }
            } catch {
                guard !Task.isCancelled else { return }
                let failed = downloading.title
                errorMessage = { failed + " · " + error.localizedDescription }
            }
        }
    }

    func minimizeToMenuBar() {
        minimized = true
        _ = hideWindow()
    }

    func windowPresented() { minimized = false }

    func captureShortcut() {
        guard shortcutGate.shouldTrigger() else { return }
        snip()
    }

    private func cancelSelection(restoring: Bool = false) {
        guard capturing else { return }
        selectionID = nil
        selectionTask?.cancel()
        selectionTask = nil
        capture.cancel()
        if restoring && restoreAfterCancel && !minimized { showWindow(false) }
    }

    private func showModelSetup() {
        page = !ready && hasResult && job == nil ? .models : .formula
        showWindow(true)
    }

    func snip() {
        guard NSApp.modalWindow == nil else { return }
        if capturing { cancelSelection(restoring: true); return }
        guard ready, job != .downloading else { showModelSetup(); return }
        cancelJob()
        switchDeadline = nil
        let stamp = clipboard.changeCount
        let id = UUID()
        selectionID = id
        restoreAfterCancel = hideWindow()
        let restore = restoreAfterCancel
        // Show the crosshair before doing any model work. Even a cold start
        // only begins loading weights when the user actually starts dragging.
        selectionTask = Task(priority: .userInitiated) { [self] in
            guard selectionID == id, !Task.isCancelled else { return }
            defer {
                if selectionID == id { selectionTask = nil; selectionID = nil }
            }
            do {
                let image = try await capture.select(onDrag: { [weak self] in
                    guard let self, self.selectionID == id else { return }
                    self.warmUp()
                }, onShortcut: { [weak self] in self?.captureShortcut() })
                guard selectionID == id, !Task.isCancelled else { return }
                selectionID = nil
                selectionTask = nil
                if let image {
                    minimized = false
                    if let rect = capture.lastScreenRect { placeResult(rect) }
                    recognize(image, fromCapture: true, clipboardAtStart: stamp)
                } else if restore && !minimized { showWindow(false) }
            } catch {
                guard selectionID == id, !Task.isCancelled else { return }
                reportCaptureFailure(error)
            }
        }
    }

    func reportCaptureFailure(_ error: Error) {
        showError(error.localizedDescription, permission: error as? CaptureError == .permissionDenied)
    }

    // Permission changes are sometimes effective before a relaunch. Only
    // recheck an existing notice, never prompt at launch or on every focus.
    func refreshPermission(ifGranted check: () -> Bool = CGPreflightScreenCaptureAccess) {
        if permissionDenied && !capturing && check() { dismissError() }
    }

    func openFile() {
        guard ready, job != .downloading else { showModelSetup(); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { openImage(url) }
    }

    func openImage(_ url: URL) {
        guard url.isFileURL else { return }
        loadImage {
            defer { url.stopAccessingSecurityScopedResource() }
            return try ImagePreprocessor.read(url)
        }
    }

    private func loadImage(_ decode: @escaping @Sendable () throws -> CGImage) {
        guard ready, job != .downloading else { showModelSetup(); return }
        cancelJob()
        switchDeadline = nil
        minimized = false
        let stamp = clipboard.changeCount
        page = .formula
        dismissError()
        job = .importing
        showWindow(true)
        jobTask = Task {
            let loading = Task.detached(priority: .userInitiated, operation: decode)
            do {
                let image = try await withTaskCancellationHandler {
                    try await loading.value
                } onCancel: { loading.cancel() }
                try Task.checkCancellation()
                job = nil
                jobTask = nil
                recognize(image, clipboardAtStart: stamp)
            } catch {
                guard !Task.isCancelled else { return }
                job = nil
                showError(error.localizedDescription)
            }
        }
    }

    func pasteImage() {
        guard ready, job != .downloading else { showModelSetup(); return }
        let types: [NSPasteboard.PasteboardType] = [.png, .tiff, .init("public.jpeg"),
                                                     .init("public.heic"), .init("com.compuserve.gif")]
        if let type = clipboard.availableType(from: types), let data = clipboard.data(forType: type) {
            loadImage { try ImagePreprocessor.read(data) }
        } else if let url = clipboard.readObjects(forClasses: [NSURL.self],
                                                   options: [.urlReadingFileURLsOnly: true])?.first as? URL,
                  url.isFileURL {
            openImage(url)
        } else {
            showError(L("Copy an image to the clipboard first.", "请先复制一张图像。"))
        }
    }

    #if !MAC_APP_STORE
    func exportWord() {
        guard let mathML = current?.preview?.mathML, !mathML.isEmpty else { return }
        let dialog = NSSavePanel()
        dialog.nameFieldStringValue = L("Equation.docx", "公式.docx")
        dialog.allowedContentTypes = [UTType(filenameExtension: "docx") ?? .data]
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try WordExporter.export(mathML: mathML, to: url)
                }.value
            } catch { showError(error.localizedDescription) }
        }
    }

    #endif

    func dismissError() {
        errorMessage = nil
        permissionDenied = false
    }

    func cancelJob() {
        // Keep the operation exclusive until its staging files have been cleaned up.
        if job == .downloading {
            if modelOperation != .remove { jobTask?.cancel() }
            return
        }
        cancelSelection()
        pipeline?.cancel()
        jobTask?.cancel()
        jobTask = nil
        checking = false
        if job == .reading && current == nil { source = nil }
        job = nil
    }

    private func showError(_ message: @escaping @autoclosure () -> String, permission: Bool = false) {
        page = .formula
        errorMessage = message
        permissionDenied = permission
        showWindow(true)
    }

    func recognize(_ image: CGImage, retry: Bool = false, with override: Model? = nil, fromCapture: Bool = false,
                   clipboardAtStart: Int? = nil) {
        guard job != .downloading, !retry || ready else { return }
        atStart = false
        cancelJob()
        editTask?.cancel()
        editTask = nil
        dismissError()
        page = .formula
        switchDeadline = nil
        if !retry {
            beginCopyContext()
            editing = false
            source = image
            latex = ""
            current = nil
            alternate = nil
            warning = nil
            elapsed = nil
        }
        lastCopy = nil
        if !retry { originalChoice = nil }
        let selected = override ?? (retry ? models.retry : models.primary)
        reading = selected
        job = retry ? .retrying : .reading
        let clipboardStamp = clipboardAtStart ?? clipboard.changeCount
        if !minimized { showWindow(false) }
        schedule { [self] in
            let start = CFAbsoluteTimeGetCurrent()
            do {
                var best = try await read(image, model: selected, retry: retry)
                try Task.checkCancellation()
                if retry {
                    if current?.latex != best.latex { alternate = current }
                } else if autoRetry && !releaseAfterRead && Self.needsSecondRead(best) {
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
                checking = false
                apply(best)
                elapsed = CFAbsoluteTimeGetCurrent() - start
                job = nil
                if warning == nil {
                    if autoCopy && canCopy(format) && !retry && clipboard.changeCount == clipboardStamp {
                        writeClipboard(format, expected: clipboardStamp)
                        if lastCopy?.target == .formula && smartCopy.enabled && smartCopy.followSwitch && temporaryFormat == nil {
                            switchDeadline = .now.advanced(by: .seconds(30))
                        }
                        if copied && fromCapture && hideAfterCopy { didCopyCapture() }
                    }
                    else if keepHistory { record() }
                }
            } catch {
                guard !Task.isCancelled else { return }
                checking = false
                job = nil
                self.errorMessage = { error.localizedDescription }
            }
        }
    }

    static func needsSecondRead(_ candidate: Candidate) -> Bool {
        candidate.warning != nil && !FormulaCleaner.looksLikeProse(candidate.latex)
    }

    private func read(_ image: CGImage, model: Model, retry: Bool) async throws -> Candidate {
        reading = model
        let detailed = retry ? (!model.prefersDetailed || model != models.primary) : model.prefersDetailed
        let text = try await residency.borrow(model, primary: models.primary).recognize(image, detailed: detailed)
        try Task.checkCancellation()
        return await evaluate(text, reader: model)
    }

    private func evaluate(_ text: String, reader: ModelStore.Model? = nil) async -> Candidate {
        let prose = reader != nil && FormulaCleaner.looksLikeProse(text)
        func check() -> String? {
            FormulaCleaner.warning(for: text) ??
                (prose ? L("This looks like text. Try selecting only the equation.", "选区中可能有正文。请只框选公式。") : nil)
        }
        do {
            try Task.checkCancellation()
            let view = renderer ?? FormulaRenderer()
            renderer = view
            let rendered = try await view.render(text)
            try Task.checkCancellation()
            return Candidate(latex: text, preview: rendered, warning: check(), reader: reader)
        } catch {
            return Candidate(latex: text, preview: nil, warning: check() ?? error.localizedDescription, reader: reader)
        }
    }

    private func apply(_ candidate: Candidate) {
        current = candidate
        latex = candidate.latex
        warning = candidate.warning
        if lastCopy?.target == .formula { lastCopy = nil }
    }

    func switchResult() {
        guard let alternate else { return }
        if job == .retrying { cancelJob() }
        switchDeadline = nil
        self.alternate = current
        apply(alternate)
        elapsed = nil
    }

    private var tooLongMessage: String {
        L("This expression is too long for preview and history. You can still copy the source.", "公式过长，无法预览或保存到历史记录。仍可复制源码。")
    }

    func edit(_ text: String) {
        switchDeadline = nil
        if job == .retrying { cancelJob() }
        editTask?.cancel()
        editTask = nil
        editing = true
        latex = text
        alternate = nil
        current = nil
        elapsed = nil
        originalChoice = nil
        warning = nil
        lastCopy = nil
        guard !text.isEmpty else { return }
        guard text.utf16.count <= FormulaHistory.maxLength else {
            warning = tooLongMessage
            return
        }
        editTask = Task {
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            let value = await evaluate(text)
            guard !Task.isCancelled else { return }
            editTask = nil
            let previousCopy = lastCopy
            apply(value)
            lastCopy = previousCopy?.stamp == clipboard.changeCount ? previousCopy : nil
        }
    }

    private func beginCopyContext() {
        switchDeadline = nil
        temporaryFormat = nil
        copyApp = smartCopy.enabled ? activeApp : nil
        lastCopy = nil
    }

    /// Called only when another regular application becomes active. Never
    /// read clipboard contents or keep an application history.
    func applicationActivated(_ app: CopyApp, now: ContinuousClock.Instant = .now) {
        guard smartCopy.enabled else { return }
        activeApp = app
        guard app.id != copyApp?.id, temporaryFormat == nil,
              smartCopy.followSwitch else { return }

        if job == .reading || checking {
            copyApp = app
            return
        }
        guard let deadline = switchDeadline else { return }
        // The first destination gets one chance to adapt a fresh auto-copy.
        // A later switch can never rewrite an old result.
        switchDeadline = nil
        guard now < deadline, autoCopy, job == nil, warning == nil,
              let lastCopy, lastCopy.target == .formula, lastCopy.stamp == clipboard.changeCount else {
            refreshCopyState()
            return
        }
        let previous = format
        copyApp = app
        if previous != format {
            guard canCopy(format) else { self.lastCopy = nil; return }
            writeClipboard(format, expected: lastCopy.stamp)
        }
    }

    func setSmartCopy(_ enabled: Bool) {
        guard smartCopy.enabled != enabled else { return }
        smartCopy.enabled = enabled
        if !enabled { activeApp = nil }
        beginCopyContext()
    }

    func setFollowSwitch(_ enabled: Bool) {
        switchDeadline = nil
        smartCopy.followSwitch = enabled
    }

    func setDefaultFormat(_ value: FormulaFormat) {
        let previous = format
        smartCopy.fallback = value
        preferenceChanged(from: previous)
    }

    func setRule(_ value: FormulaFormat?, for app: CopyApp) {
        let previous = format
        smartCopy.set(value, for: app)
        if app.id == copyApp?.id { temporaryFormat = nil }
        preferenceChanged(from: previous)
    }

    func resetRule(for app: CopyApp) {
        let previous = format
        smartCopy.reset(app)
        if app.id == copyApp?.id { temporaryFormat = nil }
        preferenceChanged(from: previous)
    }

    private func preferenceChanged(from previous: FormulaFormat) {
        // A settings change should never take ownership of the clipboard.
        switchDeadline = nil
        if previous != format && lastCopy?.target == .formula { lastCopy = nil }
    }

    func copy(mathML: Bool = false) {
        if !mathML, let image = originalImage {
            switchDeadline = nil
            guard let item = NSPasteboardItem.pngImage(image) else {
                errorMessage = { L("Couldn’t copy the original image.", "无法复制原图。") }
                return
            }
            writeClipboard(item, target: .original)
            return
        }
        let choice: FormulaFormat = mathML ? .mathML : format
        guard canCopy(choice) else { return }
        if job == .retrying { cancelJob() }
        switchDeadline = nil
        if mathML { showOriginal = false; temporaryFormat = .mathML }
        writeClipboard(choice)
    }

    private func writeClipboard(_ choice: FormulaFormat, expected: Int? = nil) {
        lastCopy = nil
        guard let item = choice.pasteboardItem(latex: latex, preview: current?.preview) else {
            errorMessage = { L("Couldn’t prepare this format. Choose LaTeX to copy the source.", "无法生成所选格式。请选择 LaTeX 复制源码。") }
            return
        }
        if let expected, expected != clipboard.changeCount { return }
        writeClipboard(item, target: .formula)
    }

    private func writeClipboard(_ item: NSPasteboardItem, target: CopyTarget) {
        clipboard.clearContents()
        guard clipboard.writeObjects([item]) else {
            lastCopy = nil
            errorMessage = { L("The clipboard is unavailable. Try copying again.", "无法写入剪贴板，请重试。") }
            return
        }
        lastCopy = (target, clipboard.changeCount)
        if target == .formula && keepHistory && latex.utf16.count <= FormulaHistory.maxLength { record() }
    }

    func chooseFormat(_ newFormat: FormulaFormat) {
        guard canCopy(newFormat) else { return }
        showOriginal = false
        let previous = format
        switchDeadline = nil
        if smartCopy.enabled {
            temporaryFormat = newFormat
        } else {
            smartCopy.fallback = newFormat
            temporaryFormat = nil
        }
        updateCopiedResult(from: previous)
    }

    func useAutomaticFormat() {
        showOriginal = false
        let previous = format
        switchDeadline = nil
        temporaryFormat = nil
        updateCopiedResult(from: previous)
    }

    private func updateCopiedResult(from previous: FormulaFormat) {
        // Choosing the current format pins it for this result without a second copy.
        refreshCopyState()
        guard previous != format, let lastCopy, lastCopy.target == .formula else { return }
        self.lastCopy = nil
        if autoCopy && warning == nil && canCopy(format) { writeClipboard(format, expected: lastCopy.stamp) }
    }

    func refreshCopyState() {
        if let lastCopy, lastCopy.stamp != clipboard.changeCount {
            self.lastCopy = nil
            switchDeadline = nil
        }
    }

    private func record() {
        do { try history.record(latex) }
        catch { self.errorMessage = { L("Couldn’t save formula history.", "无法保存历史记录。") } }
    }

    func clearHistory() {
        do { try history.clear() }
        catch { self.errorMessage = { L("Couldn’t clear formula history.", "无法清空历史记录。") } }
    }

    func restore(_ text: String) {
        guard job != .downloading else { return }
        atStart = false
        cancelJob()
        dismissError()
        page = .formula
        elapsed = nil
        source = nil
        beginCopyContext()
        edit(text)
    }
}
