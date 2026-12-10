import ChessKit
import Foundation

/// A game in progress, kept in step with the board API stream.
public struct LiveGame: Sendable {
    public let id: String
    public let myColor: Piece.Color
    public let opponentName: String
    public let opponentRating: Int?
    public let rated: Bool
    public let speed: String
    public let initialFen: String

    public private(set) var board: Board
    public private(set) var moves: [UCIMove] = []
    public private(set) var lastMove: UCIMove?
    public private(set) var lastMoveSound: MoveSound?
    /// `true` when `lastMove` was played by this account, `nil` before any move.
    public private(set) var lastMoveWasMine: Bool?
    public private(set) var status = "started"
    public private(set) var winner: String?
    /// Milliseconds left on each clock, as of the last stream update.
    public private(set) var whiteTime = 0
    public private(set) var blackTime = 0
    public private(set) var whiteOffersDraw = false
    public private(set) var blackOffersDraw = false

    /// The pieces each side has taken after each ply, so any position of the game can be shown
    /// without replaying the moves. Index `n` holds the captures of the first `n` moves.
    private var whiteCapturesByPly: [[Piece.Kind]] = [[]]
    private var blackCapturesByPly: [[Piece.Kind]] = [[]]

    public init(full: LichessClient.GameFull, myColor: Piece.Color) {
        id = full.id
        self.myColor = myColor
        initialFen = full.initialFen == "startpos" ? Position.standard.fen : full.initialFen
        board = Board(position: Position(fen: initialFen) ?? .standard)

        let opponent = myColor == .white ? full.black : full.white
        // A computer opponent has no account, so lila sends no name for it.
        opponentName = opponent.name
            ?? opponent.aiLevel.map { "Computer (level \($0))" }
            ?? "Anonymous"
        opponentRating = opponent.rating
        rated = full.rated
        speed = full.speed

        apply(state: full.state)
    }

    public var isOver: Bool { status != "started" && status != "created" }

    public var isMyTurn: Bool { !isOver && board.position.sideToMove == myColor }

    public var myTime: Int { myColor == .white ? whiteTime : blackTime }

    public var opponentTime: Int { myColor == .white ? blackTime : whiteTime }

    public var opponentOffersDraw: Bool { myColor == .white ? blackOffersDraw : whiteOffersDraw }

    /// `true` when this account won, `false` when it lost, `nil` for a draw or an unfinished game.
    public var didIWin: Bool? {
        guard isOver, let winner else { return nil }
        return winner == (myColor == .white ? "white" : "black")
    }

    /// The squares this account's piece on `square` could move to. It does not require it to be
    /// this account's turn, so a premove can be chosen while the opponent is thinking.
    public func legalMoves(from square: Square) -> [Square] {
        guard !isOver, let piece = board.position.piece(at: square), piece.color == myColor else {
            return []
        }
        return board.legalMoves(forPieceAt: square)
    }

    /// Whether this account's piece can go from one square to the other on the current position.
    /// Like `legalMoves`, this ignores whose turn it is, so premoves can be checked.
    public func canMove(from: Square, to: Square) -> Bool {
        guard !isOver, let piece = board.position.piece(at: from), piece.color == myColor else {
            return false
        }
        return board.canMove(pieceAt: from, to: to)
    }

    /// The squares a premove from `square` can aim at. A premove is judged again on the real
    /// position once the turn comes and dropped if it is impossible then, so these are all the
    /// squares the piece could reach in one move on an otherwise empty board. That includes
    /// squares this account's own pieces still hold, which is what makes it possible to prepare
    /// a recapture where the opponent is expected to take.
    public func premoveDestinations(from square: Square) -> [Square] {
        guard !isOver, let piece = board.position.piece(at: square), piece.color == myColor else {
            return []
        }

        func at(_ file: Int, _ rank: Int) -> Square? {
            guard (1...8).contains(file), (1...8).contains(rank) else { return nil }
            return Square("\(Square.File(file).rawValue)\(rank)")
        }

        let file = square.file.number
        let rank = square.rank.value

        let steps: [(dx: Int, dy: Int)]
        let rays: [(dx: Int, dy: Int)]
        switch piece.kind {
        case .knight:
            steps = [(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)]
            rays = []
        case .king:
            steps = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
            rays = []
        case .rook:
            steps = []
            rays = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        case .bishop:
            steps = []
            rays = [(1, 1), (1, -1), (-1, 1), (-1, -1)]
        case .queen:
            steps = []
            rays = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)]
        case .pawn:
            let forward = piece.color == .white ? 1 : -1
            let startRank = piece.color == .white ? 2 : 7
            var targets: [Square] = []
            for distance in [1, 2] where distance == 1 || rank == startRank {
                if let target = at(file, rank + forward * distance) {
                    targets.append(target)
                }
            }
            targets.append(contentsOf: [at(file - 1, rank + forward), at(file + 1, rank + forward)].compactMap(\.self))
            return targets
        }

        var targets = steps.compactMap { at(file + $0.dx, rank + $0.dy) }
        for ray in rays {
            for distance in 1...7 {
                guard let target = at(file + ray.dx * distance, rank + ray.dy * distance) else { break }
                targets.append(target)
            }
        }

        // Castling moves the king two squares, which the step list misses. Offer it while the
        // king sits on its home square with a rook beside it; whether it is still possible when
        // the turn comes is judged by `canMove` then, like every premove.
        if piece.kind == .king, file == 5, rank == (piece.color == .white ? 1 : 8) {
            for (rookFile, targetFile) in [(8, 7), (1, 3)] {
                if let rookSquare = at(rookFile, rank),
                   let rook = board.position.piece(at: rookSquare),
                   rook.kind == .rook, rook.color == piece.color,
                   let target = at(targetFile, rank) {
                    targets.append(target)
                }
            }
        }

        return targets
    }

    /// Whether this account's piece could go from one square to the other as a premove. Unlike
    /// `canMove`, the destination may still be held by one of this account's own pieces, and the
    /// way there may be blocked; `playQueuedPremove` re-checks the move for real when the turn comes.
    public func canPremove(from: Square, to: Square) -> Bool {
        from != to && premoveDestinations(from: from).contains(to)
    }

    public func requiresPromotion(from: Square, to: Square) -> Bool {
        guard let piece = board.position.piece(at: from), piece.color == myColor, piece.kind == .pawn else {
            return false
        }
        return to.rank.value == (piece.color == .white ? 8 : 1)
    }

    /// The pieces each side has taken, in the order they were captured. `ply` limits it to the
    /// first moves of the game, for a position being looked back at.
    public func captures(upTo ply: Int? = nil) -> (white: [Piece.Kind], black: [Piece.Kind]) {
        let index = min(max(ply ?? moves.count, 0), moves.count)
        guard whiteCapturesByPly.indices.contains(index), blackCapturesByPly.indices.contains(index) else {
            return ([], [])
        }
        return (whiteCapturesByPly[index], blackCapturesByPly[index])
    }

    /// The piece a move takes, judged on the position before it is played.
    private static func capture(
        of move: UCIMove,
        on board: Board
    ) -> (by: Piece.Color, kind: Piece.Kind)? {
        guard let mover = board.position.piece(at: move.from) else { return nil }

        let victim = board.position.piece(at: move.to)
        // A pawn that moves diagonally onto an empty square took the pawn beside it.
        let taken = victim?.kind
            ?? (mover.kind == .pawn && move.from.file.number != move.to.file.number ? .pawn : nil)

        guard let taken, victim?.color != mover.color else { return nil }
        return (mover.color, taken)
    }

    /// The position after the first `ply` moves, so a game can be looked back through move by move.
    public func board(afterMoves ply: Int) -> Board {
        var earlier = Board(position: Position(fen: initialFen) ?? .standard)
        for move in moves.prefix(max(0, ply)) {
            guard earlier.apply(move) else { break }
        }
        return earlier
    }

    /// The same game with the queued premoves played on the board, so the next premove can be
    /// picked where its piece will be. The premoves are imagined, not validated: each is judged
    /// again on the real position when its turn comes, and one that no longer fits is dropped.
    public func projecting(_ premoves: [UCIMove]) -> LiveGame {
        guard !premoves.isEmpty else { return self }

        var projected = self
        projected.board = board.applyingPremoves(premoves)
        return projected
    }

    /// Rebuilds the position from the authoritative move list, so takebacks and corrections are handled.
    public mutating func apply(state: LichessClient.GameState) {
        let parsed = state.moves.split(separator: " ").compactMap { UCIMove(uci: String($0)) }
        var rebuilt = Board(position: Position(fen: initialFen) ?? .standard)
        var sound: MoveSound?
        var wasMine: Bool?
        var white: [Piece.Kind] = []
        var black: [Piece.Kind] = []
        var whiteByPly: [[Piece.Kind]] = [[]]
        var blackByPly: [[Piece.Kind]] = [[]]

        for (index, move) in parsed.enumerated() {
            if index == parsed.count - 1 {
                sound = MoveSound.of(move, on: rebuilt)
                wasMine = rebuilt.position.piece(at: move.from)?.color == myColor
            }
            if let capture = Self.capture(of: move, on: rebuilt) {
                if capture.by == .white { white.append(capture.kind) } else { black.append(capture.kind) }
            }
            rebuilt.apply(move)
            whiteByPly.append(white)
            blackByPly.append(black)
        }

        board = rebuilt
        moves = parsed
        whiteCapturesByPly = whiteByPly
        blackCapturesByPly = blackByPly
        lastMove = parsed.last
        lastMoveSound = sound
        lastMoveWasMine = wasMine
        status = state.status
        winner = state.winner
        whiteTime = state.wtime
        blackTime = state.btime
        whiteOffersDraw = state.wdraw ?? false
        blackOffersDraw = state.bdraw ?? false
    }

    /// Plays a move locally, before the stream confirms it.
    @discardableResult
    public mutating func playLocally(_ move: UCIMove) -> Bool {
        let sound = MoveSound.of(move, on: board)
        let capture = Self.capture(of: move, on: board)
        guard board.apply(move) else { return false }

        moves.append(move)
        var white = whiteCapturesByPly.last ?? []
        var black = blackCapturesByPly.last ?? []
        if let capture {
            if capture.by == .white { white.append(capture.kind) } else { black.append(capture.kind) }
        }
        whiteCapturesByPly.append(white)
        blackCapturesByPly.append(black)

        lastMove = move
        lastMoveSound = sound
        lastMoveWasMine = true
        return true
    }
}
