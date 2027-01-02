import Foundation

private enum UpdateVersionFixture {
    static func os(_ major: Int, _ minor: Int, _ patch: Int = 0) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
    }

    static func feed(_ items: String, channelLink: String? = "https://www.iina.io/") -> Data {
        let link = channelLink.map { "<link>\($0)</link>" } ?? ""
        return Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
        <channel>
          <title>Fixture</title>
          \(link)
          \(items)
        </channel>
        </rss>
        """.utf8)
    }

    static func item(short: String? = nil, build: String? = nil, url: String? = nil,
                     minOS: String? = nil, channel: String? = nil, os: String? = nil,
                     link: String? = nil, deltaFrom: String? = nil,
                     channelAsAttribute: Bool = false, osAsAttribute: Bool = false) -> String {
        var attrs: [String] = []
        if let url { attrs.append("url=\"\(url)\"") }
        if let build { attrs.append("sparkle:version=\"\(build)\"") }
        if let short { attrs.append("sparkle:shortVersionString=\"\(short)\"") }
        if let os, osAsAttribute { attrs.append("sparkle:os=\"\(os)\"") }
        if let channel, channelAsAttribute { attrs.append("sparkle:channel=\"\(channel)\"") }
        if let deltaFrom { attrs.append("sparkle:deltaFrom=\"\(deltaFrom)\"") }
        var body = ""
        if let link { body += "<link>\(link)</link>" }
        if let minOS { body += "<sparkle:minimumSystemVersion>\(minOS)</sparkle:minimumSystemVersion>" }
        if let channel, !channelAsAttribute { body += "<sparkle:channel>\(channel)</sparkle:channel>" }
        if let os, !osAsAttribute { body += "<sparkle:os>\(os)</sparkle:os>" }
        return "<item><title>Fixture</title>\(body)<enclosure \(attrs.joined(separator: " ")) /></item>"
    }
}

@main
struct UpdateVersionTests {
    static func main() {
        testVersionCompare()
        testIsNewer()
        testUpdateURL()
        testUpdateDestination()
        testAppcastParsing()
        testAppcastFiltering()
        testAppcastChannelAndOS()
        testAppcastDeltaAndInvalid()
        print("Passed: version ordering, prerelease/build rules, URL/domain safety, destination links, Sparkle appcast parsing and OS/channel/prerelease/delta filtering.")
    }

    private static func testVersionCompare() {
        precondition(UpdateVersion.compare("1.2.10", "1.2.9") == .orderedDescending)
        precondition(UpdateVersion.compare("1.2.9", "1.2.10") == .orderedAscending)
        precondition(UpdateVersion.compare("1.0", "1.0.0") == .orderedSame)
        precondition(UpdateVersion.compare("v2.0.0", "1.9.9") == .orderedDescending)
        precondition(UpdateVersion.compare("V2.0.0", "v2.0") == .orderedSame)
        precondition(UpdateVersion.compare("1.2.3-beta.1", "1.2.3") == .orderedAscending)
        precondition(UpdateVersion.compare("1.2.3", "1.2.3-beta.1") == .orderedDescending)
        precondition(UpdateVersion.compare("1.2.3,456", "1.2.3") == .orderedSame)
        precondition(UpdateVersion.compare("1.2.3,456", "1.2.2") == .orderedDescending)
        precondition(UpdateVersion.compare("1.2.3+build5", "1.2.3") == .orderedSame)
        precondition(UpdateVersion.compare("1.2.3+build5", "1.2.4") == .orderedAscending)
        precondition(UpdateVersion.compare("01.02", "1.2") == .orderedSame)
        precondition(UpdateVersion.compare("1.2a", "1.2") == .orderedSame)
        precondition(UpdateVersion.compare("1.2.0.1", "1.2") == .orderedDescending)
        precondition(UpdateVersion.compare("1.2", "1.2.0.0") == .orderedSame)
        precondition(UpdateVersion.compare("  1.2.3  ", "1.2.3") == .orderedSame)
        precondition(UpdateVersion.compare("abc", "def") == .orderedSame)
        precondition(UpdateVersion.compare("", "") == .orderedSame)
        precondition(UpdateVersion.compare("abc", "1.0") == .orderedAscending)
        precondition(UpdateVersion.compare("1.0", "abc") == .orderedDescending)

        // SemVer-style prerelease ordering: alpha < alpha.1 < beta < beta.2 < beta.11 < rc.1 < release.
        let ordered = [
            "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta",
            "1.0.0-beta.2", "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0",
        ]
        for index in 0..<(ordered.count - 1) {
            precondition(UpdateVersion.compare(ordered[index], ordered[index + 1]) == .orderedAscending,
                         "\(ordered[index]) should be older than \(ordered[index + 1])")
            precondition(UpdateVersion.compare(ordered[index + 1], ordered[index]) == .orderedDescending,
                         "\(ordered[index + 1]) should be newer than \(ordered[index])")
        }
    }

    private static func testIsNewer() {
        precondition(UpdateVersion.isNewer("1.2.3", than: "1.2.2"))
        precondition(!UpdateVersion.isNewer("1.2.3", than: "1.2.3"))
        precondition(!UpdateVersion.isNewer("1.2.3", than: "1.2.4"))
        precondition(!UpdateVersion.isNewer("1.2.3,456", than: "1.2.3"))
        precondition(UpdateVersion.isNewer("2.0", than: "1.9.9"))
        precondition(UpdateVersion.isNewer("1.0", than: nil))
        precondition(UpdateVersion.isNewer("1.0", than: ""))
        precondition(UpdateVersion.isNewer("1.0", than: "   "))
        precondition(!UpdateVersion.isNewer("0", than: nil))
        precondition(!UpdateVersion.isNewer(nil, than: "1.0"))
        precondition(!UpdateVersion.isNewer("", than: "1.0"))
        precondition(!UpdateVersion.isNewer("   ", than: "1.0"))
        precondition(!UpdateVersion.isNewer("abc", than: "1.0"))
        precondition(UpdateVersion.isNewer(" 2.0 ", than: " 1.9 "))
    }

    private static func testUpdateURL() {
        precondition(UpdateURL.web(string: nil) == nil)
        precondition(UpdateURL.web(string: "") == nil)
        precondition(UpdateURL.web(string: "   ") == nil)
        precondition(UpdateURL.web(string: "ftp://example.com/app") == nil)
        precondition(UpdateURL.web(string: "file:///tmp/app") == nil)
        precondition(UpdateURL.web(string: "javascript:alert(1)") == nil)
        precondition(UpdateURL.web(string: "mailto:dev@example.com") == nil)
        precondition(UpdateURL.web(string: "https://") == nil)
        precondition(UpdateURL.web(string: "example.com/path") == nil)
        precondition(UpdateURL.web(string: "//example.com/path") == nil)
        precondition(UpdateURL.web(string: "http://") == nil)
        precondition(UpdateURL.web(string: " https://www.iina.io/ ") == URL(string: "https://www.iina.io/"))
        precondition(UpdateURL.web(string: "http://example.com/path?q=1") == URL(string: "http://example.com/path?q=1"))
        precondition(UpdateURL.web(url: nil) == nil)
        precondition(UpdateURL.web(url: URL(string: "ftp://example.com/")) == nil)
        precondition(UpdateURL.web(url: URL(fileURLWithPath: "/tmp/feed.xml")) == nil)
        precondition(UpdateURL.web(url: URL(string: "https://example.com/")) == URL(string: "https://example.com/"))

        precondition(UpdateURL.isOfficialHost("") == false)
        let blocked = [
            "raw.githubusercontent.com", "cdn.raw.githubusercontent.com", "githubusercontent.com",
            "foo.github.io", "sub.foo.github.io", "pages.dev", "app.pages.dev",
            "netlify.app", "vercel.app", "cloudfront.net", "s3.amazonaws.com",
            "storage.googleapis.com", "azureedge.net", "fastly.net", "cdn.jsdelivr.net",
            "sourceforge.net", "foo.bitbucket.io", "foo.codeberg.page", "foo.firebaseapp.com",
            "foo.web.app", "foo.supabase.co",
        ]
        for host in blocked {
            precondition(UpdateURL.isOfficialHost(host) == false, "Expected blocked host: \(host)")
            precondition(UpdateURL.officialWeb(string: "https://\(host)/appcast.xml") == nil,
                         "Expected blocked official URL for: \(host)")
        }
        precondition(UpdateURL.isOfficialHost("LOCALHOST") == false)
        precondition(UpdateURL.isOfficialHost("localhost") == false)
        precondition(UpdateURL.isOfficialHost("example") == false)
        precondition(UpdateURL.isOfficialHost("   ") == false)
        precondition(UpdateURL.isOfficialHost("raw.githubusercontent.com") == false)
        precondition(UpdateURL.isOfficialHost("RAW.GITHUBUSERCONTENT.COM") == false)
        precondition(UpdateURL.isOfficialHost("www.iina.io"))
        precondition(UpdateURL.isOfficialHost("github.com"))
        precondition(UpdateURL.isOfficialHost("bowen.dev"))
        precondition(UpdateURL.officialWeb(string: "https://www.iina.io/") == URL(string: "https://www.iina.io/"))
        precondition(UpdateURL.officialWeb(string: "https://github.com/foo/bar") == URL(string: "https://github.com/foo/bar"))
        precondition(UpdateURL.officialWeb(string: "ftp://example.com/") == nil)
        precondition(UpdateURL.officialWeb(url: nil) == nil)
        precondition(UpdateURL.officialWeb(url: URL(string: "https://raw.githubusercontent.com/x/feed.xml")) == nil)

        precondition(UpdateURL.hostRoot(of: URL(string: "https://www.iina.io/appcast.xml")!) == URL(string: "https://www.iina.io/"))
        precondition(UpdateURL.hostRoot(of: URL(string: "http://example.com/feed.xml")!) == URL(string: "https://example.com/"))
        precondition(UpdateURL.hostRoot(of: URL(fileURLWithPath: "/tmp/feed.xml")) == nil)
        if let hostless = URL(string: "https:///feed.xml") {
            precondition(UpdateURL.hostRoot(of: hostless) == nil)
        }
    }

    private static func testUpdateDestination() {
        precondition(UpdateDestination.appStoreURL(appStoreID: 409201541, country: "CN", language: "zh-Hans").absoluteString
            == "https://apps.apple.com/cn/app/id409201541?l=zh-Hans-CN&platform=mac")
        precondition(UpdateDestination.appStoreURL(appStoreID: 409201541, country: " us ", language: "en").absoluteString
            == "https://apps.apple.com/us/app/id409201541?l=en-US&platform=mac")
        precondition(UpdateDestination.appStoreURL(appStoreID: 1, country: "USA", language: "zh-Hant").absoluteString
            == "https://apps.apple.com/us/app/id1?l=en-US&platform=mac")
        precondition(UpdateDestination.appStoreURL(appStoreID: 1, country: "12", language: "zh-Hans").absoluteString
            == "https://apps.apple.com/us/app/id1?l=zh-Hans-CN&platform=mac")
        precondition(UpdateDestination.appStoreURL(appStoreID: 1, country: "c", language: "zh-Hans").absoluteString
            == "https://apps.apple.com/us/app/id1?l=zh-Hans-CN&platform=mac")

        let search = UpdateDestination.searchURL(appName: "Visual Studio Code")
        let components = URLComponents(url: search, resolvingAgainstBaseURL: false)
        precondition(components?.scheme == "https")
        precondition(components?.host == "www.bing.com")
        precondition(components?.path == "/search")
        precondition(components?.queryItems == [URLQueryItem(name: "q", value: "Visual Studio Code 官网")])
        precondition(!search.absoluteString.contains(" "))
        let special = UpdateDestination.searchURL(appName: "A&B?C")
        let specialComponents = URLComponents(url: special, resolvingAgainstBaseURL: false)
        precondition(specialComponents?.queryItems == [URLQueryItem(name: "q", value: "A&B?C 官网")])

        let homepage = URL(string: "https://www.iina.io/")!
        precondition(UpdateDestination.websiteURL(homepage: homepage, appName: "IINA") == homepage)
        precondition(UpdateDestination.websiteURL(homepage: URL(string: "ftp://example.com"), appName: "IINA")
            == UpdateDestination.searchURL(appName: "IINA"))
        precondition(UpdateDestination.websiteURL(homepage: nil, appName: "IINA")
            == UpdateDestination.searchURL(appName: "IINA"))
        precondition(UpdateDestination.websiteURL(homepage: URL(fileURLWithPath: "/tmp/app"), appName: "IINA")
            == UpdateDestination.searchURL(appName: "IINA"))
    }

    private static func testAppcastParsing() {
        let standard = UpdateVersionFixture.feed([
            UpdateVersionFixture.item(short: "3.5.0", build: "123", url: "https://www.iina.io/releases/IINA-3.5.0.dmg",
                                      minOS: "11.0", link: "https://www.iina.io/download"),
            UpdateVersionFixture.item(short: "3.4.0", build: "120", url: "https://www.iina.io/releases/IINA-3.4.0.dmg"),
        ].joined())
        guard let parsed = SparkleAppcastParser.parse(data: standard, currentOSVersion: UpdateVersionFixture.os(14, 2)) else {
            preconditionFailure("Standard appcast must parse")
        }
        precondition(parsed.items.count == 2)
        precondition(parsed.channelLink == URL(string: "https://www.iina.io/"))
        precondition(parsed.latest?.displayVersion == "3.5.0")
        precondition(parsed.latest?.shortVersion == "3.5.0")
        precondition(parsed.latest?.buildVersion == "123")
        precondition(parsed.latest?.downloadURL == URL(string: "https://www.iina.io/releases/IINA-3.5.0.dmg"))
        precondition(parsed.latest?.minimumSystemVersion == "11.0")
        precondition(parsed.latest?.link == URL(string: "https://www.iina.io/download"))

        // shortVersionString wins over a numerically larger build number.
        let shortPriority = UpdateVersionFixture.feed([
            UpdateVersionFixture.item(short: "3.5.0", build: "999", url: "https://www.iina.io/a.dmg"),
            UpdateVersionFixture.item(short: "3.6.0", build: "100", url: "https://www.iina.io/b.dmg"),
        ].joined())
        let shortParsed = SparkleAppcastParser.parse(data: shortPriority, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(shortParsed?.latest?.displayVersion == "3.6.0")

        // Missing shortVersionString falls back to sparkle:version.
        let fallback = UpdateVersionFixture.feed([
            UpdateVersionFixture.item(build: "3.9", url: "https://www.iina.io/39.dmg"),
            UpdateVersionFixture.item(short: "4.0", build: "43", url: "https://www.iina.io/40.dmg"),
        ].joined())
        let fallbackParsed = SparkleAppcastParser.parse(data: fallback, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(fallbackParsed?.items.first?.displayVersion == "3.9")
        precondition(fallbackParsed?.latest?.displayVersion == "4.0")

        // Legacy attribute names without the sparkle: prefix remain supported.
        let legacy = Data("""
        <rss version="2.0"><channel><link>https://legacy.example.com/</link>
        <item><enclosure url="https://legacy.example.com/app.dmg" version="77" shortVersionString="7.7" /></item>
        </channel></rss>
        """.utf8)
        let legacyParsed = SparkleAppcastParser.parse(data: legacy, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(legacyParsed?.latest?.displayVersion == "7.7")
        precondition(legacyParsed?.latest?.buildVersion == "77")
        precondition(legacyParsed?.channelLink == URL(string: "https://legacy.example.com/"))

        // Items without any version are kept in `items` but are not candidates for latest.
        let noVersion = UpdateVersionFixture.feed(UpdateVersionFixture.item(short: nil, build: nil, url: "https://www.iina.io/x.dmg"))
        let noVersionParsed = SparkleAppcastParser.parse(data: noVersion, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(noVersionParsed?.items.count == 1)
        precondition(noVersionParsed?.latest == nil)

        // Equal versions prefer the later item.
        let tie = UpdateVersionFixture.feed([
            UpdateVersionFixture.item(short: "4.0.0", build: "1", url: "https://www.iina.io/first.dmg", link: "https://www.iina.io/first"),
            UpdateVersionFixture.item(short: "4.0.0", build: "2", url: "https://www.iina.io/second.dmg", link: "https://www.iina.io/second"),
        ].joined())
        let tieParsed = SparkleAppcastParser.parse(data: tie, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(tieParsed?.latest?.link == URL(string: "https://www.iina.io/second"))

        // Invalid item link/enclosure URL is rejected; the item version is still available.
        let invalidURLs = UpdateVersionFixture.feed(
            UpdateVersionFixture.item(short: "5.0", build: "5", url: "ftp://www.iina.io/bad.dmg", link: "javascript:alert(1)"))
        let invalidParsed = SparkleAppcastParser.parse(data: invalidURLs, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(invalidParsed?.latest?.displayVersion == "5.0")
        precondition(invalidParsed?.latest?.downloadURL == nil)
        precondition(invalidParsed?.latest?.link == nil)

        // channelLink only takes the first valid channel-level link.
        let multiLink = Data("""
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
        <link>https://www.iina.io/</link><link>https://other.example.com/</link>
        <item><link>https://www.iina.io/download</link><enclosure url="https://www.iina.io/a.dmg" sparkle:shortVersionString="1.0" /></item>
        </channel></rss>
        """.utf8)
        let multiParsed = SparkleAppcastParser.parse(data: multiLink, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(multiParsed?.channelLink == URL(string: "https://www.iina.io/"))
        precondition(multiParsed?.latest?.link == URL(string: "https://www.iina.io/download"))

        let elapsed = Date()
        let bigItems = (1...300).map { index in
            UpdateVersionFixture.item(short: "1.0.\(index)", build: "\(index)", url: "https://www.iina.io/\(index).dmg")
        }.joined()
        let big = UpdateVersionFixture.feed(bigItems)
        let bigParsed = SparkleAppcastParser.parse(data: big, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(bigParsed?.items.count == 300)
        precondition(bigParsed?.latest?.displayVersion == "1.0.300")
        precondition(Date().timeIntervalSince(elapsed) < 5)
    }

    private static func testAppcastFiltering() {
        let items = [
            UpdateVersionFixture.item(short: "4.0.0", build: "400", url: "https://www.iina.io/4.dmg", minOS: "99.0"),
            UpdateVersionFixture.item(short: "3.9.0", build: "390", url: "https://www.iina.io/3.9.dmg", minOS: "12.0"),
            UpdateVersionFixture.item(short: "3.8.0", build: "380", url: "https://www.iina.io/3.8.dmg",
                                      minOS: "14.2.0"),
            UpdateVersionFixture.item(short: "3.7.0", build: "370", url: "https://www.iina.io/3.7.dmg",
                                      minOS: "14.2.1"),
            UpdateVersionFixture.item(short: "3.6.0", build: "360", url: "https://www.iina.io/3.6.dmg"),
        ].joined()
        let feed = UpdateVersionFixture.feed(items)
        let parsed = SparkleAppcastParser.parse(data: feed, currentOSVersion: UpdateVersionFixture.os(14, 2, 0))
        precondition(parsed?.items.count == 5)
        // 4.0 requires 99.0 > 14.2.0; 3.7 requires 14.2.1 > 14.2.0; 3.9/3.8 are compatible.
        precondition(parsed?.latest?.displayVersion == "3.9.0")

        let stableItems = [
            UpdateVersionFixture.item(short: "5.0", build: "500", url: "https://www.iina.io/5.dmg", channel: "beta"),
            UpdateVersionFixture.item(short: "4.0-beta.1", build: "400", url: "https://www.iina.io/4b.dmg"),
            UpdateVersionFixture.item(short: "3.9-rc.2", build: "390", url: "https://www.iina.io/39rc.dmg"),
            UpdateVersionFixture.item(short: "3.8-preview", build: "380", url: "https://www.iina.io/38p.dmg"),
            UpdateVersionFixture.item(short: "3.7-nightly", build: "370", url: "https://www.iina.io/37n.dmg"),
            UpdateVersionFixture.item(short: "3.6-canary", build: "360", url: "https://www.iina.io/36c.dmg"),
            UpdateVersionFixture.item(short: "3.5-dev", build: "350", url: "https://www.iina.io/35d.dmg"),
            UpdateVersionFixture.item(short: "3.4-alpha", build: "340", url: "https://www.iina.io/34a.dmg"),
            UpdateVersionFixture.item(short: "3.3", build: "330", url: "https://www.iina.io/33.dmg"),
        ].joined()
        let stable = SparkleAppcastParser.parse(data: UpdateVersionFixture.feed(stableItems),
                                                currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(stable?.items.count == 9)
        precondition(stable?.latest?.displayVersion == "3.3")
        precondition(stable?.latest?.channel == nil)

        // Explicit beta channel accepts un-channeled items and items on that channel, but not alpha.
        let channelFeed = UpdateVersionFixture.feed([
            UpdateVersionFixture.item(short: "6.0", build: "600", url: "https://www.iina.io/6.dmg", channel: "beta"),
            UpdateVersionFixture.item(short: "5.5", build: "550", url: "https://www.iina.io/55.dmg"),
            UpdateVersionFixture.item(short: "7.0", build: "700", url: "https://www.iina.io/7.dmg", channel: "alpha"),
            UpdateVersionFixture.item(short: "5.0-beta.1", build: "500", url: "https://www.iina.io/50b.dmg", channel: "BETA"),
        ].joined())
        let channelParsed = SparkleAppcastParser.parse(data: channelFeed,
                                                       currentOSVersion: UpdateVersionFixture.os(14, 0),
                                                       channel: "beta")
        precondition(channelParsed?.latest?.displayVersion == "6.0")
        precondition(channelParsed?.latest?.channel == "beta")

        // Blank channel parameter is treated as the stable channel.
        let blankChannel = SparkleAppcastParser.parse(data: UpdateVersionFixture.feed(stableItems),
                                                      currentOSVersion: UpdateVersionFixture.os(14, 0),
                                                      channel: "   ")
        precondition(blankChannel?.latest?.displayVersion == "3.3")
    }

    private static func testAppcastChannelAndOS() {
        let attributeOS = UpdateVersionFixture.feed(
            UpdateVersionFixture.item(short: "9.0", build: "900", url: "https://www.iina.io/9.dmg", os: "ios", osAsAttribute: true))
        let attributeParsed = SparkleAppcastParser.parse(data: attributeOS, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(attributeParsed?.latest == nil)

        let macosOS = UpdateVersionFixture.feed([
            UpdateVersionFixture.item(short: "10.0", build: "1000", url: "https://www.iina.io/10.dmg", os: "ios", osAsAttribute: true),
            UpdateVersionFixture.item(short: "9.0", build: "900", url: "https://www.iina.io/9.dmg", os: "macOS", osAsAttribute: true),
            UpdateVersionFixture.item(short: "8.0", build: "800", url: "https://www.iina.io/8.dmg"),
        ].joined())
        let macosParsed = SparkleAppcastParser.parse(data: macosOS, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(macosParsed?.latest?.displayVersion == "9.0")

        let attrChannel = UpdateVersionFixture.feed(
            UpdateVersionFixture.item(short: "4.0", build: "400", url: "https://www.iina.io/4.dmg",
                                      channel: "beta", channelAsAttribute: true))
        let attrParsed = SparkleAppcastParser.parse(data: attrChannel, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(attrParsed?.latest == nil)
        let attrBeta = SparkleAppcastParser.parse(data: attrChannel, currentOSVersion: UpdateVersionFixture.os(14, 0), channel: "beta")
        precondition(attrBeta?.latest?.displayVersion == "4.0")
    }

    private static func testAppcastDeltaAndInvalid() {
        // A full enclosure followed by a delta enclosure picks the full download URL.
        let mixed = UpdateVersionFixture.feed("""
        <item><title>Mixed</title>
        <enclosure url="https://www.iina.io/full-3.5.dmg" sparkle:version="350" sparkle:shortVersionString="3.5.0" />
        <enclosure url="https://www.iina.io/delta-3.4-3.5.dmg" sparkle:deltaFrom="3.4.0" sparkle:version="350" sparkle:shortVersionString="3.5.0" />
        </item>
        """)
        let mixedParsed = SparkleAppcastParser.parse(data: mixed, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(mixedParsed?.latest?.downloadURL == URL(string: "https://www.iina.io/full-3.5.dmg"))
        precondition(mixedParsed?.items.count == 1)

        // A delta-only item keeps its versions but has no download URL and still participates in latest selection.
        let deltaOnly = UpdateVersionFixture.feed(UpdateVersionFixture.item(
            short: "6.0", build: "600", url: "https://www.iina.io/delta-5.9-6.0.dmg", deltaFrom: "5.9.0"))
        let deltaParsed = SparkleAppcastParser.parse(data: deltaOnly, currentOSVersion: UpdateVersionFixture.os(14, 0))
        precondition(deltaParsed?.latest?.displayVersion == "6.0")
        precondition(deltaParsed?.latest?.buildVersion == "600")
        precondition(deltaParsed?.latest?.downloadURL == nil)
        precondition(deltaParsed?.latest?.shortVersion == "6.0")

        // Invalid XML -> nil.
        precondition(SparkleAppcastParser.parse(data: Data("<rss><channel><item>".utf8),
                                                currentOSVersion: UpdateVersionFixture.os(14, 0)) == nil)
        precondition(SparkleAppcastParser.parse(data: Data("not xml at all".utf8),
                                                currentOSVersion: UpdateVersionFixture.os(14, 0)) == nil)
        precondition(SparkleAppcastParser.parse(data: Data(),
                                                currentOSVersion: UpdateVersionFixture.os(14, 0)) == nil)

        // Root not rss/channel -> nil.
        precondition(SparkleAppcastParser.parse(data: Data("<plist><dict></dict></plist>".utf8),
                                                currentOSVersion: UpdateVersionFixture.os(14, 0)) == nil)
        precondition(SparkleAppcastParser.parse(data: Data("<rss version=\"2.0\"></rss>".utf8),
                                                currentOSVersion: UpdateVersionFixture.os(14, 0)) == nil)

        // Valid feed without items -> Appcast(items: [], latest: nil).
        let empty = UpdateVersionFixture.feed("", channelLink: nil)
        guard let emptyParsed = SparkleAppcastParser.parse(data: empty, currentOSVersion: UpdateVersionFixture.os(14, 0)) else {
            preconditionFailure("Valid empty feed must parse")
        }
        precondition(emptyParsed.items.isEmpty)
        precondition(emptyParsed.latest == nil)
        precondition(emptyParsed.channelLink == nil)
    }
}
