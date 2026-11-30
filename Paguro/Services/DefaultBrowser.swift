import AppKit

/// Reads which application macOS uses for a web link.
enum DefaultBrowser {
    /// Paguro registers for HTTP and HTTPS, so a user can make it the default.
    static func isPaguro(for url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let application = NSWorkspace.shared.urlForApplication(toOpen: url) else { return false }
        return isPaguro(applicationURL: application)
    }

    /// The sandbox can hide another app's bundle, so an unreadable one is not Paguro.
    static func isPaguro(applicationURL: URL) -> Bool {
        applicationURL.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
            || Bundle(url: applicationURL)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }
}
