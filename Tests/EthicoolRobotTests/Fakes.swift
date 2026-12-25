import Foundation
import Synchronization
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import EthicoolRobot

/// Stands in for the map server: answers from a script and records requests and waiting times.
final class FakeServer: Sendable {
    typealias Answer = @Sendable (_ body: String) throws -> (String, Int)

    private struct State {
        var bodies: [String] = []
        var pauses: [Duration] = []
    }

    private let state = Mutex(State())
    private let answer: Answer

    init(answer: @escaping Answer) { self.answer = answer }

    var bodies: [String] { state.withLock(\.bodies) }
    var pauses: [Duration] { state.withLock(\.pauses) }

    var downloader: Downloader {
        Downloader(
            send: { request in
                let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self).removingPercentEncoding ?? ""
                self.state.withLock { $0.bodies.append(body) }
                let (text, status) = try self.answer(body)
                return (Data(text.utf8), status)
            },
            sleep: { pause in self.state.withLock { $0.pauses.append(pause) } }
        )
    }
}

func makeRows(_ count: Int) -> [OSMRow] {
    (0..<count).map { OSMRow(id: "node/\($0)", latitude: 1, longitude: 2, name: "Shop \($0)", brand: nil) }
}

/// A fresh folder that is removed when the test ends.
func withTemporaryDirectory<T>(_ body: (URL) async throws -> T) async throws -> T {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    return try await body(directory)
}
