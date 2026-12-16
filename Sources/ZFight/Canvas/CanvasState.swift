import CoreGraphics
import Foundation
import Observation

/// Live canvas facts that SwiftUI overlays need (image frame, zoom, inspector value).
/// Written by the canvas view on the main thread, only when something actually changes.
@Observable
@MainActor
final class CanvasState {
    /// The image's frame in canvas points (top-left origin), for overlays such as the split handle.
    var imageRect: CGRect = .zero
    /// Second frame, in side-by-side mode.
    var secondaryRect: CGRect = .zero
    /// 1 = one image pixel per screen pixel.
    var zoom: Double = 1
    var zoomChanged = Date.distantPast
    var isFit = true

    struct Probe: Equatable {
        var point: CGPoint   // canvas points
        var pixel: CGPoint   // image pixels, top-left origin
        var value: Double?
    }
    var probe: Probe?

    /// Commands from menus and shortcuts, handled by the canvas view.
    @ObservationIgnored weak var view: CanvasMTKView?

    func fit() { view?.fit(animated: true) }
    func actualSize() { view?.setZoom(1, animated: true) }
    func zoomIn() { view?.zoomStep(1) }
    func zoomOut() { view?.zoomStep(-1) }
}
