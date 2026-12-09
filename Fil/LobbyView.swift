import AppKit
import FilCore
import SwiftUI

struct LobbyView: View {
    let account: AccountSession
    let lobby: LobbySession
    let games: GameSession

    @State private var form: StartForm?
    @State private var clockID = "10+0"
    @State private var username = ""
    @State private var aiLevel = 3

    private enum StartForm: String, Identifiable {
        case open
        case friend
        case ai

        var id: String { rawValue }
    }

    var body: some View {
        switch games.state {
        case .playing(let game), .finished(let game):
            GameView(session: games, game: game)

        default:
            Group {
                if !account.hasRestored {
                    // The keychain is still being read, so it is too early to know what to show.
                    ProgressView()
                        .controlSize(.large)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if account.token == nil {
                    signInPrompt
                } else if isLoadingGames {
                    ProgressView()
                        .controlSize(.large)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            statusCard
                            startButtons
                            startForm
                            pools
                            yourGames
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                        .padding(.bottom, 12)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: account.username) {
                await lobby.refresh(token: account.token, username: account.username)
            }
        }
    }

    /// Without an account there is nothing to play or list, so the whole tab is the sign-in.
    private var signInPrompt: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.crop.circle.badge.plus")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)

            Text("Sign in to Lichess to play games.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Sign in to Lichess") {
                account.connect()
            }
            .controlSize(.large)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The lobby has nothing to show until the account is restored and its games arrive, so both
    /// waits look the same. Without a stored login there is nothing to wait for.
    private var isLoadingGames: Bool {
        switch lobby.state {
        case .loading:
            return true
        case .idle:
            return !account.hasRestored || account.username != nil
        case .loaded, .failed:
            return false
        }
    }

    // MARK: - Start a game

    private var startButtons: some View {
        VStack(spacing: 6) {
            startButton("Create lobby game", systemImage: "plus.circle", form: .open)
            startButton("Challenge a friend", systemImage: "person.badge.plus", form: .friend)
            startButton("Play against computer", systemImage: "cpu", form: .ai)
        }
    }

    private func startButton(_ title: String, systemImage: String, form: StartForm) -> some View {
        Button {
            self.form = self.form == form ? nil : form
        } label: {
            Label(title, systemImage: systemImage)
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .disabled(!canStart)
    }

    @ViewBuilder
    private var startForm: some View {
        if let form {
            VStack(alignment: .leading, spacing: 8) {
                switch form {
                case .open:
                    Text("Create lobby game")
                        .font(.subheadline)
                        .fontWeight(.semibold)

                case .friend:
                    Text("Challenge a friend")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    TextField("Lichess username", text: $username)
                        .textFieldStyle(.roundedBorder)

                case .ai:
                    Text("Play against computer")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    Picker("Level", selection: $aiLevel) {
                        ForEach(1...8, id: \.self) { level in
                            Text("Level \(level)").tag(level)
                        }
                    }
                }

                Picker("Time control", selection: $clockID) {
                    ForEach(Self.clockOptions, id: \.self) { option in
                        Text(option).tag(option)
                    }
                }

                HStack {
                    Button("Cancel") { self.form = nil }
                    Spacer()
                    Button("Start") { start(form) }
                        .disabled(form == .friend && username.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .controlSize(.small)
            }
            .padding(10)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func start(_ form: StartForm) {
        guard let timeControl = TimeControl(pool: clockID) else { return }
        self.form = nil

        switch form {
        case .open:
            games.openChallenge(timeControl: timeControl)
        case .friend:
            games.challenge(
                username: username.trimmingCharacters(in: .whitespaces),
                timeControl: timeControl
            )
        case .ai:
            games.challengeAI(level: aiLevel, timeControl: timeControl)
        }
    }

    private var pools: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            ForEach(Self.pools) { pool in
                let timeControl = TimeControl(pool: pool.id)
                let seekable = timeControl?.isSeekable == true

                Button {
                    guard let timeControl else { return }
                    games.seek(timeControl)
                } label: {
                    VStack(spacing: 2) {
                        Text(pool.clock ?? "Custom")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                        if let perf = pool.perf {
                            Text(perf)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(RoundedRectangle(cornerRadius: 8))
                    .opacity(seekable ? 1 : 0.45)
                }
                .buttonStyle(.plain)
                .disabled(!seekable || !canStart)
                .help(
                    pool.clock == nil
                        ? "Use the buttons above for a custom game."
                        : seekable
                            ? "Find an opponent for \(pool.clock ?? "")"
                            : "The board API only seeks Rapid, Classical and Correspondence games."
                )
            }
        }
    }

    private var canStart: Bool {
        if case .idle = games.state { return true }
        return false
    }

    // MARK: - Waiting states

    @ViewBuilder
    private var statusCard: some View {
        switch games.state {
        case .starting:
            waitingCard(text: "Starting the game")

        case .seeking:
            waitingCard(text: "Looking for an opponent")

        case .waiting(let challenge):
            VStack(alignment: .leading, spacing: 6) {
                Text("Waiting for an opponent")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text(challenge.url)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HStack {
                    Button("Copy link") {
                        NSPasteboard.general.setString(challenge.url, forType: .string)
                    }
                    Spacer()
                    Button("Cancel") { games.cancel() }
                }
                .controlSize(.small)
            }
            .padding(10)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))

        case .failed(let reason):
            VStack(alignment: .leading, spacing: 6) {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.red)
                Button("Dismiss") { games.dismiss() }
                    .controlSize(.small)
            }

        default:
            EmptyView()
        }
    }

    private func waitingCard(text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(text)
            Spacer()
            Button("Cancel") { games.cancel() }
                .controlSize(.small)
        }
        .padding(10)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Your games

    @ViewBuilder
    private var yourGames: some View {
        switch lobby.state {
        case .idle:
            Text("Connect your Lichess account in Settings to see your games.")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .loading:
            ProgressView()
                .controlSize(.small)

        case .failed(let reason):
            VStack(alignment: .leading, spacing: 6) {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.red)
                Button("Try again") {
                    Task { await lobby.refresh(token: account.token, username: account.username) }
                }
                .controlSize(.small)
            }

        case .loaded(let ongoing, let recent):
            if ongoing.isEmpty, recent.isEmpty {
                Text("No games yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !ongoing.isEmpty {
                sectionTitle("Playing now")
                ForEach(ongoing, id: \.gameId) { game in
                    Button {
                        games.resume(gameID: game.gameId, color: game.color)
                    } label: {
                        ongoingRow(game)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open this game")
                }
            }

            if !recent.isEmpty {
                sectionTitle("Recent games")
                ForEach(recent, id: \.id) { game in
                    let mine = game.players.white.user?.id.lowercased() == account.username?.lowercased()
                    Button {
                        games.resume(gameID: game.id, color: mine ? "white" : "black")
                    } label: {
                        finishedRow(game, mine: mine)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open this game")
                }
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.subheadline)
            .fontWeight(.semibold)
            .padding(.top, 4)
    }

    private func ongoingRow(_ game: LichessClient.OngoingGame) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(game.opponent.username)
                    .font(.callout)
                Text("\(game.perf.capitalized) · \(game.rated ? "rated" : "casual")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if game.isMyTurn {
                Text("Your turn")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.18), in: Capsule())
            }

            if let seconds = game.secondsLeft {
                Text(clock(seconds))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private func finishedRow(_ game: LichessClient.FinishedGame, mine: Bool) -> some View {
        let opponent = mine ? game.players.black : game.players.white
        let result = game.winner.map { $0 == (mine ? "white" : "black") ? "Won" : "Lost" } ?? "Draw"

        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(opponent.user?.name ?? "Anonymous")
                    .font(.callout)
                Text("\(game.perf.capitalized) · \(game.rated ? "rated" : "casual")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(result)
                .font(.caption)
                .foregroundStyle(result == "Won" ? .green : .secondary)

            Text(Date(timeIntervalSince1970: Double(game.lastMoveAt) / 1000), format: .dateTime.month(.abbreviated).day())
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }

    private func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// Time controls for custom games. Bullet is left out because the board API cannot play it.
    private static let clockOptions = ["3+0", "3+2", "5+0", "5+3", "10+0", "10+5", "15+10", "30+0", "30+20"]

    private static let pools: [Pool] = [
        Pool(id: "1+0", clock: "1+0", perf: "Bullet"),
        Pool(id: "2+1", clock: "2+1", perf: "Bullet"),
        Pool(id: "3+0", clock: "3+0", perf: "Blitz"),
        Pool(id: "3+2", clock: "3+2", perf: "Blitz"),
        Pool(id: "5+0", clock: "5+0", perf: "Blitz"),
        Pool(id: "5+3", clock: "5+3", perf: "Blitz"),
        Pool(id: "10+0", clock: "10+0", perf: "Rapid"),
        Pool(id: "10+5", clock: "10+5", perf: "Rapid"),
        Pool(id: "15+10", clock: "15+10", perf: "Rapid"),
        Pool(id: "30+0", clock: "30+0", perf: "Classical"),
        Pool(id: "30+20", clock: "30+20", perf: "Classical"),
        Pool(id: "custom", clock: nil, perf: nil)
    ]
}

private struct Pool: Identifiable {
    let id: String
    let clock: String?
    let perf: String?
}

#Preview {
    LobbyView(account: AccountSession { _ in }, lobby: LobbySession(), games: GameSession())
        .frame(width: 340, height: 420)
}
