import Foundation
import Testing
@testable import EthicoolRobot

struct RefreshTests {
    private let today = "2026-12-25"

    private func refresh(_ server: FakeServer, _ store: SnapshotStore) -> Refresh {
        Refresh(downloader: server.downloader, store: store, brands: [])
    }

    private func server(returning rows: [OSMRow]) -> FakeServer {
        FakeServer { _ in (OverpassTable.text(from: rows), 200) }
    }

    /// Saves one row for every category, all on the same day.
    private func fill(_ store: SnapshotStore, date: String) throws {
        for category in PlaceCategory.allCases { try store.save(makeRows(1), for: category, date: date) }
    }

    @Test func firstDownloadNeedsNoOldData() async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)
            try await refresh(server(returning: makeRows(3)), store).refresh(.organic, today: today)

            #expect(try store.load(.organic) == Snapshot(rows: makeRows(3), date: today))
        }
    }

    @Test func aCutOffAnswerKeepsTheOldData() async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)
            let old = Snapshot(rows: makeRows(3), date: "2026-12-01")
            try store.save(old.rows, for: .organic, date: old.date)
            let cutOff = OverpassTable.text(from: makeRows(3)).split(separator: "\n")
                .filter { !$0.contains("Shop 2") }.joined(separator: "\n")

            await #expect(throws: OverpassError.incomplete(expected: 3, received: 2)) {
                try await refresh(FakeServer { _ in (cutOff, 200) }, store).refresh(.organic, today: today)
            }
            #expect(try store.load(.organic) == old)
        }
    }

    @Test func refusesDataThatShrankTooMuch() async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)
            try store.save(makeRows(100), for: .organic, date: "2026-12-01")

            await #expect(throws: RefreshError.shrank(from: 100, to: 79)) {
                try await refresh(server(returning: makeRows(79)), store).refresh(.organic, today: today)
            }
            #expect(try store.load(.organic)?.rows.count == 100)

            try await refresh(server(returning: makeRows(80)), store).refresh(.organic, today: today)
            #expect(try store.load(.organic)?.rows.count == 80)
        }
    }

    @Test func refreshesNeverLoadedThenOldestFirst() async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)
            try fill(store, date: "2026-12-20")
            try store.save(makeRows(1), for: .vegan, date: "2026-12-10")
            try FileManager.default.removeItem(at: directory.appending(path: "charity.tsv"))
            let refresh = refresh(server(returning: makeRows(1)), store)

            #expect(try await refresh.refreshOldest(today: today) == .charity)
            #expect(try await refresh.refreshOldest(today: today) == .vegan)
        }
    }

    @Test func aFailingCategoryDoesNotBlockTheNext() async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)
            try fill(store, date: "2026-12-20")
            try store.save(makeRows(1), for: .fairTrade, date: "2026-12-01")
            try store.save(makeRows(1), for: .vegan, date: "2026-12-02")
            let server = FakeServer { body in
                body.contains("fair_trade") ? ("busy", 502) : (OverpassTable.text(from: makeRows(1)), 200)
            }

            #expect(try await refresh(server, store).refreshOldest(today: today) == .vegan)
            #expect(try store.load(.fairTrade)?.date == "2026-12-01")
        }
    }

    @Test func manyFailingCategoriesDoNotStopTheOthers() async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)
            try fill(store, date: "2026-12-20")
            for category in [PlaceCategory.organic, .fairTrade, .vegan] {
                try store.save(makeRows(1), for: category, date: "2026-12-01")
            }
            let server = FakeServer { body in
                let fails = ["organic", "fair_trade", "vegan"].contains { body.contains($0) }
                return fails ? ("busy", 502) : (OverpassTable.text(from: makeRows(1)), 200)
            }

            var refreshed: Set<PlaceCategory> = []
            for day in 10...31 {
                if let category = try? await refresh(server, store).refreshOldest(today: "2027-01-\(day)") {
                    refreshed.insert(category)
                }
            }

            #expect(refreshed == Set(PlaceCategory.allCases).subtracting([.organic, .fairTrade, .vegan]))
        }
    }

    @Test func placesInExcludedCountriesAreNeverSaved() async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)
            let server = FakeServer { body in
                body.contains("area[") ? (Self.excluded(["RU", "UG"]), 200) : (OverpassTable.text(from: makeRows(3)), 200)
            }
            try await excluding(["UG", "RU"], server, store).refresh(.lgbtqWelcoming, today: today)

            #expect(try store.load(.lgbtqWelcoming)?.rows.map(\.id) == ["node/0", "node/2"])
        }
    }

    @Test func aCountryTheServerDoesNotKnowStopsTheRefresh() async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)
            let server = FakeServer { body in
                body.contains("area[") ? (Self.excluded(["RU"]), 200) : (OverpassTable.text(from: makeRows(3)), 200)
            }

            await #expect(throws: OverpassError.unknownCountries(["UG"])) {
                try await excluding(["UG", "RU"], server, store).refresh(.lgbtqWelcoming, today: today)
            }
            let saved = try store.load(.lgbtqWelcoming)
            #expect(saved == nil)
        }
    }

    @Test(arguments: RestrictedCountries.all)
    func oneMissingCountryIsEnoughToRefuseTheDownload(country: String) async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)
            let others = RestrictedCountries.all.filter { $0 != country }
            let server = FakeServer { body in
                body.contains("area[") ? (Self.excluded(others), 200) : (OverpassTable.text(from: makeRows(3)), 200)
            }

            await #expect(throws: OverpassError.unknownCountries([country])) {
                try await excluding(RestrictedCountries.all, server, store).refresh(.lgbtqWelcoming, today: today)
            }
            #expect(server.bodies.last?.contains(country) == true)
            let saved = try store.load(.lgbtqWelcoming)
            #expect(saved == nil)
        }
    }

    /// The server's answer when `node/1` lies in one of the countries.
    private static func excluded(_ countries: [String]) -> String {
        (["@type\t@id\t@count\tISO3166-1"] + countries.map { "area\t36\t\t\($0)" } + ["node\t1\t\t", "count\t0\t1\t"])
            .joined(separator: "\n") + "\n"
    }

    private func excluding(_ countries: [String], _ server: FakeServer, _ store: SnapshotStore) -> Refresh {
        Refresh(downloader: server.downloader, store: store, brands: [], excludedCountries: [.lgbtqWelcoming: countries])
    }

    @Test func refusesAnEmptyDownload() async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)

            await #expect(throws: RefreshError.empty) {
                try await refresh(server(returning: []), store).refresh(.organic, today: today)
            }
            let saved = try store.load(.organic)
            #expect(saved == nil)
        }
    }

    @Test func givesUpAfterThreeCategories() async throws {
        try await withTemporaryDirectory { directory in
            let server = FakeServer { _ in ("busy", 502) }

            await #expect(throws: DownloadError.status(502)) {
                try await refresh(server, SnapshotStore(directory: directory)).refreshOldest(today: today)
            }
            #expect(server.bodies.count == 12)
        }
    }

    @Test func refreshAllContinuesAfterAFailure() async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)
            let server = FakeServer { body in
                body.contains("fair_trade") ? ("<html>", 200) : (OverpassTable.text(from: makeRows(1)), 200)
            }

            let failures = await refresh(server, store).refreshAll(today: today)
            let missing = try PlaceCategory.allCases.filter { try store.load($0) == nil }

            #expect(Array(failures.keys) == [.fairTrade])
            #expect(missing == [.fairTrade])
            #expect(server.pauses == Array(repeating: .seconds(30), count: PlaceCategory.allCases.count - 1))
        }
    }

    @Test func reportsCategoriesOlderThanTheLimit() async throws {
        try await withTemporaryDirectory { directory in
            let store = SnapshotStore(directory: directory)
            try fill(store, date: "2026-12-04")
            try store.save(makeRows(1), for: .vegan, date: "2026-12-03")
            try FileManager.default.removeItem(at: directory.appending(path: "charity.tsv"))

            let outdated = try refresh(server(returning: []), store).outdated(today: today, limitInDays: 21)

            #expect(outdated == [.charity, .vegan])
        }
    }
}
