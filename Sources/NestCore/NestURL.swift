import Foundation

/// `nest://` links can come from any app or web page, so only one exact shape is accepted.
public enum NestURL {
    /// The folder in `nest://open?folder=<uuid>`; nil for anything else.
    public static func folderID(from url: URL) -> UUID? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme == "nest", parts.host == "open", parts.path.isEmpty,
            parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
            let query = parts.queryItems, query.count == 1, query[0].name == "folder",
            let value = query[0].value
        else { return nil }
        return UUID(uuidString: value)
    }
}
