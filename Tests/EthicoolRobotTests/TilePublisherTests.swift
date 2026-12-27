import Foundation
import Testing
@testable import EthicoolRobot

struct TilePublisherTests {
    private func place(_ id: String, _ latitude: Double, _ longitude: Double) -> Place {
        let fact = Fact(value: "organic", source: URL(string: "https://www.openstreetmap.org/\(id)")!, date: "2026-12-25")
        return Place(id: id, name: "Shop", lat: latitude, lon: longitude, category: "organic", score: 3.5, facts: [fact])
    }

    private func tile(_ name: String, in directory: URL) throws -> Tile {
        try JSONDecoder().decode(Tile.self, from: Data(contentsOf: directory.appending(path: "v1/places/\(name).json")))
    }

    @Test(arguments: [
        (52.3, 4.9, "52_4"), (-33.9, 151.2, "-34_151"), (51.5, -0.1, "51_-1"),
        (-17.0, 180.0, "-17_-180"), (-17.0, -180.0, "-17_-180")
    ])
    func tileNames(latitude: Double, longitude: Double, expected: String) {
        #expect(TilePublisher.tileName(latitude: latitude, longitude: longitude) == expected)
    }

    @Test func publishesTheCatalogAndOneFilePerSquare() async throws {
        try await withTemporaryDirectory { directory in
            let amsterdam = [place("node/1", 52.3, 4.9), place("node/2", 52.4, 4.8)]
            try TilePublisher.publish(
                amsterdam + [place("node/3", -33.9, 151.2)], catalog: Fixtures.catalog(), to: directory
            )

            let tile = try tile("52_4", in: directory)
            #expect(tile.places == amsterdam)
            #expect(tile.attribution == "© OpenStreetMap contributors, ODbL 1.0")
            #expect(try self.tile("-34_151", in: directory).places.map(\.id) == ["node/3"])
            #expect(try Catalog.load(from: directory.appending(path: "v1/catalog.json")).values.count == 15)
        }
    }

    @Test func republishingRemovesEmptySquares() async throws {
        try await withTemporaryDirectory { directory in
            let catalog = try Fixtures.catalog()
            try TilePublisher.publish([place("node/1", 52.3, 4.9), place("node/2", 10, 10)], catalog: catalog, to: directory)
            try TilePublisher.publish([place("node/1", 52.3, 4.9)], catalog: catalog, to: directory)

            let files = try FileManager.default.contentsOfDirectory(atPath: directory.appending(path: "v1/places").path)
            #expect(files == ["52_4.json"])
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["v1"])
        }
    }
}
