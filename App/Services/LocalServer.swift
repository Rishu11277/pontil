import Foundation
import Network
import PontilCore

/// A tiny server that only programs on this Mac can reach, and that only runs while it is needed: for the tools of Claude Code and Codex,
/// and for the moment in which a ChatGPT login comes back.
final class LocalServer {
    enum Reply {
        case done(Data)
        /// For answers that take a while, such as a tool that waits for the person.
        case later(() async -> JSONValue)
    }

    private struct Unavailable: Error {}

    private let listener: NWListener
    private let answer: (LocalRequest) async -> Reply
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var work: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var starting: CheckedContinuation<Void, any Error>?
    private(set) var port: UInt16 = 0

    init(answer: @escaping (LocalRequest) async -> Reply) throws {
        let parameters = NWParameters.tcp
        // Nothing outside this Mac can connect to this address.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters)
        self.answer = answer
    }

    /// Returns once programs can connect.
    func start() async throws {
        listener.newConnectionHandler = { [weak self] connection in MainActor.assumeIsolated { self?.take(connection) } }
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready: self?.begin(nil)
                case .failed(let error): self?.begin(error)
                case .cancelled: self?.begin(Unavailable())
                default: break
                }
            }
        }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            starting = done
            listener.start(queue: .main)
        }
        guard let port = listener.port?.rawValue, port > 0 else { throw Unavailable() }
        self.port = port
    }

    private func begin(_ problem: (any Error)?) {
        let waiting = starting
        starting = nil
        if let problem { waiting?.resume(throwing: problem) } else { waiting?.resume() }
    }

    func stop() {
        listener.cancel()
        for task in work.values { task.cancel() }
        for connection in connections.values { connection.cancel() }
        work = [:]
        connections = [:]
    }

    private func take(_ connection: NWConnection) {
        guard connections.count < 32 else { return connection.cancel() }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: self?.forget(id)
                default: break
                }
            }
        }
        connection.start(queue: .main)
        read(connection, Data())
    }

    private func forget(_ id: ObjectIdentifier) {
        connections[id] = nil
        work.removeValue(forKey: id)?.cancel()
    }

    private func read(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isOver, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                let all = before + (data ?? Data())
                do {
                    if let request = try LocalRequest(all) { return self.reply(to: request, on: connection) }
                    if isOver || error != nil { connection.cancel() } else { self.read(connection, all) }
                } catch {
                    self.send(LocalRequest.response("400 Bad Request"), on: connection, isLast: true)
                }
            }
        }
    }

    private func reply(to request: LocalRequest, on connection: NWConnection) {
        // A web page could point a name of its own at this Mac. Programs here use the number.
        guard request.headers["host"] == "127.0.0.1:\(port)" else { return send(LocalRequest.response("403 Forbidden"), on: connection, isLast: true) }
        work[ObjectIdentifier(connection)] = Task {
            switch await answer(request) {
            case .done(let data): send(data, on: connection, isLast: true)
            case .later(let result):
                send(LocalRequest.streamHead, on: connection, isLast: false)
                let pulse = Task {
                    while !Task.isCancelled {
                        send(LocalRequest.stillThere, on: connection, isLast: false)
                        try? await Task.sleep(for: .seconds(15))
                    }
                }
                let value = await result()
                pulse.cancel()
                send(LocalRequest.event(value), on: connection, isLast: true)
            }
        }
    }

    private func send(_ data: Data, on connection: NWConnection, isLast: Bool) {
        // The other side hears that this was all, and the connection closes once everything has arrived.
        connection.send(content: data, contentContext: isLast ? .finalMessage : .defaultMessage, isComplete: isLast, completion: .contentProcessed { _ in
            if isLast { MainActor.assumeIsolated { connection.cancel() } }
        })
    }
}
