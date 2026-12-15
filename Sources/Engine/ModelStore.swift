import CryptoKit
import Foundation

enum RecognitionError: LocalizedError {
    case missingModel, invalidModel(String), downloadFailed(String), invalidImage, empty, tooLong
    var errorDescription: String? {
        switch self {
        case .missingModel: return "Download the selected model in LatexOCR first."
        case .invalidModel(let file): return "The file \(file) failed verification. Download the model again."
        case .downloadFailed(let file): return "Couldn’t download \(file) from Hugging Face. Check your connection and try again."
        case .invalidImage: return "Choose a readable image or select a larger area around the equation."
        case .empty: return "No formula found. Select one equation with a small margin."
        case .tooLong: return "The result was incomplete. Try a smaller selection."
        }
    }
}

/// All network requests are explicit, fixed-revision downloads. No image is sent.
struct ModelStore: Sendable {
    static let support = URL.applicationSupportDirectory.appending(path: "LatexOCR", directoryHint: .isDirectory)
    fileprivate typealias Artifact = (name: String, size: Int64, hash: String)

    /// Raw values are also existing on-disk directory names. CLI slugs and
    /// display titles can change without invalidating installed downloads.
    enum Model: String, CaseIterable, Sendable {
        case glm = "GLM-OCR-8bit"
        case glmBF16 = "GLM-OCR-bf16"
        case qwen = "Qwen3-VL-2B-Instruct-4bit"
        case qwen4B = "Qwen3-VL-4B-Instruct-4bit"

        var slug: String { manifest.slug }
        var title: String { manifest.title }
        var revision: String { manifest.revision }
        var isGLM: Bool { self == .glm || self == .glmBF16 }
        var sizeLabel: String {
            let bytes = files.reduce(0) { $0 + $1.size }
            return String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
        }
        fileprivate var files: [Artifact] { manifest.files }

        private struct Manifest {
            let slug: String
            let title: String
            let revision: String
            let files: [Artifact]
        }

        private var manifest: Manifest {
            switch self {
            case .glm:
                return Manifest(
                    slug: "glm", title: "GLM-OCR 8-bit",
                    revision: "350a346bea43468bcd202abb833f7d32e9a17237",
                    files: Self.glmShared + [
                        ("config.json", 2_080, "e2261bca3c99586518b63394dde5004451813ac98dfc3a6471140d12dbc6bc75"),
                        ("model.safetensors.index.json", 55_990, "6ca5fcf1b75fac742f7e69ef8cabaf59ed49286d69b6d9612c7569c8227e0038"),
                        ("model.safetensors", 1_583_785_269, "f616d5bc38d8221444e94f0c84b63dbca1d1d1ce10f61f6ce802cc2a816e30d0")
                    ])
            case .glmBF16:
                return Manifest(
                    slug: "glm-bf16", title: "GLM-OCR BF16",
                    revision: "24f15402e83baa0a80eeeaecf5480e172abc6f2e",
                    files: Self.glmShared + [
                        ("config.json", 1_875, "7bf6a133be2edf17779af72f5fb7e9252199ef58fe6b29c26bf249c071087354"),
                        ("model.safetensors.index.json", 39_232, "b25dcc93cd6c638d344ee12f9a0da2352c7fe6673debc5c324d248637480549b"),
                        ("model.safetensors", 2_214_872_319, "3e93839427cf081600cd96651ba4d9edf6d6120f042555eb9fcfa36153905f74")
                    ])
            case .qwen:
                return Manifest(
                    slug: "qwen", title: "Qwen3-VL 2B",
                    revision: "9c4f5209e57b31f4b9dfba735de3fb983739c9cc",
                    files: Self.qwenShared + [
                        ("config.json", 7_137, "6e992843f82cbaf02e8eae2f1c803f8a56f70951fa8a1f30fc1bf8d9ec2d7ec3"),
                        ("generation_config.json", 269, "1e241830b48b397cb0900101421df5450baddc7adf01e5fc86b5615865f3bae4"),
                        ("model.safetensors.index.json", 82_780, "30ba24b1c93436450f2e202de402058ecea7417cf66785d4c73e52d1575e6d97"),
                        ("model.safetensors", 1_782_040_921, "4750d95a2162829e127a94e83ac350d498d02070aab216c4687da48804a06ffb")
                    ])
            case .qwen4B:
                return Manifest(
                    slug: "qwen-4b", title: "Qwen3-VL 4B",
                    revision: "2fd8dacbdb8f1e54b8c005f081ec5bf79c56376b",
                    files: Self.qwenShared + [
                        ("config.json", 7_137, "07406d087dfb8a8849427a4da81bc9edd1dd942e518493629b5a983169b47820"),
                        ("generation_config.json", 269, "8469742d1fce0de951c8909b26a2c0c0d8490837ce476efb114da9e0cefc4d44"),
                        // The upstream index still names pre-conversion shards. MLX reads the single weight file directly.
                        ("model.safetensors.index.json", 64_742, "58a7841d7bff2548dd91577d216274a83cf1b500bc6a534b809d6c1b1707cf2b"),
                        ("model.safetensors", 3_093_767_283, "90eeb02604181dbcccd0a30a1f550a4a8928ca7dcbee4aee1449239306cfdfca")
                    ])
            }
        }

        // These artifacts are byte-identical across both revisions of the family.
        private static let glmShared: [Artifact] = [
            ("preprocessor_config.json", 367, "02cc50c36240882ae35e8cd4077a25a379664108185d728d261cb785aefeccff"),
            ("processor_config.json", 597, "19dafea5bd6415c50e2da43a31583dab39f9496673260ad33d9fa6c638a1d077"),
            ("generation_config.json", 165, "4e2a3412f65b2a21d315d928986c55723d3e60dfb92c3982a5b9fd56835b0aa5"),
            ("tokenizer_config.json", 1_066, "7a76fcb27abbc2cb0249d81884fef972b2c27194e3e13db54baae50f58f141fb"),
            ("tokenizer.json", 6_838_609, "aa0fd058c73a5718bb191f6672dc16d122ee0147b20c123d1726514298f9968a"),
            ("chat_template.jinja", 4_606, "062e7ee4cc8defa88a5938b5d456dc60366ffd80647f918946ee747bf09ddc7c")
        ]

        private static let qwenShared: [Artifact] = [
            ("preprocessor_config.json", 782, "93585062a80db5e8ca038efc7726a3e6411d9db948472d81d63c6303993be8c5"),
            ("chat_template.jinja", 5_292, "3636d0f0bd6bef02654cdffdc447b79cb2cef8ab02cc75267345946291a489e4"),
            ("tokenizer_config.json", 5_445, "81ec7bb9530159b326c0bef1d0b6c33d392090524014ea3f0123a3c1eb9c2af5"),
            ("tokenizer.json", 11_422_654, "aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4")
        ]
    }
    let directory: URL
    let model: Model

    init(model: Model = .glm, directory: URL? = nil) {
        self.model = model
        self.directory = directory ?? Self.support.appending(path: "Models", directoryHint: .isDirectory)
            .appending(path: model.rawValue, directoryHint: .isDirectory)
    }

    var installed: Bool {
        model.files.allSatisfy { file in
            let values = try? directory.appending(path: file.name).resourceValues(forKeys: [.fileSizeKey])
            return values?.fileSize == Int(file.size)
        }
    }

    static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let files = model.files
        let total = Double(files.reduce(0) { $0 + $1.size })
        var completed: Int64 = 0
        for file in files {
            try Task.checkCancellation()
            let target = directory.appending(path: file.name)
            let offset = completed
            completed += file.size
            if (try? Self.digest(target)) == file.hash {
                progress(Double(completed) / total)
                continue
            }
            let url = URL(string: "https://huggingface.co/mlx-community/\(model.rawValue)/resolve/\(model.revision)/\(file.name)")!
            let delegate = DownloadObserver { bytes in
                progress(min(1, Double(offset + bytes) / total))
            }
            let (temporary, response) = try await session.download(from: url, delegate: delegate)
            defer { try? FileManager.default.removeItem(at: temporary) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw RecognitionError.downloadFailed(file.name)
            }
            guard try Self.digest(temporary) == file.hash else {
                throw RecognitionError.invalidModel(file.name)
            }
            try Task.checkCancellation()
            if FileManager.default.fileExists(atPath: target.path) {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: target)
            }
            progress(Double(completed) / total)
        }
    }
}

private final class DownloadObserver: NSObject, URLSessionDownloadDelegate {
    let report: @Sendable (Int64) -> Void
    init(report: @escaping @Sendable (Int64) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        report(totalBytesWritten)
    }
}
