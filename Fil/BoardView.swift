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

    @State private var drag: DragState?

    private struct DragState {
        let from: Square
        let piece: Piece
        var location: CGPoint
    }

    private static let files = ["a", "b", "c", "d", "e", "f", "g", "h"]
    private static let boardSpace = "fil.board"
    private static let whiteRows = makeRows(whiteAtBottom: true)
    private static let blackRows = makeRows(whiteAtBottom: false)
    // BoardView is rebuilt while dragging. Resolve only the images in use, then reuse them.
    // A lazy cache avoids loading every piece set on the first board render.
    private static let pieceImages = NSCache<NSString, NSImage>()

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let squareSize = side / 8
            let hovered = drag.flatMap { squareUnder($0.location, boardSide: side) }

            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.offset) { columnIndex, square in
                            squareView(
                                square,
                                size: squareSize,
                                showsRank: columnIndex == 0,
                                showsFile: rowIndex == rows.count - 1,
                                isHovered: hovered == square
                            )
                        }
                    }
                }
            }
            .frame(width: side, height: side)
            .coordinateSpace(name: Self.boardSpace)
            .overlay {
                if let drag {
                    Self.pieceView(drag.piece, set: pieceSet, size: squareSize)
                        // The overlay proposes the whole board, so the piece needs its own size or
                        // the resizable art grows to fill it.
                        .frame(width: squareSize, height: squareSize)
                        .position(drag.location)
                        .allowsHitTesting(false)
                }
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

        return Button {
            onTap(square)
        } label: {
            ZStack {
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
                        .opacity(drag?.from == square ? 0.25 : 1)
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(square.notation)
        .simultaneousGesture(dragGesture(for: square, boardSide: size * 8))
    }

    /// Dragging a piece selects it and drops it on a target square. A plain click still goes through the button.
    private func dragGesture(for square: Square, boardSide: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.boardSpace))
            .onChanged { value in
                if drag != nil {
                    self.drag?.location = value.location
                    return
                }

                guard let piece = board.position.piece(at: square), piece.color == orientation else { return }
                onTap(square)
                drag = DragState(from: square, piece: piece, location: value.location)
            }
            .onEnded { value in
                guard let drag = self.drag else { return }
                self.drag = nil

                guard let target = squareUnder(value.location, boardSide: boardSide), target != drag.from else {
                    return
                }
                onDrop(drag.from, target)
            }
    }

    /// The square under a point in the board's coordinate space.
    private func squareUnder(_ point: CGPoint, boardSide: CGFloat) -> Square? {
        let squareSize = boardSide / 8
        guard point.x >= 0, point.y >= 0, point.x < boardSide, point.y < boardSide else { return nil }

        let row = Int(point.y / squareSize)
        let column = Int(point.x / squareSize)
        guard rows.indices.contains(row), rows[row].indices.contains(column) else { return nil }
        return rows[row][column]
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
}
