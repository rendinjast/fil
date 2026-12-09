import Foundation
import Observation

/// The games on the lobby page: what the account is playing now and what it just finished.
@MainActor
@Observable
public final class LobbySession {
    public enum State: Equatable {
        case idle
        case loading
        case loaded(ongoing: [LichessClient.OngoingGame], recent: [LichessClient.FinishedGame])
        case failed(String)
    }

    public private(set) var state: State = .idle

    private let client: LichessClient

    public init(client: LichessClient = LichessClient()) {
        self.client = client
    }

    /// Reloads both lists. Without a connected account there is nothing to show.
    public func refresh(token: String?, username: String?, recentLimit: Int = 10) async {
        guard let token, let username else {
            state = .idle
            return
        }

        // Keep what is already on screen while reloading.
        if case .loaded = state {} else { state = .loading }

        do {
            let ongoing = try await client.ongoingGames(token: token)
            guard !Task.isCancelled else { return }
            // The export endpoint is rate limited, so a failure there must not hide the ongoing games.
            let recent = (try? await client.recentGames(username: username, limit: recentLimit)) ?? []
            guard !Task.isCancelled else { return }
            state = .loaded(ongoing: ongoing.nowPlaying, recent: recent)
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed(error.localizedDescription)
        }
    }
}
