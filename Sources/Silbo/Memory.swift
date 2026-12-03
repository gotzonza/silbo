import Darwin

/// Memoria "real" que macOS atribuye al proceso (la que muestra el Monitor de Actividad como Memoria).
func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let r = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}

/// Memoria de otro proceso (el motor), en MB.
func footprintMB(pid: pid_t) -> Double {
    var info = rusage_info_v4()
    let r = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
    }
    return r == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : 0
}
