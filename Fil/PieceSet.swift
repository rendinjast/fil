import ChessKit
import Foundation

/// A look for the pieces. The image art lives in the asset catalog under `Pieces`,
/// named `<assetPrefix><Color><Kind>`, for example `pieceChessnutWhiteKing`.
///
/// Art licenses: `lichess` is cburnett (Colin M.L. Burnett, GPLv2+), the default set on lichess.org;
/// `chesscom` is staunty (sadsnake1, CC BY-NC-SA 4.0), the usual chess.com-style look. Neither is
/// free for commercial redistribution.
enum PieceSet: String, CaseIterable, Identifiable {
    case rhosgfx
    case chessnut
    case fantasy
    case lichess
    case chesscom

    var id: String { rawValue }

    static let defaultSet = PieceSet.chesscom

    var title: String {
        switch self {
        case .rhosgfx: "RhosGFX"
        case .chessnut: "Chessnut"
        case .fantasy: "Fantasy"
        case .lichess: "Lichess"
        case .chesscom: "Default"
        }
    }

    var assetPrefix: String {
        switch self {
        case .rhosgfx: "pieceRhosgfx"
        case .chessnut: "pieceChessnut"
        case .fantasy: "pieceFantasy"
        case .lichess: "pieceLichess"
        case .chesscom: "pieceChesscom"
        }
    }
}

extension Piece {
    func assetName(in set: PieceSet) -> String {
        let color = self.color == .white ? "White" : "Black"
        let kind: String = switch self.kind {
        case .pawn: "Pawn"
        case .knight: "Knight"
        case .bishop: "Bishop"
        case .rook: "Rook"
        case .queen: "Queen"
        case .king: "King"
        }
        return set.assetPrefix + color + kind
    }
}
