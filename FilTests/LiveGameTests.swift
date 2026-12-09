import ChessKit
import Foundation
import Testing

@testable import FilCore

private func gameFullJSON(
    initialFen: String = "startpos",
    moves: String = "",
    status: String = "started",
    winner: String? = nil,
    wtime: Int = 60_000,
    btime: Int = 55_000,
    wdraw: Bool? = nil,
    bdraw: Bool? = nil
) -> String {
    var state = """
    "moves": "\(moves)", "wtime": \(wtime), "btime": \(btime), "winc": 5000, "binc": 5000, "status": "\(status)"
    """
    if let winner { state += ", \"winner\": \"\(winner)\"" }
    if let wdraw { state += ", \"wdraw\": \(wdraw)" }
    if let bdraw { state += ", \"bdraw\": \(bdraw)" }

    return """
    {
      "type": "gameFull",
      "id": "abc12345",
      "variant": { "key": "standard", "name": "Standard" },
      "clock": { "initial": 600000, "increment": 5000 },
      "speed": "rapid",
      "perf": { "name": "Rapid" },
      "rated": true,
      "createdAt": 1700000000000,
      "white": { "id": "me", "name": "Me", "rating": 1500 },
      "black": { "id": "you", "name": "You", "rating": 1400 },
      "initialFen": "\(initialFen)",
      "state": { \(state) }
    }
    """
}

private func gameStateJSON(
    moves: String,
    status: String = "started",
    winner: String? = nil,
    wtime: Int = 60_000,
    btime: Int = 55_000,
    bdraw: Bool? = nil
) -> String {
    var json = """
    {"type":"gameState","moves":"\(moves)","wtime":\(wtime),"btime":\(btime),"winc":5000,"binc":5000,"status":"\(status)"
    """
    if let winner { json += ",\"winner\":\"\(winner)\"" }
    if let bdraw { json += ",\"bdraw\":\(bdraw)" }
    return json + "}"
}

private func decodeFull(_ json: String) throws -> LichessClient.GameFull {
    try JSONDecoder().decode(LichessClient.GameFull.self, from: Data(json.utf8))
}

private func decodeState(_ json: String) throws -> LichessClient.GameState {
    try JSONDecoder().decode(LichessClient.GameState.self, from: Data(json.utf8))
}

@Test func startsFromTheOpeningPosition() throws {
    let game = LiveGame(full: try decodeFull(gameFullJSON()), myColor: .white)

    #expect(game.id == "abc12345")
    #expect(game.opponentName == "You")
    #expect(game.opponentRating == 1400)
    #expect(game.isMyTurn)
    #expect(!game.isOver)
    #expect(game.myTime == 60_000)
    #expect(game.opponentTime == 55_000)
    #expect(game.board.position.fen == Position.standard.fen)
}

@Test func rebuildsThePositionFromTheMoveList() throws {
    var game = LiveGame(full: try decodeFull(gameFullJSON(moves: "e2e4 e7e5")), myColor: .white)

    #expect(game.moves.count == 2)
    #expect(game.lastMove == UCIMove(uci: "e7e5"))
    #expect(game.board.position.piece(at: .e4)?.kind == .pawn)
    #expect(game.board.position.piece(at: .e5)?.color == .black)
    #expect(game.isMyTurn)

    game.apply(state: try decodeState(gameStateJSON(moves: "e2e4 e7e5 g1f3")))

    #expect(game.moves.count == 3)
    #expect(game.lastMove == UCIMove(uci: "g1f3"))
    #expect(!game.isMyTurn)
}

@Test func onlyOffersMovesForTheSideToMove() throws {
    let game = LiveGame(full: try decodeFull(gameFullJSON(moves: "e2e4")), myColor: .black)

    #expect(game.isMyTurn)
    #expect(game.legalMoves(from: .e7).contains(.e5))
    #expect(game.legalMoves(from: .d7).contains(.d5))
    #expect(game.legalMoves(from: .e4).isEmpty)
    #expect(!game.canMove(from: .e4, to: .e5))
}

@Test func offersThisAccountsMovesWhileTheOpponentIsToMove() throws {
    let game = LiveGame(full: try decodeFull(gameFullJSON(moves: "e2e4 e7e5")), myColor: .black)

    #expect(!game.isMyTurn)
    #expect(game.legalMoves(from: .g8).contains(.f6))
    #expect(game.canMove(from: .g8, to: .f6))
}

@Test func reportsTheResult() throws {
    let won = LiveGame(
        full: try decodeFull(gameFullJSON(moves: "e2e4", status: "mate", winner: "white")),
        myColor: .white
    )
    #expect(won.isOver)
    #expect(won.didIWin == true)
    #expect(!won.isMyTurn)

    let lost = LiveGame(
        full: try decodeFull(gameFullJSON(moves: "e2e4", status: "resign", winner: "black")),
        myColor: .white
    )
    #expect(lost.didIWin == false)

    let drawn = LiveGame(
        full: try decodeFull(gameFullJSON(moves: "e2e4", status: "draw")),
        myColor: .white
    )
    #expect(drawn.isOver)
    #expect(drawn.didIWin == nil)
}

@Test func reportsADrawOfferFromTheOpponent() throws {
    let game = LiveGame(
        full: try decodeFull(gameFullJSON(moves: "e2e4 e7e5", bdraw: true)),
        myColor: .white
    )

    #expect(game.opponentOffersDraw)
}

@Test func playsAMoveLocally() throws {
    var game = LiveGame(full: try decodeFull(gameFullJSON()), myColor: .white)
    let move = try #require(UCIMove(uci: "e2e4"))

    let played = game.playLocally(move)
    #expect(played)
    #expect(game.moves.count == 1)
    #expect(game.lastMove == move)
    #expect(!game.isMyTurn)

    // The pawn has left e2, so the same move cannot be played twice.
    let replayed = game.playLocally(move)
    #expect(replayed == false)
}

@Test func knowsWhenAMovePromotes() throws {
    let game = LiveGame(
        full: try decodeFull(gameFullJSON(initialFen: "8/P6k/8/8/8/8/8/K7 w - - 0 1")),
        myColor: .white
    )

    #expect(game.requiresPromotion(from: .a7, to: .a8))
    #expect(!game.requiresPromotion(from: .a7, to: .a6))
}

@Test func rebuildsFromACustomStartingPosition() throws {
    let game = LiveGame(
        full: try decodeFull(
            gameFullJSON(initialFen: "8/P6k/8/8/8/8/8/K7 w - - 0 1", moves: "a7a8q")
        ),
        myColor: .white
    )

    #expect(game.board.position.piece(at: .a8)?.kind == .queen)
    #expect(game.moves.count == 1)
}
