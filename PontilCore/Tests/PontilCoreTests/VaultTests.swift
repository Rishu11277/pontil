import CryptoKit
import Foundation
import Testing

@testable import PontilCore

struct VaultTests {
    // MARK: One-time codes

    /// The examples from RFC 6238.
    @Test func makesTheRightCodes() throws {
        let key = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
        var code = try #require(OneTimeCode("otpauth://totp/Example:asha?secret=\(key)&digits=8&issuer=Example"))
        #expect(code.code(at: Date(timeIntervalSince1970: 59)) == "94287082")
        #expect(code.code(at: Date(timeIntervalSince1970: 1_111_111_109)) == "07081804")
        #expect(code.code(at: Date(timeIntervalSince1970: 20_000_000_000)) == "65353130")
        #expect(code.issuer == "Example" && code.account == "asha")
        code.secret = Data("12345678901234567890123456789012".utf8)
        code.algorithm = .sha256
        #expect(code.code(at: Date(timeIntervalSince1970: 59)) == "46119246")
        code.secret = Data("1234567890123456789012345678901234567890123456789012345678901234".utf8)
        code.algorithm = .sha512
        #expect(code.code(at: Date(timeIntervalSince1970: 59)) == "90693936")
    }

    @Test func readsSetupKeys() throws {
        let plain = try #require(OneTimeCode("jbsw y3dp ehpk 3pxp"))
        #expect(plain.code(at: Date(timeIntervalSince1970: 0)) == "282760" && plain.secondsLeft(at: Date(timeIntervalSince1970: 29)) == 1)
        #expect(OneTimeCode("not a key!") == nil && OneTimeCode("") == nil)
        #expect(OneTimeCode("otpauth://hotp/x?secret=JBSWY3DPEHPK3PXP") == nil && OneTimeCode("otpauth://totp/x?secret=JBSWY3DPEHPK3PXP&digits=50") == nil)
        #expect(OneTimeCode.spaced("282760") == "282 760")
    }

    // MARK: Passkeys

    private let origin = WebAuthn.Origin(scheme: "https", host: "login.example.com", port: 0)
    private var key: P256.Signing.PrivateKey { get throws { try P256.Signing.PrivateKey(rawRepresentation: Data(SHA256.hash(data: Data("pontil test key".utf8)))) } }

    /// The expected bytes come from Yubico's fido2 library.
    @Test func makesPasskeysThatSitesUnderstand() throws {
        let creation = WebAuthn.Creation(challenge: "Y2hhbGxlbmdl", site: "example.com", siteName: "Example", userHandle: "dXNlcg", username: "asha", displayName: "Asha")
        let made = try WebAuthn.make(creation, site: "example.com", origin: origin, isSynced: false, key: key, name: Data(0..<32))
        #expect(made.reply["attestationObject"] == "o2NmbXRkbm9uZWdhdHRTdG10oGhhdXRoRGF0YViko3mm9u6vuaVeN4wRgDTidR5oL6ufLTCrE9ISVYbOGUdNAAAAAHBvbnRpbE5amjxhcHAudjEAIAABAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhscHR4fpQECAyYgASFYIKK505T3K2Td6rCvh31TPn8nXwK-VT8XFb3DTXhwqPeMIlggPoQhsr__gj30W212HUZ4Vm2DHEntPh0uMwrqUhwLgq4")
        #expect(made.reply["publicKey"] == "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEornTlPcrZN3qsK-HfVM-fydfAr5VPxcVvcNNeHCo94w-hCGyv_-CPfRbbXYdRnhWbYMcSe0-HS4zCupSHAuCrg")
        let client = try #require(made.reply["clientDataJSON"].flatMap { Data(base64URL: $0) })
        #expect(String(decoding: client, as: UTF8.self) == #"{"type":"webauthn.create","challenge":"Y2hhbGxlbmdl","origin":"https://login.example.com","crossOrigin":false}"#)
        #expect(made.passkey.username == "asha" && made.passkey.userHandle == Data("user".utf8))
    }

    @Test func signsInWithAPasskey() throws {
        let creation = WebAuthn.Creation(challenge: "Y2hhbGxlbmdl", userHandle: "dXNlcg", username: "asha")
        let passkey = try WebAuthn.make(creation, site: "example.com", origin: origin, isSynced: true).passkey
        let reply = try WebAuthn.sign(.init(challenge: "bmV3"), with: passkey, origin: origin, isSynced: true)
        func data(_ name: String) throws -> Data { try #require(reply[name].flatMap { Data(base64URL: $0) }) }
        let facts = try data("authenticatorData")
        #expect(facts.count == 37 && facts[32] == 0x1D && facts.prefix(32) == Data(SHA256.hash(data: Data("example.com".utf8))))
        let signature = try P256.Signing.ECDSASignature(derRepresentation: data("signature"))
        let publicKey = try P256.Signing.PrivateKey(rawRepresentation: passkey.privateKey).publicKey
        #expect(publicKey.isValidSignature(signature, for: facts + Data(SHA256.hash(data: try data("clientDataJSON")))))
        #expect(throws: WebAuthn.Problem.malformed) { try WebAuthn.sign(.init(challenge: #"","origin":"https://evil.example"#), with: passkey, origin: origin, isSynced: true) }
    }

    @Test func keepsPasskeysToTheirSite() {
        #expect(WebAuthn.site("example.com", for: origin) == "example.com" && WebAuthn.site(nil, for: origin) == "login.example.com")
        for wrong in ["com", "other.com", "ample.com", "x.login.example.com", "evil.example.com"] { #expect(WebAuthn.site(wrong, for: origin) == nil, "\(wrong)") }
        #expect(WebAuthn.site("co.uk", for: .init(scheme: "https", host: "evil.co.uk", port: 0)) == nil)
        #expect(WebAuthn.site("github.io", for: .init(scheme: "https", host: "evil.github.io", port: 0)) == nil)
        #expect(WebAuthn.site("google.com", for: .init(scheme: "https", host: "accounts.google.com", port: 0)) == "google.com")
        #expect(WebAuthn.site(nil, for: .init(scheme: "http", host: "example.com", port: 0)) == nil && WebAuthn.site(nil, for: .init(scheme: "https", host: "192.168.1.1", port: 0)) == nil)
        #expect(WebAuthn.site(nil, for: .init(scheme: "http", host: "localhost", port: 8080)) == "localhost")
        #expect(WebAuthn.Origin(scheme: "https", host: "example.com", port: 8443).text == "https://example.com:8443")
    }

    @Test func knowsWhoOwnsAHost() {
        #expect(PublicSuffixes.owner(of: "www.shop.example.co.uk") == "example.co.uk" && PublicSuffixes.owner(of: "a.b.example.com") == "example.com")
        #expect(PublicSuffixes.owner(of: "co.uk") == nil && PublicSuffixes.owner(of: "me.github.io") == "me.github.io")
        #expect(PublicSuffixes.contains("foo.ck") && !PublicSuffixes.contains("www.ck"))
    }

    // MARK: Cards

    @Test func readsCards() {
        #expect(Card.isValid("4111 1111 1111 1111") && Card.isValid("378282246310005") && !Card.isValid("4111 1111 1111 1112") && !Card.isValid("0000 0000 0000 0000"))
        #expect(Card.brand(of: "5555555555554444") == .mastercard && Card.brand(of: "378282246310005") == .amex && Card.brand(of: "6011111111111117") == .discover && Card.brand(of: "2223003122003222") == .mastercard)
        #expect(Card.spaced("378282246310005") == "3782 822463 10005" && Card.spaced("4111111111111111") == "4111 1111 1111 1111")
        for text in ["4/27", "04 / 2027", "2027-04", "0427"] { #expect(Card.expiry(from: text) ?? (0, 0) == (4, 2027), "\(text)") }
        #expect(Card.expiry(from: "13/27") == nil && Card.expiry(from: "hello") == nil)
        let card = Card(number: "4111-1111-1111-1111", month: 4, year: 2027)
        #expect(card.title == "Visa •••• 1111" && card.expiry == "04/27")
        #expect(!card.isExpired(at: Date(timeIntervalSince1970: 1_800_000_000)) && card.isExpired(at: Date(timeIntervalSince1970: 1_810_000_000)))
    }

    // MARK: Checks

    @Test func findsWeakAndReusedPasswords() {
        for weak in ["password1", "Qwerty123", "12345678901234", "aaaaaaaaaaaaaaaa", "shop2024", ""] { #expect(PasswordCheck.strength(weak, near: ["shop"]) < 50, "\(weak)") }
        for strong in ["kV7xM2-hTq9Rb-w3NzYe", "correct horse battery staple", PasswordCheck.strongPassword()] { #expect(PasswordCheck.strength(strong) >= 50, "\(strong)") }
        let logins = [
            Login(host: "a.example", username: "x", password: "kV7xM2-hTq9Rb-w3NzYe"), Login(host: "b.example", username: "x", password: "kV7xM2-hTq9Rb-w3NzYe"),
            Login(host: "accounts.shop.com", username: "x", password: "zzKp93-mmQ2xx-88TTab"), Login(host: "shop.com", username: "x", password: "zzKp93-mmQ2xx-88TTab"),
        ]
        let concerns = PasswordCheck.concerns(logins)
        #expect(concerns[logins[0].id] == [.reused(2)] && concerns[logins[2].id] == nil)
    }

    @Test func asksAboutLeaksWithoutTellingThePassword() {
        let question = PasswordCheck.question(for: "password")
        #expect(question.start == "5BAA6" && question.rest == "1E4C9B93F3F0682250B6CF8331B7EE68FD8")
        #expect(PasswordCheck.count(of: question.rest, in: "0018A45C4D1DEF81644B54AB7F969B88D65:1\r\n1E4C9B93F3F0682250B6CF8331B7EE68FD8:3730471\r\n") == 3_730_471)
        #expect(PasswordCheck.count(of: question.rest, in: "0018A45C4D1DEF81644B54AB7F969B88D65:1") == 0)
    }

    @Test func respectsTheLongestPasswordASiteTakes() {
        #expect(PasswordCheck.strongPassword().count == 20 && PasswordCheck.strongPassword(longest: 12).count == 12 && PasswordCheck.strongPassword(longest: 64).count == 20)
        #expect(!PasswordCheck.strongPassword(longest: 12).contains("-"))
    }

    // MARK: Moving

    @Test func writesWhatItCanRead() {
        let logins = [Login(host: "shop.example", username: "asha", password: #"a,"b"#, note: "two\nlines", codeKey: "JBSWY3DPEHPK3PXP"), Login(host: "bank.example", username: "", password: "plain")]
        let read = PasswordCSV.parse(PasswordCSV.write(logins))
        #expect(read.map { Login(host: $0.host, username: $0.username, password: $0.password, note: $0.note, codeKey: $0.codeKey) } == logins)
    }

    @Test func keepsEverythingInTheVaultEncrypted() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let database = try Database(url: file), card = Card(holder: "Asha Mwangi", number: "4111111111111111", month: 4, year: 2027)
        await #expect(throws: Database.Locked.self) { try await database.save(card, kind: .card, id: card.id) }
        await database.unlock(with: Data(repeating: 7, count: 32))
        try await database.save(card, kind: .card, id: card.id)
        try await database.save(SecureNote(title: "Alarm", text: "Spare key behind the kiln"), kind: .note, id: "one")
        #expect(try await database.load(.card, as: Card.self) == [card])
        for name in ["", "-wal"] {
            let bytes = (try? Data(contentsOf: URL(filePath: file.path + name))) ?? Data()
            for secret in ["4111111111111111", "Asha Mwangi", "behind the kiln"] { #expect(bytes.range(of: Data(secret.utf8)) == nil, "\(secret)") }
        }
    }

    @Test func readsLoginsFromOlderVersions() throws {
        let login = try JSONDecoder().decode(Login.self, from: Data(#"{"host":"a.example","password":"p","username":"u"}"#.utf8))
        #expect(login == Login(host: "a.example", username: "u", password: "p"))
    }
}

struct TransferMeterTests {
    @Test func measuresSpeedAndTimeLeft() throws {
        var meter = TransferMeter()
        for step in 0...10 { meter.add(Int64(step) * 500_000, at: Double(step) / 2) }
        #expect(abs(meter.speed - 1_000_000) < 1)
        #expect(try #require(meter.secondsLeft(received: 5_000_000, expected: 15_000_000)) == 10)
        #expect(!meter.isStalled && meter.secondsLeft(received: 5_000_000, expected: 0) == nil)
    }

    @Test func noticesWhenNothingArrives() {
        var meter = TransferMeter()
        for step in 0...30 { meter.add(1_000, at: Double(step) / 2) }
        #expect(meter.isStalled && meter.speed == 0)
        meter.add(0, at: 16)
        #expect(!meter.isStalled)
    }

    @Test func saysHowLongInPlainWords() {
        #expect([0.2, 9, 59.5, 90, 3_599, 7_200, 200_000].map(TransferMeter.timeLeft) == ["1 second left", "9 seconds left", "1 minute left", "2 minutes left", "1 hour left", "2 hours left", "2 days left"])
    }
}
