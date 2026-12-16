import CoreML
import CryptoKit
import Foundation
import Observation

/// Installed models on disk and downloads in progress.
///
/// Downloads only start after the person approves them. Each file is fetched with HTTP range
/// requests into a staging folder, so an interrupted download resumes where it stopped (also
/// after a relaunch). Every file is checked against its SHA-256 before the package is compiled
/// and moved into place. Cancelling deletes everything downloaded so far.
@Observable
@MainActor
final class ModelStore {
    struct Download: Equatable {
        enum Phase: Equatable { case downloading, verifying, compiling }
        var phase: Phase = .downloading
        var received: Int64 = 0
        var total: Int64
        var progress: Double { total > 0 ? Double(received) / Double(total) : 0 }
    }

    enum StoreError: LocalizedError {
        case checksum(String)
        case http(Int)
        case cancelled

        var errorDescription: String? {
            switch self {
            case .checksum(let file): "A downloaded file didn’t match its checksum (\(file)). It was deleted; try again."
            case .http(let code): "The download server answered with an error (HTTP \(code)). Try again later."
            case .cancelled: "The download was cancelled."
            }
        }
    }

    let catalog: ModelCatalog
    private(set) var installed: Set<String> = []
    private(set) var downloads: [String: Download] = [:]
    private var activeDownloaders: [String: RangeDownloader] = [:]
    private var installTasks: [String: Task<Void, Error>] = [:]
    private var cancelled: Set<String> = []

    init(catalog: ModelCatalog) {
        self.catalog = catalog
        refresh()
    }

    func refresh() {
        installed = Set(catalog.models.map(\.id).filter { FileManager.default.fileExists(atPath: compiledURL($0).path) })
    }

    func compiledURL(_ id: String) -> URL { AppPaths.models.appendingPathComponent("\(id).mlmodelc", isDirectory: true) }
    private func stagingURL(_ id: String) -> URL { AppPaths.staging.appendingPathComponent(id, isDirectory: true) }

    func isInstalled(_ id: String) -> Bool { installed.contains(id) }

    /// Bytes already downloaded for an unfinished download (resumable).
    func partialBytes(_ id: String) -> Int64 {
        guard let model = catalog.model(id: id) else { return 0 }
        return model.files.reduce(0) { sum, f in
            let url = stagingURL(id).appendingPathComponent(f.path)
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
            return sum + size
        }
    }

    func diskSize(_ id: String) -> Int64 {
        directorySize(compiledURL(id))
    }

    var totalInstalledBytes: Int64 { installed.reduce(0) { $0 + diskSize($1) } }

    /// True when every tool has at least one installed model (or the built-in engine).
    var worksOffline: Bool {
        catalog.models.contains { $0.tool == .depth && installed.contains($0.id) }
    }

    // MARK: Install

    /// Downloads, verifies and compiles a model. Returns when it is ready to load.
    func install(_ model: ModelInfo) async throws {
        if isInstalled(model.id) { return }
        if let existing = installTasks[model.id] { return try await existing.value }
        cancelled.remove(model.id)
        let task = Task { try await self.performInstall(model) }
        installTasks[model.id] = task
        defer { installTasks[model.id] = nil }
        try await task.value
    }

    private func performInstall(_ model: ModelInfo) async throws {
        let staging = stagingURL(model.id)
        downloads[model.id] = Download(received: partialBytes(model.id), total: model.bytes)
        defer {
            // The downloader has closed its handle. Clean up before the row
            // reads partialBytes again or a new install reuses this directory.
            if cancelled.remove(model.id) != nil { try? FileManager.default.removeItem(at: staging) }
            activeDownloaders[model.id] = nil
            downloads[model.id] = nil
        }

        var doneBefore: Int64 = 0
        for file in model.files {
            try Task.checkCancellation()
            let dest = staging.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            let base = doneBefore
            let downloader = RangeDownloader(url: file.url, destination: dest, expectedSize: file.size) { [weak self] got in
                Task { @MainActor in
                    guard let self, var d = self.downloads[model.id] else { return }
                    d.received = base + got
                    self.downloads[model.id] = d
                }
            }
            activeDownloaders[model.id] = downloader
            try await downloader.run()
            if cancelled.contains(model.id) { throw StoreError.cancelled }
            doneBefore += file.size
        }

        downloads[model.id]?.phase = .verifying
        for file in model.files {
            let url = staging.appendingPathComponent(file.path)
            let hash = try await Task.detached(priority: .utility) { try sha256(of: url) }.value
            if hash != file.sha256 {
                try? FileManager.default.removeItem(at: url)
                throw StoreError.checksum((file.path as NSString).lastPathComponent)
            }
        }
        if cancelled.contains(model.id) { throw StoreError.cancelled }

        downloads[model.id]?.phase = .compiling
        let package = staging.appendingPathComponent(model.package)
        let compiled = try await MLModel.compileModel(at: package)
        defer { try? FileManager.default.removeItem(at: compiled) }
        try Task.checkCancellation()
        let dest = compiledURL(model.id)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: compiled, to: dest)
        try? FileManager.default.removeItem(at: staging)
        refresh()
    }

    /// Stops a download and removes every partial file.
    func cancel(_ id: String) {
        cancelled.insert(id)
        activeDownloaders[id]?.cancel()
        installTasks[id]?.cancel()
    }

    func delete(_ id: String) {
        try? FileManager.default.removeItem(at: compiledURL(id))
        try? FileManager.default.removeItem(at: stagingURL(id))
        refresh()
    }

    func deleteAll() {
        try? FileManager.default.removeItem(at: AppPaths.models)
        try? FileManager.default.removeItem(at: AppPaths.staging)
        refresh()
    }
}

// MARK: - Helpers

private func directorySize(_ url: URL) -> Int64 {
    guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
    var total: Int64 = 0
    for case let f as URL in e {
        total += Int64((try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
    }
    return total
}

func sha256(of url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

/// Downloads one file with HTTP range requests, appending to whatever is already on disk.
final class RangeDownloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL
    private let destination: URL
    private let expectedSize: Int64
    private let onProgress: (Int64) -> Void
    private var handle: FileHandle?
    private var received: Int64 = 0
    private var continuation: CheckedContinuation<Void, Error>?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var lastReport = Date.distantPast

    init(url: URL, destination: URL, expectedSize: Int64, onProgress: @escaping (Int64) -> Void) {
        self.url = url
        self.destination = destination
        self.expectedSize = expectedSize
        self.onProgress = onProgress
    }

    func run() async throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: destination.path) { fm.createFile(atPath: destination.path, contents: nil) }
        let existing = (try? fm.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? 0
        received = existing
        if received == expectedSize { onProgress(received); return }
        if received > expectedSize {
            try Data().write(to: destination)
            received = 0
        }

        var request = URLRequest(url: url)
        if received > 0 { request.setValue("bytes=\(received)-", forHTTPHeaderField: "Range") }
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: queue)
        self.session = session
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                continuation = c
                let task = session.dataTask(with: request)
                self.task = task
                task.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    func cancel() { task?.cancel() }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else { completionHandler(.cancel); return }
        do {
            let h = try FileHandle(forWritingTo: destination)
            switch http.statusCode {
            case 206:
                try h.seekToEnd()
            case 200:
                // Server ignored the range: start over.
                try h.truncate(atOffset: 0)
                received = 0
            default:
                try? h.close()
                finish(ModelStore.StoreError.http(http.statusCode))
                completionHandler(.cancel)
                return
            }
            handle = h
            completionHandler(.allow)
        } catch {
            finish(error)
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try handle?.write(contentsOf: data)
            received += Int64(data.count)
            if Date().timeIntervalSince(lastReport) > 0.1 {
                lastReport = Date()
                onProgress(received)
            }
        } catch {
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        handle = nil
        onProgress(received)
        if let error {
            finish((error as? URLError)?.code == .cancelled ? ModelStore.StoreError.cancelled : error)
        } else if received != expectedSize {
            finish(ModelStore.StoreError.http(0))
        } else {
            finish(nil)
        }
    }

    private func finish(_ error: Error?) {
        guard let c = continuation else { return }
        continuation = nil
        session?.finishTasksAndInvalidate()
        if let error { c.resume(throwing: error) } else { c.resume() }
    }
}
