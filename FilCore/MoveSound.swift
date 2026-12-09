import ChessKit

/// How a move sounds, so the app can pick a matching effect for it.
public enum MoveSound: Sendable, Equatable {
    case move
    /// A quiet move by the other side, which Chess.com sounds differently.
    case opponentMove
    case capture
    case castle
    case promote
    case check
    case checkmate
}

extension MoveSound {
    /// The sound for a move, given whether the player made it. Only quiet moves differ by side.
    public func madeByPlayer(_ isPlayer: Bool) -> MoveSound {
        self == .move && !isPlayer ? .opponentMove : self
    }
}

extension MoveSound {
    /// The sound `move` makes, judged from `board` before the move is played.
    static func of(_ move: UCIMove, on board: Board) -> MoveSound {
        let piece = board.position.piece(at: move.from)
        let captures = board.position.piece(at: move.to) != nil
            || (piece?.kind == .pawn && move.from.file != move.to.file)

        var after = board
        guard after.apply(move) else { return captures ? .capture : .move }

        switch after.state {
        case .checkmate: return .checkmate
        case .check: return .check
        default: break
        }

        if move.promotion != nil { return .promote }
        if piece?.kind == .king, abs(move.from.file.number - move.to.file.number) == 2 {
            return .castle
        }
        return captures ? .capture : .move
    }
}
