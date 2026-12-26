/// Turns values into 0 to 5 stars.
///
/// The stars say whether we know something good or a problem, not how many facts we happen to have.
/// A farmer with one good fact is not worse than a shop with three in the same area.
public enum Score {
    static let notChecked = 2.5
    static let onlyProblems = 2.0
    /// Good things never outweigh a known problem.
    static let goodWithProblem = 3.0

    public static func stars(for values: [Catalog.Value]) -> Double {
        let goodAreas = Set(values.filter { !$0.isProblem }.compactMap(\.area))
        let hasProblem = values.contains(where: \.isProblem)
        return switch (goodAreas.count, hasProblem) {
        case (0, false): notChecked
        case (0, true): onlyProblems
        case (_, true): goodWithProblem
        case (1, false): 4
        case (2, false): 4.5
        default: 5
        }
    }
}
