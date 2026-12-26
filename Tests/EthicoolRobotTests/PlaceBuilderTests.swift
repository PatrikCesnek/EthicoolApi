import Foundation
import Testing
@testable import EthicoolRobot

struct PlaceBuilderTests {
    private let date = "2026-12-25"

    private func row(_ id: String, _ name: String?, latitude: Double = 50, longitude: Double = 14, brand: String? = nil) -> OSMRow {
        OSMRow(id: id, latitude: latitude, longitude: longitude, name: name, brand: brand)
    }

    private func places(_ rows: [PlaceCategory: [OSMRow]]) throws -> [Place] {
        PlaceBuilder(catalog: try Fixtures.catalog(), brands: try Fixtures.brands(), charities: try Fixtures.charities())
            .places(from: rows.mapValues { Snapshot(rows: $0, date: date) })
    }

    /// Moves north by the given distance. One degree of latitude is about 111,195 m.
    private func north(_ meters: Double) -> Double { 50 + meters / 111_195 }

    @Test func anOrganicFarmShopIsOnePlaceWithBothFacts() throws {
        let shop = row("node/1", "Green Farm", latitude: 50.1234567)
        let places = try places([.localFood: [shop], .organic: [shop]])

        let place = try #require(places.first)
        #expect(places.count == 1)
        #expect(place.category == .organic)
        #expect(place.score == 4.0)
        #expect(place.lat == 50.12346)
        #expect(place.facts == ["organic", "localFood"].map {
            Fact(value: $0, source: URL(string: "https://www.openstreetmap.org/node/1")!, date: date)
        })
    }

    @Test func aCharityShopNamesEachFactOnce() throws {
        let shop = row("node/1", "Helping Hand")
        let place = try #require(try places([.charity: [shop], .secondHand: [shop]]).first)

        #expect(place.facts.map(\.value) == ["charity", "secondHand"])
        #expect(place.score == 4.5)
    }

    @Test(arguments: ["Oxfam Bookshop", "THE SALVATION ARMY Thrift Store", "Emmaüs Niort", "Røde Kors butik"])
    func aKnownCharityTaggedOnlyAsSecondHandIsACharity(name: String) throws {
        let place = try #require(try places([.secondHand: [row("node/1", name)]]).first)

        #expect(place.category == .charity)
        #expect(place.score == 4.5)
        #expect(place.facts.map(\.value) == ["charity", "secondHand"])
        #expect(place.facts.map { $0.source.host() } == ["en.wikipedia.org", "www.openstreetmap.org"])
    }

    @Test func wheelchairAccessIsAFactButNeverChangesTheStars() throws {
        let shop = OSMRow(id: "node/1", latitude: 1, longitude: 2, name: "Retro", brand: nil, isWheelchairAccessible: true)
        let place = try #require(try places([.secondHand: [shop]]).first)

        #expect(place.facts.map(\.value) == ["secondHand", "wheelchair"])
        #expect(place.score == 4)
        #expect(place.category == .secondHand)
    }

    @Test func charityNamesCountOnlyForSecondHandShops() throws {
        let places = try places([
            .secondHand: [row("node/1", "Book Off"), row("node/2", nil)],
            .localFood: [row("node/3", "Oxfam Market")]
        ])

        #expect(places.flatMap(\.facts).allSatisfy { $0.value != "charity" })
    }

    @Test func mergesThePointAndTheBuildingOfTheSameShop() throws {
        let places = try places([
            .secondHand: [row("way/7", "RETRO", latitude: north(20))],
            .organic: [row("node/9", "Retro")]
        ])

        #expect(places.map(\.id) == ["node/9"])
        #expect(places.first?.facts.map(\.source.lastPathComponent) == ["7", "9"])
    }

    @Test func keepsTwoBranchesApart() throws {
        let places = try places([.secondHand: [row("node/1", "Retro"), row("node/2", "Retro", latitude: north(60))]])

        #expect(places.count == 2)
    }

    @Test func mergesAcrossTheDateLineAndFarNorth() throws {
        let places = try places([.secondHand: [
            row("node/1", "Retro", latitude: 70, longitude: 179.9999),
            row("node/2", "Retro", latitude: 70, longitude: -179.9999)
        ]])

        #expect(places.count == 1)
    }

    @Test func keepsUnnamedAndDifferentlyNamedNeighboursApart() throws {
        let places = try places([.secondHand: [
            row("node/1", nil), row("node/2", nil), row("node/3", "A"), row("node/4", "B")
        ]])

        #expect(places.count == 4)
    }

    @Test func aFastFashionFactLinksToTheBrandSource() throws {
        let place = try #require(try places([.fastFashion: [row("node/1", "H&M", brand: "Q188326")]]).first)

        #expect(place.score == 2.0)
        #expect(place.facts.map(\.source.absoluteString) == ["https://en.wikipedia.org/wiki/H%26M"])
    }

    @Test func aBrandRemovedFromTheListLosesItsFactAtOnce() throws {
        #expect(try places([.fastFashion: [row("node/1", "Other", brand: "Q1")]]).isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func mergingStaysFast() throws {
        let rows = (0..<100_000).map { row("node/\($0)", "Oxfam", latitude: -80 + Double($0) * 0.0015) }

        let start = ContinuousClock.now
        #expect(try places([.charity: rows]).count == 100_000)
        #expect(ContinuousClock.now - start < .seconds(10))
    }
}
