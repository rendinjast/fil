import ChessKit
import Foundation
import Observation

/// Starts games and plays them: the event stream, then a seek or a challenge, then the game stream.
@MainActor
@Observable
public final class GameSession {
    public enum State {
        case idle
        case starting
        case seeking
        case waiting(LichessClient.Challenge)
        case playing(LiveGame)
        case finished(LiveGame)
        case failed(String)
    }

    public struct PromotionChoice: Equatable {
        public let from: Square
        public let to: Square
    }

    public private(set) var state: State = .idle
    public private(set) var selected: Square?
    public private(set) var legalTargets: [Square] = []
    /// Moves chosen while the opponent is thinking. One is played each time the turn arrives.
    public private(set) var premoves: [UCIMove] = []
    /// Counts queued premoves, so the view can sound each one.
    public private(set) var premoveCount = 0
    /// The piece a pawn is promoted to without asking, or `nil` to show the picker. The app sets
    /// this from the settings.
    public var defaultPromotion: () -> Piece.Kind? = { nil }
    public private(set) var pendingPromotion: PromotionChoice?
    public private(set) var message: String?
    /// Counts moves the player tried that cannot be played, so the view can sound them.
    public private(set) var rejectedMoveCount = 0
    /// When the clocks of the last stream update arrived, so the view can tick them down.
    public private(set) var clocksUpdatedAt = Date()

    private let client: LichessClient
    private var token: String?
    private var userID: String?
    private var eventTask: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?
    private var gameTask: Task<Void, Never>?
    /// The game whose stream is open, so a repeated game start does not reopen it.
    private var streamingGameID: String?
    private var pendingChallengeID: String?
    private var lastState: LichessClient.GameState?

    public init(client: LichessClient = LichessClient()) {
        self.client = client
    }

    // MARK: - Connection

    /// Keeps the event stream open for as long as there is a token.
    public func connect(token: String?, userID: String?) {
        guard token != self.token else {
            self.userID = userID
            return
        }

        stopEverything()
        self.token = token
        self.userID = userID
        guard let token else { return }

        eventTask = Task { await listenForEvents(token: token) }
    }

    // MARK: - Starting a game

    /// Opens a seek for a pool. Lichess pairs it with the next matching player.
    public func seek(_ timeControl: TimeControl) {
        guard let token, case .idle = state else { return }
        state = .seeking
        message = nil

        actionTask = Task {
            do {
                try await client.seek(token: token, timeControl: timeControl)
            } catch {
                if !Task.isCancelled, case .seeking = state {
                    state = .failed(error.localizedDescription)
                }
                return
            }

            // Lichess closes the connection when someone accepts, and the game takes over by then.
            if case .seeking = state, gameTask == nil { state = .idle }
        }
    }

    public func challengeAI(level: Int, timeControl: TimeControl) {
        guard let token, case .idle = state else { return }
        state = .starting
        message = nil

        actionTask = Task {
            do {
                let game = try await client.challengeAI(token: token, level: level, timeControl: timeControl)
                // The AI challenge reply's "player" is the side to move, not this account's side,
                // so the color is left to the gameFull player ids.
                startGame(id: game.id, color: nil, token: token)
            } catch {
                if !Task.isCancelled { state = .failed(error.localizedDescription) }
            }
        }
    }

    public func challenge(username: String, timeControl: TimeControl) {
        guard let token, case .idle = state else { return }
        state = .starting
        message = nil

        actionTask = Task {
            do {
                let challenge = try await client.challengeUser(
                    token: token,
                    username: username,
                    timeControl: timeControl
                )
                guard !Task.isCancelled else {
                    Task { try? await client.cancelChallenge(token: token, challengeID: challenge.id) }
                    return
                }
                pendingChallengeID = challenge.id
                state = .waiting(challenge)
            } catch {
                if !Task.isCancelled { state = .failed(error.localizedDescription) }
            }
        }
    }

    public func openChallenge(timeControl: TimeControl) {
        guard let token, case .idle = state else { return }
        state = .starting
        message = nil

        actionTask = Task {
            do {
                let challenge = try await client.openChallenge(token: token, timeControl: timeControl)
                guard !Task.isCancelled else {
                    Task { try? await client.cancelChallenge(token: token, challengeID: challenge.id) }
                    return
                }
                pendingChallengeID = challenge.id
                state = .waiting(challenge)
            } catch {
                if !Task.isCancelled { state = .failed(error.localizedDescription) }
            }
        }
    }

    /// Cancels a seek or a challenge that has not been accepted.
    public func cancel() {
        let challengeID = pendingChallengeID
        actionTask?.cancel()
        actionTask = nil
        pendingChallengeID = nil

        switch state {
        case .starting, .seeking, .waiting:
            // The game stream may already be opening for a game that has not arrived yet.
            gameTask?.cancel()
            gameTask = nil
            streamingGameID = nil
            state = .idle
        default:
            break
        }

        if let challengeID, let token {
            Task { try? await client.cancelChallenge(token: token, challengeID: challengeID) }
        }
    }

    public func dismiss() {
        if case .failed = state { state = .idle }
    }

    /// Opens a game picked from the list, whether it is being played or already finished.
    public func resume(gameID: String, color: String?) {
        guard let token else { return }
        cancel()
        startGame(id: gameID, color: color, token: token)
    }

    // MARK: - Playing

    public func tap(_ square: Square) {
        // The board is showing an earlier position, so there is nothing to pick on it.
        guard case .playing(let game) = state, pendingPromotion == nil, pliesBack == 0 else { return }

        if let selected, legalTargets.contains(square) {
            attempt(from: selected, to: square)
            return
        }

        if selected == square {
            selected = nil
            legalTargets = []
            return
        }

        // Tapping a piece with a queued premove takes the premove back, so a second click
        // undoes it instead of picking the piece for another premove.
        if let index = premoves.firstIndex(where: { $0.from == square }) {
            premoves.remove(at: index)
            selected = nil
            legalTargets = []
            return
        }

        // Queued premoves are kept, so the next one can be picked for the turn after them.
        // While the opponent is to move, the picks are premoves, which may also aim at squares
        // this account's own pieces still hold.
        let targets = game.isMyTurn
            ? game.legalMoves(from: square)
            : game.projecting(premoves).premoveDestinations(from: square)
        if targets.isEmpty {
            selected = nil
            legalTargets = []
        } else {
            selected = square
            legalTargets = targets
        }
    }

    public func move(from: Square, to: Square) {
        guard case .playing = state, pendingPromotion == nil, pliesBack == 0 else { return }
        attempt(from: from, to: to)
    }

    public func choosePromotion(_ kind: Piece.Kind) {
        guard let choice = pendingPromotion else { return }
        pendingPromotion = nil
        submit(from: choice.from, to: choice.to, promotion: kind)
    }

    public func resign() {
        perform { try await self.client.resign(token: $0, gameID: $1) }
    }

    public func abort() {
        perform { try await self.client.abort(token: $0, gameID: $1) }
    }

    public func offerDraw() {
        perform { try await self.client.draw(token: $0, gameID: $1, accept: true) }
    }

    public func declineDraw() {
        perform { try await self.client.draw(token: $0, gameID: $1, accept: false) }
    }

    /// Leaves a finished game and goes back to the lobby.
    public func leave() {
        gameTask?.cancel()
        gameTask = nil
        streamingGameID = nil
        lastState = nil
        message = nil
        pliesBack = 0
        clearSelection()
        premoves = []
        state = .idle
    }

    // MARK: - Streams

    private func listenForEvents(token: String) async {
        // Lichess closes the stream now and then. A stream that stayed closed would silently stop
        // games from starting, so it is reopened for as long as this token is the current one.
        while !Task.isCancelled {
            do {
                for try await event in client.eventStream(token: token) {
                    guard !Task.isCancelled else { return }
                    handle(event, token: token)
                }
            } catch {
                // A dropped stream must not wipe the game that is on screen.
            }

            guard !Task.isCancelled else { return }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func handle(_ event: LichessEvent, token: String) {
        switch event {
        case .gameStart(let info):
            startGame(id: info.gameId, color: info.color, token: token)

        case .challengeCanceled(let challenge), .challengeDeclined(let challenge):
            guard pendingChallengeID == challenge.id else { return }
            pendingChallengeID = nil
            if case .waiting = state { state = .idle }

        case .gameFinish, .challenge, .unknown:
            break
        }
    }

    private func startGame(id: String, color: String?, token: String) {
        actionTask?.cancel()
        actionTask = nil
        pendingChallengeID = nil
        clearSelection()
        premoves = []

        // Lichess repeats the games in progress whenever the event stream reopens, so a game that
        // is already streaming is left alone instead of being closed and opened again.
        if streamingGameID == id { return }

        switch state {
        case .seeking, .waiting:
            break
        default:
            state = .starting
        }

        lastState = nil
        pliesBack = 0
        streamingGameID = id
        gameTask?.cancel()
        gameTask = Task { await listenToGame(id: id, color: color, token: token) }
    }

    private func listenToGame(id: String, color: String?, token: String) async {
        var failures = 0

        // A stream that fails to open, or drops, used to leave the lobby card spinning forever, so
        // it is retried until the game is over or it clearly will not open.
        while !Task.isCancelled {
            do {
                for try await event in client.gameStream(token: token, gameID: id) {
                    guard !Task.isCancelled else { return }
                    failures = 0

                    switch event {
                    case .full(let full):
                        // The gameStart event and the game list carry this account's color; the
                        // gameFull ids are the fallback when neither is known.
                        let game = LiveGame(
                            full: full,
                            myColor: Self.color(color) ?? inferColor(full)
                        )
                        lastState = full.state
                        clocksUpdatedAt = Date()
                        pliesBack = 0
                        state = game.isOver ? .finished(game) : .playing(game)
                        if game.isOver { premoves = [] } else { playQueuedPremove() }

                    case .state(let gameState):
                        guard var game = currentGame else { continue }
                        game.apply(state: gameState)
                        lastState = gameState
                        clocksUpdatedAt = Date()
                        // New information from Lichess brings the board back to the live position.
                        pliesBack = 0
                        refreshSelection(in: game)
                        state = game.isOver ? .finished(game) : .playing(game)
                        if game.isOver { premoves = [] } else { playQueuedPremove() }

                    case .chat, .opponentGone, .unknown:
                        break
                    }
                }
            } catch {
                // Reopened below.
            }

            guard !Task.isCancelled else { return }
            if case .finished = state { break }

            failures += 1
            if failures >= 5, currentGame?.id != id { break }
            try? await Task.sleep(for: .seconds(1))
        }

        guard !Task.isCancelled else { return }
        if streamingGameID == id { streamingGameID = nil }
        if currentGame?.id != id, case .starting = state {
            state = .failed("Lichess did not open the game.")
        }
    }

    // MARK: - Reviewing

    /// How many moves back from the live position the board shows. Zero is the live position.
    public private(set) var pliesBack = 0

    public var canStepBack: Bool {
        guard let game = currentGame else { return false }
        return pliesBack < game.moves.count
    }

    public var canStepForward: Bool { pliesBack > 0 }

    /// The board on screen, which is an earlier position while the game is being looked back at.
    public var displayBoard: Board? {
        guard let game = currentGame else { return nil }
        guard pliesBack > 0 else { return game.board }
        return game.board(afterMoves: game.moves.count - pliesBack)
    }

    /// The pieces each side has taken in the position on screen.
    public var displayCaptures: (white: [Piece.Kind], black: [Piece.Kind]) {
        guard let game = currentGame else { return ([], []) }
        let ply = pliesBack > 0 ? game.moves.count - pliesBack : nil
        return game.captures(upTo: ply)
    }

    /// The last move of the position on screen, so its squares stay highlighted while reviewing.
    public var displayLastMove: UCIMove? {
        guard let game = currentGame else { return nil }
        guard pliesBack > 0 else { return game.lastMove }
        let index = game.moves.count - pliesBack
        return index > 0 ? game.moves[index - 1] : nil
    }

    public func stepBack() {
        guard let game = currentGame, pliesBack < game.moves.count else { return }
        pliesBack += 1
        clearSelection()
    }

    public func stepForward() {
        guard pliesBack > 0 else { return }
        pliesBack -= 1
    }

    // MARK: - Moves

    private func attempt(from: Square, to: Square) {
        guard case .playing(let game) = state else { return }

        // A premove is judged on the position the queued ones leave behind.
        let base = game.isMyTurn ? game : game.projecting(premoves)

        guard base.requiresPromotion(from: from, to: to) else {
            submit(from: from, to: to, promotion: nil)
            return
        }

        // The default piece skips the picker, unless the player asked to choose every time.
        if let kind = defaultPromotion() {
            submit(from: from, to: to, promotion: kind)
        } else {
            pendingPromotion = PromotionChoice(from: from, to: to)
        }
    }

    private func submit(from: Square, to: Square, promotion: Piece.Kind?) {
        guard case .playing(var game) = state, let token else { return }

        // Before the turn, the relaxed premove rules apply; on the turn, the move must be legal.
        guard game.isMyTurn
            ? game.canMove(from: from, to: to)
            : game.projecting(premoves).canPremove(from: from, to: to)
        else {
            // Dropping a piece where it cannot go is the only illegal move the board allows.
            if game.isMyTurn { rejectedMoveCount += 1 }
            return
        }

        let move = UCIMove(from: from, to: to, promotion: promotion)

        // The opponent is still to move, so this is a premove and waits for the turn.
        guard game.isMyTurn else {
            queuePremove(move)
            return
        }

        guard game.playLocally(move) else { return }

        clearSelection()
        message = nil
        state = .playing(game)

        Task {
            do {
                try await client.move(token: token, gameID: game.id, uci: move.uci)
            } catch {
                // Put the position back to the last thing Lichess told us.
                guard case .playing(var restored) = state, restored.id == game.id else { return }
                if let lastState {
                    restored.apply(state: lastState)
                    state = .playing(restored)
                }
                message = "Lichess refused that move."
            }
        }
    }

    // MARK: - Premoves

    private func queuePremove(_ move: UCIMove) {
        premoves.append(move)
        premoveCount += 1
        clearSelection()
        message = nil
    }

    /// Plays the first premove once the opponent's move has made it this account's turn. One that
    /// is no longer legal, because the opponent captured the piece or blocked the square, takes
    /// the rest of the queue with it: they were chosen for a position that no longer exists.
    private func playQueuedPremove() {
        guard case .playing(let game) = state, game.isMyTurn, !premoves.isEmpty else { return }

        let move = premoves.removeFirst()

        let promoting = game.requiresPromotion(from: move.from, to: move.to)
        guard !promoting || move.promotion != nil,
              game.canMove(from: move.from, to: move.to)
        else {
            premoves = []
            clearSelection()
            return
        }

        submit(from: move.from, to: move.to, promotion: move.promotion)
    }

    private func perform(_ action: @escaping @Sendable (String, String) async throws -> Void) {
        guard let token, let game = currentGame else { return }

        Task {
            do {
                try await action(token, game.id)
            } catch {
                guard currentGame?.id == game.id else { return }
                message = error.localizedDescription
            }
        }
    }

    // MARK: - Housekeeping

    private var currentGame: LiveGame? {
        switch state {
        case .playing(let game), .finished(let game):
            game
        default:
            nil
        }
    }

    private func inferColor(_ full: LichessClient.GameFull) -> Piece.Color {
        guard let userID = userID?.lowercased() else { return .white }
        if full.white.id?.lowercased() == userID { return .white }
        if full.black.id?.lowercased() == userID { return .black }
        return .white
    }

    private static func color(_ name: String?) -> Piece.Color? {
        switch name {
        case "white": .white
        case "black": .black
        default: nil
        }
    }

    private func clearSelection() {
        selected = nil
        legalTargets = []
        pendingPromotion = nil
    }

    /// A piece picked before the opponent moved stays picked, so its destination can still be
    /// clicked. The targets are rebuilt because the opponent's move may have changed them, and a
    /// piece that is no longer there or can no longer move is dropped.
    private func refreshSelection(in game: LiveGame) {
        pendingPromotion = nil

        guard let selected else { return }
        let targets = game.isOver ? [] : game.legalMoves(from: selected)

        if targets.isEmpty {
            clearSelection()
        } else {
            legalTargets = targets
        }
    }

    private func stopEverything() {
        eventTask?.cancel()
        eventTask = nil
        actionTask?.cancel()
        actionTask = nil
        gameTask?.cancel()
        gameTask = nil
        streamingGameID = nil
        pendingChallengeID = nil
        lastState = nil
        message = nil
        pliesBack = 0
        clearSelection()
        premoves = []
        state = .idle
    }
}
