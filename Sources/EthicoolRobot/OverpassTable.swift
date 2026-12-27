import Foundation

/// One place as OpenStreetMap describes it.
public struct OSMRow: Equatable, Sendable {
    /// Type and number, for example `node/123`. Also the path of its page on openstreetmap.org.
    public let id: String
    public let latitude: Double
    public let longitude: Double
    public let name: String?
    public let brand: String?
    public var isWheelchairAccessible = false

    /// Its page on OpenStreetMap, or the spot on the map for a place typed by hand.
    var mapPage: URL? {
        let spot = "?mlat=\(latitude)&mlon=\(longitude)#map=19/\(latitude)/\(longitude)"
        return URL(string: "https://www.openstreetmap.org/" + (id.hasPrefix("typed/") ? spot : id))
    }
}

public enum OverpassError: Error, Equatable {
    case unreadable
    case incomplete(expected: Int, received: Int)
    case unknownCountries([String])
}

/// The compact table format of the Overpass API, OpenStreetMap's search server.
public enum OverpassTable {
    /// Files saved before wheelchair access was added have one column less.
    private static let columnCounts = 7...8

    public static func query(filters: [String]) -> String {
        query(searches: filters.map { "nwr\($0);" }.joined())
    }

    /// Asks for places by their numbers, such as `node/123`.
    public static func query(ids: [String]) -> String {
        query(searches: searches(ids: ids))
    }

    private static func searches(ids: [String]) -> String {
        let byType = Dictionary(grouping: ids.map { $0.split(separator: "/") }) { $0[0] }
        return byType.sorted { $0.key < $1.key }
            .map { type, parts in "\(type)(id:\(parts.map { $0[1] }.joined(separator: ",")));" }
            .joined()
    }

    private static func query(searches: String) -> String {
        #"[out:csv(::type,::id,::lat,::lon,::count,name,"brand:wikidata",wheelchair;true;"\t")][timeout:180];"#
            + "(\(searches))->.a;.a out center;.a out count;"
    }

    /// Reads the places and checks them against the total in the last line,
    /// because the server can answer "OK" with a list that was cut off.
    public static func rows(from text: String) throws(OverpassError) -> [OSMRow] {
        let lines = text.split(separator: "\n")
        guard lines.count >= 2, lines[0].hasPrefix("@type"), let total = total(in: lines[lines.count - 1]) else {
            throw .unreadable
        }
        let places = lines.dropFirst().dropLast()
        guard places.count >= total else {
            throw .incomplete(expected: total, received: places.count)
        }
        let columnCount = columns(of: lines[0]).count
        return places.compactMap { row(from: $0, columnCount: columnCount) }
    }

    /// Asks which of the places lie in the given countries. The countries come back too, see `excludedIDs`.
    public static func query(filters: [String], in countries: [String]) -> String {
        query(searches: filters.map { "nwr\($0);" }.joined(), in: countries)
    }

    public static func query(ids: [String], in countries: [String]) -> String {
        query(searches: searches(ids: ids), in: countries)
    }

    private static func query(searches: String, in countries: [String]) -> String {
        #"[out:csv(::type,::id,::count,"ISO3166-1";true;"\t")][timeout:180];"#
            + #"area["ISO3166-1"~"^(\#(countries.joined(separator: "|")))$"]->.c;.c out;"#
            + "(\(searches))->.p;nwr.p(area.c)->.a;.a out ids;.a out count;"
    }

    /// The places in the countries. Fails when the server did not find every country,
    /// because places there would otherwise be published by mistake.
    public static func excludedIDs(from text: String, countries: [String]) throws(OverpassError) -> Set<String> {
        let lines = text.split(separator: "\n").map { columns(of: $0) }
        guard let last = lines.last, last.count == 4, last[0] == "count", let total = Int(last[2]) else { throw .unreadable }
        let found = lines.filter { $0[0] == "area" && $0.count == 4 }.map { String($0[3]) }
        let unknown = Set(countries).subtracting(found).sorted()
        guard unknown.isEmpty else { throw .unknownCountries(unknown) }
        let places = lines.filter { ["node", "way", "relation"].contains($0[0]) && $0.count >= 2 }
        guard places.count >= total else { throw .incomplete(expected: total, received: places.count) }
        return Set(places.map { "\($0[0])/\($0[1])" })
    }

    /// Writes places in the server's own format, so saved files pass the same checks as downloads.
    public static func text(from rows: [OSMRow]) -> String {
        let header = "@type\t@id\t@lat\t@lon\t@count\tname\tbrand:wikidata\twheelchair"
        let places = rows.map { row in
            let id = row.id.replacing("/", with: "\t")
            let wheelchair = row.isWheelchairAccessible ? "yes" : ""
            return "\(id)\t\(row.latitude)\t\(row.longitude)\t\t\(row.name ?? "")\t\(row.brand ?? "")\t\(wheelchair)"
        }
        return ([header] + places + ["count\t0\t\t\t\(rows.count)\t\t\t"]).joined(separator: "\n") + "\n"
    }

    private static func columns(of line: Substring) -> [Substring] {
        line.split(separator: "\t", omittingEmptySubsequences: false)
    }

    private static func total(in line: Substring) -> Int? {
        let columns = columns(of: line)
        guard columnCounts.contains(columns.count), columns[0] == "count" else { return nil }
        return Int(columns[4])
    }

    private static func row(from line: Substring, columnCount: Int) -> OSMRow? {
        let columns = columns(of: line)
        guard columns.count == columnCount,
              let latitude = Double(columns[2]), (-90...90).contains(latitude),
              let longitude = Double(columns[3]), (-180...180).contains(longitude)
        else { return nil }
        return OSMRow(
            id: "\(columns[0])/\(columns[1])",
            latitude: latitude,
            longitude: longitude,
            name: columns[5].isEmpty ? nil : String(columns[5]),
            brand: columns[6].isEmpty ? nil : String(columns[6]),
            isWheelchairAccessible: columns.count > 7 && ["yes", "designated"].contains(columns[7])
        )
    }
}
