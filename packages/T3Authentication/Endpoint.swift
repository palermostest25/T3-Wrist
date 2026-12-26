import Foundation

public enum EndpointError: Error, LocalizedError, Equatable {
    case empty, notAnAddress, insecure

    public var errorDescription: String? {
        switch self {
        case .empty: "Paste the MCP URL from T3 Code."
        case .notAnAddress: "That doesn’t look like a T3 Code address."
        case .insecure: "Sign-in needs an https:// address. Turn on T3 Connect for this environment, then copy its MCP URL again."
        }
    }
}

public enum Endpoint {
    static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "[::1]", "::1"]

    /// Accepts an MCP URL, a bare host, or any page address on the server, and returns `https://host/mcp`.
    public static func normalize(_ input: String) throws(EndpointError) -> URL {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw .empty }
        guard text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { throw .notAnAddress }
        if !text.contains("://") { text = "https://" + text }
        guard let parsed = URLComponents(string: text), let host = parsed.host, !host.isEmpty,
            parsed.user == nil, parsed.password == nil
        else { throw .notAnAddress }
        let isLoopback = loopbackHosts.contains(host)
        guard host.contains(".") || isLoopback else { throw .notAnAddress }
        switch parsed.scheme?.lowercased() {
        case "https": break
        // Upstream allows OAuth over plain HTTP on loopback only. Useful in the simulator.
        case "http" where isLoopback: break
        case "http": throw .insecure
        default: throw .notAnAddress
        }
        var result = URLComponents()
        result.scheme = parsed.scheme?.lowercased()
        result.host = host.lowercased()
        result.port = parsed.port
        result.path = "/mcp"
        guard let url = result.url else { throw .notAnAddress }
        return url
    }

    /// Whether the address is a T3 Connect tunnel, which works from any network, rather than the server's own.
    public static func isT3Connect(_ url: URL) -> Bool {
        url.scheme == "https" && url.host()?.lowercased().hasSuffix(".t3coderelay.com") == true
    }

    public static func isLoopback(_ url: URL) -> Bool { url.host().map(loopbackHosts.contains) ?? false }

    public static func origin(of url: URL) -> String {
        var components = URLComponents()
        components.scheme = url.scheme
        components.host = url.host()
        components.port = url.port
        return components.string ?? ""
    }
}
