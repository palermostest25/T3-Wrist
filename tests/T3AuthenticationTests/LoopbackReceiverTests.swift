#if canImport(Network)
    import Foundation
    import Testing

    @testable import T3Authentication

    @Suite struct LoopbackReceiverTests {
        /// Reports the redirect instead of following it.
        private final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
            func urlSession(
                _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
            ) async -> URLRequest? { nil }
        }

        @Test(.timeLimit(.minutes(1))) func receivesTheRedirectOnce() async throws {
            let receiver = try LoopbackReceiver(finishURL: URL(string: "wrist-signin://done")!)
            let port = try await receiver.start()
            #expect(port > 0)

            let (_, other) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/favicon.ico")!)
            #expect((other as? HTTPURLResponse)?.statusCode == 404)

            let (_, response) = try await URLSession.shared.data(
                for: URLRequest(url: URL(string: "http://127.0.0.1:\(port)/callback?code=c&state=s")!), delegate: NoRedirect())
            let http = try #require(response as? HTTPURLResponse)
            #expect(http.statusCode == 302)
            #expect(http.value(forHTTPHeaderField: "Location") == "wrist-signin://done")
            #expect(try await receiver.callback().query() == "code=c&state=s")
            await receiver.stop()
        }

        @Test(.timeLimit(.minutes(1))) func stoppingEndsTheWait() async throws {
            let receiver = try LoopbackReceiver(finishURL: URL(string: "wrist-signin://done")!)
            _ = try await receiver.start()
            let answer = Task { try await receiver.callback() }
            await receiver.stop()
            await #expect(throws: CancellationError.self) { try await answer.value }
        }
    }
#endif
