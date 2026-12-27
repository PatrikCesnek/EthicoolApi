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

    var row: OSMRow { OSMRow(id: place, latitude: lat, longitude: lon, name: name, brand: nil) }

    /// What may stay when collecting fails: without a fresh check nothing that could put people in danger.
    public static func safe(_ entries: [CommunityEntry], catalog: Catalog) -> [CommunityEntry] {
        let sensitive = Set(catalog.values.filter { $0.needsApproval == true }.map(\.id))
        return entries.filter { !sensitive.contains($0.value) }
    }
}

/// The checked suggestions in one file. Kept apart from the downloads, because its old versions are thrown away.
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
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(entries).write(to: url, options: .atomic)
    }
}
