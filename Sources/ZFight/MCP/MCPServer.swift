import CoreImage
import Foundation

/// `ZFight --mcp`: a Model Context Protocol server on stdin/stdout, so agents can remove backgrounds
/// and make depth maps with the same models, processing and exporter as the app. No window opens.
///
/// Models are never downloaded without the person's say-so. A tool that needs a model that isn't
/// installed fails and names it (size, licence). `install_model` then asks the person directly when
/// the client supports MCP elicitation; otherwise the agent must have asked and pass `user_confirmed`.
@MainActor
final class MCPServer {
    static let commandFlag = "--mcp"

    static func run() -> Never {
        let server = MCPServer()
        Thread.detachNewThread {
            while let line = readLine(strippingNewline: true) {
                guard let data = line.data(using: .utf8), !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                DispatchQueue.main.async { MainActor.assumeIsolated { server.receive(data) } }
            }
            // Input closed: finish calls already running, then quit.
            DispatchQueue.main.async { MainActor.assumeIsolated { server.exitWhenIdle() } }
        }
        RunLoop.main.run()
        exit(0)
    }

    private let settings = AppSettings()
    private let catalog = ModelCatalog.load()
    private let store: ModelStore
    private let runtime: ModelRuntime

    private var clientCanElicit = false
    private var nextRequest = 1
    private var pending: [String: CheckedContinuation<[String: Any], Never>] = [:]
    private var running: [String: Task<Void, Never>] = [:]

    private init() {
        store = ModelStore(catalog: catalog)
        runtime = ModelRuntime(store: store, settings: settings)
    }

    private var closing = false

    private func exitWhenIdle() {
        closing = true
        // Nobody can answer a question any more: treat it as declined.
        for continuation in pending.values { continuation.resume(returning: ["result": ["action": "cancel"]]) }
        pending = [:]
        if running.isEmpty { exit(0) }
    }

    // MARK: JSON-RPC

    private func receive(_ data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
            return
        }
        if let batch = object as? [[String: Any]] { batch.forEach(handle) }
        else if let message = object as? [String: Any] { handle(message) }
    }

    private func handle(_ message: [String: Any]) {
        let id = message["id"]
        guard let method = message["method"] as? String else {
            // A response to one of our own requests (elicitation).
            if let key = id.map(Self.key), let continuation = pending.removeValue(forKey: key) {
                continuation.resume(returning: message)
            }
            return
        }
        let params = message["params"] as? [String: Any] ?? [:]
        guard let id, !(id is NSNull) else {
            if method == "notifications/cancelled", let request = params["requestId"] {
                running.removeValue(forKey: Self.key(request))?.cancel()
            }
            return
        }
        switch method {
        case "initialize":
            let capabilities = params["capabilities"] as? [String: Any] ?? [:]
            clientCanElicit = capabilities["elicitation"] != nil
            let requested = params["protocolVersion"] as? String
            let supported = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
            reply(id, [
                "protocolVersion": requested.flatMap { supported.contains($0) ? $0 : nil } ?? supported[1],
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "zfight", "title": "ZFight", "version": Self.version],
                "instructions": Self.instructions,
            ])
        case "ping":
            reply(id, [:])
        case "tools/list":
            reply(id, ["tools": MCPTools.definitions])
        case "tools/call":
            let key = Self.key(id)
            let progressToken = (params["_meta"] as? [String: Any])?["progressToken"]
            running[key] = Task {
                let result = await self.call(params["name"] as? String ?? "",
                                             MCPArguments(params["arguments"] as? [String: Any] ?? [:]),
                                             progress: progressToken.map { token in { self.progress(token, $0, $1, $2) } })
                self.running[key] = nil
                self.reply(id, result)
                if self.closing && self.running.isEmpty { exit(0) }
            }
        default:
            send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
        }
    }

    private func reply(_ id: Any, _ result: [String: Any]) {
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func progress(_ token: Any, _ done: Double, _ total: Double?, _ message: String) {
        var params: [String: Any] = ["progressToken": token, "progress": done, "message": message]
        if let total { params["total"] = total }
        send(["jsonrpc": "2.0", "method": "notifications/progress", "params": params])
    }

    private func send(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }

    /// Request ids are strings or numbers; keep the two apart (“1” is not 1).
    private static func key(_ id: Any) -> String {
        if let s = id as? String { return "s:\(s)" }
        if let n = id as? NSNumber { return "n:\(n)" }
        return "?:\(id)"
    }

    /// Asks the person through the client. nil: the client can't ask, so the caller falls back.
    private func elicit(_ message: String) async -> Bool? {
        guard clientCanElicit else { return nil }
        let id = "zfight-\(nextRequest)"
        nextRequest += 1
        let response = await withCheckedContinuation { continuation in
            pending[Self.key(id)] = continuation
            send(["jsonrpc": "2.0", "id": id, "method": "elicitation/create", "params": [
                "message": message,
                "requestedSchema": [
                    "type": "object",
                    "properties": ["approve": ["type": "boolean", "title": "Download this model", "default": false]],
                    "required": ["approve"],
                ],
            ]])
        }
        guard response["error"] == nil, let result = response["result"] as? [String: Any] else { return nil }
        guard result["action"] as? String == "accept" else { return false }
        return (result["content"] as? [String: Any])?["approve"] as? Bool ?? false
    }

    // MARK: Tools

    typealias Progress = (Double, Double?, String) -> Void

    private func call(_ name: String, _ args: MCPArguments, progress: Progress?) async -> [String: Any] {
        do {
            let structured: [String: Any]
            switch name {
            case "list_models": structured = listModels()
            case "remove_background": structured = try await removeBackground(args, progress: progress)
            case "generate_depth_map": structured = try await generateDepthMap(args, progress: progress)
            case "install_model": structured = try await installModel(args, progress: progress)
            default: throw MCPError("Unknown tool “\(name)”. Call tools/list to see what ZFight offers.")
            }
            let text = (try? JSONSerialization.data(withJSONObject: structured, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return ["content": [["type": "text", "text": text]], "structuredContent": structured, "isError": false]
        } catch is CancellationError {
            return failure("Cancelled.")
        } catch ModelStore.StoreError.cancelled {
            return failure("The download was cancelled. Partial files were deleted.")
        } catch {
            return failure((error as? MCPError)?.message ?? error.localizedDescription)
        }
    }

    private func failure(_ message: String) -> [String: Any] {
        ["content": [["type": "text", "text": message]], "isError": true]
    }

    private func describe(_ m: ModelInfo) -> [String: Any] {
        [
            "id": m.id, "tool": m.tool == .cutout ? "remove_background" : "generate_depth_map",
            "quality": m.quality.rawValue, "name": m.name, "download_size": Format.bytes(m.bytes),
            "download_bytes": m.bytes, "licence": m.licence, "non_commercial": m.nonCommercial,
            "source": m.sourceURL.absoluteString, "installed": store.isInstalled(m.id),
        ]
    }

    private func listModels() -> [String: Any] {
        let builtIn: [String: Any] = [
            "id": BuiltIn.cutoutID, "tool": "remove_background", "quality": Quality.builtIn.rawValue,
            "name": BuiltIn.cutoutName, "download_size": "none", "download_bytes": 0, "licence": "Part of macOS",
            "non_commercial": false, "installed": true,
        ]
        return [
            "models": [builtIn] + catalog.models.map(describe),
            "defaults": ["remove_background": settings.stored.cutoutQuality.rawValue,
                         "generate_depth_map": settings.stored.depthQuality.rawValue],
            "models_folder": AppPaths.models.path,
        ]
    }

    /// The model for a quality level, which must already be installed. Never downloads.
    private func installedModel(_ tool: Tool, _ quality: Quality) throws -> ModelInfo? {
        if tool == .cutout && quality == .builtIn { return nil }
        guard let model = catalog.model(for: tool, quality: quality) else {
            throw MCPError("There’s no \(quality.rawValue) model for \(tool == .cutout ? "background removal" : "depth maps").")
        }
        guard store.isInstalled(model.id) else {
            let alternatives = catalog.models.filter { $0.tool == tool && store.isInstalled($0.id) }.map(\.quality.rawValue)
                + (tool == .cutout ? [Quality.builtIn.rawValue] : [])
            throw MCPError("""
            The \(quality.rawValue) model, \(model.name), isn’t installed. It is a \(Format.bytes(model.bytes)) download \
            from \(model.sourceURL.absoluteString) under the \(model.licence) licence\(model.nonCommercial ? " (non-commercial use only)" : "").
            Ask the user whether to download it. Only if they agree, call install_model with model_id "\(model.id)" \
            and user_confirmed true, then try again.\
            \(alternatives.isEmpty ? "" : " Installed alternatives that need no download: quality \(alternatives.map { "“\($0)”" }.joined(separator: ", ")).")
            """)
        }
        return model
    }

    private func installModel(_ args: MCPArguments, progress: Progress?) async throws -> [String: Any] {
        let id = try args.string("model_id", required: true)!
        guard let model = catalog.model(id: id) else {
            if id == BuiltIn.cutoutID { return ["model": id, "installed": true, "message": "The built-in model is part of macOS."] }
            throw MCPError("Unknown model “\(id)”. list_models shows the ids.")
        }
        if store.isInstalled(id) { return ["model": describe(model), "message": "\(model.name) is already installed."] }

        let prompt = "ZFight wants to download \(model.name) (\(Format.bytes(model.bytes)), \(model.licence) licence\(model.nonCommercial ? ", non-commercial use only" : "")) from \(model.sourceURL.absoluteString)."
        switch await elicit(prompt) {
        case true?: break
        case false?: throw MCPError("The user declined the download of \(model.name). Don’t ask again unless they bring it up.")
        case nil:
            guard args.bool("user_confirmed") == true else {
                throw MCPError("Not downloaded. Ask the user first: “Download \(model.name)? It’s \(Format.bytes(model.bytes)), \(model.licence) licence\(model.nonCommercial ? " (non-commercial use only)" : "").” Call install_model again with user_confirmed true only if they say yes.")
            }
        }

        let watcher = Task { @MainActor in
            var last = -1.0
            while !Task.isCancelled {
                if let d = self.store.downloads[id] {
                    let phase = switch d.phase { case .downloading: "Downloading"; case .verifying: "Verifying"; case .compiling: "Compiling" }
                    if d.progress - last >= 0.01 || d.phase != .downloading {
                        last = d.progress
                        progress?(Double(d.received), Double(d.total), "\(phase) \(model.name)")
                    }
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { watcher.cancel() }
        do {
            try await withTaskCancellationHandler {
                try await store.install(model)
            } onCancel: {
                Task { @MainActor in self.store.cancel(id) }
            }
        }
        return ["model": describe(model), "message": "\(model.name) is installed."]
    }

    private func load(_ url: URL) async throws -> LoadedImage {
        try await Task.detached(priority: .userInitiated) { try ImageLoader.load(url: url) }.value
    }

    private func infer(_ tool: Tool, _ model: ModelInfo?, _ image: LoadedImage, progress: Progress?) async throws -> (CIImage, ResultInfo) {
        let started = Date()
        guard let model else {
            progress?(0, nil, "Running \(BuiltIn.cutoutName)")
            let result = try await Inference.builtInCutout(image: image)
            return (result, ResultInfo(modelName: BuiltIn.cutoutName, quality: .builtIn, seconds: Date().timeIntervalSince(started), device: "Neural Engine"))
        }
        let ml = try await runtime.model(for: model) { progress?(0, nil, "Loading \(model.name)") }
        try Task.checkCancellation()
        progress?(0, nil, "Running \(model.name)")
        runtime.setBusy(model.id, true)
        defer { runtime.setBusy(model.id, false) }
        let result = tool == .cutout
            ? try await Inference.cutout(model: ml, info: model, image: image)
            : try await Inference.depth(model: ml, info: model, image: image)
        try Task.checkCancellation()
        let seconds = Date().timeIntervalSince(started)
        runtime.jobFinished(model.id, seconds: seconds)
        return (result, ResultInfo(modelName: model.name, quality: model.quality, seconds: seconds,
                                   device: runtime.device(for: model.id) ?? "Neural Engine"))
    }

    private func removeBackground(_ args: MCPArguments, progress: Progress?) async throws -> [String: Any] {
        let input = try args.inputURL()
        let quality = try args.quality("quality", levels: Quality.cutoutLevels) ?? settings.stored.cutoutQuality
        let model = try installedModel(.cutout, quality)
        let image = try await load(input)
        let s = Session(image: image, cutoutQuality: quality, depthQuality: settings.stored.depthQuality)
        try applyCutoutOptions(args, to: &s.cutoutOptions)

        let (raw, info) = try await infer(.cutout, model, image, progress: progress)
        s.cutoutRaw = raw
        s.cutoutInfo = info

        let output = try args.outputURL("output")
        var outputs: [(OutputKind, URL?)] = [(.cutout, output)]
        if args.bool("matte") == true || args.text("matte_output") != nil {
            // Without its own path, the matte goes next to the cutout.
            let folder = output.map { $0.hasDirectoryPath ? $0 : $0.deletingLastPathComponent() }
            outputs.append((.matte, try args.outputURL("matte_output") ?? folder))
        }
        let written = try await write(outputs, session: s, input: input, depthFormat: settings.stored.depthFormat)
        return result(written, info: info, image: image)
    }

    private func generateDepthMap(_ args: MCPArguments, progress: Progress?) async throws -> [String: Any] {
        let input = try args.inputURL()
        let quality = try args.quality("quality", levels: Quality.depthLevels) ?? settings.stored.depthQuality
        let model = try installedModel(.depth, quality)
        var options = DepthOptions(quality: quality)
        options.invert = args.bool("invert") ?? false
        options.near = try args.number("near", in: 0...1) ?? 1
        options.far = try args.number("far", in: 0...1) ?? 0
        options.curve = try args.number("curve", in: -1...1) ?? 0
        options.smoothing = try args.number("smoothing", in: 0...1) ?? 0
        options.subjectOnly = args.bool("subject_only") ?? false
        if let bg = try args.choice("subject_background", SubjectBackground.allCases.map(\.rawValue)) {
            options.subjectBackground = SubjectBackground(rawValue: bg)!
        }
        if let map = try args.choice("color_map", DepthColorMap.allCases.map(\.rawValue)) {
            options.colorMap = DepthColorMap(rawValue: map)!
        }
        let output = try args.outputURL("output")
        var format = settings.stored.depthFormat
        if let f = try args.choice("format", DepthExportFormat.allCases.map(\.rawValue)) {
            format = DepthExportFormat(rawValue: f)!
        } else if let ext = output?.pathExtension.lowercased(), ext == "tif" || ext == "tiff" {
            format = .tiff16
        }

        // Subject-only masking needs a cutout first.
        var subjectModel: ModelInfo?
        if options.subjectOnly {
            let q = try args.quality("subject_quality", levels: Quality.cutoutLevels) ?? .builtIn
            subjectModel = try installedModel(.cutout, q)
        }

        let image = try await load(input)
        let s = Session(image: image, cutoutQuality: subjectModel?.quality ?? .builtIn, depthQuality: quality)
        if options.subjectOnly {
            let (matte, matteInfo) = try await infer(.cutout, subjectModel, image, progress: progress)
            s.cutoutRaw = matte
            s.cutoutInfo = matteInfo
        }
        s.depthOptions = options
        let (raw, info) = try await infer(.depth, model, image, progress: progress)
        s.depthRaw = raw
        s.depthInfo = info

        let kind: OutputKind = options.colorMap == .gray ? .depth : .depthColor
        let written = try await write([(kind, output)], session: s, input: input, depthFormat: format)
        return result(written, info: info, image: image)
    }

    private func applyCutoutOptions(_ args: MCPArguments, to o: inout CutoutOptions) throws {
        if let edge = try args.choice("edge", EdgeMode.allCases.map(\.rawValue)) { o.edgeMode = EdgeMode(rawValue: edge)! }
        o.feather = try args.number("feather", in: 0...50) ?? o.feather
        o.shift = try args.number("grow", in: -50...50) ?? o.shift
        o.threshold = try args.number("threshold", in: 0...1) ?? o.threshold
    }

    /// Writes at full resolution. Never overwrites: an existing name gets “ 2”, “ 3”…
    private func write(_ outputs: [(OutputKind, URL?)], session s: Session, input: URL, depthFormat: DepthExportFormat) async throws -> [(OutputKind, URL)] {
        var jobs: [(OutputKind, ExportJob, URL)] = []
        for (kind, requested) in outputs {
            guard let job = Exporter.job(kind, session: s, depthFormat: depthFormat) else { throw ExportError.render }
            let ext = Exporter.fileExtension(kind, depthFormat: depthFormat)
            let defaultName = Exporter.fileName(template: settings.stored.nameTemplate, name: input.baseName, kind: kind, ext: ext)
            let url: URL
            if let requested {
                url = requested.hasDirectoryPath ? requested.appendingPathComponent(defaultName) : requested
            } else {
                url = input.deletingLastPathComponent().appendingPathComponent(defaultName)
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            jobs.append((kind, job, url))
        }
        let pairs = jobs.map { ($0.1, $0.2) }
        let urls = try await Task.detached(priority: .userInitiated) { try pairs.map { try Exporter.write($0.0, to: $0.1) } }.value
        return zip(jobs.map(\.0), urls).map { ($0, $1) }
    }

    private func result(_ written: [(OutputKind, URL)], info: ResultInfo, image: LoadedImage) -> [String: Any] {
        [
            "files": written.map { ["kind": $0.0.rawValue, "path": $0.1.path] },
            "model": info.modelName,
            "quality": info.quality.rawValue,
            "seconds": NSDecimalNumber(string: String(format: "%.2f", info.seconds)),
            "size": ["width": Int(image.fullSize.width), "height": Int(image.fullSize.height)],
        ]
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// The command an MCP client runs to start this server.
    static var launchCommand: String {
        let path = Bundle.main.executableURL?.path ?? "/Applications/ZFight.app/Contents/MacOS/ZFight"
        return "\(path) \(commandFlag)"
    }

    private static let instructions = """
    ZFight removes image backgrounds and makes depth maps locally on this Mac (Apple Silicon, Core ML).
    Pass absolute file paths. Results are written as files and never overwrite existing ones.
    Background removal with quality "builtIn" needs no download. Other quality levels need a model that may not \
    be installed yet: never install a model without asking the user first. Tell them the model's name, download \
    size and licence (list_models has them), and call install_model only after they agree.
    """
}

struct MCPError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Typed access to a tool call's arguments, with errors an agent can act on.
struct MCPArguments {
    let raw: [String: Any]
    init(_ raw: [String: Any]) { self.raw = raw }

    func string(_ key: String, required: Bool = false) throws -> String? {
        guard let value = raw[key], !(value is NSNull) else {
            if required { throw MCPError("“\(key)” is required.") }
            return nil
        }
        guard let s = value as? String, !s.isEmpty else { throw MCPError("“\(key)” must be a non-empty string.") }
        return s
    }

    /// The string, or nil when it is missing or not a string.
    func text(_ key: String) -> String? { raw[key] as? String }

    func bool(_ key: String) -> Bool? { raw[key] as? Bool }

    func number(_ key: String, in range: ClosedRange<Double>) throws -> Double? {
        guard let value = raw[key], !(value is NSNull) else { return nil }
        guard let n = (value as? NSNumber)?.doubleValue, !(value is Bool) else { throw MCPError("“\(key)” must be a number.") }
        guard range.contains(n) else { throw MCPError("“\(key)” must be between \(range.lowerBound) and \(range.upperBound).") }
        return n
    }

    func choice(_ key: String, _ allowed: [String]) throws -> String? {
        guard let s = try string(key, required: false) else { return nil }
        guard allowed.contains(s) else { throw MCPError("“\(key)” must be one of \(allowed.joined(separator: ", ")).") }
        return s
    }

    func quality(_ key: String, levels: [Quality]) throws -> Quality? {
        try choice(key, levels.map(\.rawValue)).flatMap(Quality.init(rawValue:))
    }

    func path(_ key: String) throws -> URL? {
        guard let s = try string(key, required: false) else { return nil }
        let expanded = (s as NSString).expandingTildeInPath
        let isDir = s.hasSuffix("/") || (try? URL(fileURLWithPath: expanded).resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        return URL(fileURLWithPath: expanded, isDirectory: isDir,
                   relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)).standardizedFileURL
    }

    func inputURL() throws -> URL {
        guard let url = try path("input") else { throw MCPError("“input” is required: the path of an image file.") }
        guard FileManager.default.fileExists(atPath: url.path), !url.hasDirectoryPath else {
            throw MCPError("There’s no image file at \(url.path).")
        }
        return url
    }

    func outputURL(_ key: String) throws -> URL? { try path(key) }
}
