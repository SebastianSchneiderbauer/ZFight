import MetalKit

/// Fade the last presented pixels over the new frame. This also covers changes
/// between the Core Image and parallax renderers. An interruption starts from
/// the last composite, without retaining drawables or building a filter chain.
final class FrameFade {
    private let pipeline: MTLRenderPipelineState
    private var last: MTLTexture?
    private var source: MTLTexture?
    private var started: CFTimeInterval = 0

    init(device: MTLDevice, format: MTLPixelFormat) throws {
        let library = try device.makeLibrary(source: """
            #include <metal_stdlib>
            using namespace metal;
            vertex float4 fullscreen(uint i [[vertex_id]]) {
                return float4(float2((i << 1) & 2, i & 2) * 2 - 1, 0, 1);
            }
            fragment float4 previous(float4 p [[position]], texture2d<float, access::read> image [[texture(0)]],
                                     constant float& opacity [[buffer(0)]]) {
                return float4(image.read(uint2(p.xy)).rgb, opacity);
            }
            """, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "fullscreen")
        descriptor.fragmentFunction = library.makeFunction(name: "previous")
        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = format
        attachment.isBlendingEnabled = true
        attachment.sourceRGBBlendFactor = .sourceAlpha
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.writeMask = [.red, .green, .blue]
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    }

    func composite(_ target: MTLTexture, in buffer: MTLCommandBuffer, changed: Bool, now: CFTimeInterval) -> Bool {
        if last?.width != target.width || last?.height != target.height {
            source = nil
            last = nil
        }
        if changed {
            swap(&source, &last)
            started = now
        }
        let duration = Motion.reduce ? Motion.file.base.reducedFade : Motion.file.crossfade
        let progress = (now - started) / duration
        if let source, progress < 1 {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .load
            pass.colorAttachments[0].storeAction = .store
            if let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) {
                var opacity = Float(1 - progress * progress * (3 - 2 * progress))
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentBytes(&opacity, length: MemoryLayout<Float>.size, index: 0)
                encoder.setFragmentTexture(source, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
            }
        } else {
            source = nil
        }

        if last == nil {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: target.pixelFormat,
                width: target.width, height: target.height, mipmapped: false)
            desc.storageMode = .private
            desc.usage = .shaderRead
            last = target.device.makeTexture(descriptor: desc)
        }
        if let last, let blit = buffer.makeBlitCommandEncoder() {
            blit.copy(from: target, to: last)
            blit.endEncoding()
        }
        return source != nil
    }
}
