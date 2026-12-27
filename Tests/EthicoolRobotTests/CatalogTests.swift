import Foundation
import Testing
@testable import EthicoolRobot

struct CatalogTests {
    @Test func everyTextExistsInAllLanguages() throws {
        let catalog = try Fixtures.catalog()
        let texts = catalog.values.flatMap { [$0.title, $0.explanation] } + catalog.tips.map(\.text)

        #expect(texts.count == 42)
        for text in texts {
            #expect(Set(text.keys) == ["en", "de", "cs", "sk"])
            #expect(text.values.allSatisfy { !$0.isEmpty })
        }
    }

    @Test func idsAreUnique() throws {
        let catalog = try Fixtures.catalog()

        #expect(Set(catalog.values.map(\.id)).count == catalog.values.count)
        #expect(Set(catalog.tips.map(\.id)).count == catalog.tips.count)
    }

    @Test func valuesThatCouldHurtPeopleNeedApproval() throws {
        let values = try Fixtures.catalog().values

        #expect(values.filter { $0.needsApproval == true }.map(\.id) == ["lgbtqWelcoming", "againstDiscrimination"])
        #expect(values.filter { $0.area == .inclusion }.map(\.id) == ["lgbtqWelcoming", "againstDiscrimination", "disabilityEmployment"])
        #expect(values.first { $0.id == "locallyOwned" }?.area == .community)
    }

    @Test func onlyRealCountryCodesAreListed() throws {
        let known = Set(Locale.Region.isoRegions.map(\.identifier))
        let restricted = try Fixtures.catalog().values.filter { $0.unavailableIn != nil }

        // Also discrimination: a group for LGBTQ+ people could be added under that name.
        #expect(restricted.map(\.id) == ["lgbtqWelcoming", "againstDiscrimination"])
        for value in restricted {
            #expect(value.unavailableIn?.count == RestrictedCountries.all.count)
            #expect(known.isSuperset(of: value.unavailableIn ?? []))
        }
    }

    @Test(arguments: RestrictedCountries.all)
    func sensitiveValuesAreNotAvailable(country: String) throws {
        for value in try Fixtures.catalog().values where value.needsApproval == true {
            #expect(value.unavailableIn?.contains(country) == true, "\(value.id)")
        }
    }

    @Test func everyCharityHasNamesAndASecureSource() throws {
        for charity in try Fixtures.charities() {
            #expect(charity.source.scheme == "https")
            // Short names would match unrelated shops.
            #expect(!charity.names.isEmpty && charity.names.allSatisfy { $0.count >= 5 })
        }
    }

    @Test func everyFastFashionBrandHasASecureSource() throws {
        let brands = try Fixtures.brands()

        #expect(brands.count == 6)
        #expect(brands.allSatisfy { $0.source.scheme == "https" })
        #expect(brands.allSatisfy { $0.wikidata.wholeMatch(of: /Q\d+/) != nil })
    }
}
