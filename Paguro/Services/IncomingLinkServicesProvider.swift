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

/// Reads one selection. PaguroCore decides if its addresses agree.
@MainActor
enum IncomingLinkPasteboard {
    private static let maximumRichTextBytes = 64 * 1024

    static func url(from pasteboard: NSPasteboard) -> URL? {
        guard let items = pasteboard.pasteboardItems, items.count == 1,
              let item = items.first,
              !item.types.contains(.fileURL),
              !item.types.contains(.multipleTextSelection)
        else { return nil }

        var selection = IncomingLinkSelection()
        if let data = item.data(forType: .URL), !data.isEmpty {
            guard let destination = address(from: data) else { return nil }
            selection.destinations.append(destination)
        }
        if let data = item.data(forType: .rtf), !data.isEmpty {
            guard let richText = richText(from: data) else { return nil }
            selection.texts.append(richText.text)
            if let destination = richText.destination { selection.destinations.append(destination) }
        }
        if let data = item.data(forType: .string) {
            if let text = address(from: data) {
                selection.texts.append(text)
            } else if selection.destinations.isEmpty {
                return nil
            }
        }
        return selection.url
    }

    private static func address(from data: Data) -> String? {
        guard data.count <= IncomingLinkPolicy.maximumURLBytes else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Returns nil if the selection is not plain text or one complete hyperlink.
    private static func richText(from data: Data) -> (text: String, destination: String?)? {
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
        var linkRange = NSRange()
        let link = richText.attribute(
            .link, at: selection.location, longestEffectiveRange: &linkRange, in: fullRange
        )
        let text = characters.substring(with: selection)
        guard let link else {
            return linkRange == fullRange ? (text, nil) : nil
        }

        guard NSIntersectionRange(linkRange, selection) == selection,
              let destination = (link as? URL).flatMap(IncomingLinkPolicy.addressString) ?? link as? String
        else { return nil }
        return (text, destination)
    }
}
