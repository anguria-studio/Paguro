import Foundation
import Testing
@testable import PaguroCore

struct IncomingLinkPolicyTests {
    @Test(arguments: [
        "HTTPS://APP.SLACK.COM:443/client/T012/C123?thread=a%2fb%26c#reply%20one",
        "https://example.com/encoded%2Fsegment?data=%252F&empty=#%C3%A9",
        "http://localhost:12345/local",
        "http://127.0.0.1:65535/local",
        "http://[2001:db8::1]/local",
        "https://xn--caf-dma.example/",
        "https://example.com/new?body=one%0D%0Atwo%09three#%7f",
        "http://my_server:8080/",
        "https://name-.example.com/",
    ])
    func preservesValidURLs(_ input: String) {
        #expect(IncomingLinkPolicy.validatedURL(input)?.absoluteString == input)
    }

    @Test
    func normalizesPastedUnicodeAndSurroundingSpaces() {
        let address = "  HTTPS://BÜCHER.example:00443/日本語%2f%2F?q=ü%26#français%20\u{00A0}"
        let expected = "HTTPS://xn--bcher-kva.example:00443/%E6%97%A5%E6%9C%AC%E8%AA%9E%2f%2F?q=%C3%BC%26#fran%C3%A7ais%20"
        #expect(IncomingLinkPolicy.validatedURL(address)?.absoluteString == expected)
        for padded in [" https://example.com/ ", "\nhttps://example.com/", "https://example.com/\r\n", "https://example.com/\t"] {
            #expect(IncomingLinkPolicy.validatedURL(padded)?.absoluteString == "https://example.com/")
        }
    }

    @Test(arguments: [
        ("https://app.element.io/#/room/#room:matrix.org", "https://app.element.io/#/room/#room:matrix.org"),
        ("https://example.com/?filter[]=x&a[b]=1", "https://example.com/?filter[]=x&a[b]=1"),
        ("https://example.com/a|b^c`d?q={x}&r=\"y\"", "https://example.com/a|b%5Ec%60d?q={x}&r=%22y%22"),
        ("https://example.com/日|%2F", "https://example.com/%E6%97%A5|%2F"),
    ])
    func preservesBrowserRoute(_ input: String, expected: String) {
        #expect(IncomingLinkPolicy.validatedURL(input).flatMap(IncomingLinkPolicy.addressString) == expected)
    }

    @Test(arguments: [
        "", "example.com", "/relative", "//example.com/path", "https:example.com",
        "https:///example.com", "https://", "ftp://example.com", "javascript:alert(1)",
        "file:///etc/passwd", "paguro://open", "https://person@example.com",
        "https://person:secret@example.com", "https://@example.com", "https://x@y@example.com",
        "https://example.com\\other.example", "https://ex%61mple.com", "https://example.com%40other.example",
        "https://example.com:/", "https://example.com:0/", "https://example.com:65536/",
        "https://example.com:99999999999999999999/", "https://example.com:+443/",
        "https://.example.com", "https://example..com", "https://exa|mple.com", "http://[garbage]/",
        "http://[fe80::1%25en0]/", "http://127.1/", "http://0177.0.0.1/", "http://0x7f000001/",
        "http://2130706433/", "https://example.com/a%2", "https://example.com/%00",
        "https://example.com/a%0d%0ab", "https://example.com/%7f", "https://example.com/\u{0}",
        "https://example.com/\u{202E}", "https://example.com/ https://example.net/",
        "https://example.com/\nhttps://example.net/", "https://example.com/a\tb",
        "https://example.com/日 %2F", "https://example.com/日%GG",
        "https://bücher.example:/", "https://bücher.example:６/", "https://name@bücher.example/",
        "https://例子.com／example/", "https://bücher.example/a\u{00A0}b",
    ])
    func rejectsUnsafeOrMalformedInput(_ input: String) {
        #expect(IncomingLinkPolicy.validatedURL(input) == nil)
    }

    @Test
    func enforcesURLByteLimit() {
        let prefix = "https://example.com/"
        let boundary = prefix + String(
            repeating: "a",
            count: IncomingLinkPolicy.maximumURLBytes - prefix.utf8.count
        )
        #expect(IncomingLinkPolicy.validatedURL(boundary)?.absoluteString == boundary)
        #expect(IncomingLinkPolicy.validatedURL(boundary + "a") == nil)
        #expect(IncomingLinkPolicy.validatedURL(" " + boundary) == nil)
        let unicode = prefix + String(repeating: "é", count: 900)
        #expect(unicode.utf8.count < IncomingLinkPolicy.maximumURLBytes)
        #expect(IncomingLinkPolicy.validatedURL(unicode) == nil)
    }

    @Test
    func usesExactOriginsForOtherServices() {
        let gmail = account("https://mail.google.com/mail/u/0")
        let secondGmail = account("https://MAIL.GOOGLE.COM:443/mail/u/1")
        let docs = account("https://docs.google.com/")
        let wrongPort = account("https://mail.google.com:8443/")
        let wrongScheme = account("http://mail.google.com:443/")
        let deceptiveHost = account("https://mail.google.com.example.net/")
        let wwwHost = account("https://www.mail.google.com/")
        let accounts = [docs, wrongPort, secondGmail, wrongScheme, deceptiveHost, gmail, wwwHost, gmail]

        #expect(matches("https://mail.google.com/mail/u/0/#inbox", accounts) == [secondGmail.id, gmail.id])
        #expect(matches("https://mail.google.com:8443/inbox", accounts) == [wrongPort.id])
        #expect(matches("https://drive.google.com/drive", accounts).isEmpty)
        #expect(matches("https://www.mail.google.com/inbox", [gmail]).isEmpty)
        #expect(matches("https://mail.google.com.example.net/inbox", [gmail]).isEmpty)
        #expect(matches("https://mail.google.com./inbox", [gmail]).isEmpty)
    }

    @Test
    func keepsGenericHostingTenantsSeparate() {
        let project = account("https://project.pages.dev/")
        let other = account("https://unrelated.pages.dev/")
        let sameProject = account("https://project.pages.dev/dashboard")
        #expect(matches("https://project.pages.dev/issue/43", [project, other, sameProject]) == [
            project.id, sameProject.id,
        ])
        #expect(matches("https://assets.project.pages.dev/", [project]).isEmpty)
    }

    @Test
    func comparesSlackWorkspaceAndOrganizationIDs() {
        let generic = account("https://app.slack.com/client")
        let work = account("https://app.slack.com/client/T012")
        let sameWorkspace = account("https://app.slack.com/client/T012/C043")
        let personal = account("https://app.slack.com/client/T345")
        let organization = account("https://app.slack.com/client/E678")
        let otherOrg = account("https://app.slack.com/client/E987")
        let accounts = [generic, work, personal, organization, otherOrg, sameWorkspace]

        #expect(matches("https://app.slack.com/client/T012/C123", accounts) == [work.id, sameWorkspace.id])
        #expect(matches("https://app.slack.com/client/E678/C123", accounts) == [organization.id])
        #expect(matches("https://app.slack.com/client/T111/C123", accounts) == [generic.id])
        #expect(matches("https://app.slack.com/client/E111/C123", [work, organization]).isEmpty)
        #expect(matches("https://app.slack.com/client", accounts) == accounts.map(\.id))
    }

    @Test
    func prefersNamedSlackTenantForMessagePermalinks() {
        let generic = account("https://app.slack.com/client")
        let work = account("https://work.slack.com/")
        let otherWorkAccount = account("https://work.slack.com/")
        let personal = account("https://personal.slack.com/")
        let knownWorkspaceID = account("https://app.slack.com/client/T012")
        let enterprise = account("https://work.enterprise.slack.com/")
        let sharedLink = "https://work.slack.com/archives/C1H9RESGL/p135854651700023?thread_ts=1358546515.000008#latest"

        #expect(matches(sharedLink, [generic, personal, work, otherWorkAccount, enterprise]) == [
            work.id, otherWorkAccount.id,
        ])
        #expect(matches(sharedLink, [personal, generic, knownWorkspaceID, enterprise]) == [generic.id])
        #expect(matches(sharedLink, [personal, knownWorkspaceID, enterprise]).isEmpty)
        #expect(matches("https://app.slack.com/client/T012/C123", [work, personal, enterprise]).isEmpty)
        #expect(matches("https://work.enterprise.slack.com/archives/C123/p456", [work, enterprise]) == [enterprise.id])
        #expect(matches("https://work.enterprise.slack.com/archives/C123/p456", [work, generic]) == [generic.id])
    }

    @Test
    func returnsAmbiguousGenericSlackAccountsInInputOrder() {
        let first = account("https://app.slack.com/client/")
        let second = account("https://app.slack.com/client")
        let work = account("https://app.slack.com/client/T012")
        let other = account("https://other.slack.com/")
        let accounts = [first, other, work, second]

        #expect(matches("https://work.slack.com/archives/C123/p123456", accounts) == [first.id, second.id])
        #expect(matches("https://app.slack.com/client/T345/D678", accounts) == [first.id, second.id])
    }

    @Test
    func usesComparableIDsAcrossSlackHosts() {
        let generic = account("https://app.slack.com/client")
        let work = account("https://work.slack.com/client/T012")
        let conflicting = account("https://work.slack.com/client/T345")
        let accounts = [generic, conflicting, work]

        #expect(matches("https://app.slack.com/client/T012/C123", accounts) == [work.id])
        #expect(matches("https://work.slack.com/client/T012/C123", accounts) == [work.id])
        #expect(matches("https://other.slack.com/client/T012/C123", [work]).isEmpty)
    }

    @Test
    func constrainsSlackCrossHostExceptions() {
        let generic = account("https://app.slack.com/client")
        let differentPort = account("https://app.slack.com:8443/client")
        let http = account("http://app.slack.com/client")
        let arbitrarySlackURL = account("https://app.slack.com/account/settings")

        for url in [
            "https://slack.com/archives/C123/p123456",
            "https://work.slack.com.example.net/archives/C123/p123456",
            "https://api.slack.com/archives/C123/p123456",
            "https://work.slack.com/marketing",
            "https://work.slack.com/archives/not-a-channel",
            "https://work.slack.com/archives/C123/not-a-message",
            "https://work.slack.com/archives/C123/p123456/other-page",
            "https://work.slack.com:8443/archives/C123/p123456",
            "http://work.slack.com/archives/C123/p123456",
            "https://work.slack.com./archives/C123/p123456",
        ] {
            #expect(matches(url, [generic, differentPort, http, arbitrarySlackURL]).isEmpty)
        }
        #expect(matches("https://work.slack.com/archives/C123/p123456", [arbitrarySlackURL]).isEmpty)
    }

    @Test
    func recognizesEncodedAndNormalizedSlackPathsWithoutRewritingTheURL() {
        let accountForTarget = account("https://app.slack.com/client/T012")
        let conflicting = account("https://app.slack.com/client/T345")
        let raw = "https://app.slack.com/other/%2e%2e/%63lient/%54012/C123?key=%2F#intact"

        #expect(IncomingLinkPolicy.validatedURL(raw)?.absoluteString == raw)
        #expect(matches(raw, [conflicting, accountForTarget]) == [accountForTarget.id])
        #expect(matches("https://app.slack.com/client/T012%2FC123", [conflicting]).isEmpty)
        #expect(matches("https://app.slack.com/client//T012/C123", [conflicting]).isEmpty)
    }

    @Test
    func ignoresUnvalidatedTargetsAndAccountHomes() throws {
        let valid = account("https://example.com/")
        let credentials = account("https://user:password@example.com/")
        let badPort = account("https://example.com:/")
        let relative = try #require(URL(string: "relative", relativeTo: URL(string: valid.homeAddress)))
        let credentialsURL = try #require(URL(string: credentials.homeAddress))

        #expect(matches("https://example.com/article", [credentials, badPort, valid]) == [valid.id])
        #expect(IncomingLinkPolicy.matchingAccountIDs(for: credentialsURL, accounts: [valid]).isEmpty)
        #expect(IncomingLinkPolicy.matchingAccountIDs(for: relative, accounts: [valid]).isEmpty)
    }

    @Test
    func matchesAConfiguredHostWithAnUnderscore() {
        let server = account("http://my_server:8080/")
        #expect(matches("http://my_server:8080/page", [server]) == [server.id])
    }

    @Test
    func matchesAConfiguredAccountWithAUnicodeHome() throws {
        let service = account("https://bücher.example/日本語")
        let url = try #require(IncomingLinkPolicy.validatedURL("https://bücher.example/diário"))

        #expect(IncomingLinkPolicy.matchingAccountIDs(for: url, accounts: [service]) == [service.id])
    }

    private func account(_ homeAddress: String) -> IncomingLinkAccount {
        IncomingLinkAccount(id: UUID(), homeAddress: homeAddress)
    }

    private func matches(_ link: String, _ accounts: [IncomingLinkAccount]) -> [UUID] {
        IncomingLinkPolicy.matchingAccountIDs(for: URL(string: link)!, accounts: accounts)
    }
}
