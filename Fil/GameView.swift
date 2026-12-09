import FilCore
import ChessKit
import SwiftUI

struct GameView: View {
    let session: GameSession
    let game: LiveGame

    @AppStorage(SettingsKeys.popoverSize) private var popoverSize = PopoverSize.regular.rawValue
    @AppStorage(SettingsKeys.showCoordinates) private var showCoordinates = true
    @AppStorage(SettingsKeys.boardTheme) private var boardThemeID = BoardThemes.fallback.id
    @AppStorage(SettingsKeys.pieceSet) private var pieceSetID = PieceSet.defaultSet.rawValue
    /// The game whose start has already been sounded, so reopening the popover is quiet.
    @State private var announcedStartGameID: String?
    @State private var lowTimeWarned = false

    private var theme: BoardTheme {
        BoardThemes.theme(id: boardThemeID)
    }

    private var pieceSet: PieceSet {
        PieceSet(rawValue: pieceSetID) ?? PieceSet.defaultSet
    }

    private var boardSide: CGFloat {
        (PopoverSize(rawValue: popoverSize) ?? .regular).width
    }

    /// `true` while the board shows an earlier position than the one being played.
    private var isReviewing: Bool {
        session.pliesBack > 0
    }

    var body: some View {
        VStack(spacing: 8) {
            BoardView(
                board: session.displayBoard ?? game.board,
                orientation: game.myColor,
                theme: theme,
                pieceSet: pieceSet,
                selected: isReviewing ? nil : session.selected,
                legalTargets: isReviewing ? [] : session.legalTargets,
                lastMove: session.displayLastMove,
                premoves: isReviewing ? [] : session.premoves,
                hint: nil,
                showsCoordinates: showCoordinates,
                onTap: session.tap,
                onDrop: { session.move(from: $0, to: $1) }
            )
            .frame(width: boardSide, height: boardSide)
            .overlay { promotionPicker }

            details
                .padding(.horizontal, 12)

            Spacer(minLength: 0)

            actions
                .padding(.horizontal, PopoverMetrics.actionInset)
                .padding(.bottom, PopoverMetrics.actionInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: game.moves.count) { oldCount, newCount in
            guard newCount > oldCount, let sound = game.lastMoveSound else { return }
            BoardSoundPlayer.play(sound.madeByPlayer(game.lastMoveWasMine ?? true))
        }
        .onChange(of: game.isOver) { wasOver, isOver in
            guard isOver, !wasOver else { return }
            BoardSoundPlayer.playEndOfGame()
        }
        .onChange(of: game.opponentOffersDraw) { wasOffered, offered in
            guard offered, !wasOffered else { return }
            BoardSoundPlayer.play(.notification)
        }
        .onChange(of: session.rejectedMoveCount) { _, _ in
            BoardSoundPlayer.play(.illegalMove)
        }
        .onChange(of: session.premoveCount) { _, _ in
            BoardSoundPlayer.play(.premove)
        }
        .task(id: game.id) {
            lowTimeWarned = false

            // A game that is opened after it finished does not announce itself.
            if !game.isOver, announcedStartGameID != game.id {
                announcedStartGameID = game.id
                BoardSoundPlayer.play(.gameStart)
            }

            // The clocks tick down locally, so the last ten seconds have to be watched here.
            while !Task.isCancelled {
                guard case .playing = session.state else { return }
                warnAboutLowTime()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func warnAboutLowTime() {
        guard !lowTimeWarned, case .playing(let current) = session.state, current.isMyTurn else {
            return
        }

        let elapsed = Int(Date().timeIntervalSince(session.clocksUpdatedAt) * 1000)
        let remaining = current.myTime - elapsed
        guard remaining > 0, remaining <= 10_000 else { return }

        lowTimeWarned = true
        BoardSoundPlayer.play(.lowTime)
    }

    private var details: some View {
        let captures = session.displayCaptures
        let mine = game.myColor == .white ? captures.white : captures.black
        let theirs = game.myColor == .white ? captures.black : captures.white
        let myScore = mine.reduce(0) { $0 + Self.material($1) }
        let theirScore = theirs.reduce(0) { $0 + Self.material($1) }

        return VStack(spacing: 8) {
            playerRow(
                name: game.opponentName,
                rating: game.opponentRating,
                milliseconds: game.opponentTime,
                isTicking: !game.isOver && !game.isMyTurn,
                captured: theirs,
                capturedColor: game.myColor,
                advantage: theirScore - myScore
            )

            playerRow(
                name: "You",
                rating: nil,
                milliseconds: game.myTime,
                isTicking: game.isMyTurn,
                captured: mine,
                capturedColor: game.myColor.opposite,
                advantage: myScore - theirScore
            )
        }
    }

    private func playerRow(
        name: String,
        rating: Int?,
        milliseconds: Int,
        isTicking: Bool,
        captured: [Piece.Kind],
        capturedColor: Piece.Color,
        advantage: Int
    ) -> some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            HStack(spacing: 6) {
                Text(rating.map { "\(name) (\($0))" } ?? name)
                    .font(.callout)

                if advantage > 0 {
                    // The material this side is ahead by, from the pieces it has taken.
                    Text("+\(advantage)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                capturedRow(captured, color: capturedColor)

                Spacer()

                Text(clock(milliseconds, isTicking: isTicking))
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(isTicking ? Color.primary : Color.secondary)
            }
        }
    }

    /// The pieces this side has taken from the other, most valuable first.
    @ViewBuilder
    private func capturedRow(_ kinds: [Piece.Kind], color: Piece.Color) -> some View {
        if !kinds.isEmpty {
            HStack(spacing: -4) {
                ForEach(Array(kinds.sorted { Self.material($0) > Self.material($1) }.enumerated()), id: \.offset) { _, kind in
                    BoardView.pieceView(Piece(kind, color: color, square: .a1), set: pieceSet, size: 18)
                        .frame(width: 18, height: 18)
                }
            }
        }
    }

    private static func material(_ kind: Piece.Kind) -> Int {
        switch kind {
        case .queen: 9
        case .rook: 5
        case .bishop, .knight: 3
        case .pawn: 1
        case .king: 0
        }
    }

    /// The clock of the side to move counts down from the last value Lichess sent.
    private func clock(_ milliseconds: Int, isTicking: Bool) -> String {
        let elapsed = isTicking ? Int(Date().timeIntervalSince(session.clocksUpdatedAt) * 1000) : 0
        let seconds = max(0, milliseconds - elapsed) / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// The one-line toast next to the move buttons. The actions row has a fixed height, so an
    /// empty state changes nothing about the layout.
    @ViewBuilder
    private var status: some View {
        if let message = session.message {
            Text(message)
                .foregroundStyle(.red)
        } else if isReviewing {
            Text("Reviewing · \(session.pliesBack) move\(session.pliesBack == 1 ? "" : "s") back")
                .foregroundStyle(.secondary)
        } else if game.isOver {
            Text(resultText)
                .font(.headline)
        } else if game.opponentOffersDraw {
            Text("Your opponent offers a draw")
                .foregroundStyle(.secondary)
        } else if !session.premoves.isEmpty {
            Text(session.premoves.count == 1 ? "Premove queued" : "\(session.premoves.count) premoves queued")
                .foregroundStyle(.secondary)
        } else {
            Text(verbatim: "")
        }
    }

    private var resultText: String {
        switch game.didIWin {
        case true: "You won"
        case false: "You lost"
        case nil: game.status == "aborted" ? "Game aborted" : "Draw"
        }
    }

    @ViewBuilder
    private var actions: some View {
        if game.isOver {
            HStack(spacing: 10) {
                CircleIconButton(systemImage: "arrow.left", help: "Back to lobby") {
                    session.leave()
                }

                status
                    .font(.caption)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                moveNavigation
            }
        } else {
            HStack(spacing: 10) {
                moveNavigation

                status
                    .font(.caption)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if game.opponentOffersDraw {
                    CircleIconButton(systemImage: "checkmark", help: "Accept draw") {
                        session.offerDraw()
                    }
                    CircleIconButton(systemImage: "xmark", help: "Decline draw") {
                        session.declineDraw()
                    }
                } else {
                    CircleIconButton(systemImage: "equal.circle", help: "Offer draw") {
                        session.offerDraw()
                    }
                }

                if game.moves.count < 2 {
                    CircleIconButton(systemImage: "xmark.circle", help: "Abort the game") {
                        session.abort()
                    }
                }

                CircleIconButton(systemImage: "flag", help: "Resign") {
                    session.resign()
                }
            }
        }
    }

    /// Steps the board through the game, so earlier moves can be looked at.
    @ViewBuilder
    private var moveNavigation: some View {
        CircleIconButton(
            systemImage: "chevron.left",
            help: "Previous move",
            isEnabled: session.canStepBack
        ) {
            session.stepBack()
        }

        CircleIconButton(
            systemImage: "chevron.right",
            help: "Next move",
            isEnabled: session.canStepForward
        ) {
            session.stepForward()
        }
    }

    @ViewBuilder
    private var promotionPicker: some View {
        if let choice = session.pendingPromotion {
            let color = game.board.position.piece(at: choice.from)?.color ?? game.myColor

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
}
