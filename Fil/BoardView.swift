import AppKit
import FilCore
import ChessKit
import SwiftUI

struct BoardView: View {
    let board: Board
    let orientation: Piece.Color
    let theme: BoardTheme
    let pieceSet: PieceSet
    let selected: Square?
    let legalTargets: [Square]
    let lastMove: UCIMove?
    /// Moves queued for when the turns arrive, highlighted on their squares like a last move.
    let premoves: [UCIMove]
    let hint: Square?
    let showsCoordinates: Bool
    let onTap: (Square) -> Void
    let onDrop: (Square, Square) -> Void

    /// The square whose piece is being dragged, so the grid can dim it. It changes when a drag
    /// starts and ends, never while the pointer moves, so the 64 squares are not rebuilt per event.
    @State private var liftedSquare: Square?
    /// The square a dragged piece is over, highlighted by the grid when it is a legal target.
    @State private var hoveredSquare: Square?

    private static let files = ["a", "b", "c", "d", "e", "f", "g", "h"]
    private static let boardSpace = "fil.board"
    private static let whiteRows = makeRows(whiteAtBottom: true)
    private static let blackRows = makeRows(whiteAtBottom: false)
    // BoardView is rebuilt while a piece is lifted. Resolve only the images in use, then reuse
    // them. A lazy cache avoids loading every piece set on the first board render.
    private static let pieceImages = NSCache<NSString, NSImage>()

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let squareSize = side / 8

            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.offset) { columnIndex, square in
                            squareView(
                                square,
                                size: squareSize,
                                showsRank: columnIndex == 0,
                                showsFile: rowIndex == rows.count - 1,
                                isHovered: hoveredSquare == square
                            )
                        }
                    }
                }
            }
            .frame(width: side, height: side)
            .coordinateSpace(name: Self.boardSpace)
            .overlay {
                DragLayer(
                    rows: rows,
                    board: board,
                    orientation: orientation,
                    pieceSet: pieceSet,
                    squareSize: squareSize,
                    onLift: { square in
                        liftedSquare = square
                        onTap(square)
                    },
                    onHover: { hoveredSquare = $0 },
                    onRelease: {
                        liftedSquare = nil
                        hoveredSquare = nil
                    },
                    onTap: onTap,
                    onDrop: onDrop
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The board squares in display order, top row first.
    private var rows: [[Square]] {
        orientation == .white ? Self.whiteRows : Self.blackRows
    }

    private static func makeRows(whiteAtBottom: Bool) -> [[Square]] {
        let ranks = whiteAtBottom ? Array((1...8).reversed()) : Array(1...8)
        let files = whiteAtBottom ? Self.files : Array(Self.files.reversed())
        return ranks.map { rank in files.map { file in Square("\(file)\(rank)") } }
    }

    private func squareView(
        _ square: Square,
        size: CGFloat,
        showsRank: Bool,
        showsFile: Bool,
        isHovered: Bool
    ) -> some View {
        let piece = board.position.piece(at: square)
        let isLegalTarget = legalTargets.contains(square)

        return ZStack {
            squareColor(for: square)

            if lastMove?.from == square || lastMove?.to == square {
                theme.lastMove
            }

            if selected == square {
                theme.selection
            }

            ForEach(Array(premoves.enumerated()), id: \.offset) { _, premove in
                if premove.from == square || premove.to == square {
                    theme.premove
                }
            }

            if hint == square {
                RoundedRectangle(cornerRadius: size * 0.14)
                    .stroke(Color.accentColor, lineWidth: size * 0.08)
                    .padding(size * 0.08)
            }

            if isHovered, isLegalTarget {
                theme.selection.opacity(0.7)
            }

            if let piece {
                Self.pieceView(piece, set: pieceSet, size: size)
                    .opacity(liftedSquare == square ? 0.25 : 1)
            }

            if isLegalTarget {
                if piece != nil {
                    Circle()
                        .stroke(theme.selection, lineWidth: size * 0.08)
                        .frame(width: size * 0.86, height: size * 0.86)
                } else {
                    Circle()
                        .fill(theme.selection)
                        .frame(width: size * 0.3, height: size * 0.3)
                }
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .topLeading) {
            if showsCoordinates && showsRank {
                Text("\(square.rank.value)")
                    .font(.system(size: size * 0.2))
                    .foregroundStyle(.secondary)
                    .padding(size * 0.06)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if showsCoordinates && showsFile {
                Text(square.file.rawValue)
                    .font(.system(size: size * 0.2))
                    .foregroundStyle(.secondary)
                    .padding(size * 0.06)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(square.notation)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap(square) }
    }

    private func squareColor(for square: Square) -> Color {
        // a1 is dark, so squares where file and rank add up to an even number are dark.
        let isDark = (square.file.number + square.rank.value).isMultiple(of: 2)
        return isDark ? theme.darkSquare : theme.lightSquare
    }

    /// Draws the piece from the set's image art.
    @ViewBuilder
    static func pieceView(_ piece: Piece, set: PieceSet, size: CGFloat) -> some View {
        if let image = pieceImage(named: piece.assetName(in: set)) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .padding(size * 0.06)
        }
    }

    private static func pieceImage(named name: String) -> NSImage? {
        let key = name as NSString
        if let cached = pieceImages.object(forKey: key) { return cached }
        guard let image = NSImage(named: NSImage.Name(name)) else { return nil }
        pieceImages.setObject(image, forKey: key)
        return image
    }

    /// The one gesture on the board, and the piece that follows the pointer. It owns the moving
    /// state, so a pointer event rebuilds this layer and not the 64 squares underneath it.
    private struct DragLayer: View {
        let rows: [[Square]]
        let board: Board
        let orientation: Piece.Color
        let pieceSet: PieceSet
        let squareSize: CGFloat
        /// The piece was picked up: the board dims its square and selects it.
        let onLift: (Square) -> Void
        let onHover: (Square?) -> Void
        let onRelease: () -> Void
        let onTap: (Square) -> Void
        let onDrop: (Square, Square) -> Void

        @State private var drag: Drag?

        private struct Drag {
            let from: Square
            let piece: Piece
            /// Where the pointer grabbed the piece, so lifting it does not shift it under the cursor.
            let grabOffset: CGSize
            var location: CGPoint
            /// The square the board was last told about, so it is only told when that changes.
            var reportedHover: Square?

            var pieceLocation: CGPoint {
                CGPoint(x: location.x - grabOffset.width, y: location.y - grabOffset.height)
            }
        }

        var body: some View {
            ZStack {
                Color.clear

                if let drag {
                    BoardView.pieceView(drag.piece, set: pieceSet, size: squareSize)
                        // The layer proposes the whole board, so the piece needs its own size or
                        // the resizable art grows to fill it.
                        .frame(width: squareSize, height: squareSize)
                        .position(drag.pieceLocation)
                }
            }
            .frame(width: squareSize * 8, height: squareSize * 8)
            .contentShape(Rectangle())
            .gesture(dragGesture)
        }

        /// A piece is lifted on press, so the board starts following the pointer at once and the
        /// grab point stays under it. A release without a different square is a tap, which selects
        /// or moves exactly as a click did before.
        private var dragGesture: some Gesture {
            DragGesture(minimumDistance: 0, coordinateSpace: .named(BoardView.boardSpace))
                .onChanged { value in
                    guard drag != nil else {
                        lift(at: value.startLocation, location: value.location)
                        return
                    }
                    follow(value.location)
                }
                .onEnded { value in
                    guard let drag else {
                        // Nothing was lifted: a click on the square it is released over.
                        if let square = squareUnder(value.startLocation),
                           squareUnder(value.location) == square {
                            onTap(square)
                        }
                        return
                    }

                    self.drag = nil
                    onRelease()

                    guard let target = squareUnder(value.location), target != drag.from else { return }
                    onDrop(drag.from, target)
                }
        }

        /// Picks the piece up when the press landed on one of this side's.
        private func lift(at start: CGPoint, location: CGPoint) {
            guard let square = squareUnder(start),
                  let piece = board.position.piece(at: square), piece.color == orientation,
                  let center = center(of: square)
            else { return }

            onLift(square)
            let hovered = squareUnder(location)
            onHover(hovered)
            drag = Drag(
                from: square,
                piece: piece,
                grabOffset: CGSize(width: start.x - center.x, height: start.y - center.y),
                location: location,
                reportedHover: hovered
            )
        }

        private func follow(_ location: CGPoint) {
            guard var drag else { return }
            drag.location = location

            let hovered = squareUnder(location)
            if hovered != drag.reportedHover {
                drag.reportedHover = hovered
                onHover(hovered)
            }

            self.drag = drag
        }

        /// The square under a point in the board's coordinate space.
        private func squareUnder(_ point: CGPoint) -> Square? {
            let side = squareSize * 8
            guard point.x >= 0, point.y >= 0, point.x < side, point.y < side else { return nil }

            let row = Int(point.y / squareSize)
            let column = Int(point.x / squareSize)
            guard rows.indices.contains(row), rows[row].indices.contains(column) else { return nil }
            return rows[row][column]
        }

        /// The middle of a square in the board's coordinate space.
        private func center(of square: Square) -> CGPoint? {
            for (rowIndex, row) in rows.enumerated() {
                guard let columnIndex = row.firstIndex(of: square) else { continue }
                return CGPoint(
                    x: (CGFloat(columnIndex) + 0.5) * squareSize,
                    y: (CGFloat(rowIndex) + 0.5) * squareSize
                )
            }
            return nil
        }
    }
}
