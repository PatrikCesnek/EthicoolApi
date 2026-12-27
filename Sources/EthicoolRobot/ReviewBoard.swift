import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The private GitHub repository where every suggestion becomes an issue and a label decides about it.
/// Private, because an unchecked suggestion can be wrong and hurt somebody.
struct ReviewBoard: Sendable {
    enum Problem: Error {
        case repositoryIsPublic
    }

    /// What a decision is about. Written into the issue, because numbers and titles can change.
    struct Key: Codable, Hashable, Sendable {
        let place: String
        let value: String
        /// Only for typed places. Other names come from OpenStreetMap.
        let name: String?
        let link: String?

        init(_ suggestion: Suggestion) {
            place = suggestion.place
            value = suggestion.value
            name = suggestion.isTyped ? suggestion.name : nil
            link = suggestion.link
        }

        /// Invisible in the issue. Encoded, so no name or link can break out of it.
        var marker: String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return "<!-- key:\((try? encoder.encode(self))?.base64EncodedString() ?? "") -->"
        }

        init?(issue body: String) {
            guard let text = body.firstMatch(of: /<!-- key:([A-Za-z0-9+\/=]+) -->/)?.1,
                  let data = Data(base64Encoded: String(text)),
                  let key = try? JSONDecoder().decode(Key.self, from: data)
            else { return nil }
            self = key
        }
    }

    struct Decisions: Sendable {
        fileprivate(set) var known: Set<Key> = []
        fileprivate var approved: Set<Key> = []
        fileprivate var rejected: Set<String> = []

        /// A rejection counts for the place and value, whatever link or name is tried next.
        func isRejected(_ key: Key) -> Bool { rejected.contains("\(key.place) \(key.value)") }
        /// An approval counts only for exactly what was seen.
        func isApproved(_ key: Key) -> Bool { approved.contains(key) && !isRejected(key) }
    }

    private struct Repository: Decodable { let `private`: Bool }

    private struct Issue: Decodable {
        struct Label: Decodable { let name: String }

        let body: String?
        let labels: [Label]
    }

    private static let pageSize = 100
    private static let maximumNameLength = 100

    let repository: String
    let token: String
    let send: Downloader.Send

    func decisions() async throws -> Decisions {
        guard try await JSONDecoder().decode(Repository.self, from: call("GET", "", body: nil, expected: 200)).private else {
            throw Problem.repositoryIsPublic
        }
        var decisions = Decisions()
        for page in 1... {
            // All issues, because a label can be removed by accident.
            let data = try await call("GET", "/issues?page=\(page)&per_page=\(Self.pageSize)&state=all", body: nil, expected: 200)
            let issues = try JSONDecoder().decode([Issue].self, from: data)
            for issue in issues {
                guard let key = issue.body.flatMap(Key.init(issue:)) else { continue }
                let labels = Set(issue.labels.map(\.name))
                decisions.known.insert(key)
                if labels.contains("approved") { decisions.approved.insert(key) }
                if labels.contains("rejected") { decisions.rejected.insert("\(key.place) \(key.value)") }
            }
            if issues.count < Self.pageSize { break }
        }
        return decisions
    }

    func add(_ suggestion: Suggestion, name: String, mapPage: URL?, value: Catalog.Value) async throws {
        // Inside backticks GitHub shows text as it is: no mentions, no formatting.
        let name = String(name.replacing(/[`\p{C}]/, with: "").prefix(Self.maximumNameLength))
        let title = value.title["en"] ?? value.id
        let warning = value.needsApproval == true
            ? "\n**Could this put somebody in danger?** Think of the country, the people working there and who runs the place.\n" : ""
        let body = """
            **\(title)** for `\(name)`
            \(warning)
            - Map: \(mapPage?.absoluteString ?? "unknown")
            - Proof: \(suggestion.link.map { "<\($0)>" } ?? "none needed")
            - Confirmations so far: \(suggestion.confirmations)

            Set the label `approved` to publish it at the next refresh, or `rejected` to hide it. \
            What was published before stays in copies others may have made.

            \(Key(suggestion).marker)
            """
        let issue: [String: Any] = ["title": "\(title): \(name)", "body": body, "labels": ["suggestion"]]
        _ = try await call("POST", "/issues", body: JSONSerialization.data(withJSONObject: issue), expected: 201)
    }

    private func call(_ method: String, _ path: String, body: Data?, expected: Int) async throws -> Data {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)\(path)") else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("EthicoolRobot/1.0", forHTTPHeaderField: "User-Agent")
        let (data, status) = try await send(request)
        guard status == expected else { throw DownloadError.status(status) }
        return data
    }
}
