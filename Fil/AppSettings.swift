import ChessKit
import Foundation

enum SettingsKeys {
    static let popoverSize = "popoverSize"
    static let showCoordinates = "showCoordinates"
    static let boardTheme = "boardTheme"
    static let pieceSet = "pieceSet"
    static let autoNextPuzzle = "autoNextPuzzle"
    static let puzzleScope = "puzzleScope"
    static let puzzleRated = "puzzleRated"
    static let boardSounds = "boardSounds"
    static let soundStyle = "soundStyle"
    static let autoPromote = "autoPromote"
    static let promotionPiece = "promotionPiece"
    static let keepOpenWhenClickingOutside = "keepOpenWhenClickingOutside"
}

/// The pieces a pawn can be upgraded to, in the order the settings offer them.
enum PromotionPiece: String, CaseIterable, Identifiable {
    case queen
    case rook
    case bishop
    case knight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .queen: "Queen"
        case .rook: "Rook"
        case .bishop: "Bishop"
        case .knight: "Knight"
        }
    }

    var kind: Piece.Kind {
        switch self {
        case .queen: .queen
        case .rook: .rook
        case .bishop: .bishop
        case .knight: .knight
        }
    }
}

enum PopoverMetrics {
    /// The height of the tab bar pill. The round action buttons are the same size.
    static let tabBarHeight: CGFloat = 34
    /// The gap between the top row and the page under it.
    static let headerGap: CGFloat = 8
    /// The gap between the action buttons and the left, right and bottom edges.
    static let actionInset: CGFloat = 12
}

enum PopoverSize: String, CaseIterable, Identifiable {
    case compact
    case regular
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: "Compact"
        case .regular: "Regular"
        case .large: "Large"
        }
    }

    /// The popover width. The board fills it edge to edge, so the height follows from it.
    var width: CGFloat {
        switch self {
        case .compact: 340
        case .regular: 440
        case .large: 540
        }
    }

    /// The board, the details rows under it and the action row at the bottom.
    var height: CGFloat { width + 160 + PopoverMetrics.headerGap }
}
