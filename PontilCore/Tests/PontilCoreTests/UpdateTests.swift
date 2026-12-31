import CryptoKit
import Foundation
import Testing

@testable import PontilCore

struct UpdateTests {
    private let secret = Curve25519.Signing.PrivateKey()
    private var key: Data { secret.publicKey.rawRepresentation }

    private func file(_ change: (inout Update) -> Void = { _ in }, resigns: Bool = false) throws -> Data {
        var update = Update(version: "1.2.0", system: "26.0", file: "Pontil-1.2.0.dmg", size: 5, digest: SHA256.hash(data: Data("hello".utf8)).map { String(format: "%02x", $0) }.joined())
        update.signature = try secret.signature(for: update.message)
        change(&update)
        if resigns { update.signature = try secret.signature(for: update.message) }
        return try JSONEncoder().encode(update)
    }

    @Test func acceptsASignedUpdate() throws {
        let update = try Update.read(file(), key: key)
        #expect(update.isNewer(than: "1.1.9") && update.isNewer(than: "1.2") && !update.isNewer(than: "1.2.0") && !update.isNewer(than: "1.10.0"))
        #expect(update.runs(on: .init(majorVersion: 26, minorVersion: 0, patchVersion: 0)) && !update.runs(on: .init(majorVersion: 15, minorVersion: 6, patchVersion: 0)))
    }

    @Test func refusesAnythingThatWasChanged() throws {
        #expect(throws: UpdateProblem.unsigned) { try Update.read(file { $0.version = "9.0.0" }, key: key) }
        #expect(throws: UpdateProblem.unsigned) { try Update.read(file { $0.digest = String(repeating: "0", count: 64) }, key: key) }
        #expect(throws: UpdateProblem.unsigned) { try Update.read(file(), key: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation) }
        #expect(throws: UpdateProblem.unreadable) { try Update.read(Data("<html>".utf8), key: key) }
        #expect(throws: UpdateProblem.unreadable) { try Update.read(file({ $0.file = "../Pontil.dmg" }, resigns: true), key: key) }
    }

    @Test func comparesTheDownload() throws {
        let update = try Update.read(file(), key: key), image = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: image) }
        try Data("hello".utf8).write(to: image)
        #expect(try update.matches(image))
        try Data("hellO".utf8).write(to: image)
        #expect(try !update.matches(image))
    }
}
