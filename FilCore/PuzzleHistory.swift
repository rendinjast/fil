import Foundation

/// The last puzzle this app solved, kept between launches so the daily puzzle is not served again.
/// Only the id matters: an id that is not today's daily is simply never compared.
enum PuzzleHistory {
    private static let key = "solvedPuzzleID"

    static var solvedID: String? {
        UserDefaults.standard.string(forKey: key)
    }

    static func recordSolved(_ id: String) {
        UserDefaults.standard.set(id, forKey: key)
    }
}
