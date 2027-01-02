import Foundation

private enum UpdateSourceFixtures {
    static func app(path: String = "/Applications/Example.app", name: String = "Example",
                    bundleID: String? = "com.example.mac", version: String? = "1.0",
                    appStoreID: Int64? = nil, country: String? = nil,
                    origin: AppOrigin = .installed) -> AppEntry {
        AppEntry(path: path, name: name, bundleID: bundleID, version: version,
                 appStoreID: appStoreID, storefrontCountryCode: country, origin: origin)
    }

    static func mapping(token: String = "example-cask") -> HomebrewCaskMapping {
        HomebrewCaskMapping(token: token, installedVersion: "1.0",
                            appPath: "/Applications/Example.app",
                            caskroomAppPath: "/opt/homebrew/Caskroom/\(token)/1.0/Example.app")
    }

    static let emptySparkle = SparkleMetadata(feedURL: nil, publicKey: nil, hasSparkleFramework: false)
    static let feedURL = URL(string: "https://www.iina.io/appcast.xml")!
    static let builtInSparkle = SparkleMetadata(feedURL: feedURL, publicKey: nil, hasSparkleFramework: false)

    static func makeTempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("appnotes-update-source-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func makeBundle(in root: URL, name: String, info: [String: Any]?, framework: Bool) -> URL {
        let bundle = root.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        try! FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        if let info {
            let data = try! PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try! data.write(to: contents.appendingPathComponent("Info.plist"))
        }
        if framework {
            let frameworkDir = contents.appendingPathComponent("Frameworks/Sparkle.framework", isDirectory: true)
            try! FileManager.default.createDirectory(at: frameworkDir, withIntermediateDirectories: true)
        }
        return bundle
    }
}

@main
struct UpdateSourceTests {
    static func main() throws {
        testSourceKinds()
        testSparkleMetadataRead()
        testResolverPriority()
        testWebsiteResolver()
        print("Passed: source kind mapping, Sparkle metadata bundle reads, source priority (manual/system/App Store/Homebrew/Sparkle/website), and website resolution order/filters.")
    }

    private static func testSourceKinds() {
        precondition(Set(UpdateSourceKind.allCases.map(\.rawValue))
            == Set(["system", "manual", "appStore", "homebrew", "sparkle", "website"]))
        precondition(UpdateSourceKind.allCases.count == 6)
        for kind in UpdateSourceKind.allCases {
            precondition(kind.titleKey == "update.source.\(kind.rawValue)")
        }
        precondition(UpdateSourceKind.appStore.titleKey == "update.source.appStore")
        precondition(UpdateSourceKind.sparkle.titleKey == "update.source.sparkle")

        let mapping = UpdateSourceFixtures.mapping(token: "demo-cask")
        precondition(UpdateSource.system.kind == .system && UpdateSource.system.caskToken == nil)
        precondition(UpdateSource.manual(appStoreID: 1, country: "us").kind == .manual)
        precondition(UpdateSource.manual(appStoreID: 1, country: "us").caskToken == nil)
        precondition(UpdateSource.appStore(appStoreID: 1, country: "us").kind == .appStore)
        precondition(UpdateSource.appStore(appStoreID: 1, country: "us").caskToken == nil)
        precondition(UpdateSource.homebrew(mapping).kind == .homebrew)
        precondition(UpdateSource.homebrew(mapping).caskToken == "demo-cask")
        precondition(UpdateSource.builtInUpdate(feedURL: UpdateSourceFixtures.feedURL).kind == .sparkle)
        precondition(UpdateSource.builtInUpdate(feedURL: nil).caskToken == nil)
        precondition(UpdateSource.website.kind == .website && UpdateSource.website.caskToken == nil)

        let encoded = try! JSONEncoder().encode(UpdateSourceKind.homebrew)
        precondition(String(decoding: encoded, as: UTF8.self) == "\"homebrew\"")
        let decoded = try! JSONDecoder().decode(UpdateSourceKind.self, from: encoded)
        precondition(decoded == .homebrew)
    }

    private static func testSparkleMetadataRead() {
        let root = UpdateSourceFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let full = UpdateSourceFixtures.makeBundle(
            in: root, name: "Full",
            info: ["CFBundleIdentifier": "com.example.full",
                   "SUFeedURL": "https://www.iina.io/appcast.xml",
                   "SUPublicEDKey": "  ABCDEF123456  "],
            framework: true)
        let fullMeta = SparkleMetadata.read(bundlePath: full.path)
        precondition(fullMeta.feedURL == URL(string: "https://www.iina.io/appcast.xml"))
        precondition(fullMeta.publicKey == "ABCDEF123456")
        precondition(fullMeta.hasSparkleFramework)
        precondition(fullMeta.isBuiltInUpdater)

        let feedOnly = UpdateSourceFixtures.makeBundle(
            in: root, name: "FeedOnly", info: ["SUFeedURL": "https://example.com/feed.xml"], framework: false)
        let feedOnlyMeta = SparkleMetadata.read(bundlePath: feedOnly.path)
        precondition(feedOnlyMeta.feedURL == URL(string: "https://example.com/feed.xml"))
        precondition(feedOnlyMeta.publicKey == nil)
        precondition(!feedOnlyMeta.hasSparkleFramework)
        precondition(feedOnlyMeta.isBuiltInUpdater)

        let invalidFeed = UpdateSourceFixtures.makeBundle(
            in: root, name: "InvalidFeed",
            info: ["SUFeedURL": "ftp://example.com/feed.xml", "SUPublicEDKey": "   "],
            framework: false)
        let invalidFeedMeta = SparkleMetadata.read(bundlePath: invalidFeed.path)
        precondition(invalidFeedMeta.feedURL == nil)
        precondition(invalidFeedMeta.publicKey == nil)
        precondition(!invalidFeedMeta.hasSparkleFramework)
        precondition(!invalidFeedMeta.isBuiltInUpdater)

        let keyOnly = UpdateSourceFixtures.makeBundle(
            in: root, name: "KeyOnly", info: ["SUPublicEDKey": "PUBKEY"], framework: false)
        let keyOnlyMeta = SparkleMetadata.read(bundlePath: keyOnly.path)
        precondition(keyOnlyMeta.feedURL == nil)
        precondition(keyOnlyMeta.publicKey == "PUBKEY")
        precondition(keyOnlyMeta.isBuiltInUpdater)

        let frameworkOnly = UpdateSourceFixtures.makeBundle(
            in: root, name: "FrameworkOnly", info: nil, framework: true)
        let frameworkMeta = SparkleMetadata.read(bundlePath: frameworkOnly.path)
        precondition(frameworkMeta.feedURL == nil)
        precondition(frameworkMeta.publicKey == nil)
        precondition(frameworkMeta.hasSparkleFramework)
        precondition(frameworkMeta.isBuiltInUpdater)

        let plain = UpdateSourceFixtures.makeBundle(
            in: root, name: "Plain", info: ["CFBundleIdentifier": "com.example.plain"], framework: false)
        let plainMeta = SparkleMetadata.read(bundlePath: plain.path)
        precondition(plainMeta == UpdateSourceFixtures.emptySparkle)

        let missingMeta = SparkleMetadata.read(bundlePath: root.appendingPathComponent("Missing.app").path)
        precondition(missingMeta == UpdateSourceFixtures.emptySparkle)
        let emptyMeta = SparkleMetadata.read(bundlePath: "")
        precondition(emptyMeta == UpdateSourceFixtures.emptySparkle)
    }

    private static func testResolverPriority() {
        let mapping = UpdateSourceFixtures.mapping()
        let empty = UpdateSourceFixtures.emptySparkle
        let builtIn = UpdateSourceFixtures.builtInSparkle

        // 1. Manual import wins over everything, including system path and App Store metadata.
        let manual = UpdateSourceFixtures.app(path: "/System/Applications/Manual.app", bundleID: "com.apple.Manual",
                                              version: nil, appStoreID: 123, country: "CN", origin: .manual)
        precondition(UpdateSourceResolver.resolve(app: manual, cask: mapping, sparkle: builtIn)
            == .manual(appStoreID: 123, country: "cn"))
        let manualNoID = UpdateSourceFixtures.app(appStoreID: nil, country: "USA", origin: .manual)
        precondition(UpdateSourceResolver.resolve(app: manualNoID, cask: nil, sparkle: empty)
            == .manual(appStoreID: nil, country: "us"))

        // 2. System apps: /System/ paths and com.apple.* bundle IDs.
        let systemPath = UpdateSourceFixtures.app(path: "/System/Applications/Notes.app", bundleID: "com.example.notes",
                                                  appStoreID: 42, country: "us")
        precondition(UpdateSourceResolver.resolve(app: systemPath, cask: mapping, sparkle: builtIn) == .system)
        let systemLibrary = UpdateSourceFixtures.app(path: "/System/Library/CoreServices/Foo.app", bundleID: nil)
        precondition(UpdateSourceResolver.resolve(app: systemLibrary, cask: nil, sparkle: empty) == .system)
        let appleBundle = UpdateSourceFixtures.app(path: "/Applications/Safari.app", bundleID: "com.apple.Safari",
                                                   appStoreID: 42, country: "us")
        precondition(UpdateSourceResolver.resolve(app: appleBundle, cask: mapping, sparkle: builtIn) == .system)
        let similarBundle = UpdateSourceFixtures.app(path: "/Applications/Similar.app", bundleID: "com.appleish.App")
        precondition(UpdateSourceResolver.resolve(app: similarBundle, cask: nil, sparkle: empty) == .website)
        let similarPath = UpdateSourceFixtures.app(path: "/Applications/System Helper.app", bundleID: "com.example.helper")
        precondition(UpdateSourceResolver.resolve(app: similarPath, cask: nil, sparkle: empty) == .website)
        if let mainID = Bundle.main.bundleIdentifier {
            let selfApp = UpdateSourceFixtures.app(path: "/Applications/AppNotes.app", bundleID: mainID)
            precondition(UpdateSourceResolver.resolve(app: selfApp, cask: nil, sparkle: empty) == .system)
        }

        // 3. App Store beats Homebrew and Sparkle.
        let storeApp = UpdateSourceFixtures.app(path: "/Applications/Pages.app", bundleID: "com.example.pages",
                                                appStoreID: 409201541, country: "US")
        precondition(UpdateSourceResolver.resolve(app: storeApp, cask: mapping, sparkle: builtIn)
            == .appStore(appStoreID: 409201541, country: "us"))
        let storeDefaultCountry = UpdateSourceFixtures.app(appStoreID: 409201541, country: nil)
        precondition(UpdateSourceResolver.resolve(app: storeDefaultCountry, cask: nil, sparkle: empty)
            == .appStore(appStoreID: 409201541, country: "us"))
        let storeInvalidCountry = UpdateSourceFixtures.app(appStoreID: 409201541, country: "USA")
        precondition(UpdateSourceResolver.resolve(app: storeInvalidCountry, cask: nil, sparkle: empty)
            == .appStore(appStoreID: 409201541, country: "us"))

        // 4. Homebrew beats Sparkle even when both are present.
        let brewApp = UpdateSourceFixtures.app(path: "/Applications/Example.app", bundleID: "com.example.mac")
        precondition(UpdateSourceResolver.resolve(app: brewApp, cask: mapping, sparkle: builtIn)
            == .homebrew(mapping))

        // 5. Built-in updater detection: feed, public key, or Sparkle.framework.
        precondition(UpdateSourceResolver.resolve(app: brewApp, cask: nil, sparkle: builtIn)
            == .builtInUpdate(feedURL: UpdateSourceFixtures.feedURL))
        let keySparkle = SparkleMetadata(feedURL: nil, publicKey: "KEY", hasSparkleFramework: false)
        precondition(UpdateSourceResolver.resolve(app: brewApp, cask: nil, sparkle: keySparkle)
            == .builtInUpdate(feedURL: nil))
        let frameworkSparkle = SparkleMetadata(feedURL: nil, publicKey: nil, hasSparkleFramework: true)
        precondition(UpdateSourceResolver.resolve(app: brewApp, cask: nil, sparkle: frameworkSparkle)
            == .builtInUpdate(feedURL: nil))

        // 6. Everything else is a website app.
        precondition(UpdateSourceResolver.resolve(app: brewApp, cask: nil, sparkle: empty) == .website)
        let emptyMeta = SparkleMetadata(feedURL: nil, publicKey: nil, hasSparkleFramework: false)
        precondition(!emptyMeta.isBuiltInUpdater)
    }

    private static func testWebsiteResolver() {
        let caskHome = URL(string: "https://bowen.dev/")!
        let appcast = URL(string: "https://www.iina.io/download")!
        let feed = URL(string: "https://www.iina.io/appcast.xml")!
        let rawFeed = URL(string: "https://raw.githubusercontent.com/iina/iina/develop/appcast.xml")!
        let pagesFeed = URL(string: "https://jordanbaird.github.io/ice-releases/appcast.xml")!

        // cask homepage is trusted as-is when it is an http(s) URL with a host.
        precondition(WebsiteResolver.resolve(caskHomepage: caskHome, appcastLink: appcast, feedURL: feed) == caskHome)
        precondition(WebsiteResolver.resolve(caskHomepage: URL(string: "https://user.github.io/app/")!,
                                             appcastLink: appcast, feedURL: feed)
            == URL(string: "https://user.github.io/app/"))
        precondition(WebsiteResolver.resolve(caskHomepage: URL(string: "ftp://bowen.dev/")!,
                                             appcastLink: appcast, feedURL: feed) == appcast)
        precondition(WebsiteResolver.resolve(caskHomepage: URL(string: "javascript:alert(1)")!,
                                             appcastLink: appcast, feedURL: feed) == appcast)

        // appcast channel link is accepted only when it is an official host.
        precondition(WebsiteResolver.resolve(caskHomepage: nil, appcastLink: appcast, feedURL: feed) == appcast)
        precondition(WebsiteResolver.resolve(caskHomepage: nil,
                                             appcastLink: URL(string: "https://user.github.io/app/")!,
                                             feedURL: feed) == URL(string: "https://www.iina.io/"))
        precondition(WebsiteResolver.resolve(caskHomepage: nil,
                                             appcastLink: URL(string: "https://raw.githubusercontent.com/a/b/appcast.xml")!,
                                             feedURL: feed) == URL(string: "https://www.iina.io/"))
        precondition(WebsiteResolver.resolve(caskHomepage: nil,
                                             appcastLink: URL(string: "https://cdn.amazonaws.com/download")!,
                                             feedURL: feed) == URL(string: "https://www.iina.io/"))

        // Feed host root is forced to https and filtered through the official host list.
        precondition(WebsiteResolver.resolve(caskHomepage: nil, appcastLink: nil, feedURL: feed)
            == URL(string: "https://www.iina.io/"))
        precondition(WebsiteResolver.resolve(caskHomepage: nil, appcastLink: nil,
                                             feedURL: URL(string: "http://example.com/feed.xml")!)
            == URL(string: "https://example.com/"))
        precondition(WebsiteResolver.resolve(caskHomepage: nil, appcastLink: nil, feedURL: rawFeed) == nil)
        precondition(WebsiteResolver.resolve(caskHomepage: nil, appcastLink: nil, feedURL: pagesFeed) == nil)
        precondition(WebsiteResolver.resolve(caskHomepage: nil, appcastLink: nil,
                                             feedURL: URL(string: "https://raw.githubusercontent.com/appcast.xml")!) == nil)
        precondition(WebsiteResolver.resolve(caskHomepage: nil, appcastLink: nil,
                                             feedURL: URL(string: "ftp://www.iina.io/appcast.xml")!) == nil)
        precondition(WebsiteResolver.resolve(caskHomepage: nil, appcastLink: nil, feedURL: nil) == nil)
        precondition(WebsiteResolver.resolve(caskHomepage: nil,
                                             appcastLink: URL(string: "https://www.iina.io/download")!,
                                             feedURL: nil) == appcast)
        precondition(WebsiteResolver.resolve(caskHomepage: nil,
                                             appcastLink: URL(string: "https://raw.githubusercontent.com/a/b")!,
                                             feedURL: rawFeed) == nil)

        precondition(WebsiteResolver.sparkleHomepage(feedURL: feed, appcastLink: nil)
            == URL(string: "https://www.iina.io/"))
        precondition(WebsiteResolver.sparkleHomepage(feedURL: feed, appcastLink: appcast) == appcast)
        precondition(WebsiteResolver.sparkleHomepage(feedURL: rawFeed, appcastLink: nil) == nil)
        precondition(WebsiteResolver.sparkleHomepage(feedURL: nil, appcastLink: nil) == nil)
    }
}
