import AppKit
import CryptoKit
import Observation

/// Finds, shrinks and caches website icons.
@Observable
final class IconStore {
    /// Counts up when an icon arrives, so views that had none look again.
    private(set) var revision = 0
    @ObservationIgnored private let memory = NSCache<NSString, NSImage>()
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let session: URLSession

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 12
        session = URLSession(configuration: configuration)
        memory.countLimit = 400
    }

    func cached(_ host: String) -> NSImage? { memory.object(forKey: host as NSString) }

    func stored(_ host: String) async -> NSImage? {
        if let image = cached(host) { return image }
        guard let data = await Self.read(file(for: host)), let image = NSImage(data: data) else { return nil }
        memory.setObject(image, forKey: host as NSString)
        return image
    }

    func fetch(_ candidates: [URL], for page: URL, remember: Bool) async -> NSImage? {
        let host = page.displayHost
        var urls = candidates
        if let fallback = URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL { urls.append(fallback) }
        for url in urls {
            guard let data = await load(url), let small = await Self.shrink(data), let image = NSImage(data: small) else { continue }
            if remember {
                if cached(host) == nil { revision += 1 }
                memory.setObject(image, forKey: host as NSString)
                await Self.write(small, to: file(for: host))
            }
            return image
        }
        return nil
    }

    func clear() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func load(_ url: URL) async -> Data? {
        if url.scheme == "data" { return try? Data(contentsOf: url) }
        guard url.isWeb, let (data, response) = try? await session.data(from: url),
            (response as? HTTPURLResponse).map({ $0.statusCode == 200 }) ?? true, data.count < 2_000_000
        else { return nil }
        return data
    }

    private func file(for host: String) -> URL {
        let name = SHA256.hash(data: Data(host.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: name + ".png")
    }

    /// Redraws any format, including SVG and ICO, as one small PNG.
    @concurrent
    private static func shrink(_ data: Data) async -> Data? {
        guard let source = NSImage(data: data), source.isValid, source.size.width > 0 else { return nil }
        let side = 64
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let ratio = min(Double(side) / source.size.width, Double(side) / source.size.height)
        let size = NSSize(width: source.size.width * ratio, height: source.size.height * ratio)
        source.draw(
            in: NSRect(x: (Double(side) - size.width) / 2, y: (Double(side) - size.height) / 2, width: size.width, height: size.height),
            from: .zero, operation: .sourceOver, fraction: 1)
        context.flushGraphics()
        return bitmap.representation(using: .png, properties: [:])
    }

    @concurrent private static func read(_ file: URL) async -> Data? { try? Data(contentsOf: file) }
    @concurrent private static func write(_ data: Data, to file: URL) async { try? data.write(to: file, options: .atomic) }
}
