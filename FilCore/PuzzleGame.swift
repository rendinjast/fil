import ChessKit
import Foundation

/// One attempt at a puzzle. Holds the board and walks the solution line.
public struct PuzzleGame: Sendable {
    public enum Submission: Equatable, Sendable {
        case accepted
        case wrongMove
        case illegalMove
    }

    public let puzzle: Puzzle
    public private(set) var board: Board
    public private(set) var solutionIndex = 0
    public private(set) var lastMove: UCIMove?
    public private(set) var lastMoveSound: MoveSound?
    /// `true` when `lastMove` was played by the solver.
    public private(set) var lastMoveWasMine: Bool?
    public let playerColor: Piece.Color

    /// Fails when the FEN is unreadable or the solution is empty.
    public init?(puzzle: Puzzle) {
        guard let position = Position(fen: puzzle.fen), !puzzle.solution.isEmpty else { return nil }
        self.puzzle = puzzle
        self.board = Board(position: position)
        self.playerColor = position.sideToMove
        self.lastMove = puzzle.lastMove.flatMap(UCIMove.init(uci:))
    }

    public var isSolved: Bool { solutionIndex >= puzzle.solution.count }

    /// The next move of the solution line, whoever it belongs to.
    public var nextSolutionMove: UCIMove? {
        guard !isSolved else { return nil }
        return UCIMove(uci: puzzle.solution[solutionIndex])
    }

    /// Plays the next move of the solution line, whoever it belongs to.
    @discardableResult
    public mutating func playNextSolutionMove() -> Bool {
        guard !isSolved, let move = nextSolutionMove, apply(move) else { return false }
        solutionIndex += 1
        return true
    }

    public func piece(at square: Square) -> Piece? {
        board.position.piece(at: square)
    }

    /// The squares the solver's piece on `square` may legally move to.
    public func legalMoves(from square: Square) -> [Square] {
        guard let piece = piece(at: square), piece.color == playerColor else { return [] }
        return board.legalMoves(forPieceAt: square)
    }

    /// True when the move lands a pawn on the far rank, so a piece must be picked.
    public func requiresPromotion(from: Square, to: Square) -> Bool {
        guard let piece = piece(at: from), piece.kind == .pawn else { return false }
        return to.rank.value == (piece.color == .white ? 8 : 1)
    }

    /// Plays the solver's move. Nothing changes unless it is the next move of the solution.
    @discardableResult
    public mutating func submit(from: Square, to: Square, promotion: Piece.Kind? = nil) -> Submission {
        guard !isSolved, let expected = UCIMove(uci: puzzle.solution[solutionIndex]) else {
            return .illegalMove
        }

        guard expected.from == from, expected.to == to, expected.promotion == promotion else {
            return board.canMove(pieceAt: from, to: to) ? .wrongMove : .illegalMove
        }

        guard apply(expected) else { return .illegalMove }
        solutionIndex += 1
        return .accepted
    }

    /// Plays the opponent's next move from the solution, if the line has one left.
    @discardableResult
    public mutating func playOpponentReply() -> Bool {
        guard !isSolved, let reply = UCIMove(uci: puzzle.solution[solutionIndex]), apply(reply) else {
            return false
        }
        solutionIndex += 1
        return true
    }

    @discardableResult
    private mutating func apply(_ move: UCIMove) -> Bool {
        let sound = MoveSound.of(move, on: board)
        let wasMine = board.position.piece(at: move.from)?.color == playerColor
        guard board.apply(move) else { return false }
        lastMove = move
        lastMoveSound = sound
        lastMoveWasMine = wasMine
        return true
    }
}
