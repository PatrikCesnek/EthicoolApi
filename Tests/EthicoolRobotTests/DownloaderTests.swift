import Foundation
import Synchronization
import Testing
@testable import EthicoolRobot

struct DownloaderTests {
    @Test func retriesABusyServerWithGrowingPauses() async throws {
        let calls = Mutex(0)
        let server = FakeServer { _ in
            let call = calls.withLock { $0 += 1; return $0 }
            return call < 3 ? ("busy", 502) : ("table", 200)
        }

        #expect(try await server.downloader.table(query: "a&b=c") == "table")
        #expect(server.pauses == [.seconds(30), .seconds(60)])
        #expect(server.bodies == Array(repeating: "data=a&b=c", count: 3))
    }

    @Test func retriesNetworkErrorsAndGivesUpAfterFourAttempts() async {
        let server = FakeServer { _ in throw URLError(.timedOut) }

        await #expect(throws: URLError.self) { try await server.downloader.table(query: "q") }
        #expect(server.bodies.count == 4)
        #expect(server.pauses == [.seconds(30), .seconds(60), .seconds(120)])
    }

    @Test func reportsTheStatusOfARefusedRequest() async {
        let server = FakeServer { _ in ("busy", 429) }

        await #expect(throws: DownloadError.status(429)) { try await server.downloader.table(query: "q") }
    }
}
