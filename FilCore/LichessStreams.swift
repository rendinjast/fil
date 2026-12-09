import Foundation

/// A time control in seconds, the unit the challenge endpoints take.
public struct TimeControl: Sendable, Equatable {
    public let limit: Int
    public let increment: Int

    public init(limit: Int, increment: Int) {
        self.limit = limit
        self.increment = increment
    }

    /// Parses a pool id such as `10+5`, where the limit is in minutes.
    public init?(pool: String) {
        let parts = pool.split(separator: "+")
        guard parts.count == 2, let minutes = Int(parts[0]), let increment = Int(parts[1]) else {
            return nil
        }
        self.init(limit: minutes * 60, increment: increment)
    }

    /// What the board API can seek: Rapid, Classical and Correspondence. Blitz only works for
    /// direct challenges and games against the computer, and Bullet never does.
    /// Lichess treats anything under 10 minutes as Blitz or faster, so 600 seconds is the line.
    public var isSeekable: Bool { limit >= 600 }
}

/// What arrives on the account's event stream.
public enum LichessEvent: Sendable {
    case gameStart(LichessClient.GameEventInfo)
    case gameFinish(LichessClient.GameEventInfo)
    case challenge(LichessClient.Challenge)
    case challengeCanceled(LichessClient.Challenge)
    case challengeDeclined(LichessClient.Challenge)
    case unknown(String)

    private struct Envelope: Decodable {
        let type: String
        let game: LichessClient.GameEventInfo?
        let challenge: LichessClient.Challenge?
    }

    public static func decode(_ line: String) throws -> LichessEvent {
        let data = Data(line.utf8)
        let decoder = JSONDecoder()
        let envelope = try decoder.decode(Envelope.self, from: data)

        switch envelope.type {
        case "gameStart":
            guard let game = envelope.game else { return .unknown(envelope.type) }
            return .gameStart(game)
        case "gameFinish":
            guard let game = envelope.game else { return .unknown(envelope.type) }
            return .gameFinish(game)
        case "challenge":
            guard let challenge = envelope.challenge else { return .unknown(envelope.type) }
            return .challenge(challenge)
        case "challengeCanceled":
            guard let challenge = envelope.challenge else { return .unknown(envelope.type) }
            return .challengeCanceled(challenge)
        case "challengeDeclined":
            guard let challenge = envelope.challenge else { return .unknown(envelope.type) }
            return .challengeDeclined(challenge)
        default:
            return .unknown(envelope.type)
        }
    }
}

/// What arrives on a single game's stream.
public enum GameStreamEvent: Sendable {
    case full(LichessClient.GameFull)
    case state(LichessClient.GameState)
    case chat(LichessClient.ChatLine)
    case opponentGone(LichessClient.OpponentGone)
    case unknown(String)

    private struct TypeOnly: Decodable {
        let type: String
    }

    public static func decode(_ line: String) throws -> GameStreamEvent {
        let data = Data(line.utf8)
        let decoder = JSONDecoder()
        let type = try decoder.decode(TypeOnly.self, from: data).type

        switch type {
        case "gameFull":
            return .full(try decoder.decode(LichessClient.GameFull.self, from: data))
        case "gameState":
            return .state(try decoder.decode(LichessClient.GameState.self, from: data))
        case "chatLine":
            return .chat(try decoder.decode(LichessClient.ChatLine.self, from: data))
        case "opponentGone":
            return .opponentGone(try decoder.decode(LichessClient.OpponentGone.self, from: data))
        default:
            return .unknown(type)
        }
    }
}
