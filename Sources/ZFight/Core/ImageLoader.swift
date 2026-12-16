import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// An image loaded for one session. The pixels are in sRGB with EXIF orientation applied.
/// The original file is never touched.
final class LoadedImage: @unchecked Sendable {
    let id = UUID()
    let url: URL?
    let name: String
    /// Working pixels (sRGB, RGBA8, premultiplied). May be smaller than the original.
    let cgImage: CGImage
    let ciImage: CIImage
    /// Size of the original after orientation.
    let fullSize: CGSize
    /// The original source data, kept for full-resolution export when the working copy is reduced.
    private let sourceData: Data?

    var workingSize: CGSize { CGSize(width: cgImage.width, height: cgImage.height) }
    var isReduced: Bool { workingSize.width < fullSize.width - 0.5 }
    var folder: URL? { url?.deletingLastPathComponent() }

    init(url: URL?, name: String, cgImage: CGImage, fullSize: CGSize, sourceData: Data?) {
        self.url = url
        self.name = name
        self.cgImage = cgImage
        self.fullSize = fullSize
        self.sourceData = sourceData
        ciImage = CIImage(cgImage: cgImage, options: [.colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    }

    /// Full-resolution sRGB pixels, for export. Same as the working copy unless the image was reduced.
    func fullResolution() -> CGImage {
        guard isReduced else { return cgImage }
        let source: CGImageSource? = if let url { CGImageSourceCreateWithURL(url as CFURL, nil) }
            else if let sourceData { CGImageSourceCreateWithData(sourceData as CFData, nil) } else { nil }
        guard let source, let img = ImageLoader.decode(source, maxPixel: Int(max(fullSize.width, fullSize.height))) else {
            return cgImage
        }
        return img
    }
}

enum ImageLoadError: LocalizedError {
    case unreadable(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name): "“\(name)” couldn’t be read. The file may be damaged."
        case .unsupported(let name): "“\(name)” isn’t a supported image. ZFight opens PNG, JPEG, HEIC, WebP, TIFF and BMP."
        }
    }
}

enum ImageLoader {
    /// Working copies stay within this many pixels on the long side and this many megapixels.
    static let maxLongSide = 8192
    static let maxMegapixels = 40.0

    static let supportedTypes: [UTType] = [.png, .jpeg, .heic, .heif, .webP, .tiff, .bmp]

    static func isSupported(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return supportedTypes.contains { type.conforms(to: $0) }
    }

    static func load(url: URL) throws -> LoadedImage {
        let name = url.lastPathComponent
        guard isSupported(url) else { throw ImageLoadError.unsupported(name) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw ImageLoadError.unreadable(name) }
        return try load(source: source, url: url, name: name, data: nil)
    }

    static func load(data: Data, name: String) throws -> LoadedImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw ImageLoadError.unreadable(name) }
        return try load(source: source, url: nil, name: name, data: data)
    }

    /// Reads an image from the pasteboard: image data first, then a copied file.
    static func load(pasteboard: NSPasteboard) throws -> LoadedImage? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first(where: isSupported) {
            return try load(url: url)
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff, NSPasteboard.PasteboardType("public.jpeg"),
                     NSPasteboard.PasteboardType("public.heic")] {
            if let data = pasteboard.data(forType: type) {
                return try load(data: data, name: "Pasted image")
            }
        }
        return nil
    }

    private static func load(source: CGImageSource, url: URL?, name: String, data: Data?) throws -> LoadedImage {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            throw ImageLoadError.unreadable(name)
        }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        let rotated = orientation >= 5 && orientation <= 8
        let full = rotated ? CGSize(width: h, height: w) : CGSize(width: w, height: h)

        var longSide = Int(max(full.width, full.height))
        let mp = full.width * full.height / 1_000_000
        if mp > maxMegapixels { longSide = Int(Double(longSide) * (maxMegapixels / mp).squareRoot()) }
        longSide = min(longSide, maxLongSide)

        guard let img = decode(source, maxPixel: longSide) else { throw ImageLoadError.unreadable(name) }
        return LoadedImage(url: url, name: name, cgImage: img, fullSize: full, sourceData: url == nil ? data : nil)
    }

    /// Decodes with orientation applied, then converts to 8-bit sRGB.
    static func decode(_ source: CGImageSource, maxPixel: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let raw = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return toSRGB(raw)
    }

    static func toSRGB(_ image: CGImage) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    /// A small thumbnail for the recent-files list.
    static func thumbnail(_ image: CGImage, maxPixel: Int = 320) -> Data? {
        let scale = min(1, Double(maxPixel) / Double(max(image.width, image.height)))
        let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
