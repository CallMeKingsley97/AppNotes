import Foundation

/// 版本比较与外部链接安全校验。
enum UpdateVersion {
    /// 语义化比较：忽略前导 v、构建元数据（+ 之后）与逗号后的 build 号（如 cask "1.2.3,456" 取 1.2.3）。
    /// 按 "." 分段比较前导数字；缺失段视为 0；预发布后缀（-beta.1 等）小于同号正式版。
    /// 无法解析出任何数字时返回 .orderedSame（保守：不视为更新）。
    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = parse(lhs)
        let right = parse(rhs)
        if !left.hasDigits && !right.hasDigits { return .orderedSame }

        let count = max(left.core.count, right.core.count)
        for index in 0..<count {
            let l = index < left.core.count ? left.core[index] : "0"
            let r = index < right.core.count ? right.core[index] : "0"
            let result = compareNumeric(l, r)
            if result != .orderedSame { return result }
        }
        return comparePrerelease(left.prerelease, right.prerelease)
    }

    /// candidate 非空且 compare(candidate, installed) == .orderedDescending；installed 为空按 "0"。
    static func isNewer(_ candidate: String?, than installed: String?) -> Bool {
        guard let candidate = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
              !candidate.isEmpty else { return false }
        let installedTrimmed = installed?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let baseline = installedTrimmed.isEmpty ? "0" : installedTrimmed
        return compare(candidate, baseline) == .orderedDescending
    }

    private struct ParsedVersion {
        let core: [String]
        let prerelease: String?
        let hasDigits: Bool
    }

    private static func parse(_ raw: String) -> ParsedVersion {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("v") { value.removeFirst() }
        if let plus = value.firstIndex(of: "+") { value = String(value[..<plus]) }
        if let comma = value.firstIndex(of: ",") { value = String(value[..<comma]) }

        var corePart = value
        var prerelease: String?
        if let dash = value.firstIndex(of: "-") {
            corePart = String(value[..<dash])
            let suffix = String(value[value.index(after: dash)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !suffix.isEmpty { prerelease = suffix }
        }

        var hasDigits = false
        let segments = corePart.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        var core: [String] = []
        for segment in segments {
            if let numeric = leadingDigits(segment) {
                hasDigits = true
                core.append(numeric)
            } else {
                core.append("0")
            }
        }
        if core.isEmpty { core = ["0"] }
        return ParsedVersion(core: core, prerelease: prerelease, hasDigits: hasDigits)
    }

    private static func leadingDigits(_ segment: String) -> String? {
        var digits = ""
        for character in segment {
            if character.isASCII && character.isNumber {
                digits.append(character)
            } else {
                break
            }
        }
        guard !digits.isEmpty else { return nil }
        return normalizedDigits(digits)
    }

    private static func normalizedDigits(_ digits: String) -> String {
        let trimmed = digits.drop(while: { $0 == "0" })
        return trimmed.isEmpty ? "0" : String(trimmed)
    }

    private static func compareNumeric(_ lhs: String, _ rhs: String) -> ComparisonResult {
        if lhs.count != rhs.count {
            return lhs.count < rhs.count ? .orderedAscending : .orderedDescending
        }
        if lhs == rhs { return .orderedSame }
        return lhs < rhs ? .orderedAscending : .orderedDescending
    }

    private static func comparePrerelease(_ lhs: String?, _ rhs: String?) -> ComparisonResult {
        switch (lhs, rhs) {
        case (nil, nil):
            return .orderedSame
        case (nil, _):
            return .orderedDescending
        case (_, nil):
            return .orderedAscending
        case let (leftValue?, rightValue?):
            let left = leftValue.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            let right = rightValue.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            let count = min(left.count, right.count)
            for index in 0..<count {
                let a = left[index]
                let b = right[index]
                let aIsNumber = isAllDigits(a)
                let bIsNumber = isAllDigits(b)
                if aIsNumber && bIsNumber {
                    let result = compareNumeric(normalizedDigits(a), normalizedDigits(b))
                    if result != .orderedSame { return result }
                } else if aIsNumber && !bIsNumber {
                    return .orderedAscending
                } else if !aIsNumber && bIsNumber {
                    return .orderedDescending
                } else if a != b {
                    return a < b ? .orderedAscending : .orderedDescending
                }
            }
            if left.count == right.count { return .orderedSame }
            return left.count < right.count ? .orderedAscending : .orderedDescending
        }
    }

    private static func isAllDigits(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy { $0.isASCII && $0.isNumber }
    }
}

/// 仅允许 http/https（host 非空）并过滤非官网域名。
enum UpdateURL {
    private static let blockedSuffixes: [String] = [
        "raw.githubusercontent.com",
        "githubusercontent.com",
        "github.io",
        "gitlab.io",
        "pages.dev",
        "netlify.app",
        "vercel.app",
        "cloudfront.net",
        "amazonaws.com",
        "googleapis.com",
        "azureedge.net",
        "fastly.net",
        "jsdelivr.net",
        "sourceforge.net",
        "bitbucket.io",
        "codeberg.page",
        "firebaseapp.com",
        "web.app",
        "supabase.co",
    ]

    static func web(string: String?) -> URL? {
        guard let string = string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !string.isEmpty,
              let url = URL(string: string) else { return nil }
        return web(url: url)
    }

    static func web(url: URL?) -> URL? {
        guard let url,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else { return nil }
        return url
    }

    static func officialWeb(string: String?) -> URL? {
        guard let url = web(string: string) else { return nil }
        return officialWeb(url: url)
    }

    static func officialWeb(url: URL?) -> URL? {
        guard let url = web(url: url), let host = url.host, isOfficialHost(host) else { return nil }
        return url
    }

    static func hostRoot(of url: URL) -> URL? {
        guard let host = url.host, !host.isEmpty else { return nil }
        return URL(string: "https://\(host)/")
    }

    static func isOfficialHost(_ host: String) -> Bool {
        let value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty, value.contains("."), value != "localhost" else { return false }
        for suffix in blockedSuffixes {
            if value == suffix || value.hasSuffix("." + suffix) { return false }
        }
        return true
    }
}

/// 生成并校验打开外部链接的目标地址。
enum UpdateDestination {
    /// https://apps.apple.com/<country>/app/id<id>?l=<zh-Hans-CN|en-US>&platform=mac
    static func appStoreURL(appStoreID: Int64, country: String, language: String) -> URL {
        let candidate = country.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let region = isTwoASCIILetters(candidate) ? candidate : "us"
        let localization = language == "zh-Hans" ? "zh-Hans-CN" : "en-US"
        let value = "https://apps.apple.com/\(region)/app/id\(appStoreID)?l=\(localization)&platform=mac"
        return URL(string: value) ?? URL(fileURLWithPath: "/")
    }

    /// https://www.bing.com/search?q=<appName> 官网；构造失败回退 https://www.bing.com/。
    static func searchURL(appName: String) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.bing.com"
        components.path = "/search"
        components.queryItems = [URLQueryItem(name: "q", value: "\(appName) 官网")]
        if let url = components.url { return url }
        return URL(string: "https://www.bing.com/") ?? URL(fileURLWithPath: "/")
    }

    /// homepage 经 UpdateURL.web 校验后返回，否则搜索兜底。
    static func websiteURL(homepage: URL?, appName: String) -> URL {
        UpdateURL.web(url: homepage) ?? searchURL(appName: appName)
    }

    private static func isTwoASCIILetters(_ value: String) -> Bool {
        value.count == 2 && value.unicodeScalars.allSatisfy { $0.value >= 97 && $0.value <= 122 }
    }
}
