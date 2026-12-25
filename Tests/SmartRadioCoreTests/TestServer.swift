import Foundation
import Network
import XCTest

/// Kleiner HTTP-Server auf 127.0.0.1: So laufen die Verbindungstests ohne Internet und ohne echte Sender.
final class TestServer: @unchecked Sendable {
    struct Response {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        /// Verbindung offen lassen, wie ein Sender, der weiter sendet.
        var staysOpen = false
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "TestServer")
    private var connections: [NWConnection] = []
    private var requests: [String] = []
    /// Antwort auf einen Pfad; `count`: der wievielte Abruf dieses Pfads es ist (ab 1).
    private let answer: (_ path: String, _ count: Int) -> Response

    init(_ answer: @escaping (_ path: String, _ count: Int) -> Response) throws {
        self.answer = answer
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        listener = try NWListener(using: params, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success else { throw URLError(.cannotConnectToHost) }
    }

    deinit { stop() }

    func stop() {
        listener.cancel()
        queue.async { [connections] in connections.forEach { $0.cancel() } }
    }

    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)\(path)")! }

    func count(_ path: String) -> Int { queue.sync { requests.filter { $0 == path }.count } }

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self, let data else { return }
            let path = String(decoding: data, as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            requests.append(path)
            let response = answer(path, requests.filter { $0 == path }.count)
            var head = "HTTP/1.1 \(response.status) Test\r\nConnection: close\r\n"
            for (name, value) in response.headers { head += "\(name): \(value)\r\n" }
            if !response.staysOpen { head += "Content-Length: \(response.body.count)\r\n" }
            connection.send(content: Data((head + "\r\n").utf8) + response.body, isComplete: !response.staysOpen,
                            completion: .contentProcessed { _ in if !response.staysOpen { connection.cancel() } })
        }
    }
}

/// Sammelt, was Rückrufe auf fremden Warteschlangen melden.
final class Collected<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value] = []
    var values: [Value] { lock.withLock { stored } }
    func add(_ value: Value) { lock.withLock { stored.append(value) } }
}

extension XCTestCase {
    /// Wartet, bis `condition` stimmt, und meldet sonst einen Fehler.
    func waitUntil(_ what: String, timeout: Double = 10, file: StaticString = #filePath, line: UInt = #line,
                   _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < end else { return XCTFail("Nicht eingetreten: \(what)", file: file, line: line) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }
}
