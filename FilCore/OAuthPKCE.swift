import CryptoKit
import Foundation
import Security

/// The random values of one OAuth authorization request.
public struct PKCE: Sendable, Equatable {
    public let verifier: String
    public let challenge: String
    public let state: String

    public init(verifier: String = PKCE.randomString(), state: String = PKCE.randomString()) {
        self.verifier = verifier
        self.challenge = PKCE.challenge(for: verifier)
        self.state = state
    }

    /// `BASE64URL(SHA256(verifier))`, which is what `code_challenge_method=S256` expects.
    public static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// 64 characters from the unreserved set, well above Lichess's 43 character minimum.
    public static func randomString(length: Int = 64) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        var result = ""

        while result.count < length {
            var bytes = [UInt8](repeating: 0, count: 32)
            let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            if status != errSecSuccess {
                // SecRandom should not fail here. The system generator backs this fallback.
                bytes = (0..<32).map { _ in UInt8.random(in: 0...255) }
            }

            for byte in bytes where byte < 198 {
                // 198 is the largest multiple of the alphabet size below 256, so this stays uniform.
                result.append(alphabet[Int(byte) % alphabet.count])
                if result.count == length { break }
            }
        }

        return result
    }
}
