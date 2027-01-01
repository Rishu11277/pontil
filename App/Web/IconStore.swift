import AppKit
import CryptoKit
import Observation

/// Finds, shrinks and caches website icons.
@Observable
final class IconStore {
    /// Counts up when an icon arrives, so views that had none look again.
    private(set) var revision = 0
    /// The names of the icons on disk, so looking for a missing one costs nothing.
    private var files: Set<String>
    @ObservationIgnored private var siteIcons: [String: Data] = [:]
    /// What each part of a site offered last, so its next page doesn't fetch the same icon again.
    @ObservationIgnored private var offers: [String: [URL]] = [:]
    @ObservationIgnored private let memory = NSCache<NSString, NSImage>()
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let session: URLSession

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        files = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [])
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 12
        session = URLSession(configuration: configuration)
        memory.countLimit = 400
    }

    /// Some sites hold several apps with icons of their own, such as docs.google.com/document and /spreadsheets.
    /// Those are kept by the first part of the path. Every other page shares its site's icon.
    func key(for page: URL) -> String {
        if let section = section(of: page), files.contains(name(section)) { return section }
        return page.displayHost
    }

    private func section(of page: URL) -> String? {
        page.pathComponents.first { $0 != "/" }.map { page.displayHost + "/" + $0 }
    }

    func cached(_ page: URL) -> NSImage? { memory.object(forKey: key(for: page) as NSString) }

    func stored(_ page: URL) async -> NSImage? {
        if let image = cached(page) { return image }
        let key = key(for: page)
        guard files.contains(name(key)), let data = await Self.read(file(for: key)), let image = NSImage(data: data) else { return nil }
        memory.setObject(image, forKey: key as NSString)
        return image
    }

    func fetch(_ candidates: [URL], for page: URL, remember: Bool) async -> NSImage? {
        let place = section(of: page) ?? page.displayHost
        if offers[place] == candidates { return cached(page) }
        if offers.count > 500 { offers = [:] }
        offers[place] = candidates
        var urls = candidates
        if let fallback = URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL { urls.append(fallback) }
        for url in urls {
            let (loaded, hasAnswer) = await load(url)
            // Without a connection, the next page may have more luck.
            if !hasAnswer { offers[place] = nil }
            guard let data = loaded, let small = await Self.shrink(data), let image = NSImage(data: small) else { continue }
            if remember { await keep(image, small, for: page) }
            return image
        }
        return nil
    }

    private func keep(_ image: NSImage, _ data: Data, for page: URL) async {
        let host = page.displayHost, section = section(of: page)
        var shared = siteIcons[host]
        if shared == nil, files.contains(name(host)) { shared = await Self.read(file(for: host)) }
        // A site's front page decides its icon. Until that is seen, the first page does.
        let key = section == nil || shared == nil || shared == data ? host : section!
        memory.setObject(image, forKey: key as NSString)
        if key == host, let section, files.remove(name(section)) != nil {
            memory.removeObject(forKey: section as NSString)
            try? FileManager.default.removeItem(at: file(for: section))
        }
        // Noted before writing, so pages of one site that arrive together agree on whose icon it is.
        siteIcons[host] = key == host ? data : shared
        guard key != host || shared != data else { return }
        await Self.write(data, to: file(for: key))
        files.insert(name(key))
        revision += 1
    }

    func clear() {
        memory.removeAllObjects()
        files = []
        siteIcons = [:]
        offers = [:]
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func load(_ url: URL) async -> (data: Data?, hasAnswer: Bool) {
        if url.scheme == "data" { return (try? Data(contentsOf: url), true) }
        guard url.isWeb else { return (nil, true) }
        guard let (data, response) = try? await session.data(from: url) else { return (nil, false) }
        let isThere = (response as? HTTPURLResponse).map { $0.statusCode == 200 } ?? true
        return (isThere && data.count < 2_000_000 ? data : nil, true)
    }

    private func name(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".png"
    }
    private func file(for key: String) -> URL { folder.appending(path: name(key)) }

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
