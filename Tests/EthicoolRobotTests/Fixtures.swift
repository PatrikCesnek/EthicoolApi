import Foundation
@testable import EthicoolRobot

/// Tests read the real configuration, so a broken text or brand fails the build before it is published.
enum Fixtures {
    static let config = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Config")
    static let catalogURL = config.appending(path: "catalog.json")
    static let brandsURL = config.appending(path: "fast-fashion.json")

    static func catalog() throws -> Catalog { try Catalog.load(from: catalogURL) }
    static func charities() throws -> [Charity] { try Charity.load(from: config.appending(path: "charities.json")) }
    static func brands() throws -> [FastFashionBrand] { try FastFashionBrand.load(from: brandsURL) }
}
