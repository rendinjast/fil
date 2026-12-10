import AppKit
import FilCore
import Foundation

/// The sound sets the app can play. The files live in `Fil/Sounds`.
enum SoundStyle: String, CaseIterable, Identifiable {
    case lichess
    case chesscom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lichess: "Lichess"
        case .chesscom: "Chess.com"
        }
    }

    fileprivate func assetName(for sound: MoveSound) -> String {
        switch (self, sound) {
        case (.lichess, .move), (.lichess, .opponentMove): "LichessMove"
        case (.lichess, .capture): "LichessCapture"
        case (.lichess, .check): "LichessCheck"
        case (.lichess, .checkmate): "LichessCheckmate"
        // The Lichess set uses the move sound for these two.
        case (.lichess, .castle), (.lichess, .promote): "LichessMove"

        case (.chesscom, .move): "ChessComMoveSelf"
        case (.chesscom, .opponentMove): "ChessComMoveOpponent"
        case (.chesscom, .capture): "ChessComCapture"
        case (.chesscom, .castle): "ChessComCastle"
        case (.chesscom, .promote): "ChessComPromote"
        // A checkmate is the check sound, followed by the end of game sound.
        case (.chesscom, .check), (.chesscom, .checkmate): "ChessComCheck"
        }
    }

    /// Events that are not a move. The Lichess set has no files for them.
    fileprivate func assetName(for event: BoardSoundEvent) -> String? {
        guard self == .chesscom else { return nil }
        return switch event {
        case .gameStart: "ChessComGameStart"
        case .gameEnd: "ChessComGameEnd"
        case .notification: "ChessComNotify"
        case .illegalMove: "ChessComIllegal"
        case .lowTime: "ChessComTenSeconds"
        case .premove: "ChessComPremove"
        }
    }
}

/// Board events that are not a move, but still have their own sound.
enum BoardSoundEvent {
    case gameStart
    case gameEnd
    /// Something the player should notice, such as the opponent offering a draw.
    case notification
    case illegalMove
    /// The player's clock has ten seconds left.
    case lowTime
    /// A move was queued while the opponent was to move.
    case premove
}

@MainActor
enum BoardSoundPlayer {
    static func play(_ sound: MoveSound) {
        playFile(named: style.assetName(for: sound))
    }

    static func play(_ event: BoardSoundEvent) {
        guard let name = style.assetName(for: event) else { return }
        playFile(named: name)
    }

    /// The end of game sound, after the last move's own sound, so that a checkmate
    /// sounds as the check followed by the end of the game.
    static func playEndOfGame() {
        guard isEnabled else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            play(.gameEnd)
        }
    }

    /// Starts the audio output before the first move asks for it. The output takes a few hundred
    /// milliseconds to start and holds up whichever thread asks, so it is paid here, off the main
    /// thread, while nothing is on screen.
    static func prime() {
        guard isEnabled else { return }
        start(style.assetName(for: .move), volume: 0)
    }

    private static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: SettingsKeys.boardSounds) as? Bool ?? true
    }

    private static var style: SoundStyle {
        SoundStyle(rawValue: UserDefaults.standard.string(forKey: SettingsKeys.soundStyle) ?? "")
            ?? .lichess
    }

    /// Loading a file and starting it takes milliseconds, and the first sound of the process takes
    /// a few hundred. A serial queue keeps them in order without holding up the board.
    private static let queue = DispatchQueue(label: "ee.erfan.fil.sounds")

    private static func playFile(named name: String) {
        guard isEnabled else { return }
        start(name, volume: 1)
    }

    private static func start(_ name: String, volume: Float) {
        queue.async {
            guard let url = Bundle.main.url(forResource: name, withExtension: "mp3"),
                  // A fresh sound per event, so quick moves do not cut each other off.
                  let sound = NSSound(contentsOf: url, byReference: false)
            else { return }

            sound.volume = volume
            sound.play()
        }
    }
}
