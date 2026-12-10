import ChessKit
import Foundation
import Testing

@testable import FilCore

@MainActor
private func makeSession(
    puzzleProvider: @escaping @Sendable (String?) throws -> Puzzle = { _ in try dailyPuzzle() },
    nextProvider: @escaping @Sendable (String?) throws -> Puzzle = { _ in promotionPuzzle }
) -> PuzzleSession {
    PuzzleSession(
        puzzleProvider: { token in try puzzleProvider(token) },
        nextProvider: { token in try nextProvider(token) }
    )
}

@MainActor
@Test func selectsAPieceAndShowsWhereItCanGo() async throws {
    let session = makeSession()
    await session.load()

    #expect(session.phase == .playing)
    #expect(session.game?.playerColor == .black)

    session.tap(.g2)

    #expect(session.selected == .g2)
    #expect(session.legalTargets.contains(.g1))
}

@MainActor
@Test func tappingTheSelectedPieceAgainHidesItsMoves() async throws {
    let session = makeSession()
    await session.load()

    session.tap(.g2)
    #expect(session.selected == .g2)

    session.tap(.g2)

    #expect(session.selected == nil)
    #expect(session.legalTargets.isEmpty)
}

@MainActor
@Test func ignoresAPieceThatIsNotTheSolversToMove() async throws {
    let session = makeSession()
    await session.load()

    session.tap(.f1)

    #expect(session.selected == nil)
    #expect(session.legalTargets.isEmpty)
}

@MainActor
@Test func playsTheSolutionThroughThePopoverFlow() async throws {
    let session = makeSession()
    await session.load()

    session.tap(.g2)
    session.tap(.g1)
    #expect(session.isAwaitingReply)
    try await Task.sleep(for: replyWait)

    #expect(session.game?.solutionIndex == 2)
    #expect(session.isAwaitingReply == false)

    session.tap(.d3)
    session.tap(.d1)
    try await Task.sleep(for: replyWait)

    session.tap(.d1)
    session.tap(.h1)

    #expect(session.phase == .solved)
    #expect(session.game?.isSolved == true)
}

@MainActor
@Test func reportsAMoveThatIsNotTheSolution() async throws {
    let session = makeSession()
    await session.load()

    session.tap(.d3)
    session.tap(.d1)

    #expect(session.message == "Not the solution.")
    #expect(session.selected == nil)
    #expect(session.game?.solutionIndex == 0)
}

@MainActor
@Test func asksForAPromotionPiece() async throws {
    let session = makeSession(puzzleProvider: { _ in promotionPuzzle })
    await session.load()

    session.tap(.a7)
    session.tap(.a8)

    #expect(session.pendingPromotion?.from == .a7)
    #expect(session.pendingPromotion?.to == .a8)

    session.choosePromotion(.queen)
    #expect(session.pendingPromotion == nil)

    try await Task.sleep(for: replyWait)
    #expect(session.phase == .solved)
}

@MainActor
@Test func stepsBackAndForwardThroughTheMoves() async throws {
    let session = makeSession()
    await session.load()

    #expect(session.canStepBack == false)
    #expect(session.canStepForward == false)

    session.tap(.g2)
    session.tap(.g1)
    try await Task.sleep(for: replyWait)
    #expect(session.game?.solutionIndex == 2)
    #expect(session.moveCount == 2)

    session.stepBack()
    #expect(session.game?.solutionIndex == 1)
    #expect(session.moveNumber == 1)
    #expect(session.isReviewing)

    session.stepBack()
    #expect(session.game?.solutionIndex == 0)
    #expect(session.canStepBack == false)

    // A move played while reviewing would not follow the line, so the board ignores taps.
    session.tap(.g2)
    #expect(session.selected == nil)

    session.stepForward()
    session.stepForward()
    #expect(session.game?.solutionIndex == 2)
    #expect(session.isReviewing == false)
    #expect(session.canStepForward == false)
}

@MainActor
@Test func keepsTheLivePositionWhenSteppingForwardFromTheStart() async throws {
    let session = makeSession()
    await session.load()

    session.tap(.g2)
    session.tap(.g1)
    try await Task.sleep(for: replyWait)

    session.stepBack()
    session.stepBack()
    session.stepForward()
    session.stepForward()

    // Back on the live position the solver can carry on.
    session.tap(.d3)
    session.tap(.d1)
    #expect(session.isAwaitingReply)
}

@MainActor
@Test func refusesARequestWithoutThePuzzleScope() async throws {
    let session = PuzzleSession(puzzleProvider: { _ in throw LichessClient.Failure.unexpectedStatus(403) })

    await session.load()

    guard case .failed(let reason) = session.phase else {
        Issue.record("Expected the failed phase, got \(session.phase)")
        return
    }
    #expect(reason.contains("puzzle:read"))
}

@MainActor
@Test func reportsAFailedLoad() async throws {
    struct Offline: Error {}
    let session = PuzzleSession(puzzleProvider: { _ in throw Offline() })

    await session.load()

    if case .failed(let reason) = session.phase {
        #expect(!reason.isEmpty)
    } else {
        Issue.record("Expected the failed phase, got \(session.phase)")
    }
}

@MainActor
@Test func playsAMoveThatCameFromADrag() async throws {
    let session = makeSession()
    await session.load()

    session.move(from: .g2, to: .g1)
    #expect(session.isAwaitingReply)

    try await Task.sleep(for: replyWait)
    #expect(session.game?.solutionIndex == 2)
    #expect(session.isAwaitingReply == false)
}

@MainActor
@Test func rejectsADraggedMoveThatIsNotTheSolution() async throws {
    let session = makeSession()
    await session.load()

    session.move(from: .d3, to: .d1)

    #expect(session.message == "Not the solution.")
    #expect(session.game?.solutionIndex == 0)
}

@MainActor
@Test func leavesThePositionAloneForADraggedMoveOfTheOtherColor() async throws {
    let session = makeSession()
    await session.load()

    session.move(from: .f1, to: .e1)

    #expect(session.game?.solutionIndex == 0)
    #expect(session.isAwaitingReply == false)
}

// MARK: - Staying loaded, hints and the solution

@MainActor
@Test func openingThePopoverAgainKeepsThePuzzle() async throws {
    let session = makeSession()
    await session.load()

    session.tap(.g2)
    session.tap(.g1)
    try await Task.sleep(for: replyWait)

    await session.loadIfNeeded()

    #expect(session.game?.solutionIndex == 2)
    #expect(session.phase == .playing)
}

@MainActor
@Test func hintPointsAtThePieceThatHasToMove() async throws {
    let session = makeSession()
    await session.load()

    session.revealHint()
    #expect(session.hintSquare == .g2)

    session.tap(.g2)
    session.tap(.g1)
    #expect(session.hintSquare == nil)
}

@MainActor
@Test func solutionPlaysTheRestOfTheLine() async throws {
    let session = makeSession()
    await session.load()

    session.showSolution()
    #expect(session.isRevealingSolution)

    // Five moves at 350 ms each.
    try await Task.sleep(for: .milliseconds(2600))

    #expect(session.phase == .solved)
    #expect(session.isRevealingSolution == false)
    #expect(session.revealedSolution)
}

@MainActor
@Test func aMoveThatIsNotTheSolutionStillSounds() async throws {
    let session = makeSession()
    await session.load()

    session.move(from: .d3, to: .d1)

    #expect(session.message == "Not the solution.")
    #expect(session.wrongMoveCount == 1)
    // The rook check is not played, but its sound is.
    #expect(session.wrongMoveSound == .check)
}

@MainActor
@Test func loadingTheNextPuzzleKeepsTheCurrentOneOnScreen() async throws {
    let session = PuzzleSession(
        puzzleProvider: { _ in try dailyPuzzle() },
        nextProvider: { _ in
            try await Task.sleep(for: .milliseconds(200))
            return promotionPuzzle
        }
    )
    await session.load()
    #expect(session.game?.puzzle.id == "DNaRN")

    let next = Task { await session.loadNext() }
    try await Task.sleep(for: .milliseconds(50))

    #expect(session.isLoading)
    #expect(session.phase == .playing)
    #expect(session.game?.puzzle.id == "DNaRN")

    await next.value

    #expect(session.isLoading == false)
    #expect(session.game?.puzzle.id == "promotion")
}

@MainActor
@Test func nextReplacesThePuzzle() async throws {
    let session = makeSession()
    await session.load()
    #expect(session.game?.puzzle.id == "DNaRN")

    await session.loadNext()

    #expect(session.phase == .playing)
    #expect(session.game?.puzzle.id == "promotion")
}

@MainActor
@Test func aPrefetchedNextPuzzleShowsUpWithoutWaitingForTheProvider() async throws {
    let session = PuzzleSession(
        puzzleProvider: { _ in try dailyPuzzle() },
        nextProvider: { _ in
            try await Task.sleep(for: .milliseconds(400))
            return promotionPuzzle
        }
    )
    await session.load()

    // The next puzzle is fetched while the current one is on the board.
    try await Task.sleep(for: .milliseconds(1200))

    let start = ContinuousClock.now
    await session.loadNext()
    let elapsed = ContinuousClock.now - start

    #expect(elapsed < .milliseconds(150))
    #expect(session.game?.puzzle.id == "promotion")
}

@MainActor
@Test func nextPassesTheAccountTokenToTheProvider() async throws {
    let store = InMemoryTokenStore()
    let session = PuzzleSession(
        puzzleProvider: { _ in try dailyPuzzle() },
        nextProvider: { token in
            try? store.write(token ?? "none")
            return promotionPuzzle
        }
    )

    await session.loadNext(token: "lip_token")

    #expect(store.current == "lip_token")
}

@MainActor
@Test func loadPassesTheAccountTokenToTheProvider() async throws {
    let store = InMemoryTokenStore()
    let session = PuzzleSession(
        puzzleProvider: { token in
            try? store.write(token ?? "none")
            return promotionPuzzle
        },
        nextProvider: { _ in promotionPuzzle }
    )

    await session.load(token: "lip_token")

    #expect(store.current == "lip_token")
}

@Test func theDailyPuzzleIsShownUntilItIsSolved() async throws {
    let daily = try dailyPuzzle()

    let unsolved = try await PuzzleSession.chooseFirstPuzzle(
        daily: daily,
        solvedID: nil,
        fresh: { promotionPuzzle }
    )
    #expect(unsolved.id == "DNaRN")

    let solved = try await PuzzleSession.chooseFirstPuzzle(
        daily: daily,
        solvedID: "DNaRN",
        fresh: { promotionPuzzle }
    )
    #expect(solved.id == "promotion")
}

@Test func aMissingDailyPuzzleFallsBackToAFreshOne() async throws {
    let puzzle = try await PuzzleSession.chooseFirstPuzzle(
        daily: nil,
        solvedID: nil,
        fresh: { promotionPuzzle }
    )
    #expect(puzzle.id == "promotion")
}
