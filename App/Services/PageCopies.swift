import Foundation
import Observation
import WebKit

/// Keeps whole pages, with their pictures, so the reading list works without a connection. Copies stay on this Mac.
@Observable
final class PageCopies {
    private(set) var ids: Set<UUID> = []
    @ObservationIgnored private let folder: URL
    /// A page with very large files in it is better read online.
    private static let largest = 80_000_000

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        ids = Set(names.compactMap { UUID(uuidString: String($0.prefix(36))) })
    }

    private func file(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).webarchive", directoryHint: .notDirectory) }

    /// Copies the page that is open in this view.
    func keep(_ view: WKWebView, as id: UUID) async {
        let data: Data? = await withCheckedContinuation { done in
            view.createWebArchiveData { done.resume(returning: try? $0.get()) }
        }
        guard let data, data.count < Self.largest, await Self.write(data, to: file(id)) else { return }
        ids.insert(id)
    }

    func read(_ id: UUID) async -> Data? { ids.contains(id) ? await Self.read(file(id)) : nil }

    func remove(_ id: UUID) {
        guard ids.remove(id) != nil else { return }
        try? FileManager.default.removeItem(at: file(id))
    }

    @concurrent private static func write(_ data: Data, to file: URL) async -> Bool { (try? data.write(to: file, options: .atomic)) != nil }
    @concurrent private static func read(_ file: URL) async -> Data? { try? Data(contentsOf: file) }
}
