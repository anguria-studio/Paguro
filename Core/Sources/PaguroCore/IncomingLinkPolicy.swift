import Darwin
import Foundation

/// A configured account that can receive a link from outside Paguro.
public struct IncomingLinkAccount: Equatable, Sendable {
    public let id: UUID
    public let homeURL: URL

    public init(id: UUID, homeURL: URL) {
        self.id = id
        self.homeURL = homeURL
    }
}

public enum IncomingLinkPolicy {
    public static let maximumURLBytes = 4_096

    public static func validatedURL(_ input: String) -> URL? {
        WebLink(input)?.url
    }

    /// Returns candidates in input order, with a known tenant preferred over
    /// accounts whose home URL does not identify that tenant.
    public static func matchingAccountIDs(
        for url: URL,
        accounts: [IncomingLinkAccount]
    ) -> [UUID] {
        guard url.baseURL == nil, let target = WebLink(url.absoluteString) else { return [] }

        var exact: [UUID] = []
        var possible: [UUID] = []
        for account in accounts {
            guard account.homeURL.baseURL == nil,
                  let home = WebLink(account.homeURL.absoluteString) else { continue }
            switch match(target: target, home: home) {
            case .exact: exact.append(account.id)
            case .possible: possible.append(account.id)
            case nil: break
            }
        }

        var seen: Set<UUID> = []
        return (exact.isEmpty ? possible : exact).filter { seen.insert($0).inserted }
    }

    private enum Match {
        case exact
        case possible
    }

    private static func match(target: WebLink, home: WebLink) -> Match? {
        guard target.scheme == home.scheme, target.port == home.port else { return nil }
        let sameHost = target.host == home.host
        guard let targetSite = SlackSite(host: target.host),
              let homeSite = SlackSite(host: home.host) else { return sameHost ? .exact : nil }
        guard let targetPath = SlackPath(target.encodedPath),
              let homePath = SlackPath(home.encodedPath) else { return nil }

        if sameHost {
            if let targetID = targetPath.tenantID, let homeID = homePath.tenantID {
                return targetID == homeID ? .exact : nil
            }
            return targetSite == .app ? .possible : .exact
        }

        // The generic Slack app can open a workspace permalink. Restrict this
        // exception to HTTPS and a known deep link between the app and a tenant.
        guard target.scheme == "https", target.port == 443, targetPath.isDeepLink,
              (targetSite == .app) != (homeSite == .app) else { return nil }
        if let targetID = targetPath.tenantID, let homeID = homePath.tenantID {
            return targetID == homeID ? .exact : nil
        }
        if targetSite == .tenant, homeSite == .app, homePath.isGenericHome {
            return .possible
        }
        return nil
    }

    private struct WebLink {
        private static let surroundingSpaces = CharacterSet(charactersIn: " \u{00A0}")
        private static let hexDigits = Array("0123456789ABCDEF".utf8)

        let url: URL
        let scheme: String
        let host: String
        let port: Int
        let encodedPath: String

        init?(_ rawInput: String) {
            guard rawInput.utf8.count <= IncomingLinkPolicy.maximumURLBytes else { return nil }
            let input = rawInput.trimmingCharacters(in: Self.surroundingSpaces)
            guard !input.unicodeScalars.contains(where: Self.isUnsafeScalar),
                  let separator = input.range(of: "://") else { return nil }

            let scheme = input[..<separator.lowerBound].lowercased()
            guard scheme == "https" || scheme == "http" else { return nil }
            let prefix = String(input[..<separator.upperBound])
            let suffix = input[separator.upperBound...].unicodeScalars
            let authority = String(suffix.prefix { !"/?#".unicodeScalars.contains($0) })
            guard !authority.isEmpty, !authority.unicodeScalars.contains(where: { $0 == "@" || $0 == "%" }),
                  let asciiAuthority = Self.asciiAuthority(authority, prefix: prefix) else { return nil }

            let tail = suffix.dropFirst(authority.unicodeScalars.count)
            let encodedInput = prefix + asciiAuthority + Self.encodeNonASCII(String(tail))
            guard encodedInput.utf8.count <= IncomingLinkPolicy.maximumURLBytes,
                  !Self.hasEncodedControls(encodedInput),
                  let url = URL(string: encodedInput, encodingInvalidCharacters: false),
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  components.user == nil, components.password == nil,
                  let host = components.encodedHost, Self.isValidHost(host),
                  asciiAuthority.hasPrefix(host) else { return nil }

            let portSuffix = asciiAuthority.dropFirst(host.count)
            let port = components.port ?? (scheme == "https" ? 443 : 80)
            guard (1...65_535).contains(port),
                  portSuffix.isEmpty || (portSuffix.first == ":" && components.port != nil) else {
                return nil
            }

            self.url = url
            self.scheme = scheme
            self.host = host.lowercased()
            self.port = port
            self.encodedPath = components.percentEncodedPath
        }

        private static func asciiAuthority(_ authority: String, prefix: String) -> String? {
            if authority.utf8.allSatisfy({ $0 < 128 }) { return authority }

            // Let Foundation apply IDNA just to the host. Its general URL
            // encoder can escape existing percent sequences in Unicode paths.
            let originalHost = authority.prefix { $0 != ":" }
            guard let url = URL(string: prefix + originalHost),
                  let encodedHost = URLComponents(url: url, resolvingAgainstBaseURL: false)?.encodedHost,
                  url.absoluteString == prefix + encodedHost else { return nil }
            return encodedHost + String(authority.dropFirst(originalHost.count))
        }

        private static func encodeNonASCII(_ tail: String) -> String {
            if tail.utf8.allSatisfy({ $0 < 128 }) { return tail }

            var bytes: [UInt8] = []
            for byte in tail.utf8 {
                if byte < 128 {
                    bytes.append(byte)
                } else {
                    bytes.append(37)
                    bytes.append(hexDigits[Int(byte >> 4)])
                    bytes.append(hexDigits[Int(byte & 15)])
                }
            }
            return String(decoding: bytes, as: UTF8.self)
        }

        private static func isUnsafeScalar(_ scalar: Unicode.Scalar) -> Bool {
            scalar == "\\" || scalar.properties.isWhitespace
                || scalar.properties.generalCategory == .control
                || scalar.properties.generalCategory == .format
        }

        private static func hasEncodedControls(_ input: String) -> Bool {
            input.split(separator: "%", omittingEmptySubsequences: false).dropFirst().contains {
                guard let byte = UInt8($0.prefix(2), radix: 16) else { return false }
                return byte < 0x20 || byte == 0x7F
            }
        }

        private static func isValidHost(_ host: String) -> Bool {
            if host.hasPrefix("["), host.hasSuffix("]") {
                return isIPv6(host.dropFirst().dropLast())
            }

            let name = host.hasSuffix(".") ? host.dropLast() : host[...]
            let labels = name.split(separator: ".", omittingEmptySubsequences: false)
            guard name.utf8.count <= 253, let lastLabel = labels.last, labels.allSatisfy({ label in
                !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
                    && label.utf8.allSatisfy { isASCIILetter($0) || isDigit($0) || $0 == 45 }
            }) else { return false }

            // WebKit treats numeric endings as IPv4. Reject alternate address
            // spellings so origin matching cannot disagree with WebKit.
            if lastLabel.utf8.allSatisfy(isDigit) || isHexNumber(lastLabel) {
                return isIPv4(labels)
            }
            return true
        }

        private static func isIPv4(_ labels: [Substring]) -> Bool {
            labels.count == 4 && labels.allSatisfy { label in
                (label.count == 1 || label.first != "0") && label.utf8.allSatisfy(isDigit)
                    && UInt8(label) != nil
            }
        }

        private static func isIPv6(_ host: Substring) -> Bool {
            guard host.utf8.allSatisfy({ isDigit($0) || isHexLetter($0) || $0 == 58 || $0 == 46 }) else {
                return false
            }
            if let tail = host.split(separator: ":").last, tail.contains("."),
               !isIPv4(tail.split(separator: ".", omittingEmptySubsequences: false)) {
                return false
            }
            var address = in6_addr()
            return inet_pton(AF_INET6, String(host), &address) == 1
        }

        private static func isHexNumber(_ label: Substring) -> Bool {
            let lower = label.lowercased()
            return lower.hasPrefix("0x") && lower.dropFirst(2).utf8.allSatisfy {
                isDigit($0) || isHexLetter($0)
            }
        }

        private static func isHexLetter(_ value: UInt8) -> Bool {
            (65...70).contains(value) || (97...102).contains(value)
        }
    }

    private enum SlackSite: Equatable {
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

    private struct SlackPath {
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
            return message.first == "p" && message.count > 1 && message.dropFirst().utf8.allSatisfy(isDigit)
        }

        private static func isSlackID(_ id: String, prefixes: String) -> Bool {
            guard id.count > 1, let first = id.first, prefixes.contains(first) else { return false }
            return id.dropFirst().utf8.allSatisfy { isDigit($0) || (65...90).contains($0) }
        }
    }

    private static func isDigit(_ value: UInt8) -> Bool {
        (48...57).contains(value)
    }

    private static func isASCIILetter(_ value: UInt8) -> Bool {
        (65...90).contains(value) || (97...122).contains(value)
    }
}
