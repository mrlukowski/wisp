import Foundation

struct Delays: Codable, Equatable {
    var memory = 90
    var growth = 60
    var indexing = 60
    var cpu = 300
    var disk = 120

    enum Signal: Int, CaseIterable {
        case memory, growth, indexing, cpu, disk
        var title: String {
            switch self {
            case .memory: return "Memory usage"
            case .growth: return "Memory growth"
            case .indexing: return "Indexing memory"
            case .cpu: return "CPU usage"
            case .disk: return "Disk writes"
            }
        }
        var key: WritableKeyPath<Delays, Int> {
            switch self {
            case .memory: return \.memory
            case .growth: return \.growth
            case .indexing: return \.indexing
            case .cpu: return \.cpu
            case .disk: return \.disk
            }
        }
    }
}

struct Thresholds: Codable, Equatable {
    var memoryPercent = 25
    var growthGB: Double = 2
    var cpuPercent = 200
    var diskMBps = 50
    var cooldownMinutes = 10
    var delays = Delays()

    static let relaxed = Thresholds(memoryPercent: 35, growthGB: 4, cpuPercent: 300, diskMBps: 100,
        cooldownMinutes: 20, delays: Delays(memory: 180, growth: 120, indexing: 120, cpu: 300, disk: 240))
    static let balanced = Thresholds()
    static let sensitive = Thresholds(memoryPercent: 15, growthGB: 1, cpuPercent: 100, diskMBps: 25,
        cooldownMinutes: 5, delays: Delays(memory: 40, growth: 40, indexing: 40, cpu: 120, disk: 60))
    static let presets = [relaxed, balanced, sensitive]

    var profileName: String {
        if self == .relaxed { return "Relaxed" }
        if self == .balanced { return "Balanced" }
        if self == .sensitive { return "Sensitive" }
        return "Custom"
    }

    var cooldown: TimeInterval { Double(cooldownMinutes) * 60 }
    var growthBytes: UInt64 { UInt64(growthGB * Double(GiB)) }
    func memoryLimit(_ ram: UInt64) -> UInt64 {
        let percent = UInt64(memoryPercent)
        return max(2 * GiB, ram / 100 * percent + ram % 100 * percent / 100)
    }
    // Keep the 1.0 sensitivity for indexers at 25% RAM and 200% CPU.
    var indexingMemory: UInt64 { min(5 * GiB, 12 * GiB * UInt64(memoryPercent) / 100) }
    var indexingCPU: Double { Double(cpuPercent) * 0.45 }
    var indexingCPUText: String { String(format: "%.1f", indexingCPU).replacingOccurrences(of: ".0", with: "") }

    private static let key = "alertThresholds.v1"

    var valid: Bool {
        (10...50).contains(memoryPercent) && (0.5...8).contains(growthGB) &&
        (50...500).contains(cpuPercent) && (10...500).contains(diskMBps) &&
        (1...60).contains(cooldownMinutes) &&
        Delays.Signal.allCases.allSatisfy { (20...300).contains(delays[keyPath: $0.key]) }
    }

    static func load(from store: UserDefaults = .standard) -> Thresholds {
        guard let data = store.data(forKey: key),
              let saved = try? JSONDecoder().decode(Self.self, from: data),
              saved.valid else { return .balanced }
        return saved
    }

    func save(to store: UserDefaults = .standard) {
        guard valid, let data = try? JSONEncoder().encode(self) else { return }
        store.set(data, forKey: Self.key)
    }
}
