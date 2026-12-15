import Foundation
import MLX

/// Reuse one primary model between captures. A second opinion is transient.
/// MLX buffers share physical memory with the app, so the cache cap is for
/// recycled blocks only. A hard limit would also reject valid large models.
@MainActor
final class ModelResidency {
    enum Interval: Int, CaseIterable {
        case immediate = 0, short = 120, long = 600, always = -1
        var title: String {
            switch self {
            case .immediate: L("After each read", "每次识别后")
            case .short: L("After 2 minutes", "空闲 2 分钟后")
            case .long: L("After 10 minutes", "空闲 10 分钟后")
            case .always: L("On memory pressure", "内存不足时")
            }
        }
    }
    private static let configured: Void = { MLX.Memory.cacheLimit = 96 * 1024 * 1024 }()
    static func configure() { _ = configured }

    /// A slot has one owner. When it is retired only the worker may touch it.
    private final class Slot: @unchecked Sendable {
        var reader: RecognitionEngine?
        init(_ reader: RecognitionEngine) { self.reader = reader }
        func dispose() {
            reader = nil
            MLX.Memory.clearCache()
        }
    }
    private var slot: Slot?
    private var expiry: Task<Void, Never>?
    private let tightMemory: Bool
    var retained: ModelStore.Model? { slot?.reader?.store.model }

    init(ram: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        Self.configure()
        tightMemory = ram <= 16 * 1024 * 1024 * 1024
    }

    func borrow(_ model: ModelStore.Model, primary: ModelStore.Model) -> RecognitionEngine {
        expiry?.cancel()
        if let engine = slot?.reader, engine.store.model == model { return engine }
        if model == primary || tightMemory { release() }
        let next = RecognitionEngine(store: ModelStore(model: model))
        if model == primary { slot = Slot(next) }
        return next
    }

    func idle(_ interval: Interval) {
        expiry?.cancel()
        guard slot != nil else { return }
        switch interval {
        case .immediate: release()
        case .always: break
        default:
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(interval.rawValue)) } catch { return }
                self?.release()
            }
        }
    }

    func release() {
        expiry?.cancel()
        expiry = nil
        guard let old = slot else { return }
        slot = nil
        // Final destruction of a multi-GB model can block a UI interaction.
        // Transfer ownership before releasing the last strong reference.
        Task.detached(priority: .utility) { old.dispose() }
    }

    nonisolated static func recycle() {
        Task.detached(priority: .utility) { MLX.Memory.clearCache() }
    }
}
