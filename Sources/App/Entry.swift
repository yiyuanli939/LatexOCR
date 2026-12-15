import AppKit

@main
enum Entry {
    @MainActor
    static func main() {
        ModelResidency.configure()
        let arguments = Array(CommandLine.arguments.dropFirst())
        let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if let command = arguments.first, command.hasPrefix("--"), !isTestHost {
            Task.detached {
                do {
                    try await cli(command, paths: Array(arguments.dropFirst()))
                    exit(EXIT_SUCCESS)
                } catch {
                    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
                    exit(EXIT_FAILURE)
                }
            }
            dispatchMain()
        }
        #if DEBUG && !MAC_APP_STORE
        // A second menu-bar process can cover the selection with its own
        // permission prompt. Leave the running app and its edits untouched.
        if !isTestHost,
           NSRunningApplication.runningApplications(withBundleIdentifier: "org.latexocr.LatexOCR")
            .contains(where: { !$0.isTerminated && $0.activationPolicy != .prohibited }) {
            NSLog("LatexOCR is already running. Quit it before starting LatexOCR Debug.")
            return
        }
        #endif
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private static func cli(_ command: String, paths: [String]) async throws {
        let usage = "Usage: LatexOCR --list-models | [--model SLUG] (--download | --recognize IMAGE... | --profile IMAGE... | --profile-cycles N IMAGE)"
        if command == "--help" { print(usage); return }
        if command == "--list-models" {
            for model in ModelStore.Model.allCases {
                let state = ModelStore(model: model).installed ? "installed" : "available"
                print([model.slug, model.title, model.sizeLabel, state].joined(separator: "\t"))
            }
            return
        }
        var action = command
        var inputs = paths
        var model = ModelStore.Model.preferred
        if command == "--model" {
            guard paths.count >= 2, let selected = ModelStore.Model.allCases.first(where: { $0.slug == paths[0] }) else {
                FileHandle.standardError.write(Data("Specify a model from --list-models.\n\(usage)\n".utf8))
                exit(2)
            }
            model = selected
            action = paths[1]
            inputs = Array(paths.dropFirst(2))
        } else if command == "--download-qwen" || command == "--recognize-qwen" {
            model = .qwen
            action = String(command.dropLast(5))
        }
        let store = ModelStore(model: model)
        if action == "--download" && inputs.isEmpty {
            try await store.download { _ in }
            print("Verified \(store.directory.path)")
            return
        }
        if action == "--profile-cycles", inputs.count == 2, let count = Int(inputs[0]), count > 0 {
            try await profileCycles(count, imagePath: inputs[1], store: store)
            return
        }
        let profile = action == "--profile"
        guard (action == "--recognize" || profile), !inputs.isEmpty else {
            FileHandle.standardError.write(Data("\(usage)\n".utf8))
            exit(2)
        }
        try await recognize(inputs, store: store, profile: profile)
        if profile {
            // The recognition scope has ended. This last sample deliberately
            // purges recyclable buffers to distinguish them from live weights.
            try emit(["model": model.slug, "phase": "released", "memory": ResourceMetrics.afterRelease()])
        }
    }

    /// Use a single decoded fixture and process, with a new engine per cycle.
    private static func profileCycles(_ count: Int, imagePath: String, store: ModelStore) async throws {
        let image = try ImagePreprocessor.read(URL(fileURLWithPath: imagePath).standardizedFileURL)
        let model = store.model
        func record(_ cycle: Int, _ phase: String, _ memory: [String: Int], delay: Int? = nil) throws {
            var row: [String: Any] = ["model": model.slug, "cycle": cycle, "phase": phase, "memory": memory]
            if let delay { row["delayMs"] = delay }
            try emit(row)
        }
        func read(_ cycle: Int) async throws {
            let engine = RecognitionEngine(store: store)
            try await engine.load()
            try record(cycle, "loaded", ResourceMetrics.snapshot(includeDevice: true))
            _ = try await engine.recognize(image, detailed: model.prefersDetailed)
            try withExtendedLifetime(engine) {
                try record(cycle, "read", ResourceMetrics.snapshot(includeDevice: true))
            }
        }

        try record(0, "baseline", ResourceMetrics.sample(includeDevice: true))
        let clock = ContinuousClock()
        for cycle in 1...count {
            try await read(cycle)
            let released = ResourceMetrics.afterRelease(includeDevice: true)
            let start = clock.now
            try record(cycle, "released", released, delay: 0)
            // Keep subsequent samples passive so a second purge cannot mask
            // delayed cleanup. Measure offsets from the same release event.
            for delay in cycle == count ? [100, 500, 2000, 5000] : [500] {
                try await clock.sleep(until: start + .milliseconds(delay), tolerance: .milliseconds(1))
                try record(cycle, "released", ResourceMetrics.sample(includeDevice: true), delay: delay)
            }
        }
    }

    private static func recognize(_ inputs: [String], store: ModelStore, profile: Bool) async throws {
        let model = store.model
        let engine = RecognitionEngine(store: store)
        for (index, path) in inputs.enumerated() {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            var row: [String: Any] = ["model": model.slug]
            if !profile { row["path"] = url.path }
            let start = DispatchTime.now().uptimeNanoseconds
            do {
                let image = try ImagePreprocessor.read(url)
                let latex = try await engine.recognize(image, detailed: model.prefersDetailed)
                if !profile { row["latex"] = latex }
            } catch {
                row["error"] = error.localizedDescription
            }
            row["milliseconds"] = (DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            if profile {
                row["phase"] = index == 0 ? "cold" : "warm"
                row["memory"] = withExtendedLifetime(engine) { ResourceMetrics.snapshot() }
            }
            try emit(row)
        }
    }

    private static func emit(_ row: [String: Any]) throws {
        let json = try JSONSerialization.data(withJSONObject: row, options: [.withoutEscapingSlashes])
        FileHandle.standardOutput.write(json + Data([10]))
    }
}
