import Foundation

enum UpdateNetworkError: Error, Equatable {
    case invalidURL
    case invalidResponse
    case tooLarge
}

private var updateNetworkUserAgent: String {
    "AppNotes/\(AppVersion.current) (macOS; App updates)"
}

/// iTunes lookup 命中及其平台类型。
struct AppStoreLookupMatch: Equatable, Sendable {
    /// lookup 返回的版本号。
    let version: String
    /// 多平台应用（kind == "software"）的 lookup 版本可能是 iOS 版本，需用 Mac 商店页面确认。
    let requiresMacPageVerification: Bool
}

protocol AppStoreUpdateLookingUp: Sendable {
    /// ids 去重且 >0，最多取前 10 个；返回 [trackId: 最新版本号]（只含校验通过的命中）。
    func lookup(ids: [Int64], country: String) async throws -> [Int64: String]

    /// 与 lookup 相同，但附带平台信息；默认实现把 lookup 版本视为可直接采用（兼容仅实现 lookup 的桩）。
    func lookupMatches(ids: [Int64], country: String) async throws -> [Int64: AppStoreLookupMatch]

    /// 抓取并校验 Mac 商店页面版本；不可用/结构缺失/无法确认时返回 nil（fail-closed）。
    /// 取消与限流抛出错误，其他失败尝试下一地区后返回 nil。
    func macVersion(id: Int64, country: String) async throws -> String?
}

extension AppStoreUpdateLookingUp {
    func lookupMatches(ids: [Int64], country: String) async throws -> [Int64: AppStoreLookupMatch] {
        let versions = try await lookup(ids: ids, country: country)
        return versions.mapValues { AppStoreLookupMatch(version: $0, requiresMacPageVerification: false) }
    }

    func macVersion(id: Int64, country: String) async throws -> String? { nil }
}

actor AppStoreUpdateClient: AppStoreUpdateLookingUp {
    private let injectedSession: URLSession?
    private let defaultSession: URLSession
    private let requestQueue: AppleRequestQueue

    init(session: URLSession? = nil, requestQueue: AppleRequestQueue = .shared) {
        self.injectedSession = session
        self.requestQueue = requestQueue
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 18
        configuration.timeoutIntervalForResource = 30
        configuration.httpAdditionalHeaders = ["User-Agent": updateNetworkUserAgent]
        self.defaultSession = URLSession(configuration: configuration)
    }

    func lookup(ids: [Int64], country: String) async throws -> [Int64: String] {
        let matches = try await lookupMatches(ids: ids, country: country)
        return matches.mapValues(\.version)
    }

    func lookupMatches(ids: [Int64], country: String) async throws -> [Int64: AppStoreLookupMatch] {
        var seen = Set<Int64>()
        var requested: [Int64] = []
        for id in ids where id > 0 {
            if seen.insert(id).inserted {
                requested.append(id)
                if requested.count == 10 { break }
            }
        }
        guard !requested.isEmpty else { return [:] }

        let normalizedCountry = Self.normalizedCountry(country)
        let idList = requested.map(String.init).joined(separator: ",")
        let urlString = "https://itunes.apple.com/lookup?id=\(idList)&entity=macSoftware&country=\(normalizedCountry)&lang=en_us"
        guard let url = URL(string: urlString) else { throw UpdateNetworkError.invalidURL }

        let session = injectedSession ?? defaultSession
        let (data, response) = try await requestQueue.data(from: url, session: session)
        guard let http = response as? HTTPURLResponse else { throw UpdateNetworkError.invalidResponse }
        if http.statusCode == 429 {
            let retryDate = AppleRequestQueue.retryDate(http.value(forHTTPHeaderField: "Retry-After"), now: Date())
            throw AppleRequestError.rateLimited(retryDate)
        }
        guard (200..<300).contains(http.statusCode) else { throw UpdateNetworkError.invalidResponse }
        guard data.count <= 5_000_000 else { throw UpdateNetworkError.invalidResponse }

        let decoded: LookupResponse
        do {
            decoded = try JSONDecoder().decode(LookupResponse.self, from: data)
        } catch {
            return [:]
        }

        let requestedIDs = Set(requested)
        var matches: [Int64: AppStoreLookupMatch] = [:]
        for entry in decoded.results {
            guard let trackID = entry.trackId, requestedIDs.contains(trackID) else { continue }
            var normalizedKind = ""
            if let rawKind = entry.kind {
                let kind = rawKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !kind.isEmpty, kind != "mac-software", kind != "software" { continue }
                normalizedKind = kind
            }
            guard let version = entry.version?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !version.isEmpty else { continue }
            matches[trackID] = AppStoreLookupMatch(version: version,
                                                   requiresMacPageVerification: normalizedKind == "software")
        }
        return matches
    }

    func macVersion(id: Int64, country: String) async throws -> String? {
        guard id > 0 else { return nil }
        let normalizedCountry = Self.normalizedCountry(country)
        var regions: [String] = []
        var seen = Set<String>()
        for region in [normalizedCountry, "cn", "us"] where seen.insert(region).inserted {
            regions.append(region)
        }
        let session = injectedSession ?? defaultSession
        for region in regions {
            try Task.checkCancellation()
            guard let url = URL(string: "https://apps.apple.com/\(region)/app/id\(id)?platform=mac") else { continue }
            do {
                let (data, response) = try await requestQueue.data(from: url, session: session)
                guard let http = response as? HTTPURLResponse else { continue }
                if http.statusCode == 429 {
                    let retryDate = AppleRequestQueue.retryDate(http.value(forHTTPHeaderField: "Retry-After"), now: Date())
                    throw AppleRequestError.rateLimited(retryDate)
                }
                guard (200..<300).contains(http.statusCode),
                      data.count <= AppStoreMacPageParser.maxPageBytes,
                      let html = String(data: data, encoding: .utf8) else { continue }
                if let version = AppStoreMacPageParser.version(fromPageHTML: html, id: id) {
                    return version
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as AppleRequestError {
                throw error
            } catch {
                if Task.isCancelled { throw CancellationError() }
                continue
            }
        }
        return nil
    }

    private static func normalizedCountry(_ country: String) -> String {
        let lowercased = country.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let scalars = lowercased.unicodeScalars
        guard scalars.count == 2, scalars.allSatisfy({ $0.value >= 97 && $0.value <= 122 }) else {
            return "us"
        }
        return lowercased
    }
}

private enum AppStoreMacPageParser {
    static let maxPageBytes = 5_000_000

    private static let scriptExpression: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"<script\b[^>]*\bid\s*=\s*["']serialized-server-data["'][^>]*>([\s\S]*?)</script>"#,
        options: .caseInsensitive)

    /// 解析 Mac 商店页：严格校验 intent.id 与 platform=mac，优先版本历史 shelf 原始版本号，回退最近版本标题末尾 token。
    static func version(fromPageHTML html: String, id: Int64) -> String? {
        guard let root = serializedServerData(from: html),
              let pages = root["data"] as? [[String: Any]],
              let pageData = pages.first(where: { page in
                  guard matchesIntent(page, id: id) else { return false }
                  return (page["data"] as? [String: Any])?["shelfMapping"] is [String: Any]
              })?["data"] as? [String: Any],
              let shelfMapping = pageData["shelfMapping"] as? [String: Any],
              let mostRecentVersion = shelfMapping["mostRecentVersion"] as? [String: Any] else { return nil }

        if let seeAllAction = mostRecentVersion["seeAllAction"] as? [String: Any],
           let pageData = seeAllAction["pageData"] as? [String: Any],
           let shelves = pageData["shelves"] as? [[String: Any]] {
            for shelf in shelves {
                guard let items = shelf["items"] as? [[String: Any]] else { continue }
                for item in items {
                    if let subtitle = item["primarySubtitle"] as? String,
                       let version = versionToken(from: subtitle) {
                        return version
                    }
                }
            }
        }
        if let items = mostRecentVersion["items"] as? [[String: Any]],
           let first = items.first,
           let subtitle = first["primarySubtitle"] as? String,
           let version = versionToken(from: subtitle) {
            return version
        }
        return nil
    }

    private static func serializedServerData(from html: String) -> [String: Any]? {
        guard let expression = scriptExpression,
              let match = expression.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html),
              let data = String(html[range]).data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return root
    }

    private static func matchesIntent(_ page: [String: Any], id: Int64) -> Bool {
        guard let intent = page["intent"] as? [String: Any],
              let platform = (intent["platform"] as? String)?
                  .trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              platform == "mac" else { return false }
        return intentIDString(intent["id"]) == String(id)
    }

    private static func intentIDString(_ value: Any?) -> String? {
        if let string = value as? String {
            return string.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    /// 取末尾版本 token（"3.3" / "版本 3.3" / "Version 3.3"），拒绝不含版本号或非版本字符的文本。
    static func versionToken(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let token = trimmed.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? trimmed
        var index = token.startIndex
        if token.first == "v" || token.first == "V" { index = token.index(after: index) }
        guard index < token.endIndex else { return nil }
        let first = token[index]
        guard first.isASCII, first.isNumber else { return nil }
        let allowed = CharacterSet(charactersIn: "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz.-+_")
        guard token.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return token
    }
}

private struct LookupResponse: Decodable {
    let results: [LookupEntry]
}

private struct LookupEntry: Decodable {
    let trackId: Int64?
    let version: String?
    let kind: String?
}

protocol SparkleFeedFetching: Sendable {
    func fetchFeed(url: URL) async throws -> Data
}

actor SparkleFeedClient: SparkleFeedFetching {
    static let maxFeedBytes = 2_000_000

    private let injectedSession: URLSession?
    private let defaultSession: URLSession

    init(session: URLSession? = nil) {
        self.injectedSession = session
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 25
        configuration.httpAdditionalHeaders = ["User-Agent": updateNetworkUserAgent]
        self.defaultSession = URLSession(configuration: configuration)
    }

    func fetchFeed(url: URL) async throws -> Data {
        guard let safeURL = UpdateURL.web(url: url) else { throw UpdateNetworkError.invalidURL }
        var request = URLRequest(url: safeURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(updateNetworkUserAgent, forHTTPHeaderField: "User-Agent")
        let session = injectedSession ?? defaultSession
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw UpdateNetworkError.invalidResponse
        }
        guard data.count <= Self.maxFeedBytes else { throw UpdateNetworkError.tooLarge }
        return data
    }
}
