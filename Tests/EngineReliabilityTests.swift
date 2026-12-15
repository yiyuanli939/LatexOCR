import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LatexOCR

final class EngineReliabilityTests: XCTestCase {
    private func temporaryLocation() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func png(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testFileAndClipboardUseSameBoundedDecoder() throws {
        let data = try png(width: 8192, height: 64)
        let url = temporaryLocation()
        try data.write(to: url)
        let clipboard = try ImagePreprocessor.read(data)
        let file = try ImagePreprocessor.read(url)
        XCTAssertEqual(clipboard.width, 4096)
        XCTAssertEqual(clipboard.height, 32)
        XCTAssertEqual(clipboard.width, file.width)
        XCTAssertEqual(clipboard.height, file.height)
        XCTAssertThrowsError(try ImagePreprocessor.read(Data()))
        XCTAssertThrowsError(try ImagePreprocessor.read(Data("invalid image".utf8)))
        XCTAssertThrowsError(try ImagePreprocessor.read(url.deletingLastPathComponent()))
    }

    func testExtremeDimensionsRejectedWithoutOverflow() throws {
        XCTAssertNoThrow(try ImagePreprocessor.validateDimensions(width: 8192, height: 4320))
        for (width, height) in [(0, 200), (1, -1), (40_000, 8), (9000, 9000), (Int.max, Int.max)] {
            XCTAssertThrowsError(try ImagePreprocessor.validateDimensions(width: width, height: height))
        }
        let oversized = try png(width: 34_000, height: 4)
        XCTAssertThrowsError(try ImagePreprocessor.read(oversized)) { error in
            guard case RecognitionError.imageTooLarge = error else { return XCTFail("Unexpected error \(error)") }
        }
    }

    func testModelLoadRejectsSameSizeCorruptConfiguration() throws {
        let store = ModelStore(model: .glm, directory: temporaryLocation())
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let name = "preprocessor_config.json"
        let url = store.directory.appending(path: name)
        try Data(repeating: 0, count: 367).write(to: url)
        XCTAssertThrowsError(try store.validateForLoad()) { error in
            guard case RecognitionError.invalidModel(let file) = error else { return XCTFail("Unexpected error \(error)") }
            XCTAssertEqual(file, name)
        }
    }

    func testForeignShardsRejectedAndPreserved() throws {
        let store = ModelStore(directory: temporaryLocation())
        let subfolder = store.directory.appending(path: "backup")
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
        let shard = subfolder.appending(path: "stale.safetensors")
        try Data("keep".utf8).write(to: shard)
        XCTAssertThrowsError(try store.validateForLoad()) { error in
            guard case RecognitionError.unexpectedFile(let path, _) = error else { return XCTFail("Unexpected error \(error)") }
            XCTAssertEqual(path, "backup/stale.safetensors")
        }
        XCTAssertEqual(try Data(contentsOf: shard), Data("keep".utf8))
    }

    func testAllInstalledCheckpointsHaveValidPinnedMetadata() throws {
        let stores = ModelStore.Model.allCases.map { ModelStore(model: $0) }.filter(\.installed)
        try XCTSkipIf(stores.isEmpty, "Install a model to validate pinned tensor headers.")
        for store in stores {
            XCTAssertNoThrow(try store.validateForLoad(), store.model.slug)
        }
    }

    func testHeaderHashDoesNotReadTensorBody() throws {
        let url = temporaryLocation()
        try Data("abc123".utf8).write(to: url)
        let header = try ModelStore.digest(url, prefix: 3)
        XCTAssertEqual(header, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertNotEqual(try ModelStore.digest(url), header)
    }

    func testCancellationBeforeLoadingHasNoSideEffects() async throws {
        let store = ModelStore(directory: temporaryLocation())
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            XCTAssertThrowsError(try ImagePreprocessor.read(Data())) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertThrowsError(try store.validateForLoad()) { XCTAssertTrue($0 is CancellationError) }
            do {
                try await store.download { _ in XCTFail("Cancelled downloads must not report progress") }
                XCTFail("Expected cancellation")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
        }
        try await cancelled.value
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory.path))
    }

    private func modelFixture() throws -> (folder: ModelStore.LocalFolder, source: URL) {
        let root = temporaryLocation()
        let source = root.appending(path: "source", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let files: [ModelStore.Artifact] = try ["config.json", "model.safetensors"].map { name in
            let url = source.appending(path: name)
            let bytes = Data(name.utf8)
            try bytes.write(to: url)
            return (name, Int64(bytes.count), try ModelStore.digest(url))
        }
        let folder = ModelStore.LocalFolder(support: root, model: .paddle, files: files)
        return (folder, source)
    }

    func testLocalModelImportCopiesOnlyPinnedFilesAndPreservesSource() throws {
        let (folder, source) = try modelFixture()
        let extra = source.appending(path: "notes.txt")
        try Data("private".utf8).write(to: extra)
        try folder.install(from: source) { value in XCTAssertTrue((0...1).contains(value)) }
        let manager = FileManager.default
        let names = try manager.contentsOfDirectory(atPath: folder.directory.path)
        XCTAssertEqual(Set(names), Set(folder.files.map(\.name)))
        XCTAssertEqual(try Data(contentsOf: extra), Data("private".utf8))
        let installed = ModelStore(model: .paddle, directory: folder.directory)
        XCTAssertEqual(installed.localSize, folder.files.reduce(0) { $0 + $1.size })
        for file in folder.files {
            XCTAssertEqual(try ModelStore.digest(source.appending(path: file.name)), file.hash)
            XCTAssertEqual(try ModelStore.digest(folder.directory.appending(path: file.name)), file.hash)
        }
        XCTAssertThrowsError(try folder.install(from: folder.directory) { _ in })
        try folder.install(from: source) { _ in }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.directory.deletingLastPathComponent().path),
                       [folder.model.rawValue])
    }

    func testLocalModelImportRejectsCorruptMissingAndLinkedFilesAtomically() throws {
        let (folder, source) = try modelFixture()
        try folder.install(from: source) { _ in }
        let weight = source.appending(path: "model.safetensors")
        let installed = folder.directory.appending(path: "model.safetensors")
        let original = try Data(contentsOf: installed)
        try Data(repeating: 0, count: original.count).write(to: weight)
        XCTAssertThrowsError(try folder.install(from: source) { _ in })
        try FileManager.default.removeItem(at: weight)
        XCTAssertThrowsError(try folder.install(from: source) { _ in })
        try FileManager.default.createSymbolicLink(at: weight, withDestinationURL: installed)
        XCTAssertThrowsError(try folder.install(from: source) { _ in })
        XCTAssertEqual(try Data(contentsOf: installed), original)
        let root = folder.directory.deletingLastPathComponent()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [folder.model.rawValue])
    }

    func testRestoreCanCreateFreshSupportFolderAndRejectsLinks() throws {
        let (folder, source) = try modelFixture()
        let fresh = ModelStore.LocalFolder(support: temporaryLocation().appending(path: "Application Support/LatexOCR"),
                                           model: folder.model, files: folder.files)
        try fresh.prepareDownload()
        let manager = FileManager.default
        let link = fresh.directory.appending(path: "config.json")
        try manager.createSymbolicLink(at: link, withDestinationURL: source.appending(path: "config.json"))
        XCTAssertThrowsError(try fresh.prepareDownload())
        try manager.removeItem(at: fresh.directory)
        try manager.createSymbolicLink(at: fresh.directory, withDestinationURL: source)
        XCTAssertThrowsError(try fresh.prepareDownload())
        XCTAssertEqual(try Data(contentsOf: source.appending(path: "config.json")), Data("config.json".utf8))
    }

    func testCancelledLocalImportDoesNotPublishStagedFiles() async throws {
        let (folder, source) = try modelFixture()
        try await Task {
            XCTAssertThrowsError(try folder.install(from: source) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.directory.path))
            let parent = folder.directory.deletingLastPathComponent()
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: parent.path), [])
        }.value
    }

    func testForeignFilesAndSymlinksBlockModelReplacementAndTrash() throws {
        let (folder, source) = try modelFixture()
        let manager = FileManager.default
        try folder.install(from: source) { _ in }
        let hidden = folder.directory.appending(path: ".foreign")
        try Data("keep".utf8).write(to: hidden)
        func assertBlocked() {
            XCTAssertThrowsError(try folder.install(from: source) { _ in })
            XCTAssertThrowsError(try folder.moveToTrash { _ in XCTFail("Never trash unrelated data") })
        }
        assertBlocked()
        XCTAssertEqual(try Data(contentsOf: hidden), Data("keep".utf8))
        try manager.removeItem(at: hidden)
        let linked = folder.directory.appending(path: "config.json")
        try manager.removeItem(at: linked)
        try manager.createSymbolicLink(at: linked, withDestinationURL: source.appending(path: "config.json"))
        assertBlocked()
        XCTAssertEqual(ModelStore(directory: folder.directory).localSize, Int64("model.safetensors".utf8.count))
        try manager.removeItem(at: folder.directory)
        try manager.createSymbolicLink(at: folder.directory, withDestinationURL: source)
        assertBlocked()
        try manager.removeItem(at: folder.directory)
        let parent = folder.directory.deletingLastPathComponent()
        try manager.removeItem(at: parent)
        try manager.createSymbolicLink(at: parent, withDestinationURL: source)
        assertBlocked()
        XCTAssertEqual(try Data(contentsOf: source.appending(path: "config.json")), Data("config.json".utf8))
    }

    func testModelTrashFailureKeepsDirectoryAndSuccessMovesOnlySelectedModel() throws {
        let (folder, source) = try modelFixture()
        try folder.install(from: source) { _ in }
        let manager = FileManager.default
        let sibling = folder.directory.deletingLastPathComponent().appending(path: "sibling")
        try Data("other".utf8).write(to: sibling)
        XCTAssertThrowsError(try folder.moveToTrash { _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertTrue(manager.fileExists(atPath: folder.directory.path))
        let fakeTrash = folder.support.appending(path: "simulation")
        try folder.moveToTrash { selected in
            XCTAssertEqual(selected, folder.directory)
            try manager.moveItem(at: selected, to: fakeTrash)
        }
        XCTAssertFalse(manager.fileExists(atPath: folder.directory.path))
        XCTAssertTrue(manager.fileExists(atPath: fakeTrash.appending(path: "model.safetensors").path))
        XCTAssertEqual(try Data(contentsOf: sibling), Data("other".utf8))
    }

    func testCustomModelPathIsNeverAReplacementOrTrashTarget() async throws {
        let (folder, source) = try modelFixture()
        try folder.install(from: source) { _ in }
        let store = ModelStore(directory: folder.directory)
        do {
            try await store.importLocal(from: source) { _ in XCTFail("Unexpected progress") }
            XCTFail("Refuse to replace a non-managed directory")
        } catch {}
        do {
            try await store.moveToTrash()
            XCTFail("Refuse to trash a non-managed directory")
        } catch {}
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.directory.path))
    }
}
