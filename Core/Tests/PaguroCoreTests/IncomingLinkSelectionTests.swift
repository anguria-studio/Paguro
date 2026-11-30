import Foundation
import Testing
@testable import PaguroCore

struct IncomingLinkSelectionTests {
    @Test(arguments: [
        IncomingLinkSelection(destinations: ["https://github.com/"], texts: ["https://github.com"]),
        IncomingLinkSelection(destinations: ["https://github.com/"], texts: ["https://GitHub.com:443"]),
        IncomingLinkSelection(destinations: ["https://github.com/", "https://github.com"]),
        IncomingLinkSelection(destinations: ["https://github.com/"], texts: ["Read message"]),
        IncomingLinkSelection(texts: ["https://github.com/\n", "https://github.com/"]),
    ])
    func acceptsRepresentationsWithOneDestination(_ selection: IncomingLinkSelection) {
        #expect(selection.url?.absoluteString == "https://github.com/")
    }

    @Test(arguments: [
        IncomingLinkSelection(),
        IncomingLinkSelection(destinations: ["https://example.com/a|b"], texts: ["https://example.com/a%7Cb"]),
        IncomingLinkSelection(destinations: ["https://example.com/#a#b"], texts: ["https://example.com/#a%23b"]),
        IncomingLinkSelection(texts: ["Read https://github.com/"]),
        IncomingLinkSelection(texts: ["https://first.example/ and https://second.example/", "https://first.example/"]),
        IncomingLinkSelection(texts: ["https://github.com/", "Read message"]),
        IncomingLinkSelection(destinations: ["javascript:alert(1)"], texts: ["https://github.com/"]),
        IncomingLinkSelection(destinations: ["https://github.com/"], texts: ["https://example.com/"]),
        IncomingLinkSelection(destinations: ["https://github.com/a"], texts: ["https://github.com/a/"]),
        IncomingLinkSelection(destinations: ["https://github.com/a"], texts: ["https://github.com/A"]),
        IncomingLinkSelection(destinations: ["https://github.com/?a=1"], texts: ["https://github.com/?a=2"]),
        IncomingLinkSelection(destinations: ["https://github.com/#a"], texts: ["https://github.com/#b"]),
        IncomingLinkSelection(destinations: ["https://github.com/"], texts: ["http://github.com/"]),
        IncomingLinkSelection(destinations: ["https://github.com/"], texts: ["https://github.com:8443/"]),
    ])
    func rejectsMissingInvalidOrConflictingDestinations(_ selection: IncomingLinkSelection) {
        #expect(selection.url == nil)
    }
}
