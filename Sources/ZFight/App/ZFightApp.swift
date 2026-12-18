import AppKit
import SwiftUI

/// `ZFight --mcp` runs the headless MCP server for agents; anything else opens the app.
@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains(MCPServer.commandFlag) {
            MainActor.assumeIsolated { MCPServer.run() }
        }
        ZFightApp.main()
    }
}

struct ZFightApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // The main window is an AppKit window owned by the delegate (see AppDelegate.showMainWindow),
        // so it opens reliably when ZFight is launched to open a file. SwiftUI provides Settings and menus.
        Settings {
            Root(app: delegate.app, content: SettingsView())
                .environment(delegate.canvas)
        }
        .windowResizability(.contentSize)
        .commands { AppCommands(app: delegate.app, canvas: delegate.canvas) }
    }
}

/// Resolves the theme (scheme + accent) and hands it down.
struct Root<Content: View>: View {
    let app: AppModel
    let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let appearance = app.settings.stored.appearance
        let dark = appearance == .system ? scheme == .dark : appearance == .dark
        let theme = Theme(file: app.themeFile, dark: dark, accentID: app.settings.stored.accent)
        content
            .environment(app)
            .environment(\.theme, theme)
            .environment(\.colorScheme, dark ? .dark : .light)
            .preferredColorScheme(appearance == .system ? nil : (appearance == .dark ? .dark : .light))
            .tint(theme.colors.accent)
            .animation(Motion.crossfade, value: dark)
            .animation(Motion.crossfade, value: app.settings.stored.accent)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor lazy var app = AppModel()
    @MainActor lazy var canvas = CanvasState()
    private var monitor: Any?
    private var pendingURLs: [URL] = []
    private var launched = false

    private var window: NSWindow?

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        launched = true
        app.openSettingsAction = { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }
        showMainWindow()
        // A file path passed on the command line.
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        if let path = args.first {
            let url = URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
            pendingURLs.append(url.standardizedFileURL)
        }
        if let url = pendingURLs.last { app.open(url) }
        pendingURLs.removeAll()

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { _ in Motion.refresh() }

        installKeyMonitor()
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.app.menu.close() }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            MainActor.assumeIsolated {
                self?.app.mainWindowIsKey = AppDelegate.isMain(window)
            }
        }
    }

    static func isMain(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.hasPrefix("main") == true
    }

    /// Finder "Open With", drops on the Dock icon.
    @MainActor
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: ImageLoader.isSupported) else {
            if let url = urls.first {
                app.show(Toast(kind: .error, message: ImageLoadError.unsupported(url.lastPathComponent).localizedDescription, duration: 5))
            }
            return
        }
        if launched { app.open(url) } else { pendingURLs.append(url) }
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    @MainActor
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    /// Creates (once) and shows the main window: full-size content under a transparent title bar,
    /// so the canvas runs edge to edge and the traffic lights float over the top bar.
    @MainActor
    func showMainWindow() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.identifier = NSUserInterfaceItemIdentifier("main")
        w.title = "ZFight"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = false
        w.isReleasedWhenClosed = false
        w.tabbingMode = .disallowed
        w.collectionBehavior.insert(.fullScreenPrimary)
        // Hosting directly as the content view lets SwiftUI reset the window
        // minimum. Keep the outer size in AppKit, including the title bar.
        let host = NSHostingView(rootView: Root(app: app, content: MainView()).environment(canvas))
        host.sizingOptions = []
        let container = NSView(frame: w.contentView?.bounds ?? .zero)
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        w.contentView = container
        w.minSize = NSSize(width: 760, height: 520)
        if !w.setFrameUsingName("ZFightMain") { w.center() }
        w.setFrameAutosaveName("ZFightMain")
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Keys that menus can't express: Space held to show the original, Esc to cancel.
    @MainActor
    private func installKeyMonitor() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            let app = self.app
            guard let window = event.window, AppDelegate.isMain(window) else { return event }
            if app.menu.handle(event) { return nil }
            if let editor = window.firstResponder as? NSText {
                // Typing goes to the field, not to single-key menu shortcuts like B, D or 1.
                let mods = event.modifierFlags.intersection([.command, .control])
                if event.type == .keyDown, mods.isEmpty, event.keyCode != 53 {
                    editor.keyDown(with: event)
                    return nil
                }
                return event
            }
            let plain = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]).isEmpty
            switch event.keyCode {
            case 49 where plain: // Space
                guard let s = app.session, app.confirmations[.main] == nil else { return event }
                if event.type == .keyDown {
                    if !event.isARepeat, !s.showOriginal { s.showOriginal = true }
                } else {
                    s.showOriginal = false
                }
                return nil
            case 53 where event.type == .keyDown: // Esc
                if app.confirmations[.main] != nil { return event }
                if app.consent != nil { app.declineDownload(); return nil }
                if app.session?.job != nil { app.cancelJob(); return nil }
                if let s = app.session, s.depthPreview != .map { animate(.base) { s.depthPreview = .map }; return nil }
                return event
            default:
                return event
            }
        }
    }
}

// MARK: - Menus

struct AppCommands: Commands {
    let app: AppModel
    let canvas: CanvasState

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About ZFight") {
                NSApp.orderFrontStandardAboutPanel(options: [
                    .credits: NSAttributedString(string: "Background removal and depth maps, entirely on this Mac.\nModels are © their authors; see Settings › Models for licences."),
                ])
            }
        }
        CommandGroup(after: .appSettings) {
            Button("Model manager…") { app.showModelManager() }
        }
        CommandGroup(before: .appTermination) {
            Button("Uninstall ZFight…") { app.uninstall() }
            Divider()
        }

        CommandGroup(replacing: .newItem) {
            Button("Open image…") { app.openPanel() }.keyboardShortcut("o")
            Menu("Open recent") {
                ForEach(app.recents.entries) { entry in
                    Button(entry.name) { app.open(entry.url) }
                }
                if !app.recents.entries.isEmpty {
                    Divider()
                    Button("Clear menu") { app.recents.clear() }
                }
            }
            Divider()
            Button("Close image") { app.closeImage() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(app.session == nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Export current view…") { app.exportCurrent() }
                .keyboardShortcut("s")
                .disabled(app.session == nil)
            Button("Export all…") { app.exportAll() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(app.session?.availableOutputs.isEmpty ?? true)
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Copy") { app.copyCurrent() }.keyboardShortcut("c")
            Button("Paste") { app.pasteCommand() }.keyboardShortcut("v")
            Button("Select all") { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }.keyboardShortcut("a")
        }

        CommandMenu("Image") {
            let noImage = app.session == nil || !app.mainWindowIsKey
            Button("Remove background") { app.run(.cutout) }
                .keyboardShortcut("b", modifiers: [])
                .disabled(noImage)
            Button("Generate depth map") { app.run(.depth) }
                .keyboardShortcut("d", modifiers: [])
                .disabled(noImage)
            Button("Cancel job") { app.cancelJob() }
                .keyboardShortcut(".")
                .disabled(app.session?.job == nil)
        }

        CommandGroup(before: .toolbar) {
            let noImage = app.session == nil || !app.mainWindowIsKey
            ForEach(ViewKind.allCases) { v in
                Button(v.title) { app.setView(v) }
                    .keyboardShortcut(KeyEquivalent(Character("\(v.rawValue)")), modifiers: [])
                    .disabled(noImage)
            }
            Divider()
            Button("Fit to window") { canvas.fit() }.keyboardShortcut("0").disabled(app.session == nil)
            Button("Actual size") { canvas.actualSize() }.keyboardShortcut("1").disabled(app.session == nil)
            Button("Zoom in") { canvas.zoomIn() }.keyboardShortcut("+").disabled(app.session == nil)
            Button("Zoom out") { canvas.zoomOut() }.keyboardShortcut("-").disabled(app.session == nil)
            Divider()
            Button(app.session?.compare == .split ? "Hide split compare" : "Split compare") {
                guard let s = app.session else { return }
                animate(.spatial) { s.compare = s.compare == .split ? .off : .split }
            }
            .keyboardShortcut("\\", modifiers: [])
            .disabled(noImage)
            Button(app.session?.compare == .sideBySide ? "Hide side by side" : "Side by side") {
                guard let s = app.session else { return }
                animate(.spatial) { s.compare = s.compare == .sideBySide ? .off : .sideBySide }
            }
            .keyboardShortcut("\\", modifiers: [.shift])
            .disabled(noImage)
            Button("Parallax preview") { app.toggleDepthPreview(.parallax) }
                .keyboardShortcut("p", modifiers: [])
                .disabled(noImage || app.session?.depthRaw == nil)
            Button("Text preview") { app.toggleDepthPreview(.text) }
                .keyboardShortcut("t", modifiers: [])
                .disabled(noImage || app.session?.depthRaw == nil)
            Divider()
            Button("Options panel") { app.togglePanel() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
        }

        CommandMenu("Models") {
            Button("Unload all models") { app.unloadAll() }
                .keyboardShortcut("u", modifiers: [.command, .shift])
            Button("Model manager…") { app.showModelManager() }
        }
    }
}
