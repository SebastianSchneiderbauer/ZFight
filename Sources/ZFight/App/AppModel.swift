import AppKit
import CoreImage
import Observation
import SwiftUI
import UniformTypeIdentifiers

struct Toast: Identifiable, Equatable {
    enum Kind { case info, success, error }
    struct Action: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let run: () -> Void
        static func == (a: Action, b: Action) -> Bool { a.id == b.id }
    }
    let id = UUID()
    var kind: Kind
    var message: String
    var actions: [Action] = []
    var duration: Double? = 3.5

    static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

/// Asks before a model download: name, size and licence.
struct ConsentRequest: Identifiable {
    let id = UUID()
    let tool: Tool
    let model: ModelInfo
}

/// A real, blocking decision (losing unexported work, cancelling a running job, uninstalling).
struct ConfirmRequest: Identifiable {
    struct Button: Identifiable {
        enum Role { case normal, primary, destructive, cancel }
        let id = UUID()
        let title: String
        var role: Role = .normal
        let run: () -> Void
    }
    let id = UUID()
    let title: String
    let message: String
    var buttons: [Button]
    var toggle: (title: String, value: Bool)? = nil
}

@Observable
@MainActor
final class AppModel {
    let menu = AnchoredMenu()
    let settings = AppSettings()
    let themeFile = ThemeFile.load()
    let catalog = ModelCatalog.load()
    let store: ModelStore
    let runtime: ModelRuntime
    let recents = RecentFiles()

    var session: Session?
    var toasts: [Toast] = []
    var consent: ConsentRequest?
    enum Host { case main, settings }
    @ObservationIgnored weak var settingsWindow: NSWindow?
    var confirmations: [Host: ConfirmRequest] = [:]
    var confirmToggle = false

    /// Capture the requesting window once. A later focus change must never move a dialog.
    func present(_ request: ConfirmRequest, in host: Host? = nil) {
        let target = host ?? (settingsWindow?.isKeyWindow == true ? .settings : .main)
        guard confirmations[target] == nil else { return }
        confirmToggle = request.toggle?.value ?? confirmToggle
        animate(.base) { confirmations[target] = request }
    }

    var isLoadingImage = false
    var mainWindowIsKey = true
    /// A view that just received a result hops once.
    var finishedPulse: ViewKind?
    var settingsTab: SettingsTab = .general
    var openSettingsAction: (() -> Void)?

    init() {
        store = ModelStore(catalog: catalog)
        runtime = ModelRuntime(store: store, settings: settings)
    }

    // MARK: Opening images

    func open(_ url: URL) {
        guardUnexported(then: "Open “\(url.lastPathComponent)”?") { [weak self] in self?.load { try ImageLoader.load(url: $0) }(url) }
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImageLoader.supportedTypes
        panel.allowsMultipleSelection = false
        panel.message = "Choose an image"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    func paste() {
        let pb = NSPasteboard.general
        guard pb.canReadObject(forClasses: [NSImage.self, NSURL.self], options: nil) else {
            show(Toast(kind: .info, message: "There’s no image on the clipboard."))
            return
        }
        guardUnexported(then: "Paste a new image?") { [weak self] in
            guard let self else { return }
            do {
                guard let image = try ImageLoader.load(pasteboard: pb) else {
                    self.show(Toast(kind: .info, message: "There’s no image on the clipboard."))
                    return
                }
                self.begin(image)
            } catch {
                self.show(Toast(kind: .error, message: error.localizedDescription, duration: nil))
            }
        }
    }

    private func load(_ loader: @escaping @Sendable (URL) throws -> LoadedImage) -> (URL) -> Void {
        { [weak self] url in
            guard let self else { return }
            self.isLoadingImage = true
            Task {
                do {
                    let image = try await Task.detached(priority: .userInitiated) { try loader(url) }.value
                    self.begin(image)
                    self.recents.add(image)
                } catch {
                    self.show(Toast(kind: .error, message: error.localizedDescription, duration: nil))
                }
                self.isLoadingImage = false
            }
        }
    }

    private func begin(_ image: LoadedImage) {
        session?.jobTask?.cancel()
        let s = Session(image: image, cutoutQuality: settings.stored.cutoutQuality, depthQuality: settings.stored.depthQuality)
        animate(.spatial) { session = s }
        if image.isReduced {
            show(Toast(kind: .info, message: "This image is large, so ZFight works on a \(Format.size(image.cgImage.width, image.cgImage.height)) copy. Exports are scaled back to \(Format.size(Int(image.fullSize.width), Int(image.fullSize.height))).", duration: 7))
        }
    }

    func closeImage() {
        guardUnexported(then: "Close “\(session?.image.name ?? "")”?") { [weak self] in
            self?.session?.jobTask?.cancel()
            animate(.spatial) { self?.session = nil }
        }
    }

    private func guardUnexported(then title: String, _ action: @escaping () -> Void) {
        guard let s = session, s.hasUnexportedResults else { action(); return }
        let kinds = s.availableOutputs.intersection(s.unexportedSet).map(\.title).sorted().joined(separator: ", ")
        present(ConfirmRequest(
            title: title,
            message: "These results from “\(s.image.name)” haven’t been exported: \(kinds.lowercased()). They’ll be lost.",
            buttons: [
                .init(title: "Cancel", role: .cancel) {},
                .init(title: "Export all…", role: .normal) { [weak self] in self?.exportAll(then: action) },
                .init(title: "Discard results", role: .destructive, run: action),
            ]))
    }

    // MARK: Running tools

    func run(_ tool: Tool) {
        guard let s = session else { return }
        let quality = tool == .cutout ? s.cutoutOptions.quality : s.depthOptions.quality
        if tool == .cutout && quality == .builtIn {
            startJob(tool, model: nil)
            return
        }
        guard let model = catalog.model(for: tool, quality: quality) else { return }
        if store.isInstalled(model.id) || store.downloads[model.id] != nil {
            startJob(tool, model: model)
        } else {
            animate(.base) { consent = ConsentRequest(tool: tool, model: model) }
        }
    }

    func approveDownload() {
        guard let c = consent else { return }
        animate(.base) { consent = nil }
        startJob(c.tool, model: c.model)
    }

    func declineDownload(useBuiltIn: Bool = false) {
        guard let c = consent else { return }
        animate(.base) { consent = nil }
        if useBuiltIn, c.tool == .cutout, let s = session {
            s.cutoutOptions.quality = .builtIn
            run(.cutout)
        }
    }

    /// Changing a model option re-runs the model when a result already exists.
    func setQuality(_ q: Quality, for tool: Tool) {
        guard let s = session else { return }
        if tool == .cutout {
            guard s.cutoutOptions.quality != q else { return }
            s.cutoutOptions.quality = q
            if s.cutoutRaw != nil || s.job?.tool == .cutout { run(.cutout) }
        } else {
            guard s.depthOptions.quality != q else { return }
            s.depthOptions.quality = q
            if s.depthRaw != nil || s.job?.tool == .depth { run(.depth) }
        }
    }

    private func startJob(_ tool: Tool, model: ModelInfo?) {
        guard let s = session else { return }
        s.jobTask?.cancel()
        let name = model?.name ?? BuiltIn.cutoutName
        let needsDownload = model.map { !store.isInstalled($0.id) } ?? false
        var job = Job(tool: tool, modelName: name, stage: needsDownload ? .downloading(0) : .running)
        job.estimate = model.map { runtime.estimatedSeconds($0) }
        job.device = model.flatMap { runtime.device(for: $0.id) } ?? (model == nil ? "Neural Engine" : nil)
        let jobID = job.id
        animate(.base) { s.job = job }
        if tool == .cutout, s.view == .original || s.view == .depth { animate(.spatial) { s.view = .cutout } }
        if tool == .depth, s.view != .depth { animate(.spatial) { s.view = .depth } }

        s.jobTask = Task { [weak self, weak s] in
            guard let self, let s else { return }
            let started = Date()
            do {
                let result: CIImage
                var device = "Neural Engine"
                if let model {
                    if !self.store.isInstalled(model.id) {
                        let watcher = Task { @MainActor in
                            while !Task.isCancelled {
                                if let d = self.store.downloads[model.id], s.job?.id == jobID { s.job?.stage = .downloading(d.progress) }
                                try? await Task.sleep(for: .milliseconds(100))
                            }
                        }
                        defer { watcher.cancel() }
                        try await self.store.install(model)
                    }
                    try Task.checkCancellation()
                    let ml = try await self.runtime.model(for: model) {
                        if s.job?.id == jobID { s.job?.stage = .loadingModel }
                    }
                    device = self.runtime.device(for: model.id) ?? device
                    if s.job?.id == jobID {
                        s.job?.device = device
                        s.job?.stage = .running
                        s.job?.started = Date()
                    }
                    self.runtime.setBusy(model.id, true)
                    defer { self.runtime.setBusy(model.id, false) }
                    let image = s.image
                    result = tool == .cutout
                        ? try await Inference.cutout(model: ml, info: model, image: image)
                        : try await Inference.depth(model: ml, info: model, image: image)
                } else {
                    result = try await Inference.builtInCutout(image: s.image)
                }
                try Task.checkCancellation()
                let seconds = Date().timeIntervalSince(started)
                if let model { self.runtime.jobFinished(model.id, seconds: seconds) }
                let quality = tool == .cutout ? s.cutoutOptions.quality : s.depthOptions.quality
                let info = ResultInfo(modelName: name, quality: quality, seconds: seconds, device: device)
                if tool == .cutout {
                    s.cutoutRaw = result
                    s.cutoutInfo = info
                } else {
                    s.depthRaw = result
                    s.depthInfo = info
                }
                animate(.base) { s.job = nil }
                self.pulse(tool == .cutout ? .cutout : .depth)
            } catch is CancellationError {
                if s.job?.id == jobID { animate(.base) { s.job = nil } }
            } catch ModelStore.StoreError.cancelled {
                if s.job?.id == jobID { animate(.base) { s.job = nil } }
            } catch {
                if s.job?.id == jobID { animate(.base) { s.job = nil } }
                self.report(error, tool: tool, model: model)
            }
        }
    }

    func cancelJob() {
        guard let s = session, let job = s.job else { return }
        s.jobTask?.cancel()
        if case .downloading = job.stage, let m = catalog.models.first(where: { $0.name == job.modelName }) {
            store.cancel(m.id)
        }
        animate(.base) { s.job = nil }
    }

    private func pulse(_ view: ViewKind) {
        finishedPulse = view
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            if finishedPulse == view { finishedPulse = nil }
        }
    }

    private func report(_ error: Error, tool: Tool, model: ModelInfo?) {
        var actions: [Toast.Action] = [Toast.Action(title: "Try again") { [weak self] in self?.run(tool) }]
        if model != nil, settings.stored.device != .cpu {
            actions.append(Toast.Action(title: "Use CPU") { [weak self] in
                self?.settings.stored.device = .cpu
                self?.run(tool)
            })
        }
        if model != nil {
            actions.append(Toast.Action(title: "Model manager") { [weak self] in self?.showModelManager() })
        }
        let what = tool == .cutout ? "Background removal" : "Depth map generation"
        show(Toast(kind: .error, message: "\(what) failed. \(error.localizedDescription)", actions: actions, duration: nil))
    }

    // MARK: Views

    func setView(_ v: ViewKind) {
        guard let s = session, s.view != v else { return }
        animate(.spatial) { s.view = v }
    }

    /// Switches the depth view to a preview (parallax or text), or back to the map.
    func toggleDepthPreview(_ preview: DepthPreview) {
        guard let s = session, s.depthRaw != nil else { return }
        animate(.base) {
            s.depthPreview = s.depthPreview == preview ? .map : preview
            if s.depthPreview != .map { s.view = .depth }
        }
    }

    func togglePanel() {
        animate(.base) { settings.stored.panelOpen.toggle() }
    }

    // MARK: Export

    func exportFolder(for s: Session) -> URL? {
        switch settings.stored.exportLocation {
        case .source: s.image.folder ?? settings.stored.lastExportFolder.map(URL.init(fileURLWithPath:))
        case .last: settings.stored.lastExportFolder.map(URL.init(fileURLWithPath:)) ?? s.image.folder
        case .fixed: settings.stored.exportFolder.map(URL.init(fileURLWithPath:)) ?? s.image.folder
        }
    }

    func exportCurrent() {
        guard let s = session else { return }
        guard let kind = s.currentOutput else {
            if s.view == .original { exportAll() } else { refuse("Nothing to export in this view yet.") }
            return
        }
        let panel = NSSavePanel()
        let format = settings.stored.depthFormat
        let ext = Exporter.fileExtension(kind, depthFormat: format)
        let name = Exporter.fileName(template: settings.stored.nameTemplate, name: s.image.url?.baseName ?? "image", kind: kind, ext: ext)
        panel.directoryURL = exportFolder(for: s)
        panel.nameFieldStringValue = panel.directoryURL.map {
            Exporter.uniqueURL(in: $0, fileName: name).lastPathComponent
        } ?? name
        panel.allowedContentTypes = [ext == "tiff" ? .tiff : .png]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let job = Exporter.job(kind, session: s, depthFormat: format) else { return }
        settings.stored.lastExportFolder = url.deletingLastPathComponent().path
        write([(job, url)]) { s.markExported([kind]) }
    }

    func exportAll(then: (() -> Void)? = nil) {
        guard let s = session else { return }
        let kinds = OutputKind.allCases.filter { s.availableOutputs.contains($0) }
        guard !kinds.isEmpty else { refuse("Run a tool first, then export its results."); return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export here"
        panel.message = "Exports \(kinds.map { $0.title.lowercased() }.joined(separator: ", ")). Existing files are never overwritten."
        panel.directoryURL = exportFolder(for: s)
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        settings.stored.lastExportFolder = folder.path
        let format = settings.stored.depthFormat
        let name = s.image.url?.baseName ?? "image"
        var jobs: [(ExportJob, URL)] = []
        for kind in kinds {
            guard let job = Exporter.job(kind, session: s, depthFormat: format) else { continue }
            let file = Exporter.fileName(template: settings.stored.nameTemplate, name: name, kind: kind,
                                         ext: Exporter.fileExtension(kind, depthFormat: format))
            jobs.append((job, folder.appendingPathComponent(file)))
        }
        write(jobs) {
            s.markExported(kinds)
            then?()
        }
    }

    private func write(_ jobs: [(ExportJob, URL)], done: @escaping () -> Void) {
        Task {
            do {
                let urls = try await Task.detached(priority: .userInitiated) {
                    try jobs.map { try Exporter.write($0.0, to: $0.1) }
                }.value
                done()
                let message = urls.count == 1 ? "Exported \(urls[0].lastPathComponent)" : "Exported \(urls.count) files to \(urls[0].deletingLastPathComponent().lastPathComponent)"
                show(Toast(kind: .success, message: message, actions: [
                    Toast.Action(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) },
                ]))
            } catch {
                show(Toast(kind: .error, message: error.localizedDescription, duration: nil))
            }
        }
    }

    func copyCurrent() {
        if let responder = NSApp.keyWindow?.firstResponder as? NSText {
            responder.copy(nil)
            return
        }
        guard let s = session else { return }
        do {
            if let kind = s.currentOutput, let job = Exporter.job(kind, session: s, depthFormat: settings.stored.depthFormat) {
                try Exporter.copy(job)
                let bits = kind == .depth && settings.stored.depthFormat != .png8 ? ", 16-bit" : ""
                show(Toast(kind: .success, message: "Copied \(kind.title.lowercased())\(kind == .cutout ? " with transparency" : bits)"))
            } else if s.view == .original {
                try Exporter.copy(s.image.ciImage)
                show(Toast(kind: .success, message: "Copied original"))
            } else {
                refuse("Nothing to copy in this view yet.")
            }
        } catch {
            show(Toast(kind: .error, message: error.localizedDescription, duration: nil))
        }
    }

    func pasteCommand() {
        if let responder = NSApp.keyWindow?.firstResponder as? NSText {
            responder.paste(nil)
            return
        }
        paste()
    }

    // MARK: Models

    func unloadAll() {
        let running = session?.job.map { job -> Bool in
            if case .downloading = job.stage { return false }
            return true
        } ?? false
        if running {
            present(ConfirmRequest(
                title: "Cancel the running job?",
                message: "A model is running. Unloading stops it first.",
                buttons: [
                    .init(title: "Keep running", role: .cancel) {},
                    .init(title: "Cancel and unload", role: .destructive) { [weak self] in
                        self?.cancelJob()
                        self?.runtime.unloadAll()
                        self?.show(Toast(kind: .info, message: "All models unloaded"))
                    },
                ]))
            return
        }
        let had = !runtime.loaded.isEmpty
        runtime.unloadAll()
        show(Toast(kind: .info, message: had ? "All models unloaded" : "No models are loaded"))
    }

    func unload(_ id: String) {
        if let busy = runtime.loaded.first(where: { $0.id == id }), busy.busy {
            present(ConfirmRequest(
                title: "Cancel the running job?",
                message: "\(busy.name) is running. Unloading stops it first.",
                buttons: [
                    .init(title: "Keep running", role: .cancel) {},
                    .init(title: "Cancel and unload", role: .destructive) { [weak self] in
                        self?.cancelJob()
                        self?.runtime.unload(id)
                    },
                ]))
            return
        }
        runtime.unload(id)
    }

    func showModelManager() {
        settingsTab = .models
        openSettingsAction?()
    }

    // MARK: Uninstall

    func uninstall() {
        present(ConfirmRequest(
            title: "Uninstall ZFight?",
            message: "ZFight moves itself to the Trash and quits. Your images and exported files aren’t touched.",
            buttons: [
                .init(title: "Cancel", role: .cancel) {},
                .init(title: "Uninstall", role: .destructive) { [weak self] in self?.performUninstall() },
            ],
            toggle: ("Also remove downloaded models and settings (\(Format.bytes(store.totalInstalledBytes)))", true)))
    }

    private func performUninstall() {
        runtime.unloadAll()
        if confirmToggle { try? FileManager.default.removeItem(at: AppPaths.root) }
        let app = Bundle.main.bundleURL
        if app.pathExtension == "app" {
            NSWorkspace.shared.recycle([app]) { _, _ in
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        } else {
            NSApp.terminate(nil)
        }
    }

    // MARK: Feedback

    func show(_ toast: Toast) {
        animate(.base) {
            toasts.append(toast)
            if toasts.count > 3 { toasts.removeFirst() }
        }
        if let d = toast.duration {
            Task {
                try? await Task.sleep(for: .seconds(d))
                dismiss(toast)
            }
        }
    }

    func dismiss(_ toast: Toast) {
        animate(.base) { toasts.removeAll { $0.id == toast.id } }
    }

    /// A refused action: a small sideways shake, no dialog.
    var shakeTrigger = 0
    var shakeMessage: String?

    func refuse(_ message: String) {
        shakeMessage = message
        shakeTrigger += 1
        show(Toast(kind: .info, message: message, duration: 2.5))
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, processing, export, models
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .processing: "Processing"
        case .export: "Export"
        case .models: "Models"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .processing: "cpu"
        case .export: "square.and.arrow.up"
        case .models: "shippingbox"
        }
    }
}

extension Session {
    var unexportedSet: Set<OutputKind> { unexported }
}
