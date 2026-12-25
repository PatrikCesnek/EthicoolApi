/// Turns values into 0 to 5 stars. A place with no values gets the neutral score.
public enum Score {
    static let neutral = 2.5
    static let range = 0.0...5.0
    /// The most one area can add or remove, so no single topic decides the whole score.
    static let areaRange = -1.5...1.5

    public static func stars(for values: [Catalog.Value]) -> Double {
        let pointsByArea = Dictionary(grouping: values, by: \.area)
            .mapValues { $0.reduce(0) { $0 + $1.points }.clamped(to: areaRange) }
        return (neutral + pointsByArea.values.reduce(0, +)).clamped(to: range)
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
