import Foundation
import Testing
@testable import EthicoolRobot

struct SnapshotStoreTests {
    @Test func savedRowsSurviveARoundTrip() async throws {
        try await withTemporaryDirectory { directory in
            let rows = [
                OSMRow(id: "node/1", latitude: 48.1283836, longitude: -11.5975288, name: "古着屋", brand: "Q1"),
                OSMRow(id: "way/2", latitude: 0, longitude: 180, name: nil, brand: nil)
            ]
            let store = SnapshotStore(directory: directory.appending(path: "new"))
            try store.save(rows, for: .organic, date: "2026-12-25")
            try store.save([], for: .vegan, date: "2026-12-26")

            #expect(try store.load(.organic) == Snapshot(rows: rows, date: "2026-12-25"))
            #expect(try store.load(.vegan) == Snapshot(rows: [], date: "2026-12-26"))
            #expect(try store.load(.charity) == nil)
        }
    }

    @Test func aDeletedFileCountsAsNeverLoaded() async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)
            try store.save(makeRows(1), for: .organic, date: "2026-12-25")
            try FileManager.default.removeItem(at: directory.appending(path: "organic.tsv"))

            #expect(try store.load(.organic) == nil)
        }
    }
}
