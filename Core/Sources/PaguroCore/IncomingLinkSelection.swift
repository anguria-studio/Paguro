import Foundation

/// The addresses that a selection in another app offers.
public struct IncomingLinkSelection: Equatable, Sendable {
    /// Link targets. Each one must be valid.
    public var destinations: [String]
    /// Visible text. It can be a title, or it can repeat the destination.
    public var texts: [String]

    public init(destinations: [String] = [], texts: [String] = []) {
        self.destinations = destinations
        self.texts = texts
    }

    /// The address that every representation agrees on.
    public var url: URL? {
        let targets = destinations.compactMap { IncomingLinkAddress($0) }
        guard targets.count == destinations.count else { return nil }
        let visibleAddresses = texts.compactMap { IncomingLinkAddress($0) }
        guard !targets.isEmpty || visibleAddresses.count == texts.count else { return nil }
        let addresses = targets + visibleAddresses
        guard let first = addresses.first,
              addresses.allSatisfy({ $0.hasSameDestination(as: first) }) else { return nil }
        return first.url
    }
}
