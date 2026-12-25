import Foundation

/// The places of one category and the day they were downloaded (`yyyy-MM-dd`, UTC).
public struct Snapshot: Equatable, Sendable {
    public let rows: [OSMRow]
    public let date: String
}

/// Keeps the last good download of every category as a readable table, plus one file with the dates.
public struct SnapshotStore: Sendable {
    private let directory: URL
    private var datesURL: URL { directory.appending(path: "dates.json") }

    public init(directory: URL) {
        self.directory = directory
    }

    /// Returns nil for a category that was never downloaded or whose file was deleted on purpose.
    public func load(_ category: PlaceCategory) throws -> Snapshot? {
        let url = tableURL(category)
        guard FileManager.default.fileExists(atPath: url.path), let date = try dates()[category.rawValue] else {
            return nil
        }
        return Snapshot(rows: try OverpassTable.rows(from: String(contentsOf: url, encoding: .utf8)), date: date)
    }

    /// Writes the date last, so an interrupted save is repeated instead of trusted.
    public func save(_ rows: [OSMRow], for category: PlaceCategory, date: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(OverpassTable.text(from: rows).utf8).write(to: tableURL(category), options: .atomic)

        var dates = try dates()
        dates[category.rawValue] = date
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(dates).write(to: datesURL, options: .atomic)
    }

    private func tableURL(_ category: PlaceCategory) -> URL {
        directory.appending(path: "\(category.rawValue).tsv")
    }

    private func dates() throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: datesURL.path) else { return [:] }
        return try JSONDecoder().decode([String: String].self, from: Data(contentsOf: datesURL))
    }
}
