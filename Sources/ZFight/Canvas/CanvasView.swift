import SwiftUI

/// Hosts the Metal canvas and keeps it in step with the session.
struct CanvasView: NSViewRepresentable {
    let session: Session
    @Environment(AppModel.self) private var app
    @Environment(CanvasState.self) private var state
    @Environment(\.theme) private var theme

    func makeNSView(context: Context) -> CanvasMTKView {
        let view = CanvasMTKView()
        view.state = state
        state.view = view
        return view
    }

    func updateNSView(_ view: CanvasMTKView, context: Context) {
        // Reading these registers observation, so any change redraws the canvas.
        _ = session.revision
        _ = session.view
        _ = session.compare
        _ = session.split
        _ = session.showOriginal
        _ = session.parallax
        _ = session.background
        _ = session.backgroundImage
        let running = session.job != nil

        view.session = session
        view.onDrop = { urls in if let url = urls.first { app.open(url) } }
        view.topInset = theme.layout.topBar
        view.palette = CanvasMTKView.Palette(
            canvas: ciColor(theme.colors.canvas),
            checkerLight: ciColor(theme.colors.checkerLight),
            checkerDark: ciColor(theme.colors.checkerDark),
            accent: ciColor(theme.colors.accent))
        view.jobChanged(running: running)
        view.requestDraw()
    }

    private func ciColor(_ c: Color) -> CIColor {
        let (r, g, b, a) = c.srgbComponents
        return CIColor(red: r, green: g, blue: b, alpha: a, colorSpace: GPU.srgb) ?? CIColor(red: r, green: g, blue: b)
    }
}
