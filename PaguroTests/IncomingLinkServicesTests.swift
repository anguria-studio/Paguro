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
