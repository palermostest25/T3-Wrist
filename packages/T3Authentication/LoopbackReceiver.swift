#if canImport(Network)
    import Foundation
    import Network

    /// Receives one OAuth redirect on 127.0.0.1 (RFC 8252 §7.3).
    ///
    /// T3 Code only redirects to `https` or loopback addresses, so a custom URL scheme cannot receive
    /// the code directly. This listener is reachable from this device only, answers a single
    /// `/callback` request, then sends the browser to `finishURL` so the sign-in sheet closes itself.
    /// That second address carries no code.
    public actor LoopbackReceiver {
        private let listener: NWListener
        private let finishURL: URL
        private var waiting: CheckedContinuation<URL, any Error>?
        private var result: Result<URL, any Error>?
        private let queue = DispatchQueue(label: "wrist.loopback")

        public init(finishURL: URL) throws {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
            listener = try NWListener(using: parameters)
            self.finishURL = finishURL
        }

        /// Starts listening and returns the port the system chose.
        public func start() async throws -> UInt16 {
            listener.newConnectionHandler = { [weak self] connection in
                Task { await self?.accept(connection) }
            }
            return try await withCheckedThrowingContinuation { continuation in
                let once = Once()
                listener.stateUpdateHandler = { [listener] state in
                    switch state {
                    case .ready: once.run { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                    case .failed(let error): once.run { continuation.resume(throwing: error) }
                    case .cancelled: once.run { continuation.resume(throwing: CancellationError()) }
                    default: break
                    }
                }
                listener.start(queue: queue)
            }
        }

        public func callback() async throws -> URL {
            if let result { return try result.get() }
            return try await withCheckedThrowingContinuation { waiting = $0 }
        }

        public func stop() {
            listener.cancel()
            finish(.failure(CancellationError()))
        }

        private func finish(_ outcome: Result<URL, any Error>) {
            guard result == nil else { return }
            result = outcome
            waiting?.resume(with: outcome)
            waiting = nil
        }

        private func accept(_ connection: NWConnection) {
            connection.start(queue: queue)
            read(connection, buffered: Data())
        }

        private nonisolated func read(_ connection: NWConnection, buffered: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, done, error in
                let received = buffered + (data ?? Data())
                if let line = Self.requestLine(received) {
                    Task { await self?.respond(connection, target: line) }
                } else if done || error != nil || received.count > 32_768 {
                    connection.cancel()
                } else {
                    self?.read(connection, buffered: received)
                }
            }
        }

        private func respond(_ connection: NWConnection, target: String) {
            let url = URL(string: "http://127.0.0.1" + target)
            let isCallback = url?.path() == "/callback"
            let head =
                isCallback
                ? "HTTP/1.1 302 Found\r\nLocation: \(finishURL.absoluteString)\r\n"
                : "HTTP/1.1 404 Not Found\r\n"
            let reply = head + "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            // Closes the sending side first, so the browser gets the whole reply before the connection ends.
            connection.send(
                content: Data(reply.utf8), contentContext: .finalMessage, isComplete: true,
                completion: .contentProcessed { _ in connection.cancel() })
            if isCallback, let url { finish(.success(url)) }
        }

        static func requestLine(_ data: Data) -> String? {
            guard let text = String(data: data, encoding: .utf8), let end = text.range(of: "\r\n") else { return nil }
            let parts = text[..<end.lowerBound].split(separator: " ")
            guard parts.count == 3, parts[0] == "GET", parts[1].hasPrefix("/") else { return "/" }
            return String(parts[1])
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func run(_ body: () -> Void) {
            let first = lock.withLock {
                defer { done = true }
                return !done
            }
            if first { body() }
        }
    }
#endif
