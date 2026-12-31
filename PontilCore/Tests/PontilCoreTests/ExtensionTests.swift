import CryptoKit
import Foundation
import Testing

@testable import PontilCore

struct ExtensionTests {
    private func field(_ number: Int, _ data: Data) -> Data {
        func varint(_ value: Int) -> Data {
            var value = value, result = Data()
            repeat {
                result.append(UInt8(value & 0x7F) | (value > 0x7F ? 0x80 : 0))
                value >>= 7
            } while value > 0
            return result
        }
        return varint(number << 3 | 2) + varint(data.count) + data
    }

    private func package(_ archive: Data, key: P256.Signing.PrivateKey) throws -> (data: Data, id: String) {
        let maker = key.publicKey.derRepresentation, name = Data(SHA256.hash(data: maker).prefix(16))
        let signed = field(1, name)
        var message = Data("CRX3 SignedData\0".utf8)
        withUnsafeBytes(of: UInt32(signed.count).littleEndian) { message.append(contentsOf: $0) }
        message += signed + archive
        let header = field(3, field(1, maker) + field(2, try key.signature(for: message).derRepresentation)) + field(10_000, signed)
        var data = Data("Cr24".utf8) + Data([3, 0, 0, 0])
        withUnsafeBytes(of: UInt32(header.count).littleEndian) { data.append(contentsOf: $0) }
        return (data + header + archive, ExtensionPackage.id(from: name))
    }

    @Test func checksWhoSignedAPackage() throws {
        let archive = Data([0x50, 0x4B, 3, 4]) + Data((0..<300).map { UInt8($0 & 255) })
        let (data, id) = try package(archive, key: .init())
        #expect(ExtensionPackage.isID(id))
        #expect(try ExtensionPackage.verifiedArchive(from: data, id: id) == archive)
        #expect(throws: ExtensionPackage.Problem.wrongExtension) { try ExtensionPackage.verifiedArchive(from: data, id: String(repeating: "a", count: 32)) }
        var changed = data
        changed[changed.count - 5] ^= 1
        #expect(throws: ExtensionPackage.Problem.badSignature) { try ExtensionPackage.verifiedArchive(from: changed, id: id) }
        for length in stride(from: 0, to: data.count, by: 7) { #expect(throws: (any Error).self) { try ExtensionPackage.verifiedArchive(from: data.prefix(length), id: id) } }
    }

    @Test func getsRealExtensionsFromChrome() async throws {
        // Signed with RSA keys, as nearly all extensions are.
        let id = "ddkjiahejlhfcafbddmgiahcphecmpfh"
        let archive = try await StoreItem.chrome(id).download().archive
        #expect(archive.starts(with: [0x50, 0x4B]) && archive.count > 100_000)
        #expect(await ChromeStore.updates(for: [(id, "1.0")])[id] != nil)
        #expect(await ChromeStore.updates(for: [(id, "99999.0")]).isEmpty)
    }

    @Test func getsRealExtensionsFromFirefox() async throws {
        let (archive, maker) = try await StoreItem.firefox("darkreader").download()
        #expect(archive.starts(with: [0x50, 0x4B]) && maker == "addon@darkreader.org")
        #expect(await FirefoxStore.updates(for: [("addon@darkreader.org", "1.0"), ("uBlock0@raymondhill.net", "99999.0")]).keys.sorted() == ["addon@darkreader.org"])
        await #expect(throws: (any Error).self) { try await StoreItem.firefox("this-name-does-not-exist-anywhere").download() }
    }

    @Test func recognizesStorePages() {
        let id = "ddkjiahejlhfcafbddmgiahcphecmpfh"
        func item(_ text: String) -> StoreItem? { StoreItem(page: URL(string: text)) }
        #expect(item("https://chromewebstore.google.com/detail/ublock-origin-lite/\(id)?hl=en") == .chrome(id))
        #expect(item("https://chromewebstore.google.com/detail/\(id)/reviews") == .chrome(id))
        #expect(item("https://chromewebstore.google.com/category/extensions") == nil)
        #expect(item("https://chromewebstore.google.com.evil.example/detail/x/\(id)") == nil)
        #expect(item("http://chromewebstore.google.com/detail/x/\(id)") == nil)
        #expect(item("https://addons.mozilla.org/en-US/firefox/addon/ublock-origin/") == .firefox("ublock-origin"))
        #expect(item("https://addons.mozilla.org/en-US/firefox/addon/ublock-origin/reviews/?a=b") == .firefox("ublock-origin"))
        #expect(item("https://addons.mozilla.org/en-US/firefox/extensions/") == nil)
    }

    @Test func saysWhatWillNotWork() throws {
        let manifest = try #require(ExtensionManifest(Data(#"{"name":"A","version":"2.1", /* note */ "permissions":["storage","downloads","sidePanel","https://a.example/*","system.cpu"]}"#.utf8)))
        #expect(manifest.version == "2.1")
        #expect(manifest.missing == ["downloads", "sidePanel", "system"])
        #expect(manifest.warning?.contains("downloads, the side panel, or computer details") == true)
        #expect(ExtensionManifest(["permissions": ["storage", "tabs"]]).warning == nil)
        #expect(ExtensionManifest(["theme": [:]]).refusal != nil)
    }

    @Test func putsStandInsFirst() throws {
        let folder = URL.temporaryDirectory.appending(path: "patch-\(UUID())")
        try FileManager.default.createDirectory(at: folder.appending(path: "js"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ name: String, _ text: String) throws { try Data(text.utf8).write(to: folder.appending(path: name)) }
        func read(_ name: String) throws -> String { try String(contentsOf: folder.appending(path: name), encoding: .utf8) }
        try write("manifest.json", #"{"permissions":["history"],"background":{"service_worker":"/js/main.js","type":"module"}}"#)
        try write("popup.html", "<!DOCTYPE html><html><HEAD lang=en><title>x</title></HEAD></html>")
        try write("bare.html", "<p>hi</p>")
        try ExtensionPatcher.patch(folder, compat: "// compat")
        #expect(try read("manifest.json").contains("js/pontil-worker.js"))
        #expect(try read("js/pontil-worker.js") == "import \"/pontil-compat.js\";\nimport \"./main.js\";\n")
        #expect(try read("pontil-compat.js").hasPrefix("globalThis.__pontilMissing = [\"history\"];"))
        #expect(try read("popup.html").contains("<HEAD lang=en><script src=\"/pontil-compat.js\"></script><title>"))
        #expect(try read("bare.html").hasPrefix("<script src=\"/pontil-compat.js\">"))
    }
}
