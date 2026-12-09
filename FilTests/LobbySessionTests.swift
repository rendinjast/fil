import Foundation
import Testing

@testable import FilCore

private let ongoingGamesJSON = """
{
  "nowPlaying": [
    {
      "gameId": "rCRw1BkO",
      "fullId": "rCRw1BkOqNcG",
      "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
      "color": "white",
      "lastMove": "e2e4",
      "speed": "bullet",
      "perf": "bullet",
      "rated": true,
      "hasMoved": true,
      "opponent": { "id": "philippe", "username": "Philippe", "rating": 1500 },
      "isMyTurn": true,
      "secondsLeft": 24
    }
  ],
  "nbMyTurn": 1
}
"""

private let finishedGamesNDJSON = """
{"id":"L07dBpjM","status":"resign","perf":"blitz","speed":"blitz","rated":true,"createdAt":1795636441790,"lastMoveAt":1795636732233,"winner":"black","players":{"white":{"user":{"name":"me","id":"me"},"rating":1500},"black":{"user":{"name":"you","id":"you"},"rating":1400}}}
"""

@MainActor
@Test func theLobbyIsIdleWithoutAnAccount() async {
    let session = LobbySession(
        client: LichessClient(transport: StubTransport { request in stubResponse(500, "", for: request) })
    )

    await session.refresh(token: nil, username: nil)

    #expect(session.state == .idle)
}

@MainActor
@Test func theLobbyLoadsOngoingAndRecentGames() async throws {
    let transport = StubTransport { request in
        switch request.url?.path {
        case "/api/account/playing":
            return stubResponse(200, ongoingGamesJSON, for: request)
        case "/api/games/user/thibault":
            return stubResponse(200, finishedGamesNDJSON, for: request)
        default:
            return stubResponse(404, "", for: request)
        }
    }
    let session = LobbySession(client: LichessClient(transport: transport))

    await session.refresh(token: "lip_token", username: "thibault")

    guard case .loaded(let ongoing, let recent) = session.state else {
        Issue.record("Expected the lobby to load, got \(session.state)")
        return
    }

    #expect(ongoing.count == 1)
    #expect(ongoing[0].opponent.username == "Philippe")
    #expect(ongoing[0].isMyTurn)
    #expect(recent.count == 1)
    #expect(recent[0].id == "L07dBpjM")
}

@MainActor
@Test func theLobbyKeepsOngoingGamesWhenTheExportFails() async throws {
    let transport = StubTransport { request in
        switch request.url?.path {
        case "/api/account/playing":
            return stubResponse(200, ongoingGamesJSON, for: request)
        default:
            return stubResponse(429, "", for: request)
        }
    }
    let session = LobbySession(client: LichessClient(transport: transport))

    await session.refresh(token: "lip_token", username: "thibault")

    guard case .loaded(let ongoing, let recent) = session.state else {
        Issue.record("Expected the lobby to load, got \(session.state)")
        return
    }

    #expect(ongoing.count == 1)
    #expect(recent.isEmpty)
}

@MainActor
@Test func theLobbyReportsAFailure() async {
    let transport = StubTransport { request in stubResponse(401, "", for: request) }
    let session = LobbySession(client: LichessClient(transport: transport))

    await session.refresh(token: "lip_token", username: "thibault")

    if case .failed(let reason) = session.state {
        #expect(reason.contains("401"))
    } else {
        Issue.record("Expected a failure, got \(session.state)")
    }
}
