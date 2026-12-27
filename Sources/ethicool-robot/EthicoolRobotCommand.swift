import EthicoolRobot
import Foundation

@main
struct EthicoolRobotCommand {
    private static let usage = """
        Usage (run from the project folder):
          ethicool-robot refresh [--all | --only <category>] --data <folder>
          ethicool-robot collect --community <folder>
          ethicool-robot publish --data <folder> --community <folder> --output <folder>
          ethicool-robot check --data <folder>
        Categories: \(PlaceCategory.allCases.map(\.rawValue).joined(separator: ", "))
        """

    private enum Command {
        case refreshOldest(data: URL)
        case refreshAll(data: URL)
        case refreshOnly(PlaceCategory, data: URL)
        case collect(community: URL)
        case publish(data: URL, community: URL, output: URL)
        case check(data: URL)

        init?(_ arguments: [String]) {
            switch arguments.count {
            case 3 where arguments[0] == "refresh" && arguments[1] == "--data":
                self = .refreshOldest(data: URL(filePath: arguments[2]))
            case 4 where arguments[0] == "refresh" && arguments[1] == "--all" && arguments[2] == "--data":
                self = .refreshAll(data: URL(filePath: arguments[3]))
            case 5 where arguments[0] == "refresh" && arguments[1] == "--only" && arguments[3] == "--data":
                guard let category = PlaceCategory(rawValue: arguments[2]) else { return nil }
                self = .refreshOnly(category, data: URL(filePath: arguments[4]))
            case 3 where arguments[0] == "collect" && arguments[1] == "--community":
                self = .collect(community: URL(filePath: arguments[2]))
            case 7 where arguments[0] == "publish" && arguments[1] == "--data" && arguments[3] == "--community" && arguments[5] == "--output":
                self = .publish(
                    data: URL(filePath: arguments[2]), community: URL(filePath: arguments[4]), output: URL(filePath: arguments[6])
                )
            case 3 where arguments[0] == "check" && arguments[1] == "--data":
                self = .check(data: URL(filePath: arguments[2]))
            default:
                return nil
            }
        }
    }

    static func main() async {
        guard let command = Command(Array(CommandLine.arguments.dropFirst())) else {
            print(usage)
            exit(2)
        }
        do {
            try await run(command)
        } catch {
            print("Failed: \(error)")
            exit(1)
        }
    }

    private static func run(_ command: Command) async throws {
        let config = URL(filePath: "Config")
        let brands = try FastFashionBrand.load(from: config.appending(path: "fast-fashion.json"))
        let catalog = try Catalog.load(from: config.appending(path: "catalog.json"))
        let excludedCountries = catalog.values.reduce(into: [PlaceCategory: [String]]()) { countries, value in
            if let category = PlaceCategory(rawValue: value.id) { countries[category] = value.unavailableIn }
        }
        let today = Date.now.formatted(.iso8601.year().month().day())
        func refresh(_ data: URL) -> Refresh {
            Refresh(downloader: .live, store: SnapshotStore(directory: data), brands: brands, excludedCountries: excludedCountries)
        }

        switch command {
        case .refreshOldest(let data):
            print("Refreshed \(try await refresh(data).refreshOldest(today: today).rawValue)")
        case .refreshAll(let data):
            let failures = await refresh(data).refreshAll(today: today)
            failures.forEach { print("\($0.key.rawValue) failed: \($0.value)") }
            if !failures.isEmpty { exit(1) }
        case .refreshOnly(let category, let data):
            try await refresh(data).refresh(category, today: today)
            print("Refreshed \(category.rawValue)")
        case .collect(let community):
            let store = CommunityStore(directory: community)
            guard let access = SuggestionCollector.Access(environment: ProcessInfo.processInfo.environment) else {
                print("Suggestions are not set up yet")
                return
            }
            let collector = SuggestionCollector(access: access, catalog: catalog, send: Downloader.liveSend, downloader: .live)
            do {
                let result = try await collector.collect(previous: store.load())
                try store.save(result.entries)
                // Only numbers: the log of the workflow is public.
                print("Published \(result.entries.count { $0.isPublished }), open \(result.entries.count { !$0.isPublished })")
                if let problem = result.reviewProblem { throw problem }
            } catch {
                try store.save(CommunityEntry.safe(store.load(), catalog: catalog))
                throw error
            }
        case .publish(let data, let community, let output):
            let store = SnapshotStore(directory: data)
            let snapshots = try PlaceCategory.allCases.reduce(into: [:]) { $0[$1] = try store.load($1) }
            let charities = try Charity.load(from: config.appending(path: "charities.json"))
            let places = PlaceBuilder(catalog: catalog, brands: brands, charities: charities).places(
                from: snapshots, community: try CommunityStore(directory: community).load()
            )
            guard !places.isEmpty else {
                print("Nothing to publish. The current version stays online.")
                exit(1)
            }
            try TilePublisher.publish(places, catalog: catalog, to: output)
            print("Published \(places.count) places")
        case .check(let data):
            let outdated = try refresh(data).outdated(today: today, limitInDays: 21)
            guard outdated.isEmpty else {
                print("Older than 21 days: \(outdated.map(\.rawValue).joined(separator: ", "))")
                exit(1)
            }
            print("All data is fresh")
        }
    }
}
