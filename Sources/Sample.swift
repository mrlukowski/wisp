import Foundation
import Darwin

let MiB: UInt64 = 1 << 20
let GiB: UInt64 = 1 << 30

enum Units {
    static func memory(_ bytes: UInt64) -> String {
        if bytes >= GiB {
            return String(format: "%.1f GB", Double(bytes) / Double(GiB))
        }
        return "\(bytes / MiB) MB"
    }

    static func rate(_ bytes: Double) -> String {
        let mb = bytes / Double(MiB)
        if mb < 0.1 { return "<0.1 MB/s" }
        return String(format: mb < 10 ? "%.1f MB/s" : "%.0f MB/s", mb)
    }
}

struct ProcessSample {
    let pid: Int
    let name: String
    let bytes: UInt64
    let cpuSeconds: Double?

    var isSpotlight: Bool {
        switch name {
        case "mds_stores", "mds", "mdworker", "mdworker_shared", "corespotlightd", "mdwrite":
            return true
        default: return false
        }
    }
}

struct Sample {
    let timestamp: Date
    let processes: [ProcessSample]
    let system: SystemMetrics

    var stores: ProcessSample? {
        processes.filter { $0.name == "mds_stores" }.max { $0.bytes < $1.bytes }
    }
}

enum SamplingError: Error { case noProcessData }

enum Sampler {
    // top reports physical footprint in MEM, including for services owned by other users.
    // Using ps RSS here can trigger alerts from shared or file-backed mappings.
    static func read() throws -> Sample {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        task.arguments = ["-l", "1", "-R", "-F", "-stats", "pid,mem,time,command"]
        task.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin"]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try task.run()
        let timeout = DispatchWorkItem {
            if task.isRunning { task.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10, execute: timeout)
        defer { timeout.cancel() }
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw SamplingError.noProcessData }
        let rows = parse(String(decoding: data, as: UTF8.self))
        guard rows.contains(where: { $0.bytes > 0 }) else { throw SamplingError.noProcessData }
        return Sample(timestamp: Date(), processes: rows, system: .read())
    }

    static func parse(_ raw: String) -> [ProcessSample] {
        raw.split(separator: "\n").compactMap { line in
            let parts = line.split(maxSplits: 3, whereSeparator: { $0.isWhitespace })
            guard parts.count == 4, let pid = Int(parts[0]), pid >= 0,
                  let bytes = memory(parts[1]) else { return nil }
            let name = parts[3].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            return ProcessSample(pid: pid, name: name, bytes: bytes, cpuSeconds: seconds(parts[2]))
        }
    }

    static func memory(_ field: Substring) -> UInt64? {
        var s = field
        if s.last == "+" || s.last == "-" { s = s.dropLast() }
        let scale: UInt64
        switch s.last {
        case "B": scale = 1
        case "K": scale = 1024
        case "M": scale = MiB
        case "G": scale = GiB
        case "T": scale = 1024 * GiB
        default: return UInt64(s)
        }
        guard let value = Double(s.dropLast()), value >= 0, value * Double(scale) < Double(UInt64.max)
        else { return nil }
        return UInt64(value * Double(scale))
    }

    // TIME is cumulative. A single-sample top reports an unusable 0 in the CPU column.
    static func seconds(_ field: Substring) -> Double? {
        let parts = field.split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var result = 0.0
        for part in parts {
            guard let value = Double(part), value.isFinite, value >= 0 else { return nil }
            result = 60 * result + value
        }
        return result.isFinite ? result : nil
    }
}
