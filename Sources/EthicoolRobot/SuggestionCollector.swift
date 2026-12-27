import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Collects what people suggested, checks it and decides what may be shown.
public struct SuggestionCollector: Sendable {
    /// Addresses and keys, all from the environment of the workflow.
    public struct Access: Sendable {
        let suggestions: URL
        let robotKey: String
        let reviewRepository: String
        let reviewToken: String

        init(suggestions: URL, robotKey: String, reviewRepository: String, reviewToken: String) {
            self.suggestions = suggestions
            self.robotKey = robotKey
            self.reviewRepository = reviewRepository
            self.reviewToken = reviewToken
        }

        /// Nil until everything is set up on GitHub.
        public init?(environment: [String: String]) {
            func value(_ key: String) -> String? { environment[key].flatMap { $0.isEmpty ? nil : $0 } }
            guard let address = value("SUGGESTIONS_URL"), let url = URL(string: address), let robotKey = value("ROBOT_KEY"),
                  let repository = value("REVIEW_REPOSITORY"), let token = value("REVIEW_TOKEN")
            else { return nil }
            self.init(suggestions: url, robotKey: robotKey, reviewRepository: repository, reviewToken: token)
        }
    }

    public struct Result: Sendable {
        public let entries: [CommunityEntry]
        /// Set when some reviews could not be created. The entries are complete anyway.
        public let reviewProblem: (any Error)?
    }

    private struct Answer: Decodable { let suggestions: [Suggestion] }

    private static let neededConfirmations = 3
    private static let newReviewsPerRun = 50
    private static let failuresBeforeGivingUp = 3
    /// Ten at a time with ten seconds each, so links can never use up the time of the workflow.
    private static let linkChecksPerRun = 100
    private static let linkChecksAtOnce = 10
    private static let gone = [404, 410]

    private let access: Access
    private let values: [String: Catalog.Value]
    private let send: Downloader.Send
    private let downloader: Downloader
    private let board: ReviewBoard

    public init(access: Access, catalog: Catalog, send: @escaping Downloader.Send, downloader: Downloader) {
        self.access = access
        values = Dictionary(uniqueKeysWithValues: catalog.values.map { ($0.id, $0) })
        self.send = send
        self.downloader = downloader
        board = ReviewBoard(repository: access.reviewRepository, token: access.reviewToken, send: send)
    }

    /// Throws when something needed for a decision is missing, so the caller never publishes from half of the facts.
    public func collect(previous: [CommunityEntry]) async throws -> Result {
        let suggestions = try await download().filter(isAcceptable)
        let decisions = try await board.decisions()
        let remaining = suggestions.filter { !decisions.isRejected(.init($0)) }
        let places = try await places(for: remaining)
        let restricted = try await restrictedPlaces(in: remaining)
        let possible = remaining
            .filter { places[$0.place]?.name != nil }
            .filter { values[$0.value]?.unavailableIn == nil || !restricted.contains($0.place) }
            .sorted(by: isMoreUrgent)

        let shown = Set(previous.map(\.id))
        let unchecked = possible.filter { !shown.contains($0.id) && !decisions.known.contains(.init($0)) }
        let refused = await idsWithoutWorkingLink(unchecked)
        let checked = possible.filter { !refused.contains($0.id) }

        let entries = checked.compactMap { suggestion in
            places[suggestion.place].flatMap { entry(for: suggestion, at: $0, isApproved: decisions.isApproved(.init(suggestion))) }
        }
        let problem = await addReviews(for: checked.filter { !decisions.known.contains(.init($0)) }, places: places)
        return Result(entries: entries.sorted { $0.id < $1.id }, reviewProblem: problem)
    }

    private func needsApproval(_ suggestion: Suggestion) -> Bool {
        suggestion.isTyped || values[suggestion.value]?.needsApproval == true
    }

    /// What only Patrik can decide comes first, then what most people confirmed.
    private func isMoreUrgent(_ first: Suggestion, _ second: Suggestion) -> Bool {
        needsApproval(first) == needsApproval(second)
            ? first.confirmations > second.confirmations
            : needsApproval(first)
    }

    /// Nil for something that has to stay private until it is approved.
    private func entry(for suggestion: Suggestion, at place: OSMRow, isApproved: Bool) -> CommunityEntry? {
        guard isApproved || !needsApproval(suggestion), let name = place.name else { return nil }
        let isPublished = isApproved || suggestion.confirmations >= Self.neededConfirmations
        // A link can contain a sentence about somebody. The full one is public only after a check by hand.
        let link = suggestion.link.flatMap(URL.init)
        let website = link?.host().flatMap { URL(string: "https://\($0)/") }
        return CommunityEntry(
            id: suggestion.id, place: suggestion.place, name: name, lat: place.latitude, lon: place.longitude,
            value: suggestion.value, link: isApproved ? link : isPublished ? website : nil, date: suggestion.date, isPublished: isPublished
        )
    }

    private func addReviews(for suggestions: [Suggestion], places: [String: OSMRow]) async -> (any Error)? {
        var problem: (any Error)?
        var failures = 0
        for suggestion in suggestions.prefix(Self.newReviewsPerRun) where failures < Self.failuresBeforeGivingUp {
            guard let place = places[suggestion.place], let name = place.name, let value = values[suggestion.value] else { continue }
            do {
                try await board.add(suggestion, name: name, mapPage: place.mapPage, value: value)
            } catch {
                problem = error
                failures += 1
            }
        }
        return problem
    }

    /// Links that are gone, and those there was no time for today.
    private func idsWithoutWorkingLink(_ suggestions: [Suggestion]) async -> Set<Int> {
        let linked = suggestions.compactMap { suggestion in suggestion.link.flatMap(URL.init).map { (id: suggestion.id, link: $0) } }
        var refused = Set(linked.dropFirst(Self.linkChecksPerRun).map(\.id))
        let today = Array(linked.prefix(Self.linkChecksPerRun))
        for start in stride(from: 0, to: today.count, by: Self.linkChecksAtOnce) {
            await withTaskGroup(of: Int?.self) { group in
                for item in today[start..<min(start + Self.linkChecksAtOnce, today.count)] {
                    group.addTask { await isGone(item.link) ? item.id : nil }
                }
                for await id in group { if let id { refused.insert(id) } }
            }
        }
        return refused
    }

    private func download() async throws -> [Suggestion] {
        var request = URLRequest(url: access.suggestions, timeoutInterval: 30)
        request.setValue("Bearer \(access.robotKey)", forHTTPHeaderField: "Authorization")
        let (data, status) = try await send(request)
        guard status == 200 else { throw DownloadError.status(status) }
        return try JSONDecoder().decode(Answer.self, from: data).suggestions
    }

    /// The Worker checks all of this too. A second look costs nothing and protects the map if the Worker has a mistake.
    private func isAcceptable(_ suggestion: Suggestion) -> Bool {
        guard let value = values[suggestion.value], !value.isProblem else { return false }
        if suggestion.isTyped {
            guard value.unavailableIn == nil, suggestion.name != nil, suggestion.lat != nil, suggestion.lon != nil else { return false }
        } else if suggestion.place.wholeMatch(of: /(node|way|relation)\/[1-9]\d{0,15}/) == nil {
            return false
        }
        guard let link = suggestion.link else { return value.area == nil }
        return URL(string: link)?.scheme == "https"
    }

    private func places(for suggestions: [Suggestion]) async throws -> [String: OSMRow] {
        var places: [String: OSMRow] = [:]
        for suggestion in suggestions where suggestion.isTyped {
            guard let lat = suggestion.lat, let lon = suggestion.lon else { continue }
            places[suggestion.place] = OSMRow(id: suggestion.place, latitude: lat, longitude: lon, name: suggestion.name, brand: nil)
        }
        let ids = Set(suggestions.filter { !$0.isTyped }.map(\.place)).sorted()
        guard !ids.isEmpty else { return places }
        let rows = try OverpassTable.rows(from: await downloader.table(query: OverpassTable.query(ids: ids)))
        for row in rows { places[row.id] = row }
        return places
    }

    private func restrictedPlaces(in suggestions: [Suggestion]) async throws -> Set<String> {
        var restricted: Set<String> = []
        for (value, group) in Dictionary(grouping: suggestions, by: \.value) {
            guard let countries = values[value]?.unavailableIn else { continue }
            let ids = Set(group.map(\.place)).sorted()
            let answer = try await downloader.table(query: OverpassTable.query(ids: ids, in: countries))
            restricted.formUnion(try OverpassTable.excludedIDs(from: answer, countries: countries))
        }
        return restricted
    }

    /// Some websites refuse robots or are down for a moment, so only a clear "gone" counts.
    private func isGone(_ link: URL) async -> Bool {
        var request = URLRequest(url: link, timeoutInterval: 10)
        request.setValue("EthicoolRobot/1.0", forHTTPHeaderField: "User-Agent")
        guard let (_, status) = try? await send(request) else { return false }
        return Self.gone.contains(status)
    }
}
