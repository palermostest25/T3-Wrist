import Foundation
import T3Models

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public enum OAuthError: Error, LocalizedError, Equatable {
    case notT3Code
    case untrustedMetadata
    case registrationFailed(String)
    case denied
    case stateMismatch
    case server(String)
    case unreachable(String)

    public var errorDescription: String? {
        switch self {
        case .notT3Code: "No T3 Code server answered at that address. Check the URL and that the environment is online."
        case .untrustedMetadata: "The server’s sign-in details point to a different address, so sign-in was stopped."
        case .registrationFailed(let reason): "T3 Code didn’t accept this app: \(reason)"
        case .denied: "Access was denied in T3 Code."
        case .stateMismatch: "The sign-in response didn’t match this request. Start again."
        case .server(let reason): reason
        case .unreachable(let reason): reason
        }
    }
}

struct AuthorizationServerMetadata: Decodable {
    var issuer: String
    var authorization_endpoint: URL
    var token_endpoint: URL
    var registration_endpoint: URL
    var revocation_endpoint: URL?
    var code_challenge_methods_supported: [String]
}

struct ProtectedResourceMetadata: Decodable {
    var resource: String
    var authorization_servers: [String]
}

public struct AccessGrant: Sendable, Equatable {
    public var token: String
    public var expiresAt: Date
    public var scopes: Set<String>

    /// Without this scope the person approved read-only access.
    public var canOperate: Bool { scopes.contains("orchestration:operate") }

    public init(token: String, expiresAt: Date, scopes: Set<String>) {
        self.token = token
        self.expiresAt = expiresAt
        self.scopes = scopes
    }
}

/// A sign-in in progress. It never leaves memory.
public struct PendingAuthorization: Sendable {
    public let authorizationURL: URL
    public let redirectURI: String
    let clientID: String
    let pkce: PKCE
    let state: String
    let issuer: String
    let resource: String
    let tokenEndpoint: URL
}

/// T3 Code's MCP sign-in: OAuth 2.1 with PKCE and dynamic registration, as a public client.
/// See apps/server/src/auth/McpOAuth.ts upstream. There is no client secret and no refresh token;
/// a grant lasts 30 days.
public struct OAuthClient: Sendable {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    /// Registered without a port: T3 Code ignores the port on loopback redirects (RFC 8252 §7.3).
    static let registeredRedirect = "http://127.0.0.1/callback"

    let endpoint: URL
    let send: Send
    let now: @Sendable () -> Date

    public init(endpoint: URL, send: @escaping Send = OAuthClient.urlSession, now: @escaping @Sendable () -> Date = { Date() }) {
        self.endpoint = endpoint
        self.send = send
        self.now = now
    }

    /// Reads the server's metadata, registers this app, and returns the page to open.
    /// `redirectPort` is where this app listens on loopback for the answer.
    public func begin(clientName: String, redirectPort: UInt16) async throws -> PendingAuthorization {
        let origin = Endpoint.origin(of: endpoint)
        let resource: ProtectedResourceMetadata = try await getJSON(origin + "/.well-known/oauth-protected-resource/mcp")
        let metadata: AuthorizationServerMetadata = try await getJSON(origin + "/.well-known/oauth-authorization-server")

        // T3 Code is its own authorization server. Anything else would send the code or token elsewhere.
        let endpoints = [metadata.authorization_endpoint, metadata.token_endpoint, metadata.registration_endpoint]
        guard resource.resource == endpoint.absoluteString, resource.authorization_servers.contains(origin),
            metadata.issuer == origin, endpoints.allSatisfy({ Endpoint.origin(of: $0) == origin }),
            metadata.code_challenge_methods_supported.contains("S256")
        else { throw OAuthError.untrustedMetadata }

        let clientID = try await register(name: clientName, at: metadata.registration_endpoint)
        let pkce = PKCE()
        let state = PKCE.random(bytes: 24)
        let redirectURI = "http://127.0.0.1:\(redirectPort)/callback"
        var components = URLComponents(url: metadata.authorization_endpoint, resolvingAgainstBaseURL: false)!
        components.percentEncodedQuery = Self.formEncode([
            ("response_type", "code"), ("client_id", clientID), ("redirect_uri", redirectURI),
            ("code_challenge", pkce.challenge), ("code_challenge_method", "S256"), ("state", state),
            ("resource", resource.resource),
        ])
        return PendingAuthorization(
            authorizationURL: components.url!, redirectURI: redirectURI, clientID: clientID, pkce: pkce, state: state,
            issuer: metadata.issuer, resource: resource.resource, tokenEndpoint: metadata.token_endpoint
        )
    }

    /// Checks the redirect this app received and trades its code for a token.
    public func complete(_ pending: PendingAuthorization, callback: URL) async throws -> AccessGrant {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        guard value("state") == pending.state, value("iss") == pending.issuer else { throw OAuthError.stateMismatch }
        if let error = value("error") {
            throw error == "access_denied" ? OAuthError.denied : .server(value("error_description") ?? error)
        }
        guard let code = value("code"), !code.isEmpty else { throw OAuthError.stateMismatch }

        struct Token: Decodable {
            var access_token: String
            var expires_in: Double
            var scope: String
        }
        let (data, response) = try await post(pending.tokenEndpoint, form: [
            ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", pending.redirectURI),
            ("client_id", pending.clientID), ("code_verifier", pending.pkce.verifier), ("resource", pending.resource),
        ])
        guard response.statusCode == 200, let token = try? JSONDecoder().decode(Token.self, from: data) else {
            throw OAuthError.server(Self.errorDescription(data) ?? "T3 Code could not finish the sign-in. Start again.")
        }
        return AccessGrant(
            token: token.access_token, expiresAt: now().addingTimeInterval(token.expires_in),
            scopes: Set(token.scope.split(separator: " ").map(String.init))
        )
    }

    /// Ends the session on the server (RFC 7009). An already revoked token succeeds too.
    public func revoke(token: String) async throws {
        let url = URL(string: Endpoint.origin(of: endpoint) + "/oauth/mcp/revoke")!
        let (_, response) = try await post(url, form: [("token", token)])
        guard response.statusCode == 200 else {
            throw OAuthError.server("T3 Code didn’t confirm that access was revoked.")
        }
    }

    /// Public facts about the server: its name, version and capabilities.
    public func descriptor() async throws -> EnvironmentDescriptor {
        try await getJSON(Endpoint.origin(of: endpoint) + "/.well-known/t3/environment")
    }

    private func register(name: String, at url: URL) async throws -> String {
        struct Registration: Decodable { var client_id: String }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            JSONValue.object([
                "client_name": .string(name), "redirect_uris": [.string(Self.registeredRedirect)],
                "token_endpoint_auth_method": "none",
            ]))
        let (data, response) = try await perform(request)
        guard (200..<300).contains(response.statusCode), let result = try? JSONDecoder().decode(Registration.self, from: data)
        else { throw OAuthError.registrationFailed(Self.errorDescription(data) ?? "status \(response.statusCode)") }
        return result.client_id
    }

    private func getJSON<T: Decodable>(_ string: String) async throws -> T {
        guard let url = URL(string: string) else { throw OAuthError.notT3Code }
        let (data, response) = try await perform(URLRequest(url: url))
        guard response.statusCode == 200, let value = try? T3JSON.decoder().decode(T.self, from: data) else {
            throw OAuthError.notT3Code
        }
        return value
    }

    private func post(_ url: URL, form: [(String, String)]) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncode(form).utf8)
        return try await perform(request)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            return try await send(request)
        } catch let error as URLError {
            throw OAuthError.unreachable(error.localizedDescription)
        }
    }

    static func errorDescription(_ data: Data) -> String? {
        (try? JSONDecoder().decode(JSONValue.self, from: data))?["error_description"]?.stringValue
    }

    static func formEncode(_ fields: [(String, String)]) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }

    /// An ephemeral session: sign-in responses are never cached and carry no cookies.
    public static let urlSession: Send = {
        let session = URLSession(configuration: .ephemeral)
        return { request in
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data, response)
        }
    }()
}
