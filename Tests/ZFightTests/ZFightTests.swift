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
