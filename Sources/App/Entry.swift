import AppKit

@main
enum Entry {
    @MainActor
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if let command = arguments.first, command.hasPrefix("--"),
           ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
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
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private static func cli(_ command: String, paths: [String]) async throws {
        let usage = "Usage: LatexOCR --list-models | [--model SLUG] (--download | --recognize IMAGE [IMAGE ...])"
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
        var model = ModelStore.Model.glm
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
        guard action == "--recognize", !inputs.isEmpty else {
            FileHandle.standardError.write(Data("\(usage)\n".utf8))
            exit(2)
        }
        let engine = RecognitionEngine(store: store)
        for path in inputs {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            let start = CFAbsoluteTimeGetCurrent()
            var row: [String: Any] = ["path": url.path, "model": model.slug]
            do {
                let image = try ImagePreprocessor.read(url)
                row["latex"] = try await engine.recognize(image, detailed: model.prefersDetailed)
            } catch {
                row["error"] = error.localizedDescription
            }
            row["milliseconds"] = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            let json = try JSONSerialization.data(withJSONObject: row, options: [.withoutEscapingSlashes])
            FileHandle.standardOutput.write(json + Data([10]))
        }
    }
}
