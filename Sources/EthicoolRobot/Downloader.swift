import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum DownloadError: Error, Equatable {
    case status(Int)
}

/// Asks the OpenStreetMap search server for data and is patient when it is busy.
public struct Downloader: Sendable {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)
    public typealias Sleep = @Sendable (Duration) async throws -> Void

    private static let server = URL(string: "https://overpass-api.de/api/interpreter")!
    private static let pauses: [Duration] = [.seconds(30), .seconds(60), .seconds(120)]

    private let send: Send
    let sleep: Sleep

    public init(send: @escaping Send, sleep: @escaping Sleep) {
        self.send = send
        self.sleep = sleep
    }

    public static let liveSend: Send = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    public static let live = Downloader(send: liveSend, sleep: { try await Task.sleep(for: $0) })

    public func table(query: String) async throws -> String {
        for pause in Self.pauses {
            do {
                return try await attempt(query)
            } catch {
                try await sleep(pause)
            }
        }
        return try await attempt(query)
    }

    private func attempt(_ query: String) async throws -> String {
        var request = URLRequest(url: Self.server, timeoutInterval: 240)
        request.httpMethod = "POST"
        request.setValue("EthicoolRobot/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        request.httpBody = Data("data=\(encoded)".utf8)

        let (data, status) = try await send(request)
        guard status == 200 else { throw DownloadError.status(status) }
        return String(decoding: data, as: UTF8.self)
    }
}
