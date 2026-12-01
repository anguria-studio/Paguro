import Foundation

/// One validated HTTP or HTTPS address from outside Paguro.
struct IncomingLinkAddress {
    let url: URL
    let scheme: String
    let host: String
    let port: Int
    let encodedPath: String
    private let encodedQuery: String?
    private let encodedFragment: String?

    init?(_ rawInput: String) {
        guard rawInput.utf8.count <= IncomingLinkPolicy.maximumURLBytes else { return nil }
        // A selected line or a copied address can carry outer spaces and line breaks.
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.unicodeScalars.contains(where: Self.isUnsafeScalar),
              let separator = input.range(of: "://") else { return nil }

        let scheme = input[..<separator.lowerBound].lowercased()
        guard scheme == "https" || scheme == "http" else { return nil }
        let prefix = String(input[..<separator.upperBound])
        let suffix = input[separator.upperBound...].unicodeScalars
        let authority = String(suffix.prefix { !"/?#".unicodeScalars.contains($0) })
        guard !authority.isEmpty, !authority.unicodeScalars.contains(where: { $0 == "@" || $0 == "%" }),
              let asciiAuthority = Self.asciiAuthority(authority, prefix: prefix) else { return nil }

        guard let components = URLComponents(string: prefix + asciiAuthority, encodingInvalidCharacters: false),
              components.user == nil, components.password == nil,
              let host = components.encodedHost, WebHostRule.isValid(host),
              asciiAuthority.hasPrefix(host) else { return nil }

        let portSuffix = asciiAuthority.dropFirst(host.count)
        let port = components.port ?? (scheme == "https" ? 443 : 80)
        guard (1...65_535).contains(port),
              portSuffix.isEmpty || (portSuffix.first == ":" && components.port != nil) else {
            return nil
        }

        let tail = String(suffix.dropFirst(authority.unicodeScalars.count)).utf8
        let fragmentStart = tail.firstIndex(of: UInt8(ascii: "#")) ?? tail.endIndex
        let pathAndQuery = tail[..<fragmentStart]
        let queryStart = pathAndQuery.firstIndex(of: UInt8(ascii: "?")) ?? pathAndQuery.endIndex
        guard let path = Self.encode(pathAndQuery[..<queryStart], escaping: Self.pathEscapes),
              let query = Self.encode(pathAndQuery[queryStart...], escaping: Self.queryEscapes),
              let fragment = Self.encode(tail[fragmentStart...], escaping: Self.fragmentEscapes),
              !Self.hasEncodedControls(path) else { return nil }

        let address = prefix + asciiAuthority + path + query + fragment
        guard address.utf8.count <= IncomingLinkPolicy.maximumURLBytes else { return nil }
        // The byte-based NSURL initializer keeps literal browser delimiters through URLRequest.
        self.url = NSURL(absoluteURLWithDataRepresentation: Data(address.utf8), relativeTo: nil) as URL
        self.scheme = scheme
        self.host = host.lowercased()
        self.port = port
        self.encodedPath = path
        self.encodedQuery = query.isEmpty ? nil : query
        self.encodedFragment = fragment.isEmpty ? nil : fragment
    }

    /// Ignores spellings that do not change the destination, such as the slash
    /// that WebKit adds to a bare host.
    func hasSameDestination(as other: Self) -> Bool {
        scheme == other.scheme && host == other.host && port == other.port
            && rootedPath == other.rootedPath
            && encodedQuery == other.encodedQuery && encodedFragment == other.encodedFragment
    }

    private var rootedPath: String { encodedPath.isEmpty ? "/" : encodedPath }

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

    // WebKit uses separate percent-encode sets for HTTP paths, queries, and fragments.
    private static let pathEscapes = Set("\"<>`^{}".utf8)
    private static let queryEscapes = Set("\"<>'".utf8)
    private static let fragmentEscapes = Set("\"<>`".utf8)
    private static let hexDigits = Array("0123456789ABCDEF".utf8)

    private static func encode(_ bytes: String.UTF8View.SubSequence, escaping set: Set<UInt8>) -> String? {
        var result: [UInt8] = []
        var iterator = bytes.makeIterator()
        while let byte = iterator.next() {
            if byte == UInt8(ascii: "%") {
                guard let high = iterator.next(), let low = iterator.next(),
                      isHexDigit(high), isHexDigit(low) else { return nil }
                result.append(contentsOf: [byte, high, low])
            } else if byte > 127 || set.contains(byte) {
                result.append(contentsOf: [UInt8(ascii: "%"), hexDigits[Int(byte >> 4)], hexDigits[Int(byte & 15)]])
            } else {
                result.append(byte)
            }
        }
        return String(decoding: result, as: UTF8.self)
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }

    private static func isUnsafeScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\\" || scalar.properties.isWhitespace
            || scalar.properties.generalCategory == .control
            || scalar.properties.generalCategory == .format
    }

    /// Only the path can change which account matches. Queries and fragments
    /// carry encoded line breaks in ordinary compose links.
    private static func hasEncodedControls(_ path: String) -> Bool {
        path.split(separator: "%", omittingEmptySubsequences: false).dropFirst().contains {
            guard let byte = UInt8($0.prefix(2), radix: 16) else { return false }
            return byte < 0x20 || byte == 0x7F
        }
    }
}
