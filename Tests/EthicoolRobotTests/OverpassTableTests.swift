import Testing
@testable import EthicoolRobot

struct OverpassTableTests {
    private static let header = "@type\t@id\t@lat\t@lon\t@count\tname\tbrand:wikidata\twheelchair"

    private func table(_ rows: String..., total: Int) -> String {
        ([Self.header] + rows + ["count\t0\t\t\t\(total)\t\t\t"]).joined(separator: "\n") + "\n"
    }

    @Test func queryMatchesTheFormatTestedOnTheServer() {
        let query = OverpassTable.query(filters: ["[fair_trade=only]"])

        #expect(query == #"[out:csv(::type,::id,::lat,::lon,::count,name,"brand:wikidata",wheelchair;true;"\t")][timeout:180];"#
            + "(nwr[fair_trade=only];)->.a;.a out center;.a out count;")
    }

    @Test func readsARow() throws {
        let rows = try OverpassTable.rows(
            from: table("node\t263880657\t48.1283836\t11.5975288\t\tWeltladen\tQ1640782\tyes", total: 1)
        )

        #expect(rows == [
            OSMRow(id: "node/263880657", latitude: 48.1283836, longitude: 11.5975288, name: "Weltladen", brand: "Q1640782",
                   isWheelchairAccessible: true)
        ])
    }

    @Test func emptyNameAndBrandBecomeNil() throws {
        let row = try #require(try OverpassTable.rows(from: table("way\t5\t-1.5\t2\t\t\t\t", total: 1)).first)

        #expect(row.name == nil)
        #expect(row.brand == nil)
    }

    @Test(arguments: ["古着屋", #"Pel's "Farm" Shop"#, "Šťastná žížala"])
    func keepsUnusualNames(name: String) throws {
        let rows = try OverpassTable.rows(from: table("node\t1\t1\t2\t\t\(name)\t\t", total: 1))

        #expect(rows.map(\.name) == [name])
    }

    @Test(arguments: [
        "relation\t2\t\t\t\tNo position\t\t",
        "node\t2\t1\t2\t\tTab\tin name\t\t",
        "node\t2\t95\t2\t\tOff the map\t\t"
    ])
    func skipsABrokenRowButKeepsTheOthers(broken: String) throws {
        let rows = try OverpassTable.rows(from: table(broken, "node\t1\t1\t2\t\tGood\t\t", total: 2))

        #expect(rows.map(\.id) == ["node/1"])
    }

    @Test(arguments: ["", "<html>502 Bad Gateway</html>", "\(header)\nnode\t1\t1\t2\t\tCut off\t"])
    func missingTotalIsUnreadable(text: String) {
        #expect(throws: OverpassError.unreadable) { try OverpassTable.rows(from: text) }
    }

    @Test func fewerRowsThanTheTotalIsIncomplete() {
        let text = table("node\t1\t1\t2\t\tA\t\t", "node\t2\t1\t2\t\tB\t\t", total: 3)

        #expect(throws: OverpassError.incomplete(expected: 3, received: 2)) { try OverpassTable.rows(from: text) }
    }

    @Test func readsFilesSavedBeforeWheelchairAccessWasAdded() throws {
        let old = "@type\t@id\t@lat\t@lon\t@count\tname\tbrand:wikidata\nnode\t1\t1\t2\t\tA\t\ncount\t0\t\t\t1\t\t\n"

        #expect(try OverpassTable.rows(from: old).map(\.isWheelchairAccessible) == [false])
    }

    @Test(arguments: [("yes", true), ("designated", true), ("limited", false), ("no", false), ("", false)])
    func readsWheelchairAccess(tag: String, expected: Bool) throws {
        let rows = try OverpassTable.rows(from: table("node\t1\t1\t2\t\tA\t\t\(tag)", total: 1))

        #expect(rows.map(\.isWheelchairAccessible) == [expected])
        #expect(try OverpassTable.rows(from: OverpassTable.text(from: rows)) == rows)
    }
}
