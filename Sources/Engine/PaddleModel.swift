import CoreGraphics
import Foundation
import MLX
import MLXNN
import MLXLMCommon

/// Single-crop PaddleOCR-VL 1.8 inference. The vision tower and ERNIE decoder
/// use the original MLX checkpoint names, for both BF16 and affine 8-bit.
struct PaddleModel {
    private let weights: PaddleWeights
    private let vocabulary: PaddleVocabulary
    private static let layers = 18
    private static let headSize = 128

    init(store: ModelStore) throws {
        vocabulary = try PaddleVocabulary(directory: store.directory)
        weights = try PaddleWeights(store: store)
    }

    func recognize(_ normalized: CGImage, tokenLimit: Int) throws -> String {
        let pixels = try PaddleInput.pixels(normalized)
        let rows = pixels.dim(1) / PaddleInput.stride
        let columns = pixels.dim(2) / PaddleInput.stride
        let vision = try PaddleVision(weights: weights).encode(pixels)
        guard vision.shape == [1, rows * columns, 1024] else {
            throw RecognitionError.invalidModel("visual.projector")
        }
        let prefix = PaddleVocabulary.prefix, suffix = PaddleVocabulary.suffix
        var input = try concatenated([weights.embed(prefix), vision, weights.embed(suffix)], axis: 1)
        var rotary = Rotary(positions: Self.promptPositions(rows: rows, columns: columns))
        var nextPosition = prefix.count + max(rows, columns) + suffix.count

        // No visual state or continuation tokens are reused between captures.
        let cache = (0..<Self.layers).map { _ in KVCacheSimple() }
        var tokens = [Int]()
        for _ in 0..<tokenLimit {
            try Task.checkCancellation()
            let logits = try decode(input, rotary: rotary, cache: cache)
            let id = argMax(logits).item(Int.self)
            if id == PaddleVocabulary.end || id == PaddleVocabulary.endOfSentence {
                return try vocabulary.decode(tokens)
            }
            tokens.append(id)
            if tokenLimit == 1 { return "" } // Pipeline priming ends after the first prediction.
            input = try weights.embed([id])
            rotary = Rotary(positions: [Position(repeating: nextPosition)])
            nextPosition += 1
        }
        throw RecognitionError.tooLong
    }

    private func decode(_ input: MLXArray, rotary: Rotary, cache: [KVCacheSimple]) throws -> MLXArray {
        var x = input
        let count = input.dim(1)
        func norm(_ x: MLXArray, _ name: String) throws -> MLXArray {
            let scale = try weights.tensor(name + ".weight")
            guard scale.shape == [1024] else { throw RecognitionError.invalidModel(name) }
            return MLXFast.rmsNorm(x, weight: scale, eps: 1e-5)
        }
        for (i, layerCache) in cache.enumerated() {
            let layer = "language_model.model.layers.\(i)"
            let attention = layer + ".self_attn."
            let hidden = try norm(x, layer + ".input_layernorm")
            func project(_ key: String, heads: Int) throws -> MLXArray {
                let output = try weights.linear(hidden, attention + key + "_proj")
                guard output.dim(-1) == heads * Self.headSize else {
                    throw RecognitionError.invalidModel(attention + key)
                }
                return output.reshaped(1, count, heads, Self.headSize).transposed(0, 2, 1, 3)
            }
            let queries = try rotary.apply(project("q", heads: 16))
            let key = try rotary.apply(project("k", heads: 2))
            let value = try project("v", heads: 2)
            let (keys, values) = layerCache.update(keys: key, values: value)
            let context = MLXFast.scaledDotProductAttention(
                queries: queries, keys: keys, values: values,
                scale: 1 / Float(Self.headSize).squareRoot(), mask: count == 1 ? .none : .causal
            ).transposed(0, 2, 1, 3).reshaped(1, count, -1)
            x = try x + weights.linear(context, attention + "o_proj")
            let residual = try norm(x, layer + ".post_attention_layernorm")
            let gate = try weights.linear(residual, layer + ".mlp.gate_proj")
            let up = try weights.linear(residual, layer + ".mlp.up_proj")
            x = try x + weights.linear(silu(gate) * up, layer + ".mlp.down_proj")
        }
        // Only the newest position needs a full-vocabulary projection.
        let last = try norm(x[0, -1, 0...].reshaped(1, -1), "language_model.model.norm")
        return try weights.linear(last, "language_model.lm_head")
    }

    typealias Position = SIMD3<Int>

    /// Text uses equal positions on every axis. The single time step of an
    /// image has separate row and column positions, followed by compact text.
    static func promptPositions(rows: Int, columns: Int) -> [Position] {
        let start = PaddleVocabulary.prefix.count
        var positions = (0..<start).map { Position(repeating: $0) }
        for row in 0..<rows {
            for column in 0..<columns {
                positions.append(Position(start, start + row, start + column))
            }
        }
        let tail = start + max(rows, columns)
        positions += PaddleVocabulary.suffix.indices.map { Position(repeating: tail + $0) }
        return positions
    }

    private struct Rotary {
        private static let frequencies = (0..<64).map { pow(Float(500_000), -Float($0) / 64) }
        let cosine: MLXArray
        let sine: MLXArray

        init(positions: [Position]) {
            // Sectioned half-split multi-axis RoPE: 16 time, 24 row, 24 column.
            var phase = [Float]()
            phase.reserveCapacity(positions.count * 64)
            for position in positions {
                for (i, frequency) in Self.frequencies.enumerated() {
                    phase.append(frequency * Float(position[i < 16 ? 0 : i < 40 ? 1 : 2]))
                }
            }
            let half = MLXArray(phase, [1, 1, positions.count, 64])
            let angles = concatenated([half, half], axis: -1)
            cosine = cos(angles)
            sine = sin(angles)
        }

        func apply(_ x: MLXArray) -> MLXArray {
            let (a, b) = x.split(axis: -1)
            return (x * cosine + concatenated([-b, a], axis: -1) * sine).asType(x.dtype)
        }
    }
}
