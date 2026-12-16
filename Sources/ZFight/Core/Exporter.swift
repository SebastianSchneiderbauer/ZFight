import AppKit
import CoreImage
import UniformTypeIdentifiers

/// Pixels captured for export: computed on the main actor, encoded off it.
struct ExportJob: @unchecked Sendable {
    let kind: OutputKind
    let image: CIImage
    let depthFormat: DepthExportFormat
    let hasAlpha: Bool
}

enum ExportError: LocalizedError {
    case render
    case write(String)

    var errorDescription: String? {
        switch self {
        case .render: "The image couldn’t be rendered for export."
        case .write(let name): "“\(name)” couldn’t be written. Check that the folder exists and you can write to it."
        }
    }
}

enum Exporter {
    // MARK: Building outputs

    /// Builds an output at the original's full resolution (re-running post-processing at full size
    /// when the working copy was reduced).
    @MainActor
    static func job(_ kind: OutputKind, session s: Session, depthFormat: DepthExportFormat) -> ExportJob? {
        let image = s.image
        let full: CIImage
        let scale: Double
        if image.isReduced {
            full = CIImage(cgImage: image.fullResolution(), options: [.colorSpace: GPU.srgb])
            scale = full.extent.width / image.workingSize.width
        } else {
            full = image.ciImage
            scale = 1
        }
        let rawMatte = s.cutoutRaw.map { scale == 1 ? $0 : Processing.upsample($0, to: full) }
        let matte = rawMatte.map { Processing.matte(raw: $0, options: s.cutoutOptions, scale: scale) }
        func depth() -> CIImage? {
            guard let raw = s.depthRaw else { return nil }
            let r = scale == 1 ? raw : Processing.upsample(raw, to: full)
            return Processing.depth(raw: r, guide: full, matte: matte, options: s.depthOptions)
        }
        let transparentDepth = s.depthOptions.subjectOnly && s.depthOptions.subjectBackground == .transparent && matte != nil
        switch kind {
        case .cutout:
            guard let matte else { return nil }
            return ExportJob(kind: kind, image: Processing.cutout(original: full, matte: matte), depthFormat: depthFormat, hasAlpha: true)
        case .matte:
            guard let matte else { return nil }
            return ExportJob(kind: kind, image: matte, depthFormat: depthFormat, hasAlpha: false)
        case .depth:
            guard let d = depth() else { return nil }
            return ExportJob(kind: kind, image: d, depthFormat: depthFormat, hasAlpha: transparentDepth)
        case .depthColor:
            guard let d = depth() else { return nil }
            let map = s.depthOptions.colorMap == .gray ? DepthColorMap.turbo : s.depthOptions.colorMap
            return ExportJob(kind: kind, image: Processing.colorize(d, map: map), depthFormat: depthFormat, hasAlpha: transparentDepth)
        }
    }

    static func fileExtension(_ kind: OutputKind, depthFormat: DepthExportFormat) -> String {
        kind == .depth ? depthFormat.ext : "png"
    }

    // MARK: Writing

    /// Reserve the name at the final write, including collisions within a batch.
    static func write(_ job: ExportJob, to url: URL) throws -> URL {
        let (cg, type) = try encode(job)
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw ExportError.write(url.lastPathComponent)
        }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else { throw ExportError.write(url.lastPathComponent) }
        var number = 1
        while true {
            let candidate = numberedURL(url, number: number)
            do {
                try (data as Data).write(to: candidate, options: .withoutOverwriting)
                return candidate
            } catch CocoaError.fileWriteFileExists {
                number += 1
            } catch {
                throw ExportError.write(candidate.lastPathComponent)
            }
        }
    }

    static func encode(_ job: ExportJob) throws -> (CGImage, UTType) {
        switch job.kind {
        case .cutout, .depthColor:
            return (try rgba(job.image, bits: 8), .png)
        case .matte:
            return (try gray(job.image, bits: 8), .png)
        case .depth:
            let bits = job.depthFormat == .png8 ? 8 : 16
            let img = job.hasAlpha ? try rgba(job.image, bits: bits) : try gray(job.image, bits: bits)
            return (img, job.depthFormat == .tiff16 ? .tiff : .png)
        }
    }

    /// Greyscale with the values written exactly as computed (no colour conversion).
    static func gray(_ image: CIImage, bits: Int) throws -> CGImage {
        let e = image.extent.integral
        let w = Int(e.width), h = Int(e.height)
        let bytesPer = bits / 8
        let rowBytes = w * bytesPer
        var data = Data(count: rowBytes * h)
        data.withUnsafeMutableBytes { buf in
            GPU.context.render(image, toBitmap: buf.baseAddress!, rowBytes: rowBytes, bounds: e,
                               format: bits == 16 ? .L16 : .L8, colorSpace: nil)
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: bits, bitsPerPixel: bits, bytesPerRow: rowBytes,
                               space: GPU.gray,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0)),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw ExportError.render
        }
        return cg
    }

    static func rgba(_ image: CIImage, bits: Int) throws -> CGImage {
        let e = image.extent.integral
        let w = Int(e.width), h = Int(e.height)
        let rowBytes = w * 4 * bits / 8
        var data = Data(count: rowBytes * h)
        data.withUnsafeMutableBytes { buf in
            GPU.context.render(image, toBitmap: buf.baseAddress!, rowBytes: rowBytes, bounds: e,
                               format: bits == 16 ? .RGBA16 : .RGBA8, colorSpace: GPU.srgb)
        }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
        guard let provider = CGDataProvider(data: data as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: bits, bitsPerPixel: bits * 4, bytesPerRow: rowBytes,
                               space: GPU.srgb, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider,
                               decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw ExportError.render
        }
        return cg
    }

    // MARK: Names

    static func fileName(template: String, name: String, kind: OutputKind, ext: String) -> String {
        var base = template.isEmpty ? "{name}_{output}" : template
        base = base.replacingOccurrences(of: "{name}", with: name)
        base = base.replacingOccurrences(of: "{output}", with: kind.suffix)
        base = base.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return "\(base).\(ext)"
    }

    /// Never overwrites: adds " 2", " 3"… when a file already exists.
    static func uniqueURL(in folder: URL, fileName: String) -> URL {
        let url = folder.appendingPathComponent(fileName)
        var number = 1
        while FileManager.default.fileExists(atPath: numberedURL(url, number: number).path) {
            number += 1
        }
        return numberedURL(url, number: number)
    }

    private static func numberedURL(_ url: URL, number: Int) -> URL {
        guard number > 1 else { return url }
        return url.deletingLastPathComponent().appendingPathComponent("\(url.baseName) \(number)")
            .appendingPathExtension(url.pathExtension)
    }

    // MARK: Clipboard

    /// Copies an output exactly as it would be exported (full resolution, 16-bit depth when set).
    static func copy(_ job: ExportJob) throws {
        let (cg, _) = try encode(job)
        try copy(cg)
    }

    static func copy(_ image: CIImage) throws {
        try copy(try rgba(image, bits: 8))
    }

    private static func copy(_ cg: CGImage) throws {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw ExportError.render }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else { throw ExportError.render }
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setData(data as Data, forType: .png)
        if let tiff = NSImage(cgImage: cg, size: .zero).tiffRepresentation { item.setData(tiff, forType: .tiff) }
        pb.writeObjects([item])
    }
}
