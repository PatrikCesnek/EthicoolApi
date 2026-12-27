import Foundation

/// One reason behind a score: which value, where it is documented and when we last saw it.
public struct Fact: Codable, Equatable, Sendable {
    public let value: String
    public let source: URL
    public let date: String
    /// `community` when people who use the app reported it.
    public var by: String?
}

/// Something people suggested that is not confirmed yet. It never changes the stars.
public struct OpenSuggestion: Codable, Equatable, Sendable {
    public let id: Int
    public let value: String
}

/// A place as the app shows it.
public struct Place: Codable, Equatable, Sendable {
    public let id: String
    public let name: String?
    public let lat: Double
    public let lon: Double
    /// The id of the value that decides the icon.
    public let category: String
    public let score: Double
    public let facts: [Fact]
    public var suggestions: [OpenSuggestion]?
}

/// Combines the downloads of all categories into places with facts and stars.
public struct PlaceBuilder: Sendable {
    /// Entries with the same name within this distance are the same shop, mapped as a point and as a building.
    private static let mergeDistance = 50.0
    private static let metersPerDegree = 111_195.0

    private let values: [String: Catalog.Value]
    private let brandSources: [String: URL]
    private let charities: [Charity]

    public init(catalog: Catalog, brands: [FastFashionBrand], charities: [Charity]) {
        values = Dictionary(uniqueKeysWithValues: catalog.values.map { ($0.id, $0) })
        brandSources = Dictionary(uniqueKeysWithValues: brands.map { ($0.wikidata, $0.source) })
        self.charities = charities
    }

    public func places(from snapshots: [PlaceCategory: Snapshot], community: [CommunityEntry] = []) -> [Place] {
        var drafts = drafts(from: snapshots)
        for entry in community { add(entry, to: &drafts) }
        return mergeNeighbours(Array(drafts.values)).map(place).sorted { $0.id < $1.id }
    }

    private struct Draft {
        var row: OSMRow
        /// In category order, so the first one decides the icon.
        var evidence: [(category: PlaceCategory, source: URL, date: String)]
        var extraFacts: [Fact] = []
        var suggestions: [OpenSuggestion] = []
    }

    private func drafts(from snapshots: [PlaceCategory: Snapshot]) -> [String: Draft] {
        var drafts: [String: Draft] = [:]
        for category in PlaceCategory.allCases {
            guard let snapshot = snapshots[category] else { continue }
            for row in snapshot.rows {
                guard let source = source(of: row, in: category) else { continue }
                drafts[row.id, default: Draft(row: row, evidence: [])].evidence.append((category, source, snapshot.date))
                if row.isWheelchairAccessible, let page = Self.page(of: row) {
                    drafts[row.id]?.extraFacts.append(Fact(value: "wheelchair", source: page, date: snapshot.date))
                }
                if category == .secondHand, let name = row.name, let charity = charities.first(where: { $0.runs(shopNamed: name) }) {
                    drafts[row.id]?.evidence.append((.charity, charity.source, snapshot.date))
                }
            }
        }
        return drafts
    }

    private func add(_ entry: CommunityEntry, to drafts: inout [String: Draft]) {
        let row = OSMRow(id: entry.place, latitude: entry.lat, longitude: entry.lon, name: entry.name, brand: nil)
        guard let source = entry.link ?? entry.mapPage else { return }
        if entry.isPublished {
            let fact = Fact(value: entry.value, source: source, date: entry.date, by: "community")
            drafts[row.id, default: Draft(row: row, evidence: [])].extraFacts.append(fact)
        } else {
            let suggestion = OpenSuggestion(id: entry.id, value: entry.value)
            drafts[row.id, default: Draft(row: row, evidence: [])].suggestions.append(suggestion)
        }
    }

    private func source(of row: OSMRow, in category: PlaceCategory) -> URL? {
        category == .fastFashion
            ? row.brand.flatMap { brandSources[$0] }
            : Self.page(of: row)
    }

    private static func page(of row: OSMRow) -> URL? {
        URL(string: "https://www.openstreetmap.org/\(row.id)")
    }

    private func mergeNeighbours(_ drafts: [Draft]) -> [Draft] {
        Dictionary(grouping: drafts) { $0.row.name?.lowercased() }
            .flatMap { name, group in name == nil ? group : mergeSameName(group) }
    }

    /// Walks from south to north, so each place is only compared with the few just below it.
    private func mergeSameName(_ drafts: [Draft]) -> [Draft] {
        var merged: [Draft] = []
        for draft in drafts.sorted(by: { ($0.row.latitude, $0.row.id) < ($1.row.latitude, $1.row.id) }) {
            let lowest = draft.row.latitude - Self.mergeDistance / Self.metersPerDegree
            let nearby = merged.indices.reversed().prefix { merged[$0].row.latitude >= lowest }
            if let match = nearby.first(where: { distance(merged[$0].row, draft.row) <= Self.mergeDistance }) {
                merged[match].evidence += draft.evidence
                merged[match].extraFacts += draft.extraFacts
                merged[match].suggestions += draft.suggestions
                if draft.row.id < merged[match].row.id { merged[match].row = draft.row }
            } else {
                merged.append(draft)
            }
        }
        return merged
    }

    /// Distance in meters on a flat surface, which is accurate enough for neighbours.
    private func distance(_ first: OSMRow, _ second: OSMRow) -> Double {
        let north = (first.latitude - second.latitude) * Self.metersPerDegree
        let degreesEast = (first.longitude - second.longitude).remainder(dividingBy: 360)
        let east = degreesEast * Self.metersPerDegree * cos(first.latitude * .pi / 180)
        return hypot(north, east)
    }

    private func place(from draft: Draft) -> Place {
        let order = PlaceCategory.allCases
        let evidence = order.flatMap { category in draft.evidence.filter { $0.category == category } }
        var facts: [Fact] = []
        for item in evidence {
            for value in item.category.valueIDs where !facts.contains(where: { $0.value == value }) {
                // A charity shop also sells second hand, but a direct source is better.
                let best = evidence.first { $0.category.rawValue == value } ?? item
                facts.append(Fact(value: value, source: best.source, date: best.date))
            }
        }
        for fact in draft.extraFacts where !facts.contains(where: { $0.value == fact.value }) { facts.append(fact) }
        let suggestions = draft.suggestions.filter { open in !facts.contains { $0.value == open.value } }
        return Place(
            id: draft.row.id,
            name: draft.row.name,
            lat: draft.row.latitude.roundedToFiveDecimals,
            lon: draft.row.longitude.roundedToFiveDecimals,
            category: evidence.first?.category.rawValue ?? facts.first?.value ?? suggestions.first?.value ?? "",
            score: Score.stars(for: facts.compactMap { values[$0.value] }),
            facts: facts,
            suggestions: suggestions.isEmpty ? nil : suggestions
        )
    }
}

private extension Double {
    /// About one meter, which is all a map pin needs.
    var roundedToFiveDecimals: Double { (self * 100_000).rounded() / 100_000 }
}
