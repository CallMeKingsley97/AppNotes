import Foundation

struct SparkleMetadata: Equatable, Sendable {
    let feedURL: URL?
    let publicKey: String?
    let hasSparkleFramework: Bool

    var isBuiltInUpdater: Bool { feedURL != nil || publicKey != nil || hasSparkleFramework }

    static func read(bundlePath: String) -> SparkleMetadata {
        let bundle = Bundle(path: bundlePath)
        let feedURL = UpdateURL.web(string: bundle?.object(forInfoDictionaryKey: "SUFeedURL") as? String)
        let rawKey = bundle?.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        let trimmedKey = rawKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let publicKey = (trimmedKey?.isEmpty == false) ? trimmedKey : nil
        let frameworkPath = (bundlePath as NSString).appendingPathComponent("Contents/Frameworks/Sparkle.framework")
        let hasFramework = !bundlePath.isEmpty && FileManager.default.fileExists(atPath: frameworkPath)
        return SparkleMetadata(feedURL: feedURL,
                               publicKey: publicKey,
                               hasSparkleFramework: hasFramework)
    }
}

enum UpdateSourceKind: String, Codable, Sendable, CaseIterable {
    case system, manual, appStore, homebrew, sparkle, website

    var titleKey: String { "update.source.\(rawValue)" }
}

enum UpdateSource: Equatable, Sendable {
    case system
    case manual(appStoreID: Int64?, country: String)
    case appStore(appStoreID: Int64, country: String)
    case homebrew(HomebrewCaskMapping)
    case builtInUpdate(feedURL: URL?)
    case website

    var kind: UpdateSourceKind {
        switch self {
        case .system: return .system
        case .manual: return .manual
        case .appStore: return .appStore
        case .homebrew: return .homebrew
        case .builtInUpdate: return .sparkle
        case .website: return .website
        }
    }

    var caskToken: String? {
        guard case .homebrew(let mapping) = self else { return nil }
        return mapping.token
    }
}

enum UpdateSourceResolver {
    /// 按需求优先级解析；纯函数，不访问磁盘（元数据由调用方传入）。
    static func resolve(app: AppEntry, cask: HomebrewCaskMapping?, sparkle: SparkleMetadata) -> UpdateSource {
        if app.origin == .manual {
            return .manual(appStoreID: app.appStoreID, country: app.storeCountryCode)
        }
        if app.path.hasPrefix("/System/") {
            return .system
        }
        if let bundleID = app.bundleID {
            if bundleID.hasPrefix("com.apple.") { return .system }
            if let mainID = Bundle.main.bundleIdentifier, bundleID == mainID { return .system }
        }
        if let id = app.appStoreID {
            return .appStore(appStoreID: id, country: app.storeCountryCode)
        }
        if let cask {
            return .homebrew(cask)
        }
        if sparkle.isBuiltInUpdater {
            return .builtInUpdate(feedURL: sparkle.feedURL)
        }
        return .website
    }
}

enum WebsiteResolver {
    /// 顺序：caskHomepage（UpdateURL.web）→ appcastLink（UpdateURL.officialWeb）→ feedURL 根地址（UpdateURL.officialWeb）→ nil
    static func resolve(caskHomepage: URL?, appcastLink: URL?, feedURL: URL?) -> URL? {
        if let homepage = UpdateURL.web(url: caskHomepage) { return homepage }
        if let link = UpdateURL.officialWeb(url: appcastLink) { return link }
        if let feed = UpdateURL.web(url: feedURL),
           let root = UpdateURL.hostRoot(of: feed),
           let safe = UpdateURL.officialWeb(url: root) {
            return safe
        }
        return nil
    }

    static func sparkleHomepage(feedURL: URL?, appcastLink: URL?) -> URL? {
        resolve(caskHomepage: nil, appcastLink: appcastLink, feedURL: feedURL)
    }
}
