import Foundation

/// The slice of the Lichess API this app needs.
public struct LichessClient: Sendable {
    public enum Failure: LocalizedError, Sendable {
        case unexpectedStatus(Int)
        case rejected(String)

        public var errorDescription: String? {
            switch self {
            case .unexpectedStatus(let code):
                "Lichess answered with HTTP \(code)."
            case .rejected(let reason):
                reason
            }
        }
    }

    // MARK: - Account

    /// The public profile of the logged in account.
    public struct Account: Decodable, Equatable, Sendable {
        public let id: String
        public let username: String
    }

    // MARK: - Games

    /// The games the account is playing right now.
    public struct OngoingGames: Decodable, Equatable, Sendable {
        public let nowPlaying: [OngoingGame]
        public let nbMyTurn: Int
    }

    public struct OngoingGame: Decodable, Equatable, Sendable {
        public let gameId: String
        public let fullId: String
        public let fen: String
        public let color: String
        public let lastMove: String?
        public let isMyTurn: Bool
        public let hasMoved: Bool
        public let rated: Bool
        public let speed: String
        public let perf: String
        public let secondsLeft: Int?
        public let opponent: Opponent

        public struct Opponent: Decodable, Equatable, Sendable {
            public let username: String
            public let rating: Int?
            public let ai: Int?
        }
    }

    /// A finished game from the export endpoint.
    public struct FinishedGame: Decodable, Equatable, Sendable {
        public let id: String
        public let status: String
        public let perf: String
        public let speed: String
        public let rated: Bool
        public let createdAt: Int
        public let lastMoveAt: Int
        public let winner: String?
        public let players: Players

        public struct Players: Decodable, Equatable, Sendable {
            public let white: Side
            public let black: Side
        }

        public struct Side: Decodable, Equatable, Sendable {
            public let user: User?
            public let rating: Int?
            public let ratingDiff: Int?
        }

        public struct User: Decodable, Equatable, Sendable {
            public let name: String
            public let id: String
        }
    }

    // MARK: - Live games

    public struct Variant: Decodable, Equatable, Sendable {
        public let key: String
        public let name: String
    }

    public struct Perf: Decodable, Equatable, Sendable {
        public let name: String
        public let icon: String?
    }

    public struct GameClock: Decodable, Equatable, Sendable {
        public let initial: Int
        public let increment: Int
    }

    public struct GamePlayer: Decodable, Equatable, Sendable {
        public let id: String?
        /// Left out for a computer opponent, which has no account.
        public let name: String?
        public let rating: Int?
        public let title: String?
        public let aiLevel: Int?
    }

    public struct GameState: Decodable, Equatable, Sendable {
        public let moves: String
        public let wtime: Int
        public let btime: Int
        /// Only sent when the game has a clock, so correspondence and unlimited games leave them out.
        public let winc: Int?
        public let binc: Int?
        public let status: String
        public let winner: String?
        public let wdraw: Bool?
        public let bdraw: Bool?
        public let wtakeback: Bool?
        public let btakeback: Bool?
    }

    public struct GameFull: Decodable, Sendable {
        public let id: String
        public let variant: Variant
        public let clock: GameClock?
        public let speed: String
        public let perf: Perf
        public let rated: Bool
        public let createdAt: Int
        public let white: GamePlayer
        public let black: GamePlayer
        /// Which side this stream's player is, as Lichess tells it; left out for a spectator.
        public let player: String?
        public let initialFen: String
        public let state: GameState
    }

    public struct ChatLine: Decodable, Sendable {
        public let room: String
        public let username: String
        public let text: String
    }

    public struct OpponentGone: Decodable, Sendable {
        public let gone: Bool
        public let claimWinInSeconds: Int?
    }

    // MARK: - Events and challenges

    public struct GameEventOpponent: Decodable, Equatable, Sendable {
        public let username: String?
        public let rating: Int?
        public let ai: Int?
    }

    public struct GameEventInfo: Decodable, Equatable, Sendable {
        public let gameId: String
        public let fullId: String
        public let color: String?
        public let fen: String?
        public let lastMove: String?
        public let speed: String?
        public let perf: String?
        public let rated: Bool?
        public let isMyTurn: Bool?
        public let secondsLeft: Int?
        public let winner: String?
        public let opponent: GameEventOpponent?
    }

    public struct ChallengeUser: Decodable, Equatable, Sendable {
        public let id: String?
        public let name: String?
    }

    public struct Challenge: Decodable, Equatable, Sendable {
        public let id: String
        public let url: String
        public let status: String
        public let rated: Bool?
        public let speed: String?
        public let color: String?
        public let destUser: ChallengeUser?
        public let urlWhite: String?
        public let urlBlack: String?
    }

    /// The reply to a challenge against the computer, which starts at once.
    public struct AIGame: Decodable, Equatable, Sendable {
        public let id: String
        public let fullId: String?
        public let player: String?
        public let speed: String?
    }

    private struct TokenResponse: Decodable {
        let accessToken: String

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
        }
    }

    private struct ErrorResponse: Decodable {
        let error: String?
        let errorDescription: String?

        enum CodingKeys: String, CodingKey {
            case error
            case errorDescription = "error_description"
        }
    }

    private let baseURL = URL(string: "https://lichess.org")!
    private let transport: any HTTPTransport
    private let userAgent: String

    public init(
        transport: any HTTPTransport = URLSessionTransport(),
        userAgent: String = LichessClient.defaultUserAgent
    ) {
        self.transport = transport
        self.userAgent = userAgent
    }

    /// Lichess refuses crawler-like user agents on some endpoints, so every request names the app.
    public static let defaultUserAgent: String = {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        return "Fil/\(version) (macOS)"
    }()

    // MARK: - Puzzles

    /// The daily puzzle, which needs no account.
    public func dailyPuzzle() async throws -> Puzzle {
        let (data, response) = try await transport.send(makeRequest(path: "api/puzzle/daily"))
        guard response.statusCode == 200 else { throw Failure.unexpectedStatus(response.statusCode) }

        return try JSONDecoder().decode(PuzzleResponse.self, from: data).puzzle
    }

    /// Ids of fresh puzzles, picked for the account's puzzle rating and never seen before.
    ///
    /// Uses the batch endpoint because `api/puzzle/next` would repeat the account's current session
    /// puzzle: Lichess only moves that session on when a puzzle is solved on Lichess itself, and this
    /// app solves locally. A batch always samples a new path, so it keeps returning new puzzles.
    /// The batch does not carry the starting position, so the puzzle itself still has to be fetched.
    public func puzzleBatch(
        token: String?,
        angle: PuzzleScope = .mix,
        count: Int = 3
    ) async throws -> [String] {
        let request = makeRequest(
            path: "api/puzzle/batch/\(angle.rawValue)",
            query: [URLQueryItem(name: "nb", value: String(count))],
            token: token
        )
        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 else { throw Failure.unexpectedStatus(response.statusCode) }

        return try JSONDecoder().decode(PuzzleBatchResponse.self, from: data).puzzles.map(\.puzzle.id)
    }

    /// Records a completed puzzle attempt. Lichess only changes the account rating when `rated` is true.
    public func submitPuzzleResult(
        token: String,
        puzzleID: String,
        won: Bool,
        rated: Bool,
        angle: PuzzleScope
    ) async throws {
        struct Solution: Encodable {
            let id: String
            let win: Bool
            let rated: Bool
        }
        struct Submission: Encodable {
            let solutions: [Solution]
        }

        var request = makeRequest(
            path: "api/puzzle/batch/\(angle.rawValue)",
            method: "POST",
            accept: "application/json",
            token: token
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            Submission(solutions: [Solution(id: puzzleID, win: won, rated: rated)])
        )

        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 else {
            if response.statusCode == 401 || response.statusCode == 403 {
                throw Failure.unexpectedStatus(response.statusCode)
            }
            throw Failure.rejected(Self.rejection(from: data, status: response.statusCode))
        }
    }

    /// One puzzle with the position to show.
    public func puzzle(id: String) async throws -> Puzzle {
        let (data, response) = try await transport.send(makeRequest(path: "api/puzzle/\(id)"))
        guard response.statusCode == 200 else { throw Failure.unexpectedStatus(response.statusCode) }

        return try JSONDecoder().decode(PuzzleResponse.self, from: data).puzzle
    }

    private struct PuzzleBatchResponse: Decodable {
        struct Item: Decodable {
            struct Ref: Decodable {
                let id: String
            }

            let puzzle: Ref
        }

        let puzzles: [Item]
    }

    // MARK: - Account

    /// The URL that starts the authorization code flow. Lichess only accepts `S256` challenges.
    public static func authorizeURL(
        clientID: String,
        redirectURI: URL,
        challenge: String,
        state: String,
        scopes: [String]
    ) -> URL {
        var components = URLComponents(string: "https://lichess.org/oauth")!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state)
        ]
        return components.url!
    }

    /// Trades an authorization code for an access token.
    public func exchangeCode(
        _ code: String,
        verifier: String,
        redirectURI: URL,
        clientID: String
    ) async throws -> String {
        let request = makeRequest(
            path: "api/token",
            method: "POST",
            form: [
                "grant_type": "authorization_code",
                "code": code,
                "code_verifier": verifier,
                "redirect_uri": redirectURI.absoluteString,
                "client_id": clientID
            ]
        )

        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 else {
            throw Failure.rejected(Self.rejection(from: data, status: response.statusCode))
        }

        return try JSONDecoder().decode(TokenResponse.self, from: data).accessToken
    }

    public func account(token: String) async throws -> Account {
        let (data, response) = try await transport.send(makeRequest(path: "api/account", token: token))
        guard response.statusCode == 200 else { throw Failure.unexpectedStatus(response.statusCode) }

        return try JSONDecoder().decode(Account.self, from: data)
    }

    /// Revokes the token on Lichess, so disconnecting ends it on their side too.
    public func revoke(token: String) async throws {
        let request = makeRequest(path: "api/token", method: "DELETE", token: token)
        let (_, response) = try await transport.send(request)
        guard response.statusCode == 204 || response.statusCode == 200 else {
            throw Failure.unexpectedStatus(response.statusCode)
        }
    }

    // MARK: - Game lists

    public func ongoingGames(token: String, limit: Int = 9) async throws -> OngoingGames {
        let request = makeRequest(
            path: "api/account/playing",
            query: [URLQueryItem(name: "nb", value: String(limit))],
            token: token
        )

        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 else { throw Failure.unexpectedStatus(response.statusCode) }

        return try JSONDecoder().decode(OngoingGames.self, from: data)
    }

    /// The most recent finished games, newest first.
    public func recentGames(username: String, limit: Int = 10) async throws -> [FinishedGame] {
        let request = makeRequest(
            path: "api/games/user/\(username)",
            query: [URLQueryItem(name: "max", value: String(limit))],
            accept: "application/x-ndjson"
        )

        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 else { throw Failure.unexpectedStatus(response.statusCode) }

        let decoder = JSONDecoder()
        return String(decoding: data, as: UTF8.self)
            .split(separator: "\n")
            .compactMap { line in
                guard !line.isEmpty else { return nil }
                return try? decoder.decode(FinishedGame.self, from: Data(line.utf8))
            }
    }

    // MARK: - Starting a game

    /// Opens a seek. The seek only stays alive while this call is running, so cancelling the
    /// task cancels the seek. Lichess closes the connection once someone accepts.
    public func seek(
        token: String,
        timeControl: TimeControl,
        rated: Bool = true,
        color: String = "random"
    ) async throws {
        let request = makeRequest(
            path: "api/board/seek",
            method: "POST",
            token: token,
            form: [
                "time": String(timeControl.limit / 60),
                "increment": String(timeControl.increment),
                "rated": rated ? "true" : "false",
                "variant": "standard",
                "color": color
            ]
        )

        for try await _ in transport.lines(for: request) {}
    }

    /// Starts a game against the computer.
    public func challengeAI(
        token: String,
        level: Int,
        timeControl: TimeControl,
        color: String = "random"
    ) async throws -> AIGame {
        let request = makeRequest(
            path: "api/challenge/ai",
            method: "POST",
            token: token,
            form: [
                "level": String(level),
                "clock.limit": String(timeControl.limit),
                "clock.increment": String(timeControl.increment),
                "variant": "standard",
                "color": color
            ]
        )

        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 || response.statusCode == 201 else {
            throw Failure.rejected(Self.rejection(from: data, status: response.statusCode))
        }

        return try JSONDecoder().decode(AIGame.self, from: data)
    }

    /// Challenges another player. The game starts when they accept, under the same id.
    public func challengeUser(
        token: String,
        username: String,
        timeControl: TimeControl,
        rated: Bool = false,
        color: String = "random"
    ) async throws -> Challenge {
        let request = makeRequest(
            path: "api/challenge/\(username)",
            method: "POST",
            token: token,
            form: [
                "clock.limit": String(timeControl.limit),
                "clock.increment": String(timeControl.increment),
                "rated": rated ? "true" : "false",
                "variant": "standard",
                "color": color
            ]
        )

        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 else {
            throw Failure.rejected(Self.rejection(from: data, status: response.statusCode))
        }

        return try JSONDecoder().decode(Challenge.self, from: data)
    }

    /// Creates a challenge anyone can join, and returns the link to share.
    public func openChallenge(
        token: String,
        timeControl: TimeControl,
        rated: Bool = false
    ) async throws -> Challenge {
        let request = makeRequest(
            path: "api/challenge/open",
            method: "POST",
            token: token,
            form: [
                "clock.limit": String(timeControl.limit),
                "clock.increment": String(timeControl.increment),
                "rated": rated ? "true" : "false",
                "variant": "standard"
            ]
        )

        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 else {
            throw Failure.rejected(Self.rejection(from: data, status: response.statusCode))
        }

        return try JSONDecoder().decode(Challenge.self, from: data)
    }

    public func cancelChallenge(token: String, challengeID: String) async throws {
        let request = makeRequest(path: "api/challenge/\(challengeID)/cancel", method: "POST", token: token)
        let (_, response) = try await transport.send(request)
        guard response.statusCode == 200 else { throw Failure.unexpectedStatus(response.statusCode) }
    }

    // MARK: - Playing

    public func eventStream(token: String) -> AsyncThrowingStream<LichessEvent, Error> {
        let request = makeRequest(path: "api/stream/event", accept: "application/x-ndjson", token: token)
        return decodeLines(transport.lines(for: request), with: LichessEvent.decode)
    }

    public func gameStream(token: String, gameID: String) -> AsyncThrowingStream<GameStreamEvent, Error> {
        let request = makeRequest(
            path: "api/board/game/stream/\(gameID)",
            accept: "application/x-ndjson",
            token: token
        )
        return decodeLines(transport.lines(for: request), with: GameStreamEvent.decode)
    }

    public func move(token: String, gameID: String, uci: String, offeringDraw: Bool = false) async throws {
        let query = offeringDraw ? [URLQueryItem(name: "offeringDraw", value: "true")] : []
        let request = makeRequest(
            path: "api/board/game/\(gameID)/move/\(uci)",
            query: query,
            method: "POST",
            token: token
        )

        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 else {
            throw Failure.rejected(Self.rejection(from: data, status: response.statusCode))
        }
    }

    public func resign(token: String, gameID: String) async throws {
        try await post(path: "api/board/game/\(gameID)/resign", token: token)
    }

    public func abort(token: String, gameID: String) async throws {
        try await post(path: "api/board/game/\(gameID)/abort", token: token)
    }

    /// `accept` offers or accepts a draw, `false` declines the opponent's offer.
    public func draw(token: String, gameID: String, accept: Bool) async throws {
        try await post(path: "api/board/game/\(gameID)/draw/\(accept ? "yes" : "no")", token: token)
    }

    private func post(path: String, token: String) async throws {
        let request = makeRequest(path: path, method: "POST", token: token)
        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 else {
            throw Failure.rejected(Self.rejection(from: data, status: response.statusCode))
        }
    }

    // MARK: - Helpers

    private func decodeLines<T: Sendable>(
        _ lines: AsyncThrowingStream<String, Error>,
        with decode: @escaping @Sendable (String) throws -> T
    ) -> AsyncThrowingStream<T, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in lines {
                        // A line this app does not understand must not close a stream that carries
                        // the rest of the game.
                        if let value = try? decode(line) { continuation.yield(value) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func makeRequest(
        path: String,
        query: [URLQueryItem] = [],
        method: String = "GET",
        accept: String = "application/json",
        token: String? = nil,
        form: [String: String]? = nil
    ) -> URLRequest {
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }

        var request = URLRequest(url: components.url!)
        // Puzzles and games must come from the network, never from the shared URL cache.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpMethod = method
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let form {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Self.formBody(form)
        }

        return request
    }

    static func formBody(_ fields: [String: String]) -> Data {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = fields
            .sorted { $0.key < $1.key }
            .map { key, value -> String in
                let escaped = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(key)=\(escaped)"
            }
            .joined(separator: "&")

        return Data(encoded.utf8)
    }

    static func rejection(from data: Data, status: Int) -> String {
        if let body = try? JSONDecoder().decode(ErrorResponse.self, from: data) {
            let parts = [body.errorDescription, body.error].compactMap { $0 }
            if !parts.isEmpty { return parts.joined(separator: " ") }
        }
        return "Lichess answered with HTTP \(status)."
    }
}
