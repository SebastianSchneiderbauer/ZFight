import CoreImage
import Foundation
import Observation

enum ViewKind: Int, CaseIterable, Identifiable {
    case original = 1, cutout, matte, depth
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .original: "Original"
        case .cutout: "Cutout"
        case .matte: "Matte"
        case .depth: "Depth"
        }
    }
    var tool: Tool? {
        switch self {
        case .original: nil
        case .cutout, .matte: .cutout
        case .depth: .depth
        }
    }
}

enum CompareMode: String, CaseIterable, Identifiable {
    case off, split, sideBySide
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: "Off"
        case .split: "Split"
        case .sideBySide: "Side by side"
        }
    }
}

enum OutputKind: String, CaseIterable, Identifiable {
    case cutout, matte, depth, depthColor
    var id: String { rawValue }
    var suffix: String { self == .depthColor ? "depth_color" : rawValue }
    var title: String {
        switch self {
        case .cutout: "Cutout"
        case .matte: "Matte"
        case .depth: "Depth map"
        case .depthColor: "Depth colour map"
        }
    }
}

struct ResultInfo {
    var modelName: String
    var quality: Quality
    var seconds: Double
    var device: String
}

/// A running model job. The previous result stays visible until the new one is ready.
struct Job: Identifiable {
    enum Stage: Equatable {
        case downloading(Double)
        case loadingModel
        case running
    }
    let id = UUID()
    let tool: Tool
    let modelName: String
    var stage: Stage
    var started = Date()
    var estimate: Double?
    var device: String?
}

/// Everything about the one open image: its results (cached for the session),
/// the options applied to them, and how they're being viewed.
@Observable
@MainActor
final class Session {
    let image: LoadedImage

    var view: ViewKind = .original
    var compare: CompareMode = .off {
        didSet { if compare != .off && parallax { parallax = false } }
    }
    var activeCompare: CompareMode {
        view != .original && hasResult(view) && !showOriginal ? compare : .off
    }
    var split: Double = 0.5
    var showOriginal = false
    var parallax = false {
        didSet { if parallax && compare != .off { compare = .off } }
    }
    var background: BackgroundPreview = .checkerboard
    var backgroundImage: CIImage?

    var cutoutRaw: CIImage? { didSet { cutoutChanged() } }
    var cutoutInfo: ResultInfo?
    var depthRaw: CIImage? { didSet { depthChanged() } }
    var depthInfo: ResultInfo?

    var cutoutOptions: CutoutOptions { didSet { if cutoutOptions != oldValue { cutoutChanged() } } }
    var depthOptions: DepthOptions { didSet { if depthOptions != oldValue { depthChanged() } } }

    var job: Job?
    var jobTask: Task<Void, Never>?

    /// Bumps whenever any displayed pixels change, so the canvas knows to redraw.
    private(set) var revision = 0
    /// Outputs changed since they were last exported.
    private(set) var unexported: Set<OutputKind> = []

    private var matteCache: CIImage?
    private var depthCache: CIImage?

    init(image: LoadedImage, cutoutQuality: Quality, depthQuality: Quality) {
        self.image = image
        cutoutOptions = CutoutOptions(quality: cutoutQuality)
        depthOptions = DepthOptions(quality: depthQuality)
    }

    private func cutoutChanged() {
        matteCache = nil
        depthCache = nil
        if cutoutRaw != nil { unexported.formUnion([.cutout, .matte]) }
        if depthOptions.subjectOnly, depthRaw != nil { unexported.formUnion([.depth, .depthColor]) }
        revision += 1
    }

    private func depthChanged() {
        depthCache = nil
        if depthRaw != nil { unexported.formUnion([.depth, .depthColor]) }
        revision += 1
    }

    func markExported(_ kinds: [OutputKind]) {
        unexported.subtract(kinds)
        if depthOptions.colorMap == .gray, kinds.contains(.depth) { unexported.remove(.depthColor) }
    }

    var hasUnexportedResults: Bool {
        !unexported.intersection(availableOutputs).isEmpty
    }

    var availableOutputs: Set<OutputKind> {
        var s: Set<OutputKind> = []
        if cutoutRaw != nil { s.formUnion([.cutout, .matte]) }
        if depthRaw != nil { s.insert(.depth); if depthOptions.colorMap != .gray { s.insert(.depthColor) } }
        return s
    }

    func hasResult(_ view: ViewKind) -> Bool {
        switch view {
        case .original: true
        case .cutout, .matte: cutoutRaw != nil
        case .depth: depthRaw != nil
        }
    }

    // MARK: Images

    var matte: CIImage? {
        if let matteCache { return matteCache }
        guard let raw = cutoutRaw else { return nil }
        matteCache = Processing.matte(raw: raw, options: cutoutOptions)
        return matteCache
    }

    var cutout: CIImage? {
        matte.map { Processing.cutout(original: image.ciImage, matte: $0) }
    }

    /// Depth with every live control applied (greyscale).
    var depth: CIImage? {
        if let depthCache { return depthCache }
        guard let raw = depthRaw else { return nil }
        depthCache = Processing.depth(raw: raw, guide: image.ciImage, matte: matte, options: depthOptions)
        return depthCache
    }

    var depthDisplay: CIImage? {
        depth.map { Processing.colorize($0, map: depthOptions.colorMap) }
    }

    /// What the canvas shows for a view (backgrounds for cutouts are added by the canvas).
    func display(_ view: ViewKind) -> CIImage? {
        switch view {
        case .original: image.ciImage
        case .cutout: cutout
        case .matte: matte
        case .depth: depthDisplay
        }
    }

    /// The output a view exports with Cmd+S.
    var currentOutput: OutputKind? {
        switch view {
        case .original: nil
        case .cutout: cutoutRaw == nil ? nil : .cutout
        case .matte: cutoutRaw == nil ? nil : .matte
        case .depth: depthRaw == nil ? nil : (depthOptions.colorMap == .gray ? .depth : .depthColor)
        }
    }

    /// Value under the pointer for the inspector (alpha or depth), 0…1.
    func inspect(at point: CGPoint) -> Double? {
        let source: CIImage?
        switch view {
        case .cutout, .matte: source = matte
        case .depth: source = depth
        case .original: source = nil
        }
        guard let source, source.extent.contains(point) else { return nil }
        var px = [Float](repeating: 0, count: 4)
        GPU.context.render(source, toBitmap: &px, rowBytes: 16,
                           bounds: CGRect(x: floor(point.x), y: floor(point.y), width: 1, height: 1),
                           format: .RGBAf, colorSpace: nil)
        return Double(px[0])
    }
}
