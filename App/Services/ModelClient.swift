import Foundation
import PontilCore

/// Talks to models over the internet, or to one on this Mac.
enum ModelClient {
    struct Reply: Sendable {
        var turn: ModelTurn
        var isCutOff: Bool
    }

    /// The server didn't accept the key or the login.
    nonisolated struct Unwelcome: Error { var message: String }
    /// The conversation is longer than the model can take.
    nonisolated struct TooLong: Error {}
    /// The model can't look at pictures.
    nonisolated struct Blind: Error {}
    /// The model writes shorter answers than were asked for.
    nonisolated struct TooMuch: Error { var limit: Int }

    private nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 300
        configuration.timeoutIntervalForResource = 3_600
        configuration.waitsForConnectivity = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private nonisolated static func request(_ url: URL, _ headers: [String: String], body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    /// Sends the conversation and hands over the words of the answer while they arrive.
    static func ask(_ wire: ModelWire, key: String, instructions: String, tools: [AgentTool], turns: [ModelTurn], heard: @escaping @MainActor (String) -> Void, waits: @MainActor () -> Void) async throws -> Reply {
        let body = await encoded(wire, instructions, tools, turns)
        let request = request(wire.address, wire.headers(key: key), body: body)
        var pause = 2.0
        for attempt in 0..<5 {
            try Task.checkCancellation()
            do {
                return try await stream(request, wire, heard)
            } catch let failure as ModelReply.Failure where failure.isPassing && attempt < 4 {
                heard("")
                if attempt == 1 { waits() }
                try await Task.sleep(for: .seconds(pause))
                pause = min(pause * 2, 20)
            }
        }
        throw ModelReply.Failure(message: "The model's server is too busy right now. Try again later.", isPassing: false)
    }

    /// Long conversations with pictures take a moment to write out.
    @concurrent private static func encoded(_ wire: ModelWire, _ instructions: String, _ tools: [AgentTool], _ turns: [ModelTurn]) async -> Data {
        wire.body(instructions: instructions, tools: tools, turns: turns).data
    }

    @concurrent private static func stream(_ request: URLRequest, _ wire: ModelWire, _ heard: @escaping @MainActor (String) -> Void) async throws -> Reply {
        do {
            let (bytes, response) = try await session.bytes(for: request)
            let http = response as? HTTPURLResponse, status = http?.statusCode ?? 0
            guard status == 200 else {
                var data = Data()
                for try await byte in bytes where data.count < 60_000 { data.append(byte) }
                throw trouble(JSONValue(data) ?? .string(String(decoding: data.prefix(300), as: UTF8.self)), status)
            }
            var reply = ModelReply(format: wire.format)
            if http?.mimeType == "application/json" {
                // A few servers never stream.
                var data = Data()
                for try await byte in bytes where data.count < 8_000_000 { data.append(byte) }
                try reply.read(line: "data: " + String(decoding: data, as: UTF8.self).replacing("\n", with: " "))
            } else {
                var shown = ContinuousClock.now, length = 0
                for try await line in bytes.lines {
                    try reply.read(line: line)
                    // Drawing every single letter would only cost time.
                    if reply.text.count != length, ContinuousClock.now - shown > .milliseconds(60) {
                        (shown, length) = (.now, reply.text.count)
                        let text = reply.text
                        await heard(text)
                    }
                    if reply.isComplete, wire.format != .openAI { break }
                }
            }
            guard reply.isComplete else { throw ModelReply.Failure(message: "The connection to the model was lost.", isPassing: true) }
            let text = reply.text
            await heard(text)
            return Reply(turn: try reply.turn(), isCutOff: reply.isCutOff)
        } catch let error as URLError {
            throw explained(error, wire)
        }
    }

    private nonisolated static func explained(_ error: URLError, _ wire: ModelWire) -> any Error {
        switch error.code {
        case .cancelled: CancellationError()
        case .notConnectedToInternet: ModelReply.Failure(message: "This Mac is offline. Apple's model still works.", isPassing: false)
        case .cannotConnectToHost, .cannotFindHost:
            ModelReply.Failure(message: wire.isLocal ? "Nothing answers at \(wire.base.absoluteString). Is the program with the model running?" : "\(wire.base.host() ?? "The server") can't be reached. Check the address in Settings.", isPassing: false)
        case .networkConnectionLost, .timedOut: ModelReply.Failure(message: "The connection to the model was lost.", isPassing: true)
        default: ModelReply.Failure(message: error.localizedDescription, isPassing: false)
        }
    }

    private nonisolated static func trouble(_ reply: JSONValue, _ status: Int) -> any Error {
        let failure = ModelReply.failure(reply, status: status), message = failure.message
        if status == 401 || status == 403 { return Unwelcome(message: message) }
        if status < 500, let match = message.firstMatch(of: /max_tokens:?\s*\d+\s*>\s*(\d+)/), let limit = Int(match.1) { return TooMuch(limit: limit) }
        if status == 413 || message.firstMatch(of: /(?i)(?:context|prompt|input|message).{0,40}(?:too\s(?:long|large)|length|window|exceed|maximum)|too\smany\stokens/) != nil { return TooLong() }
        if status < 500, status != 429, message.firstMatch(of: /(?i)\bimages?\b|image_url|vision|multimodal/) != nil { return Blind() }
        return failure
    }

    /// The models that a key can use.
    @concurrent static func models(_ wire: ModelWire, key: String) async throws -> [ModelHub.Model] {
        do {
            var request = request(wire.modelsAddress, wire.headers(key: key))
            request.timeoutInterval = 20
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200, let reply = JSONValue(data) else { throw trouble(JSONValue(data) ?? .null, status) }
            return ModelWire.models(in: reply).map { ModelHub.Model(id: $0.id, name: $0.name) }
        } catch let error as URLError {
            throw explained(error, wire)
        }
    }

    /// Sends a form and reads the JSON that comes back, for logins.
    @concurrent static func post(_ url: URL, form: [String: String]) async throws -> JSONValue {
        var parts = URLComponents()
        parts.queryItems = form.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = request(url, ["Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"], body: Data((parts.percentEncodedQuery ?? "").replacing("+", with: "%2B").utf8))
        request.timeoutInterval = 30
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let reply = JSONValue(data) else {
            let reply = JSONValue(data) ?? .null
            throw Unwelcome(message: reply["error_description"]?.text ?? ModelReply.failure(reply, status: status).message)
        }
        return reply
    }
}
