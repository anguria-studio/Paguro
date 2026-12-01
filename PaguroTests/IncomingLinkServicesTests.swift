import AppKit
import XCTest
@testable import Paguro

@MainActor
final class IncomingLinkServicesTests: XCTestCase {
    private let destination = URL(string: "https://example.com/account/message?view=full#reply")!

    func testAcceptsOneNativeURLWithATitle() {
        withPasteboard { pasteboard in
            let item = NSPasteboardItem()
            XCTAssertTrue(item.setString(destination.absoluteString, forType: .URL))
            XCTAssertTrue(item.setString("Read message", forType: .string))
            XCTAssertTrue(pasteboard.writeObjects([item]))

            XCTAssertEqual(IncomingLinkPasteboard.url(from: pasteboard), destination)
        }
    }

    func testAcceptsOneSelectedTextURLThroughTheServiceSelector() {
        withPasteboard { pasteboard in
            let textView = NSTextView()
            textView.string = destination.absoluteString
            textView.selectAll(nil)
            let textType = NSPasteboard.PasteboardType("NSStringPboardType")
            XCTAssertTrue(textView.writeSelection(to: pasteboard, types: [textType]))

            var received: [URL] = []
            let provider = IncomingLinkServicesProvider { received.append($0) }
            XCTAssertTrue(provider.responds(to: NSSelectorFromString("openInPaguro:userData:error:")))
            var error: NSString?
            provider.openInPaguro(pasteboard, userData: nil, error: &error)

            XCTAssertEqual(received, [destination])
            XCTAssertNil(error)
        }
    }

    func testAcceptsOneRichTextHyperlinkFromANativeSelection() {
        withPasteboard { pasteboard in
            let textView = NSTextView()
            textView.textStorage?.setAttributedString(linkLabel())
            textView.selectAll(nil)
            let richTextType = NSPasteboard.PasteboardType("NeXT Rich Text Format v1.0 pasteboard type")
            XCTAssertTrue(textView.writeSelection(to: pasteboard, types: [richTextType]))

            XCTAssertEqual(IncomingLinkPasteboard.url(from: pasteboard), destination)
        }
    }

    func testBundleServiceCallsTheProvider() throws {
        let services = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]])
        let service = try XCTUnwrap(services.first)
        let message = try XCTUnwrap(service["NSMessage"] as? String)
        let provider = IncomingLinkServicesProvider { _ in }
        XCTAssertTrue(provider.responds(to: NSSelectorFromString("\(message):userData:error:")))
        let title = try XCTUnwrap((service["NSMenuItem"] as? [String: String])?["default"])
        XCTAssertTrue(title.hasPrefix("Open in Paguro"), title)
    }

    func testAcceptsASelectedLineThatEndsWithALineBreak() {
        for name in ["NSStringPboardType", "NeXT Rich Text Format v1.0 pasteboard type"] {
            withPasteboard { pasteboard in
                let textView = NSTextView()
                textView.string = "\(destination.absoluteString)\nSecond line\n"
                let line = textView.selectionRange(
                    forProposedRange: NSRange(location: 3, length: 0), granularity: .selectByParagraph
                )
                textView.setSelectedRange(line)
                XCTAssertTrue(textView.writeSelection(to: pasteboard, types: [.init(name)]))
                XCTAssertEqual(IncomingLinkPasteboard.url(from: pasteboard), destination)
            }
        }
    }

    func testAcceptsABareHostThatWebKitLinksWithASlash() throws {
        try withPasteboard { pasteboard in
            let target = try XCTUnwrap(URL(string: "https://github.com/"))
            let label = NSAttributedString(string: "https://github.com", attributes: [.link: target])
            let range = NSRange(location: 0, length: label.length)
            let item = NSPasteboardItem()
            XCTAssertTrue(item.setData(try XCTUnwrap(label.rtf(from: range, documentAttributes: [:])), forType: .rtf))
            XCTAssertTrue(item.setString(label.string, forType: .string))
            XCTAssertTrue(pasteboard.writeObjects([item]))
            XCTAssertEqual(IncomingLinkPasteboard.url(from: pasteboard), target)
        }
    }

    func testRejectsProseMultipleLinksAndOversizedText() {
        withPasteboard { pasteboard in
            for input in [
                "Read \(destination.absoluteString)",
                "\(destination.absoluteString) https://example.com/other",
                "https://example.com/" + String(repeating: "x", count: 65_536)
            ] {
                pasteboard.clearContents()
                XCTAssertTrue(pasteboard.setString(input, forType: .string))

                XCTAssertNil(IncomingLinkPasteboard.url(from: pasteboard))
            }
        }
    }

    func testRejectsMultipleItemsAndUnsupportedRepresentations() {
        withPasteboard { pasteboard in
            let first = NSPasteboardItem()
            let second = NSPasteboardItem()
            XCTAssertTrue(first.setString(destination.absoluteString, forType: .URL))
            XCTAssertTrue(second.setString("https://example.com/other", forType: .URL))
            XCTAssertTrue(pasteboard.writeObjects([first, second]))
            XCTAssertNil(IncomingLinkPasteboard.url(from: pasteboard))

            for type: NSPasteboard.PasteboardType in [.fileURL, .multipleTextSelection] {
                pasteboard.clearContents()
                let mixedItem = NSPasteboardItem()
                XCTAssertTrue(mixedItem.setData(Data([1]), forType: type))
                XCTAssertTrue(mixedItem.setString(destination.absoluteString, forType: .string))
                XCTAssertTrue(pasteboard.writeObjects([mixedItem]))
                XCTAssertNil(IncomingLinkPasteboard.url(from: pasteboard))
            }
        }
    }

    func testRejectsInvalidExplicitTargetDespiteValidText() {
        withPasteboard { pasteboard in
            let item = NSPasteboardItem()
            XCTAssertTrue(item.setString("javascript:alert(1)", forType: .URL))
            XCTAssertTrue(item.setString(destination.absoluteString, forType: .string))
            XCTAssertTrue(pasteboard.writeObjects([item]))

            let provider = IncomingLinkServicesProvider { _ in
                XCTFail("Invalid input reached the link flow.")
            }
            var error: NSString?
            provider.openInPaguro(pasteboard, userData: nil, error: &error)
            XCTAssertEqual(error, "Select one valid HTTP or HTTPS link.")
        }
    }

    func testRejectsAConflictingURLRepresentation() throws {
        try withPasteboard { pasteboard in
            let otherURL = "https://example.com/other"
            let item = NSPasteboardItem()
            XCTAssertTrue(item.setString(destination.absoluteString, forType: .URL))
            XCTAssertTrue(item.setString(otherURL, forType: .string))
            XCTAssertTrue(pasteboard.writeObjects([item]))
            XCTAssertNil(IncomingLinkPasteboard.url(from: pasteboard))

            pasteboard.clearContents()
            let richLink = linkLabel()
            let range = NSRange(location: 0, length: richLink.length)
            let data = try XCTUnwrap(richLink.rtf(from: range, documentAttributes: [:]))
            let linkedItem = NSPasteboardItem()
            XCTAssertTrue(linkedItem.setString(otherURL, forType: .URL))
            XCTAssertTrue(linkedItem.setData(data, forType: .rtf))
            XCTAssertTrue(pasteboard.writeObjects([linkedItem]))
            XCTAssertNil(IncomingLinkPasteboard.url(from: pasteboard))
        }
    }

    func testRejectsTwoVisibleAddressesDespiteOnePlainTextAddress() throws {
        try withPasteboard { pasteboard in
            let rich = NSAttributedString(string: "https://first.example/ and https://second.example/")
            let data = try XCTUnwrap(rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [:]))
            let item = NSPasteboardItem()
            XCTAssertTrue(item.setData(data, forType: .rtf))
            XCTAssertTrue(item.setString("https://first.example/", forType: .string))
            XCTAssertTrue(pasteboard.writeObjects([item]))
            XCTAssertNil(IncomingLinkPasteboard.url(from: pasteboard))
        }
    }

    func testRejectsRichTextThatHidesTheTargetOrSelectsProse() throws {
        try withPasteboard { pasteboard in
            let misleadingLabel = NSAttributedString(
                string: "https://example.com/other",
                attributes: [.link: destination]
            )
            let linkWithProse = NSMutableAttributedString(attributedString: linkLabel())
            linkWithProse.append(NSAttributedString(string: " for details"))
            for selection in [misleadingLabel, linkWithProse] {
                pasteboard.clearContents()
                let range = NSRange(location: 0, length: selection.length)
                let data = try XCTUnwrap(selection.rtf(from: range, documentAttributes: [:]))
                XCTAssertTrue(pasteboard.setData(data, forType: .rtf))

                XCTAssertNil(IncomingLinkPasteboard.url(from: pasteboard))
            }
        }
    }

    private func linkLabel() -> NSAttributedString {
        NSAttributedString(string: "Read message", attributes: [.link: destination])
    }

    private func withPasteboard(_ check: (NSPasteboard) throws -> Void) rethrows {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        try check(pasteboard)
    }
}
