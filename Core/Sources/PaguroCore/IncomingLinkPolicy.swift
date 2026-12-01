import Foundation

/// A configured account that can receive a link from outside Paguro.
public struct IncomingLinkAccount: Equatable, Sendable {
    public let id: UUID
    public let homeAddress: String

    public init(id: UUID, homeAddress: String) {
        self.id = id
        self.homeAddress = homeAddress
    }
}

/// How well an account home fits a link.
enum IncomingLinkMatch {
    case exact
    case possible
    case different
}

public enum IncomingLinkPolicy {
    public static let maximumURLBytes = 4_096

    public static func validatedURL(_ input: String) -> URL? {
        IncomingLinkAddress(input)?.url
    }

    /// Foundation can add escapes to absoluteString that change a browser route.
    public static func addressString(for url: URL) -> String? {
        guard url.baseURL == nil else { return nil }
        return String(data: url.dataRepresentation, encoding: .utf8)
    }

    /// Returns candidates in input order, with a known tenant preferred over
    /// accounts whose home does not identify that tenant.
    public static func matchingAccountIDs(
        for url: URL,
        accounts: [IncomingLinkAccount]
    ) -> [UUID] {
        guard let address = addressString(for: url), let target = IncomingLinkAddress(address) else { return [] }

        var exact: [UUID] = []
        var possible: [UUID] = []
        for account in accounts {
            guard let home = IncomingLinkAddress(account.homeAddress) else { continue }
            switch match(target: target, home: home) {
            case .exact: exact.append(account.id)
            case .possible: possible.append(account.id)
            case .different: break
            }
        }

        var seen: Set<UUID> = []
        return (exact.isEmpty ? possible : exact).filter { seen.insert($0).inserted }
    }

    private static func match(target: IncomingLinkAddress, home: IncomingLinkAddress) -> IncomingLinkMatch {
        guard target.scheme == home.scheme, target.port == home.port else { return .different }
        if let slackMatch = SlackLinkRule.compare(target: target, home: home) { return slackMatch }
        return target.host == home.host ? .exact : .different
    }
}
