import AppKit
import ImageIO
import PontilCore
import UniformTypeIdentifiers
import WebKit

/// Takes pictures of pages: what is in view, an area, or everything from top to bottom.
enum PageCapture {
    struct Problem: Error {}

    /// Where the wanted area is, in the page's own units.
    struct Place {
        var area: CGRect, view: CGRect, page: CGSize

        init?(_ values: [String: Any]?) {
            func number(_ name: String) -> CGFloat? { (values?[name] as? NSNumber).map { CGFloat($0.doubleValue) } }
            guard let x = number("x"), let y = number("y"), let width = number("width"), let height = number("height"), width > 0, height > 0,
                let viewWidth = number("viewWidth"), let viewHeight = number("viewHeight"), viewWidth > 0, viewHeight > 0,
                let pageWidth = number("pageWidth"), let pageHeight = number("pageHeight"), pageWidth > 0, pageHeight > 0
            else { return nil }
            area = CGRect(x: x, y: y, width: width, height: height)
            view = CGRect(x: number("scrollX") ?? 0, y: number("scrollY") ?? 0, width: viewWidth, height: viewHeight)
            page = CGSize(width: pageWidth, height: pageHeight)
        }

        var isInView: Bool { view.insetBy(dx: -1, dy: -1).contains(area) }
    }

    static func picture(of place: Place, in webView: WKWebView) async throws -> Data {
        let image = place.isInView && webView.magnification == 1 ? try await visible(place, in: webView) : try await whole(place, in: webView)
        return try await encode(image.image, scale: image.scale)
    }

    /// Exactly what is on screen, pixel by pixel.
    private static func visible(_ place: Place, in webView: WKWebView) async throws -> (image: CGImage, scale: CGFloat) {
        let configuration = WKSnapshotConfiguration()
        configuration.afterScreenUpdates = true
        let picture = try await webView.takeSnapshot(configuration: configuration)
        guard let image = picture.cgImage(forProposedRect: nil, context: nil, hints: nil), webView.bounds.width > 0 else { throw Problem() }
        let scale = CGFloat(image.width) / webView.bounds.width, covered = webView.obscuredContentInsets
        // The page's units differ from the window's when the page is zoomed.
        let unit = (webView.bounds.width - covered.left - covered.right) / place.view.width
        let area = CGRect(
            x: (covered.left + (place.area.minX - place.view.minX) * unit) * scale, y: (covered.top + (place.area.minY - place.view.minY) * unit) * scale,
            width: place.area.width * unit * scale, height: place.area.height * unit * scale)
        guard let part = image.cropping(to: area.integral) else { throw Problem() }
        return (part, scale)
    }

    /// WebKit only takes pictures of what is in view. For the rest, it writes the page as a PDF, which is then drawn.
    private static func whole(_ place: Place, in webView: WKWebView) async throws -> (image: CGImage, scale: CGFloat) {
        let data = try await webView.pdf(configuration: WKPDFConfiguration())
        let part = CGRect(
            x: place.area.minX / place.page.width, y: place.area.minY / place.page.height, width: place.area.width / place.page.width, height: place.area.height / place.page.height)
        guard let drawn = await draw(data, part: part, scale: webView.window?.backingScaleFactor ?? 2) else { throw Problem() }
        return drawn
    }

    /// `part` is the wanted area as shares of the whole page.
    @concurrent private static func draw(_ data: Data, part: CGRect, scale wanted: CGFloat) async -> (image: CGImage, scale: CGFloat)? {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider), document.numberOfPages > 0 else { return nil }
        // A PDF page can only be so high, so a long page comes in several, one below the other.
        let pages = (1...document.numberOfPages).compactMap { document.page(at: $0) }, boxes = pages.map { $0.getBoxRect(.mediaBox) }
        let width = boxes.map(\.width).max() ?? 0, height = boxes.reduce(0) { $0 + $1.height }
        let area = CGRect(x: part.minX * width, y: part.minY * height, width: part.width * width, height: part.height * height)
        guard area.width >= 1, area.height >= 1 else { return nil }
        // An endless page would otherwise need gigabytes, and most apps can't open pictures that high.
        let largest: CGFloat = 120_000_000, highest: CGFloat = 60_000
        let scale = min(wanted, highest / area.height, (largest / (area.width * area.height)).squareRoot())
        guard
            let context = CGContext(
                data: nil, width: Int((area.width * scale).rounded()), height: Int((area.height * scale).rounded()), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: scale, y: scale)
        var top: CGFloat = 0
        for (page, box) in zip(pages, boxes) {
            // Pages count from the top, drawing counts from the bottom.
            let bottom = area.maxY - top - box.height
            top += box.height
            guard bottom < area.height, bottom + box.height > 0 else { continue }
            context.saveGState()
            context.translateBy(x: -area.minX - box.minX, y: bottom - box.minY)
            context.drawPDFPage(page)
            context.restoreGState()
        }
        return context.makeImage().map { ($0, scale) }
    }

    @concurrent private static func encode(_ image: CGImage, scale: CGFloat) async throws -> Data {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw Problem() }
        // With its resolution written down, the picture appears in its real size elsewhere.
        CGImageDestinationAddImage(file, image, [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale] as CFDictionary)
        guard CGImageDestinationFinalize(file) else { throw Problem() }
        return data as Data
    }
}

extension Tab {
    struct Capturing: Equatable {
        /// The chosen area in the page's units. Nothing until the person has chosen.
        var size: CGSize?
        var isWhole = false
        var isWorking = false
    }

    func startCapturing() {
        guard let webView, url != nil, failure == nil else { return }
        if reader != nil { toggleReader() }
        if picking != nil { stopPicking() }
        capturing = Capturing()
        webView.window?.makeFirstResponder(webView)
        Task { _ = try? await webView.evaluateJavaScript(WebSetup.resource("Shot") + "\n;0", in: nil, contentWorld: WebSetup.world) }
    }

    func stopCapturing() {
        capturing = nil
        Task { _ = await call("globalThis.pontilShot?.stop()") }
    }

    func capture(whole: Bool) { Task { _ = await call("pontilShot.choose(whole)", ["whole": whole]) } }

    /// What the page says about the person's choice.
    func captured(_ body: [String: Any]) {
        guard var current = capturing, !current.isWorking else { return }
        if body["isDone"] as? Bool == true { return capturing = nil }
        if body["isAccepted"] as? Bool == true { return copyCapture() }
        guard let width = body["width"] as? NSNumber, let height = body["height"] as? NSNumber else { return }
        current.size = CGSize(width: width.doubleValue, height: height.doubleValue)
        current.isWhole = body["isWhole"] as? Bool == true
        capturing = current
    }

    func copyCapture() {
        Task {
            guard let data = await takePicture() else { return }
            let item = NSPasteboardItem()
            item.setData(data, forType: .png)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([item])
            stopCapturing()
            window?.show(.init(symbol: "camera.viewfinder", text: "Screenshot copied"))
        }
    }

    func saveCapture() {
        Task {
            guard let data = await takePicture(), let host = webView?.window else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            panel.nameFieldStringValue = displayTitle.replacing("/", with: "-").replacing(":", with: "-")
            guard await panel.beginSheetModal(for: host) == .OK, let file = panel.url else { return showCaptureAgain() }
            do {
                try data.write(to: file, options: .atomic)
                stopCapturing()
                window?.show(.init(symbol: "checkmark", text: "Screenshot saved"))
            } catch {
                showCaptureAgain()
                window?.show(.init(symbol: "exclamationmark.triangle", text: "The screenshot could not be saved"))
            }
        }
    }

    func takePicture() async -> Data? {
        guard let webView, capturing?.size != nil, capturing?.isWorking == false else { return nil }
        let isWhole = capturing?.isWhole == true
        capturing?.isWorking = true
        defer { capturing?.isWorking = false }
        // Pictures further down may not have loaded yet.
        if isWhole { _ = await call("await pontil.loadPictures()") }
        guard let place = PageCapture.Place(await call("return await pontilShot.hide()") as? [String: Any]), let data = try? await PageCapture.picture(of: place, in: webView) else {
            showCaptureAgain()
            window?.show(.init(symbol: "exclamationmark.triangle", text: "This page can't be captured"))
            return nil
        }
        return data
    }

    private func showCaptureAgain() { Task { _ = await call("globalThis.pontilShot?.show()") } }
}
