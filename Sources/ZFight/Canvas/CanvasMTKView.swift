import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import MetalKit

/// The canvas: draws the current view with Core Image straight into a Metal drawable, so only
/// visible pixels are computed and zooming a 40-megapixel image stays smooth.
///
/// The camera (zoom and centre) moves on springs, so every move can be interrupted and
/// redirected. Content changes crossfade; a new result is revealed with a short wipe. While a
/// model runs, a scan band sweeps over the image. With reduced motion, all of it becomes fades.
final class CanvasMTKView: MTKView {
    struct Palette: Equatable {
        let canvas, checkerLight, checkerDark, accent: CIColor
    }

    private struct Presentation: Equatable {
        let image: UUID
        let view: ViewKind
        let compare: CompareMode
        let parallax: Bool
        let palette: Palette
        let background: BackgroundPreview
        let colourMap: DepthColorMap
    }

    private var presentation: Presentation?
    private lazy var fade = try? FrameFade(device: GPU.device, format: colorPixelFormat)
    private var fadeCamera = false

    // Inputs (set by CanvasView on the main thread)
    weak var session: Session?
    var palette: Palette!
    var topInset: CGFloat = 0 { didSet { if oldValue != topInset { layoutChanged() } } }
    var state: CanvasState?
    var onDrop: (([URL]) -> Void)?
    var onDoubleClickEmpty: (() -> Void)?

    // Camera, in drawable pixels per image pixel and image-pixel centre (y up).
    private var zoom = SpringValue(1, token: .spatial)
    private var cx = SpringValue(0, token: .spatial)
    private var cy = SpringValue(0, token: .spatial)
    private var fitMode = true
    private var imageID: UUID?
    private var lastTime: CFTimeInterval = 0

    // Content transitions
    private struct Reveal {
        var from: CIImage
        var start: CFTimeInterval
        var duration: Double
    }
    private var contentKey = ""
    private var rawKey = ""
    private var lastContent: CIImage?
    private var transition: Reveal?
    private var jobStart: CFTimeInterval?

    // Parallax
    private var tiltX = SpringValue(0, token: .base)
    private var tiltY = SpringValue(0, token: .base)
    private var parallax: ParallaxRenderer?

    // Caches
    private var backdropCache: (UUID, CIImage)?
    private var presetBackdropCache: (BackdropPreset, CGRect, CIImage)?
    /// Dragging the depth-preview text: pointer start (image px) and the text's starting centre.
    private var textDrag: (start: CGPoint, center: CGPoint)?
    private var userBackdropCache: (URL, UUID, CIImage)?
    private lazy var queue = GPU.device.makeCommandQueue()!
    private var dragOrigin: (NSPoint, Double, Double)?
    private var trackingArea: NSTrackingArea?

    init() {
        super.init(frame: .zero, device: GPU.device)
        framebufferOnly = false
        colorPixelFormat = .bgra8Unorm
        (layer as? CAMetalLayer)?.colorspace = GPU.srgb
        layer?.isOpaque = true
        isPaused = true
        enableSetNeedsDisplay = true
        autoResizeDrawable = true
        preferredFramesPerSecond = 120
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Redraw scheduling

    func requestDraw() {
        if isPaused { needsDisplay = true }
    }

    private func setAnimating(_ on: Bool) {
        if on, isPaused {
            lastTime = CACurrentMediaTime()
            isPaused = false
        } else if !on, !isPaused {
            isPaused = true
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutChanged()
    }

    private func layoutChanged() {
        if fitMode, session != nil { fit(animated: true) }
        requestDraw()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if fitMode { fit(animated: false) }
    }

    // MARK: Geometry

    private var backing: CGFloat { window?.backingScaleFactor ?? 2 }
    private var imageSize: CGSize { session?.image.workingSize ?? CGSize(width: 1, height: 1) }
    private var sideBySide: Bool { session?.activeCompare == .sideBySide }

    /// The drawable area the image fits into (excluding the top bar), in drawable pixels, y up.
    private var contentArea: CGRect {
        let d = drawableSize
        let top = topInset * backing
        return CGRect(x: 0, y: 0, width: d.width, height: max(1, d.height - top))
    }

    private func paneCenters() -> [CGPoint] {
        let a = contentArea
        if sideBySide {
            return [CGPoint(x: a.width * 0.25, y: a.midY), CGPoint(x: a.width * 0.75, y: a.midY)]
        }
        return [CGPoint(x: a.midX, y: a.midY)]
    }

    private func fitZoom() -> Double {
        let a = contentArea
        let margin = 28 * backing
        let w = (sideBySide ? a.width / 2 : a.width) - margin * 2
        let h = a.height - margin * 2
        return max(0.01, min(w / imageSize.width, h / imageSize.height))
    }

    private var minZoom: Double { min(fitZoom() * 0.5, 0.05) }
    private let maxZoom = 32.0

    private func transform(center: CGPoint) -> CGAffineTransform {
        let s = zoom.value
        return CGAffineTransform(translationX: center.x, y: center.y)
            .scaledBy(x: s, y: s)
            .translatedBy(x: -cx.value, y: -cy.value)
    }

    // MARK: Camera commands

    func fit(animated: Bool) {
        fitMode = true
        retarget(zoom: fitZoom(), x: imageSize.width / 2, y: imageSize.height / 2, animated: animated, token: .spatial)
    }

    func setZoom(_ z: Double, animated: Bool) {
        fitMode = false
        // 100 % means one image pixel per screen pixel.
        retarget(zoom: z, x: cx.target, y: cy.target, animated: animated, token: .spatial)
    }

    func zoomStep(_ direction: Int) {
        let levels: [Double] = [0.05, 0.1, 0.125, 0.25, 0.333, 0.5, 0.667, 1, 1.5, 2, 3, 4, 6, 8, 12, 16, 24, 32]
        let current = zoom.target
        let next = direction > 0 ? levels.first { $0 > current * 1.01 } ?? maxZoom
            : levels.last { $0 < current * 0.99 } ?? minZoom
        setZoom(next, animated: true)
    }

    /// Zooms keeping the image point under `anchor` (drawable pixels) where it is.
    private func zoom(by factor: Double, around anchor: CGPoint, token: MotionToken) {
        let newZoom = (zoom.target * factor).clamped(minZoom, maxZoom)
        let centers = paneCenters()
        let center = centers[anchor.x > contentArea.midX ? centers.count - 1 : 0]
        let ix = (anchor.x - center.x) / zoom.target + cx.target
        let iy = (anchor.y - center.y) / zoom.target + cy.target
        let nx = ix - (anchor.x - center.x) / newZoom
        let ny = iy - (anchor.y - center.y) / newZoom
        fitMode = false
        retarget(zoom: newZoom, x: nx, y: ny, animated: true, token: token)
    }

    private func retarget(zoom z: Double, x: Double, y: Double, animated: Bool, token: MotionToken) {
        let (bx, by) = clampCenter(x, y, zoom: z)
        if animated && !Motion.reduce {
            zoom.use(token); cx.use(token); cy.use(token)
            zoom.target = z; cx.target = bx; cy.target = by
            setAnimating(true)
        } else {
            if animated && token == .spatial { fadeCamera = true }
            zoom.set(z); cx.set(bx); cy.set(by)
            requestDraw()
        }
    }

    /// Keeps at least part of the image in view.
    private func clampCenter(_ x: Double, _ y: Double, zoom z: Double) -> (Double, Double) {
        let a = contentArea
        let halfW = (sideBySide ? a.width / 2 : a.width) / 2 / z
        let halfH = a.height / 2 / z
        let w = imageSize.width, h = imageSize.height
        let rx = max(w / 2 - halfW, 0) + halfW * 0.6
        let ry = max(h / 2 - halfH, 0) + halfH * 0.6
        return (x.clamped(w / 2 - rx, w / 2 + rx), y.clamped(h / 2 - ry, h / 2 + ry))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let now = CACurrentMediaTime()
        let dt = lastTime == 0 ? 1.0 / 60 : now - lastTime
        lastTime = now
        let reduced = Motion.reduce

        guard palette != nil else { return }
        guard let session else {
            clear()
            setAnimating(false)
            return
        }
        let parallaxOn = session.parallax && session.view == .depth && session.depthRaw != nil && !session.showOriginal
        let next = Presentation(image: session.image.id, view: session.showOriginal ? .original : session.view,
                                compare: session.activeCompare, parallax: parallaxOn, palette: palette,
                                background: session.background, colourMap: session.depthOptions.colorMap)
        let changed = next != presentation || fadeCamera
        fadeCamera = false
        if presentation?.compare != next.compare && (presentation?.compare == .sideBySide || sideBySide), fitMode {
            fit(animated: false)
        }
        if presentation?.parallax != parallaxOn || reduced {
            tiltX.set(0)
            tiltY.set(0)
        }
        if imageID != session.image.id {
            imageID = session.image.id
            lastContent = nil
            transition = nil
            contentKey = ""
            parallax?.reset()
            fit(animated: false)
        }

        zoom.step(dt, reduced: reduced)
        cx.step(dt, reduced: reduced)
        cy.step(dt, reduced: reduced)
        tiltX.step(dt, reduced: reduced)
        tiltY.step(dt, reduced: reduced)

        guard let drawable = currentDrawable, let cb = queue.makeCommandBuffer() else { return }
        let full = CGRect(origin: .zero, size: drawableSize)
        var animating = !(zoom.isSettled && cx.isSettled && cy.isSettled)

        func present() {
            presentation = next
            if fade?.composite(drawable.texture, in: cb, changed: changed, now: now) == true {
                animating = true
            }
            cb.present(drawable)
            cb.commit()
            publishGeometry()
            setAnimating(animating)
        }

        if parallaxOn {
            if parallax == nil { parallax = try? ParallaxRenderer(device: GPU.device, pixelFormat: colorPixelFormat) }
            if let parallax {
                let rect = imageRectDrawable(center: paneCenters()[0])
                parallax.render(session: session, drawable: drawable, commandBuffer: cb, viewport: full,
                                imageRect: rect, tilt: CGPoint(x: tiltX.value, y: tiltY.value),
                                background: palette.canvas, contentHeight: drawableSize.height)
                animating = animating || !(tiltX.isSettled && tiltY.isSettled)
                present()
                return
            }
        }

        // 1. The content for the current view, in image space, with transitions.
        let content = currentContent(session, now: now, reduced: reduced, changed: changed, animating: &animating)

        // 2. Place each pane.
        var out = CIImage(color: palette.canvas).cropped(to: full)
        let centers = paneCenters()
        for (i, center) in centers.enumerated() {
            let t = transform(center: center)
            let imageRect = CGRect(origin: .zero, size: imageSize).applying(t)
            let paneClip: CGRect = centers.count == 2
                ? CGRect(x: i == 0 ? 0 : full.width / 2, y: 0, width: full.width / 2, height: full.height)
                : full
            var paneImage: CIImage
            if centers.count == 2, i == 0 {
                paneImage = sample(session.image.ciImage).transformed(by: t)
            } else {
                paneImage = backdrop(session, transform: t, imageRect: imageRect)
                    .map { sample(content).transformed(by: t).composited(over: $0) } ?? sample(content).transformed(by: t)
                if session.activeCompare == .split {
                    let splitX = imageRect.minX + imageRect.width * session.split
                    let before = sample(session.image.ciImage).transformed(by: t)
                        .cropped(to: CGRect(x: -1e6, y: -1e6, width: splitX + 1e6, height: 2e6))
                    paneImage = before.composited(over: paneImage.cropped(to: CGRect(x: splitX, y: -1e6, width: 2e6, height: 2e6)))
                }
            }
            if session.job != nil {
                paneImage = scanOverlay(over: paneImage, rect: imageRect, now: now, reduced: reduced)
                animating = true
            }
            out = paneImage.cropped(to: paneClip.intersection(imageRect)).composited(over: out)
        }

        let destination = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: cb)
        destination.isFlipped = true
        destination.colorSpace = GPU.srgb
        _ = try? GPU.context.startTask(toRender: out, from: full, to: destination, at: .zero)
        present()
    }

    private func clear() {
        guard let drawable = currentDrawable, let cb = queue.makeCommandBuffer() else { return }
        let destination = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: cb)
        destination.colorSpace = GPU.srgb
        _ = try? GPU.context.startTask(toRender: CIImage(color: palette.canvas), from: CGRect(origin: .zero, size: drawableSize), to: destination, at: .zero)
        cb.present(drawable)
        cb.commit()
    }

    private func sample(_ image: CIImage) -> CIImage {
        zoom.value >= 2 ? image.samplingNearest() : image
    }

    private func imageRectDrawable(center: CGPoint) -> CGRect {
        CGRect(origin: .zero, size: imageSize).applying(transform(center: center))
    }

    /// The image-space picture for the current view. Views without a result show the original,
    /// dimmed slightly, under a one-click button drawn by SwiftUI.
    private func currentContent(_ s: Session, now: CFTimeInterval, reduced: Bool, changed: Bool, animating: inout Bool) -> CIImage {
        let view = s.showOriginal ? .original : s.view
        let image = s.display(view) ?? Processing.affine(s.image.ciImage, scale: 0.55, bias: 0)
        let raw: String
        switch view {
        case .original: raw = "o"
        case .cutout: raw = s.cutoutRaw.map { "c\(ObjectIdentifier($0).hashValue)" } ?? "none"
        case .depth: raw = s.depthRaw.map { "d\(ObjectIdentifier($0).hashValue)" } ?? "none"
        }
        // A change of depth preview (map ↔ text) crossfades instead of wiping.
        let key = "\(view.rawValue)\(view == .depth ? s.depthPreview.rawValue : "")"
        if changed {
            transition = nil
        } else if let previous = lastContent, key == contentKey, raw != rawKey, raw != "none" {
            transition = Reveal(from: previous, start: now,
                                duration: reduced ? Motion.file.base.reducedFade : Motion.file.reveal)
        }
        contentKey = key
        rawKey = raw
        lastContent = image

        guard let tr = transition else { return image }
        let p = min(1, (now - tr.start) / tr.duration)
        if p >= 1 { transition = nil; return image }
        animating = true
        let eased = 1 - pow(1 - p, 3)
        if reduced {
            let f = CIFilter.dissolveTransition()
            f.inputImage = tr.from
            f.targetImage = image
            f.time = Float(eased)
            return f.outputImage ?? image
        } else {
            // A soft edge sweeps from top to bottom, following the scan band's direction.
            let h = imageSize.height
            let band = h * 0.18
            let edge = h + band - eased * (h + 2 * band)
            let g = CIFilter.linearGradient()
            g.point0 = CGPoint(x: 0, y: edge - band / 2)
            g.point1 = CGPoint(x: 0, y: edge + band / 2)
            g.color0 = CIColor(red: 0, green: 0, blue: 0)
            g.color1 = CIColor(red: 1, green: 1, blue: 1)
            let mask = g.outputImage!.cropped(to: image.extent.union(tr.from.extent))
            let f = CIFilter.blendWithMask()
            f.inputImage = image
            f.backgroundImage = tr.from
            f.maskImage = mask
            return f.outputImage ?? image
        }
    }

    /// What shows through transparent pixels.
    private func backdrop(_ s: Session, transform t: CGAffineTransform, imageRect: CGRect) -> CIImage? {
        let view = s.showOriginal ? .original : s.view
        let transparent = view == .cutout
            || (view == .depth && s.depthOptions.subjectOnly && s.depthOptions.subjectBackground == .transparent && s.cutoutRaw != nil)
        guard transparent else { return nil }
        let extent = CGRect(origin: .zero, size: imageSize)
        switch view == .cutout ? s.background : .checkerboard {
        case .checkerboard:
            let c = CIFilter.checkerboardGenerator()
            c.center = .zero
            c.color0 = palette.checkerLight
            c.color1 = palette.checkerDark
            c.width = Float(8 * backing)
            c.sharpness = 1
            return c.outputImage!.cropped(to: imageRect)
        case .preset(let preset):
            if presetBackdropCache?.0 != preset || presetBackdropCache?.1 != extent {
                presetBackdropCache = (preset, extent, Processing.materializeRGBA(Processing.backdrop(preset, extent: extent)))
            }
            return presetBackdropCache!.2.transformed(by: t)
        case .color(let cg):
            return CIImage(color: CIColor(cgColor: cg)).cropped(to: extent).transformed(by: t)
        case .blurred:
            if backdropCache?.0 != s.image.id { backdropCache = (s.image.id, Processing.blurredBackdrop(s.image.ciImage)) }
            return backdropCache!.1.transformed(by: t)
        case .image(let url):
            if userBackdropCache?.0 != url || userBackdropCache?.1 != s.image.id {
                guard let img = s.backgroundImage else { return nil }
                // Aspect-fill the picked image into the frame.
                let scale = max(extent.width / img.extent.width, extent.height / img.extent.height)
                let scaled = img.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let dx = (extent.width - scaled.extent.width) / 2 - scaled.extent.minX
                let dy = (extent.height - scaled.extent.height) / 2 - scaled.extent.minY
                userBackdropCache = (url, s.image.id, scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: extent))
            }
            return userBackdropCache!.2.transformed(by: t)
        }
    }

    /// Dims the image and sweeps a soft accent band over it while a model runs.
    private func scanOverlay(over image: CIImage, rect: CGRect, now: CFTimeInterval, reduced: Bool) -> CIImage {
        if jobStart == nil { jobStart = now }
        let elapsed = now - (jobStart ?? now)
        let m = Motion.file
        if reduced {
            // Reduced motion: a slow breathe of the dim, no travel.
            let breathe = 0.5 - 0.5 * cos(elapsed * 2 * .pi / m.breathe)
            let dim = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.12 + 0.1 * breathe)).cropped(to: rect)
            return dim.composited(over: image)
        }
        let fadeIn = min(1, elapsed / m.base.response)
        let dim = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.18 * fadeIn)).cropped(to: rect)
        let phase = (elapsed / m.scanPeriod).truncatingRemainder(dividingBy: 1)
        let band = max(rect.height * 0.22, 40)
        let y = rect.maxY + band - phase * (rect.height + band * 2)
        let a = palette.accent
        func gradient(_ p0: CGFloat, _ p1: CGFloat, _ a0: CGFloat, _ a1: CGFloat) -> CIImage {
            let g = CIFilter.linearGradient()
            g.point0 = CGPoint(x: 0, y: p0)
            g.point1 = CGPoint(x: 0, y: p1)
            g.color0 = CIColor(red: a.red, green: a.green, blue: a.blue, alpha: a0)
            g.color1 = CIColor(red: a.red, green: a.green, blue: a.blue, alpha: a1)
            return g.outputImage!
        }
        let strength = 0.32 * fadeIn
        let lower = gradient(y - band, y, 0, strength).cropped(to: CGRect(x: rect.minX, y: y - band, width: rect.width, height: band))
        let upper = gradient(y, y + band * 0.35, strength, 0).cropped(to: CGRect(x: rect.minX, y: y, width: rect.width, height: band * 0.35))
        let line = CIImage(color: CIColor(red: a.red, green: a.green, blue: a.blue, alpha: 0.9 * fadeIn))
            .cropped(to: CGRect(x: rect.minX, y: y - 0.75 * backing, width: rect.width, height: 1.5 * backing))
        return line.composited(over: upper.composited(over: lower.composited(over: dim.composited(over: image)))).cropped(to: image.extent.union(rect))
    }

    func jobChanged(running: Bool) {
        if running {
            if jobStart == nil { jobStart = CACurrentMediaTime() }
            setAnimating(true)
        } else {
            jobStart = nil
            requestDraw()
        }
    }

    // MARK: Publishing geometry

    private func publishGeometry() {
        guard let state else { return }
        let b = backing
        let H = drawableSize.height
        func toView(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX / b, y: (H - r.maxY) / b, width: r.width / b, height: r.height / b)
        }
        let centers = paneCenters()
        let main = toView(imageRectDrawable(center: centers.last!))
        let second = centers.count == 2 ? toView(imageRectDrawable(center: centers[0])) : .zero
        if !state.imageRect.isApproximately(main) { state.imageRect = main }
        if !state.secondaryRect.isApproximately(second) { state.secondaryRect = second }
        let z = zoom.value
        if abs(state.zoom - z) > 0.0005 {
            state.zoom = z
            if !fitMode { state.zoomChanged = Date() }
        }
        if state.isFit != fitMode { state.isFit = fitMode }
    }

    // MARK: Input

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    private func drawablePoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x * backing, y: p.y * backing)
    }

    override func scrollWheel(with event: NSEvent) {
        guard session != nil else { return }
        let anchor = drawablePoint(event)
        if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
            // Trackpad: two-finger scroll pans, 1:1.
            fitMode = false
            let dx = -event.scrollingDeltaX * backing / zoom.value
            let dy = event.scrollingDeltaY * backing / zoom.value
            let (x, y) = clampCenter(cx.target + dx, cy.target + dy, zoom: zoom.target)
            cx.set(x); cy.set(y); zoom.set(zoom.target)
            requestDraw()
        } else {
            // Mouse wheel (or Cmd + trackpad scroll): zoom around the cursor.
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.08
            zoom(by: exp(delta), around: anchor, token: .snap)
        }
    }

    override func magnify(with event: NSEvent) {
        guard session != nil else { return }
        zoom(by: 1 + event.magnification, around: drawablePoint(event), token: .snap)
    }

    override func smartMagnify(with event: NSEvent) {
        toggleFit(around: drawablePoint(event))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard session != nil else { return }
        if event.clickCount == 2 {
            toggleFit(around: drawablePoint(event))
            return
        }
        if let s = session, let p = imagePoint(drawablePoint(event)), textHit(s, p) {
            textDrag = (p, s.depthText.center)
            NSCursor.closedHand.push()
            return
        }
        dragOrigin = (event.locationInWindow, cx.value, cy.value)
        NSCursor.closedHand.push()
    }

    /// The image pixel under a drawable point, in the result pane (y up).
    private func imagePoint(_ p: CGPoint) -> CGPoint? {
        guard let center = paneCenters().last else { return nil }
        return CGPoint(x: (p.x - center.x) / zoom.value + cx.value, y: (p.y - center.y) / zoom.value + cy.value)
    }

    private func textHit(_ s: Session, _ p: CGPoint) -> Bool {
        guard s.view == .depth, s.depthPreview == .text, !s.showOriginal, s.depthRaw != nil, let r = s.textRect else { return false }
        return r.insetBy(dx: -8 * backing / zoom.value, dy: -8 * backing / zoom.value).contains(p)
    }

    override func mouseDragged(with event: NSEvent) {
        if let drag = textDrag, let s = session, let p = imagePoint(drawablePoint(event)) {
            let size = imageSize
            s.depthText.center = CGPoint(x: (drag.center.x + (p.x - drag.start.x) / size.width).clamped(0, 1),
                                         y: (drag.center.y + (p.y - drag.start.y) / size.height).clamped(0, 1))
            requestDraw()
            return
        }
        guard let (origin, x0, y0) = dragOrigin else { return }
        fitMode = false
        let dx = (event.locationInWindow.x - origin.x) * backing / zoom.value
        let dy = (event.locationInWindow.y - origin.y) * backing / zoom.value
        let (x, y) = clampCenter(x0 - dx, y0 - dy, zoom: zoom.target)
        cx.set(x); cy.set(y); zoom.set(zoom.value)
        requestDraw()
    }

    override func mouseUp(with event: NSEvent) {
        if dragOrigin != nil || textDrag != nil { NSCursor.pop() }
        dragOrigin = nil
        textDrag = nil
    }

    private func toggleFit(around p: CGPoint) {
        if fitMode || abs(zoom.target - fitZoom()) < 0.001 {
            zoom(by: 1 / zoom.target, around: p, token: .spatial)
        } else {
            fit(animated: true)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        guard let session, let state else { return }
        let p = drawablePoint(event)
        // Parallax follows the pointer on a spring.
        if session.parallax && session.view == .depth && !Motion.reduce {
            let a = contentArea
            tiltX.target = Double((p.x - a.midX) / a.width).clamped(-0.5, 0.5) * 2
            tiltY.target = Double((p.y - a.midY) / a.height).clamped(-0.5, 0.5) * -2
            setAnimating(true)
        }
        // The depth-preview text can be grabbed.
        if textDrag == nil, dragOrigin == nil, session.depthPreview == .text, session.view == .depth {
            if let ip = imagePoint(p), textHit(session, ip) { NSCursor.openHand.set() } else { NSCursor.arrow.set() }
        }
        // Inspector: value under the pointer.
        let center = paneCenters().last!
        let ix = (p.x - center.x) / zoom.value + cx.value
        let iy = (p.y - center.y) / zoom.value + cy.value
        let viewPoint = CGPoint(x: p.x / backing, y: (drawableSize.height - p.y) / backing)
        let inside = ix >= 0 && iy >= 0 && ix < imageSize.width && iy < imageSize.height
        if inside, session.view != .original, !session.showOriginal, session.hasResult(session.view), !session.parallax || session.view != .depth {
            let value = session.inspect(at: CGPoint(x: ix, y: iy))
            state.probe = .init(point: viewPoint, pixel: CGPoint(x: floor(ix), y: floor(imageSize.height - iy)), value: value)
        } else if state.probe != nil {
            state.probe = nil
        }
    }

    override func mouseExited(with event: NSEvent) {
        state?.probe = nil
        tiltX.target = 0
        tiltY.target = 0
        setAnimating(true)
    }

    // MARK: Drag and drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        imageURLs(sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = imageURLs(sender)
        guard !urls.isEmpty else { return false }
        onDrop?(urls)
        return true
    }

    private func imageURLs(_ info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter(ImageLoader.isSupported)
    }
}

extension CGRect {
    func isApproximately(_ o: CGRect) -> Bool {
        abs(minX - o.minX) < 0.25 && abs(minY - o.minY) < 0.25 && abs(width - o.width) < 0.25 && abs(height - o.height) < 0.25
    }
}
