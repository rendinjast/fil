import ChessKit

extension Board {
    /// Plays a UCI move, completing a promotion when the move carries one.
    @discardableResult
    public mutating func apply(_ move: UCIMove) -> Bool {
        guard self.move(pieceAt: move.from, to: move.to) != nil else { return false }

        if case .promotion(let pending) = state, let kind = move.promotion {
            completePromotion(of: pending, to: kind)
        }

        return true
    }

    /// The board as it would look with queued premoves played, without chess legality: each
    /// premoved piece is lifted to its target, taking whatever stands there, and a pawn that
    /// reaches the last rank becomes the piece it was premoved to. A premove is judged for real
    /// when its turn comes, so the projection only has to be plausible enough to pick the next
    /// premove from — a blocked path or an occupied target must not cut the queue short.
    public func applyingPremoves(_ premoves: [UCIMove]) -> Board {
        var squares: [Square: Piece] = [:]
        for piece in position.pieces {
            squares[piece.square] = piece
        }

        for move in premoves {
            guard var piece = squares[move.from] else { break }
            squares[move.from] = nil
            if let promotion = move.promotion, piece.kind == .pawn {
                piece.kind = promotion
            }
            squares[move.to] = piece
        }

        var fields = position.fen.split(separator: " ", omittingEmptySubsequences: false)
        guard !fields.isEmpty, let projected = Position(fen: Self.placement(squares: squares) + " " + fields.dropFirst().joined(separator: " ")) else {
            return self
        }
        return Board(position: projected)
    }

    /// The piece placement field of a FEN, from a square-to-piece map.
    private static func placement(squares: [Square: Piece]) -> String {
        var ranks: [String] = []
        for rank in (1...8).reversed() {
            var line = ""
            var empty = 0
            for file in 1...8 {
                let square = Square("\(Square.File(file).rawValue)\(rank)")
                if let piece = squares[square] {
                    if empty > 0 {
                        line += "\(empty)"
                        empty = 0
                    }
                    let letter = piece.kind == .pawn
                        ? (piece.color == .white ? "P" : "p")
                        : (piece.color == .white ? piece.kind.notation : piece.kind.notation.lowercased())
                    line += letter
                } else {
                    empty += 1
                }
            }
            if empty > 0 { line += "\(empty)" }
            ranks.append(line)
        }
        return ranks.joined(separator: "/")
    }
}
