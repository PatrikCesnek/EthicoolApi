import Testing
@testable import EthicoolRobot

struct CategoryTests {
    @Test(arguments: Category.allCases)
    func usesOnlyValuesFromTheCatalog(category: EthicoolRobot.Category) throws {
        let known = Set(try Fixtures.catalog().values.map(\.id))

        #expect(!category.valueIDs.isEmpty)
        #expect(known.isSuperset(of: category.valueIDs))
    }

    @Test func charityShopsAlsoSellSecondHand() {
        #expect(Category.charity.valueIDs == ["charity", "secondHand"])
    }

    @Test func fastFashionSearchesOncePerBrand() throws {
        let filters = Category.fastFashion.filters(brands: try Fixtures.brands())

        #expect(filters.count == 6)
        #expect(filters.first == #"[shop=clothes]["brand:wikidata"="Q188326"]"#)
    }

    @Test func localFoodCoversFarmShopsAndMarkets() {
        #expect(Category.localFood.filters(brands: []) == ["[shop=farm]", "[amenity=marketplace]"])
    }
}
