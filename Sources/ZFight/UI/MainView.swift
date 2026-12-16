import SwiftUI
import UniformTypeIdentifiers

/// The main window: a large canvas in the middle, a slim options panel on the right,
/// and a thin translucent bar on top. With no image, the canvas is a drop zone.
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Environment(CanvasState.self) private var canvas
    @Environment(\.theme) private var theme
    @ViewState private var dropTargeted = false

    var body: some View {
        let panelOpen = app.session != nil && app.settings.stored.panelOpen
        ZStack(alignment: .top) {
            theme.colors.canvas.ignoresSafeArea()

            HStack(spacing: 0) {
                ZStack {
                    if let session = app.session {
                        CanvasArea(session: session)
                            .transition(.opacity)
                    } else {
                        StartScreen(dropTargeted: dropTargeted)
                            .transition(Motion.presence(anchor: .center))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if panelOpen, let session = app.session {
                    ToolPanel(session: session, tool: session.view.tool)
                        .frame(width: theme.layout.panelWidth)
                        .transition(Motion.reduce ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .ignoresSafeArea()

            TopBar()

            ToastStack()
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, theme.spacing.xl + (app.runtime.loaded.isEmpty ? 0 : theme.spacing.xxl))
                .padding(.horizontal, theme.spacing.m)
                .padding(.trailing, panelOpen ? theme.layout.panelWidth : 0)
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .animation(Motion.base, value: dropTargeted)
        .menuLayer(app.menu)
        .onChange(of: app.session?.image.id) { app.menu.close() }
        .onChange(of: app.session?.view.tool) { app.menu.close() }
        .onChange(of: panelOpen) { app.menu.close() }
        .confirmations(in: .main)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            Task { @MainActor in
                if ImageLoader.isSupported(url) { app.open(url) }
                else { app.show(Toast(kind: .error, message: ImageLoadError.unsupported(url.lastPathComponent).localizedDescription, duration: 5)) }
            }
        }
        return true
    }
}

/// The canvas plus everything that sits on it in context.
struct CanvasArea: View {
    let session: Session
    @Environment(AppModel.self) private var app
    @Environment(CanvasState.self) private var canvas
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            CanvasView(session: session)

            if session.activeCompare == .split {
                SplitHandle(session: session)
            }
            if session.activeCompare == .sideBySide {
                SideBySideLabels().transition(.opacity)
            }

            if let probe = canvas.probe, let value = probe.value, session.job == nil, !session.showOriginal,
               session.view != .original, !(session.view == .depth && session.parallax) {
                ProbeTag(probe: probe, value: value, view: session.view)
            }

            // One-click button for views without a result yet.
            if let tool = session.view.tool, !session.hasResult(session.view), session.job?.tool != tool, app.consent == nil {
                EmptyResultCard(tool: tool)
                    .transition(Motion.presence(anchor: .center))
            }

            if let consent = app.consent {
                ConsentCard(request: consent)
                    .transition(Motion.presence(from: .bottom, anchor: .bottom))
            }

            VStack {
                Spacer()
                if let job = session.job {
                    JobCard(job: job)
                        .transition(Motion.presence(from: .bottom, anchor: .bottom))
                }
            }
            .padding(.bottom, 64)

            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    StatusChip()
                    Spacer()
                    ZoomChip()
                }
            }
            .padding(14)
        }
        .clipped()
        .animation(Motion.base, value: session.activeCompare)
        .onChange(of: session.view) { canvas.probe = nil }
        .onChange(of: session.activeCompare) { canvas.probe = nil }
        .animation(Motion.base, value: session.job?.id)
        .animation(Motion.base, value: app.consent?.id)
        .animation(Motion.base, value: session.hasResult(session.view))
        .animation(Motion.base, value: session.view)
    }
}

struct SideBySideLabels: View {
    @Environment(CanvasState.self) private var canvas
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geo in
            let top = theme.layout.topBar + theme.spacing.l
            let y = max(top, min(geo.size.height / 2, canvas.imageRect.minY - theme.spacing.l))
            HStack(spacing: 0) {
                label("Original")
                label("Result")
            }
            .position(x: geo.size.width / 2, y: y)
        }
        .allowsHitTesting(false)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(theme.font(.caption))
            .foregroundStyle(theme.colors.textSecondary)
            .padding(.horizontal, theme.spacing.s).padding(.vertical, theme.spacing.xs)
            .surface(theme, radius: theme.radii.chip)
            .frame(maxWidth: .infinity)
    }
}
