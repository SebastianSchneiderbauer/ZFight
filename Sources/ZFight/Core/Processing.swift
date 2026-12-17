import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Metal

/// One shared GPU context. The working space is sRGB (non-linear) so mask and depth values pass
/// through untouched: a value of 0.5 stays 0.5 from model output to exported file.
enum GPU {
    static let device: MTLDevice = MTLCreateSystemDefaultDevice()!
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    static let gray = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!
    static let context = CIContext(mtlDevice: device, options: [
        .workingColorSpace: srgb,
        .workingFormat: CIFormat.RGBAh,
        .cacheIntermediates: true,
        .name: "ZFight",
    ])
}

// MARK: - Options

enum EdgeMode: String, Codable, CaseIterable, Identifiable {
    case soft, hard
    var id: String { rawValue }
    var title: String { self == .soft ? "Soft matte" : "Hard mask" }
}

struct CutoutOptions: Equatable {
    var quality: Quality = .balanced
    var edgeMode: EdgeMode = .soft
    /// Edge softening in working-resolution pixels.
    var feather: Double = 0
    /// Grow (+) or shrink (−) the mask, in pixels.
    var shift: Double = 0
    /// Hard mask cut-off.
    var threshold: Double = 0.5
}

enum DepthColorMap: String, CaseIterable, Identifiable, Codable {
    case gray, turbo, viridis
    var id: String { rawValue }
    var title: String {
        switch self {
        case .gray: "Greyscale"
        case .turbo: "Turbo"
        case .viridis: "Viridis"
        }
    }
}

enum SubjectBackground: String, CaseIterable, Identifiable {
    case black, transparent
    var id: String { rawValue }
    var title: String { self == .black ? "Black" : "Transparent" }
}

struct DepthOptions: Equatable {
    var quality: Quality = .balanced
    var invert = false
    /// Normalised depth values (1 = nearest) mapped to white and black.
    var near: Double = 1
    var far: Double = 0
    /// −1 spreads background detail, +1 spreads foreground detail.
    var curve: Double = 0
    /// 0…1 edge-preserving smoothing.
    var smoothing: Double = 0
    var subjectOnly = false
    var subjectBackground: SubjectBackground = .black
    var colorMap: DepthColorMap = .gray

    var gamma: Double { pow(2, curve * 1.5) }
}

/// Ready-made backdrops to try a cutout against. Content colours, not UI colours.
enum BackdropPreset: String, CaseIterable, Identifiable {
    case white, black, studio, sunset, ocean, meadow
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// Top and bottom colour (sRGB); a solid when they match. Studio is a radial glow.
    var colors: ((Double, Double, Double), (Double, Double, Double)) {
        switch self {
        case .white: ((0.97, 0.97, 0.96), (0.97, 0.97, 0.96))
        case .black: ((0.04, 0.04, 0.05), (0.04, 0.04, 0.05))
        case .studio: ((0.62, 0.63, 0.66), (0.22, 0.23, 0.25))
        case .sunset: ((1.0, 0.55, 0.35), (0.45, 0.18, 0.55))
        case .ocean: ((0.38, 0.78, 0.95), (0.05, 0.22, 0.45))
        case .meadow: ((0.80, 0.92, 0.55), (0.18, 0.45, 0.25))
        }
    }
}

enum BackgroundPreview: Equatable {
    case checkerboard
    case preset(BackdropPreset)
    case color(CGColor)
    case blurred
    case image(URL)

    var title: String {
        switch self {
        case .checkerboard: "Checkerboard"
        case .preset(let p): p.title
        case .color: "Colour"
        case .blurred: "Blurred"
        case .image: "Image"
        }
    }

    static func == (a: BackgroundPreview, b: BackgroundPreview) -> Bool {
        switch (a, b) {
        case (.checkerboard, .checkerboard), (.blurred, .blurred): true
        case let (.preset(x), .preset(y)): x == y
        case let (.color(x), .color(y)): x == y
        case let (.image(x), .image(y)): x == y
        default: false
        }
    }
}

// MARK: - Pipelines

enum Processing {
    /// Turns the raw model mask into the final matte. `scale` converts pixel options when
    /// rendering at a different resolution than the working copy (full-size export).
    static func matte(raw: CIImage, options o: CutoutOptions, scale: Double = 1) -> CIImage {
        let extent = raw.extent
        var m = raw
        let shift = o.shift * scale
        if abs(shift) >= 0.5 {
            let r = abs(shift)
            m = m.clampedToExtent()
                .applyingFilter(shift > 0 ? "CIMorphologyMaximum" : "CIMorphologyMinimum", parameters: [kCIInputRadiusKey: r])
                .cropped(to: extent)
        }
        if o.edgeMode == .hard {
            let f = CIFilter.colorThreshold()
            f.inputImage = m
            f.threshold = Float(o.threshold)
            m = f.outputImage ?? m
        }
        let feather = o.feather * scale
        if feather >= 0.3 {
            m = m.clampedToExtent().applyingGaussianBlur(sigma: feather).cropped(to: extent)
        }
        return clamp01(m)
    }

    static func cutout(original: CIImage, matte: CIImage) -> CIImage {
        let f = CIFilter.blendWithMask()
        f.inputImage = original
        f.backgroundImage = CIImage.empty()
        f.maskImage = matte
        return (f.outputImage ?? original).cropped(to: original.extent)
    }

    /// Applies the live depth controls to the raw normalised depth (1 = nearest).
    static func depth(raw: CIImage, guide: CIImage, matte: CIImage?, options o: DepthOptions) -> CIImage {
        let extent = raw.extent
        var d = raw
        if o.smoothing > 0.01 {
            let factor = 1 + o.smoothing * 11
            // A whole-pixel small size, rendered once: a fractional extent makes the upsample filter
            // misjudge the scale, which enlarges the result and smears its edges.
            let w = max(8, (extent.width / factor).rounded()), h = max(8, (extent.height / factor).rounded())
            let scaled = d.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
                .transformed(by: CGAffineTransform(scaleX: w / extent.width, y: h / extent.height))
                .clampedToExtent().cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
            let small = materialize(scaled).transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            let f = CIFilter.edgePreserveUpsample()
            f.inputImage = guide
            f.smallImage = small
            f.spatialSigma = Float(2 + o.smoothing * 3)
            f.lumaSigma = 0.12
            d = materialize((f.outputImage ?? d).cropped(to: extent))
        }
        let span = max(o.near - o.far, 0.001)
        d = affine(d, scale: 1 / span, bias: -o.far / span)
        d = clamp01(d)
        if abs(o.gamma - 1) > 0.001 {
            let g = CIFilter.gammaAdjust()
            g.inputImage = d
            g.power = Float(o.gamma)
            d = g.outputImage ?? d
        }
        if o.invert { d = affine(d, scale: -1, bias: 1) }
        if o.subjectOnly, let matte {
            switch o.subjectBackground {
            case .black:
                d = d.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: matte])
            case .transparent:
                d = cutout(original: d, matte: matte)
            }
        }
        return d.cropped(to: extent)
    }

    static func colorize(_ depth: CIImage, map: DepthColorMap) -> CIImage {
        guard map != .gray else { return depth }
        let f = CIFilter.colorMap()
        f.inputImage = depth
        f.gradientImage = gradient(map)
        return (f.outputImage ?? depth).cropped(to: depth.extent)
    }

    /// The original, blurred, for the "blurred background" preview.
    static func blurredBackdrop(_ image: CIImage) -> CIImage {
        let sigma = max(image.extent.width, image.extent.height) / 60
        return image.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: image.extent)
    }

    // MARK: Helpers

    static func affine(_ image: CIImage, scale: Double, bias: Double) -> CIImage {
        let f = CIFilter.colorMatrix()
        f.inputImage = image
        f.rVector = CIVector(x: scale, y: 0, z: 0, w: 0)
        f.gVector = CIVector(x: 0, y: scale, z: 0, w: 0)
        f.bVector = CIVector(x: 0, y: 0, z: scale, w: 0)
        f.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        f.biasVector = CIVector(x: bias, y: bias, z: bias, w: 0)
        return f.outputImage ?? image
    }

    static func clamp01(_ image: CIImage) -> CIImage {
        let f = CIFilter.colorClamp()
        f.inputImage = image
        f.minComponents = CIVector(x: 0, y: 0, z: 0, w: 0)
        f.maxComponents = CIVector(x: 1, y: 1, z: 1, w: 1)
        return f.outputImage ?? image
    }

    /// A single-channel float buffer as an opaque grey CIImage, with no colour management.
    static func grayImage(_ values: [Float], width: Int, height: Int) -> CIImage {
        var rgba = [Float](repeating: 1, count: width * height * 4)
        values.withUnsafeBufferPointer { src in
            rgba.withUnsafeMutableBufferPointer { dst in
                for i in 0..<(width * height) {
                    let v = src[i]
                    dst[i * 4] = v
                    dst[i * 4 + 1] = v
                    dst[i * 4 + 2] = v
                }
            }
        }
        let data = rgba.withUnsafeBufferPointer { Data(buffer: $0) }
        // Core Image takes the first row of bitmap data as the top row, like model outputs.
        return CIImage(bitmapData: data, bytesPerRow: width * 16, size: CGSize(width: width, height: height),
                       format: .RGBAf, colorSpace: nil)
    }

    /// Scales a small result to the working size and refines its edges against the original.
    static func upsample(_ small: CIImage, to guide: CIImage) -> CIImage {
        let sx = guide.extent.width / small.extent.width
        let sy = guide.extent.height / small.extent.height
        // Bring the aspect ratio back first (models run on a stretched square), then let the
        // edge-preserving upsampler follow the original's edges for the rest of the way.
        let k = max(1, min(sx, sy) / 2)
        let pre = small.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: sy / k, kCIInputAspectRatioKey: sx / sy,
        ])
        let f = CIFilter.edgePreserveUpsample()
        f.inputImage = guide
        f.smallImage = pre
        f.spatialSigma = 3
        f.lumaSigma = 0.15
        let out = (f.outputImage ?? pre.transformed(by: CGAffineTransform(scaleX: k, y: k)))
        return materialize(clamp01(out.cropped(to: guide.extent)))
    }

    /// A preset backdrop filling `extent`.
    static func backdrop(_ preset: BackdropPreset, extent: CGRect) -> CIImage {
        let (top, bottom) = preset.colors
        func c(_ v: (Double, Double, Double)) -> CIColor { CIColor(red: v.0, green: v.1, blue: v.2, alpha: 1, colorSpace: GPU.srgb)! }
        if top == bottom { return CIImage(color: c(top)).cropped(to: extent) }
        if preset == .studio {
            let g = CIFilter.radialGradient()
            g.center = CGPoint(x: extent.midX, y: extent.minY + extent.height * 0.62)
            g.radius0 = Float(min(extent.width, extent.height) * 0.05)
            g.radius1 = Float(max(extent.width, extent.height) * 0.75)
            g.color0 = c(top)
            g.color1 = c(bottom)
            return g.outputImage!.cropped(to: extent)
        }
        let g = CIFilter.linearGradient()
        g.point0 = CGPoint(x: extent.midX, y: extent.maxY)
        g.point1 = CGPoint(x: extent.midX, y: extent.minY)
        g.color0 = c(top)
        g.color1 = c(bottom)
        return g.outputImage!.cropped(to: extent)
    }

    /// Text as an image whose capital letters are `capHeight` pixels tall, origin at zero.
    static func textImage(_ text: String, fontName: String, capHeight: Double, rgb: (Double, Double, Double)) -> CIImage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let probe = NSFont(name: fontName, size: 100) else { return nil }
        let pointSize = capHeight * 100 / max(probe.capHeight, 1)
        guard let font = NSFont(name: fontName, size: pointSize) else { return nil }
        let color = NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        let string = NSAttributedString(string: trimmed, attributes: [.font: font, .foregroundColor: color])
        let f = CIFilter.attributedTextImageGenerator()
        f.text = string
        f.scaleFactor = 1
        guard let out = f.outputImage, !out.extent.isEmpty else { return nil }
        return materializeRGBA(out)
    }

    /// Places `text` into `photo` at depth `level` (0 far … 1 near): wherever the scene is nearer,
    /// the scene covers the text. A short ramp keeps the edge from aliasing.
    static func placeAtDepth(_ text: CIImage, over photo: CIImage, nearness: CIImage, level: Double) -> CIImage {
        let soft = 0.015
        // visible = clamp((level - nearness) / (2·soft) + 0.5)
        let visible = clamp01(affine(nearness, scale: -1 / (2 * soft), bias: 0.5 + level / (2 * soft)))
        let f = CIFilter.blendWithMask()
        f.inputImage = text
        f.backgroundImage = CIImage.empty()
        f.maskImage = visible.cropped(to: photo.extent)
        return (f.outputImage ?? text).cropped(to: photo.extent).composited(over: photo)
    }

    /// Renders an RGBA image to pixels once, so redraws don't re-run its generator.
    static func materializeRGBA(_ image: CIImage) -> CIImage {
        let e = image.extent.integral
        let w = Int(e.width), h = Int(e.height)
        guard w > 0, h > 0, let cg = GPU.context.createCGImage(image, from: e, format: .RGBA8, colorSpace: GPU.srgb) else { return image }
        return CIImage(cgImage: cg, options: [.colorSpace: GPU.srgb])
    }

    /// Renders a greyscale image to pixels once (half-float, 2 bytes per pixel).
    ///
    /// `CIEdgePreserveUpsampleFilter` derives its scale from the region being rendered, so when the
    /// canvas asks for a zoomed or offset region it produces a scaled, edge-stretched result.
    /// Rendering it at its exact extent here pins it down, and later draws just read pixels.
    static func materialize(_ image: CIImage) -> CIImage {
        let e = image.extent.integral
        let w = Int(e.width), h = Int(e.height)
        guard w > 0, h > 0 else { return image }
        var data = Data(count: w * h * 2)
        data.withUnsafeMutableBytes { buf in
            GPU.context.render(image, toBitmap: buf.baseAddress!, rowBytes: w * 2, bounds: e, format: .Lh, colorSpace: nil)
        }
        return CIImage(bitmapData: data, bytesPerRow: w * 2, size: e.size, format: .Lh, colorSpace: nil)
            .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY))
    }

    private static var gradients: [DepthColorMap: CIImage] = [:]

    static func gradient(_ map: DepthColorMap) -> CIImage {
        if let g = gradients[map] { return g }
        var px = [UInt8](repeating: 255, count: 256 * 4)
        for i in 0..<256 {
            let (r, g, b) = ColorMaps.color(map, Double(i) / 255)
            px[i * 4] = UInt8((r * 255).rounded().clamped(0, 255))
            px[i * 4 + 1] = UInt8((g * 255).rounded().clamped(0, 255))
            px[i * 4 + 2] = UInt8((b * 255).rounded().clamped(0, 255))
        }
        let img = CIImage(bitmapData: Data(px), bytesPerRow: 256 * 4, size: CGSize(width: 256, height: 1),
                          format: .RGBA8, colorSpace: GPU.srgb)
        gradients[map] = img
        return img
    }
}

/// Turbo and Viridis colour maps (polynomial fits).
enum ColorMaps {
    static func color(_ map: DepthColorMap, _ t: Double) -> (Double, Double, Double) {
        let x = t.clamped(0, 1)
        switch map {
        case .gray:
            return (x, x, x)
        case .turbo:
            // Google's polynomial approximation of Turbo.
            let r = 0.13572138 + x * (4.61539260 + x * (-42.66032258 + x * (132.13108234 + x * (-152.94239396 + x * 59.28637943))))
            let g = 0.09140261 + x * (2.19418839 + x * (4.84296658 + x * (-14.18503333 + x * (4.27729857 + x * 2.82956604))))
            let b = 0.10667330 + x * (12.64194608 + x * (-60.58204836 + x * (110.36276771 + x * (-89.90310912 + x * 27.34824973))))
            return (r.clamped(0, 1), g.clamped(0, 1), b.clamped(0, 1))
        case .viridis:
            let r = 0.2777273272234177 + x * (0.1050930431085774 + x * (-0.3308618287255563 + x * (-4.634230498983486 + x * (6.228269936347081 + x * (4.776384997670288 + x * -5.435455855934631)))))
            let g = 0.005407344544966578 + x * (1.404613529898575 + x * (0.214847559468213 + x * (-5.799100973351585 + x * (14.17993336680509 + x * (-13.74514537774601 + x * 4.645852612178535)))))
            let b = 0.3340998053353061 + x * (1.384590162594685 + x * (0.09509516302823659 + x * (-19.33244095627987 + x * (56.69055260068105 + x * (-65.35303263337234 + x * 26.3124352495832)))))
            return (r.clamped(0, 1), g.clamped(0, 1), b.clamped(0, 1))
        }
    }
}
