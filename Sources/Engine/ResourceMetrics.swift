import Darwin
import Metal
import MLX

/// Samples in bytes. MLX buffers live in unified memory and overlap
/// the process footprint. The two measurements must never be added together.
enum ResourceMetrics {
    static func afterRelease(includeDevice: Bool = false) -> [String: Int] {
        MLX.Stream.gpu.synchronize()
        MLX.Memory.clearCache()
        return sample(includeDevice: includeDevice)
    }

    static func snapshot(includeDevice: Bool = false) -> [String: Int] {
        MLX.Stream.gpu.synchronize()
        return sample(includeDevice: includeDevice)
    }

    /// Low-frequency, on-demand UI sampling. Never waits for the GPU to finish
    /// or changes its cache. Allocator and process counters can differ in time.
    static func sample(includeDevice: Bool = false) -> [String: Int] {
        let mlx = MLX.Memory.snapshot()
        var result = [
            "mlxActive": mlx.activeMemory,
            "mlxCache": mlx.cacheMemory,
            "mlxPeak": mlx.peakMemory
        ]
        var info = task_vm_info_data_t()
        let words = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(words)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: words) { buffer in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), buffer, &count)
            }
        }
        // An unavailable counter is not equivalent to a zero-byte footprint.
        if status == KERN_SUCCESS {
            result["footprint"] = Int(info.phys_footprint)
            result["footprintPeak"] = Int(info.ledger_phys_footprint_peak)
            if includeDevice {
                result["resident"] = Int(info.resident_size)
                result["compressed"] = Int(info.compressed)
            }
        }
        // Request a Metal device only for the opt-in teardown diagnostic.
        if includeDevice, let device = MTLCreateSystemDefaultDevice() {
            result["metalAllocated"] = Int(device.currentAllocatedSize)
        }
        return result
    }
}
