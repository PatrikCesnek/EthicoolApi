import Foundation

/// All places in one square of 1 x 1 degree.
public struct Tile: Codable, Sendable {
    public let attribution: String
    public let places: [Place]
}

/// Writes the files the app downloads. A square without a file has no known places.
public enum TilePublisher {
    private static let attribution = "© OpenStreetMap contributors, ODbL 1.0"

    /// Named after the south-west corner, for example `52_4`. The date line belongs to the western side.
    public static func tileName(latitude: Double, longitude: Double) -> String {
        let west = longitude >= 180 ? longitude - 360 : longitude
        return "\(Int(latitude.rounded(.down)))_\(Int(west.rounded(.down)))"
    }

    /// Writes everything to a new folder first, so an error never leaves a half-finished version behind.
    public static func publish(_ places: [Place], catalog: Catalog, to directory: URL) throws {
        let files = FileManager.default
        let final = directory.appending(path: "v1")
        let draft = directory.appending(path: "v1.new")
        try? files.removeItem(at: draft)
        try files.createDirectory(at: draft.appending(path: "places"), withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(catalog).write(to: draft.appending(path: "catalog.json"))
        for (name, places) in Dictionary(grouping: places, by: { tileName(latitude: $0.lat, longitude: $0.lon) }) {
            let tile = Tile(attribution: attribution, places: places)
            try encoder.encode(tile).write(to: draft.appending(path: "places/\(name).json"))
        }

        if files.fileExists(atPath: final.path) { try files.removeItem(at: final) }
        try files.moveItem(at: draft, to: final)
    }
}
