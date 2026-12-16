import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The slim panel on the right. It shows the options for the tool behind the current view;
/// everything here also works from the keyboard and menus with the panel closed.
struct ToolPanel: View {
    let session: Session
    let tool: Tool?
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            ZStack(alignment: .topLeading) {
                switch tool {
                case .none:
                    OverviewSection(session: session).transition(Motion.section(distance: theme.spacing.s))
                case .cutout:
                    CutoutSection(session: session).transition(Motion.section(distance: theme.spacing.s))
                case .depth:
                    DepthSection(session: session).transition(Motion.section(distance: theme.spacing.s))
                }
            }
            .padding(.horizontal, theme.spacing.l)
            .padding(.top, theme.layout.topBar + theme.spacing.l)
            .padding(.bottom, theme.spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: theme.radii.panel, bottomLeadingRadius: theme.radii.panel, style: .continuous)
                .fill(theme.colors.surface)
                .overlay(alignment: .leading) { theme.colors.hairline.frame(width: 1) }
                .ignoresSafeArea()
        }
        .animation(Motion.base, value: tool)
    }
}

// MARK: - Original view

private struct OverviewSection: View {
    let session: Session
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.l) {
            SectionTitle("Tools")
            // One primary action: the first tool not yet run.
            ToolRow(tool: .cutout, key: "B", done: session.cutoutRaw != nil, primary: session.cutoutRaw == nil) { app.run(.cutout) }
            ToolRow(tool: .depth, key: "D", done: session.depthRaw != nil,
                    primary: session.cutoutRaw != nil && session.depthRaw == nil) { app.run(.depth) }
            Text("Results stay cached while this image is open, so switching views never runs a model again.")
                .font(theme.font(.caption))
                .foregroundStyle(theme.colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ToolRow: View {
    let tool: Tool
    let key: String
    let done: Bool
    let primary: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack {
                Image(systemName: tool == .cutout ? "person.crop.rectangle" : "square.3.layers.3d.down.right")
                    .frame(width: 18)
                Text(done ? "Run \(tool.shortTitle.lowercased()) again" : tool.title)
                Spacer()
                Text(key).font(theme.font(.mono)).opacity(0.6)
            }
        }
        .buttonStyle(ZButtonStyle(kind: primary ? .primary : .secondary, fullWidth: true))
    }
}

// MARK: - Background removal

private struct CutoutSection: View {
    let session: Session
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var s = session
        VStack(alignment: .leading, spacing: theme.spacing.l) {
            VStack(alignment: .leading, spacing: 2) {
                SectionTitle("Background removal")
                if let info = session.cutoutInfo { ResultBadge(info: info).transition(.opacity) }
            }
            QualityChip(tool: .cutout, session: session)

            if session.cutoutRaw == nil && session.job?.tool != .cutout {
                RunButton(tool: .cutout)
            } else if session.cutoutRaw != nil {
                ResultActions(session: session)
            }

            VStack(alignment: .leading, spacing: theme.spacing.m) {
                SegmentedControl(items: EdgeMode.allCases.map { ($0, $0.title) }, selection: $s.cutoutOptions.edgeMode, compact: true)
                ZSlider(title: "Feather", value: $s.cutoutOptions.feather, range: 0...20, step: 0.5, defaultValue: 0,
                        format: { String(format: "%.1f px", $0) })
                ZSlider(title: "Shift", value: $s.cutoutOptions.shift, range: -10...10, step: 0.5, defaultValue: 0,
                        format: { String(format: "%+.1f px", $0) }, ends: ("Shrink", "Grow"))
                if session.cutoutOptions.edgeMode == .hard {
                    ZSlider(title: "Threshold", value: $s.cutoutOptions.threshold, range: 0.05...0.95, step: 0.01, defaultValue: 0.5,
                            format: { String(format: "%.2f", $0) })
                        .transition(Motion.presence(from: .top, anchor: .top))
                }
            }
            .animation(Motion.base, value: session.cutoutOptions.edgeMode)

            if session.view == .cutout {
                BackgroundPicker(session: session)
                    .transition(Motion.presence(from: .top, anchor: .top))
            }
        }
        .animation(Motion.base, value: session.view)
    }
}

private struct BackgroundPicker: View {
    let session: Session
    @Environment(\.theme) private var theme
    @ViewState private var pickedColor: Color?
    private var color: Color {
        if case .color(let cg) = session.background { return Color(cgColor: cg) }
        return pickedColor ?? theme.colors.window
    }

    private enum Choice: String, CaseIterable, Identifiable {
        case checker, color, blurred, image
        var id: String { rawValue }
        var title: String {
            switch self {
            case .checker: "Grid"
            case .color: "Colour"
            case .blurred: "Blur"
            case .image: "Image"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.s) {
            Text("Preview background").font(theme.font(.label)).foregroundStyle(theme.colors.textSecondary)
            SegmentedControl(items: Choice.allCases.map { ($0, $0.title) },
                             selection: Binding(get: { current }, set: { choose($0) }), compact: true)
            if case .color = session.background {
                ColorPicker("Colour", selection: Binding(get: { color }, set: { pickedColor = $0; session.background = .color(NSColor($0).cgColor) }),
                            supportsOpacity: false)
                    .font(theme.font(.label))
                    .foregroundStyle(theme.colors.textSecondary)
                    .transition(.opacity)
            }
            Text("Preview only. Exports keep transparency.")
                .font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
        }
    }

    private var current: Choice {
        switch session.background {
        case .checkerboard: .checker
        case .color: .color
        case .blurred: .blurred
        case .image: .image
        }
    }

    private func choose(_ c: Choice) {
        switch c {
        case .checker: session.background = .checkerboard
        case .color: session.background = .color(NSColor(color).cgColor)
        case .blurred: session.background = .blurred
        case .image:
            let panel = NSOpenPanel()
            panel.allowedContentTypes = ImageLoader.supportedTypes
            panel.message = "Choose a background image to preview behind the cutout"
            guard panel.runModal() == .OK, let url = panel.url, let img = try? ImageLoader.load(url: url) else { return }
            session.backgroundImage = img.ciImage
            session.background = .image(url)
        }
    }
}

// MARK: - Depth

private struct DepthSection: View {
    let session: Session
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var s = session
        VStack(alignment: .leading, spacing: theme.spacing.l) {
            VStack(alignment: .leading, spacing: 2) {
                SectionTitle("Depth map")
                if let info = session.depthInfo { ResultBadge(info: info).transition(.opacity) }
            }
            QualityChip(tool: .depth, session: session)

            if session.depthRaw == nil && session.job?.tool != .depth {
                RunButton(tool: .depth)
            } else if session.depthRaw != nil {
                ResultActions(session: session)
            }

            VStack(alignment: .leading, spacing: theme.spacing.m) {
                RangeSlider(title: "Range", low: $s.depthOptions.far, high: $s.depthOptions.near)
                ZSlider(title: "Curve", value: $s.depthOptions.curve, range: -1...1, step: 0.05, defaultValue: 0,
                        format: { String(format: "%+.2f", $0) }, ends: ("Background", "Foreground"))
                ZSlider(title: "Smoothing", value: $s.depthOptions.smoothing, range: 0...1, step: 0.05, defaultValue: 0,
                        format: { "\(Int($0 * 100)) %" })
                ZToggle(title: "Invert", isOn: $s.depthOptions.invert, detail: session.depthOptions.invert ? "Near is black" : "Near is white")
                ZToggle(title: "Subject only", isOn: $s.depthOptions.subjectOnly,
                        detail: session.cutoutRaw == nil ? "Remove the background first to mask the depth map" : "Masks the depth map with the cutout",
                        enabled: session.cutoutRaw != nil)
                if session.depthOptions.subjectOnly && session.cutoutRaw != nil {
                    SegmentedControl(items: SubjectBackground.allCases.map { ($0, $0.title) },
                                     selection: $s.depthOptions.subjectBackground, compact: true)
                        .transition(Motion.presence(from: .top, anchor: .top))
                }
            }
            .animation(Motion.base, value: session.depthOptions.subjectOnly)

            VStack(alignment: .leading, spacing: theme.spacing.s) {
                Text("Preview").font(theme.font(.label)).foregroundStyle(theme.colors.textSecondary)
                SegmentedControl(items: DepthColorMap.allCases.map { ($0, $0.title) }, selection: $s.depthOptions.colorMap, compact: true)
                ZToggle(title: "Parallax", isOn: Binding(get: { session.parallax }, set: { v in animate(.base) { session.parallax = v } }),
                        detail: "Move the pointer to tilt the image (P)", enabled: session.depthRaw != nil)
            }
        }
    }
}

// MARK: - Shared pieces

private struct QualityChip: View {
    let tool: Tool
    let session: Session
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let levels = tool == .cutout ? Quality.cutoutLevels : Quality.depthLevels
        HStack(spacing: theme.spacing.s) {
            ChipMenu(label: "Quality",
                     options: levels.map { ($0, $0.title, detail($0)) },
                     selection: Binding(get: { tool == .cutout ? session.cutoutOptions.quality : session.depthOptions.quality },
                                        set: { app.setQuality($0, for: tool) }), tool: tool)
            Spacer()
        }
    }

    private func detail(_ q: Quality) -> String {
        if q == .builtIn { return "Apple Vision · no download" }
        guard let m = app.catalog.model(for: tool, quality: q) else { return "" }
        let state = app.store.isInstalled(m.id) ? "installed" : Format.bytes(m.bytes) + " download"
        return "\(m.name) · \(state)\(m.nonCommercial ? " · non-commercial" : "")"
    }
}

private struct RunButton: View {
    let tool: Tool
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.run(tool) } label: {
            HStack {
                Text(tool.title)
                Spacer()
                Text(tool == .cutout ? "B" : "D").opacity(0.7)
            }
        }
        .buttonStyle(ZButtonStyle(kind: .secondary, fullWidth: true))
    }
}

/// Save or copy what this view shows, in one click (same pixels as export).
private struct ResultActions: View {
    let session: Session
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let name = session.currentOutput?.title.lowercased() ?? "result"
        HStack(spacing: theme.spacing.s) {
            Button { app.copyCurrent() } label: {
                Label("Copy", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
            }
            .buttonStyle(ZButtonStyle(kind: .secondary, fullWidth: true))
            .help("Copy the \(name) to the clipboard (⌘C)")
            Button { app.exportCurrent() } label: {
                Label("Save…", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
            }
            .buttonStyle(ZButtonStyle(kind: .secondary, fullWidth: true))
            .help("Save the \(name) as a file (⌘S)")
        }
        .transition(Motion.presence(from: .top, anchor: .top))
    }
}

private struct ResultBadge: View {
    let info: ResultInfo
    @Environment(\.theme) private var theme

    var body: some View {
        Text("\(info.quality.title) · \(Format.seconds(info.seconds))")
            .font(theme.font(.caption))
            .foregroundStyle(theme.colors.textTertiary)
            .help("\(info.modelName) on \(info.device), \(Format.seconds(info.seconds))")
            .fixedSize()
    }
}
