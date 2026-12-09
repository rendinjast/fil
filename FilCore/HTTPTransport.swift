import Foundation

/// Sends a request and returns the body with the HTTP status. Lets tests answer without a network.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Streams the response body line by line, for the NDJSON endpoints.
    func lines(for request: URLRequest) -> AsyncThrowingStream<String, Error>
}

public struct URLSessionTransport: HTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }

    /// Cancelling the consuming task closes the connection, which is what cancels a seek.
    public func lines(for request: URLRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        continuation.finish(throwing: URLError(.badServerResponse))
                        return
                    }

                    guard http.statusCode == 200 else {
                        // Lichess explains refusals in the body, and a stream has no other way to
                        // say why it will not open.
                        var body = Data()
                        for try await byte in bytes {
                            body.append(byte)
                            if body.count >= 2048 { break }
                        }
                        continuation.finish(
                            throwing: LichessClient.Failure.rejected(
                                LichessClient.rejection(from: body, status: http.statusCode)
                            )
                        )
                        return
                    }

                    for try await line in bytes.lines where !line.isEmpty {
                        continuation.yield(line)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
