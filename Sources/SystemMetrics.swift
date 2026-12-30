import Foundation
import Darwin
import IOKit

struct SystemMetrics {
    let swap: UInt64?
    let pressure: Int?
    let diskWrites: [UInt64: UInt64]?
    let cpu: [UInt64]?

    static let unavailable = SystemMetrics(swap: nil, pressure: nil, diskWrites: nil, cpu: nil)

    static func read() -> SystemMetrics {
        SystemMetrics(swap: swapUsed(), pressure: memoryPressure(),
                      diskWrites: writeCounters(), cpu: cpuTicks())
    }

    private static func swapUsed() -> UInt64? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0,
              size == MemoryLayout<xsw_usage>.size else { return nil }
        return usage.xsu_used
    }

    private static func memoryPressure() -> Int? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0,
              size == MemoryLayout<Int32>.size,
              level == 1 || level == 2 || level == 4 else { return nil }
        return Int(level)
    }

    private static func writeCounters() -> [UInt64: UInt64]? {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOBlockStorageDriver"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }

        var counters = [UInt64: UInt64]()
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != 0 else { break }
            defer { IOObjectRelease(entry) }

            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS,
                  let statistics = IORegistryEntryCreateCFProperty(
                    entry, "Statistics" as CFString, kCFAllocatorDefault, 0
                  )?.takeRetainedValue() as? [String: Any],
                  let bytes = statistics["Bytes (Write)"] as? NSNumber else { continue }
            counters[id] = bytes.uint64Value
        }
        return counters.isEmpty ? nil : counters
    }

    private static func cpuTicks() -> [UInt64]? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = host_cpu_load_info_data_t()
        let words = MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(words)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: words) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == words else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        return [UInt64(user), UInt64(system), UInt64(nice), UInt64(idle)]
    }
}
