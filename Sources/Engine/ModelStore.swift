import CryptoKit
import Darwin
import Foundation

enum RecognitionError: LocalizedError {
    case missingModel, invalidModel(String), unexpectedFile(String, String), downloadFailed(String)
    case invalidImage, imageTooLarge, empty, tooLong
    var errorDescription: String? {
        switch self {
        case .missingModel:
            return L("Download the selected model in LatexOCR first.", "请先在「模型」页下载所选模型。")
        case .invalidModel(let file):
            return L("\(file) failed verification. Click Verify on the Models page to repair the model.",
                     "「\(file)」验证失败。请在「模型」页点「验证」修复模型。")
        case .unexpectedFile(let file, let folder):
            return L("Move \(file) out of \(folder) and try again.", "请将「\(file)」移出「\(folder)」文件夹后重试。")
        case .downloadFailed(let file):
            return L("Couldn’t download \(file) from Hugging Face. Check your connection and try again.",
                     "无法从 Hugging Face 下载「\(file)」。请检查网络后重试。")
        case .invalidImage:
            return L("Choose a readable image or select a larger area around the equation.",
                     "请换一张图片，或扩大公式的框选范围。")
        case .imageTooLarge:
            return L("This image is too large. Crop it to a single equation and try again.",
                     "图片过大。请裁剪到只保留一个公式后重试。")
        case .empty:
            return L("No formula found. Select one equation with a small margin.",
                     "未识别出公式。请只框选一个公式，四周稍留空白。")
        case .tooLong:
            return L("The result was incomplete. Try a smaller selection.", "识别结果不完整。请缩小框选范围后重试。")
        }
    }
}

/// All network requests are explicit, fixed-revision downloads. No image is sent.
struct ModelStore: Sendable {
    static let support = URL.applicationSupportDirectory.appending(path: "LatexOCR", directoryHint: .isDirectory)
    typealias Artifact = (name: String, size: Int64, hash: String)

    /// Raw values are also existing on-disk directory names. CLI slugs and
    /// display titles can change without invalidating installed downloads.
    enum Model: String, CaseIterable, Sendable {
        case paddle = "PaddleOCR-VL-1.8-8bit"
        case paddleBF16 = "PaddleOCR-VL-1.8-bf16"
        case glm = "GLM-OCR-8bit"
        case glmBF16 = "GLM-OCR-bf16"
        case qwen = "Qwen3-VL-2B-Instruct-4bit"
        case qwen4B = "Qwen3-VL-4B-Instruct-4bit"

        static let preferred = Model.paddle

        var slug: String { manifest.slug }
        var title: String { manifest.title }
        var revision: String { manifest.revision }
        var isGLM: Bool { self == .glm || self == .glmBF16 }
        var isPaddle: Bool { self == .paddle || self == .paddleBF16 }
        var prefersDetailed: Bool { !isPaddle && !isGLM }
        func sameFamily(as other: Self) -> Bool {
            isGLM == other.isGLM && isPaddle == other.isPaddle
        }
        var sizeLabel: String {
            let bytes = files.reduce(0) { $0 + $1.size }
            return String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
        }
        fileprivate var files: [Artifact] { manifest.files }
        fileprivate var header: (length: Int, hash: String) { manifest.header }

        private struct Manifest {
            let slug: String
            let title: String
            let revision: String
            // First 8 bytes (little-endian header size) + full JSON tensor header.
            // File sizes alone cannot validate shapes, offsets and datatypes.
            let header: (length: Int, hash: String)
            let files: [Artifact]
        }

        private var manifest: Manifest {
            switch self {
            case .glm:
                return Manifest(
                    slug: "glm", title: "GLM-OCR 8-bit",
                    revision: "350a346bea43468bcd202abb833f7d32e9a17237",
                    header: (85_301, "c705f6e7b0964fac3947f8cd5fcd4708237222995ce98dbc5b91f8742228ea5c"),
                    files: Self.glmShared + [
                        ("config.json", 2_080, "e2261bca3c99586518b63394dde5004451813ac98dfc3a6471140d12dbc6bc75"),
                        ("model.safetensors.index.json", 55_990, "6ca5fcf1b75fac742f7e69ef8cabaf59ed49286d69b6d9612c7569c8227e0038"),
                        ("model.safetensors", 1_583_785_269, "f616d5bc38d8221444e94f0c84b63dbca1d1d1ce10f61f6ce802cc2a816e30d0")
                    ])
            case .glmBF16:
                return Manifest(
                    slug: "glm-bf16", title: "GLM-OCR BF16",
                    revision: "24f15402e83baa0a80eeeaecf5480e172abc6f2e",
                    header: (60_671, "562319eb8e45e4f49dde7726921d3eac8d5836869c048877e5d929c98d2d5f89"),
                    files: Self.glmShared + [
                        ("config.json", 1_875, "7bf6a133be2edf17779af72f5fb7e9252199ef58fe6b29c26bf249c071087354"),
                        ("model.safetensors.index.json", 39_232, "b25dcc93cd6c638d344ee12f9a0da2352c7fe6673debc5c324d248637480549b"),
                        ("model.safetensors", 2_214_872_319, "3e93839427cf081600cd96651ba4d9edf6d6120f042555eb9fcfa36153905f74")
                    ])
            case .qwen:
                return Manifest(
                    slug: "qwen", title: "Qwen3-VL 2B",
                    revision: "9c4f5209e57b31f4b9dfba735de3fb983739c9cc",
                    header: (125_273, "b556acbac034b646ba400dcbb183aca9dbd24242a3c1a986779424677d09c31c"),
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
                    header: (151_667, "f893eccfebcbab1ebbef3aa2ef4fd745658f8db0589698826740c9e84486b164"),
                    files: Self.qwenShared + [
                        ("config.json", 7_137, "07406d087dfb8a8849427a4da81bc9edd1dd942e518493629b5a983169b47820"),
                        ("generation_config.json", 269, "8469742d1fce0de951c8909b26a2c0c0d8490837ce476efb114da9e0cefc4d44"),
                        // The upstream index still names pre-conversion shards. MLX reads the single weight file directly.
                        ("model.safetensors.index.json", 64_742, "58a7841d7bff2548dd91577d216274a83cf1b500bc6a534b809d6c1b1707cf2b"),
                        ("model.safetensors", 3_093_767_283, "90eeb02604181dbcccd0a30a1f550a4a8928ca7dcbee4aee1449239306cfdfca")
                    ])
            case .paddle:
                return Manifest(
                    slug: "paddle", title: "PaddleOCR-VL 1.8 8-bit",
                    revision: "4c7db27f2445ca044fd9fca33096ad1e1733e166",
                    header: (107_614, "010db948e69ff9c303e64ee142885cef926d41d9b24ee20dadc906d07cb862fb"),
                    files: Self.paddleShared + [
                        ("config.json", 2_701, "63d6979def77caac26a6cbf9798764d06a534878723c8e84681dbeb29a520cc5"),
                        ("model.safetensors.index.json", 69_880, "6b27d4a81b0461e6d65431072ad6d617d83c95213de7ba9684abf1e79c2fe095"),
                        ("model.safetensors", 1_088_866_630, "c20ee2be998256854822389cc1e0876b9e316b7df058197ee49de44cc03535e1")
                    ])
            case .paddleBF16:
                return Manifest(
                    slug: "paddle-bf16", title: "PaddleOCR-VL 1.8 BF16",
                    revision: "219fa00947a7e8b1af42acf87fe7ad0ab0c29198",
                    header: (57_516, "60c1683a6e0290cf9fbdbd81ac8d0441477e5a2167c408c0c2bc1934651faa61"),
                    files: Self.paddleShared + [
                        ("config.json", 2_496, "1f1fdcac4ceed40e53fcf0028e503fd56ccf3f57760326046011f7c4089275ff"),
                        ("model.safetensors.index.json", 36_584, "cf911374fdab084f5cb8f5da421db3cc9723e8bf47d21a7e4be094bc87c7ea4b"),
                        ("model.safetensors", 1_811_260_812, "9757e8f01b4aeb375512025b1c180514df7a27837f58a30fce02179a01cc9d2c")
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

        private static let paddleShared: [Artifact] = [
            ("preprocessor_config.json", 641, "111872ab1e8bb7fd040ac5087bfced7ab8f011f02139b088cba294964c3b1d0e"),
            ("processor_config.json", 609, "37e0b148483ccbd862ec95e5a4ccd9d5a6a8e79e8b49db95eeefcb94fcb436e2"),
            ("generation_config.json", 133, "f688e88f7f102d267e2d4b774b521f019f92ad279ad4b9cfbf7d1fd9f6abd28c"),
            ("chat_template.jinja", 1_474, "2f27812dab7f333e471884e0c803d807f11953d5453140dfb1aaba234f872bc8"),
            ("added_tokens.json", 25_435, "d6c4f5455c5a5f4fe27fc12fcb48e1823829ace3cf43c64fd9f08199e0c91a73"),
            ("special_tokens_map.json", 1_152, "215bf3a1b155fafe3497f8790bedf280af92d29c2f0286c2f87a5c78baff8f7c"),
            ("tokenizer_config.json", 950, "166973d1c25b8362213b2c8959327308bb9f013e884ee50ebf268c34ab15120e"),
            ("tokenizer.json", 11_189_060, "c8a215a59183d0d0781adc33bacd3ce6162716f7fd568fb30234a74d69803a7d")
        ]
    }
    let directory: URL
    let model: Model

    init(model: Model = .preferred, directory: URL? = nil) {
        self.model = model
        self.directory = directory ?? Self.support.appending(path: "Models", directoryHint: .isDirectory)
            .appending(path: model.rawValue, directoryHint: .isDirectory)
    }

    var installed: Bool {
        model.files.allSatisfy { Self.hasExpectedSize(directory.appending(path: $0.name), bytes: $0.size) }
    }

    /// Logical bytes of known regular files, including partial installations.
    var localSize: Int64 {
        guard (try? LocalFolder.metadata(directory))?.isDirectory == true else { return 0 }
        return model.files.reduce(0) { size, file in
            guard let item = try? LocalFolder.metadata(directory.appending(path: file.name)),
                  item.isRegular else { return size }
            return size + item.st_size
        }
    }

    func importLocal(from source: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await ModelDisk.shared.perform {
            try managedFolder().install(from: source, progress: progress)
        }
    }

    func moveToTrash() async throws {
        try await ModelDisk.shared.perform {
            try managedFolder().moveToTrash { url in
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
        }
    }

    private func managedFolder() throws -> LocalFolder {
        let folder = LocalFolder(support: Self.support, model: model, files: model.files)
        // Custom locations used for loading or validation are never removal targets.
        guard directory == folder.directory else { throw ModelFileError.unsafeLocation }
        return folder
    }

    private static func hasExpectedSize(_ url: URL, bytes: Int64) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        return values?.isRegularFile == true && values?.fileSize == Int(bytes)
    }

    /// MLX recursively loads every .safetensors file and also looks for
    /// optional configuration files. Never merge an old shard or foreign
    /// generation settings with a pinned checkpoint. Leave those files intact.
    private func checkDirectory() throws {
        let keys: Set<URLResourceKey> = [.isRegularFileKey]
        guard let items = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys)) else {
            throw RecognitionError.missingModel
        }
        let names = Set(model.files.map(\.name))
        for case let url as URL in items {
            try Task.checkCancellation()
            let name = url.lastPathComponent
            let atRoot = items.level == 1
            let expected = atRoot && names.contains(name)
            if expected {
                if try url.resourceValues(forKeys: keys).isRegularFile == true { continue }
            } else if url.pathExtension != "safetensors" &&
                        !(atRoot && ["json", "jinja"].contains(url.pathExtension.lowercased())) {
                continue
            }
            let relative = url.pathComponents.suffix(items.level).joined(separator: "/")
            throw RecognitionError.unexpectedFile(relative, directory.lastPathComponent)
        }
    }

    /// Check every byte MLX interprets as configuration before loading.
    /// Full multi-GB payload verification stays in Download / Verify, so
    /// unlocking the first capture does not scan gigabytes of tensor data.
    func validateForLoad() throws {
        try Task.checkCancellation()
        try checkDirectory()
        for file in model.files {
            let url = directory.appending(path: file.name)
            guard Self.hasExpectedSize(url, bytes: file.size) else { throw RecognitionError.missingModel }
            let weights = file.name == "model.safetensors"
            let hash = try Self.digest(url, prefix: weights ? model.header.length : nil)
            guard hash == (weights ? model.header.hash : file.hash) else {
                throw RecognitionError.invalidModel(file.name)
            }
        }
    }

    static func digest(_ url: URL, prefix: Int? = nil, read: (Int64) -> Void = { _ in }) throws -> String {
        try Task.checkCancellation()
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        var remaining = prefix ?? Int.max
        while remaining > 0 {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: min(remaining, 4 * 1024 * 1024)),
                  !chunk.isEmpty else { break }
            hash.update(data: chunk)
            remaining -= chunk.count
            read(Int64(chunk.count))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        if directory == ModelStore(model: model).directory {
            try managedFolder().prepareDownload()
        } else {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try checkDirectory()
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
            if Self.hasExpectedSize(target, bytes: file.size), try Self.digest(target) == file.hash {
                progress(Double(completed) / total)
                continue
            }
            try Task.checkCancellation()
            let url = URL(string: "https://huggingface.co/mlx-community/\(model.rawValue)/resolve/\(model.revision)/\(file.name)")!
            let delegate = DownloadObserver(limit: file.size) { bytes in
                progress(min(1, Double(offset + bytes) / total))
            }
            let temporary: URL, response: URLResponse
            do {
                (temporary, response) = try await session.download(from: url, delegate: delegate)
            } catch {
                try Task.checkCancellation()
                throw RecognitionError.downloadFailed(file.name)
            }
            defer { try? FileManager.default.removeItem(at: temporary) }
            try Task.checkCancellation()
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw RecognitionError.downloadFailed(file.name)
            }
            guard Self.hasExpectedSize(temporary, bytes: file.size),
                  try Self.digest(temporary) == file.hash else {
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

// Keep disk work off the main actor and propagate cancellation into each chunk.
private actor ModelDisk {
    static let shared = ModelDisk()

    func perform(_ operation: @Sendable () throws -> Void) throws {
        try Task.checkCancellation()
        try operation()
    }
}

private enum ModelFileError: LocalizedError {
    case unsafeLocation, invalidSource, invalidFile(String), unavailableTrash

    var errorDescription: String? {
        switch self {
        case .unsafeLocation:
            return L("Check the local model folder. It must be a regular folder without links.",
                     "请检查本机模型目录。请使用普通文件夹，不要使用符号链接。")
        case .invalidSource:
            return L("Choose a separate, unpacked model folder.", "请选择单独解压的模型文件夹。")
        case .invalidFile(let name):
            return L("Missing or incorrect file “\(name)”. Check the model version and precision.",
                     "缺少「\(name)」或文件校验失败。请核对模型版本和精度。")
        case .unavailableTrash:
            return L("Couldn’t move the model to the Trash. Check folder permissions and try again.",
                     "无法将模型移到废纸篓。请检查文件夹权限后重试。")
        }
    }
}

private extension stat {
    var isDirectory: Bool { st_mode & S_IFMT == S_IFDIR }
    var isRegular: Bool { st_mode & S_IFMT == S_IFREG }
}

extension ModelStore {
    struct LocalFolder {
        let support: URL
        let model: Model
        let files: [Artifact]
        private var root: URL { support.appending(path: "Models", directoryHint: .isDirectory) }
        var directory: URL { root.appending(path: model.rawValue, directoryHint: .isDirectory) }

        private struct Identity: Equatable {
            let device: dev_t
            let inode: ino_t

            init(_ info: stat) {
                device = info.st_dev
                inode = info.st_ino
            }
        }

        // lstat also distinguishes dangling symlinks from missing files.
        fileprivate static func metadata(_ url: URL) throws -> stat? {
            var info = stat()
            if lstat(url.path, &info) == 0 { return info }
            if errno == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        private func checkParents(create: Bool) throws {
            for parent in [support, root] {
                if try Self.metadata(parent) == nil, create {
                    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: parent == support)
                }
                guard try Self.metadata(parent)?.isDirectory == true else { throw ModelFileError.unsafeLocation }
            }
        }

        func prepareDownload() throws {
            try checkParents(create: true)
            if try Self.metadata(directory) == nil {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            }
            guard try Self.metadata(directory)?.isDirectory == true else { throw ModelFileError.unsafeLocation }
            for file in files {
                if let item = try Self.metadata(directory.appending(path: file.name)), !item.isRegular {
                    throw ModelFileError.invalidFile(file.name)
                }
            }
        }

        // Loading allows harmless extras. Replacing or trashing a directory
        // requires every entry, including hidden entries, to belong to this model.
        private func checkContents(_ folder: URL, complete: Bool = false) throws -> Identity? {
            guard let info = try Self.metadata(folder) else { return nil }
            guard info.isDirectory else { throw ModelFileError.unsafeLocation }
            var expected = Set(files.map(\.name))
            for entry in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                try Task.checkCancellation()
                guard expected.remove(entry.lastPathComponent) != nil, try Self.metadata(entry)?.isRegular == true else {
                    throw RecognitionError.unexpectedFile(entry.lastPathComponent, model.rawValue)
                }
            }
            if complete, let missing = expected.first { throw ModelFileError.invalidFile(missing) }
            return Identity(info)
        }

        private func cleanUp(_ staged: URL, matching identity: Identity) {
            // Never recursively remove a folder that another process may have changed.
            guard let info = try? Self.metadata(staged), info.isDirectory, Identity(info) == identity else { return }
            for file in files {
                let url = staged.appending(path: file.name)
                if (try? Self.metadata(url))?.isRegular == true { _ = unlink(url.path) }
            }
            _ = rmdir(staged.path)
        }

        func moveToTrash(using trash: (URL) throws -> Void) throws {
            try Task.checkCancellation()
            try checkParents(create: false)
            guard try checkContents(directory) != nil else { throw RecognitionError.missingModel }
            try Task.checkCancellation()
            do { try trash(directory) }
            catch { throw ModelFileError.unavailableTrash }
        }

        func install(from source: URL, progress: @Sendable (Double) -> Void) throws {
            try Task.checkCancellation()
            guard source.isFileURL, let origin = try Self.metadata(source), origin.isDirectory else {
                throw ModelFileError.invalidSource
            }
            let sourcePath = source.resolvingSymlinksInPath().pathComponents
            let targetPath = directory.resolvingSymlinksInPath().pathComponents
            guard !sourcePath.starts(with: targetPath), !targetPath.starts(with: sourcePath) else {
                throw ModelFileError.invalidSource
            }
            for file in files {
                guard let item = try Self.metadata(source.appending(path: file.name)),
                      item.isRegular, item.st_size == file.size else {
                    throw ModelFileError.invalidFile(file.name)
                }
            }

            try checkParents(create: true)
            let replacing = try checkContents(directory)
            guard replacing != Identity(origin) else { throw ModelFileError.invalidSource }
            let staged = root.appending(path: ".import-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            guard let prepared = try checkContents(staged) else { throw ModelFileError.unsafeLocation }
            var cleanupTarget = prepared
            defer { cleanUp(staged, matching: cleanupTarget) }

            // Verify bytes read back from disk, not just the source buffer.
            let total = files.reduce(Int64(0)) { $0 + 2 * $1.size }
            var completed: Int64 = 0
            func advance(_ count: Int64) {
                completed += count
                if completed < total { progress(Double(completed) / Double(total)) }
            }
            for file in files {
                try Task.checkCancellation()
                try copy(file, from: source, to: staged, copied: advance)
            }
            for file in files {
                let target = staged.appending(path: file.name)
                guard let info = try Self.metadata(target), info.isRegular, info.st_size == file.size,
                      try ModelStore.digest(target, read: advance) == file.hash else {
                    throw ModelFileError.invalidFile(file.name)
                }
            }

            try checkParents(create: false)
            guard try checkContents(staged, complete: true) == prepared, try checkContents(directory) == replacing else {
                throw ModelFileError.unsafeLocation
            }
            try Task.checkCancellation()
            // Both names are on the same volume. Never expose a half-imported
            // checkpoint or remove the active folder before the commit succeeds.
            let flags = UInt32(replacing != nil ? RENAME_SWAP : RENAME_EXCL)
            guard renamex_np(staged.path, directory.path, flags) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            if let replacing { cleanupTarget = replacing }
            progress(1)
        }

        private func copy(_ file: Artifact, from source: URL, to staged: URL,
                          copied: (Int64) -> Void) throws {
            let input = source.appending(path: file.name)
            let fd = open(input.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { throw ModelFileError.invalidFile(file.name) }
            let reader = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? reader.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.isRegular, info.st_size == file.size else {
                throw ModelFileError.invalidFile(file.name)
            }
            let target = staged.appending(path: file.name)
            let out = open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard out >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let writer = FileHandle(fileDescriptor: out, closeOnDealloc: true)
            var size: Int64 = 0
            while let data = try reader.read(upToCount: 4 * 1024 * 1024), !data.isEmpty {
                try Task.checkCancellation()
                size += Int64(data.count)
                guard size <= file.size else { throw ModelFileError.invalidFile(file.name) }
                try writer.write(contentsOf: data)
                copied(Int64(data.count))
            }
            try writer.close()
            guard size == file.size else { throw ModelFileError.invalidFile(file.name) }
        }
    }
}

private final class DownloadObserver: NSObject, URLSessionDownloadDelegate {
    let limit: Int64
    let report: @Sendable (Int64) -> Void
    init(limit: Int64, report: @escaping @Sendable (Int64) -> Void) {
        self.limit = limit
        self.report = report
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten <= limit else { downloadTask.cancel(); return }
        // A progress update schedules work on the main actor. Coalesce small
        // network writes to avoid flooding the UI while downloading GB files.
        let stride = max(1, limit / 500)
        if totalBytesWritten / stride > (totalBytesWritten - bytesWritten) / stride {
            report(totalBytesWritten)
        }
    }
}
