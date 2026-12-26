import Foundation

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

public struct PKCE: Sendable, Equatable {
    public let verifier: String
    public let challenge: String

    public init() { self.init(verifier: Self.random(bytes: 48)) }

    public init(verifier: String) {
        self.verifier = verifier
        challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
    }

    /// The platform's secure generator, base64url encoded.
    static func random(bytes: Int) -> String {
        SymmetricKey(size: SymmetricKeySize(bitCount: bytes * 8)).withUnsafeBytes { Data($0) }.base64URL
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
