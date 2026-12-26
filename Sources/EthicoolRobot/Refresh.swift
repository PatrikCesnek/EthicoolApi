import Foundation

public enum RefreshError: Error, Equatable {
    case empty
    case shrank(from: Int, to: Int)
}

/// Replaces saved data with fresh data, but only when the fresh data looks complete.
public struct Refresh: Sendable {
    /// Fresh data must keep at least this share of the saved places. A bigger drop is more likely an error than reality.
    private static let minimumShare = 0.8
    private static let oldestAttempts = 2
    private static let secondsPerDay = 86_400.0
    private static let pauseBetweenCategories = Duration.seconds(30)

    private let downloader: Downloader
    private let store: SnapshotStore
    private let brands: [FastFashionBrand]
    private let excludedCountries: [PlaceCategory: [String]]

    public init(
        downloader: Downloader, store: SnapshotStore, brands: [FastFashionBrand],
        excludedCountries: [PlaceCategory: [String]] = [:]
    ) {
        self.downloader = downloader
        self.store = store
        self.brands = brands
        self.excludedCountries = excludedCountries
    }

    public func refresh(_ category: PlaceCategory, today: String) async throws {
        let filters = category.filters(brands: brands)
        var rows = try OverpassTable.rows(from: await downloader.table(query: OverpassTable.query(filters: filters)))
        if let countries = excludedCountries[category] {
            let answer = try await downloader.table(query: OverpassTable.query(filters: filters, in: countries))
            let excluded = try OverpassTable.excludedIDs(from: answer, countries: countries)
            rows.removeAll { excluded.contains($0.id) }
        }
        guard !rows.isEmpty else { throw RefreshError.empty }
        if let saved = try store.load(category)?.rows.count, Double(rows.count) < Double(saved) * Self.minimumShare {
            throw RefreshError.shrank(from: saved, to: rows.count)
        }
        try store.save(rows, for: category, date: today)
    }

    /// Refreshes the category with the oldest data. If the two oldest fail, it tries one of the others,
    /// a different one each day, so broken categories cannot hold back the rest.
    public func refreshOldest(today: String) async throws -> PlaceCategory {
        let oldest = try categoriesByAge().prefix(Self.oldestAttempts)
        for category in oldest {
            do {
                try await refresh(category, today: today)
                return category
            } catch {
                print("\(category.rawValue) failed: \(error)")
            }
        }
        // A fixed order, so every category gets its turn.
        let others = PlaceCategory.allCases.filter { !oldest.contains($0) }
        let dayNumber = Int(try Self.day(today).timeIntervalSince1970 / Self.secondsPerDay)
        let category = others[dayNumber % others.count]
        try await refresh(category, today: today)
        return category
    }

    /// Refreshes everything and returns what failed.
    public func refreshAll(today: String) async -> [PlaceCategory: any Error] {
        var failures: [PlaceCategory: any Error] = [:]
        for category in PlaceCategory.allCases {
            do {
                if category != PlaceCategory.allCases.first { try await downloader.sleep(Self.pauseBetweenCategories) }
                try await refresh(category, today: today)
            } catch {
                failures[category] = error
            }
        }
        return failures
    }

    /// Categories whose data is older than the limit or missing.
    public func outdated(today: String, limitInDays: Int) throws -> [PlaceCategory] {
        let limit = try Self.day(today).addingTimeInterval(-Double(limitInDays) * Self.secondsPerDay)
        return try PlaceCategory.allCases.filter { category in
            guard let date = try store.load(category)?.date else { return true }
            return try Self.day(date) < limit
        }
    }

    private func categoriesByAge() throws -> [PlaceCategory] {
        try PlaceCategory.allCases
            .map { (category: $0, date: try store.load($0)?.date ?? "") }
            .sorted { $0.date < $1.date }
            .map(\.category)
    }

    private static func day(_ text: String) throws -> Date {
        try Date(text, strategy: .iso8601.year().month().day())
    }
}
