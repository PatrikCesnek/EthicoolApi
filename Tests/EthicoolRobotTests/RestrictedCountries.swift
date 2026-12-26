/// Countries where LGBTQ+ places must never be published. Written out a second time on purpose:
/// removing one from `Config/catalog.json` by accident has to fail a test, because people could get hurt.
enum RestrictedCountries {
    static let all = [
        "DZ", "BF", "BI", "CD", "CM", "TD", "KM", "EG", "EH", "ER", "SZ", "ET", "GM", "GH", // Africa
        "GN", "KE", "LR", "LY", "MW", "ML", "MR", "MA", "NE", "NG", "SN", "SL", "SO", "SS",
        "SD", "TZ", "TG", "TN", "UG", "ZM", "ZW",
        "AF", "BD", "BH", "BN", "CN", "GE", "ID", "IR", "IQ", "JO", "KW", "KZ", "KG", "LB", // Asia
        "MY", "MV", "MM", "OM", "PK", "PS", "QA", "SA", "SG", "LK", "SY", "TM", "TR", "AE",
        "UZ", "YE",
        "BG", "BY", "HU", "RU", // Europe
        "GD", "GY", "JM", "PY", "TT", "VC", // Americas
        "KI", "PG", "WS", "SB", "TO", "TV", // Oceania
    ]
}
