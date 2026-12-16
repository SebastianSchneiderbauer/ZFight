import SwiftUI

// MARK: - Compare divider

struct SplitHandle: View {
    let session: Session
    @Environment(CanvasState.self) private var canvas
    @Environment(\.theme) private var theme
    @ViewState private var dragging = false

    var body: some View {
        let r = canvas.imageRect
        GeometryReader { geo in
            let inset = theme.spacing.l
            let top = theme.layout.topBar
            let limit = geo.size.width - inset
            let x = (r.minX + r.width * session.split).clamped(inset, limit)
            let y = r.midY.clamped(top + inset, geo.size.height - inset)
            let visible = r.intersection(CGRect(origin: .zero, size: geo.size))
            let c = theme.colors
            if !visible.isNull {
                Rectangle().fill(c.knob.opacity(0.9))
                    .frame(width: 1.5, height: visible.height)
                    .shadow(color: c.ink.opacity(0.4), radius: 2)
                    .position(x: r.minX + r.width * session.split, y: visible.midY)
                Circle().fill(c.surfaceRaised)
                    .overlay(Image(systemName: "arrow.left.and.right")
                        .font(theme.font(.caption)).foregroundStyle(c.textPrimary))
                    .frame(width: 28, height: 28)
                    .scaleEffect(dragging && !Motion.reduce ? 1.12 : 1)
                    .animation(Motion.snap, value: dragging)
                    .shadow(color: c.shadow, radius: theme.spacing.xs, y: 1)
                    .position(x: x, y: y)
                Text("Original").font(theme.font(.caption)).foregroundStyle(c.textPrimary)
                    .padding(.horizontal, theme.spacing.s).padding(.vertical, theme.spacing.xxs)
                    .background(Capsule().fill(c.surfaceRaised))
                    .position(x: x - theme.spacing.xxl, y: max(top, visible.minY) + inset)
                    .opacity(x - visible.minX > theme.spacing.xxl * 2 ? 1 : 0)
                    .animation(Motion.snap, value: x - visible.minX > theme.spacing.xxl * 2)
                    .allowsHitTesting(false)
                Color.clear
                    .frame(width: theme.spacing.xl, height: max(visible.height, inset * 2))
                    .contentShape(Rectangle())
                    .position(x: x, y: visible.midY)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("canvasOverlay"))
                        .onChanged { g in
                            dragging = true
                            session.split = ((g.location.x - r.minX) / max(1, r.width)).clamped(0, 1)
                        }
                        .onEnded { _ in dragging = false })
                    .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            }
        }
        .coordinateSpace(name: "canvasOverlay")
        .transition(.opacity)
        .accessibilityElement()
        .accessibilityLabel("Compare divider")
        .accessibilityValue("\(Int(session.split * 100)) percent")
        .accessibilityAdjustableAction { d in
            session.split = (session.split + (d == .increment ? 0.05 : -0.05)).clamped(0, 1)
        }
    }
}

// MARK: - Inspector

struct ProbeTag: View {
    let probe: CanvasState.Probe
    let value: Double
    let view: ViewKind
    @Environment(\.theme) private var theme

    var body: some View {
        let label = view == .depth ? "Depth" : "Alpha"
        GeometryReader { geo in
            HStack(spacing: theme.spacing.xs) {
                Text(label).foregroundStyle(theme.colors.textTertiary)
                Text(String(format: "%.3f", value)).foregroundStyle(theme.colors.textPrimary)
                Text("\(Int((value * 255).rounded()))").foregroundStyle(theme.colors.textTertiary)
            }
            .font(theme.font(.mono))
            .padding(.horizontal, theme.spacing.s).padding(.vertical, theme.spacing.xs)
            .surface(theme, radius: theme.radii.control)
            .fixedSize()
            .position(x: (probe.point.x + 64).clamped(72, geo.size.width - 72),
                      y: min(geo.size.height - theme.spacing.l, probe.point.y + theme.spacing.xl))
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Empty result

struct EmptyResultCard: View {
    let tool: Tool
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: theme.spacing.m) {
            Text(tool == .cutout ? "No cutout yet" : "No depth map yet")
                .font(theme.font(.headline))
                .foregroundStyle(theme.colors.textPrimary)
            Button { app.run(tool) } label: {
                HStack(spacing: 8) {
                    Text(tool.title)
                    Text(tool == .cutout ? "B" : "D").opacity(0.7)
                }
            }
            .buttonStyle(ZButtonStyle(kind: .primary))
            .keyboardShortcut(.defaultAction)
        }
        .padding(theme.spacing.l)
        .surface(theme)
    }
}

// MARK: - Download consent

struct ConsentCard: View {
    let request: ConsentRequest
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let m = request.model
        VStack(alignment: .leading, spacing: theme.spacing.m) {
            Text("\(m.quality.title) quality needs a one-time download")
                .font(theme.font(.headline))
                .foregroundStyle(theme.colors.textPrimary)
            VStack(alignment: .leading, spacing: 4) {
                row("Model", m.name)
                row("Size", Format.bytes(m.bytes))
                row("Licence", m.licence)
                row("From", "huggingface.co/\(m.repo)")
            }
            if m.nonCommercial {
                Label("Non-commercial use only", systemImage: "exclamationmark.triangle")
                    .font(theme.font(.caption))
                    .foregroundStyle(theme.colors.warning)
            }
            Text("It downloads once, is checked against its checksum, and then runs offline on this Mac. Your image never leaves it.")
                .font(theme.font(.caption))
                .foregroundStyle(theme.colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: theme.spacing.s) {
                if request.tool == .cutout {
                    Button("Use built-in instead") { app.declineDownload(useBuiltIn: true) }
                        .buttonStyle(ZButtonStyle(kind: .quiet))
                }
                Spacer()
                Button("Not now") { app.declineDownload() }
                    .buttonStyle(ZButtonStyle(kind: .secondary))
                    .keyboardShortcut(.cancelAction)
                Button("Download and run") { app.approveDownload() }
                    .buttonStyle(ZButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(theme.spacing.l)
        .frame(width: 460)
        .surface(theme)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).foregroundStyle(theme.colors.textTertiary).frame(width: 64, alignment: .leading)
            Text(v).foregroundStyle(theme.colors.textPrimary).textSelection(.enabled)
        }
        .font(theme.font(.body))
    }
}

// MARK: - Running job

struct JobCard: View {
    let job: Job
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            HStack(spacing: theme.spacing.m) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(theme.font(.label)).foregroundStyle(theme.colors.textPrimary)
                        .contentTransition(.opacity)
                    Text(subtitle(now: context.date)).font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
                        .monospacedDigit()
                    ProgressTrack(fraction: fraction(now: context.date))
                        .frame(width: 220, height: 3)
                }
                Button("Cancel") { app.cancelJob() }
                    .buttonStyle(ZButtonStyle(kind: .secondary, compact: true))
                    .help("Cancel (Esc)")
            }
            .padding(.horizontal, theme.spacing.l)
            .padding(.vertical, theme.spacing.m)
            .surface(theme, radius: theme.radii.card)
        }
        .animation(Motion.base, value: job.stage)
    }

    private var title: String {
        switch job.stage {
        case .downloading: "Downloading \(job.modelName)"
        case .loadingModel: "Loading model"
        case .running: job.tool == .cutout ? "Removing background" : "Generating depth map"
        }
    }

    private func subtitle(now: Date) -> String {
        switch job.stage {
        case .downloading(let p):
            return "\(Int(p * 100)) % · runs right after"
        case .loadingModel:
            return "\(job.modelName) · first run takes a little longer"
        case .running:
            let elapsed = now.timeIntervalSince(job.started)
            var parts = [job.modelName]
            if let d = job.device { parts.append(d) }
            if let e = job.estimate, e >= 5 {
                let left = max(0, e - elapsed)
                parts.append(left > 1 ? "about \(Format.seconds(left)) left" : "almost done")
            }
            return parts.joined(separator: " · ")
        }
    }

    private func fraction(now: Date) -> Double? {
        switch job.stage {
        case .downloading(let p): return p
        case .loadingModel: return nil
        case .running:
            guard let e = job.estimate, e >= 3 else { return nil }
            // Eases towards 95 % so it never sits at "done" while still working.
            let t = now.timeIntervalSince(job.started) / e
            return min(0.95, 1 - exp(-t * 1.6))
        }
    }
}

/// Determinate when a fraction is known; otherwise a soft travelling highlight.
struct ProgressTrack: View {
    let fraction: Double?
    @Environment(\.theme) private var theme
    @ViewState private var phase = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.colors.controlFillPressed)
                if let f = fraction {
                    Capsule().fill(theme.colors.accent).scaleEffect(x: f.clamped(0, 1), anchor: .leading)
                        .animation(Motion.base, value: f)
                } else {
                    Capsule().fill(theme.colors.accent.opacity(0.8))
                        .frame(width: geo.size.width * 0.3)
                        .offset(x: Motion.reduce ? geo.size.width * 0.35 : (phase ? geo.size.width * 0.7 : 0))
                        .opacity(Motion.reduce ? (phase ? 0.4 : 1) : 1)
                        .onAppear {
                            withAnimation(Motion.breathe) { phase = true }
                        }
                }
            }
        }
        .clipShape(Capsule())
    }
}

// MARK: - Loaded models (only shown when something is loaded)

struct StatusChip: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @ViewState private var open = false

    var body: some View {
        let loaded = app.runtime.loaded
        ZStack {
            if !loaded.isEmpty {
                Button { animate(.base) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Circle().fill(loaded.contains { $0.busy } ? theme.colors.accent : theme.colors.success)
                            .frame(width: 6, height: 6)
                        Text(loaded.count == 1 ? loaded[0].name : "\(loaded.count) models")
                        Text(Format.memory(app.runtime.totalMemory)).foregroundStyle(theme.colors.textTertiary)
                    }
                    .font(theme.font(.caption))
                    .foregroundStyle(theme.colors.textSecondary)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .surface(theme, radius: 12)
                }
                .buttonStyle(PressScaleStyle())
                .help("Loaded models and their memory. Unload all with ⇧⌘U.")
                .popover(isPresented: $open, arrowEdge: .top) {
                    LoadedModelsPopover(close: { open = false }).environment(app).environment(\.theme, theme)
                }
                .transition(Motion.presence(from: .bottom, anchor: .bottomLeading))
            }
        }
        .animation(Motion.base, value: loaded.count)
    }
}

struct LoadedModelsPopover: View {
    let close: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.m) {
            Text("Loaded models").font(theme.font(.headline)).foregroundStyle(theme.colors.textPrimary)
            ForEach(app.runtime.loaded) { m in
                HStack(spacing: theme.spacing.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.name).font(theme.font(.body)).foregroundStyle(theme.colors.textPrimary)
                        Text("\(Format.memory(m.memory)) · \(m.device)\(m.busy ? " · running" : "")")
                            .font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
                    }
                    Spacer()
                    IconButton(symbol: app.runtime.isPinned(m.id) ? "pin.fill" : "pin",
                               help: app.runtime.isPinned(m.id) ? "Unpin" : "Keep loaded (pin)",
                               active: app.runtime.isPinned(m.id)) { app.runtime.togglePin(m.id) }
                    Button("Unload") { close(); app.unload(m.id) }
                        .buttonStyle(ZButtonStyle(kind: .secondary, compact: true))
                }
                .transition(Motion.presence(from: .trailing))
            }
            HStack {
                Text(idleText).font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
                Spacer()
                Button("Unload all") { close(); app.unloadAll() }
                    .buttonStyle(ZButtonStyle(kind: .quiet, compact: true))
            }
        }
        .padding(theme.spacing.l)
        .frame(width: 320)
        .animation(Motion.base, value: app.runtime.loaded.map(\.id))
    }

    private var idleText: String {
        switch app.settings.stored.idlePolicy {
        case .afterMinutes: "Unloads after \(app.settings.stored.idleMinutes) min idle"
        case .afterEachJob: "Unloads after each job"
        case .keepLoaded: "Stays loaded until quit"
        }
    }
}

struct ZoomChip: View {
    @Environment(CanvasState.self) private var canvas
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.4)) { ctx in
            let visible = ctx.date.timeIntervalSince(canvas.zoomChanged) < 1.2
            ZStack {
                if visible {
                    Text("\(Int((canvas.zoom * 100).rounded())) %")
                        .font(theme.font(.mono))
                        .foregroundStyle(theme.colors.textSecondary)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .surface(theme, radius: 12)
                        .transition(Motion.presence(from: .bottom, anchor: .bottomTrailing))
                }
            }
            .animation(Motion.base, value: visible)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Toasts

struct ToastStack: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: theme.spacing.s) {
            ForEach(app.toasts) { toast in
                ToastView(toast: toast)
                    .transition(Motion.presence(from: .bottom, anchor: .bottom))
            }
        }
        .frame(maxWidth: 520)
    }
}

struct ToastView: View {
    let toast: Toast
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: theme.spacing.m) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .modifier(Hop(trigger: toast.kind == .success))
            Text(toast.message)
                .font(theme.font(.body))
                .foregroundStyle(theme.colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ForEach(toast.actions) { action in
                Button(action.title) {
                    app.dismiss(toast)
                    action.run()
                }
                .buttonStyle(ZButtonStyle(kind: .secondary, compact: true))
            }
            if toast.duration == nil || !toast.actions.isEmpty {
                Button { app.dismiss(toast) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(ZButtonStyle(kind: .quiet, compact: true))
                    .help("Dismiss")
            }
        }
        .padding(.horizontal, theme.spacing.l)
        .padding(.vertical, theme.spacing.m)
        .surface(theme)
    }

    private var icon: String {
        switch toast.kind {
        case .info: "info.circle"
        case .success: "checkmark.circle.fill"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch toast.kind {
        case .info: theme.colors.textSecondary
        case .success: theme.colors.success
        case .error: theme.colors.danger
        }
    }
}

// MARK: - Blocking decision

extension View {
    func confirmations(in host: AppModel.Host) -> some View {
        modifier(ConfirmationHost(host: host))
    }
}

private struct ConfirmationHost: ViewModifier {
    let host: AppModel.Host
    @Environment(AppModel.self) private var app

    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let request = app.confirmations[host]
        content
            .disabled(request != nil)
            .accessibilityHidden(request != nil)
            .overlay {
                if let request {
                    theme.colors.scrim.ignoresSafeArea()
                        .onTapGesture { animate(.base) { app.confirmations[host] = nil } }
                        .transition(.opacity)
                    ConfirmDialog(host: host, request: request)
                        .transition(Motion.presence())
                }
            }
            .onDisappear { app.confirmations[host] = nil }
    }
}

struct ConfirmDialog: View {
    let host: AppModel.Host
    let request: ConfirmRequest
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @FocusState private var cancelFocused: Bool

    var body: some View {
        @Bindable var app = app
        VStack(alignment: .leading, spacing: theme.spacing.m) {
            Text(request.title).font(theme.font(.headline)).foregroundStyle(theme.colors.textPrimary)
            Text(request.message).font(theme.font(.body)).foregroundStyle(theme.colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let toggle = request.toggle {
                ZToggle(title: toggle.title, isOn: $app.confirmToggle)
            }
            HStack(spacing: theme.spacing.s) {
                Spacer()
                ForEach(request.buttons) { b in
                    let button = Button(b.title) { close(b) }
                        .buttonStyle(ZButtonStyle(kind: kind(b.role)))
                    if b.role == .cancel {
                        button.keyboardShortcut(.cancelAction).focused($cancelFocused)
                    } else if b.role == .destructive || b.role == .primary {
                        button.keyboardShortcut(.defaultAction)
                    } else {
                        button
                    }
                }
            }
        }
        .padding(theme.spacing.xl)
        .frame(width: 440)
        .surface(theme, radius: theme.radii.panel)
        .onAppear { cancelFocused = true }
    }

    private func kind(_ role: ConfirmRequest.Button.Role) -> ButtonKind {
        switch role {
        case .primary: .primary
        case .destructive: .destructive
        case .cancel: .quiet
        case .normal: .secondary
        }
    }

    private func close(_ button: ConfirmRequest.Button?) {
        guard app.confirmations[host]?.id == request.id else { return }
        animate(.base) { app.confirmations[host] = nil }
        button?.run()
    }
}
