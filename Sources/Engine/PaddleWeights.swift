import Foundation
import MLX

/// The 8-bit conversion quantizes individual matrices. Its convolutions,
/// normalization parameters and some projections are still bfloat16.
struct PaddleWeights {
    private let arrays: [String: MLXArray]
    private static let embedding = "language_model.model.embed_tokens"
    private static let groupSize = 64

    init(store: ModelStore) throws {
        let weights = try MLX.loadArrays(url: store.directory.appending(path: "model.safetensors"))
        let quantized = store.model == .paddle
        let embeddingShape = [103424, quantized ? 256 : 1024]
        guard store.model.isPaddle,
              weights[Self.embedding + ".weight"]?.shape == embeddingShape,
              weights["language_model.lm_head.weight"]?.shape == embeddingShape,
              weights["visual.embeddings.patch_embedding.weight"]?.shape == [1152, 14, 14, 3],
              weights["language_model.model.norm.weight"]?.shape == [1024] else {
            throw RecognitionError.invalidModel("model.safetensors")
        }
        for (key, value) in weights where value.dtype == .uint32 {
            let path = String(key.dropLast(".weight".count))
            guard quantized, key.hasSuffix(".weight"), value.ndim == 2,
                  let scales = weights[path + ".scales"],
                  scales.shape == [value.dim(0), value.dim(1) * 4 / Self.groupSize],
                  weights[path + ".biases"]?.shape == scales.shape else {
                throw RecognitionError.invalidModel(key)
            }
        }
        arrays = weights
    }

    private func get(_ key: String) throws -> MLXArray {
        guard let array = arrays[key] else { throw RecognitionError.invalidModel(key) }
        return array
    }

    func tensor(_ key: String) throws -> MLXArray {
        let array = try get(key)
        guard array.dtype == .uint32 else { return array }
        let path = String(key.dropLast(".weight".count))
        return try dequantized(array, scales: get(path + ".scales"), biases: get(path + ".biases"),
                               groupSize: Self.groupSize, bits: 8)
    }

    /// Select just the requested rows before dequantizing a 103,424-token vocabulary.
    func embed(_ tokens: [Int]) throws -> MLXArray {
        let indices = MLXArray(tokens.map(Int32.init))
        let path = Self.embedding
        func rows(_ suffix: String) throws -> MLXArray {
            try get(path + suffix).take(indices, axis: 0)
        }
        let table = try rows(".weight")
        let result: MLXArray
        if table.dtype == .uint32 {
            result = try dequantized(table, scales: rows(".scales"), biases: rows(".biases"),
                                     groupSize: Self.groupSize, bits: 8)
        } else {
            result = table
        }
        return result.expandedDimensions(axis: 0)
    }

    func linear(_ input: MLXArray, _ path: String) throws -> MLXArray {
        let matrix = try get(path + ".weight")
        let packed = matrix.dtype == .uint32
        guard matrix.ndim == 2, input.dim(-1) == matrix.dim(1) * (packed ? 4 : 1) else {
            throw RecognitionError.invalidModel(path)
        }
        let output: MLXArray
        if packed {
            output = try quantizedMM(input, matrix, scales: get(path + ".scales"),
                                     biases: get(path + ".biases"), groupSize: Self.groupSize, bits: 8)
        } else {
            output = matmul(input, matrix.T)
        }
        if let bias = arrays[path + ".bias"] { return output + bias }
        return output
    }
}
