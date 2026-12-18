import AppKit
import SwiftUI

/// Settings: few and grouped. Models live here too, as the model manager.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Namespace private var ns

    var body: some View {
        @Bindable var app = app
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsTab.allCases) { tab in
                    let selected = app.settingsTab == tab
                    Button { animate(.base) { app.settingsTab = tab } } label: {
                        Label(tab.title, systemImage: tab.symbol)
                            .font(theme.font(.label))
                            .foregroundStyle(selected ? theme.colors.textPrimary : theme.colors.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous)
                                        .fill(theme.colors.controlFillPressed)
                                        .matchedGeometryEffect(id: "tab", in: ns, properties: Motion.reduce ? [] : .position)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
                }
                Spacer()
            }
            .padding(theme.spacing.m)
            .padding(.top, 28)
            .frame(width: 180)
            .background(theme.colors.surface)

            ScrollView {
                // Each tab carries its own transition (like the tool panel), so the outgoing tab is
                // gone by the midpoint instead of lingering under the incoming one.
                ZStack(alignment: .topLeading) {
                    switch app.settingsTab {
                    case .general: GeneralSettings().transition(Motion.section(distance: theme.spacing.s))
                    case .processing: ProcessingSettings().transition(Motion.section(distance: theme.spacing.s))
                    case .export: ExportSettings().transition(Motion.section(distance: theme.spacing.s))
                    case .models: ModelManager().transition(Motion.section(distance: theme.spacing.s))
                    }
                }
                .padding(theme.spacing.xl)
                .padding(.top, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
        }
        .frame(width: 720, height: 520)
        .background(theme.colors.window)
        .animation(Motion.base, value: app.settingsTab)
        .background(SettingsWindowReader(app: app))
        .confirmations(in: .settings)
    }
}

private struct SettingsWindowReader: NSViewRepresentable {
    let app: AppModel
    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.app = app
        return view
    }
    func updateNSView(_ view: Reader, context: Context) {}

    final class Reader: NSView {
        weak var app: AppModel?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            app?.settingsWindow = window
        }
    }
}

private struct SettingRow<Content: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder let content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: theme.spacing.l) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(theme.font(.label)).foregroundStyle(theme.colors.textPrimary)
                if let detail {
                    Text(detail).font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: 170, alignment: .leading)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var settings = app.settings
        VStack(alignment: .leading, spacing: theme.spacing.xl) {
            SectionTitle("Appearance")
            SettingRow(title: "Theme") {
                SegmentedControl(items: Appearance.allCases.map { ($0, $0.title) },
                                 selection: Binding(get: { settings.stored.appearance },
                                                    set: { v in withAnimation(Motion.crossfade) { settings.stored.appearance = v } }),
                                 compact: true)
            }
            SettingRow(title: "Accent colour") {
                HStack(spacing: 10) {
                    ForEach(app.themeFile.accents) { accent in
                        let selected = settings.stored.accent == accent.id
                        Button { withAnimation(Motion.crossfade) { settings.stored.accent = accent.id } } label: {
                            Circle().fill(Color(hex: theme.isDark ? accent.dark : accent.light))
                                .frame(width: 18, height: 18)
                                .overlay(Circle().strokeBorder(theme.colors.knob.opacity(selected ? 0.9 : 0), lineWidth: 2))
                                .padding(3)
                                .overlay(Circle().strokeBorder(selected ? theme.colors.textSecondary : .clear, lineWidth: 1))
                        }
                        .buttonStyle(PressScaleStyle())
                        .help(accent.name)
                        .accessibilityLabel(accent.name)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .animation(Motion.snap, value: settings.stored.accent)
            }
            Text("Every colour, font, spacing and motion value comes from theme.json. To restyle the app, put your own theme.json in ~/Library/Application Support/ZFight and relaunch.")
                .font(theme.font(.caption))
                .foregroundStyle(theme.colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            SectionTitle("Recent files")
            SettingRow(title: "Recent files", detail: "\(app.recents.entries.count) on the start screen") {
                Button("Clear") { app.recents.clear() }
                    .buttonStyle(ZButtonStyle(kind: .secondary, compact: true))
                    .disabled(app.recents.entries.isEmpty)
            }

            SectionTitle("Agents")
            SettingRow(title: "MCP server", detail: "Lets AI agents remove backgrounds and make depth maps. They ask you before downloading a model.") {
                Button("Copy command") {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString("claude mcp add zfight -- \(MCPServer.launchCommand)", forType: .string)
                    app.show(Toast(kind: .success, message: "Copied the command for Claude Code"))
                }
                .buttonStyle(ZButtonStyle(kind: .secondary, compact: true))
            }
            Text(MCPServer.launchCommand)
                .font(theme.font(.caption).monospaced())
                .foregroundStyle(theme.colors.textTertiary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ProcessingSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var settings = app.settings
        VStack(alignment: .leading, spacing: theme.spacing.xl) {
            SectionTitle("Default quality")
            SettingRow(title: "Background removal", detail: "Used for each new image") {
                SegmentedControl(items: Quality.cutoutLevels.map { ($0, $0.title) }, selection: $settings.stored.cutoutQuality, compact: true)
            }
            SettingRow(title: "Depth map") {
                SegmentedControl(items: Quality.depthLevels.map { ($0, $0.title) }, selection: $settings.stored.depthQuality, compact: true)
            }

            SectionTitle("Hardware")
            SettingRow(title: "Run models on", detail: "Auto picks the best device for each model. CPU is slowest but always works.") {
                SegmentedControl(items: DevicePreference.allCases.map { ($0, $0.title) }, selection: $settings.stored.device, compact: true)
            }

            SectionTitle("Memory")
            SettingRow(title: "Unload models", detail: "Unloading frees memory and never deletes model files. Pinned models stay loaded.") {
                VStack(alignment: .leading, spacing: theme.spacing.s) {
                    SegmentedControl(items: IdlePolicy.allCases.map { ($0, $0.title) }, selection: $settings.stored.idlePolicy, compact: true)
                    if settings.stored.idlePolicy == .afterMinutes {
                        Stepper(value: $settings.stored.idleMinutes, in: 1...120) {
                            Text("After \(settings.stored.idleMinutes) min idle")
                                .font(theme.font(.label)).foregroundStyle(theme.colors.textSecondary)
                        }
                        .transition(.opacity)
                    }
                }
                .animation(Motion.base, value: settings.stored.idlePolicy)
            }
            SettingRow(title: "Loaded now", detail: app.runtime.loaded.isEmpty ? "No models in memory" : "\(app.runtime.loaded.map(\.name).joined(separator: ", ")) · \(Format.memory(app.runtime.totalMemory))") {
                Button("Unload all") { app.unloadAll() }
                    .buttonStyle(ZButtonStyle(kind: .secondary, compact: true))
                    .disabled(app.runtime.loaded.isEmpty)
            }
        }
    }
}

private struct ExportSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var settings = app.settings
        VStack(alignment: .leading, spacing: theme.spacing.xl) {
            SectionTitle("Where")
            SettingRow(title: "Export to") {
                VStack(alignment: .leading, spacing: theme.spacing.s) {
                    SegmentedControl(items: ExportLocation.allCases.map { ($0, $0.title) }, selection: $settings.stored.exportLocation, compact: true)
                    if settings.stored.exportLocation == .fixed {
                        HStack {
                            Text(settings.stored.exportFolder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "No folder chosen")
                                .font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary)
                                .lineLimit(1).truncationMode(.middle)
                            Button("Choose…") {
                                let p = NSOpenPanel()
                                p.canChooseDirectories = true
                                p.canChooseFiles = false
                                p.canCreateDirectories = true
                                if p.runModal() == .OK, let url = p.url { settings.stored.exportFolder = url.path }
                            }
                            .buttonStyle(ZButtonStyle(kind: .secondary, compact: true))
                        }
                    }
                }
            }

            SectionTitle("Files")
            SettingRow(title: "File name", detail: "{name} is the image’s name, {output} is cutout, matte, depth or depth_color.") {
                TextField("", text: $settings.stored.nameTemplate)
                    .textFieldStyle(.plain)
                    .font(theme.font(.mono))
                    .padding(.horizontal, 8)
                    .frame(width: 220, height: 26)
                    .background(RoundedRectangle(cornerRadius: theme.radii.control).fill(theme.colors.controlFill))
            }
            SettingRow(title: "Example") {
                Text(Exporter.fileName(template: settings.stored.nameTemplate, name: "photo", kind: .depth, ext: settings.stored.depthFormat.ext))
                    .font(theme.font(.mono)).foregroundStyle(theme.colors.textSecondary)
            }
            SettingRow(title: "Depth map format") {
                SegmentedControl(items: DepthExportFormat.allCases.map { ($0, $0.title) }, selection: $settings.stored.depthFormat, compact: true)
            }
            Text("Cutouts are PNG with transparency, mattes are 8-bit greyscale PNG. Exports never overwrite a file; a number is added instead.")
                .font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Model manager

struct ModelManager: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.l) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle("Models")
                Text("\(Format.bytes(app.store.totalInstalledBytes)) on disk")
                    .font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
                    .fixedSize()
            }
            OfflineStatus()
            ForEach(Tool.allCases) { tool in
                VStack(alignment: .leading, spacing: theme.spacing.s) {
                    Text(tool.title).font(theme.font(.label)).foregroundStyle(theme.colors.textSecondary)
                    VStack(spacing: 0) {
                        if tool == .cutout { BuiltInRow() }
                        ForEach(app.catalog.models.filter { $0.tool == tool }) { m in
                            ModelRow(model: m)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous).fill(theme.colors.controlFill))
                }
            }
        }
    }
}

private struct OfflineStatus: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let s = app.settings.stored
        let cutoutReady = s.cutoutQuality == .builtIn || app.catalog.model(for: .cutout, quality: s.cutoutQuality).map { app.store.isInstalled($0.id) } == true
        let depthReady = app.catalog.model(for: .depth, quality: s.depthQuality).map { app.store.isInstalled($0.id) } == true
        let ready = cutoutReady && depthReady
        HStack(alignment: .top, spacing: theme.spacing.s) {
            Image(systemName: ready ? "checkmark.seal.fill" : "arrow.down.circle")
                .foregroundStyle(ready ? theme.colors.success : theme.colors.textTertiary)
            Text(ready
                 ? "The models for your default quality are installed. ZFight works fully offline."
                 : "Models download the first time a tool needs them, after you approve. Then ZFight works offline.")
                .font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct BuiltInRow: View {
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: theme.spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(BuiltIn.cutoutName).font(theme.font(.body)).foregroundStyle(theme.colors.textPrimary)
                    QualityTag(text: "Built-in")
                }
                Text("Part of macOS · no download").font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
            }
            Spacer()
            Text("Ready").font(theme.font(.caption)).foregroundStyle(theme.colors.success)
        }
        .padding(.horizontal, theme.spacing.m)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { theme.colors.hairline.frame(height: 1).padding(.leading, theme.spacing.m) }
    }
}

private struct ModelRow: View {
    let model: ModelInfo
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    @ViewState private var downloadError: String?

    var body: some View {
        let installed = app.store.isInstalled(model.id)
        let download = app.store.downloads[model.id]
        let partial = download == nil && !installed ? app.store.partialBytes(model.id) : 0
        HStack(spacing: theme.spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(model.name).font(theme.font(.body)).foregroundStyle(theme.colors.textPrimary)
                    QualityTag(text: model.quality.title)
                    if model.nonCommercial { QualityTag(text: "Non-commercial", warning: true) }
                    if app.runtime.isLoaded(model.id) { QualityTag(text: "Loaded", accent: true) }
                }
                Group {
                    if let d = download {
                        Text(downloadText(d))
                    } else {
                        Text("\(installed ? Format.bytes(app.store.diskSize(model.id)) : Format.bytes(model.bytes)) · \(model.licence)")
                    }
                }
                .font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
                if let error = downloadError, download == nil, !installed {
                    Text(error).font(theme.font(.caption)).foregroundStyle(theme.colors.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            Spacer()
            if download != nil {
                Button("Cancel") { app.store.cancel(model.id) }
                    .buttonStyle(ZButtonStyle(kind: .secondary, compact: true))
            } else if installed {
                Button("Delete") { delete() }
                    .buttonStyle(ZButtonStyle(kind: .destructive, compact: true))
            } else {
                Button(partial > 0 ? "Resume" : "Download") {
                    downloadError = nil
                    Task {
                        do { try await app.store.install(model) }
                        catch is CancellationError {}
                        catch ModelStore.StoreError.cancelled {}
                        catch { downloadError = error.localizedDescription }
                    }
                }
                    .buttonStyle(ZButtonStyle(kind: .secondary, compact: true))
                    .help(partial > 0 ? "\(Format.bytes(partial)) already downloaded" : "Download \(Format.bytes(model.bytes)) from huggingface.co")
            }
            Link(destination: model.sourceURL) {
                Image(systemName: "arrow.up.right.square").foregroundStyle(theme.colors.textTertiary)
            }
            .help("Model page")
        }
        .padding(.horizontal, theme.spacing.m)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { theme.colors.hairline.frame(height: 1).padding(.leading, theme.spacing.m) }
        .overlay(alignment: .bottom) {
            if let d = download {
                ProgressTrack(fraction: d.phase == .downloading ? d.progress : nil)
                    .frame(height: theme.spacing.xxs)
                    .padding(.horizontal, theme.spacing.m)
                    .padding(.bottom, theme.spacing.xs)
                    .transition(.opacity)
            }
        }
        .animation(Motion.base, value: downloadError)
        .animation(Motion.base, value: download?.phase)
        .animation(Motion.base, value: installed)
    }

    private func downloadText(_ d: ModelStore.Download) -> String {
        switch d.phase {
        case .downloading: "\(Format.bytes(d.received)) of \(Format.bytes(d.total))"
        case .verifying: "Checking checksums…"
        case .compiling: "Preparing for this Mac…"
        }
    }

    private func delete() {
        app.present(ConfirmRequest(
            title: "Delete \(model.name)?",
            message: "This frees \(Format.bytes(app.store.diskSize(model.id))). \(model.quality.title) quality will ask to download it again.",
            buttons: [
                .init(title: "Cancel", role: .cancel) {},
                .init(title: "Delete", role: .destructive) { [app] in
                    app.runtime.unload(model.id)
                    app.store.delete(model.id)
                },
            ]), in: .settings)
    }
}

private struct QualityTag: View {
    let text: String
    var warning = false
    var accent = false
    @Environment(\.theme) private var theme
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(warning ? theme.colors.warning : accent ? theme.colors.accent : theme.colors.textSecondary)
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .background(Capsule().fill((warning ? theme.colors.warning : accent ? theme.colors.accent : theme.colors.textTertiary).opacity(0.15)))
    }
}
