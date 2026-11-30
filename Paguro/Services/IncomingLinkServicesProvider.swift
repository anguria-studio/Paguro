import AppKit
import PaguroCore

@MainActor
final class IncomingLinkServicesProvider: NSObject {
    private let receiveLink: @MainActor (URL) -> Void

    init(receiveLink: @escaping @MainActor (URL) -> Void) {
        self.receiveLink = receiveLink
    }

    @objc(openInPaguro:userData:error:)
    func openInPaguro(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) {
        guard let url = IncomingLinkPasteboard.url(from: pasteboard) else {
            error?.pointee = "Select one valid HTTP or HTTPS link."
            return
        }
        receiveLink(url)
    }
}

@MainActor
enum IncomingLinkPasteboard {
    private static let maximumRichTextBytes = 64 * 1024

    static func url(from pasteboard: NSPasteboard) -> URL? {
        guard let items = pasteboard.pasteboardItems, items.count == 1,
              let item = items.first,
              !item.types.contains(.fileURL),
              !item.types.contains(.multipleTextSelection)
        else { return nil }

        let textURL = item.data(forType: .string).flatMap(Self.textURL)
        let target: URL?
        if let data = item.data(forType: .URL), !data.isEmpty {
            guard let explicitURL = Self.textURL(from: data) else { return nil }
            target = explicitURL
        } else {
            target = nil
        }

        if let data = item.data(forType: .rtf), !data.isEmpty {
            guard let richURL = richTextURL(from: data, expectedURL: target),
                  textURL == nil || textURL == richURL
            else { return nil }
            return richURL
        }

        // An explicit URL can have a title. If the title is a URL too, it must match.
        guard target == nil || textURL == nil || target == textURL else { return nil }
        return target ?? textURL
    }

    private static func textURL(from data: Data) -> URL? {
        guard data.count <= IncomingLinkPolicy.maximumURLBytes,
              let string = String(data: data, encoding: .utf8)
        else { return nil }
        return IncomingLinkPolicy.validatedURL(string)
    }

    private static func richTextURL(from data: Data, expectedURL: URL?) -> URL? {
        // Decode only the RTF data supplied with the selection.
        guard data.count <= maximumRichTextBytes,
              data.starts(with: "{\\rtf".utf8),
              let richText = NSAttributedString(rtf: data, documentAttributes: nil),
              !richText.string.contains("\u{FFFC}")
        else { return nil }

        let characters = richText.string as NSString
        let visible = CharacterSet.whitespacesAndNewlines.inverted
        let start = characters.rangeOfCharacter(from: visible)
        let end = characters.rangeOfCharacter(from: visible, options: .backwards)
        guard start.location != NSNotFound else { return nil }

        let selection = NSRange(location: start.location, length: NSMaxRange(end) - start.location)
        let fullRange = NSRange(location: 0, length: richText.length)
        var effectiveRange = NSRange()
        let link = richText.attribute(
            .link,
            at: selection.location,
            longestEffectiveRange: &effectiveRange,
            in: fullRange
        )
        let visibleURL = IncomingLinkPolicy.validatedURL(characters.substring(with: selection))
        guard let link else {
            guard effectiveRange == fullRange,
                  visibleURL == nil || expectedURL == nil || visibleURL == expectedURL
            else { return nil }
            return expectedURL ?? IncomingLinkPolicy.validatedURL(richText.string)
        }

        // Only a single hyperlink that covers the full selection can supply a target.
        guard NSIntersectionRange(effectiveRange, selection) == selection,
              let target = (link as? URL)?.absoluteString ?? link as? String,
              let url = IncomingLinkPolicy.validatedURL(target),
              expectedURL == nil || expectedURL == url,
              visibleURL == nil || visibleURL == url
        else { return nil }
        return url
    }
}
