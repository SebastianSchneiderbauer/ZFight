import SwiftUI

/// The empty state: a large drop zone that teaches what to do, plus recent files.
struct StartScreen: View {
    let dropTargeted: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < theme.layout.topBar + 280 + 160 + theme.spacing.xxl * 4
            VStack(spacing: compact ? theme.spacing.m : theme.spacing.xxl) {
                Spacer(minLength: theme.layout.topBar)
                DropZone(targeted: dropTargeted, loading: app.isLoadingImage, compact: compact)
                if !app.recents.entries.isEmpty {
                    RecentGrid()
                        .transition(Motion.presence(from: .bottom))
                }
                Spacer(minLength: theme.spacing.xl)
            }
            .padding(.horizontal, theme.spacing.xxl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(Motion.base, value: app.recents.entries)
        }
    }
}

private struct DropZone: View {
    let targeted: Bool
    let loading: Bool
    let compact: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: theme.spacing.l) {
            ZStack {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(targeted ? theme.colors.accent : theme.colors.textTertiary)
                    .scaleEffect(targeted && !Motion.reduce ? 1.08 : 1)
                    .opacity(loading ? 0 : 1)
                if loading {
                    ProgressTrack(fraction: nil).frame(width: 80, height: 3)
                }
            }
            .frame(height: 40)
            VStack(spacing: 6) {
                Text(targeted ? "Drop to open" : "Drop an image to begin")
                    .font(theme.font(.title))
                    .foregroundStyle(theme.colors.textPrimary)
                    .contentTransition(.opacity)
                Text("Remove its background or make a depth map, all on this Mac.")
                    .font(theme.font(.body))
                    .foregroundStyle(theme.colors.textSecondary)
            }
            HStack(spacing: theme.spacing.s) {
                Button { app.openPanel() } label: { Text("Open image…") }
                    .buttonStyle(ZButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                Button { app.paste() } label: { Text("Paste") }
                    .buttonStyle(ZButtonStyle(kind: .secondary))
            }
            Text("PNG, JPEG, HEIC, WebP, TIFF or BMP")
                .font(theme.font(.caption))
                .foregroundStyle(theme.colors.textTertiary)
        }
        .padding(compact ? theme.spacing.xl : theme.spacing.xxl)
        .frame(maxWidth: 560)
        .frame(minHeight: compact ? nil : 280)
        .background {
            RoundedRectangle(cornerRadius: theme.radii.dropZone, style: .continuous)
                .fill(targeted ? theme.colors.accent.opacity(0.08) : theme.colors.controlFill.opacity(0.5))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.radii.dropZone, style: .continuous)
                        .strokeBorder(targeted ? theme.colors.accent : theme.colors.hairline,
                                      style: StrokeStyle(lineWidth: targeted ? 2 : 1.5, dash: targeted ? [] : [6, 6]))
                )
        }
        .scaleEffect(targeted && !Motion.reduce ? 1.015 : 1)
        .animation(Motion.base, value: targeted)
        .animation(Motion.base, value: loading)
    }
}

private struct RecentGrid: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.m) {
            Text("Recent")
                .font(theme.font(.headline))
                .foregroundStyle(theme.colors.textSecondary)
            ScrollView(.horizontal) {
                HStack(spacing: theme.spacing.m) {
                    ForEach(app.recents.entries) { entry in
                        RecentTile(entry: entry)
                            .transition(Motion.presence())
                    }
                }
                .padding(.vertical, 6)
            }
            .scrollIndicators(.never)
        }
        .frame(maxWidth: 760)
    }
}

private struct RecentTile: View {
    let entry: RecentFiles.Entry
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @ViewState private var hover = false

    var body: some View {
        Button { app.open(entry.url) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.colors.controlFill)
                    if let image = app.recents.thumbnail(entry) {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    }
                }
                .frame(width: 128, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(hover ? theme.colors.accent : theme.colors.hairline))
                .shadow(color: theme.colors.shadow.opacity(hover ? 0.6 : 0), radius: 10, y: 4)
                Text(entry.name)
                    .font(theme.font(.caption))
                    .foregroundStyle(hover ? theme.colors.textPrimary : theme.colors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: 128, alignment: .leading)
            }
            .offset(y: hover && !Motion.reduce ? -2 : 0)
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hover = $0 }
        .animation(Motion.snap, value: hover)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
            Button("Remove from recent") { app.recents.remove(entry) }
        }
        .help(entry.path)
    }
}
