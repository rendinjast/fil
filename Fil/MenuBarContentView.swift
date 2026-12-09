import FilCore
import SwiftUI

struct MenuBarContentView: View {
    let account: AccountSession
    let puzzles: PuzzleSession
    let lobby: LobbySession
    let games: GameSession
    @Binding var tab: PopoverTab
    let onOpenSettings: () -> Void

    @AppStorage(SettingsKeys.popoverSize) private var popoverSize = PopoverSize.regular.rawValue
    @AppStorage(SettingsKeys.puzzleScope) private var puzzleScopeID = PuzzleScope.mix.rawValue

    private var size: PopoverSize {
        PopoverSize(rawValue: popoverSize) ?? .regular
    }

    /// The popover has to be as tall as the square board plus everything around it: the top row,
    /// the gap under it and the rows under the board. Without a definite height the window
    /// collapses to whatever the current page happens to want.
    private var contentHeight: CGFloat { size.height }

    var body: some View {
        VStack(spacing: PopoverMetrics.headerGap) {
            HStack(spacing: 2) {
                tabPill

                Spacer()

                iconButton("gearshape", help: "Settings") {
                    onOpenSettings()
                }
                iconButton("power", help: "Quit") {
                    NSApp.terminate(nil)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 6)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: size.width, height: contentHeight, alignment: .top)
        // The popover opens before Settings, so the account has to be picked up from the keychain
        // here too; without it the event stream never starts and games do not open. The first
        // puzzle waits for it so a logged in account gets one picked for its rating.
        .task {
            await account.restore()
            let scope = PuzzleScope(rawValue: puzzleScopeID) ?? .mix
            await puzzles.loadIfNeeded(token: account.token, scope: scope)
        }
        .task(id: connectionID) {
            games.connect(token: account.token, userID: account.userID)
        }
    }

    private var connectionID: String {
        "\(account.token ?? "")|\(account.userID ?? "")"
    }

    /// Both pages stay alive so switching tabs, or closing the popover, keeps their state.
    private var content: some View {
        ZStack {
            LobbyView(account: account, lobby: lobby, games: games)
                .opacity(tab == .games ? 1 : 0)
                .allowsHitTesting(tab == .games)

            PuzzleView(account: account, session: puzzles)
                .opacity(tab == .puzzle ? 1 : 0)
                .allowsHitTesting(tab == .puzzle)
        }
    }

    private var tabPill: some View {
        HStack(spacing: 2) {
            ForEach(PopoverTab.allCases) { item in
                Button {
                    tab = item
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 13, weight: .medium))

                        if tab == item {
                            Text(item.title)
                                .font(.caption)
                                .fontWeight(.medium)
                        }
                    }
                    .foregroundStyle(tab == item ? Color.primary : Color.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        tab == item ? Color.primary.opacity(0.12) : Color.clear,
                        in: Capsule()
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .frame(height: PopoverMetrics.tabBarHeight)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
    }

    private func iconButton(
        _ systemImage: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }
}

enum PopoverTab: String, CaseIterable, Identifiable {
    case games
    case puzzle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .games: "Games"
        case .puzzle: "Puzzle"
        }
    }

    var systemImage: String {
        switch self {
        case .games: "list.bullet"
        case .puzzle: "square.grid.2x2"
        }
    }
}

#Preview {
    MenuBarContentView(
        account: AccountSession { _ in },
        puzzles: PuzzleSession(),
        lobby: LobbySession(),
        games: GameSession(),
        tab: .constant(.games),
        onOpenSettings: {}
    )
    .frame(width: 340)
}
