// Signs releases, so that every copy of Pontil can check that an update really comes from its developer.
//
//   sign key <file>                                  writes the public key. Makes the key pair the first time.
//   sign update <disk image> <version> <system> <file>   writes the signed update file.
//
// The secret key stays in the Keychain of this Mac as "Pontil update key". Without it there can be no updates that
// existing copies accept, so keep a copy in a password manager.
import CryptoKit
import Foundation
import Security

func stop(_ words: String) -> Never {
    FileHandle.standardError.write(Data((words + "\n").utf8))
    exit(1)
}

let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.pontil.updates", kSecAttrAccount: "Pontil update key"]

func storedKey() -> Curve25519.Signing.PrivateKey? {
    var result: CFTypeRef?
    let status = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let text = (result as? Data).flatMap({ String(data: $0, encoding: .utf8) }), let data = Data(base64Encoded: text),
        let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data)
    else { stop("The Keychain didn't hand over the update key (\(status)). Choose Always Allow and try again.") }
    return key
}

let words = Array(CommandLine.arguments.dropFirst())
switch words.first {
case "key" where words.count == 2:
    let file = URL(filePath: words[1])
    let known = (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    var key = storedKey()
    if key == nil {
        // A new key would lock out every copy that trusts the old one.
        if let known, !known.isEmpty { stop("Pontil already has an update key, but it isn't in this Mac's Keychain. Bring it back from your backup first.") }
        let new = Curve25519.Signing.PrivateKey()
        let secret = Data(new.rawRepresentation.base64EncodedString().utf8)
        let status = SecItemAdd(item.merging([kSecValueData: secret, kSecAttrLabel: "Pontil update key"]) { $1 } as CFDictionary, nil)
        guard status == errSecSuccess else { stop("The Keychain didn't keep the new update key (\(status)).") }
        key = new
        print("Made a new update key. It is in your Keychain as \"Pontil update key\".")
    }
    let text = key!.publicKey.rawRepresentation.base64EncodedString()
    if let known, !known.isEmpty, known != text { stop("The update key in the Keychain isn't the one Pontil trusts.") }
    if known != text { try (text + "\n").write(to: file, atomically: true, encoding: .utf8) }

case "update" where words.count == 5:
    guard let key = storedKey() else { stop("There is no update key yet.") }
    let image = URL(filePath: words[1])
    let data = try Data(contentsOf: image, options: .mappedIfSafe)
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    // The same bytes as `Update.message` in PontilCore.
    let message = ["Pontil update", words[2], words[3], image.lastPathComponent, String(data.count), digest].joined(separator: "\n")
    let signature = try key.signature(for: Data(message.utf8))
    let update: [String: Any] = [
        "version": words[2], "system": words[3], "file": image.lastPathComponent, "size": data.count, "digest": digest, "signature": signature.base64EncodedString(),
    ]
    try JSONSerialization.data(withJSONObject: update, options: [.prettyPrinted, .sortedKeys]).write(to: URL(filePath: words[4]))
default: stop("Use: sign key <file>, or sign update <disk image> <version> <system> <file>")
}
