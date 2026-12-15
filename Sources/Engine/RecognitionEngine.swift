import CoreImage
import Foundation
import MLXLMCommon
import MLXVLM

/// Each recognition is a fresh, image-only conversation using shared weights.
actor RecognitionEngine {
    let store: ModelStore
    private var loading: Task<ModelContainer, Error>?
    private var paddle: PaddleModel?
    private var primed = false

    init(store: ModelStore) {
        self.store = store
    }

    func load() async throws {
        if store.model.isPaddle {
            guard paddle == nil else { return }
            guard store.installed else { throw RecognitionError.missingModel }
            paddle = try PaddleModel(store: store)
        } else {
            _ = try await container()
        }
    }

    private func container() async throws -> ModelContainer {
        if let loading { return try await loading.value }
        guard store.installed else { throw RecognitionError.missingModel }
        let task = Task { [store] in
            try await VLMModelFactory.shared.loadContainer(
                configuration: ModelConfiguration(directory: store.directory))
        }
        loading = task
        do { return try await task.value }
        catch {
            loading = nil
            throw error
        }
    }

    /// Compile the first image pass in the background using a tiny synthetic
    /// equals sign. Never touch the user's screen, files or clipboard.
    func prime() async {
        guard !primed, !Task.isCancelled,
              let ctx = CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8,
                                  bytesPerRow: 80, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 40))
        ctx.setFillColor(gray: 0, alpha: 1)
        for y in [14, 24] { ctx.fill(CGRect(x: 25, y: y, width: 30, height: 2)) }
        guard let sample = ctx.makeImage() else { return }
        _ = try? await infer(sample, detailed: false, tokenLimit: 1)
    }

    func recognize(_ image: CGImage, detailed: Bool = false) async throws -> String {
        try await infer(image, detailed: detailed, tokenLimit: 1024)
    }

    private func infer(_ image: CGImage, detailed: Bool, tokenLimit: Int) async throws -> String {
        let normalized = try ImagePreprocessor.prepare(image, detailed: detailed)
        if store.model.isPaddle {
            try await load()
            guard let paddle else { throw RecognitionError.missingModel }
            try Task.checkCancellation()
            primed = true
            let text = try paddle.recognize(normalized, tokenLimit: tokenLimit)
            try Task.checkCancellation()
            return tokenLimit == 1 ? "" : try finish(text)
        }
        let container = try await container()
        try Task.checkCancellation()
        // Supply the pixels explicitly. The prompt convenience initializer in
        // mlx-swift-lm 2.31.3 can produce a text-only input for this processor.
        let prompt = store.model.isGLM ? "Formula Recognition:" :
            "Transcribe the equation in the image exactly into LaTeX. Return only the LaTeX source, without delimiters or explanations. Do not solve it."
        let parts = [["type": "image"], ["type": "text", "text": prompt]]
        let input = try await container.prepare(input: UserInput(
            messages: [["role": "user", "content": parts]],
            images: [.ciImage(CIImage(cgImage: normalized))]))
        guard input.image != nil else { throw RecognitionError.invalidImage }
        try Task.checkCancellation()
        primed = true
        let stream = try await container.generate(
            input: input, parameters: GenerateParameters(maxTokens: tokenLimit, temperature: 0))
        var text = ""
        for await event in stream {
            try Task.checkCancellation()
            switch event {
            case .chunk(let chunk): text += chunk
            case .info(let info):
                if info.stopReason == .length { throw RecognitionError.tooLong }
            case .toolCall: break
            }
        }
        try Task.checkCancellation()
        return try finish(text)
    }

    private func finish(_ text: String) throws -> String {
        let clean = FormulaCleaner.clean(text)
        let result = FormulaCleaner.looksLikeProse(clean) ? clean : FormulaCleaner.compact(clean)
        guard !result.isEmpty else { throw RecognitionError.empty }
        return result
    }
}
