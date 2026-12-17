import CoreImage
import Foundation
import Observation

enum ViewKind: Int, CaseIterable, Identifiable {
    case original = 1, cutout, depth
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .original: "Original"
        case .cutout: "Cutout"
        case .depth: "Depth"
        }
    }
    var tool: Tool? {
        switch self {
        case .original: nil
        case .cutout: .cutout
        case .depth: .depth
        }
    }
}

/// How the depth view shows its result: the map itself, or one of the try-it-out previews.
enum DepthPreview: String, CaseIterable, Identifiable {
    case map, parallax, text
    var id: String { rawValue }
    var title: String {
        switch self {
        case .map: "Map"
        case .parallax: "Parallax"
        case .text: "Text"
        }
    }
}

/// Text placed at a depth in the photo, to try the depth map out. Preview only, never exported.
struct DepthText: Equatable {
    enum Font: String, CaseIterable, Identifiable {
        case didot, bodoni, snell, futura, avenir, copperplate, signPainter
        var id: String { rawValue }
        var title: String {
            switch self {
            case .didot: "Didot"
            case .bodoni: "Bodoni"
            case .snell: "Snell Roundhand"
            case .futura: "Futura Condensed"
            case .avenir: "Avenir Heavy"
            case .copperplate: "Copperplate"
            case .signPainter: "SignPainter"
            }
        }
        var postScriptName: String {
            switch self {
            case .didot: "Didot-Bold"
            case .bodoni: "BodoniSvtyTwoITCTT-Bold"
            case .snell: "SnellRoundhand-Black"
            case .futura: "Futura-CondensedExtraBold"
            case .avenir: "AvenirNext-Heavy"
            case .copperplate: "Copperplate-Bold"
            case .signPainter: "SignPainter-HouseScript"
            }
        }
    }
    enum Ink: String, CaseIterable, Identifiable {
        case white, black, gold, coral
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        /// Content colours (they paint the photo), so they live here rather than in the UI theme.
        var rgb: (Double, Double, Double) {
            switch self {
            case .white: (1, 1, 1)
            case .black: (0.05, 0.05, 0.06)
            case .gold: (0.96, 0.78, 0.36)
            case .coral: (1, 0.42, 0.38)
            }
        }
    }

    var text = "Hello"
    var font: Font = .didot
    /// Cap height as a share of the image height.
    var size = 0.22
    /// Centre, as a share of the image (x right, y up).
    var center = CGPoint(x: 0.5, y: 0.5)
    /// 0 = far, 1 = near. Anything nearer than this covers the text.
    var depth = 0.8
    var ink: Ink = .white
}

enum CompareMode: String, CaseIterable, Identifiable {
    case off, split, sideBySide
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: "Single"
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
        didSet { if compare != .off && depthPreview == .parallax { depthPreview = .map } }
    }
    var activeCompare: CompareMode {
        view != .original && hasResult(view) && !showOriginal ? compare : .off
    }
    var split: Double = 0.5
    var showOriginal = false
    var depthPreview: DepthPreview = .map {
        didSet {
            if depthPreview == .parallax && compare != .off { compare = .off }
            if depthPreview != oldValue { revision += 1 }
        }
    }
    /// The parallax preview is one of the depth previews.
    var parallax: Bool {
        get { depthPreview == .parallax }
        set { depthPreview = newValue ? .parallax : (depthPreview == .parallax ? .map : depthPreview) }
    }
    var depthText = DepthText() { didSet { if depthText != oldValue { revision += 1 } } }
    private var textCache: (key: String, image: CIImage)?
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
        case .cutout: cutoutRaw != nil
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
        case .depth: depthPreview == .text ? textPreview : depthDisplay
        }
    }

    // MARK: Text at a depth

    /// The text, rendered once per change of wording, font, size or ink, at the image's scale.
    private var textImage: CIImage? {
        let t = depthText
        let px = max(8, t.size * image.ciImage.extent.height)
        let key = "\(t.text)|\(t.font.rawValue)|\(Int(px))|\(t.ink.rawValue)"
        if let textCache, textCache.key == key { return textCache.image }
        let img = Processing.textImage(t.text, fontName: t.font.postScriptName, capHeight: px, rgb: t.ink.rgb)
        textCache = img.map { (key, $0) }
        return img
    }

    /// Where the text sits, in image pixels (y up). Used for dragging it on the canvas.
    var textRect: CGRect? {
        guard let img = textImage else { return nil }
        let e = image.ciImage.extent
        let c = CGPoint(x: e.minX + depthText.center.x * e.width, y: e.minY + depthText.center.y * e.height)
        return CGRect(x: c.x - img.extent.width / 2, y: c.y - img.extent.height / 2,
                      width: img.extent.width, height: img.extent.height)
    }

    /// The photo with the text placed at its depth: nearer things cover it.
    var textPreview: CIImage? {
        guard let d = depth else { return nil }
        guard let img = textImage, let rect = textRect else { return image.ciImage }
        let placed = img.transformed(by: CGAffineTransform(translationX: rect.minX - img.extent.minX, y: rect.minY - img.extent.minY))
        let nearness = depthOptions.invert ? Processing.affine(d, scale: -1, bias: 1) : d
        return Processing.placeAtDepth(placed, over: image.ciImage, nearness: nearness, level: depthText.depth)
    }

    /// The output a view exports with Cmd+S.
    var currentOutput: OutputKind? {
        switch view {
        case .original: nil
        case .cutout: cutoutRaw == nil ? nil : .cutout
        case .depth: depthRaw == nil ? nil : (depthOptions.colorMap == .gray ? .depth : .depthColor)
        }
    }

    /// Value under the pointer for the inspector (alpha or depth), 0…1.
    func inspect(at point: CGPoint) -> Double? {
        let source: CIImage?
        switch view {
        case .cutout: source = matte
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
