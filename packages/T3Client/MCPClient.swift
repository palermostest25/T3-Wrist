import Foundation
import T3Models

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Plain URLSession tasks, which watchOS allows on Wi-Fi, on cellular and through the iPhone.
public final class URLSessionTransport: NSObject, HTTPTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private var session: URLSession!

    public override init() {
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 90
        #if !os(Linux)
            configuration.waitsForConnectivity = false
            configuration.allowsExpensiveNetworkAccess = true
            configuration.allowsConstrainedNetworkAccess = true
        #endif
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }

    /// The MCP endpoint never redirects. Following one could hand the token to another host.
    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private struct ToolResult: Decodable {
    struct Content: Decodable { var text: String? }
    var structuredContent: JSONValue?
    var content: [Content]?
    var isError: Bool?
}

private struct Envelope<Value: Decodable>: Decodable {
    struct Failure: Decodable {
        var code: Int
        var message: String
    }
    var result: Value?
    var error: Failure?
}

/// JSON-RPC over MCP's Streamable HTTP transport.
///
/// It prefers the sessionless protocol, where every request stands alone: a watch that slept or
/// changed networks has no session to rebuild. Servers without it get the session handshake.
public actor MCPClient {
    static let sessionless = "2026-07-28"
    static let sessionBased = "2025-06-18"

    private enum Mode {
        case sessionless
        case session(id: String?)
    }

    private let endpoint: URL
    private let token: @Sendable () -> String?
    private let transport: any HTTPTransport
    private let clientInfo: JSONValue
    private var mode = Mode.sessionless
    private var nextID = 1

    public init(
        endpoint: URL, clientName: String, clientVersion: String, transport: any HTTPTransport,
        token: @escaping @Sendable () -> String?
    ) {
        self.endpoint = endpoint
        self.token = token
        self.transport = transport
        clientInfo = ["name": .string(clientName), "version": .string(clientVersion)]
    }

    /// Calls a tool and decodes its structured result.
    public func call<Result: Decodable & Sendable>(
        _ tool: String, _ arguments: [String: JSONValue], timeout: TimeInterval = 25, as type: Result.Type = Result.self
    ) async throws -> Result {
        let result: ToolResult = try await request(
            "tools/call", ["name": .string(tool), "arguments": .object(arguments)], name: tool, timeout: timeout)
        let text = result.content?.compactMap(\.text).first
        if result.isError == true { throw Self.toolError(text) }
        let payload: Data
        if let structured = result.structuredContent {
            payload = try JSONEncoder().encode(structured)
        } else if let text {
            payload = Data(text.utf8)
        } else {
            throw T3Error.unreadableResponse
        }
        do { return try T3JSON.decoder().decode(Result.self, from: payload) } catch { throw T3Error.unreadableResponse }
    }

    public func toolNames() async throws -> Set<String> {
        struct Tools: Decodable {
            struct Tool: Decodable { var name: String }
            var tools: [Tool]
        }
        let result: Tools = try await request("tools/list", [:])
        return Set(result.tools.map(\.name))
    }

    /// Reads one page of an MCP event type. Only the sessionless protocol has events.
    public func pollEvents(_ name: String, cursor: String?, limit: Int = 50) async throws -> MilestonePage {
        try await request(
            "events/poll",
            [
                "name": .string(name), "arguments": [:], "cursor": cursor.map(JSONValue.string) ?? .null,
                "maxEvents": .int(limit),
            ], name: name)
    }

    private func request<Result: Decodable>(
        _ method: String, _ params: [String: JSONValue], name: String? = nil, timeout: TimeInterval = 25
    ) async throws -> Result {
        if case .session(nil) = mode { try await openSession() }
        do {
            return try await attempt(method, params, name: name, timeout: timeout)
        } catch is ProtocolUnsupported {
            // Refused before the method ran, so sending it again cannot repeat work.
            guard method != "events/poll" else { throw T3Error.unsupported(tool: method) }
            try await openSession()
            do {
                return try await attempt(method, params, name: name, timeout: timeout)
            } catch is ProtocolUnsupported {
                throw T3Error.unreadableResponse
            }
        }
    }

    private struct ProtocolUnsupported: Error {}

    private func openSession() async throws {
        let (_, response) = try await post(
            "initialize",
            [
                "protocolVersion": .string(Self.sessionBased), "capabilities": [:], "clientInfo": clientInfo,
            ], version: Self.sessionBased, headers: [:], timeout: 20)
        guard response.statusCode == 200 else { throw Self.httpError(response.statusCode) }
        mode = .session(id: response.value(forHTTPHeaderField: "Mcp-Session-Id") ?? "")
    }

    private func attempt<Result: Decodable>(
        _ method: String, _ params: [String: JSONValue], name: String?, timeout: TimeInterval
    ) async throws -> Result {
        var params = params
        var headers: [String: String] = [:]
        let version: String
        switch mode {
        case .sessionless:
            version = Self.sessionless
            headers["Mcp-Method"] = method
            if let name { headers["Mcp-Name"] = name }
            params["_meta"] = [
                "io.modelcontextprotocol/protocolVersion": .string(version),
                "io.modelcontextprotocol/clientInfo": clientInfo,
                "io.modelcontextprotocol/clientCapabilities": [:],
            ]
        case .session(let id):
            version = Self.sessionBased
            if let id, !id.isEmpty { headers["Mcp-Session-Id"] = id }
        }

        let (data, response) = try await post(method, params, version: version, headers: headers, timeout: timeout)
        let body = Self.message(in: data, contentType: response.value(forHTTPHeaderField: "Content-Type"))

        // Read the error on its own first: a result of another shape must not hide it.
        if let failure = (try? JSONDecoder().decode(Envelope<JSONValue>.self, from: body))?.error {
            if response.statusCode == 401 { throw T3Error.signInRequired }
            switch mode {
            // -32022 and -32004 are "unsupported protocol version"; -32600 is an older server asking for a session.
            case .sessionless where [-32022, -32004, -32600].contains(failure.code): throw ProtocolUnsupported()
            case .session where response.statusCode == 404 || failure.message.contains("Session"):
                mode = .session(id: nil)
                throw ProtocolUnsupported()
            default: break
            }
            let isMissingTool = failure.message.hasPrefix("Tool '") && failure.message.hasSuffix("not found")
            if failure.code == -32601 || isMissingTool {
                throw T3Error.unsupported(tool: name ?? method)
            }
            throw T3Error.refused(code: "rpc_\(failure.code)", message: failure.message)
        }
        guard response.statusCode == 200 else { throw Self.httpError(response.statusCode) }
        guard let result = (try? T3JSON.decoder().decode(Envelope<Result>.self, from: body))?.result else {
            throw T3Error.unreadableResponse
        }
        return result
    }

    private func post(
        _ method: String, _ params: [String: JSONValue], version: String, headers: [String: String], timeout: TimeInterval
    ) async throws -> (Data, HTTPURLResponse) {
        guard let token = token() else { throw T3Error.signInRequired }
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = try JSONEncoder().encode(
            JSONValue.object([
                "jsonrpc": "2.0", "id": .int(nextID), "method": .string(method), "params": .object(params),
            ]))
        nextID += 1
        do {
            return try await transport.send(request)
        } catch let error as URLError {
            throw Self.networkError(error)
        }
    }

    static func httpError(_ status: Int) -> T3Error {
        switch status {
        case 401: .signInRequired
        // 502 to 504, and Cloudflare's 52x and 530: the tunnel is up but the host is not.
        case 502, 503, 504, 520...530: .environmentOffline
        default: .server(status: status)
        }
    }

    static func networkError(_ error: URLError) -> any Error {
        switch error.code {
        case .cancelled: CancellationError()
        case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed,
            .internationalRoamingOff, .secureConnectionFailed, .serverCertificateUntrusted:
            T3Error.offline
        default: T3Error.interrupted
        }
    }

    static func toolError(_ text: String?) -> T3Error {
        guard let text else { return .refused(code: "unknown", message: "T3 Code refused the request.") }
        if let failure = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)), let code = failure["code"]?.stringValue {
            return .refused(code: code, message: failure["message"]?.stringValue ?? "T3 Code refused the request.")
        }
        return .refused(code: "unknown", message: text)
    }

    /// A reply can come as one JSON body or as an event stream whose last message is the reply.
    static func message(in data: Data, contentType: String?) -> Data {
        guard contentType?.contains("text/event-stream") == true, let text = String(data: data, encoding: .utf8) else {
            return data
        }
        let messages = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n").compactMap { event in
            let lines = event.split(separator: "\n").filter { $0.hasPrefix("data:") }
            return lines.isEmpty
                ? nil : lines.map { $0.dropFirst(5).trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        }
        let reply = messages.last { $0.contains("\"result\"") || $0.contains("\"error\"") }
        return Data((reply ?? "").utf8)
    }
}
