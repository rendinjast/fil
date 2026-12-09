import ChessKit
import Foundation

/// A move in UCI format, for example `e2e4` or `e7e8q`.
public struct UCIMove: Equatable, Sendable {
    public let from: Square
    public let to: Square
    public let promotion: Piece.Kind?

    public init(from: Square, to: Square, promotion: Piece.Kind? = nil) {
        self.from = from
        self.to = to
        self.promotion = promotion
    }

    /// Fails unless the string is a well formed move between two real squares.
    public init?(uci: String) {
        let characters = Array(uci)
        guard characters.count == 4 || characters.count == 5,
              let from = Self.square(named: String(characters[0...1])),
              let to = Self.square(named: String(characters[2...3]))
        else {
            return nil
        }

        var promotion: Piece.Kind?
        if characters.count == 5 {
            guard let kind = Self.promotionKind(for: characters[4]) else { return nil }
            promotion = kind
        }

        self.init(from: from, to: to, promotion: promotion)
    }

    public var uci: String {
        from.notation + to.notation + (promotion.map { Self.promotionCharacter(for: $0) } ?? "")
    }

    private static func square(named notation: String) -> Square? {
        Square.allCases.first { $0.notation == notation }
    }

    private static func promotionKind(for character: Character) -> Piece.Kind? {
        switch character {
        case "q": .queen
        case "r": .rook
        case "b": .bishop
        case "n": .knight
        default: nil
        }
    }

    private static func promotionCharacter(for kind: Piece.Kind) -> String {
        switch kind {
        case .queen: "q"
        case .rook: "r"
        case .bishop: "b"
        case .knight: "n"
        case .pawn, .king: ""
        }
    }
}
