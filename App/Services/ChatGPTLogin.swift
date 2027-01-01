import CryptoKit
import Foundation
import Observation
import PontilCore

/// Signs in with the person's ChatGPT plan, the way OpenAI offers it to apps that run on people's own computers.
/// The login page is OpenAI's own. Pontil gets a token for using models, keeps it in the Keychain, and sends it to OpenAI only.
@Observable
final class ChatGPTLogin {
    private nonisolated struct Token: Codable {
        /// The number OpenAI gave this copy of Pontil.
        var client: String
        var access: String
        var refresh: String
        var identity: String?
        var expires: Date
    }

    enum State: Equatable { case signedOut, waiting, signedIn(String), failed(String) }

    private(set) var state = State.signedOut
    @ObservationIgnored private var token: Token?
    @ObservationIgnored private var renewal: Task<String, any Error>?
    @ObservationIgnored private var attempt: Task<Void, Never>?
    private static let name = "chatgpt"
    private static let resource = "https://api.openai.com/v1"
    static let base = URL(string: "https://api.openai.com/v1")!

    var isSignedIn: Bool { if case .signedIn = state { true } else { false } }

    /// Reads what was kept. Only called if there is something, so that macOS never asks without a reason.
    func load() async {
        guard token == nil, let text = try? await Browser.shared.keeper.open().models?[Self.name], let saved = try? JSONDecoder().decode(Token.self, from: Data(text.utf8)) else { return }
        token = saved
        state = .signedIn(Self.email(in: saved.identity))
    }

    /// The address on OpenAI's own proof of who signed in.
    private static func email(in identity: String?) -> String {
        let parts = (identity ?? "").split(separator: ".")
        guard parts.count == 3, let data = Data(base64URL: String(parts[1])), let claims = JSONValue(data) else { return "" }
        return claims["email"]?.text ?? ""
    }

    // MARK: Signing in

    func start(in window: WindowModel, done: @escaping () -> Void) {
        attempt?.cancel()
        state = .waiting
        attempt = Task {
            do {
                try await signIn(in: window)
                done()
            } catch {
                if Task.isCancelled { return }
                state = .failed((error as? ModelClient.Unwelcome)?.message ?? "The sign-in didn't work. Try again.")
            }
        }
    }

    func cancel() {
        attempt?.cancel()
        attempt = nil
        state = token == nil ? .signedOut : .signedIn(Self.email(in: token?.identity))
    }

    func signOut() async {
        token = nil
        state = .signedOut
        try? await Browser.shared.keeper.setModelKey(nil, for: Self.name)
    }

    /// Always the same for this Mac, so that OpenAI can list Pontil once.
    private static var host: String {
        if let known = UserDefaults.standard.string(forKey: "assistantHost") { return known }
        let new = "urn:uuid:" + UUID().uuidString.lowercased()
        UserDefaults.standard.set(new, forKey: "assistantHost")
        return new
    }

    private static func random() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64URL }

    /// Where the answer waits, whichever comes first.
    private final class Callback {
        var waiting: CheckedContinuation<[String: String], any Error>?
        var early: [String: String]?

        func take(_ answer: [String: String]) {
            if let waiting { waiting.resume(returning: answer) } else { early = answer }
            waiting = nil
        }
        func cancel() {
            waiting?.resume(throwing: CancellationError())
            waiting = nil
        }
    }

    private func signIn(in window: WindowModel) async throws {
        let callback = Callback()
        let state = Self.random(), verifier = Self.random(), nonce = Self.random()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let server = try LocalServer { request in
            guard request.method == "GET", request.path == "/auth/callback", request.query["state"] == state else { return .done(LocalRequest.response("404 Not Found")) }
            callback.take(request.query)
            let page = "<!doctype html><meta charset=utf-8><title>Pontil</title><style>body{font:17px -apple-system;display:grid;place-items:center;height:90vh;color-scheme:light dark}</style><p>\(request.query["code"] == nil ? "The sign-in was cancelled." : "You're signed in. You can close this tab.")</p>"
            return .done(LocalRequest.response("200 OK", type: "text/html; charset=utf-8", Data(page.utf8)))
        }
        try await server.start()
        defer { server.stop() }
        let back = "http://127.0.0.1:\(server.port)/auth/callback"

        var parts = URLComponents(string: "https://auth.openai.com/api/accounts/authorize")!
        let client = token?.client ?? "dynamic_agent_client"
        var items = [
            "client_id": client, "ext_agent_host_id": Self.host, "response_type": "code", "redirect_uri": back, "resource": Self.resource, "state": state, "nonce": nonce,
            "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct", "code_challenge": challenge, "code_challenge_method": "S256",
        ]
        if token == nil { items["agent_name_hint"] = "Pontil" } else { items["id_token_hint"] = token?.identity }
        parts.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        let tab = window.open(parts.url!, in: .newTab)

        let answer = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<[String: String], any Error>) in
                if let early = callback.early { done.resume(returning: early) } else if Task.isCancelled { done.resume(throwing: CancellationError()) } else { callback.waiting = done }
            }
        } onCancel: {
            Task { @MainActor in callback.cancel() }
        }
        guard let code = answer["code"] else { throw ModelClient.Unwelcome(message: answer["error_description"] ?? "The sign-in was cancelled.") }
        let own = answer["client_id"] ?? client
        let reply = try await ModelClient.post(
            URL(string: "https://auth.openai.com/api/accounts/oauth/token")!,
            form: ["grant_type": "authorization_code", "client_id": own, "code": code, "code_verifier": verifier, "redirect_uri": back, "resource": Self.resource])
        try await keep(reply, client: own, old: nil)
        // The page has said its one sentence, and the person wants to go on.
        try? await Task.sleep(for: .seconds(1.5))
        if window.contains(tab), tab.host == "127.0.0.1" { window.close(tab, isAgreed: true) }
    }

    private func keep(_ reply: JSONValue, client: String, old: Token?) async throws {
        guard let access = reply["access_token"]?.text, let refresh = reply["refresh_token"]?.text ?? old?.refresh else { throw ModelClient.Unwelcome(message: "OpenAI's answer was incomplete. Try again.") }
        let new = Token(client: client, access: access, refresh: refresh, identity: reply["id_token"]?.text ?? old?.identity, expires: .now + (reply["expires_in"]?.number ?? 3_600))
        token = new
        state = .signedIn(Self.email(in: new.identity))
        try await Browser.shared.keeper.setModelKey(String(decoding: try JSONEncoder().encode(new), as: UTF8.self), for: Self.name)
    }

    // MARK: Using it

    /// A token that still works. An old one is renewed once, even if several requests need it.
    func key(isRefused: Bool = false) async throws -> String {
        if token == nil { await load() }
        guard let token else { throw ModelClient.Unwelcome(message: "Sign in with ChatGPT first.") }
        if !isRefused, token.expires > .now + 120 { return token.access }
        let task = renewal ?? Task { () async throws -> String in
            defer { renewal = nil }
            do {
                let reply = try await ModelClient.post(
                    URL(string: "https://auth.openai.com/api/accounts/oauth/token")!, form: ["grant_type": "refresh_token", "client_id": token.client, "refresh_token": token.refresh, "resource": Self.resource])
                try await keep(reply, client: token.client, old: token)
            } catch let error as ModelClient.Unwelcome {
                state = .failed("Your ChatGPT login has ended. Sign in again.")
                throw error
            }
            return self.token?.access ?? ""
        }
        renewal = task
        return try await task.value
    }
}
