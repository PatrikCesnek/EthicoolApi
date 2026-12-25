import Foundation

public enum RefreshError: Error, Equatable {
    case shrank(from: Int, to: Int)
}

/// Replaces saved data with fresh data, but only when the fresh data looks complete.
public struct Refresh: Sendable {
    /// Fresh data must keep at least this share of the saved places. A bigger drop is more likely an error than reality.
    private static let minimumShare = 0.8
    private static let maximumAttempts = 3
    private static let pauseBetweenCategories = Duration.seconds(30)

    private let downloader: Downloader
    private let store: SnapshotStore
    private let brands: [FastFashionBrand]

    public init(downloader: Downloader, store: SnapshotStore, brands: [FastFashionBrand]) {
        self.downloader = downloader
        self.store = store
        self.brands = brands
    }

    public func refresh(_ category: PlaceCategory, today: String) async throws {
        let query = OverpassTable.query(filters: category.filters(brands: brands))
        let rows = try OverpassTable.rows(from: await downloader.table(query: query))
        if let saved = try store.load(category)?.rows.count, Double(rows.count) < Double(saved) * Self.minimumShare {
            throw RefreshError.shrank(from: saved, to: rows.count)
        }
        try store.save(rows, for: category, date: today)
    }

    /// Refreshes the category with the oldest data. Moves on to the next one if it fails,
    /// so one broken category cannot hold back the others.
    public func refreshOldest(today: String) async throws -> PlaceCategory {
        let candidates = try categoriesByAge().prefix(Self.maximumAttempts)
        for category in candidates.dropLast() {
            do {
                try await refresh(category, today: today)
                return category
            } catch {
                print("\(category.rawValue) failed: \(error)")
            }
        }
        let last = candidates[candidates.endIndex - 1]
        try await refresh(last, today: today)
        return last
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
        let limit = try Self.day(today).addingTimeInterval(-Double(limitInDays) * 86_400)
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
