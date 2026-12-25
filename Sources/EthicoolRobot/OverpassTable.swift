/// One place as OpenStreetMap describes it.
public struct OSMRow: Equatable, Sendable {
    /// Type and number, for example `node/123`. Also the path of its page on openstreetmap.org.
    public let id: String
    public let latitude: Double
    public let longitude: Double
    public let name: String?
    public let brand: String?
}

public enum OverpassError: Error, Equatable {
    case unreadable
    case incomplete(expected: Int, received: Int)
}

/// The compact table format of the Overpass API, OpenStreetMap's search server.
public enum OverpassTable {
    private static let columnCount = 7

    public static func query(filters: [String]) -> String {
        let searches = filters.map { "nwr\($0);" }.joined()
        return #"[out:csv(::type,::id,::lat,::lon,::count,name,"brand:wikidata";true;"\t")][timeout:180];"#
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
        return places.compactMap(row)
    }

    /// Writes places in the server's own format, so saved files pass the same checks as downloads.
    public static func text(from rows: [OSMRow]) -> String {
        let header = "@type\t@id\t@lat\t@lon\t@count\tname\tbrand:wikidata"
        let places = rows.map { row in
            let id = row.id.replacing("/", with: "\t")
            return "\(id)\t\(row.latitude)\t\(row.longitude)\t\t\(row.name ?? "")\t\(row.brand ?? "")"
        }
        return ([header] + places + ["count\t0\t\t\t\(rows.count)\t\t"]).joined(separator: "\n") + "\n"
    }

    private static func columns(of line: Substring) -> [Substring] {
        line.split(separator: "\t", omittingEmptySubsequences: false)
    }

    private static func total(in line: Substring) -> Int? {
        let columns = columns(of: line)
        guard columns.count == columnCount, columns[0] == "count" else { return nil }
        return Int(columns[4])
    }

    private static func row(from line: Substring) -> OSMRow? {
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
            brand: columns[6].isEmpty ? nil : String(columns[6])
        )
    }
}
