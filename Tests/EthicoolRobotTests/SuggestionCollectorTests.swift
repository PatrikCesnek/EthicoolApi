import Foundation
import Synchronization
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import EthicoolRobot

/// Plays the Worker, the private review repository, OpenStreetMap and the linked websites.
private final class FakeWorld: Sendable {
    struct Review {
        var body: String
        var labels: [String] = ["suggestion"]
        var title = "Changed by hand"
    }

    struct State {
        var suggestions: [Suggestion] = []
        var reviews: [Review] = []
        var knownPlaces = ["node/1", "node/2", "way/3", "relation/4"]
        var names: [String: String] = [:]
        var unnamedPlaces: [String] = []
        /// Where a place lies. Everything else is in Slovakia.
        var countries: [String: String] = [:]
        var linkStatus = 200
        var workerStatus = 200
        /// Answers for new reviews, one after another. The last one is repeated.
        var reviewStatus = [201]
        var isReviewPrivate = true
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
            let status = state.reviewStatus.count > 1 ? state.reviewStatus.removeFirst() : state.reviewStatus[0]
            let issue = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            if status == 201 {
                state.created.append(["title": issue?["title"] as? String ?? "", "body": issue?["body"] as? String ?? ""])
            }
            return (Data("{}".utf8), status)
        }
        guard request.url?.path().hasSuffix("/issues") == true else {
            return (Data(#"{"private":\#(state.isReviewPrivate)}"#.utf8), 200)
        }
        let query = request.url?.query() ?? ""
        guard query.contains("page=1&") else { return (Data("[]".utf8), 200) }
        let shown = state.reviews.filter { !query.contains("labels=") || $0.labels.contains("suggestion") }
        let issues = shown.map { ["title": $0.title, "body": $0.body, "labels": $0.labels.map { ["name": $0] }] as [String: Any] }
        return (try JSONSerialization.data(withJSONObject: issues), 200)
    }

    /// Answers only what the query really asks for, so a wrong query fails a test.
    private func map(_ request: URLRequest, _ state: State) -> String {
        let query = String(decoding: request.httpBody ?? Data(), as: UTF8.self).removingPercentEncoding ?? ""
        let asked = state.knownPlaces.filter { place in
            let parts = place.split(separator: "/")
            let list = query.split(separator: "\(parts[0])(id:").dropFirst().first?.prefix { $0 != ")" } ?? ""
            return list.split(separator: ",").contains(parts[1])
        }
        if query.contains("area[") {
            let codes = query.firstMatch(of: /"\^\(([A-Z|]+)\)\$"/).map { $0.1.split(separator: "|").map(String.init) } ?? []
            let isLimited = query.contains("nwr.p(area.c)")
            let inside = asked.filter { !isLimited || codes.contains(state.countries[$0] ?? "SK") }.map { $0.replacing("/", with: "\t") + "\t\t" }
            return (["@type\t@id\t@count\tISO3166-1"] + codes.map { "area\t36\t\t\($0)" } + inside + ["count\t0\t\(inside.count)\t"])
                .joined(separator: "\n") + "\n"
        }
        return OverpassTable.text(from: asked.map {
            let name = state.unnamedPlaces.contains($0) ? nil : state.names[$0] ?? "Shop \($0)"
            return OSMRow(id: $0, latitude: 48.1, longitude: 17.1, name: name, brand: nil)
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

    /// An issue as the robot itself writes it.
    private func review(_ suggestion: Suggestion, _ labels: String...) -> FakeWorld.Review {
        FakeWorld.Review(body: "Some text\n\(ReviewBoard.Key(suggestion).marker)", labels: ["suggestion"] + labels)
    }

    private func collect(_ world: FakeWorld, previous: [CommunityEntry] = []) async throws -> [CommunityEntry] {
        try await result(world, previous: previous).entries
    }

    private func result(_ world: FakeWorld, previous: [CommunityEntry] = []) async throws -> SuggestionCollector.Result {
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
        let (first, second) = (suggestion(1), suggestion(2, place: "node/2", confirmations: 100))
        let entries = try await collect(world([first, second]) {
            $0.reviews = [review(first, "approved"), review(second, "rejected")]
        })

        #expect(entries.map(\.id) == [1])
        #expect(entries.map(\.isPublished) == [true])
    }

    @Test func aDecisionBelongsToThePlaceAndNotToANumber() async throws {
        // The database was made anew, so number 1 now means something else.
        let old = review(suggestion(1, value: "handmade"), "approved")
        let sensitive = suggestion(1, place: "node/2", value: "lgbtqWelcoming")

        #expect(try await collect(world([sensitive]) { $0.reviews = [old] }).isEmpty)
    }

    @Test func approvalDoesNotCoverAnotherLinkOrName() async throws {
        let seen = review(suggestion(1, value: "lgbtqWelcoming", link: "https://seen.org"), "approved")
        #expect(try await collect(world([suggestion(1, value: "lgbtqWelcoming", link: "https://other.org")]) { $0.reviews = [seen] }).isEmpty)

        let name = review(typed(1, name: "Seen"), "approved")
        #expect(try await collect(world([typed(1, name: "Other")]) { $0.reviews = [name] }).isEmpty)
    }

    @Test func rejectionStaysWhateverHappensToTheIssue() async throws {
        let bad = suggestion(1, confirmations: 50)
        var withoutLabel = review(bad, "rejected")
        withoutLabel.labels = ["rejected"]
        let changes = [
            [withoutLabel], [review(bad, "rejected"), review(bad)], [review(bad, "approved", "rejected")],
            [review(bad, "rejected"), review(bad, "approved")]
        ]
        for reviews in changes {
            #expect(try await collect(world([bad]) { $0.reviews = reviews }).isEmpty)
        }
        let otherLink = suggestion(9, confirmations: 50, link: "https://new.org")
        #expect(try await collect(world([otherLink]) { $0.reviews = [review(bad, "rejected")] }).isEmpty)
    }

    @Test(arguments: ["lgbtqWelcoming", "againstDiscrimination"])
    func sensitiveValuesStayPrivateUntilApproved(value: String) async throws {
        let sensitive = suggestion(1, value: value, confirmations: 100)
        let waiting = world([sensitive])
        #expect(try await collect(waiting).isEmpty)
        #expect(waiting.created.count == 1)

        #expect(try await collect(world([sensitive]) { $0.reviews = [review(sensitive, "approved")] }).map(\.isPublished) == [true])
    }

    @Test func typedPlacesStayPrivateUntilApproved() async throws {
        #expect(try await collect(world([typed(1)])).isEmpty)

        let entry = try #require(try await collect(world([typed(1)]) { $0.reviews = [review(typed(1), "approved")] }).first)
        #expect(entry.name == "New Shop")
        #expect(entry.isPublished)
    }

    @Test(arguments: ["node/1", "way/3", "relation/4"], ["lgbtqWelcoming", "againstDiscrimination"])
    func approvalCannotPublishInARestrictedCountry(place: String, value: String) async throws {
        let sensitive = suggestion(1, place: place, value: value)
        let safe = suggestion(3, place: "node/2", value: value)
        let world = world([sensitive, suggestion(2, place: place, value: "handmade", confirmations: 3), safe]) {
            $0.reviews = [review(sensitive, "approved"), review(safe, "approved")]
            $0.countries = [place: "UG"]
        }

        #expect(try await collect(world).map(\.id) == [2, 3])
    }

    @Test(arguments: RestrictedCountries.all)
    func restrictedSuggestionsNeverReachTheReview(country: String) async throws {
        let world = world([suggestion(1, value: "lgbtqWelcoming")]) { $0.countries = ["node/1": country] }

        #expect(try await collect(world).isEmpty)
        #expect(world.created.isEmpty)
    }

    @Test(arguments: ["lgbtqWelcoming", "againstDiscrimination"])
    func aTypedPlaceNeverCarriesASensitiveValue(value: String) async throws {
        let sensitive = typed(1, value: value)

        #expect(try await collect(world([sensitive]) { $0.reviews = [review(sensitive, "approved")] }).isEmpty)
    }

    @Test func aLinkIsPublicOnlyAsFarAsSomebodyCheckedIt() async throws {
        let open = suggestion(1, link: "https://example.org/the-owner-is")
        let confirmed = suggestion(2, place: "node/2", confirmations: 3, link: "https://example.org/the-owner-is?x=1#y")
        let approved = suggestion(3, place: "way/3", link: "https://example.org/about")
        let entries = try await collect(world([open, confirmed, approved]) { $0.reviews = [review(approved, "approved")] })

        #expect(entries.map(\.link?.absoluteString) == [nil, "https://example.org/", "https://example.org/about"])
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
        let world = world([suggestion(1), suggestion(2, place: "node/2")]) { $0.reviews = [review(suggestion(1))] }
        _ = try await collect(world)

        #expect(world.created.map { $0["title"] } == ["Locally owned: Shop node/2"])
        #expect(world.created.first?["body"]?.contains("https://www.openstreetmap.org/node/2") == true)
    }

    @Test func theRobotRecognisesItsOwnReviews() async throws {
        let first = world([typed(1, name: "Ünï--> `x`")])
        _ = try await collect(first)
        let body = try #require(first.created.first?["body"])
        let second = world([typed(1, name: "Ünï--> `x`")]) { $0.reviews = [.init(body: body, labels: ["approved"])] }

        #expect(try await collect(second).count == 1)
        #expect(second.created.isEmpty)
    }

    @Test func aReviewCannotMentionPeople() async throws {
        let world = world([typed(1, name: "@someone `code` # Title")])
        _ = try await collect(world)

        #expect(world.created.first?["body"]?.contains("`@someone code # Title`") == true)
    }

    @Test func sensitiveReviewsComeWithAWarning() async throws {
        let world = world([suggestion(1, value: "lgbtqWelcoming"), suggestion(2, place: "node/2")])
        _ = try await collect(world)

        #expect(world.created.map { $0["body"]?.contains("Could this put somebody in danger?") } == [true, false])
    }

    @Test func aVeryLongNameDoesNotStopTheOthers() async throws {
        let world = world([suggestion(1)]) { $0.names = ["node/1": String(repeating: "a", count: 255)] }
        _ = try await collect(world)

        #expect((world.created.first?["title"]?.count ?? 0) < 200)
    }

    @Test func whatNeedsPatrikComesFirstAndAtMostFiftyAtOnce() async throws {
        let many = (1...30).flatMap { number in
            [suggestion(number, place: "node/1", value: "handmade", confirmations: number),
             suggestion(number + 100, place: "node/2", value: "locallyOwned", confirmations: 1)]
        }
        let world = world(many + [suggestion(999, place: "way/3", value: "lgbtqWelcoming")])
        _ = try await collect(world)

        #expect(world.created.count == 50)
        #expect(world.created.first?["title"]?.hasPrefix("LGBTQ+") == true)
        #expect(world.created.dropFirst().first?["title"]?.hasPrefix("Handmade") == true)
    }

    @Test func aFailingReviewStillSavesDecisions() async throws {
        let (new, bad, good) = (suggestion(1), suggestion(2, place: "node/2", confirmations: 9), suggestion(3, place: "way/3"))
        let result = try await result(world([new, bad, good]) {
            $0.reviews = [review(bad, "rejected"), review(good, "approved")]
            $0.reviewStatus = [422]
        })

        #expect(result.entries.map(\.id) == [1, 3])
        #expect(result.reviewProblem as? DownloadError == .status(422))
    }

    @Test func oneRefusedReviewDoesNotStopTheNext() async throws {
        let world = world([suggestion(1), suggestion(2, place: "node/2")]) { $0.reviewStatus = [422, 201] }
        _ = try await collect(world)

        #expect(world.created.count == 1)
    }

    @Test func aPublicReviewRepositoryStopsEverything() async throws {
        let world = world([suggestion(1, value: "lgbtqWelcoming")]) { $0.isReviewPrivate = false }

        await #expect(throws: ReviewBoard.Problem.repositoryIsPublic) { try await collect(world) }
        #expect(world.created.isEmpty)
    }

    @Test func slowLinksCannotBlockTheCollection() async throws {
        let world = world((1...300).map { suggestion($0, place: "node/1", confirmations: $0, link: "https://example.org/\($0)") })
        _ = try await collect(world)

        #expect(world.checkedLinks.count == 100)
        #expect(world.checkedLinks.contains("https://example.org/300"))
    }

    @Test func linksWithAReviewAreNotCheckedAgain() async throws {
        let sensitive = suggestion(1, value: "lgbtqWelcoming")
        let world = world([sensitive]) { $0.reviews = [review(sensitive)] }
        _ = try await collect(world)

        #expect(world.checkedLinks.isEmpty)
    }

    @Test func whenCollectingFailsOnlySafeEntriesStay() throws {
        let entries = ["handmade", "lgbtqWelcoming", "againstDiscrimination"].enumerated().map { index, value in
            CommunityEntry(id: index, place: "node/1", name: "Shop", lat: 1, lon: 1, value: value, link: nil, date: "2026-12-20", isPublished: true)
        }

        #expect(CommunityEntry.safe(entries, catalog: try Fixtures.catalog()).map(\.value) == ["handmade"])
    }

    @Test func nonsenseFromTheServerIsIgnored() async throws {
        let world = world([
            suggestion(1, value: "fastFashion", confirmations: 9), suggestion(2, value: "nonsense", confirmations: 9),
            suggestion(3, place: "node/1);out;", confirmations: 9), suggestion(4, confirmations: 9, link: "http://example.org"),
            suggestion(5, confirmations: 9, link: nil), suggestion(6, value: "wheelchair", confirmations: 9, link: nil)
        ])

        #expect(try await collect(world).map(\.id) == [6])
    }

    @Test func aServerProblemIsReported() async throws {
        await #expect(throws: DownloadError.status(503)) { try await collect(world([suggestion(1)]) { $0.workerStatus = 503 }) }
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
