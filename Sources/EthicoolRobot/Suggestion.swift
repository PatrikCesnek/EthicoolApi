import Foundation

/// What people suggested, as the Cloudflare Worker saved it.
struct Suggestion: Codable, Sendable {
    let id: Int
    /// `node/123`, or `typed/<lat>_<lon>` for a place that is missing on OpenStreetMap.
    let place: String
    var name: String?
    var lat: Double?
    var lon: Double?
    let value: String
    let confirmations: Int
    let date: String
    let link: String?

    var isTyped: Bool { place.hasPrefix("typed/") }
}

/// A checked suggestion that may be shown, saved with the other data.
public struct CommunityEntry: Codable, Equatable, Sendable {
    public let id: Int
    public let place: String
    public let name: String
    public let lat: Double
    public let lon: Double
    public let value: String
    public let link: URL?
    public let date: String
    /// False while it waits for confirmations.
    public let isPublished: Bool

    /// Its page on OpenStreetMap, or the spot on the map when it is missing there.
    var mapPage: URL? {
        URL(string: "https://www.openstreetmap.org/" + (place.hasPrefix("typed/") ? "?mlat=\(lat)&mlon=\(lon)#map=19/\(lat)/\(lon)" : place))
    }
}

/// The checked suggestions in one file next to the downloads.
public struct CommunityStore: Sendable {
    private let url: URL

    public init(directory: URL) {
        url = directory.appending(path: "community.json")
    }

    public func load() throws -> [CommunityEntry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([CommunityEntry].self, from: Data(contentsOf: url))
    }

    public func save(_ entries: [CommunityEntry]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(entries).write(to: url, options: .atomic)
    }
}
