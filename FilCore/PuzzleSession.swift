import ChessKit
import Foundation
import Observation

/// Drives one puzzle in the popover: loading, piece selection, the opponent's replies, hints and the solution.
@MainActor
@Observable
public final class PuzzleSession {
    public enum Phase: Equatable {
        case loading
        case playing
        case solved
        case failed(String)
    }

    public struct PromotionChoice: Equatable {
        public let from: Square
        public let to: Square
    }

    public private(set) var phase: Phase = .loading
    public private(set) var game: PuzzleGame?
    /// True while a puzzle is being fetched. The board on screen stays put meanwhile.
    public private(set) var isLoading = false
    /// The last move that was legal but not the solution, so its sound can still be heard.
    public private(set) var wrongMoveSound: MoveSound?
    /// Counts wrong moves, so the view knows when `wrongMoveSound` is new.
    public private(set) var wrongMoveCount = 0
    public private(set) var selected: Square?
    public private(set) var legalTargets: [Square] = []
    public private(set) var pendingPromotion: PromotionChoice?
    public private(set) var message: String?
    public private(set) var isAwaitingReply = false
    public private(set) var hintSquare: Square?
    public private(set) var isRevealingSolution = false
    public private(set) var isRated = false
    public private(set) var resultMessage: String?

    private let puzzleProvider: @Sendable (String?) async throws -> Puzzle
    private let nextProvider: @Sendable (String?) async throws -> Puzzle
    private let scopedPuzzleProvider: (@Sendable (String?, PuzzleScope) async throws -> Puzzle)?
    private let scopedNextProvider: (@Sendable (String?, PuzzleScope) async throws -> Puzzle)?
    private let resultSubmitter: @Sendable (String, String, Bool, Bool, PuzzleScope) async throws -> Void
    private var replyTask: Task<Void, Never>?
    private var solutionTask: Task<Void, Never>?
    /// Fetches the next puzzle while the current one is on the board, so moving on is instant.
    private var prefetchTask: Task<Void, Never>?
    private var prefetchedPuzzle: Puzzle?
    private var prefetchedScope: PuzzleScope?
    private var prefetchedToken: String?
    private var currentToken: String?
    private var currentScope: PuzzleScope = .mix
    private var resultSubmitted = false
    private var madeMistake = false
    /// True once the solution was shown, so the view keeps the puzzle for review instead of advancing.
    public private(set) var revealedSolution = false
    /// Every position of this attempt, from the start of the puzzle to the latest move.
    private var history: [PuzzleGame] = []
    /// The position on screen. The last one is the live position.
    private var historyIndex = 0

    public init(
        puzzleProvider: @escaping @Sendable (String?) async throws -> Puzzle = PuzzleSession.firstPuzzle,
        nextProvider: @escaping @Sendable (String?) async throws -> Puzzle = PuzzleSession.freshPuzzle,
        scopedPuzzleProvider: (@Sendable (String?, PuzzleScope) async throws -> Puzzle)? = nil,
        scopedNextProvider: (@Sendable (String?, PuzzleScope) async throws -> Puzzle)? = nil,
        resultSubmitter: @escaping @Sendable (String, String, Bool, Bool, PuzzleScope) async throws -> Void = { token, puzzleID, won, rated, scope in
            try await LichessClient().submitPuzzleResult(
                token: token,
                puzzleID: puzzleID,
                won: won,
                rated: rated,
                angle: scope
            )
        }
    ) {
        self.puzzleProvider = puzzleProvider
        self.nextProvider = nextProvider
        self.scopedPuzzleProvider = scopedPuzzleProvider
        self.scopedNextProvider = scopedNextProvider
        self.resultSubmitter = resultSubmitter
    }

    /// The daily puzzle, unless this app already solved it; then a fresh one.
    public nonisolated static func firstPuzzle(token: String?) async throws -> Puzzle {
        try await firstPuzzle(token: token, scope: .mix)
    }

    public nonisolated static func firstPuzzle(token: String?, scope: PuzzleScope) async throws -> Puzzle {
        guard scope == .mix else { return try await freshPuzzle(token: token, scope: scope) }
        let daily = try? await LichessClient().dailyPuzzle()
        return try await chooseFirstPuzzle(
            daily: daily,
            solvedID: PuzzleHistory.solvedID,
            fresh: { try await freshPuzzle(token: token) }
        )
    }

    /// The daily puzzle until it has been solved, otherwise a fresh puzzle.
    nonisolated static func chooseFirstPuzzle(
        daily: Puzzle?,
        solvedID: String?,
        fresh: () async throws -> Puzzle
    ) async throws -> Puzzle {
        if let daily, daily.id != solvedID { return daily }
        return try await fresh()
    }

    /// A fresh puzzle, picked for the account's puzzle rating when there is a token.
    public nonisolated static func freshPuzzle(token: String?) async throws -> Puzzle {
        try await freshPuzzle(token: token, scope: .mix)
    }

    public nonisolated static func freshPuzzle(token: String?, scope: PuzzleScope) async throws -> Puzzle {
        let client = LichessClient()
        guard let id = try await client.puzzleBatch(token: token, angle: scope).first else {
            throw LichessClient.Failure.rejected("Lichess did not send a puzzle.")
        }
        return try await client.puzzle(id: id)
    }

    /// Loads the first puzzle. Opening the popover again must not throw the current one away.
    public func loadIfNeeded(token: String? = nil, scope: PuzzleScope = .mix) async {
        guard phase == .loading, !isLoading else { return }
        await load(token: token, scope: scope)
    }

    /// Loads a puzzle from Lichess.
    public func load(token: String? = nil, scope: PuzzleScope = .mix) async {
        currentToken = token
        currentScope = scope
        if let scopedPuzzleProvider {
            await start { try await scopedPuzzleProvider(token, scope) }
            return
        }
        let provider = puzzleProvider
        await start { try await provider(token) }
    }

    /// Loads a fresh puzzle. With a token the puzzle is picked for the account's puzzle rating.
    public func loadNext(token: String? = nil, scope: PuzzleScope = .mix) async {
        currentToken = token
        currentScope = scope
        await start { try await self.fetchNext(token: token, scope: scope) }
    }

    /// The next puzzle: a prefetched one when the scope and token still match, otherwise a fresh fetch.
    private func fetchNext(token: String?, scope: PuzzleScope) async throws -> Puzzle {
        if let prefetched = takePrefetch(token: token, scope: scope) { return prefetched }
        return try await fetchFreshNext(token: token, scope: scope)
    }

    private func fetchFreshNext(token: String?, scope: PuzzleScope) async throws -> Puzzle {
        if let scopedNextProvider {
            return try await scopedNextProvider(token, scope)
        }
        return try await nextProvider(token)
    }

    private func takePrefetch(token: String?, scope: PuzzleScope) -> Puzzle? {
        guard prefetchedScope == scope, prefetchedToken == token, let puzzle = prefetchedPuzzle else {
            clearPrefetch()
            return nil
        }
        clearPrefetch()
        return puzzle
    }

    private func clearPrefetch() {
        prefetchedPuzzle = nil
        prefetchedScope = nil
        prefetchedToken = nil
    }

    /// Starts fetching the next puzzle in the background, for the next `loadNext`.
    private func schedulePrefetch() {
        prefetchTask?.cancel()
        clearPrefetch()
        let token = currentToken
        let scope = currentScope
        prefetchTask = Task { [weak self] in
            guard let self, let puzzle = try? await self.fetchFreshNext(token: token, scope: scope) else { return }
            guard !Task.isCancelled else { return }
            self.prefetchedPuzzle = puzzle
            self.prefetchedScope = scope
            self.prefetchedToken = token
        }
    }

    public func setRated(_ isRated: Bool) {
        self.isRated = isRated
    }

    // MARK: - Stepping through the moves

    public var canStepBack: Bool { historyIndex > 0 }
    public var canStepForward: Bool { historyIndex < history.count - 1 }
    /// True while an earlier position is on screen, so no moves can be played.
    public var isReviewing: Bool { canStepForward }
    public var moveNumber: Int { historyIndex }
    public var moveCount: Int { max(0, history.count - 1) }

    public func stepBack() {
        guard canStepBack, !isLoading, !isAwaitingReply, !isRevealingSolution else { return }
        historyIndex -= 1
        show(history[historyIndex])
    }

    public func stepForward() {
        guard canStepForward, !isLoading, !isAwaitingReply, !isRevealingSolution else { return }
        historyIndex += 1
        show(history[historyIndex])
    }

    public func tap(_ square: Square) {
        guard phase == .playing, !isLoading, !isReviewing, !isAwaitingReply, !isRevealingSolution,
              pendingPromotion == nil, let game
        else { return }

        if let selected, legalTargets.contains(square) {
            attempt(from: selected, to: square)
            return
        }

        if selected == square {
            selected = nil
            legalTargets = []
            return
        }

        let moves = game.legalMoves(from: square)
        selected = moves.isEmpty ? nil : square
        legalTargets = moves
    }

    public func choosePromotion(_ kind: Piece.Kind) {
        guard let choice = pendingPromotion else { return }
        pendingPromotion = nil
        submit(from: choice.from, to: choice.to, promotion: kind)
    }

    /// Plays a move that came from a drag, without going through selection.
    public func move(from: Square, to: Square) {
        guard phase == .playing, !isLoading, !isReviewing, !isAwaitingReply, !isRevealingSolution,
              pendingPromotion == nil
        else { return }
        attempt(from: from, to: to)
    }

    /// Points at the piece that has to move next.
    public func revealHint() {
        guard phase == .playing, !isLoading, !isReviewing, !isAwaitingReply, !isRevealingSolution,
              let move = game?.nextSolutionMove
        else { return }

        hintSquare = move.from
    }

    /// Plays out the rest of the solution.
    public func showSolution() {
        guard phase == .playing, !isLoading, !isReviewing, !isRevealingSolution else { return }

        cancelTasks()
        selected = nil
        legalTargets = []
        pendingPromotion = nil
        hintSquare = nil
        message = nil
        isAwaitingReply = false
        isRevealingSolution = true
        revealedSolution = true
        let puzzleID = game?.puzzle.id
        solutionTask = Task { await revealSolution(for: puzzleID) }
    }

    // MARK: - Loading

    private func start(_ fetch: @Sendable () async throws -> Puzzle) async {
        guard !isLoading else { return }

        if phase == .playing, let game {
            recordResult(for: game, won: false)
        }

        cancelTasks()
        prefetchTask?.cancel()
        prefetchTask = nil
        resetBoardState()
        isLoading = true
        defer { isLoading = false }

        // Only the very first load replaces the page with a spinner. A puzzle that is already
        // on screen stays there until its replacement arrives.
        if game == nil { phase = .loading }

        do {
            let puzzle = try await fetch()
            guard !Task.isCancelled else { return }
            guard let game = PuzzleGame(puzzle: puzzle) else {
                phase = .failed("This puzzle could not be set up.")
                return
            }
            self.game = game
            history = [game]
            historyIndex = 0
            resultSubmitted = false
            madeMistake = false
            revealedSolution = false
            resultMessage = nil
            phase = .playing
            schedulePrefetch()
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failed(Self.reason(for: error))
        }
    }

    private static func reason(for error: Error) -> String {
        if let failure = error as? LichessClient.Failure,
           case .unexpectedStatus(let code) = failure, code == 401 || code == 403 {
            return "Lichess refused the request (HTTP \(code)). Reconnect your account in Settings so the token has the puzzle:read scope."
        }
        return error.localizedDescription
    }

    // MARK: - Moves

    private func attempt(from: Square, to: Square) {
        guard let game else { return }

        if game.requiresPromotion(from: from, to: to) {
            pendingPromotion = PromotionChoice(from: from, to: to)
        } else {
            submit(from: from, to: to, promotion: nil)
        }
    }

    private func submit(from: Square, to: Square, promotion: Piece.Kind?) {
        guard var game else { return }
        selected = nil
        legalTargets = []

        let attemptedSound = MoveSound.of(
            UCIMove(from: from, to: to, promotion: promotion),
            on: game.board
        )

        switch game.submit(from: from, to: to, promotion: promotion) {
        case .illegalMove:
            message = nil
        case .wrongMove:
            message = "Not the solution."
            madeMistake = true
            // The piece stays where it was, but the move is still heard.
            wrongMoveSound = attemptedSound
            wrongMoveCount += 1
        case .accepted:
            message = nil
            hintSquare = nil
            self.game = game
            record(game)
            if game.isSolved {
                markSolved(game)
            } else {
                scheduleOpponentReply()
            }
        }
    }

    private func scheduleOpponentReply() {
        isAwaitingReply = true
        replyTask?.cancel()
        replyTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.playOpponentReply()
        }
    }

    private func playOpponentReply() {
        guard var game else { return }
        game.playOpponentReply()
        self.game = game
        record(game)
        isAwaitingReply = false
        markSolved(game)
    }

    private func revealSolution(for puzzleID: String?) async {
        while !Task.isCancelled {
            guard let puzzleID, var game, game.puzzle.id == puzzleID,
                  !game.isSolved, game.playNextSolutionMove()
            else { break }
            self.game = game
            record(game)
            try? await Task.sleep(for: .milliseconds(350))
        }

        guard game?.puzzle.id == puzzleID else { return }
        isRevealingSolution = false
        markSolved(game)
    }

    // MARK: - Housekeeping

    /// Also remembers the puzzle, so the daily one is not served a second time.
    private func markSolved(_ game: PuzzleGame?) {
        guard let game, game.isSolved else { return }
        phase = .solved
        PuzzleHistory.recordSolved(game.puzzle.id)
        recordResult(for: game, won: !madeMistake && !revealedSolution)
    }

    private func recordResult(for game: PuzzleGame, won: Bool) {
        guard !resultSubmitted, let token = currentToken else { return }
        resultSubmitted = true
        let puzzleID = game.puzzle.id
        let rated = isRated
        let scope = currentScope
        Task {
            do {
                try await resultSubmitter(token, puzzleID, won, rated, scope)
            } catch {
                guard self.game?.puzzle.id == puzzleID else { return }
                if let failure = error as? LichessClient.Failure,
                   case .unexpectedStatus(let code) = failure, code == 401 || code == 403 {
                    resultMessage = "Could not record this result. Reconnect Lichess and allow puzzle write access."
                } else {
                    resultMessage = "Could not record this result: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Adds a position to the end of the line. Moves cannot be played while reviewing, so it always
    /// follows the latest one.
    private func record(_ game: PuzzleGame) {
        history.append(game)
        historyIndex = history.count - 1
    }

    private func show(_ game: PuzzleGame) {
        self.game = game
        selected = nil
        legalTargets = []
        pendingPromotion = nil
        hintSquare = nil
        message = nil
    }

    private func cancelTasks() {
        replyTask?.cancel()
        replyTask = nil
        solutionTask?.cancel()
        solutionTask = nil
    }

    private func resetBoardState() {
        selected = nil
        legalTargets = []
        pendingPromotion = nil
        message = nil
        hintSquare = nil
        isAwaitingReply = false
        isRevealingSolution = false
    }
}
