import AppKit
import Metal
import Testing
@testable import ZFight

@Suite struct PolishTests {
    @MainActor
    @Test func menuWrapsAndClosesBeforeInvokingTheAction() throws {
        let menu = AnchoredMenu()
        var choices: [Int] = []
        let items = (0..<3).map { i in
            AnchoredMenu.Item(title: String(i), detail: nil) {
                #expect(menu.trigger == nil)
                choices.append(i)
            }
        }
        func press(_ code: UInt16) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code))
            let handled = menu.handle(event)
            #expect(handled)
        }
        menu.toggle(.compare, items: items, selected: 0)
        try press(126)
        #expect(menu.highlight == 2)
        try press(125)
        #expect(menu.highlight == 0)
        try press(53)
        #expect(menu.trigger == nil && choices.isEmpty)
        menu.toggle(.quality(.depth), items: items, selected: 1)
        try press(125)
        try press(36)
        #expect(choices == [2])
    }

    /// Sample the actual runtime shader, including an interruption at the midpoint.
    @MainActor
    @Test func frameFadeReversesFromTheVisiblePixels() throws {
        let device = GPU.device
        let queue = try #require(device.makeCommandQueue())
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: desc))
        let fade = try FrameFade(device: device, format: desc.pixelFormat)
        let duration = Motion.reduce ? Motion.file.base.reducedFade : Motion.file.crossfade

        func sample(_ value: UInt8, at time: Double, changed: Bool = false) throws -> UInt8 {
            let region = MTLRegionMake2D(0, 0, 1, 1)
            var pixel = [value, value, value, 255]
            texture.replace(region: region, mipmapLevel: 0, withBytes: pixel, bytesPerRow: 4)
            let buffer = try #require(queue.makeCommandBuffer())
            _ = fade.composite(texture, in: buffer, changed: changed, now: time * duration)
            buffer.commit()
            buffer.waitUntilCompleted()
            #expect(buffer.status == .completed)
            texture.getBytes(&pixel, bytesPerRow: 4, from: region, mipmapLevel: 0)
            return pixel[0]
        }
        #expect(try sample(0, at: 0) == 0)
        #expect(try sample(255, at: 1, changed: true) == 0)
        let middle = try sample(255, at: 1.5)
        #expect((126...129).contains(middle))
        #expect(try sample(0, at: 1.5, changed: true) == middle)
        #expect(try sample(0, at: 2) < middle)
        #expect(try sample(0, at: 3) == 0)
    }
}
