import AppKit
import Foundation

/// Where ZFight keeps its data: `~/Library/Application Support/ZFight`.
enum AppPaths {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("ZFight", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func dir(_ name: String) -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var models: URL { dir("Models") }
    static var staging: URL { dir("Downloads") }
    static var recents: URL { dir("Recents") }
    static var settings: URL { root.appendingPathComponent("settings.json") }
    static var stats: URL { root.appendingPathComponent("run-times.json") }
}

/// Finds bundled resources both in the packaged .app (Contents/Resources) and under `swift run`.
enum Resources {
    static func url(_ name: String, _ ext: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: ext) { return url }
        // SwiftPM resource bundle next to the executable (development builds).
        let exe = Bundle.main.executableURL?.deletingLastPathComponent()
        for dir in [exe, Bundle.main.resourceURL].compactMap({ $0 }) {
            let candidate = dir.appendingPathComponent("ZFight_ZFight.bundle").appendingPathComponent("\(name).\(ext)")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        // Tests and other hosts: SwiftPM's own lookup (only reached when the paths above miss).
        return Bundle.module.url(forResource: name, withExtension: ext)
    }
}

/// Process memory in bytes (physical footprint, what Activity Monitor shows as "Memory").
func currentMemoryFootprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
}

enum Format {
    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    static func memory(_ n: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .memory)
    }

    static func seconds(_ s: Double) -> String {
        if s < 1 { return "under a second" }
        if s < 60 { return "\(Int(s.rounded())) s" }
        let m = Int(s) / 60, r = Int(s) % 60
        return r == 0 ? "\(m) min" : "\(m) min \(r) s"
    }

    static func size(_ w: Int, _ h: Int) -> String { "\(w) × \(h)" }
}

extension Comparable {
    func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) }
}

extension URL {
    /// The file name without its extension, used for export names.
    var baseName: String { deletingPathExtension().lastPathComponent }
}
