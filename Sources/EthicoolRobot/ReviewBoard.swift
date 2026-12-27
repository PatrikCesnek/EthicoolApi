import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The private GitHub repository where every suggestion becomes an issue and a label decides about it.
/// Private, because an unchecked suggestion can be wrong and hurt somebody.
struct ReviewBoard: Sendable {
    enum Decision: Sendable {
        case waiting, approved, rejected
    }

    private struct Issue: Decodable {
        struct Label: Decodable { let name: String }

        let title: String
        let labels: [Label]
    }

    private static let pageSize = 100

    let repository: String
    let token: String
    let send: Downloader.Send

    /// Decisions by suggestion number. Suggestions without an issue are missing.
    func decisions() async throws -> [Int: Decision] {
        var decisions: [Int: Decision] = [:]
        for page in 1... {
            let data = try await call("GET", "?page=\(page)&per_page=\(Self.pageSize)&state=all&labels=suggestion", body: nil, expected: 200)
            let issues = try JSONDecoder().decode([Issue].self, from: data)
            for issue in issues {
                guard let id = issue.title.firstMatch(of: /\[(\d+)\]$/).flatMap({ Int($0.1) }) else { continue }
                let labels = Set(issue.labels.map(\.name))
                decisions[id] = labels.contains("rejected") ? .rejected : labels.contains("approved") ? .approved : .waiting
            }
            if issues.count < Self.pageSize { break }
        }
        return decisions
    }

    func add(_ entry: CommunityEntry, title value: String, confirmations: Int) async throws {
        // Inside backticks GitHub shows text as it is: no mentions, no formatting.
        let name = entry.name.replacing(/[`\p{C}]/, with: "")
        let body = """
            **\(value)** for `\(name)`

            - Map: \(entry.mapPage?.absoluteString ?? "unknown")
            - Proof: \(entry.link.map { "<\($0.absoluteString)>" } ?? "none needed")
            - Confirmations so far: \(confirmations)

            Set the label `approved` to publish it at the next refresh, or `rejected` to hide it for good.
            """
        let issue: [String: Any] = ["title": "\(value): \(name) [\(entry.id)]", "body": body, "labels": ["suggestion"]]
        _ = try await call("POST", "", body: JSONSerialization.data(withJSONObject: issue), expected: 201)
    }

    private func call(_ method: String, _ path: String, body: Data?, expected: Int) async throws -> Data {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/issues\(path)") else { throw URLError(.badURL) }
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
