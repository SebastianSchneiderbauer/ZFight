import Foundation

enum Tool: String, Codable, CaseIterable, Identifiable {
    case cutout, depth
    var id: String { rawValue }
    var title: String { self == .cutout ? "Remove background" : "Generate depth map" }
    var shortTitle: String { self == .cutout ? "Cutout" : "Depth" }
}

/// One downloadable Core ML model, as listed in `models.json`.
struct ModelInfo: Codable, Identifiable, Hashable {
    struct File: Codable, Hashable {
        var path: String
        var url: URL
        var size: Int64
        var sha256: String
    }

    enum InputKind: String, Codable { case image, nchwFloat }
    enum Normalization: String, Codable { case none, imagenet }
    enum DepthOutput: String, Codable { case inverseDepth, depth }

    var id: String
    var tool: Tool
    var quality: Quality
    var name: String
    var repo: String
    var package: String
    var licence: String
    var nonCommercial: Bool
    var inputSize: Int
    var inputName: String
    var outputName: String
    var inputKind: InputKind
    var normalization: Normalization
    var output: DepthOutput?
    var computeUnits: String
    /// Typical run time on the M4 baseline, used until a real time is measured.
    var runSeconds: Double
    var files: [File]
    var bytes: Int64

    var sourceURL: URL { URL(string: "https://huggingface.co/\(repo)")! }
}

/// The built-in cutout engine is not a downloadable model but behaves like one in the UI.
enum BuiltIn {
    static let cutoutID = "apple-vision-subject"
    static let cutoutName = "Apple Vision subject lifting"
}

struct ModelCatalog {
    let models: [ModelInfo]

    static func load() -> ModelCatalog {
        struct File: Codable { var models: [ModelInfo] }
        guard let url = Resources.url("models", "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else {
            fatalError("models.json is missing or invalid")
        }
        return ModelCatalog(models: file.models)
    }

    func model(for tool: Tool, quality: Quality) -> ModelInfo? {
        models.first { $0.tool == tool && $0.quality == quality }
    }

    func model(id: String) -> ModelInfo? { models.first { $0.id == id } }
}
