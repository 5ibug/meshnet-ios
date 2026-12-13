import Darwin

/// 本进程的内存占用（phys_footprint，即系统按上限考核的数值）与剩余可用量。
struct MemoryUsage {
    var footprintMB: Double
    var availableMB: Double

    static func current() -> MemoryUsage {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let footprint = kr == KERN_SUCCESS ? Double(info.phys_footprint) : 0
        return MemoryUsage(footprintMB: footprint / 1_048_576, availableMB: Double(os_proc_available_memory()) / 1_048_576)
    }
}
