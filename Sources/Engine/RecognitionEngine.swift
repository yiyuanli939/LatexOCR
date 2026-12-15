import CoreImage
import Foundation
import MLXLMCommon
import MLXVLM

/// Each recognition is a fresh, image-only conversation using shared weights.
actor RecognitionEngine {
    let store: ModelStore
    private var loading: Task<ModelContainer, Error>?

    init(store: ModelStore) {
        self.store = store
    }

    @discardableResult
    func load() async throws -> ModelContainer {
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

    func recognize(_ image: CGImage, detailed: Bool = false) async throws -> String {
        let normalized = try ImagePreprocessor.prepare(image, detailed: detailed)
        let container = try await load()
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
        let stream = try await container.generate(
            input: input, parameters: GenerateParameters(maxTokens: 1024, temperature: 0))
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
        let result = FormulaCleaner.compact(FormulaCleaner.clean(text))
        guard !result.isEmpty else { throw RecognitionError.empty }
        return result
    }
}
