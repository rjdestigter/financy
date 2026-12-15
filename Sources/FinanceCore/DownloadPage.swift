import Foundation

/// The bank page an account's statements are downloaded from. Financy only opens it in the person's browser: it never
/// fetches the page, signs in or downloads anything. Only https links are kept.
public extension Account {
    /// Why a typed link isn't kept.
    enum DownloadPageProblem: Error, Equatable, Sendable {
        /// Not a web address, or one without a site.
        case unreadable
        /// A way in other than https, such as http, file or javascript.
        case notHTTPS
        /// A name or password before the site, which would sit in the data file (and can disguise where it goes).
        case signInDetails

        public var message: String {
            switch self {
            case .unreadable: "That isn't a web address."
            case .notHTTPS: "The link must start with https://."
            case .signInDetails: "Leave your sign-in details out of the link."
            }
        }
    }

    /// The only scheme a download page may use.
    static let downloadPageScheme = "https"
    /// Left off the front of the site's name in "Download from example.com".
    static let downloadPageHostPrefix = "www."

    /// The https link typed text stands for. Text with no scheme ("example.com/statements") is taken as https; any
    /// other scheme, a missing site and sign-in details are refused.
    static func checkDownloadPage(_ text: String) -> Result<URL, DownloadPageProblem> {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return .failure(.unreadable) }
        guard let parts = URLComponents(string: hasScheme(typed) ? typed : "\(downloadPageScheme)://\(typed)") else {
            return .failure(.unreadable)
        }
        guard parts.scheme?.lowercased() == downloadPageScheme else { return .failure(.notHTTPS) }
        guard parts.user == nil, parts.password == nil else { return .failure(.signInDetails) }
        guard let host = parts.host, !host.isEmpty, let url = parts.url else { return .failure(.unreadable) }
        return .success(url)
    }

    /// `checkDownloadPage`'s link, or nil when it's refused.
    static func downloadURL(from text: String) -> URL? { try? checkDownloadPage(text).get() }

    /// The saved page as a link to open: nil when there's none, or what's saved isn't a link that would be kept.
    var downloadURL: URL? { downloadPage.flatMap(Account.downloadURL(from:)) }

    /// The site the saved page is on, without "www.": "example.com".
    var downloadSite: String? {
        guard let host = downloadURL?.host()?.lowercased() else { return nil }
        let prefix = Account.downloadPageHostPrefix
        return host.hasPrefix(prefix) ? String(host.dropFirst(prefix.count)) : host
    }

    /// Whether text starts with a scheme ("https://", "javascript:") rather than a site: what comes before the first
    /// colon is a scheme when a "//" follows it or it has no dot, so "example.com:8443/x" is a site with a port.
    private static func hasScheme(_ text: String) -> Bool {
        guard let colon = text.firstIndex(of: ":") else { return false }
        let before = text[..<colon]
        guard before.first?.isLetter == true,
              before.allSatisfy({ $0.isLetter || $0.isNumber || "+.-".contains($0) }) else { return false }
        return text[colon...].hasPrefix("://") || !before.contains(".")
    }
}
