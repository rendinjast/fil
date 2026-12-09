import Foundation

/// A Lichess puzzle: the position to solve and the line that solves it.
public struct Puzzle: Decodable, Equatable, Sendable {
    public let id: String
    public let rating: Int
    public let themes: [String]
    public let fen: String
    public let lastMove: String?
    /// The full line in UCI, alternating between the solver and the opponent.
    public let solution: [String]
}

/// A Lichess training angle, used to fetch puzzles from a theme or opening.
public enum PuzzleScope: String, CaseIterable, Identifiable, Sendable {
    case mix = "mix"
    case opening = "opening"
    case middlegame = "middlegame"
    case endgame = "endgame"
    case fork = "Fork"
    case pin = "Pin"
    case sacrifice = "Sacrifice"
    case skewer = "Skewer"
    case checkmate = "mate"
    case mateInOne = "mateIn1"
    case mateInTwo = "mateIn2"
    case sicilianDefense = "Sicilian_Defense"
    case italianGame = "Italian_Game"
    case frenchDefense = "French_Defense"
    case caroKannDefense = "Caro-Kann_Defense"
    case queensGambitDeclined = "Queen's_Gambit_Declined"
    case kingsIndianDefense = "King's_Indian_Defense"
    case ruyLopez = "Ruy_Lopez"
    case englishOpening = "English_Opening"

    public enum Group: String, CaseIterable, Identifiable, Sendable {
        case recommendation = "Recommended"
        case phase = "Game phase"
        case tactic = "Tactics"
        case mate = "Checkmate"
        case opening = "Openings"

        public var id: String { rawValue }
    }

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mix: "Mix"
        case .opening: "Opening"
        case .middlegame: "Middlegame"
        case .endgame: "Endgame"
        case .fork: "Fork"
        case .pin: "Pin"
        case .sacrifice: "Sacrifice"
        case .skewer: "Skewer"
        case .checkmate: "Checkmate"
        case .mateInOne: "Mate in 1"
        case .mateInTwo: "Mate in 2"
        case .sicilianDefense: "Sicilian Defense"
        case .italianGame: "Italian Game"
        case .frenchDefense: "French Defense"
        case .caroKannDefense: "Caro-Kann Defense"
        case .queensGambitDeclined: "Queen's Gambit Declined"
        case .kingsIndianDefense: "King's Indian Defense"
        case .ruyLopez: "Ruy Lopez"
        case .englishOpening: "English Opening"
        }
    }

    public var group: Group {
        switch self {
        case .mix: .recommendation
        case .opening, .middlegame, .endgame: .phase
        case .fork, .pin, .sacrifice, .skewer: .tactic
        case .checkmate, .mateInOne, .mateInTwo: .mate
        case .sicilianDefense, .italianGame, .frenchDefense, .caroKannDefense,
             .queensGambitDeclined, .kingsIndianDefense, .ruyLopez, .englishOpening: .opening
        }
    }

    public static func choices(in group: Group) -> [PuzzleScope] {
        allCases.filter { $0.group == group }
    }
}

public struct PuzzleResponse: Decodable, Sendable {
    public let puzzle: Puzzle
}
