import Foundation

/// Compares a link with a Slack account home.
///
/// Slack uses one app host for every workspace and one permalink host for each
/// workspace, so the host alone does not identify the account.
enum SlackLinkRule {
    /// Returns nil when either address is outside the Slack app and its workspaces.
    static func compare(target: IncomingLinkAddress, home: IncomingLinkAddress) -> IncomingLinkMatch? {
        guard let targetSite = Site(host: target.host),
              let homeSite = Site(host: home.host) else { return nil }
        guard let targetPath = Path(target.encodedPath),
              let homePath = Path(home.encodedPath) else { return .different }

        let sameHost = target.host == home.host
        // The generic Slack app can open a workspace permalink. Restrict this
        // exception to HTTPS and a known deep link between the app and a tenant.
        let canCrossHosts = target.scheme == "https" && target.port == 443
            && targetPath.isDeepLink && (targetSite == .app) != (homeSite == .app)
        guard sameHost || canCrossHosts else { return .different }

        if let targetID = targetPath.tenantID, let homeID = homePath.tenantID {
            return targetID == homeID ? .exact : .different
        }
        if sameHost { return targetSite == .app ? .possible : .exact }
        let genericAppCanOpen = targetSite == .tenant && homePath.isGenericHome
        return genericAppCanOpen ? .possible : .different
    }

    private enum Site: Equatable {
        case app
        case tenant

        private static let reservedHosts: Set<Substring> = [
            "admin", "api", "app", "docs", "edge", "enterprise", "files", "help", "hooks",
            "huddle", "platform", "signin", "status", "www",
        ]

        init?(host: String) {
            if host == "app.slack.com" {
                self = .app
                return
            }
            let labels = host.split(separator: ".")
            guard labels.suffix(2).elementsEqual(["slack", "com"]),
                  let first = labels.first, !Self.reservedHosts.contains(first),
                  !host.hasSuffix("."),
                  labels.count == 3 || (labels.count == 4 && labels[1] == "enterprise") else { return nil }
            self = .tenant
        }
    }

    private struct Path {
        let tenantID: String?
        let isDeepLink: Bool
        let isGenericHome: Bool

        init?(_ path: String) {
            // The browser normalizes dot segments before loading a page.
            var segments: [String] = []
            for rawSegment in path.split(separator: "/", omittingEmptySubsequences: false).dropFirst() {
                guard let segment = rawSegment.removingPercentEncoding,
                      !segment.contains("/"), !segment.contains("\\") else { return nil }
                switch segment {
                case ".": break
                case "..": _ = segments.popLast()
                default: segments.append(segment)
                }
            }
            if segments.last == "" { segments.removeLast() }
            guard !segments.contains("") else { return nil }

            let id = segments.dropFirst().first
            if segments.first == "client", let id, Self.isSlackID(id, prefixes: "TE") {
                tenantID = id
                isDeepLink = true
            } else {
                tenantID = nil
                isDeepLink = Self.isArchiveLink(segments)
            }
            isGenericHome = segments.isEmpty || segments == ["client"]
        }

        private static func isArchiveLink(_ segments: [String]) -> Bool {
            guard (2...3).contains(segments.count), segments[0] == "archives",
                  isSlackID(segments[1], prefixes: "CDG") else { return false }
            if segments.count == 2 { return true }
            let message = segments[2]
            return message.first == "p" && message.count > 1
                && message.dropFirst().utf8.allSatisfy(isDigit)
        }

        private static func isSlackID(_ id: String, prefixes: String) -> Bool {
            guard id.count > 1, let first = id.first, prefixes.contains(first) else { return false }
            return id.dropFirst().utf8.allSatisfy {
                isDigit($0) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0)
            }
        }

        private static func isDigit(_ byte: UInt8) -> Bool {
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
        }
    }
}
