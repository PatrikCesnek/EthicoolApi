import Foundation

/// The part of the world a value is about. Political facts have no area because they never change the stars.
public enum Area: String, Codable, Sendable {
    case workers, animals, environment, charity, inclusion, community
}

/// Every value and tip the app can show. `Config/catalog.json` is the only place where values and wording live.
public struct Catalog: Codable, Sendable {
    public struct Value: Codable, Sendable {
        public let id: String
        /// Nil for practical facts, which help to find a place but never change the stars.
        public let area: Area?
        /// True for something people may want to avoid, such as fast fashion.
        public let isProblem: Bool
        /// Country codes where this value is against the law or showing it could put people in danger.
        public let unavailableIn: [String]?
        /// True when a wrong entry could hurt people, so a suggestion is only published after a check by hand.
        public let needsApproval: Bool?
        /// Texts by language code: en, de, cs, sk.
        public let title: [String: String]
        public let explanation: [String: String]
    }

    public struct Tip: Codable, Sendable {
        public let id: String
        public let text: [String: String]
    }

    public let values: [Value]
    public let tips: [Tip]

    public static func load(from url: URL) throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
    }
}

/// A charity whose shops are often tagged only as second hand on OpenStreetMap.
public struct Charity: Codable, Sendable {
    /// Words in a shop's name that identify the charity.
    public let names: [String]
    public let source: URL

    public static func load(from url: URL) throws -> [Charity] {
        try JSONDecoder().decode([Charity].self, from: Data(contentsOf: url))
    }

    func runs(shopNamed name: String) -> Bool {
        names.contains { name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

/// A clothing brand whose business model a public source describes as fast fashion.
public struct FastFashionBrand: Codable, Sendable {
    public let wikidata: String
    public let name: String
    public let source: URL

    public static func load(from url: URL) throws -> [FastFashionBrand] {
        try JSONDecoder().decode([FastFashionBrand].self, from: Data(contentsOf: url))
    }
}
