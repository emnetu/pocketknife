import Foundation

/// The only thing the sandboxed Finder extension may say to the app: these files, this action.
public struct FinderRequest: Codable, Equatable, Sendable {
    public var action: String
    public var paths: [String]
    public init(action: String, paths: [String]) {
        self.action = action
        self.paths = paths
    }

    public var url: URL? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        var parts = URLComponents()
        parts.scheme = AppInfo.urlScheme
        parts.host = "finder"
        parts.queryItems = [URLQueryItem(name: "r", value: data.base64EncodedString())]
        return parts.url
    }

    public init?(url: URL) {
        guard url.scheme == AppInfo.urlScheme, url.host == "finder",
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "r" })?.value,
              let data = Data(base64Encoded: value),
              let request = try? JSONDecoder().decode(FinderRequest.self, from: data)
        else { return nil }
        self = request
    }
}
