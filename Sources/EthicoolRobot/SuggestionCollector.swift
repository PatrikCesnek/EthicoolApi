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

    private struct Answer: Decodable { let suggestions: [Suggestion] }

    private static let neededConfirmations = 3
    private static let newReviewsPerRun = 50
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

    /// Any problem throws, so the caller keeps the last good list instead of publishing half of it.
    public func collect(previous: [CommunityEntry]) async throws -> [CommunityEntry] {
        let suggestions = try await download().filter(isAcceptable)
        let decisions = try await board.decisions()
        let candidates = suggestions.filter { decisions[$0.id] != .rejected }
        let places = try await places(for: candidates)
        let restricted = try await restrictedPlaces(in: candidates)
        let checked = Set(previous.map(\.id))

        var entries: [CommunityEntry] = []
        var newReviews: [(entry: CommunityEntry, confirmations: Int)] = []
        for suggestion in candidates {
            guard let place = places[suggestion.place], let name = place.name else { continue }
            if values[suggestion.value]?.unavailableIn != nil, restricted.contains(suggestion.place) { continue }
            let link = suggestion.link.flatMap(URL.init)
            if let link, !checked.contains(suggestion.id), await isGone(link) { continue }

            let isApproved = decisions[suggestion.id] == .approved
            let needsApproval = suggestion.isTyped || values[suggestion.value]?.needsApproval == true
            let isConfirmed = !needsApproval && suggestion.confirmations >= Self.neededConfirmations
            let entry = CommunityEntry(
                id: suggestion.id, place: suggestion.place, name: name, lat: place.latitude, lon: place.longitude,
                value: suggestion.value, link: link, date: suggestion.date, isPublished: isApproved || isConfirmed
            )
            // What needs approval stays private until then, also as an open suggestion.
            if isApproved || !needsApproval { entries.append(entry) }
            if decisions[suggestion.id] == nil { newReviews.append((entry, suggestion.confirmations)) }
        }

        for review in newReviews.sorted(by: { $0.confirmations > $1.confirmations }).prefix(Self.newReviewsPerRun) {
            let title = values[review.entry.value]?.title["en"] ?? review.entry.value
            try await board.add(review.entry, title: title, confirmations: review.confirmations)
        }
        return entries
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
