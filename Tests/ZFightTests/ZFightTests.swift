import CoreImage
import Testing
@testable import ZFight

@Suite struct ExportNamingTests {
    @Test func defaultTemplate() {
        #expect(Exporter.fileName(template: "{name}_{output}", name: "photo", kind: .cutout, ext: "png") == "photo_cutout.png")
        #expect(Exporter.fileName(template: "{name}_{output}", name: "photo", kind: .depthColor, ext: "png") == "photo_depth_color.png")
    }

    @Test func emptyTemplateFallsBack() {
        #expect(Exporter.fileName(template: "", name: "a", kind: .matte, ext: "png") == "a_matte.png")
    }

    @Test func slashesAreReplaced() {
        #expect(Exporter.fileName(template: "x/{name}", name: "a", kind: .matte, ext: "png") == "x-a.png")
    }
}

@Suite struct DepthNormalizationTests {
    @Test func mapsPercentilesToUnitRange() {
        var v = (0..<1000).map { Float($0) }
        Inference.normalize(&v)
        #expect(v.min()! == 0)
        #expect(v.max()! == 1)
        #expect(abs(v[500] - 0.5) < 0.02)
    }
}

@Suite struct CatalogTests {
    @Test func everyQualityHasAModel() {
        let catalog = ModelCatalog.load()
        for q in Quality.depthLevels { #expect(catalog.model(for: .depth, quality: q) != nil) }
        for q in [Quality.fast, .balanced, .best] { #expect(catalog.model(for: .cutout, quality: q) != nil) }
        for m in catalog.models { #expect(m.files.allSatisfy { $0.sha256.count == 64 }) }
    }
}

@Suite struct ProcessingTests {
    @Test func grayImageKeepsValuesAndOrientation() {
        // Top row 1, bottom row 0.
        let img = Processing.grayImage([1, 1, 0, 0], width: 2, height: 2)
        var px = [Float](repeating: 0, count: 4)
        GPU.context.render(img, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 1, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        #expect(abs(px[0] - 1) < 0.001)
        GPU.context.render(img, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        #expect(abs(px[0]) < 0.001)
    }

    @Test func depthRangeAndInvert() {
        let raw = Processing.grayImage([0.25, 0.75], width: 2, height: 1)
        var o = DepthOptions()
        o.far = 0.25; o.near = 0.75
        let d = Processing.depth(raw: raw, guide: raw, matte: nil, options: o)
        var px = [Float](repeating: 0, count: 8)
        GPU.context.render(d, toBitmap: &px, rowBytes: 32, bounds: CGRect(x: 0, y: 0, width: 2, height: 1), format: .RGBAf, colorSpace: nil)
        #expect(abs(px[0]) < 0.01 && abs(px[4] - 1) < 0.01)
        o.invert = true
        let inv = Processing.depth(raw: raw, guide: raw, matte: nil, options: o)
        GPU.context.render(inv, toBitmap: &px, rowBytes: 32, bounds: CGRect(x: 0, y: 0, width: 2, height: 1), format: .RGBAf, colorSpace: nil)
        #expect(abs(px[0] - 1) < 0.01 && abs(px[4]) < 0.01)
    }
}

@Suite struct UpsampleTests {
    /// Regression: the canvas renders zoomed/offset regions. An upsampled result must look the same
    /// whatever region is requested (CIEdgePreserveUpsample used to rescale per request).
    @Test func upsampledResultIsStableAcrossRenderRegions() {
        var values = [Float](repeating: 0, count: 16 * 16)
        for y in 0..<16 { for x in 0..<16 { values[y * 16 + x] = Float(x) / 15 } }
        let small = Processing.grayImage(values, width: 16, height: 16)
        let guide = Processing.grayImage([Float](repeating: 0.5, count: 64 * 64), width: 64, height: 64)
        let up = Processing.upsample(small, to: guide)
        #expect(up.extent == guide.extent)
        func value(_ img: CIImage, at p: CGPoint, region: CGRect) -> Float {
            var px = [Float](repeating: 0, count: Int(region.width * region.height) * 4)
            GPU.context.render(img, toBitmap: &px, rowBytes: Int(region.width) * 16, bounds: region, format: .RGBAf, colorSpace: nil)
            let x = Int(p.x - region.minX), y = Int(region.maxY - 1 - p.y)
            return px[(y * Int(region.width) + x) * 4]
        }
        let exact = value(up, at: CGPoint(x: 40, y: 20), region: up.extent)
        let offset = value(up, at: CGPoint(x: 40, y: 20), region: CGRect(x: 30, y: 10, width: 50, height: 50))
        #expect(abs(exact - offset) < 0.01)
    }
}

@Suite struct SmoothingTests {
    /// Regression: smoothing must not enlarge or shift the depth map.
    @Test func smoothingKeepsGeometry() {
        let n = 200
        var values = [Float](repeating: 0, count: n * n)
        for y in 0..<n { for x in 0..<n { values[y * n + x] = Float(x) / Float(n - 1) } }
        let raw = Processing.grayImage(values, width: n, height: n)
        var o = DepthOptions(); o.smoothing = 0.7
        let out = Processing.depth(raw: raw, guide: raw, matte: nil, options: o)
        #expect(out.extent == raw.extent)
        var px = [Float](repeating: 0, count: n * n * 4)
        GPU.context.render(out, toBitmap: &px, rowBytes: n * 16, bounds: out.extent, format: .RGBAf, colorSpace: nil)
        for x in [20, 100, 180] {
            let v = px[(100 * n + x) * 4]
            #expect(abs(v - Float(x) / Float(n - 1)) < 0.06, "x=\(x) got \(v)")
        }
    }
}

@Suite struct ExportFileTests {
    @Test func repeatedExportsPreserveFilesAndPixelFormats() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("photo.png")
        let original = Data("original".utf8)
        try original.write(to: url)
        let mask = Processing.grayImage([0, 1, 0.5, 1], width: 2, height: 2)
        let depth = ExportJob(kind: .depth, image: mask, depthFormat: .png16, hasAlpha: false)
        let cutout = ExportJob(kind: .cutout, image: Processing.cutout(original: mask, matte: mask),
                               depthFormat: .png16, hasAlpha: true)
        let second = try Exporter.write(depth, to: url)
        let third = try Exporter.write(cutout, to: url)
        #expect(try Data(contentsOf: url) == original)
        #expect(second.lastPathComponent == "photo 2.png")
        #expect(third.lastPathComponent == "photo 3.png")
        func decode(_ file: URL) throws -> CGImage {
            let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
            return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        }
        let decoded = try decode(second)
        #expect(decoded.bitsPerComponent == 16)
        #expect(decoded.colorSpace?.model == .monochrome)
        let rgba = CIImage(cgImage: try decode(third))
        var bytes = [UInt8](repeating: 0, count: 16)
        GPU.context.render(rgba, toBitmap: &bytes, rowBytes: 8, bounds: rgba.extent, format: .RGBA8, colorSpace: nil)
        #expect(bytes[3] == 0 && bytes[7] == 255)
    }
}
