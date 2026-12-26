import Foundation
import T3Models
import Testing

@testable import T3Client

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

actor ScriptedTransport: HTTPTransport {
    struct Reply: Sendable {
        var status = 200
        var headers = ["Content-Type": "application/json"]
        var body: String
    }
    var requests: [URLRequest] = []
    private var replies: [Result<Reply, URLError>]
    init(_ replies: [Result<Reply, URLError>]) { self.replies = replies }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let reply = try replies.removeFirst().get()
        return (Data(reply.body.utf8), HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!)
    }

    func body(_ index: Int) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: requests[index].httpBody!) }
}

@Suite struct MCPClientTests {
    func client(_ transport: ScriptedTransport, token: String? = "secret") -> T3Client {
        T3Client(mcp: MCPClient(endpoint: URL(string: "https://env.example.com/mcp")!, clientName: "t", clientVersion: "1", transport: transport, token: { token }))
    }

    static let sent = #"{"threadId":"t","messageId":"m","runId":"r","status":"running","delivery":"started"}"#
    static func result(_ structured: String) -> String { #"{"jsonrpc":"2.0","id":1,"result":{"content":[],"structuredContent":\#(structured),"isError":false}}"# }

    @Test func sendsSessionless() async throws {
        let transport = ScriptedTransport([.success(.init(body: Self.result(Self.sent)))])
        let result = try await client(transport).send("env2", thread: "t", message: "hi", requestID: "key")
        #expect(result.runId == "r")
        let request = await transport.requests[0]
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(request.value(forHTTPHeaderField: "MCP-Protocol-Version") == "2026-07-28")
        #expect(request.value(forHTTPHeaderField: "Mcp-Name") == "t3_thread_send")
        let arguments = try await transport.body(0)["params"]?["arguments"]
        #expect(arguments == ["environmentId": "env2", "threadId": "t", "message": "hi", "clientRequestId": "key"])
    }

    @Test func fallsBackToASession() async throws {
        let transport = ScriptedTransport([
            .success(.init(status: 400, body: #"{"jsonrpc":"2.0","id":1,"error":{"code":-32022,"message":"Unsupported protocol version"}}"#)),
            .success(.init(headers: ["Content-Type": "application/json", "Mcp-Session-Id": "s1"], body: Self.result("{}"))),
            .success(.init(body: Self.result(Self.sent))),
        ])
        _ = try await client(transport).send(nil, thread: "t", message: "hi", requestID: "key")
        let last = await transport.requests[2]
        #expect(last.value(forHTTPHeaderField: "Mcp-Session-Id") == "s1")
        #expect(try await transport.body(2)["params"]?["arguments"]?["clientRequestId"] == "key")
    }

    @Test func readsAnEventStream() async throws {
        let stream = "event: message\ndata: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/x\"}\n\nevent: message\ndata: \(Self.result(Self.sent))\n\n"
        let transport = ScriptedTransport([.success(.init(headers: ["Content-Type": "text/event-stream"], body: stream))])
        #expect(try await client(transport).send(nil, thread: "t", message: "hi", requestID: "k").messageId == "m")
    }

    @Test func mapsRefusals() async throws {
        let refusal = #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"{\"_tag\":\"OrchestratorMcpFailure\",\"code\":\"runtime_mode_escalation_denied\",\"message\":\"agent words\"}"}],"isError":true}}"#
        let missing = #"{"jsonrpc":"2.0","id":1,"error":{"code":-32602,"message":"Tool 't3_thread_send' not found"}}"#
        let transport = ScriptedTransport([.success(.init(body: refusal)), .success(.init(body: missing))])
        let client = client(transport)
        let error = await #expect(throws: T3Error.self) { try await client.send(nil, thread: "t", message: "hi", requestID: "k") }
        #expect(error?.isAmbiguous == false)
        #expect(error?.localizedDescription.contains("Full access") == true)
        await #expect(throws: T3Error.unsupported(tool: "t3_thread_send")) { try await client.send(nil, thread: "t", message: "hi", requestID: "k") }
    }

    @Test(arguments: [(401, T3Error.signInRequired), (502, .environmentOffline), (530, .environmentOffline), (500, .server(status: 500))])
    func mapsStatus(_ status: Int, _ expected: T3Error) async throws {
        let transport = ScriptedTransport([.success(.init(status: status, headers: ["Content-Type": "text/html"], body: "<html>"))])
        await #expect(throws: expected) { try await client(transport).environmentLinks() }
    }

    @Test func knowsWhichFailuresAreAmbiguous() async throws {
        let transport = ScriptedTransport([.failure(URLError(.networkConnectionLost)), .failure(URLError(.timedOut)), .failure(URLError(.notConnectedToInternet))])
        let client = client(transport)
        for ambiguous in [true, true, false] {
            let error = await #expect(throws: T3Error.self) { try await client.environmentLinks() }
            #expect(error?.isAmbiguous == ambiguous)
            #expect(error?.isConnectivity == true)
        }
    }

    @Test func neverCallsWithoutAToken() async throws {
        let transport = ScriptedTransport([])
        await #expect(throws: T3Error.signInRequired) { try await client(transport, token: nil).environmentLinks() }
        #expect(await transport.requests.isEmpty)
    }

    @Test func pollsEvents() async throws {
        let body = #"{"jsonrpc":"2.0","id":1,"result":{"events":[{"eventId":"e","name":"thread.run_settled","timestamp":"2026-12-26T02:00:00.000Z","data":{"id":"x","type":"thread.run_settled","occurredAt":"2026-12-26T02:00:00.000Z","projectId":"p","threadId":"t","parentThreadId":null,"actor":{"type":"system"},"isSubagentChild":false,"runId":"r","outcome":"completed"}}],"cursor":"c.1","truncated":false,"hasMore":false,"nextPollMs":30000}}"#
        let transport = ScriptedTransport([.success(.init(body: body))])
        let page = try await client(transport).milestones("thread.run_settled", cursor: nil)
        #expect(page.cursor == "c.1")
        #expect(page.events.first?.data.outcome == "completed")
        #expect(try await transport.body(0)["params"]?["cursor"] == .null)
    }
}
