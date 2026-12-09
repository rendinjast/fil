import Foundation
import Testing

@testable import FilCore

private let puzzleBatchJSON = """
{
  "puzzles": [
    { "game": { "id": "FIF9BikS" }, "puzzle": { "id": "8fcPS", "rating": 1080, "solution": ["g3g4"] } },
    { "game": { "id": "xCLW3AR3" }, "puzzle": { "id": "9cjJE", "rating": 1525, "solution": ["h1h2"] } }
  ]
}
"""

private let ongoingGamesJSON = """
{
  "nowPlaying": [
    {
      "gameId": "rCRw1BkO",
      "fullId": "rCRw1BkOqNcG",
      "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
      "color": "white",
      "lastMove": "e2e4",
      "source": "lobby",
      "status": { "id": 20, "name": "started" },
      "variant": { "key": "standard", "name": "Standard" },
      "speed": "bullet",
      "perf": "bullet",
      "rated": true,
      "hasMoved": true,
      "opponent": { "id": "philippe", "username": "Philippe", "rating": 1500, "ratingDiff": -12 },
      "isMyTurn": true,
      "secondsLeft": 24
    }
  ],
  "nbMyTurn": 1
}
"""

private let finishedGamesNDJSON = """
{"id":"L07dBpjM","status":"resign","perf":"blitz","speed":"blitz","rated":true,"createdAt":1795636441790,"lastMoveAt":1795636732233,"winner":"black","variant":"standard","players":{"white":{"user":{"name":"Budanov_Aleksandr","id":"budanov_aleksandr"},"rating":2300,"ratingDiff":0},"black":{"user":{"name":"DrNykterstein","id":"drnykterstein"},"rating":3195,"ratingDiff":1}}}
{"id":"AbCdEfGh","status":"mate","perf":"rapid","speed":"rapid","rated":true,"createdAt":1795636000000,"lastMoveAt":1795636400000,"winner":"white","variant":"standard","players":{"white":{"user":{"name":"me","id":"me"},"rating":1500},"black":{"rating":1400,"ai":1}}}
"""

@Test func namesTheAppOnEveryRequest() async throws {
    let recorder = RequestRecorder()
    let transport = StubTransport(recorder: recorder) { request in
        stubResponse(200, dailyPuzzleJSON, for: request)
    }
    let client = LichessClient(transport: transport, userAgent: "Fil/9.9 (macOS)")

    _ = try await client.dailyPuzzle()

    let request = try #require(recorder.requests.first)
    #expect(request.value(forHTTPHeaderField: "User-Agent") == "Fil/9.9 (macOS)")
}

@Test func asksForABatchOfPuzzlesForTheAccount() async throws {
    let recorder = RequestRecorder()
    let transport = StubTransport(recorder: recorder) { request in
        stubResponse(200, puzzleBatchJSON, for: request)
    }
    let client = LichessClient(transport: transport)

    let ids = try await client.puzzleBatch(token: "lip_token")

    #expect(ids == ["8fcPS", "9cjJE"])

    let request = try #require(recorder.requests.first)
    #expect(request.url?.path == "/api/puzzle/batch/mix")
    #expect(request.url?.query == "nb=3")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer lip_token")
}

@Test func fetchesABatchWithoutATokenWhenLoggedOut() async throws {
    let recorder = RequestRecorder()
    let transport = StubTransport(recorder: recorder) { request in
        stubResponse(200, puzzleBatchJSON, for: request)
    }
    let client = LichessClient(transport: transport)

    _ = try await client.puzzleBatch(token: nil)

    let request = try #require(recorder.requests.first)
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
}

@Test func fetchesOnePuzzleWithItsPosition() async throws {
    let recorder = RequestRecorder()
    let transport = StubTransport(recorder: recorder) { request in
        stubResponse(200, dailyPuzzleJSON, for: request)
    }
    let client = LichessClient(transport: transport)

    let puzzle = try await client.puzzle(id: "DNaRN")

    #expect(puzzle.fen == "5k2/R2B4/1R1p4/3Pp3/4bp2/3r4/P4Pr1/5K2 b - - 0 1")
    #expect(recorder.requests.first?.url?.path == "/api/puzzle/DNaRN")
}

@Test func decodesOngoingGames() async throws {
    let recorder = RequestRecorder()
    let transport = StubTransport(recorder: recorder) { request in
        stubResponse(200, ongoingGamesJSON, for: request)
    }
    let client = LichessClient(transport: transport)

    let games = try await client.ongoingGames(token: "lip_token")

    #expect(games.nbMyTurn == 1)
    #expect(games.nowPlaying.count == 1)

    let game = try #require(games.nowPlaying.first)
    #expect(game.gameId == "rCRw1BkO")
    #expect(game.opponent.username == "Philippe")
    #expect(game.opponent.rating == 1500)
    #expect(game.opponent.ai == nil)
    #expect(game.isMyTurn)
    #expect(game.secondsLeft == 24)
    #expect(game.perf == "bullet")

    let request = try #require(recorder.requests.first)
    #expect(request.url?.path == "/api/account/playing")
    #expect(request.url?.query == "nb=9")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer lip_token")
}

@Test func decodesFinishedGamesFromNDJSON() async throws {
    let recorder = RequestRecorder()
    let transport = StubTransport(recorder: recorder) { request in
        stubResponse(200, finishedGamesNDJSON, for: request)
    }
    let client = LichessClient(transport: transport)

    let games = try await client.recentGames(username: "thibault", limit: 2)

    #expect(games.count == 2)
    #expect(games[0].id == "L07dBpjM")
    #expect(games[0].winner == "black")
    #expect(games[0].players.white.user?.name == "Budanov_Aleksandr")
    #expect(games[0].players.black.ratingDiff == 1)
    #expect(games[0].lastMoveAt == 1_795_636_732_233)

    // The second game is against the computer, so that side has no user.
    #expect(games[1].players.black.user == nil)
    #expect(games[1].players.black.rating == 1400)

    let request = try #require(recorder.requests.first)
    #expect(request.url?.path == "/api/games/user/thibault")
    #expect(request.url?.query == "max=2")
    #expect(request.value(forHTTPHeaderField: "Accept") == "application/x-ndjson")
}
