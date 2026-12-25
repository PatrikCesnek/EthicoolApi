import Testing
@testable import EthicoolRobot

struct ScoreTests {
    @Test(arguments: [
        ([], 2.5),
        (["secondHand"], 3.5),
        (["charity", "secondHand"], 4.5),
        (["localFood", "organic"], 4.0),
        (["animalShelter"], 4.0),
        (["fastFashion"], 2.0),
        // The environment area is capped at 1.5.
        (["secondHand", "organic", "localFood"], 4.0),
        (["animalShelter", "vegan", "fairTrade", "charity", "organic"], 5.0)
    ] as [([String], Double)])
    func stars(ids: [String], expected: Double) throws {
        let values = try Fixtures.catalog().values.filter { ids.contains($0.id) }

        #expect(values.count == ids.count)
        #expect(Score.stars(for: values) == expected)
    }

    @Test func neverDropsBelowZero() {
        let areas: [Area] = [.workers, .animals, .environment, .charity]
        let values = areas.map {
            Catalog.Value(id: $0.rawValue, area: $0, points: -5, title: [:], explanation: [:])
        }

        #expect(Score.stars(for: values) == 0)
        #expect(Score.stars(for: [values[0]]) == 1)
    }
}
