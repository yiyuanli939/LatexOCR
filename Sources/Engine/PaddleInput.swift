import CoreGraphics
import Foundation
import MLX

/// Single-image input for the two pinned PaddleOCR-VL 1.8 checkpoints.
enum PaddleInput {
    static let patch = 14
    static let stride = patch * 2
    static let minArea = 112_896
    static let maxArea = 1_003_520

    /// Match the model's smart resize, including expansion of very small crops.
    static func size(width: Int, height: Int) throws -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { throw RecognitionError.invalidImage }
        let unit = Double(stride)
        let expand = max(1, unit / Double(min(width, height)))
        let w = (Double(width) * expand).rounded(.toNearestOrEven)
        let h = (Double(height) * expand).rounded(.toNearestOrEven)
        guard max(w, h) <= 200 * min(w, h) else { throw RecognitionError.invalidImage }
        let area = (w / unit).rounded(.toNearestOrEven) * (h / unit).rounded(.toNearestOrEven) * unit * unit
        let scale: Double
        let rounding: FloatingPointRoundingRule
        if area < Double(minArea) {
            scale = sqrt(Double(minArea) / (w * h))
            rounding = .up
        } else if area > Double(maxArea) {
            scale = sqrt(Double(maxArea) / (w * h))
            rounding = .down
        } else {
            scale = 1
            rounding = .toNearestOrEven
        }
        func dimension(_ value: Double) -> Int {
            max(1, Int((value * scale / unit).rounded(rounding))) * stride
        }
        return (dimension(w), dimension(h))
    }

    static func pixels(_ image: CGImage) throws -> MLXArray {
        let (width, height) = try size(width: image.width, height: image.height)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else {
            throw RecognitionError.invalidImage
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = withExtendedLifetime(context) {
            Array(UnsafeBufferPointer(start: data, count: width * height))
        }
        let channel = MLXArray(bytes, [1, height, width]).asType(.float32) / 127.5 - 1
        return stacked([channel, channel, channel], axis: -1)
    }
}

struct PaddleVocabulary {
    // Fixed tokenization of the checkpoints' chat_template.jinja with the task
    // "Formula Recognition:". Insert the visual embeddings between these runs.
    // <|begin_of_sentence|>User: <|IMAGE_START|>
    static let prefix = [100273, 2969, 93963, 93919, 101305]
    // <|IMAGE_END|>Formula Recognition:\nAssistant:\n
    static let suffix = [101306, 59352, 93514, 93963, 23, 92267, 93963, 23]
    static let end = 2
    static let endOfSentence = 100272

    private let pieces: [String]

    init(directory: URL) throws {
        struct DataFile: Decodable {
            struct Vocabulary: Decodable { let vocab: [String: Int] }
            let model: Vocabulary
        }
        let data = try Data(contentsOf: directory.appending(path: "tokenizer.json"))
        let vocabulary = try JSONDecoder().decode(DataFile.self, from: data).model.vocab
        guard vocabulary["Formula"] == 59352, vocabulary["▁Recognition"] == 93514,
              vocabulary["<0x0A>"] == 23, vocabulary["</s>"] == Self.end,
              vocabulary["<|end_of_sentence|>"] == Self.endOfSentence else {
            throw RecognitionError.invalidModel("tokenizer.json")
        }
        var decoded = [String](repeating: "", count: Self.endOfSentence)
        for (piece, id) in vocabulary where decoded.indices.contains(id) { decoded[id] = piece }
        // Swift dictionary keys coalesce four pairs of canonically equivalent
        // Bengali strings. Both token IDs in each pinned pair must still decode.
        for (a, b) in [(8066, 97020), (36861, 41870), (48266, 99726), (73443, 88320)] {
            if decoded[a].isEmpty { decoded[a] = decoded[b] }
            if decoded[b].isEmpty { decoded[b] = decoded[a] }
        }
        guard !decoded.contains("") else { throw RecognitionError.invalidModel("tokenizer.json") }
        pieces = decoded
    }

    /// SentencePiece space marker followed by byte fallback and concatenation.
    /// Decode byte sequences together to preserve multi-byte math symbols.
    func decode(_ tokens: [Int]) throws -> String {
        var bytes = [UInt8]()
        for token in tokens {
            guard pieces.indices.contains(token), token > Self.end, !pieces[token].isEmpty else {
                throw RecognitionError.empty
            }
            if (13...268).contains(token) {
                bytes.append(UInt8(token - 13))
            } else {
                bytes.append(contentsOf: pieces[token].replacingOccurrences(of: "▁", with: " ").utf8)
            }
        }
        guard let text = String(bytes: bytes, encoding: .utf8) else { throw RecognitionError.empty }
        return text
    }
}
