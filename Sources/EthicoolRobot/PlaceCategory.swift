/// A kind of place the robot collects. The order decides which icon a place gets when several fit: first wins.
public enum PlaceCategory: String, CaseIterable, Codable, Sendable {
    case animalShelter, charity, secondHand, organic, fairTrade, vegan
    case lgbtqWelcoming, handmade, localFood, communityOwned, fastFashion

    /// Places suitable for everyone who opens the app.
    private static let socialPlaces = [
        "bar", "pub", "cafe", "restaurant", "nightclub", "fast_food", "ice_cream", "community_centre", "social_facility",
        "library", "place_of_worship", "theatre", "arts_centre", "cinema", "pharmacy", "clinic", "doctors", "veterinary"
    ].joined(separator: "|")

    /// The catalog values a place in this category earns.
    public var valueIDs: [String] {
        switch self {
        case .charity: [rawValue, PlaceCategory.secondHand.rawValue]
        default: [rawValue]
        }
    }

    /// The OpenStreetMap tags that identify this category.
    public func filters(brands: [FastFashionBrand]) -> [String] {
        switch self {
        case .animalShelter: ["[amenity=animal_shelter]"]
        case .charity: ["[shop=charity]"]
        // Used vehicle dealers are tagged second_hand=only too, but they are not what "reuse" means here.
        case .secondHand: [
            "[shop=second_hand]",
            #"[second_hand=only][shop!~"^(car|car_repair|caravan|motorcycle|truck)$"]"#
        ]
        case .organic: ["[organic=only]"]
        case .fairTrade: ["[fair_trade=only]"]
        case .vegan: [#"["diet:vegan"=only]"#]
        case .lgbtqWelcoming: [
            #"[lgbtq~"^(primary|only|welcome)$"][amenity~"^(\#(Self.socialPlaces))$"]"#,
            #"[lgbtq~"^(primary|only|welcome)$"][shop][shop!=erotic]"#,
            #"[lgbtq~"^(primary|only|welcome)$"][tourism~"^(hotel|guest_house|hostel)$"]"#,
            #"[lgbtq~"^(primary|only|welcome)$"][office=association]"#
        ]
        case .handmade: [#"[craft~"^(handicraft|pottery|basket_maker)$"]"#, "[shop=pottery]"]
        // Exact values first: the server answers these in seconds, a search by pattern takes minutes.
        case .communityOwned: ["[shop]", #"[amenity~"^(cafe|restaurant|pub|bar)$"]"#].flatMap { place in
            [
                #"["operator:type"=cooperative]"#, #"["operator:type"=community]"#,
                "[ownership=cooperative]", "[ownership=community]", "[cooperative=yes]"
            ].map { $0 + place }
        }
        case .localFood: ["[shop=farm]", "[amenity=marketplace]"]
        case .fastFashion: brands.map { #"[shop=clothes]["brand:wikidata"="\#($0.wikidata)"]"# }
        }
    }
}
