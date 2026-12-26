import Testing
@testable import EthicoolRobot

struct ScoreTests {
    @Test(arguments: [
        ([], 2.5),
        (["localFood"], 4),
        (["vegan"], 4),
        // Two good things in the same area count once.
        (["localFood", "organic"], 4),
        (["charity", "secondHand"], 4.5),
        (["vegan", "fairTrade", "organic"], 5),
        (["charity", "lgbtqWelcoming"], 4.5),
        // Practical, not a question of ethics.
        (["localFood", "wheelchair"], 4),
        (["animalShelter", "vegan", "fairTrade", "charity", "organic"], 5),
        (["fastFashion"], 2)
    ] as [([String], Double)])
    func stars(ids: [String], expected: Double) throws {
        #expect(Score.stars(for: try values(ids)) == expected)
    }

    @Test(arguments: [["secondHand"], ["vegan"], ["vegan", "fairTrade", "charity", "organic"]])
    func goodThingsNeverOutweighAKnownProblem(good: [String]) throws {
        #expect(Score.stars(for: try values(good + ["fastFashion"])) == 3)
    }

    private func values(_ ids: [String]) throws -> [Catalog.Value] {
        let values = try Fixtures.catalog().values.filter { ids.contains($0.id) }
        try #require(values.count == ids.count)
        return values
    }
}
