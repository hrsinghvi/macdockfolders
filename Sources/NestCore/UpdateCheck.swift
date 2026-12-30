import Foundation

/// Asks GitHub whether a newer release exists. Nest's only network call.
public enum UpdateCheck {
    public enum Failure: Error {
        /// Nothing has been released yet.
        case noRelease
        case badResponse
    }

    /// False when either version is not dot-separated numbers, with an optional leading "v".
    public static func isNewer(_ tag: String, than current: String) -> Bool {
        guard var new = numbers(tag), var old = numbers(current) else { return false }
        let count = max(new.count, old.count)
        new += Array(repeating: 0, count: count - new.count)
        old += Array(repeating: 0, count: count - old.count)
        return old.lexicographicallyPrecedes(new)
    }

    public static func latest() async throws -> (tag: String, page: URL) {
        let api = "https://api.github.com/repos/hrsinghvi/macdockfolders/releases/latest"
        var request = URLRequest(url: URL(string: api)!)
        request.setValue("Nest", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        return try release(from: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static func release(from data: Data, status: Int) throws -> (tag: String, page: URL) {
        struct Release: Decodable {
            let tagName: String
            let htmlUrl: URL
        }
        if status == 404 { throw Failure.noRelease }
        guard status == 200 else { throw Failure.badResponse }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(Release.self, from: data)
        // The page is opened in the browser, so it must really be on GitHub.
        guard release.htmlUrl.scheme == "https", release.htmlUrl.host() == "github.com" else {
            throw Failure.badResponse
        }
        return (release.tagName, release.htmlUrl)
    }

    private static func numbers(_ version: String) -> [Int]? {
        let bare = version.hasPrefix("v") ? version.dropFirst() : version[...]
        let parts = bare.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { UInt($0).map(Int.init(clamping:)) }
        return numbers.count == parts.count ? numbers : nil
    }
}
