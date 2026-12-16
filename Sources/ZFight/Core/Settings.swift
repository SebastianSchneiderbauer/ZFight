import Foundation
import Observation

enum Quality: String, Codable, CaseIterable, Identifiable {
    /// Background removal only: Apple's built-in subject-lifting model, no download.
    case builtIn
    case fast, balanced, best
    var id: String { rawValue }

    var title: String {
        switch self {
        case .builtIn: "Built-in"
        case .fast: "Fast"
        case .balanced: "Balanced"
        case .best: "Best"
        }
    }

    static let cutoutLevels: [Quality] = [.builtIn, .fast, .balanced, .best]
    static let depthLevels: [Quality] = [.fast, .balanced, .best]
}

enum DevicePreference: String, Codable, CaseIterable, Identifiable {
    case auto, gpu, neuralEngine, cpu
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: "Auto"
        case .gpu: "GPU"
        case .neuralEngine: "Neural Engine"
        case .cpu: "CPU"
        }
    }
}

enum IdlePolicy: String, Codable, CaseIterable, Identifiable {
    case afterMinutes, afterEachJob, keepLoaded
    var id: String { rawValue }
    var title: String {
        switch self {
        case .afterMinutes: "After idle time"
        case .afterEachJob: "After each job"
        case .keepLoaded: "Keep until quit"
        }
    }
}

enum Appearance: String, Codable, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        case .system: "System"
        }
    }
}

enum ExportLocation: String, Codable, CaseIterable, Identifiable {
    case source, last, fixed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .source: "Next to the image"
        case .last: "Last folder used"
        case .fixed: "A fixed folder"
        }
    }
}

enum DepthExportFormat: String, Codable, CaseIterable, Identifiable {
    case png16, png8, tiff16
    var id: String { rawValue }
    var title: String {
        switch self {
        case .png16: "PNG 16-bit"
        case .png8: "PNG 8-bit"
        case .tiff16: "TIFF 16-bit"
        }
    }
    var ext: String { self == .tiff16 ? "tiff" : "png" }
}

/// App settings, stored as JSON in Application Support.
@Observable
final class AppSettings {
    struct Stored: Codable {
        var appearance: Appearance = .dark
        var accent: String = "blue"
        var cutoutQuality: Quality = .balanced
        var depthQuality: Quality = .balanced
        var device: DevicePreference = .auto
        var idlePolicy: IdlePolicy = .afterMinutes
        var idleMinutes: Int = 5
        var pinnedModels: [String] = []
        var exportLocation: ExportLocation = .source
        var exportFolder: String? = nil
        var lastExportFolder: String? = nil
        var nameTemplate: String = "{name}_{output}"
        var depthFormat: DepthExportFormat = .png16
        var panelOpen: Bool = true
    }

    var stored: Stored {
        didSet { save() }
    }

    init() {
        if let data = try? Data(contentsOf: AppPaths.settings),
           let s = try? JSONDecoder().decode(Stored.self, from: data) {
            stored = s
        } else {
            stored = Stored()
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(stored) {
            try? data.write(to: AppPaths.settings, options: .atomic)
        }
    }
}
