import SwiftUI

/// The slim, translucent bar across the top: file name, the view switcher, and a few actions.
struct TopBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geo in
            bar(maxTitleWidth: geo.size.width / 2 - theme.layout.trafficLightInset
                - theme.layout.panelWidth / 2 - theme.spacing.l)
        }
        .frame(height: theme.layout.topBar)
        .ignoresSafeArea()
    }

    private func bar(maxTitleWidth: CGFloat) -> some View {
        HStack(spacing: theme.spacing.m) {
            Color.clear.frame(width: theme.layout.trafficLightInset - theme.spacing.m, height: 1)

            if let s = app.session {
                VStack(alignment: .leading, spacing: 0) {
                    Text(s.image.name)
                        .font(theme.font(.headline))
                        .foregroundStyle(theme.colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(sizeLabel(s))
                        .lineLimit(1)
                        .help(sizeLabel(s))
                        .font(theme.font(.caption))
                        .foregroundStyle(theme.colors.textTertiary)
                }
                .frame(maxWidth: 220, alignment: .leading)
                .frame(maxWidth: maxTitleWidth, alignment: .leading)
                .transition(Motion.presence(from: .leading))
            } else {
                Text("ZFight")
                    .font(theme.font(.headline))
                    .foregroundStyle(theme.colors.textSecondary)
            }

            Spacer(minLength: theme.spacing.m)

            HStack(spacing: theme.spacing.s) {
                if let s = app.session {
                    CompareButton(session: s)
                    if s.currentOutput != nil {
                        IconButton(symbol: "doc.on.doc", help: "Copy \(s.currentOutput?.title.lowercased() ?? "") (⌘C)") { app.copyCurrent() }
                            .transition(Motion.presence(anchor: .trailing))
                    }
                    if !s.availableOutputs.isEmpty {
                        Button { app.exportAll() } label: {
                            Label("Export", systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(ZButtonStyle(kind: .primary, compact: true))
                        .help("Export all results (⇧⌘S)")
                        .transition(Motion.presence(anchor: .trailing))
                        .shake(app.shakeTrigger)
                    }
                    IconButton(symbol: "sidebar.right", help: "Options panel (⌥⌘I)", active: app.settings.stored.panelOpen) {
                        app.togglePanel()
                    }
                }
            }
        }
        .padding(.horizontal, theme.spacing.m)
        .frame(height: theme.layout.topBar)
        .overlay {
            if let s = app.session {
                ViewSwitcher(session: s)
                    .transition(Motion.presence(from: .top, anchor: .top))
            }
        }
        .background {
            if app.session != nil {
                Rectangle().fill(.ultraThinMaterial)
                    .overlay(theme.colors.window.opacity(0.55))
                    .overlay(alignment: .bottom) { theme.colors.hairline.frame(height: 1) }
                    .transition(.opacity)
            }
        }
        .gesture(WindowDragGesture())
        .allowsWindowActivationEvents(true)
        .ignoresSafeArea()
        .animation(Motion.base, value: app.session?.image.id)
        .animation(Motion.base, value: app.session?.availableOutputs.isEmpty)
        .animation(Motion.base, value: app.session?.currentOutput)
    }

    private func sizeLabel(_ s: Session) -> String {
        let full = s.image.fullSize
        var text = Format.size(Int(full.width), Int(full.height))
        if s.image.isReduced { text += " · working copy \(Format.size(s.image.cgImage.width, s.image.cgImage.height))" }
        return text
    }
}

struct ViewSwitcher: View {
    let session: Session
    @Environment(AppModel.self) private var app

    var body: some View {
        SegmentedControl(
            items: ViewKind.allCases.map { ($0, $0.title) },
            selection: Binding(get: { session.view }, set: { app.setView($0) }),
            pulse: app.finishedPulse,
            dimmed: { !session.hasResult($0) })
        .help("Switch view (1–4). Hold Space to see the original.")
    }
}

struct CompareButton: View {
    let session: Session
    @Environment(AppModel.self) private var app

    var body: some View {
        IconButton(symbol: session.compare == .sideBySide ? "rectangle.split.2x1" : "square.split.2x1",
                   help: "Compare with the original", active: session.compare != .off || app.menu.trigger == .compare) {
            let modes = CompareMode.allCases
            app.menu.toggle(.compare, items: modes.map { mode in
                AnchoredMenu.Item(title: mode.title, detail: detail(mode)) {
                    animate(.spatial) { session.compare = mode }
                }
            }, selected: modes.firstIndex(of: session.compare) ?? 0)
        }
        .menuAnchor(.compare)
    }

    private func detail(_ mode: CompareMode) -> String? {
        switch mode {
        case .off: "Hold Space to peek at the original"
        case .split: "Drag the divider (\\)"
        case .sideBySide: "Original and result together"
        }
    }
}
