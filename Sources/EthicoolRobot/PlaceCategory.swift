/// A kind of place the robot collects. The order decides which icon a place gets when several fit: first wins.
public enum PlaceCategory: String, CaseIterable, Codable, Sendable {
    case animalShelter, charity, secondHand, organic, fairTrade, vegan, localFood, fastFashion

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
        case .localFood: ["[shop=farm]", "[amenity=marketplace]"]
        case .fastFashion: brands.map { #"[shop=clothes]["brand:wikidata"="\#($0.wikidata)"]"# }
        }
    }
}
