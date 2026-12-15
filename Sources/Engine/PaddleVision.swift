import MLX
import MLXNN

/// Single-image PaddleOCR-VL 1.8 vision tower. The patch sequence stays in
/// raster order through every encoder layer. Only the projector merges patches.
struct PaddleVision {
    let weights: PaddleWeights

    private static let patch = PaddleInput.patch
    private static let channels = 1152
    private static let heads = 16
    private static let headSize = channels / heads

    /// Input is normalized RGB [1, H, W, 3]. Output is [1, H/28 * W/28, 1024].
    func encode(_ pixels: MLXArray) throws -> MLXArray {
        let step = 2 * Self.patch
        guard pixels.ndim == 4, pixels.dim(0) == 1, pixels.dim(3) == 3,
              pixels.dim(1) >= step, pixels.dim(2) >= step,
              pixels.dim(1).isMultiple(of: step), pixels.dim(2).isMultiple(of: step)
        else { throw RecognitionError.invalidImage }

        let rows = pixels.dim(1) / Self.patch
        let columns = pixels.dim(2) / Self.patch
        let count = rows * columns
        let kernel = try weights.tensor("visual.embeddings.patch_embedding.weight")
        let bias = try weights.tensor("visual.embeddings.patch_embedding.bias")
        guard kernel.shape == [Self.channels, Self.patch, Self.patch, 3], bias.shape == [Self.channels]
        else { throw RecognitionError.invalidModel("visual.embeddings.patch_embedding") }
        let patches = conv2d(pixels.asType(kernel.dtype), kernel, stride: IntOrPair(Self.patch)) + bias
        let positions = try positionEmbedding(rows: rows, columns: columns)
        var x = (patches + positions).reshaped(1, count, Self.channels)
        let rotary = Rotary(rows: rows, columns: columns)

        for i in 0..<27 {
            try Task.checkCancellation()
            let layer = "visual.layers.\(i)"
            let normalized = try norm(x, layer + ".layer_norm1")
            let attention = try attend(normalized, rotary: rotary, path: layer + ".self_attn")
            x = x + attention
            let residual = try norm(x, layer + ".layer_norm2")
            let hidden = try weights.linear(residual, layer + ".mlp.fc1")
            let update = try weights.linear(geluApproximate(hidden), layer + ".mlp.fc2")
            x = x + update
        }

        x = try norm(x, "visual.post_layernorm")
        x = try norm(x, "visual.projector.pre_norm")
        let blocks = x.reshaped(1, rows / 2, 2, columns / 2, 2, Self.channels)
            .transposed(0, 1, 3, 2, 4, 5)
            .reshaped(1, count / 4, 4 * Self.channels)
        let hidden = try weights.linear(blocks, "visual.projector.linear_1")
        return try weights.linear(gelu(hidden), "visual.projector.linear_2")
    }

    private func norm(_ x: MLXArray, _ path: String) throws -> MLXArray {
        let scale = try weights.tensor(path + ".weight")
        let bias = try weights.tensor(path + ".bias")
        guard scale.shape == [Self.channels], bias.shape == scale.shape
        else { throw RecognitionError.invalidModel(path) }
        return MLXFast.layerNorm(x, weight: scale, bias: bias, eps: 1e-6)
    }

    /// Bilinear interpolation at pixel centers, with the edge values extended.
    /// Explicit output sizes avoid rounding a fractional upsample factor twice.
    private func positionEmbedding(rows: Int, columns: Int) throws -> MLXArray {
        let table = try weights.tensor("visual.embeddings.position_embedding.weight")
        let side = 27
        guard table.shape == [side * side, Self.channels]
        else { throw RecognitionError.invalidModel("visual.embeddings.position_embedding") }
        func coordinate(_ count: Int) -> MLXArray {
            let position = (arange(count, dtype: .float32) + 0.5) * Float(side) / Float(count) - 0.5
            return clip(position, min: 0, max: side - 1)
        }
        let y = coordinate(rows).reshaped(rows, 1)
        let x = coordinate(columns).reshaped(1, columns)
        let row = y.floor()
        let col = x.floor()
        let dy = (y - row).expandedDimensions(axis: -1)
        let dx = (x - col).expandedDimensions(axis: -1)
        func sample(_ r: MLXArray, _ c: MLXArray) -> MLXArray {
            let indices = (r * side + c).asType(.int32).reshaped(-1)
            return table.take(indices, axis: 0).reshaped(rows, columns, Self.channels)
        }
        let nextRow = MLX.ceil(y)
        let nextCol = MLX.ceil(x)
        let top = (1 - dx) * sample(row, col) + dx * sample(row, nextCol)
        let bottom = (1 - dx) * sample(nextRow, col) + dx * sample(nextRow, nextCol)
        return ((1 - dy) * top + dy * bottom).asType(table.dtype)
    }

    private func attend(_ x: MLXArray, rotary: Rotary, path: String) throws -> MLXArray {
        let count = x.dim(1)
        let qkv = try weights.linear(x, path + ".qkv")
        guard qkv.shape == [1, count, 3 * Self.channels]
        else { throw RecognitionError.invalidModel(path + ".qkv") }
        let heads = qkv.reshaped(1, count, 3, Self.heads, Self.headSize)
            .transposed(2, 0, 3, 1, 4)

        // MLX 0.31 supports fused Metal attention for 80 but not 72 channels.
        // Zero-padding leaves dot products unchanged and avoids the large
        // [16, count, count] score matrix. Keep the original attention scale.
        func pad(_ a: MLXArray) -> MLXArray {
            padded(a, widths: [0, 0, 0, .init((0, 80 - Self.headSize))])
        }
        let attended = MLXFast.scaledDotProductAttention(
            queries: pad(rotary.apply(heads[0])), keys: pad(rotary.apply(heads[1])),
            values: pad(heads[2]), scale: 1 / Float(Self.headSize).squareRoot(), mask: nil)
        let features = attended[.ellipsis, ..<Self.headSize]
            .transposed(0, 2, 1, 3).reshaped(1, count, Self.channels)
        return try weights.linear(features, path + ".out_proj")
    }

    private struct Rotary {
        let cosine: MLXArray
        let sine: MLXArray

        init(rows: Int, columns: Int) {
            let bands = PaddleVision.headSize / 4
            let exponent = arange(bands, dtype: .float32) / Float(bands)
            let inverse = 1 / MLX.pow(Float(10_000), exponent)
            let y = MLX.outer(arange(rows, dtype: .float32), inverse).reshaped(rows, 1, bands)
            let x = MLX.outer(arange(columns, dtype: .float32), inverse).reshaped(1, columns, bands)
            let shape = [rows, columns, bands]
            let angles = concatenated([broadcast(y, to: shape), broadcast(x, to: shape)], axis: -1)
            let phase = concatenated([angles, angles], axis: -1)
                .reshaped(1, 1, rows * columns, PaddleVision.headSize)
            cosine = phase.cos()
            sine = phase.sin()
        }

        func apply(_ x: MLXArray) -> MLXArray {
            let (first, second) = x.split(axis: -1)
            let rotated = concatenated([-second, first], axis: -1)
            return (x * cosine + rotated * sine).asType(x.dtype)
        }
    }
}
