import ChessKit
import Foundation
import Testing

@testable import FilCore

private let gameID = "abc12345"
private let eventPath = "/api/stream/event"
private let gamePath = "/api/board/game/stream/\(gameID)"

private func gameStartLine(color: String = "white") -> String {
    """
    {"type":"gameStart","game":{"gameId":"\(gameID)","fullId":"\(gameID)wxyz","color":"\(color)","isMyTurn":true}}
    """
}

private func gameFullLine(
    moves: String = "",
    status: String = "started",
    winner: String? = nil,
    initialFen: String = "startpos",
    whiteID: String = "me",
    blackID: String = "you"
) -> String {
    var state = """
    "moves":"\(moves)","wtime":60000,"btime":55000,"winc":5000,"binc":5000,"status":"\(status)"
    """
    if let winner { state += ",\"winner\":\"\(winner)\"" }

    var fields = """
    {"type":"gameFull","id":"\(gameID)","variant":{"key":"standard","name":"Standard"},"clock":{"initial":600000,"increment":5000},"speed":"rapid","perf":{"name":"Rapid"},"rated":true,"createdAt":1700000000000,"white":{"id":"\(whiteID)","name":"\(whiteID == "me" ? "Me" : whiteID)","rating":1500},"black":{"id":"\(blackID)","name":"\(blackID == "you" ? "You" : blackID)","rating":1400}
    """
    fields += ",\"initialFen\":\"\(initialFen)\",\"state\":{\(state)}}"
    return fields
}

private func gameStateLine(moves: String, status: String = "started", winner: String? = nil) -> String {
    var json = """
    {"type":"gameState","moves":"\(moves)","wtime":60000,"btime":55000,"winc":5000,"binc":5000,"status":"\(status)"
    """
    if let winner { json += ",\"winner\":\"\(winner)\"" }
    return json + "}"
}

@MainActor
private func waitUntil(_ condition: () -> Bool, timeout: Duration = .seconds(3)) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("The condition was not met in time")
}

private func isIdle(_ state: GameSession.State) -> Bool {
    if case .idle = state { return true }
    return false
}

private func isPlaying(_ state: GameSession.State) -> Bool {
    if case .playing = state { return true }
    return false
}

private func isWaiting(_ state: GameSession.State) -> Bool {
    if case .waiting = state { return true }
    return false
}

private func isSeeking(_ state: GameSession.State) -> Bool {
    if case .seeking = state { return true }
    return false
}

@MainActor
@Test func aGameStartEventOpensTheGame() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    try await waitUntil { recorder.requests.contains { $0.url?.path == eventPath } }

    events.send(gameStartLine())
    try await waitUntil { recorder.requests.contains { $0.url?.path == gamePath } }

    game.send(gameFullLine(moves: "e2e4 e7e5"))
    try await waitUntil { isPlaying(session.state) }

    guard case .playing(let started) = session.state else { return }
    #expect(started.id == gameID)
    #expect(started.myColor == .white)
    #expect(started.opponentName == "You")
    #expect(started.moves.count == 2)
    #expect(started.isMyTurn)

    game.send(gameStateLine(moves: "e2e4 e7e5 g1f3"))
    try await waitUntil {
        if case .playing(let updated) = session.state { updated.moves.count == 3 } else { false }
    }

    game.send(gameStateLine(moves: "e2e4 e7e5 g1f3", status: "resign", winner: "black"))
    try await waitUntil {
        if case .finished(let finished) = session.state { finished.didIWin == false } else { false }
    }
}

@MainActor
@Test func aGameStreamThatFailsToOpenIsRetried() async throws {
    let recorder = RequestRecorder()
    let session = GameSession(
        client: LichessClient(
            transport: StubTransport(
                recorder: recorder,
                lines: { request in
                    guard request.url?.path == gamePath else { return [] }
                    let attempts = recorder.requests.filter { $0.url?.path == gamePath }.count
                    return attempts == 1 ? [] : [gameFullLine(status: "mate", winner: "white")]
                },
                handler: { request in stubResponse(200, "{}", for: request) }
            )
        )
    )

    session.connect(token: "lip_token", userID: "me")
    session.resume(gameID: gameID, color: "white")

    try await waitUntil {
        if case .finished = session.state { true } else { false }
    }

    #expect(recorder.requests.filter { $0.url?.path == gamePath }.count == 2)
}

@MainActor
@Test func aRepeatedGameStartKeepsTheOpenStream() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine())
    try await waitUntil { isPlaying(session.state) }

    // Lichess repeats the games in progress whenever the event stream reopens.
    events.send(gameStartLine())
    try await Task.sleep(for: .milliseconds(100))

    #expect(recorder.requests.filter { $0.url?.path == gamePath }.count == 1)
}

@MainActor
@Test func aMoveIsPostedAsUCI() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine())
    try await waitUntil { isPlaying(session.state) }

    session.tap(.e2)
    #expect(session.selected == .e2)
    #expect(session.legalTargets.contains(.e4))

    session.tap(.e4)

    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/e2e4" }
    }

    let request = try #require(recorder.requests.first { $0.url?.path.hasSuffix("/move/e2e4") == true })
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer lip_token")

    guard case .playing(let playing) = session.state else { return }
    #expect(playing.lastMove == UCIMove(uci: "e2e4"))
    #expect(session.selected == nil)
}

@MainActor
@Test func aMovePickedWhileWaitingIsPlayedWhenTheTurnArrives() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine(moves: "e2e4"))
    try await waitUntil { isPlaying(session.state) }

    // Black is to move, so picking a white piece and its square queues a premove.
    session.tap(.g1)
    #expect(session.selected == .g1)
    #expect(session.legalTargets.contains(.f3))

    session.tap(.f3)

    #expect(session.premoves == [UCIMove(uci: "g1f3")])
    #expect(session.premoveCount == 1)
    #expect(session.selected == nil)
    #expect(!recorder.requests.contains { $0.url?.path.hasSuffix("/move/g1f3") == true })

    game.send(gameStateLine(moves: "e2e4 e7e5"))

    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/g1f3" }
    }

    #expect(session.premoves.isEmpty)
    guard case .playing(let playing) = session.state else { return }
    #expect(playing.lastMove == UCIMove(uci: "g1f3"))
    #expect(playing.moves.count == 3)
}

@MainActor
@Test func castlingCanBePremoved() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    // 1.e4 e5 2.Nf3 Nc6 3.Bc4 Nf6 4.d3 — the kingside is open, and black is to move.
    let opening = "e2e4 e7e5 g1f3 b8c6 f1c4 g8f6 d2d3"
    game.send(gameFullLine(moves: opening))
    try await waitUntil { isPlaying(session.state) }

    // Picking the castled king while black thinks is a premove. Both castle squares are offered
    // while the rooks still sit on their home corners, however blocked the path is.
    session.tap(.e1)
    #expect(session.legalTargets.contains(.g1))
    #expect(session.legalTargets.contains(.c1))

    session.tap(.g1)

    #expect(session.premoves == [UCIMove(uci: "e1g1")])

    game.send(gameStateLine(moves: "\(opening) d7d5"))

    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/e1g1" }
    }

    #expect(session.premoves.isEmpty)
    guard case .playing(let playing) = session.state else { return }
    #expect(playing.lastMove == UCIMove(uci: "e1g1"))
}

@MainActor
@Test func tappingAPremovedPieceCancelsThePremove() async throws {
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: RequestRecorder(), feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine(moves: "e2e4"))
    try await waitUntil { isPlaying(session.state) }

    session.tap(.g1)
    session.tap(.f3)
    #expect(session.premoves == [UCIMove(uci: "g1f3")])

    // Clicking the premoved piece again takes the premove back.
    session.tap(.g1)

    #expect(session.premoves.isEmpty)
    #expect(session.selected == nil)
}

@MainActor
@Test func aGameOpenedAsBlackPlaysUpwards() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    // A gameStart without a color: the gameFull player ids tell which side this account is.
    session.connect(token: "lip_token", userID: "rendinjast")
    events.send(#"{"type":"gameStart","game":{"gameId":"\#(gameID)","fullId":"\#(gameID)wxyz","isMyTurn":true}}"#)
    game.send(gameFullLine(whiteID: "stockfish", blackID: "rendinjast"))
    try await waitUntil { isPlaying(session.state) }

    guard case .playing(let playing) = session.state else { return }
    #expect(playing.myColor == .black)
    #expect(playing.opponentName == "stockfish")

    // A move from the white side is the opponent's, not this account's.
    game.send(gameStateLine(moves: "e2e4"))
    try await waitUntil {
        if case .playing(let playing) = session.state { !playing.isMyTurn } else { false }
    }
    #expect(session.premoves.isEmpty)
}

@MainActor
@Test func aPawnCanBePremovedAlongAWholeMarch() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine(moves: "g1f3 g7g5 a2a3"))
    try await waitUntil { isPlaying(session.state) }

    // The app promotes by default, without asking.
    session.defaultPromotion = { .queen }

    // Black is to move. The same pawn is premoved six times: it takes the pawn that stepped
    // into its way on g5 and promotes on g8, where the black knight still stands. The picks
    // after the first one start on squares the pawn only reaches through the queued premoves.
    session.tap(.h2); session.tap(.h3)
    session.tap(.h3); session.tap(.h4)
    session.tap(.h4); session.tap(.g5)
    session.tap(.g5); session.tap(.g6)
    session.tap(.g6); session.tap(.g7)
    session.tap(.g7); session.tap(.g8)

    #expect(session.premoves == [
        UCIMove(uci: "h2h3"),
        UCIMove(uci: "h3h4"),
        UCIMove(uci: "h4g5"),
        UCIMove(uci: "g5g6"),
        UCIMove(uci: "g6g7"),
        UCIMove(uci: "g7g8q"),
    ])

    // Each turn plays one premove, until the pawn lands on the last rank as a queen.
    game.send(gameStateLine(moves: "g1f3 g7g5 a2a3 b8c6"))
    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/h2h3" }
    }
    #expect(session.premoves.map(\.uci) == ["h3h4", "h4g5", "g5g6", "g6g7", "g7g8q"])

    game.send(gameStateLine(moves: "g1f3 g7g5 a2a3 b8c6 h2h3 c6b8"))
    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/h3h4" }
    }
    #expect(session.premoves.map(\.uci) == ["h4g5", "g5g6", "g6g7", "g7g8q"])

    game.send(gameStateLine(moves: "g1f3 g7g5 a2a3 b8c6 h2h3 c6b8 h3h4 b8c6"))
    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/h4g5" }
    }
    #expect(session.premoves.map(\.uci) == ["g5g6", "g6g7", "g7g8q"])

    game.send(gameStateLine(moves: "g1f3 g7g5 a2a3 b8c6 h2h3 c6b8 h3h4 b8c6 h4g5 c6b8"))
    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/g5g6" }
    }
    #expect(session.premoves.map(\.uci) == ["g6g7", "g7g8q"])

    game.send(gameStateLine(moves: "g1f3 g7g5 a2a3 b8c6 h2h3 c6b8 h3h4 b8c6 h4g5 c6b8 g5g6 g8f6"))
    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/g6g7" }
    }
    #expect(session.premoves.map(\.uci) == ["g7g8q"])

    game.send(gameStateLine(moves: "g1f3 g7g5 a2a3 b8c6 h2h3 c6b8 h3h4 b8c6 h4g5 c6b8 g5g6 g8f6 g6g7 f6d5"))
    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/g7g8q" }
    }
    #expect(session.premoves.isEmpty)

    guard case .playing(let playing) = session.state else { return }
    #expect(playing.lastMove == UCIMove(uci: "g7g8q"))
    #expect(playing.board.position.piece(at: .g8)?.kind == .queen)
    #expect(playing.board.position.piece(at: .g8)?.color == .white)
}

@MainActor
@Test func aPremoveCanAimAtASquareAnOwnPieceStillHolds() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine(moves: "e2e4 e7e5 d2d4"))
    try await waitUntil { isPlaying(session.state) }

    // Black is to move. The queen aims at d4, where the white pawn still stands, in case it is
    // taken; on a normal move this square could never be picked.
    session.tap(.d1)
    #expect(session.selected == .d1)
    #expect(session.legalTargets.contains(.d4))

    session.tap(.d4)

    #expect(session.premoves == [UCIMove(uci: "d1d4")])
    #expect(!recorder.requests.contains { $0.url?.path.hasSuffix("/move/d1d4") == true })

    // Black takes the pawn, so the queued premove turns into the recapture.
    game.send(gameStateLine(moves: "e2e4 e7e5 d2d4 e5d4"))
    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/d1d4" }
    }

    #expect(session.premoves.isEmpty)
    guard case .playing(let playing) = session.state else { return }
    #expect(playing.lastMove == UCIMove(uci: "d1d4"))
}

@MainActor
@Test func aPiecePickedBeforeTheOpponentMovesStaysPicked() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine(moves: "e2e4"))
    try await waitUntil { isPlaying(session.state) }

    // The piece is picked while Black is to move, before its destination is clicked.
    session.tap(.g1)
    #expect(session.selected == .g1)

    game.send(gameStateLine(moves: "e2e4 e7e5"))
    try await waitUntil {
        if case .playing(let playing) = session.state { playing.lastMove == UCIMove(uci: "e7e5") } else { false }
    }

    // The pick survives the opponent's move, so the destination can be clicked right away.
    #expect(session.selected == .g1)
    #expect(session.legalTargets.contains(.f3))

    session.tap(.f3)

    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/g1f3" }
    }

    #expect(session.selected == nil)
    guard case .playing(let playing) = session.state else { return }
    #expect(playing.lastMove == UCIMove(uci: "g1f3"))
}

@MainActor
@Test func queuedPremovesArePlayedOnePerTurn() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine(moves: "e2e4"))
    try await waitUntil { isPlaying(session.state) }

    // Two premoves are picked while Black is to move.
    session.tap(.g1)
    session.tap(.f3)
    session.tap(.b1)
    session.tap(.c3)

    #expect(session.premoves == [UCIMove(uci: "g1f3"), UCIMove(uci: "b1c3")])
    #expect(session.premoveCount == 2)

    game.send(gameStateLine(moves: "e2e4 e7e5"))
    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/g1f3" }
    }

    // Only the first premove goes now; the second waits for the next turn.
    #expect(session.premoves == [UCIMove(uci: "b1c3")])
    #expect(!recorder.requests.contains { $0.url?.path.hasSuffix("/move/b1c3") == true })

    game.send(gameStateLine(moves: "e2e4 e7e5 g1f3 b8c6"))
    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/b1c3" }
    }

    #expect(session.premoves.isEmpty)
    guard case .playing(let playing) = session.state else { return }
    #expect(playing.lastMove == UCIMove(uci: "b1c3"))
    #expect(playing.moves.count == 5)
}

@MainActor
@Test func anIllegalPremoveDropsTheRestOfTheQueue() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    // Black is to move, with a bishop on a2 that can take the knight the premove moves.
    game.send(gameFullLine(initialFen: "k7/8/8/8/8/8/b7/1N5K b - - 0 1"))
    try await waitUntil { isPlaying(session.state) }

    session.tap(.b1)
    session.tap(.c3)
    session.tap(.h1)
    session.tap(.g1)

    #expect(session.premoves == [UCIMove(uci: "b1c3"), UCIMove(uci: "h1g1")])

    // Black takes the knight, so the first premove dies and the queue goes with it.
    game.send(gameStateLine(moves: "a2b1"))
    try await Task.sleep(for: .milliseconds(100))

    #expect(session.premoves.isEmpty)
    #expect(!recorder.requests.contains { $0.url?.path.hasSuffix("/move/b1c3") == true })
    #expect(!recorder.requests.contains { $0.url?.path.hasSuffix("/move/h1g1") == true })
}

@MainActor
@Test func theDefaultPromotionPieceSkipsThePicker() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )
    session.defaultPromotion = { .knight }

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine(initialFen: "k7/1P6/8/8/8/8/8/7K w - - 0 1"))
    try await waitUntil { isPlaying(session.state) }

    session.tap(.b7)
    session.tap(.b8)

    #expect(session.pendingPromotion == nil)
    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/move/b7b8n" }
    }
}

@MainActor
@Test func steppingBackShowsTheEarlierPositionAndItsCaptures() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine(moves: "e2e4 d7d5 e4d5"))
    try await waitUntil { isPlaying(session.state) }

    #expect(session.displayLastMove == UCIMove(uci: "e4d5"))
    #expect(session.displayCaptures.white == [.pawn])
    #expect(session.displayCaptures.black.isEmpty)
    #expect(session.canStepBack)
    #expect(!session.canStepForward)

    session.stepBack()

    #expect(session.pliesBack == 1)
    #expect(session.displayLastMove == UCIMove(uci: "d7d5"))
    #expect(session.displayCaptures.white.isEmpty)
    #expect(session.displayBoard?.position.piece(at: .d5)?.color == .black)

    // The board is showing the past, so picks on it are ignored.
    session.tap(.g1)
    #expect(session.selected == nil)

    session.stepForward()
    #expect(session.pliesBack == 0)
    #expect(session.displayCaptures.white == [.pawn])
}

@MainActor
@Test func tappingTheSelectedPieceAgainClearsItsMoves() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine())
    try await waitUntil { isPlaying(session.state) }

    session.tap(.e2)
    #expect(session.selected == .e2)

    session.tap(.e2)

    #expect(session.selected == nil)
    #expect(session.legalTargets.isEmpty)
}

@MainActor
@Test func aRefusedMovePutsThePositionBack() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(
                recorder: recorder,
                feeds: [eventPath: events, gamePath: game],
                handler: { request in
                    if request.url?.path.contains("/move/") == true {
                        return stubResponse(400, #"{"error":"Not a legal move"}"#, for: request)
                    }
                    return stubResponse(200, "{}", for: request)
                }
            )
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine())
    try await waitUntil { isPlaying(session.state) }

    session.tap(.e2)
    session.tap(.e4)

    try await waitUntil { session.message != nil }

    #expect(session.message == "Lichess refused that move.")
    guard case .playing(let restored) = session.state else { return }
    #expect(restored.moves.isEmpty)
}

@MainActor
@Test func resignAndDrawArePosted() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(recorder: recorder, feeds: [eventPath: events, gamePath: game])
        )
    )

    session.connect(token: "lip_token", userID: "me")
    events.send(gameStartLine())
    game.send(gameFullLine(moves: "e2e4 e7e5"))
    try await waitUntil { isPlaying(session.state) }

    session.offerDraw()
    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/draw/yes" }
    }

    session.resign()
    try await waitUntil {
        recorder.requests.contains { $0.url?.path == "/api/board/game/\(gameID)/resign" }
    }
}

@MainActor
@Test func seekSendsThePoolClockAndEndsWhenTheConnectionCloses() async throws {
    let recorder = RequestRecorder()
    let session = GameSession(client: LichessClient(transport: FeedTransport(recorder: recorder)))

    session.connect(token: "lip_token", userID: "me")
    session.seek(TimeControl(pool: "10+5")!)
    #expect(isSeeking(session.state))

    try await waitUntil { recorder.requests.contains { $0.url?.path == "/api/board/seek" } }

    let request = try #require(recorder.requests.first { $0.url?.path == "/api/board/seek" })
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer lip_token")

    let fields = formFields(request)
    #expect(fields["time"] == "10")
    #expect(fields["increment"] == "5")
    #expect(fields["rated"] == "true")
    #expect(fields["variant"] == "standard")

    try await waitUntil { isIdle(session.state) }
}

@MainActor
@Test func aFriendChallengeWaitsUntilItIsDeclined() async throws {
    let recorder = RequestRecorder()
    let events = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(
                recorder: recorder,
                feeds: [eventPath: events],
                handler: { request in
                    guard request.url?.path == "/api/challenge/you" else {
                        return stubResponse(200, "{}", for: request)
                    }
                    return stubResponse(
                        200,
                        #"{"id":"ch1","url":"https://lichess.org/challenge/ch1","status":"created","destUser":{"id":"you","name":"You"}}"#,
                        for: request
                    )
                }
            )
        )
    )

    session.connect(token: "lip_token", userID: "me")
    session.challenge(username: "you", timeControl: TimeControl(pool: "10+0")!)

    try await waitUntil { isWaiting(session.state) }

    guard case .waiting(let challenge) = session.state else { return }
    #expect(challenge.id == "ch1")
    #expect(challenge.url == "https://lichess.org/challenge/ch1")

    let request = try #require(recorder.requests.first { $0.url?.path == "/api/challenge/you" })
    let fields = formFields(request)
    #expect(fields["clock.limit"] == "600")
    #expect(fields["clock.increment"] == "0")

    events.send(
        #"{"type":"challengeDeclined","challenge":{"id":"ch1","url":"https://lichess.org/challenge/ch1","status":"declined"}}"#
    )
    try await waitUntil { isIdle(session.state) }
}

@MainActor
@Test func cancellingAChallengeTellsLichess() async throws {
    let recorder = RequestRecorder()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(
                recorder: recorder,
                handler: { request in
                    guard request.url?.path == "/api/challenge/you" else {
                        return stubResponse(200, "{}", for: request)
                    }
                    return stubResponse(
                        200,
                        #"{"id":"ch1","url":"https://lichess.org/challenge/ch1","status":"created"}"#,
                        for: request
                    )
                }
            )
        )
    )

    session.connect(token: "lip_token", userID: "me")
    session.challenge(username: "you", timeControl: TimeControl(pool: "10+0")!)
    try await waitUntil { isWaiting(session.state) }

    session.cancel()

    try await waitUntil { recorder.requests.contains { $0.url?.path == "/api/challenge/ch1/cancel" } }
    #expect(isIdle(session.state))
}

@MainActor
@Test func aComputerChallengeOpensTheGameAtOnce() async throws {
    let recorder = RequestRecorder()
    let game = LineFeed()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(
                recorder: recorder,
                feeds: [gamePath: game],
                handler: { request in
                    guard request.url?.path == "/api/challenge/ai" else {
                        return stubResponse(200, "{}", for: request)
                    }
                    // The reply's "player" is the side to move, which is white in a new game.
                    return stubResponse(201, #"{"id":"\#(gameID)","fullId":"\#(gameID)wxyz","player":"white"}"#, for: request)
                }
            )
        )
    )

    session.connect(token: "lip_token", userID: "me")
    session.challengeAI(level: 3, timeControl: TimeControl(pool: "10+0")!)

    try await waitUntil { recorder.requests.contains { $0.url?.path == gamePath } }
    // The account is black here: the reply's turn color must not be taken as its side.
    game.send(gameFullLine(whiteID: "stockfish", blackID: "me"))
    try await waitUntil { isPlaying(session.state) }

    let request = try #require(recorder.requests.first { $0.url?.path == "/api/challenge/ai" })
    let fields = formFields(request)
    #expect(fields["level"] == "3")
    #expect(fields["clock.limit"] == "600")

    guard case .playing(let playing) = session.state else { return }
    #expect(playing.myColor == .black)
}

@MainActor
@Test func anOpenChallengeReturnsTheLinkToShare() async throws {
    let recorder = RequestRecorder()
    let session = GameSession(
        client: LichessClient(
            transport: FeedTransport(
                recorder: recorder,
                handler: { request in
                    guard request.url?.path == "/api/challenge/open" else {
                        return stubResponse(200, "{}", for: request)
                    }
                    return stubResponse(
                        200,
                        #"{"id":"ch2","url":"https://lichess.org/game/ch2","status":"created","urlWhite":"https://lichess.org/game/ch2?color=white"}"#,
                        for: request
                    )
                }
            )
        )
    )

    session.connect(token: "lip_token", userID: "me")
    session.openChallenge(timeControl: TimeControl(pool: "15+10")!)

    try await waitUntil { isWaiting(session.state) }

    guard case .waiting(let challenge) = session.state else { return }
    #expect(challenge.url == "https://lichess.org/game/ch2")
    #expect(challenge.urlWhite == "https://lichess.org/game/ch2?color=white")
}

@MainActor
@Test func nothingStartsWithoutAnAccount() async {
    let recorder = RequestRecorder()
    let session = GameSession(client: LichessClient(transport: FeedTransport(recorder: recorder)))

    session.seek(TimeControl(pool: "10+0")!)
    session.challenge(username: "you", timeControl: TimeControl(pool: "10+0")!)

    #expect(isIdle(session.state))
    #expect(recorder.requests.isEmpty)
}

@MainActor
@Test func timeControlsKnowWhatTheBoardAPICanSeek() {
    #expect(TimeControl(pool: "1+0")?.isSeekable == false)
    #expect(TimeControl(pool: "3+0")?.isSeekable == false)
    #expect(TimeControl(pool: "5+3")?.isSeekable == false)
    #expect(TimeControl(pool: "10+0")?.isSeekable == true)
    #expect(TimeControl(pool: "15+10")?.isSeekable == true)
    #expect(TimeControl(pool: "30+20")?.isSeekable == true)
    #expect(TimeControl(pool: "custom") == nil)
}
