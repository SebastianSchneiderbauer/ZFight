import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The slim panel on the right. From the top: how results are displayed, then previews to try a
/// result out (never exported), then the model's own settings pinned to the bottom.
/// Everything here also works from the keyboard and menus with the panel closed.
struct ToolPanel: View {
    let session: Session
    let tool: Tool?
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: theme.spacing.xl) {
                    DisplaySwitcher(session: session)
                    ZStack(alignment: .topLeading) {
                        switch tool {
                        case .none:
                            OverviewSection(session: session)
                                .transition(Motion.section(distance: theme.spacing.s))
                        case .cutout:
                            SplitPage { CutoutPreview(session: session) } model: { CutoutModel(session: session) }
                                .transition(Motion.section(distance: theme.spacing.s))
                        case .depth:
                            SplitPage { DepthPreviewSection(session: session) } model: { DepthModel(session: session) }
                                .transition(Motion.section(distance: theme.spacing.s))
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .padding(.horizontal, theme.spacing.l)
                .padding(.top, theme.layout.topBar + theme.spacing.l)
                .padding(.bottom, theme.spacing.l)
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
            }
            .scrollIndicators(.never)
        }
        .background {
            UnevenRoundedRectangle(topLeadingRadius: theme.radii.panel, bottomLeadingRadius: theme.radii.panel, style: .continuous)
                .fill(theme.colors.surface)
                .overlay(alignment: .leading) { theme.colors.hairline.frame(width: 1) }
                .ignoresSafeArea()
        }
        .animation(Motion.base, value: tool)
    }
}

/// Previews on top, model settings at the bottom, with the free space between them.
private struct SplitPage<Top: View, Model: View>: View {
    @ViewBuilder let top: Top
    @ViewBuilder let model: Model
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            Spacer(minLength: theme.spacing.xl)
            theme.colors.hairline.frame(height: 1)
                .padding(.horizontal, -theme.spacing.l)
                .padding(.bottom, theme.spacing.l)
            model
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Display

/// Single, split or side by side. Only meaningful once the current view has a result.
private struct DisplaySwitcher: View {
    let session: Session
    @Environment(\.theme) private var theme

    var body: some View {
        let available = session.view != .original && session.hasResult(session.view)
        SegmentedControl(
            items: CompareMode.allCases.map { ($0, $0.title) },
            selection: Binding(get: { available ? session.compare : .off },
                               set: { mode in if available { animate(.spatial) { session.compare = mode } } }),
            dimmed: { _ in !available })
            .frame(maxWidth: .infinity)
            .opacity(available ? 1 : 0.5)
            .animation(Motion.base, value: available)
            .help(available ? "Compare with the original (\\ split, ⇧\\ side by side). Hold Space to peek."
                            : "Available once this view has a result")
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

private struct CutoutPreview: View {
    let session: Session
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.m) {
            SectionTitle("Try it on")
            BackdropGrid(session: session)
            Text("Preview only. Exports keep transparency.")
                .font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
        }
        .opacity(session.cutoutRaw == nil ? 0.5 : 1)
        .animation(Motion.base, value: session.cutoutRaw == nil)
    }
}

private struct CutoutModel: View {
    let session: Session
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
        }
    }
}

/// Backdrops to drop behind the cutout: the grid, ready-made scenes, a blur of the photo,
/// any colour, or a picture of your own.
private struct BackdropGrid: View {
    let session: Session
    @Environment(\.theme) private var theme
    @Namespace private var ns
    @ViewState private var pickedColor = Color(red: 0.3, green: 0.55, blue: 0.95)

    private enum Tile: Hashable, Identifiable {
        case grid, preset(BackdropPreset), blur, color, image
        var id: Self { self }
        var title: String {
            switch self {
            case .grid: "Grid"
            case .preset(let p): p.title
            case .blur: "Blurred photo"
            case .color: "Any colour"
            case .image: "Your image…"
            }
        }
    }

    private var tiles: [Tile] { [.grid] + BackdropPreset.allCases.map { .preset($0) } + [.blur, .color, .image] }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.s) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: theme.spacing.s), count: 5), spacing: theme.spacing.s) {
                ForEach(tiles) { tile in
                    let selected = tile == current
                    Button { choose(tile) } label: {
                        swatch(tile)
                            .frame(height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous)
                                .strokeBorder(theme.colors.hairline, lineWidth: 1))
                            .padding(3)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: theme.radii.control + 3, style: .continuous)
                                        .strokeBorder(theme.colors.accent, lineWidth: 2)
                                        .matchedGeometryEffect(id: "ring", in: ns, properties: Motion.reduce ? [] : .frame)
                                }
                            }
                    }
                    .buttonStyle(PressScaleStyle())
                    .help(tile.title)
                    .accessibilityLabel(tile.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if current == .color {
                ColorPicker("Colour", selection: Binding(get: { pickedColor },
                                                         set: { pickedColor = $0; session.background = .color(NSColor($0).cgColor) }),
                            supportsOpacity: false)
                    .font(theme.font(.label))
                    .foregroundStyle(theme.colors.textSecondary)
                    .transition(Motion.presence(from: .top, anchor: .top))
            }
        }
        .animation(Motion.base, value: current)
    }

    @ViewBuilder private func swatch(_ tile: Tile) -> some View {
        switch tile {
        case .grid:
            Canvas { ctx, size in
                let cell: CGFloat = 6
                for y in stride(from: 0, to: size.height, by: cell) {
                    for x in stride(from: 0, to: size.width, by: cell) where (Int(x / cell) + Int(y / cell)) % 2 == 0 {
                        ctx.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)), with: .color(theme.colors.checkerDark))
                    }
                }
            }
            .background(theme.colors.checkerLight)
        case .preset(let p):
            let (a, b) = p.colors
            let top = Color(.sRGB, red: a.0, green: a.1, blue: a.2), bottom = Color(.sRGB, red: b.0, green: b.1, blue: b.2)
            if p == .studio {
                RadialGradient(colors: [top, bottom], center: UnitPoint(x: 0.5, y: 0.38), startRadius: 1, endRadius: 36)
            } else {
                LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)
            }
        case .blur:
            Image(decorative: session.image.cgImage, scale: 1).resizable().scaledToFill().blur(radius: 4)
        case .color:
            ZStack {
                if case .color(let cg) = session.background { Color(cgColor: cg) } else { pickedColor }
                Image(systemName: "eyedropper").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
            }
        case .image:
            ZStack {
                if case .image = session.background, let img = session.backgroundImage,
                   let cg = GPU.context.createCGImage(img, from: img.extent) {
                    Image(decorative: cg, scale: 1).resizable().scaledToFill()
                } else {
                    theme.colors.controlFill
                    Image(systemName: "photo.badge.plus").font(.system(size: 13)).foregroundStyle(theme.colors.textSecondary)
                }
            }
        }
    }

    private var current: Tile {
        switch session.background {
        case .checkerboard: .grid
        case .preset(let p): .preset(p)
        case .blurred: .blur
        case .color: .color
        case .image: .image
        }
    }

    private func choose(_ tile: Tile) {
        switch tile {
        case .grid: session.background = .checkerboard
        case .preset(let p): session.background = .preset(p)
        case .blur: session.background = .blurred
        case .color: session.background = .color(NSColor(pickedColor).cgColor)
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

private struct DepthPreviewSection: View {
    let session: Session
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var s = session
        let ready = session.depthRaw != nil
        VStack(alignment: .leading, spacing: theme.spacing.m) {
            SectionTitle("Try it out")
            SegmentedControl(items: DepthPreview.allCases.map { ($0, $0.title) },
                             selection: Binding(get: { session.depthPreview },
                                                set: { p in if ready { animate(.base) { session.depthPreview = p } } }),
                             dimmed: { _ in !ready })
                .frame(maxWidth: .infinity)
            ZStack(alignment: .topLeading) {
                switch session.depthPreview {
                case .map:
                    VStack(alignment: .leading, spacing: theme.spacing.s) {
                        Text("Colours").font(theme.font(.label)).foregroundStyle(theme.colors.textSecondary)
                        SegmentedControl(items: DepthColorMap.allCases.map { ($0, $0.title) }, selection: $s.depthOptions.colorMap, compact: true)
                    }
                    .transition(Motion.section(distance: theme.spacing.xs))
                case .parallax:
                    Text("Move the pointer over the image to tilt it. P switches it on and off, Esc leaves.")
                        .font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(Motion.section(distance: theme.spacing.xs))
                case .text:
                    DepthTextControls(session: session)
                        .transition(Motion.section(distance: theme.spacing.xs))
                }
            }
            .animation(Motion.base, value: session.depthPreview)
        }
        .opacity(ready ? 1 : 0.5)
        .animation(Motion.base, value: ready)
    }
}

/// Text placed at a depth: nearer parts of the photo cover it. Preview only.
private struct DepthTextControls: View {
    let session: Session
    @Environment(\.theme) private var theme
    @FocusState private var editing: Bool

    var body: some View {
        @Bindable var s = session
        VStack(alignment: .leading, spacing: theme.spacing.m) {
            TextField("Text", text: $s.depthText.text)
                .textFieldStyle(.plain)
                .font(theme.font(.body))
                .foregroundStyle(theme.colors.textPrimary)
                .focused($editing)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous)
                    .fill(editing ? theme.colors.controlFillHover : theme.colors.controlFill))
                .overlay(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous)
                    .strokeBorder(editing ? theme.colors.accent.opacity(0.6) : .clear, lineWidth: 1))
                .animation(Motion.snap, value: editing)
                .onSubmit { editing = false }
            HStack {
                ChipMenu(label: "Font", options: DepthText.Font.allCases.map { ($0, $0.title, nil) },
                         selection: $s.depthText.font, trigger: .font,
                         optionFont: { Font.custom($0.postScriptName, size: 17) })
                Spacer()
                InkSwatches(ink: $s.depthText.ink)
            }
            ZSlider(title: "Size", value: $s.depthText.size, range: 0.04...0.6, step: 0.01, defaultValue: 0.22,
                    format: { "\(Int($0 * 100)) %" })
            ZSlider(title: "Depth", value: $s.depthText.depth, range: 0...1, step: 0.01, defaultValue: 0.8,
                    format: { String(format: "%.2f", $0) }, ends: ("Far", "Near"))
            Text("Drag the text on the image to move it. Hover the image to read depths. Never exported.")
                .font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct InkSwatches: View {
    @Binding var ink: DepthText.Ink
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            ForEach(DepthText.Ink.allCases) { option in
                let selected = option == ink
                let (r, g, b) = option.rgb
                Button { animate(.snap) { ink = option } } label: {
                    Circle().fill(Color(.sRGB, red: r, green: g, blue: b))
                        .overlay(Circle().strokeBorder(theme.colors.hairline, lineWidth: 1))
                        .frame(width: 16, height: 16)
                        .padding(2)
                        .overlay(Circle().strokeBorder(selected ? theme.colors.accent : .clear, lineWidth: 1.5))
                }
                .buttonStyle(PressScaleStyle())
                .help(option.title)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

private struct DepthModel: View {
    let session: Session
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
                                        set: { app.setQuality($0, for: tool) }), trigger: .quality(tool))
            Spacer()
        }
    }

    private func detail(_ q: Quality) -> String {
        if q == .builtIn { return "Apple Vision · no download" }
        guard let m = app.catalog.model(for: tool, quality: q) else { return "" }
        let state = app.store.isInstalled(m.id) ? "installed" : Format.bytes(m.bytes)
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
