import ChessKit
import Foundation
import Testing

@testable import FilCore

@Test func decodesTheDailyPuzzleResponse() throws {
    let puzzle = try dailyPuzzle()

    #expect(puzzle.id == "DNaRN")
    #expect(puzzle.rating == 1952)
    #expect(puzzle.solution.count == 5)
    #expect(puzzle.lastMove == "b2b6")
}

@Test func parsesUCIMoves() throws {
    let promotion = try #require(UCIMove(uci: "e7e8q"))
    #expect(promotion.from == .e7)
    #expect(promotion.to == .e8)
    #expect(promotion.promotion == .queen)
    #expect(promotion.uci == "e7e8q")

    #expect(UCIMove(uci: "e2e4")?.promotion == nil)
    #expect(UCIMove(uci: "e2e9") == nil)
    #expect(UCIMove(uci: "e2e") == nil)
    #expect(UCIMove(uci: "e2e4x") == nil)
}

@Test func rejectsAnUnreadablePuzzle() {
    let puzzle = Puzzle(id: "x", rating: 0, themes: [], fen: "not a fen", lastMove: nil, solution: ["e2e4"])
    #expect(PuzzleGame(puzzle: puzzle) == nil)
}

@Test func playsTheDailySolutionToTheEnd() throws {
    var game = try #require(PuzzleGame(puzzle: try dailyPuzzle()))

    #expect(game.playerColor == .black)
    #expect(game.legalMoves(from: .g2).contains(.g1))

    let first = game.submit(from: .g2, to: .g1)
    let firstReply = game.playOpponentReply()
    let second = game.submit(from: .d3, to: .d1)
    let secondReply = game.playOpponentReply()
    let third = game.submit(from: .d1, to: .h1)

    #expect(first == .accepted)
    #expect(firstReply)
    #expect(second == .accepted)
    #expect(secondReply)
    #expect(third == .accepted)
    #expect(game.isSolved)

    let afterTheEnd = game.playOpponentReply()
    #expect(afterTheEnd == false)
}

@Test func keepsThePositionWhenTheMoveIsNotTheSolution() throws {
    var game = try #require(PuzzleGame(puzzle: try dailyPuzzle()))
    let start = game.board.position.fen

    let wrong = game.submit(from: .d3, to: .d1)
    let illegal = game.submit(from: .d3, to: .d3)

    #expect(wrong == .wrongMove)
    #expect(illegal == .illegalMove)
    #expect(game.board.position.fen == start)
    #expect(game.solutionIndex == 0)
}

@Test func needsThePromotionPieceFromTheSolution() throws {
    var game = try #require(PuzzleGame(puzzle: promotionPuzzle))

    #expect(game.playerColor == .white)
    #expect(game.requiresPromotion(from: .a7, to: .a8))

    let underpromotion = game.submit(from: .a7, to: .a8, promotion: .rook)
    let promotion = game.submit(from: .a7, to: .a8, promotion: .queen)
    let reply = game.playOpponentReply()

    #expect(underpromotion == .wrongMove)
    #expect(promotion == .accepted)
    #expect(game.piece(at: .a8)?.kind == .queen)
    #expect(reply)
    #expect(game.isSolved)
}

@Test func exposesAndPlaysTheNextSolutionMove() throws {
    var game = try #require(PuzzleGame(puzzle: try dailyPuzzle()))

    #expect(game.nextSolutionMove == UCIMove(uci: "g2g1"))

    let first = game.playNextSolutionMove()
    let second = game.playNextSolutionMove()

    #expect(first)
    #expect(second)
    #expect(game.nextSolutionMove == UCIMove(uci: "d3d1"))
    #expect(game.solutionIndex == 2)
}
