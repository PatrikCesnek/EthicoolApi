import Foundation
import Synchronization
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import EthicoolRobot

/// Plays the Worker, the private review repository, OpenStreetMap and the linked websites.
private final class FakeWorld: Sendable {
    struct State {
        var suggestions: [Suggestion] = []
        /// Suggestion number and the label Patrik set.
        var reviews: [Int: String?] = [:]
        var knownPlaces = ["node/1", "node/2", "way/3"]
        var unnamedPlaces: [String] = []
        var restrictedPlaces: [String] = []
        var linkStatus = 200
        var workerStatus = 200
        var reviewStatus = 201
        var created: [[String: String]] = []
        var checkedLinks: [String] = []
        var authorizations: [String: String] = [:]
    }

    private let state: Mutex<State>

    init(_ state: State) { self.state = Mutex(state) }

    var created: [[String: String]] { state.withLock(\.created) }
    var checkedLinks: [String] { state.withLock(\.checkedLinks) }
    var authorizations: [String: String] { state.withLock(\.authorizations) }

    @Sendable func send(_ request: URLRequest) async throws -> (Data, Int) {
        try state.withLock { state in
            let host = request.url?.host() ?? ""
            state.authorizations[host] = request.value(forHTTPHeaderField: "Authorization")
            switch host {
            case "worker.test": return (try JSONEncoder().encode(["suggestions": state.suggestions]), state.workerStatus)
            case "api.github.com": return try review(request, &state)
            case "overpass-api.de": return (Data(map(request, state).utf8), 200)
            default:
                state.checkedLinks.append(request.url?.absoluteString ?? "")
                return (Data(), state.linkStatus)
            }
        }
    }

    private func review(_ request: URLRequest, _ state: inout State) throws -> (Data, Int) {
        if request.httpMethod == "POST" {
            let issue = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            state.created.append(["title": issue?["title"] as? String ?? "", "body": issue?["body"] as? String ?? ""])
            return (Data("{}".utf8), state.reviewStatus)
        }
        guard request.url?.query()?.contains("page=1&") == true else { return (Data("[]".utf8), 200) }
        let issues = state.reviews.map { id, label in
            ["title": "Something [\(id)]", "labels": (["suggestion"] + [label].compactMap(\.self)).map { ["name": $0] }] as [String: Any]
        }
        return (try JSONSerialization.data(withJSONObject: issues), 200)
    }

    private func map(_ request: URLRequest, _ state: State) -> String {
        let query = String(decoding: request.httpBody ?? Data(), as: UTF8.self).removingPercentEncoding ?? ""
        if query.contains("area[") {
            let areas = RestrictedCountries.all.map { "area\t36\t\t\($0)" }
            let inside = state.restrictedPlaces.map { $0.replacing("/", with: "\t") + "\t\t" }
            return (["@type\t@id\t@count\tISO3166-1"] + areas + inside + ["count\t0\t\(inside.count)\t"]).joined(separator: "\n") + "\n"
        }
        let asked = state.knownPlaces.filter { place in
            let parts = place.split(separator: "/")
            let list = query.split(separator: "\(parts[0])(id:").dropFirst().first?.prefix { $0 != ")" } ?? ""
            return list.split(separator: ",").contains(parts[1])
        }
        return OverpassTable.text(from: asked.map {
            OSMRow(id: $0, latitude: 48.1, longitude: 17.1, name: state.unnamedPlaces.contains($0) ? nil : "Shop \($0)", brand: nil)
        })
    }
}

struct SuggestionCollectorTests {
    private func suggestion(
        _ id: Int, place: String = "node/1", value: String = "locallyOwned", confirmations: Int = 1, link: String? = "https://example.org/a"
    ) -> Suggestion {
        Suggestion(id: id, place: place, value: value, confirmations: confirmations, date: "2026-12-20", link: link)
    }

    private func typed(_ id: Int, name: String = "New Shop", value: String = "locallyOwned", confirmations: Int = 9) -> Suggestion {
        Suggestion(
            id: id, place: "typed/48.1000_17.1000", name: name, lat: 48.1, lon: 17.1,
            value: value, confirmations: confirmations, date: "2026-12-20", link: "https://example.org/a"
        )
    }

    private func collect(_ world: FakeWorld, previous: [CommunityEntry] = []) async throws -> [CommunityEntry] {
        let collector = SuggestionCollector(
            access: .init(
                suggestions: try #require(URL(string: "https://worker.test/v1/suggestions")),
                robotKey: "robot key", reviewRepository: "patrik/review", reviewToken: "review token"
            ),
            catalog: try Fixtures.catalog(),
            send: world.send,
            downloader: Downloader(send: world.send, sleep: { _ in })
        )
        return try await collector.collect(previous: previous)
    }

    private func world(_ suggestions: [Suggestion], _ change: (inout FakeWorld.State) -> Void = { _ in }) -> FakeWorld {
        var state = FakeWorld.State(suggestions: suggestions)
        change(&state)
        return FakeWorld(state)
    }

    @Test func threeConfirmationsPublish() async throws {
        let entries = try await collect(world([suggestion(1, confirmations: 3), suggestion(2, place: "way/3", confirmations: 2)]))

        #expect(entries.map(\.id) == [1, 2])
        #expect(entries.map(\.isPublished) == [true, false])
    }

    @Test func nameAndPositionComeFromOpenStreetMap() async throws {
        let entry = try #require(try await collect(world([suggestion(1)])).first)

        #expect(entry.name == "Shop node/1")
        #expect(entry.lat == 48.1)
    }

    @Test func approvalPublishesAndRejectionHidesForGood() async throws {
        let entries = try await collect(world([suggestion(1), suggestion(2, place: "node/2", confirmations: 100)]) {
            $0.reviews = [1: "approved", 2: "rejected"]
        })

        #expect(entries.map(\.id) == [1])
        #expect(entries.map(\.isPublished) == [true])
    }

    @Test(arguments: ["lgbtqWelcoming", "againstDiscrimination"])
    func sensitiveValuesStayPrivateUntilApproved(value: String) async throws {
        let waiting = world([suggestion(1, value: value, confirmations: 100)])
        #expect(try await collect(waiting).isEmpty)
        #expect(waiting.created.count == 1)

        let approved = world([suggestion(1, value: value)]) { $0.reviews = [1: "approved"] }
        #expect(try await collect(approved).map(\.isPublished) == [true])
    }

    @Test func typedPlacesStayPrivateUntilApproved() async throws {
        #expect(try await collect(world([typed(1)])).isEmpty)

        let entry = try #require(try await collect(world([typed(1)]) { $0.reviews = [1: "approved"] }).first)
        #expect(entry.name == "New Shop")
        #expect(entry.isPublished)
    }

    @Test func approvalCannotPublishInARestrictedCountry() async throws {
        let world = world([
            suggestion(1, value: "lgbtqWelcoming"), suggestion(2, value: "handmade", confirmations: 3),
            suggestion(3, place: "node/2", value: "lgbtqWelcoming")
        ]) {
            $0.reviews = [1: "approved", 3: "approved"]
            $0.restrictedPlaces = ["node/1"]
        }

        #expect(try await collect(world).map(\.id) == [2, 3])
    }

    @Test func restrictedSuggestionsNeverReachTheReview() async throws {
        let world = world([suggestion(1, value: "lgbtqWelcoming")]) { $0.restrictedPlaces = ["node/1"] }

        #expect(try await collect(world).isEmpty)
        #expect(world.created.isEmpty)
    }

    @Test func aTypedPlaceNeverCarriesASensitiveValue() async throws {
        let world = world([typed(1, value: "lgbtqWelcoming")]) { $0.reviews = [1: "approved"] }

        #expect(try await collect(world).isEmpty)
    }

    @Test func missingAndUnnamedPlacesAreIgnored() async throws {
        let world = world([suggestion(1, place: "node/404", confirmations: 5), suggestion(2, place: "node/2", confirmations: 5)]) {
            $0.unnamedPlaces = ["node/2"]
        }

        #expect(try await collect(world).isEmpty)
        #expect(world.created.isEmpty)
    }

    @Test(arguments: [(404, 0), (410, 0), (200, 1), (403, 1), (500, 1)])
    func onlyLinksThatAreGoneCountAsBroken(status: Int, published: Int) async throws {
        let world = world([suggestion(1, confirmations: 3)]) { $0.linkStatus = status }

        #expect(try await collect(world).count == published)
    }

    @Test func knownEntriesAreNotCheckedAgain() async throws {
        let first = world([suggestion(1, confirmations: 3)])
        let entries = try await collect(first)
        let second = world([suggestion(1, confirmations: 3)])

        #expect(try await collect(second, previous: entries) == entries)
        #expect(first.checkedLinks == ["https://example.org/a"])
        #expect(second.checkedLinks.isEmpty)
    }

    @Test func eachSuggestionGetsOneReview() async throws {
        let world = world([suggestion(1), suggestion(2, place: "node/2")]) { $0.reviews = [1: nil] }
        _ = try await collect(world)

        #expect(world.created.map { $0["title"] } == ["Locally owned: Shop node/2 [2]"])
        #expect(world.created.first?["body"]?.contains("https://www.openstreetmap.org/node/2") == true)
    }

    @Test func aReviewCannotMentionPeopleOrFakeAnotherNumber() async throws {
        let world = world([typed(1, name: "@someone `code` [99]\\n# Title")])
        _ = try await collect(world)
        let review = try #require(world.created.first)

        #expect(review["title"]?.hasSuffix(" [1]") == true)
        #expect(review["body"]?.contains("`@someone code [99]") == true)
    }

    @Test func atMostFiftyReviewsAtOnceAndTheMostConfirmedFirst() async throws {
        let world = world((1...60).map { suggestion($0, value: $0.isMultiple(of: 2) ? "handmade" : "locallyOwned", confirmations: $0) })
        _ = try await collect(world)

        #expect(world.created.count == 50)
        #expect(world.created.first?["title"]?.hasSuffix("[60]") == true)
    }

    @Test func nonsenseFromTheServerIsIgnored() async throws {
        let world = world([
            suggestion(1, value: "fastFashion", confirmations: 9), suggestion(2, value: "nonsense", confirmations: 9),
            suggestion(3, place: "node/1);out;", confirmations: 9), suggestion(4, confirmations: 9, link: "http://example.org"),
            suggestion(5, confirmations: 9, link: nil), suggestion(6, value: "wheelchair", confirmations: 9, link: nil)
        ])

        #expect(try await collect(world).map(\.id) == [6])
    }

    @Test func problemsAreReportedInsteadOfPublishingLess() async throws {
        await #expect(throws: DownloadError.status(503)) { try await collect(world([suggestion(1)]) { $0.workerStatus = 503 }) }
        await #expect(throws: DownloadError.status(401)) { try await collect(world([suggestion(1)]) { $0.reviewStatus = 401 }) }
    }

    @Test func everyServerGetsOnlyItsOwnKey() async throws {
        let world = world([suggestion(1, confirmations: 3)])
        _ = try await collect(world)

        #expect(world.authorizations == ["worker.test": "Bearer robot key", "api.github.com": "Bearer review token"])
    }

    @Test func noSuggestionsNeedNoMap() async throws {
        #expect(try await collect(world([])).isEmpty)
    }
}
