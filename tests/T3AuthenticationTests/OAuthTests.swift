import Foundation
import T3Models
import Testing

@testable import T3Authentication

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@Suite struct EndpointTests {
    @Test(arguments: [
        "https://env.example.com/mcp", "env.example.com", " https://ENV.example.com/mcp/ ", "https://env.example.com/pair#token=abc",
    ])
    func normalizes(_ input: String) throws { #expect(try Endpoint.normalize(input).absoluteString == "https://env.example.com/mcp") }

    @Test func knowsT3ConnectAddresses() {
        #expect(Endpoint.isT3Connect(URL(string: "https://prod-abc.t3coderelay.com/mcp")!))
        #expect(!Endpoint.isT3Connect(URL(string: "https://code.example.com/mcp")!))
        #expect(!Endpoint.isT3Connect(URL(string: "https://t3coderelay.com.example.com/mcp")!))
    }

    @Test func allowsLoopbackOnly() throws {
        #expect(try Endpoint.normalize("http://127.0.0.1:3773/mcp").absoluteString == "http://127.0.0.1:3773/mcp")
        #expect(throws: EndpointError.insecure) { try Endpoint.normalize("http://192.168.1.10:3773") }
    }

    @Test(arguments: ["hello", "ftp://a.b", "two words.com", "https://user:pw@a.b/mcp"])
    func rejects(_ input: String) { #expect(throws: EndpointError.notAnAddress) { try Endpoint.normalize(input) } }
}

@Suite struct OAuthTests {
    /// Answers like T3 Code's OAuth routes, and records what it was sent.
    actor FakeServer {
        var origin = "https://env.example.com"
        var tokenOrigin = "https://env.example.com"
        var bodies: [String: String] = [:]
        func set(tokenOrigin: String) { self.tokenOrigin = tokenOrigin }

        func handle(_ request: URLRequest) -> (Data, HTTPURLResponse) {
            let path = request.url!.path
            bodies[path] = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let body: String =
                switch path {
                case "/.well-known/oauth-protected-resource/mcp":
                    #"{"resource":"\#(origin)/mcp","authorization_servers":["\#(origin)"]}"#
                case "/.well-known/oauth-authorization-server":
                    #"{"issuer":"\#(origin)","authorization_endpoint":"\#(origin)/oauth/mcp/authorize","token_endpoint":"\#(tokenOrigin)/oauth/mcp/token","registration_endpoint":"\#(origin)/oauth/mcp/register","code_challenge_methods_supported":["S256"]}"#
                case "/oauth/mcp/register": #"{"client_id":"body.sig"}"#
                case "/oauth/mcp/token":
                    #"{"access_token":"secret","token_type":"Bearer","expires_in":2592000,"scope":"orchestration:read orchestration:operate"}"#
                default: "{}"
                }
            let status = path == "/oauth/mcp/register" ? 201 : 200
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    let server = FakeServer()
    var client: OAuthClient {
        OAuthClient(endpoint: URL(string: "https://env.example.com/mcp")!, send: { [server] in await server.handle($0) }, now: { Date(timeIntervalSince1970: 0) })
    }

    @Test func pkceMatchesRFC7636() {
        #expect(PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk").challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let pkce = PKCE()
        #expect(pkce.verifier.count == 64)
        #expect(pkce != PKCE())
    }

    @Test func signsIn() async throws {
        let pending = try await client.begin(clientName: "Wrist", redirectPort: 5000)
        let query = URLComponents(url: pending.authorizationURL, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(query.first { $0.name == "redirect_uri" }?.value == "http://127.0.0.1:5000/callback")
        #expect(query.first { $0.name == "code_challenge_method" }?.value == "S256")
        #expect(!pending.authorizationURL.absoluteString.contains(pending.pkce.verifier))

        let callback = URL(string: "http://127.0.0.1:5000/callback?code=abc&state=\(pending.state)&iss=https://env.example.com")!
        let grant = try await client.complete(pending, callback: callback)
        #expect(grant.token == "secret")
        #expect(grant.canOperate)
        #expect(grant.expiresAt == Date(timeIntervalSince1970: 2_592_000))
        #expect(await server.bodies["/oauth/mcp/token"]?.contains("code_verifier=\(pending.pkce.verifier)") == true)
    }

    @Test func rejectsAForeignState() async throws {
        let pending = try await client.begin(clientName: "Wrist", redirectPort: 5000)
        for query in ["code=abc&state=other&iss=https://env.example.com", "code=abc&state=\(pending.state)&iss=https://evil.example", "code=abc"] {
            await #expect(throws: OAuthError.stateMismatch) {
                try await client.complete(pending, callback: URL(string: "http://127.0.0.1:5000/callback?\(query)")!)
            }
        }
        #expect(await server.bodies["/oauth/mcp/token"] == nil)
    }

    @Test func reportsDenial() async throws {
        let pending = try await client.begin(clientName: "Wrist", redirectPort: 5000)
        await #expect(throws: OAuthError.denied) {
            try await client.complete(pending, callback: URL(string: "http://127.0.0.1:5000/callback?error=access_denied&state=\(pending.state)&iss=https://env.example.com")!)
        }
    }

    @Test func refusesMetadataForAnotherHost() async throws {
        await server.set(tokenOrigin: "https://evil.example")
        await #expect(throws: OAuthError.untrustedMetadata) { try await client.begin(clientName: "Wrist", redirectPort: 5000) }
    }
}
