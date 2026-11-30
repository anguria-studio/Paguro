import Darwin
import Foundation

/// Accepts only host spellings that WebKit and Paguro read the same way.
enum WebHostRule {
    static func isValid(_ host: String) -> Bool {
        if host.hasPrefix("["), host.hasSuffix("]") {
            return isIPv6(host.dropFirst().dropLast())
        }

        let name = host.hasSuffix(".") ? host.dropLast() : host[...]
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard name.utf8.count <= 253, labels.allSatisfy(isValidLabel), let lastLabel = labels.last else {
            return false
        }

        // WebKit treats numeric endings as IPv4. Reject alternate address
        // spellings so origin matching cannot disagree with WebKit.
        if lastLabel.utf8.allSatisfy(isDigit) || isHexNumber(lastLabel) {
            return isIPv4(labels)
        }
        return true
    }

    /// WebKit loads names with an underscore or an outer hyphen, and local
    /// servers use them, so the rule is wider than the DNS host name rule.
    private static func isValidLabel(_ label: Substring) -> Bool {
        !label.isEmpty && label.utf8.count <= 63 && label.utf8.allSatisfy {
            isLetter($0) || isDigit($0) || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "_")
        }
    }

    private static func isIPv4(_ labels: [Substring]) -> Bool {
        labels.count == 4 && labels.allSatisfy { label in
            (label.count == 1 || label.first != "0") && label.utf8.allSatisfy(isDigit)
                && UInt8(label) != nil
        }
    }

    private static func isIPv6(_ host: Substring) -> Bool {
        guard host.utf8.allSatisfy({
            isHexDigit($0) || $0 == UInt8(ascii: ":") || $0 == UInt8(ascii: ".")
        }) else { return false }
        if let tail = host.split(separator: ":").last, tail.contains("."),
           !isIPv4(tail.split(separator: ".", omittingEmptySubsequences: false)) {
            return false
        }
        var address = in6_addr()
        return inet_pton(AF_INET6, String(host), &address) == 1
    }

    private static func isHexNumber(_ label: Substring) -> Bool {
        let lower = label.lowercased()
        return lower.hasPrefix("0x") && lower.dropFirst(2).utf8.allSatisfy(isHexDigit)
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        isDigit(byte)
            || (UInt8(ascii: "A")...UInt8(ascii: "F")).contains(byte)
            || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
            || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
    }
}
