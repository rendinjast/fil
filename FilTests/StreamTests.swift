import Foundation
import Testing

@testable import FilCore

private let gameStartLine = """
{"type":"gameStart","game":{"gameId":"abc12345","fullId":"abc12345wxyz","color":"white","fen":"startpos","isMyTurn":true,"opponent":{"username":"You","rating":1400}}}
"""

private let gameFullLine = """
{"type":"gameFull","id":"abc12345","variant":{"key":"standard","name":"Standard"},"clock":{"initial":600000,"increment":5000},"speed":"rapid","perf":{"name":"Rapid"},"rated":true,"createdAt":1700000000000,"white":{"id":"me","name":"Me","rating":1500},"black":{"id":"you","name":"You","rating":1400},"initialFen":"startpos","state":{"moves":"e2e4","wtime":60000,"btime":59000,"winc":5000,"binc":5000,"status":"started"}}
"""

@Test func decodesEventStreamLines() throws {
    let start = try LichessEvent.decode(gameStartLine)
    guard case .gameStart(let info) = start else {
        Issue.record("Expected a game start, got \(start)")
        return
    }
    #expect(info.gameId == "abc12345")
    #expect(info.color == "white")
    #expect(info.isMyTurn == true)
    #expect(info.opponent?.username == "You")

    let declined = try LichessEvent.decode(
        #"{"type":"challengeDeclined","challenge":{"id":"ch1","url":"https://lichess.org/challenge/ch1","status":"declined"}}"#
    )
    guard case .challengeDeclined(let challenge) = declined else {
        Issue.record("Expected a declined challenge, got \(declined)")
        return
    }
    #expect(challenge.id == "ch1")

    let unknown = try LichessEvent.decode(#"{"type":"somethingNew"}"#)
    guard case .unknown(let type) = unknown else {
        Issue.record("Expected an unknown event, got \(unknown)")
        return
    }
    #expect(type == "somethingNew")
}

@Test func decodesGameStreamLines() throws {
    let full = try GameStreamEvent.decode(gameFullLine)
    guard case .full(let game) = full else {
        Issue.record("Expected the full game, got \(full)")
        return
    }
    #expect(game.id == "abc12345")
    #expect(game.perf.name == "Rapid")
    #expect(game.state.moves == "e2e4")
    #expect(game.white.id == "me")
    #expect(game.black.name == "You")

    let state = try GameStreamEvent.decode(
        #"{"type":"gameState","moves":"e2e4 e7e5","wtime":60000,"btime":59000,"winc":5000,"binc":5000,"status":"started","bdraw":true}"#
    )
    guard case .state(let gameState) = state else {
        Issue.record("Expected a game state, got \(state)")
        return
    }
    #expect(gameState.moves == "e2e4 e7e5")
    #expect(gameState.bdraw == true)

    let chat = try GameStreamEvent.decode(
        #"{"type":"chatLine","room":"player","username":"you","text":"hi"}"#
    )
    guard case .chat(let line) = chat else {
        Issue.record("Expected a chat line, got \(chat)")
        return
    }
    #expect(line.text == "hi")

    let gone = try GameStreamEvent.decode(
        #"{"type":"opponentGone","gone":true,"claimWinInSeconds":30}"#
    )
    guard case .opponentGone(let opponent) = gone else {
        Issue.record("Expected an opponent gone event, got \(gone)")
        return
    }
    #expect(opponent.gone)
    #expect(opponent.claimWinInSeconds == 30)
}

@Test func eventStreamAsksForNDJSONWithTheToken() async throws {
    let recorder = RequestRecorder()
    let transport = StubTransport(
        recorder: recorder,
        lines: { _ in [gameStartLine] },
        handler: { request in stubResponse(200, "", for: request) }
    )
    let client = LichessClient(transport: transport)

    var events: [LichessEvent] = []
    for try await event in client.eventStream(token: "lip_token") {
        events.append(event)
    }

    #expect(events.count == 1)

    let request = try #require(recorder.requests.first)
    #expect(request.url?.path == "/api/stream/event")
    #expect(request.value(forHTTPHeaderField: "Accept") == "application/x-ndjson")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer lip_token")
}

@Test func gameStreamAsksForTheGame() async throws {
    let recorder = RequestRecorder()
    let transport = StubTransport(
        recorder: recorder,
        lines: { _ in [gameFullLine] },
        handler: { request in stubResponse(200, "", for: request) }
    )
    let client = LichessClient(transport: transport)

    var events: [GameStreamEvent] = []
    for try await event in client.gameStream(token: "lip_token", gameID: "abc12345") {
        events.append(event)
    }

    #expect(events.count == 1)

    let request = try #require(recorder.requests.first)
    #expect(request.url?.path == "/api/board/game/stream/abc12345")
    #expect(request.value(forHTTPHeaderField: "Accept") == "application/x-ndjson")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer lip_token")
}
