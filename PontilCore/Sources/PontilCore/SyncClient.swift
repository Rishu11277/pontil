import Foundation

public enum SyncError: Error, Equatable, Sendable {
    case insecureServer
    case offline
    case usernameTaken
    case wrongCredentials
    case signedOut
    case tooManyAttempts
    case inviteRequired
    case notAPontilServer
    case server(status: Int, code: String)
}

public struct ServerStatus: Codable, Sendable, Equatable {
    public var service: String
    public var version: Int
    public var registration: String
}

/// Speaks to a Pontil Sync server. Stateless: the caller supplies the session token.
public struct SyncClient: Sendable {
    public let server: URL
    private let session: URLSession

    public init(server: URL) throws {
        let isLocal = ["localhost", "127.0.0.1", "::1"].contains(server.host())
        guard server.scheme == "https" || (server.scheme == "http" && isLocal) else { throw SyncError.insecureServer }
        self.server = server
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 20
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    struct Registration: Encodable {
        var username: String
        var salt: Data
        var iterations: Int
        var authKey: Data
        var wrappedKey: Data
        var recoveryAuthKey: Data
        var recoveryWrappedKey: Data
        var invite: String?
    }
    struct Challenge: Decodable {
        var salt: Data
        var iterations: Int
    }
    struct Session: Decodable {
        var token: String
        var wrappedKey: Data?
    }
    struct PasswordChange: Encodable {
        var salt: Data
        var iterations: Int
        var authKey: Data
        var wrappedKey: Data
    }
    struct Outgoing: Codable {
        var id: String
        var base: Int
        var data: String
    }
    struct Accepted: Decodable {
        var id: String
        var seq: Int
    }
    struct Incoming: Decodable {
        var id: String
        var seq: Int
        var data: Data
    }
    struct SyncReply: Decodable {
        var applied: [Accepted]
        var changes: [Incoming]
        var cursor: Int
        var more: Bool
    }

    public func status() async throws -> ServerStatus {
        let status: ServerStatus
        do { status = try await send("GET", "v1/status") } catch SyncError.server { throw SyncError.notAPontilServer }
        guard status.service == "pontil-sync" else { throw SyncError.notAPontilServer }
        return status
    }

    func register(_ registration: Registration) async throws -> Session {
        try await send("POST", "v1/account", body: registration)
    }

    func challenge(username: String) async throws -> Challenge {
        try await send("POST", "v1/challenge", body: ["username": username])
    }

    func signIn(username: String, authKey: Data) async throws -> Session {
        try await send("POST", "v1/session", body: ["username": username, "authKey": authKey.base64EncodedString()])
    }

    func recover(username: String, authKey: Data) async throws -> Session {
        try await send("POST", "v1/recovery", body: ["username": username, "authKey": authKey.base64EncodedString()])
    }

    func changePassword(_ change: PasswordChange, token: String) async throws -> Session {
        try await send("PUT", "v1/password", token: token, body: change)
    }

    public func signOut(token: String) async throws {
        let _: Empty = try await send("DELETE", "v1/session", token: token)
    }

    func deleteAccount(authKey: Data, token: String) async throws {
        let _: Empty = try await send(
            "DELETE", "v1/account", token: token, body: ["authKey": authKey.base64EncodedString()])
    }

    func sync(cursor: Int, push: [Outgoing], token: String) async throws -> SyncReply {
        struct Body: Encodable { var cursor: Int, push: [Outgoing] }
        return try await send("POST", "v1/sync", token: token, body: Body(cursor: cursor, push: push))
    }

    private struct Empty: Codable {}
    private struct Failure: Decodable { var error: String }

    private func send<Reply: Decodable>(_ method: String, _ path: String, token: String? = nil) async throws -> Reply {
        try await send(method, path, token: token, body: Empty?.none)
    }

    private func send<Reply: Decodable>(
        _ method: String, _ path: String, token: String? = nil, body: (some Encodable)?
    ) async throws -> Reply {
        var request = URLRequest(url: server.appending(path: path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            throw SyncError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let code = (try? JSONDecoder().decode(Failure.self, from: data))?.error ?? "unknown"
            switch code {
            case "username_taken": throw SyncError.usernameTaken
            case "wrong_credentials": throw SyncError.wrongCredentials
            case "signed_out": throw SyncError.signedOut
            case "too_many_attempts": throw SyncError.tooManyAttempts
            case "invite_required": throw SyncError.inviteRequired
            default: throw SyncError.server(status: status, code: code)
            }
        }
        do {
            return try JSONDecoder().decode(Reply.self, from: data)
        } catch {
            throw SyncError.notAPontilServer
        }
    }
}
