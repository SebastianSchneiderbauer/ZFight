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
                    ToolPanel(session: session)
                        .frame(width: theme.layout.panelWidth)
                        .transition(Motion.reduce ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .ignoresSafeArea()

            TopBar()

            ToastStack()
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 20)
                .padding(.trailing, panelOpen ? theme.layout.panelWidth : 0)
        }
        .frame(minWidth: 760, minHeight: 520)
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

            if session.compare == .split, session.view != .original, session.hasResult(session.view), !session.showOriginal,
               !(session.parallax && session.view == .depth) {
                SplitHandle(session: session)
            }
            if session.compare == .sideBySide, session.view != .original, session.hasResult(session.view) {
                SideBySideLabels()
            }

            if let probe = canvas.probe, let value = probe.value, session.job == nil {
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
        ZStack(alignment: .topLeading) {
            label("Original", rect: canvas.secondaryRect)
            label("Result", rect: canvas.imageRect)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func label(_ text: String, rect: CGRect) -> some View {
        Text(text)
            .font(theme.font(.caption))
            .foregroundStyle(theme.colors.textSecondary)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .surface(theme, radius: 8)
            .position(x: rect.midX, y: max(rect.minY - 16, 60))
    }
}
