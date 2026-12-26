import Testing
@testable import EthicoolRobot

struct PlaceCategoryTests {
    @Test(arguments: PlaceCategory.allCases)
    func usesOnlyValuesFromTheCatalog(category: PlaceCategory) throws {
        let known = Set(try Fixtures.catalog().values.map(\.id))

        #expect(!category.valueIDs.isEmpty)
        #expect(known.isSuperset(of: category.valueIDs))
    }

    @Test(arguments: PlaceCategory.allCases)
    func filtersAreFinishedText(category: PlaceCategory) throws {
        for filter in category.filters(brands: try Fixtures.brands()) {
            #expect(!filter.contains("\\"))
            #expect(filter.hasPrefix("[") && filter.hasSuffix("]"))
        }
    }

    @Test func lgbtqPlacesAreSuitableForEveryone() {
        let filters = PlaceCategory.lgbtqWelcoming.filters(brands: []).joined()

        #expect(filters.contains("|cafe|"))
        #expect(filters.contains("[shop!=erotic]"))
        #expect(!filters.contains("sauna"))
    }

    @Test func charityShopsAlsoSellSecondHand() {
        #expect(PlaceCategory.charity.valueIDs == ["charity", "secondHand"])
    }

    @Test func fastFashionSearchesOncePerBrand() throws {
        let filters = PlaceCategory.fastFashion.filters(brands: try Fixtures.brands())

        #expect(filters.count == 6)
        #expect(filters.first == #"[shop=clothes]["brand:wikidata"="Q188326"]"#)
    }

    @Test func secondHandLeavesOutVehicleDealers() {
        #expect(PlaceCategory.secondHand.filters(brands: []) == [
            "[shop=second_hand]",
            #"[second_hand=only][shop!~"^(car|car_repair|caravan|motorcycle|truck)$"]"#
        ])
    }

    @Test func localFoodCoversFarmShopsAndMarkets() {
        #expect(PlaceCategory.localFood.filters(brands: []) == ["[shop=farm]", "[amenity=marketplace]"])
    }
}
