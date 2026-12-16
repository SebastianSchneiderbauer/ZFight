import CoreImage
import MetalKit

/// Tilts the image in 3D using the depth map. The shader is compiled at runtime from source,
/// so the app needs no Metal toolchain to build.
final class ParallaxRenderer {
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct VOut { float4 pos [[position]]; };

    vertex VOut vmain(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);
        VOut o;
        o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
        return o;
    }

    struct Uniforms {
        float4 rect;      // image rect in drawable pixels, top-left origin
        float4 bg;
        float2 tilt;
        float strength;
        float focus;
    };

    fragment float4 fmain(VOut in [[stage_in]],
                          constant Uniforms& u [[buffer(0)]],
                          texture2d<float> img [[texture(0)]],
                          texture2d<float> dep [[texture(1)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float2 uv = (in.pos.xy - u.rect.xy) / u.rect.zw;
        if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) return u.bg;
        // A slight zoom keeps the stretched edges out of view.
        float2 c = (uv - 0.5) / 1.04 + 0.5;
        float2 p = c;
        // Fixed-point iteration: find the source pixel whose displaced position lands here.
        for (int i = 0; i < 12; i++) {
            float d = dep.sample(s, p).r;
            p = c + u.tilt * (d - u.focus) * u.strength;
        }
        return float4(img.sample(s, p).rgb, 1.0);
    }
    """

    private let device: MTLDevice
    private let pipeline: MTLRenderPipelineState
    private var imageTexture: MTLTexture?
    private var depthTexture: MTLTexture?
    private var imageID: UUID?
    private var depthKey: String?

    init(device: MTLDevice, pixelFormat: MTLPixelFormat) throws {
        self.device = device
        let library = try device.makeLibrary(source: Self.source, options: nil)
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "vmain")
        desc.fragmentFunction = library.makeFunction(name: "fmain")
        desc.colorAttachments[0].pixelFormat = pixelFormat
        pipeline = try device.makeRenderPipelineState(descriptor: desc)
    }

    func reset() {
        imageTexture = nil
        depthTexture = nil
        imageID = nil
        depthKey = nil
    }

    @MainActor
    func render(session: Session, drawable: CAMetalDrawable, commandBuffer: MTLCommandBuffer, viewport: CGRect,
                imageRect: CGRect, tilt: CGPoint, background: CIColor, contentHeight: CGFloat) {
        prepare(session)
        guard let imageTexture, let depthTexture else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: background.red, green: background.green, blue: background.blue, alpha: 1)
        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        struct Uniforms {
            var rect: SIMD4<Float>
            var bg: SIMD4<Float>
            var tilt: SIMD2<Float>
            var strength: Float
            var focus: Float
        }
        // imageRect is y-up; the shader wants top-left origin.
        let top = contentHeight - imageRect.maxY
        var u = Uniforms(
            rect: SIMD4(Float(imageRect.minX), Float(top), Float(imageRect.width), Float(imageRect.height)),
            bg: SIMD4(Float(background.red), Float(background.green), Float(background.blue), 1),
            tilt: SIMD2(Float(tilt.x), Float(tilt.y)),
            strength: 0.035,
            focus: 0.5)
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        enc.setFragmentTexture(imageTexture, index: 0)
        enc.setFragmentTexture(depthTexture, index: 1)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    @MainActor
    private func prepare(_ s: Session) {
        if imageID != s.image.id || imageTexture == nil {
            imageID = s.image.id
            let loader = MTKTextureLoader(device: device)
            imageTexture = try? loader.newTexture(cgImage: s.image.cgImage, options: [
                .SRGB: false, .origin: MTKTextureLoader.Origin.topLeft.rawValue,
            ])
            depthKey = nil
        }
        guard let raw = s.depthRaw else { return }
        var o = s.depthOptions
        o.invert = false
        o.subjectOnly = false
        let key = "\(ObjectIdentifier(raw).hashValue)-\(o.near)-\(o.far)-\(o.curve)-\(o.smoothing)"
        guard key != depthKey else { return }
        depthKey = key
        let full = Processing.depth(raw: raw, guide: s.image.ciImage, matte: nil, options: o)
        let scale = min(1, 2048 / max(full.extent.width, full.extent.height))
        let small = full.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let w = Int(small.extent.width.rounded()), h = Int(small.extent.height.rounded())
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: w, height: h, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        guard let tex = device.makeTexture(descriptor: desc) else { return }
        // Render top row first so the texture matches the image texture's top-left origin.
        let dest = CIRenderDestination(mtlTexture: tex, commandBuffer: nil)
        dest.isFlipped = true
        dest.colorSpace = nil
        if let task = try? GPU.context.startTask(toRender: small, from: CGRect(x: 0, y: 0, width: w, height: h), to: dest, at: .zero) {
            _ = try? task.waitUntilCompleted()
        }
        depthTexture = tex
    }
}
