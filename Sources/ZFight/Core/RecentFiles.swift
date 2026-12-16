import AppKit
import CryptoKit
import Foundation
import Observation

/// Recently opened files with thumbnails, shown on the start screen.
@Observable
@MainActor
final class RecentFiles {
    struct Entry: Codable, Identifiable, Equatable {
        var path: String
        var opened: Date
        var thumbnail: String
        var id: String { path }
        var url: URL { URL(fileURLWithPath: path) }
        var name: String { url.lastPathComponent }
    }

    private(set) var entries: [Entry] = []
    private var thumbs: [String: NSImage] = [:]
    private let indexURL = AppPaths.recents.appendingPathComponent("recents.json")
    private let limit = 12

    init() {
        if let data = try? Data(contentsOf: indexURL),
           let list = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = list.filter { FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    func thumbnail(_ entry: Entry) -> NSImage? {
        if let t = thumbs[entry.thumbnail] { return t }
        let t = NSImage(contentsOf: AppPaths.recents.appendingPathComponent(entry.thumbnail))
        thumbs[entry.thumbnail] = t
        return t
    }

    func add(_ image: LoadedImage) {
        guard let url = image.url else { return }
        let key = SHA256.hash(data: Data(url.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let file = "\(key).jpg"
        if let data = ImageLoader.thumbnail(image.cgImage) {
            try? data.write(to: AppPaths.recents.appendingPathComponent(file))
            thumbs[file] = nil
        }
        entries.removeAll { $0.path == url.path }
        entries.insert(Entry(path: url.path, opened: Date(), thumbnail: file), at: 0)
        if entries.count > limit {
            for e in entries[limit...] { try? FileManager.default.removeItem(at: AppPaths.recents.appendingPathComponent(e.thumbnail)) }
            entries = Array(entries.prefix(limit))
        }
        save()
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    func remove(_ entry: Entry) {
        entries.removeAll { $0 == entry }
        try? FileManager.default.removeItem(at: AppPaths.recents.appendingPathComponent(entry.thumbnail))
        save()
    }

    func clear() {
        for e in entries { try? FileManager.default.removeItem(at: AppPaths.recents.appendingPathComponent(e.thumbnail)) }
        entries = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: indexURL, options: .atomic) }
    }
}
