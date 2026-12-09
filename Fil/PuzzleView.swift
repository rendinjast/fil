import FilCore
import ChessKit
import SwiftUI

struct PuzzleView: View {
    let account: AccountSession
    let session: PuzzleSession

    @AppStorage(SettingsKeys.popoverSize) private var popoverSize = PopoverSize.regular.rawValue
    @AppStorage(SettingsKeys.showCoordinates) private var showCoordinates = true
    @AppStorage(SettingsKeys.boardTheme) private var boardThemeID = BoardThemes.fallback.id
    @AppStorage(SettingsKeys.pieceSet) private var pieceSetID = PieceSet.defaultSet.rawValue
    @AppStorage(SettingsKeys.autoNextPuzzle) private var autoNextPuzzle = true
    @AppStorage(SettingsKeys.puzzleScope) private var puzzleScopeID = PuzzleScope.mix.rawValue
    @AppStorage(SettingsKeys.puzzleRated) private var puzzleRated = false
    @State private var autoAdvanceTask: Task<Void, Never>?

    private var puzzleScope: PuzzleScope {
        PuzzleScope(rawValue: puzzleScopeID) ?? .mix
    }

    private var theme: BoardTheme {
        BoardThemes.theme(id: boardThemeID)
    }

    private var pieceSet: PieceSet {
        PieceSet(rawValue: pieceSetID) ?? PieceSet.defaultSet
    }

    /// The board spans the popover from edge to edge, so its side is the popover width.
    private var boardSide: CGFloat {
        (PopoverSize(rawValue: popoverSize) ?? .regular).width
    }

    var body: some View {
        VStack(spacing: 8) {
            switch session.phase {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let reason):
                failure(reason: reason)
                    .padding(12)
            case .playing, .solved:
                puzzle
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: session.phase, initial: true) { _, phase in
            scheduleAutoAdvance(for: phase)
        }
        .onChange(of: puzzleRated, initial: true) { _, isRated in
            session.setRated(isRated)
        }
        .onChange(of: puzzleScopeID) { _, _ in
            guard session.game != nil, !session.isLoading else { return }
            autoAdvanceTask?.cancel()
            Task { await session.loadNext(token: account.token, scope: puzzleScope) }
        }
        .onChange(of: autoNextPuzzle) { _, isEnabled in
            if isEnabled, session.phase == .solved {
                scheduleAutoAdvance(for: .solved)
            } else if !isEnabled {
                autoAdvanceTask?.cancel()
                autoAdvanceTask = nil
            }
        }
        .onChange(of: session.moveCount) { oldCount, newCount in
            guard newCount > oldCount, let game = session.game, let sound = game.lastMoveSound else { return }
            BoardSoundPlayer.play(sound.madeByPlayer(game.lastMoveWasMine ?? true))
        }
        .onChange(of: session.wrongMoveCount) { _, _ in
            guard let sound = session.wrongMoveSound else { return }
            BoardSoundPlayer.play(sound)
        }
    }

    /// A solved puzzle moves on at once: the result shows on the next-action button and the
    /// next puzzle is already prefetched. The fetch runs in its own task rather than a task keyed
    /// to the phase, so a phase change cannot cancel it.
    private func scheduleAutoAdvance(for phase: PuzzleSession.Phase) {
        guard autoNextPuzzle, phase == .solved else { return }
        autoAdvanceTask?.cancel()
        autoAdvanceTask = Task {
            guard !Task.isCancelled, autoNextPuzzle, session.phase == .solved, !session.isLoading else { return }
            await session.loadNext(token: account.token, scope: puzzleScope)
        }
    }

    @ViewBuilder
    private var puzzle: some View {
        if let game = session.game {
            VStack(spacing: 8) {
                BoardView(
                    board: game.board,
                    orientation: game.playerColor,
                    theme: theme,
                    pieceSet: pieceSet,
                    selected: session.selected,
                    legalTargets: session.legalTargets,
                    lastMove: game.lastMove,
                    premoves: [],
                    hint: session.hintSquare,
                    showsCoordinates: showCoordinates,
                    onTap: session.tap,
                    onDrop: { session.move(from: $0, to: $1) }
                )
                .frame(width: boardSide, height: boardSide)
                .overlay { promotionPicker }
                .overlay(alignment: .bottom) {
                    if let resultMessage = session.resultMessage {
                        Text(resultMessage)
                            .font(.caption2)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.red.opacity(0.85), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(.bottom, 8)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: session.resultMessage)

                details(for: game)
                    .padding(.horizontal, 12)

                puzzleOptions
                    .padding(.horizontal, 12)

                Spacer(minLength: 0)

                controls
                    .padding(.horizontal, PopoverMetrics.actionInset)
                    .padding(.bottom, PopoverMetrics.actionInset)
            }
        }
    }

    private func details(for game: PuzzleGame) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text("Rating \(game.puzzle.rating)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                if !game.puzzle.themes.isEmpty {
                    Text(game.puzzle.themes.prefix(3).joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            status
        }
    }

    private var puzzleOptions: some View {
        VStack(spacing: 2) {
            HStack(spacing: 10) {
                Picker("Puzzle scope", selection: $puzzleScopeID) {
                    ForEach(PuzzleScope.Group.allCases) { group in
                        Section(group.rawValue) {
                            ForEach(PuzzleScope.choices(in: group)) { scope in
                                Text(scope.title).tag(scope.rawValue)
                            }
                        }
                    }
                }
                .pickerStyle(.menu)
                .disabled(session.isLoading)

                Spacer(minLength: 0)

                Toggle("Rated", isOn: $puzzleRated)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(account.token == nil || session.isLoading)
            }

            if account.token == nil {
                Text("Connect Lichess to record puzzle results.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        if session.isReviewing {
            Text("Move \(session.moveNumber) of \(session.moveCount)")
                .foregroundStyle(.secondary)
        } else if session.isRevealingSolution {
            Text("Showing the solution")
                .foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            CircleIconButton(
                systemImage: "chevron.left",
                help: "Previous move",
                isEnabled: session.canStepBack && !session.isLoading
            ) {
                session.stepBack()
            }

            CircleIconButton(
                systemImage: "chevron.right",
                help: "Next move",
                isEnabled: session.canStepForward && !session.isLoading
            ) {
                session.stepForward()
            }

            Spacer()

            CircleIconButton(
                systemImage: "lightbulb",
                help: "Hint",
                isEnabled: !session.isLoading
            ) {
                session.revealHint()
            }

            CircleIconButton(
                systemImage: "eye",
                help: "Show the solution",
                isEnabled: !session.isLoading
            ) {
                session.showSolution()
            }

            CircleIconButton(
                systemImage: nextActionIcon,
                help: "New puzzle",
                isLoading: session.isLoading,
                tint: nextActionTint
            ) {
                Task { await session.loadNext(token: account.token, scope: puzzleScope) }
            }
        }
    }

    /// The result lives on the next-action button: a green check once solved, a red cross
    /// while the last move was wrong, otherwise the refresh arrow.
    private var nextActionIcon: String {
        if session.phase == .solved { return "checkmark" }
        if session.message != nil { return "xmark" }
        return "arrow.clockwise"
    }

    private var nextActionTint: Color? {
        if session.phase == .solved { return .green }
        if session.message != nil { return .red }
        return nil
    }

    @ViewBuilder
    private var promotionPicker: some View {
        if let choice = session.pendingPromotion {
            let color = session.game?.piece(at: choice.from)?.color ?? .white

            HStack(spacing: 12) {
                ForEach([Piece.Kind.queen, .rook, .bishop, .knight], id: \.self) { kind in
                    Button {
                        session.choosePromotion(kind)
                    } label: {
                        BoardView.pieceView(Piece(kind, color: color, square: choice.to), set: pieceSet, size: 40)
                    }
                }
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func failure(reason: String) -> some View {
        VStack(spacing: 8) {
            Text("Could not load the puzzle")
                .font(.headline)
            Text(reason)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try again") {
                Task { await session.load(token: account.token, scope: puzzleScope) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    PuzzleView(account: AccountSession { _ in }, session: PuzzleSession())
        .frame(width: 340)
}
