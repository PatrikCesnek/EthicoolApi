import Foundation

/// The part of the world a value is about. Political facts have no area because they never change the stars.
public enum Area: String, Codable, Sendable {
    case workers, animals, environment, charity
}

/// Every value and tip the app can show. `Config/catalog.json` is the only place where values and wording live.
public struct Catalog: Codable, Sendable {
    public struct Value: Codable, Sendable {
        public let id: String
        public let area: Area
        /// True for something people may want to avoid, such as fast fashion.
        public let isProblem: Bool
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

/// A clothing brand whose business model a public source describes as fast fashion.
public struct FastFashionBrand: Codable, Sendable {
    public let wikidata: String
    public let name: String
    public let source: URL

    public static func load(from url: URL) throws -> [FastFashionBrand] {
        try JSONDecoder().decode([FastFashionBrand].self, from: Data(contentsOf: url))
    }
}
