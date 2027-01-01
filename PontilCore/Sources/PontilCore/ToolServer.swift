import Foundation

/// Offers the assistant's tools to Claude Code and Codex on this Mac, in the Model Context Protocol. This part only understands messages.
public enum ToolServer {
    public enum Answer: Sendable, Equatable {
        /// The reply to send at once.
        case reply(JSONValue)
        /// A tool to use first. Its result goes into `reply(to:_:)`.
        case use(id: JSONValue, name: String, input: JSONValue)
        /// Nothing to say, as with notices.
        case none
    }

    public static func answer(_ message: JSONValue, tools: [AgentTool], version: String) -> Answer {
        guard let method = message["method"]?.text else { return .none }
        guard let id = message["id"], id != .null else { return .none }
        switch method {
        case "initialize":
            return .reply(result(id, [
                "protocolVersion": .string(message["params"]?["protocolVersion"]?.text ?? "2025-06-18"), "capabilities": ["tools": [:]],
                "serverInfo": ["name": "pontil", "version": .string(version)],
            ]))
        case "ping": return .reply(result(id, [:]))
        case "tools/list":
            return .reply(result(id, ["tools": .array(tools.map { ["name": .string($0.name), "description": .string($0.about), "inputSchema": $0.schema] })]))
        case "tools/call":
            guard let name = message["params"]?["name"]?.text else { return .reply(failure(id, -32602, "The tool has no name.")) }
            return .use(id: id, name: name, input: message["params"]?["arguments"] ?? .object([:]))
        default: return .reply(failure(id, -32601, "Unknown method \(method)."))
        }
    }

    public static func reply(to id: JSONValue, _ done: ToolResult) -> JSONValue {
        var content: [JSONValue] = [["type": "text", "text": .string(done.text)]]
        if let image = done.image { content.append(["type": "image", "data": .string(image.base64EncodedString()), "mimeType": "image/jpeg"]) }
        return result(id, ["content": .array(content), "isError": .bool(done.isError)])
    }

    private static func result(_ id: JSONValue, _ value: JSONValue) -> JSONValue { ["jsonrpc": "2.0", "id": id, "result": value] }
    private static func failure(_ id: JSONValue, _ code: Int, _ message: String) -> JSONValue { ["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(message)]] }
}

/// One request as it arrives on a connection, for the two small servers that only this Mac can reach.
public struct LocalRequest: Sendable, Equatable {
    public var method = ""
    public var path = ""
    public var query: [String: String] = [:]
    public var headers: [String: String] = [:]
    public var body = Data()

    /// Reads a request once all of it is there. Nil means that more has to come.
    public init?(_ data: Data, most: Int = 2_000_000) throws {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > 64_000 { throw Problem.tooLarge }
            return nil
        }
        let lines = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/1") else { throw Problem.unreadable }
        method = String(first[0])
        let target = URLComponents(string: String(first[1]))
        path = target?.path ?? ""
        query = Dictionary((target?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { first, _ in first }
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // Programs of this Mac know how long their messages are. Nothing else is needed here.
        guard headers["transfer-encoding"] == nil else { throw Problem.unreadable }
        let length = headers["content-length"].map { Int($0) ?? -1 } ?? 0
        guard length >= 0 else { throw Problem.unreadable }
        guard length <= most else { throw Problem.tooLarge }
        let rest = data[end.upperBound...]
        guard rest.count >= length else { return nil }
        body = Data(rest.prefix(length))
    }

    public enum Problem: Error { case unreadable, tooLarge }

    public static func response(_ status: String, type: String = "text/plain; charset=utf-8", _ body: Data = Data()) -> Data {
        Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8) + body
    }

    /// The start of an answer that takes a while. Comments in between keep the line open.
    public static let streamHead = Data("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
    public static let stillThere = Data(": working\n\n".utf8)
    public static func event(_ value: JSONValue) -> Data { Data("event: message\ndata: \(value.encoded)\n\n".utf8) }
}
