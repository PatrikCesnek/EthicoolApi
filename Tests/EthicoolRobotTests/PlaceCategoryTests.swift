import Testing
@testable import EthicoolRobot

struct PlaceCategoryTests {
    @Test(arguments: PlaceCategory.allCases)
    func usesOnlyValuesFromTheCatalog(category: PlaceCategory) throws {
        let known = Set(try Fixtures.catalog().values.map(\.id))

        #expect(!category.valueIDs.isEmpty)
        #expect(known.isSuperset(of: category.valueIDs))
    }

    @Test func charityShopsAlsoSellSecondHand() {
        #expect(PlaceCategory.charity.valueIDs == ["charity", "secondHand"])
    }

    @Test func fastFashionSearchesOncePerBrand() throws {
        let filters = PlaceCategory.fastFashion.filters(brands: try Fixtures.brands())

        #expect(filters.count == 6)
        #expect(filters.first == #"[shop=clothes]["brand:wikidata"="Q188326"]"#)
    }

    @Test func localFoodCoversFarmShopsAndMarkets() {
        #expect(PlaceCategory.localFood.filters(brands: []) == ["[shop=farm]", "[amenity=marketplace]"])
    }
}
