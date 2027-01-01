import Foundation

/// 单条 App Store 描述记录，按 identity + country + language 存储。
struct DescriptionRecord: Codable, Equatable, Sendable {
    let identity: String       // "track:<id>" 或 "bundle:<bundleID>"
    let trackId: Int64?
    let bundleID: String?
    let country: String
    let language: String       // "zh-Hans" / "en"
    let text: String           // 描述原文（trim 后）
    let normalizedText: String // SearchEngine.normalize(text) 预计算
    let fetchedAt: Date
}

/// 当前语言的描述收录覆盖情况。
struct DescriptionCoverage: Equatable, Sendable {
    let covered: Int           // 有当前语言记录（任意国家）的可用应用数
    let total: Int             // 有商店身份的可补齐应用数
}

/// 描述补齐目标。
struct DescriptionTarget: Equatable, Sendable {
    let identity: String
    let appStoreID: Int64?
    let bundleID: String?
    let country: String
    let language: String

    var key: String { DescriptionIndex.key(identity: identity, country: country, language: language) }
}

/// App Store 描述持久化索引，与 24 小时详情缓存解耦。
@MainActor
final class DescriptionIndex: ObservableObject {
    static let shared = DescriptionIndex()
    nonisolated static let staleInterval: TimeInterval = 30 * 86_400

    @Published private(set) var records: [String: DescriptionRecord] = [:]
    @Published private(set) var revision: Int = 0

    private struct Storage: Codable {
        var schemaVersion: Int
        var records: [String: DescriptionRecord]
    }

    private static let schemaVersion = 1

    private let storeURL: URL
    private let now: () -> Date
    private let queue = DispatchQueue(label: "AppNotes.description-index")

    init(directory: URL? = nil, now: @escaping () -> Date = Date.init) {
        let base = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AppNotes", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.storeURL = base.appendingPathComponent("search-descriptions.json")
        self.now = now
        load()
    }

    // MARK: - 纯静态工具

    /// 应用商店身份：有 trackId 用 track，否则使用非空 bundleID。
    nonisolated static func identity(for app: AppEntry) -> String? {
        identity(trackId: app.appStoreID, bundleID: app.bundleID)
    }

    nonisolated static func identity(trackId: Int64?, bundleID: String?) -> String? {
        if let trackId, trackId > 0 { return "track:\(trackId)" }
        let trimmed = (bundleID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : "bundle:\(trimmed)"
    }

    /// 商店地区，规则与 AppDetailsStore.country 保持一致。
    nonisolated static func country(for app: AppEntry, language: String) -> String {
        let region = app.storefrontCountryCode?.lowercased() ?? (language == "zh-Hans" ? "cn" : "us")
        return region.count == 2 && region.allSatisfy({ $0.isLetter }) ? region : "us"
    }

    nonisolated static func languageCode(for language: String) -> String {
        language == "zh-Hans" ? "zh_cn" : "en_us"
    }

    nonisolated static func key(identity: String, country: String, language: String) -> String {
        "\(identity)|\(country)|\(language)"
    }

    /// 是否参与后台描述补齐：有身份，且非系统应用、非 com.apple.*、非自身。
    nonisolated static func isPrefetchEligible(_ app: AppEntry) -> Bool {
        guard identity(for: app) != nil else { return false }
        guard app.origin != .manual else { return true }
        if app.path.hasPrefix("/System/") { return false }
        if let bundleID = app.bundleID {
            if bundleID.hasPrefix("com.apple.") { return false }
            if bundleID == Bundle.main.bundleIdentifier { return false }
        }
        return true
    }

    // MARK: - 查询

    /// 当前语言优先 → 同语言其它地区 → 其它语言（优先同地区），同级取 fetchedAt 最新。
    func description(for app: AppEntry, language: String) -> DescriptionRecord? {
        resolvedDescription(for: app, language: language, byIdentity: nil)
    }

    func document(for app: AppEntry, note: String, language: String,
                  includeDescriptions: Bool) -> SearchDocument {
        guard includeDescriptions else {
            return SearchDocument(app: app, note: note)
        }
        let record = description(for: app, language: language)
        return SearchDocument(app: app, note: note,
                              description: record?.text,
                              normalizedDescription: record?.normalizedText)
    }

    func documents(for apps: [AppEntry], note: (AppEntry) -> String, language: String,
                   includeDescriptions: Bool) -> [SearchDocument] {
        guard includeDescriptions else {
            return apps.map { SearchDocument(app: $0, note: note($0)) }
        }
        var byIdentity: [String: [DescriptionRecord]] = [:]
        for record in records.values {
            byIdentity[record.identity, default: []].append(record)
        }
        return apps.map { app in
            let record = resolvedDescription(for: app, language: language, byIdentity: byIdentity)
            return SearchDocument(app: app, note: note(app),
                                  description: record?.text,
                                  normalizedDescription: record?.normalizedText)
        }
    }

    func coverage(for apps: [AppEntry], language: String) -> DescriptionCoverage {
        var coveredIdentities = Set<String>()
        for record in records.values where record.language == language {
            coveredIdentities.insert(record.identity)
        }
        var total = 0
        var covered = 0
        for app in apps where Self.isPrefetchEligible(app) {
            guard let identity = Self.identity(for: app) else { continue }
            total += 1
            if coveredIdentities.contains(identity) { covered += 1 }
        }
        return DescriptionCoverage(covered: covered, total: total)
    }

    func pendingTargets(for apps: [AppEntry], language: String, now: Date) -> [DescriptionTarget] {
        var seen = Set<String>()
        var targets: [DescriptionTarget] = []
        for app in apps where Self.isPrefetchEligible(app) {
            guard let identity = Self.identity(for: app) else { continue }
            let country = Self.country(for: app, language: language)
            let key = Self.key(identity: identity, country: country, language: language)
            guard seen.insert(key).inserted else { continue }
            if let record = records[key], now.timeIntervalSince(record.fetchedAt) < Self.staleInterval {
                continue
            }
            let trimmedBundle = app.bundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
            let bundleID = (trimmedBundle?.isEmpty ?? true) ? nil : trimmedBundle
            targets.append(DescriptionTarget(identity: identity,
                                             appStoreID: app.appStoreID,
                                             bundleID: bundleID,
                                             country: country,
                                             language: language))
        }
        return targets.sorted { lhs, rhs in
            if lhs.country != rhs.country { return lhs.country < rhs.country }
            if lhs.language != rhs.language { return lhs.language < rhs.language }
            return lhs.identity < rhs.identity
        }
    }

    // MARK: - 写入

    @discardableResult
    func upsert(identity: String, trackId: Int64?, bundleID: String?, country: String,
                language: String, description: String, fetchedAt: Date) -> Bool {
        let trimmedIdentity = identity.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIdentity.isEmpty else { return false }
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let normalized = SearchEngine.normalize(text)
        guard !normalized.isEmpty else { return false }

        let record = DescriptionRecord(identity: trimmedIdentity, trackId: trackId, bundleID: bundleID,
                                       country: country, language: language, text: text,
                                       normalizedText: normalized, fetchedAt: fetchedAt)
        records[Self.key(identity: trimmedIdentity, country: country, language: language)] = record
        revision += 1
        scheduleSave()
        return true
    }

    @discardableResult
    func upsert(app: AppEntry, country: String, language: String, description: String,
                fetchedAt: Date = Date()) -> Bool {
        guard let identity = Self.identity(for: app) else { return false }
        let trackId: Int64? = (app.appStoreID ?? 0) > 0 ? app.appStoreID : nil
        return upsert(identity: identity, trackId: trackId, bundleID: app.bundleID,
                      country: country, language: language, description: description, fetchedAt: fetchedAt)
    }

    @discardableResult
    func upsert(details: AppDetails) -> Bool {
        let listing = details.listing
        guard let identity = Self.identity(trackId: listing.trackId, bundleID: listing.bundleId) else {
            return false
        }
        return upsert(identity: identity, trackId: listing.trackId, bundleID: listing.bundleId,
                      country: details.country, language: details.language,
                      description: listing.description ?? "", fetchedAt: details.fetchedAt)
    }

    /// 退出或关闭前同步落盘。
    func flush() {
        let snapshot = Storage(schemaVersion: Self.schemaVersion, records: records)
        let url = storeURL
        let data = try? JSONEncoder().encode(snapshot)
        queue.sync {
            if let data {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    // MARK: - 私有

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let storage = try? JSONDecoder().decode(Storage.self, from: data),
              storage.schemaVersion == Self.schemaVersion else { return }
        records = storage.records
    }

    private func scheduleSave() {
        let snapshot = Storage(schemaVersion: Self.schemaVersion, records: records)
        let url = storeURL
        queue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    private func resolvedDescription(for app: AppEntry, language: String,
                                     byIdentity: [String: [DescriptionRecord]]?) -> DescriptionRecord? {
        guard let identity = Self.identity(for: app) else { return nil }
        let country = Self.country(for: app, language: language)
        let exactKey = Self.key(identity: identity, country: country, language: language)
        if let exact = records[exactKey] { return exact }

        let candidates: [DescriptionRecord]
        if let byIdentity {
            candidates = byIdentity[identity] ?? []
        } else {
            candidates = records.values.filter { $0.identity == identity }
        }
        guard !candidates.isEmpty else { return nil }

        let sameLanguage = candidates.filter { $0.language == language }
        if !sameLanguage.isEmpty { return latestRecord(sameLanguage) }

        let sameCountry = candidates.filter { $0.country == country }
        return latestRecord(sameCountry.isEmpty ? candidates : sameCountry)
    }

    private func latestRecord(_ candidates: [DescriptionRecord]) -> DescriptionRecord? {
        candidates.max { lhs, rhs in
            if lhs.fetchedAt != rhs.fetchedAt { return lhs.fetchedAt < rhs.fetchedAt }
            let lhsKey = Self.key(identity: lhs.identity, country: lhs.country, language: lhs.language)
            let rhsKey = Self.key(identity: rhs.identity, country: rhs.country, language: rhs.language)
            return lhsKey < rhsKey
        }
    }
}

// MARK: - Lookup client

struct DescriptionLookupHit: Equatable, Sendable {
    let trackId: Int64
    let bundleId: String?
    let kind: String?
    let description: String?
}

enum DescriptionLookupError: Error {
    case invalidResponse
}

protocol DescriptionLookupLoading: Sendable {
    func fetchBatch(ids: [Int64], country: String, language: String) async throws -> [DescriptionLookupHit]
    func fetchBundle(bundleID: String, country: String, language: String) async throws -> DescriptionLookupHit?
}

private struct DescriptionLookupResponse: Decodable {
    let results: [StoreListing]
}

actor AppStoreDescriptionClient: DescriptionLookupLoading {
    private let session: URLSession
    private let queue: AppleRequestQueue

    init(session: URLSession? = nil, queue: AppleRequestQueue = .shared) {
        self.queue = queue
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 18
            configuration.timeoutIntervalForResource = 30
            configuration.httpAdditionalHeaders = [
                "User-Agent": "AppNotes/\(AppVersion.current) (macOS; Search descriptions)"
            ]
            self.session = URLSession(configuration: configuration)
        }
    }

    func fetchBatch(ids: [Int64], country: String, language: String) async throws -> [DescriptionLookupHit] {
        guard !ids.isEmpty else { return [] }
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [
            URLQueryItem(name: "id", value: ids.map(String.init).joined(separator: ",")),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "lang", value: DescriptionIndex.languageCode(for: language))
        ]
        guard let url = components.url else { throw DescriptionLookupError.invalidResponse }
        let data = try await fetchData(from: url)
        let decoded = try decode(data)
        let requested = Set(ids)
        return decoded.results.compactMap { listing in
            guard requested.contains(listing.trackId) else { return nil }
            return DescriptionLookupHit(trackId: listing.trackId, bundleId: listing.bundleId,
                                        kind: listing.kind, description: listing.description)
        }
    }

    func fetchBundle(bundleID: String, country: String, language: String) async throws -> DescriptionLookupHit? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "entity", value: "macSoftware"),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "lang", value: DescriptionIndex.languageCode(for: language))
        ]
        guard let url = components.url else { throw DescriptionLookupError.invalidResponse }
        let data = try await fetchData(from: url)
        let decoded = try decode(data)
        guard let listing = decoded.results.first(where: { listing in
            guard listing.bundleId == bundleID else { return false }
            return listing.kind == "mac-software" || listing.kind == "software"
        }) else { return nil }
        return DescriptionLookupHit(trackId: listing.trackId, bundleId: listing.bundleId,
                                    kind: listing.kind, description: listing.description)
    }

    private func fetchData(from url: URL) async throws -> Data {
        try Task.checkCancellation()
        let (data, response) = try await queue.data(from: url, session: session)
        guard let http = response as? HTTPURLResponse else { throw DescriptionLookupError.invalidResponse }
        if http.statusCode == 429 {
            let retry = AppleRequestQueue.retryDate(http.value(forHTTPHeaderField: "Retry-After"), now: Date())
            throw AppleRequestError.rateLimited(retry)
        }
        guard (200..<300).contains(http.statusCode), data.count <= 5_000_000 else {
            throw DescriptionLookupError.invalidResponse
        }
        return data
    }

    private func decode(_ data: Data) throws -> DescriptionLookupResponse {
        guard let decoded = try? JSONDecoder().decode(DescriptionLookupResponse.self, from: data) else {
            throw DescriptionLookupError.invalidResponse
        }
        return decoded
    }
}

// MARK: - Prefetcher

struct DescriptionPrefetchStatus: Equatable, Sendable {
    var isRunning = false
    var completed = 0
    var total = 0
    var succeeded = 0
    var failed = 0
    var lastErrorKey: String?      // search.index.error.rate / .network / .failed
    var lastFinishedAt: Date?
}

@MainActor
final class DescriptionPrefetcher: ObservableObject {
    static let shared = DescriptionPrefetcher(
        index: .shared, preferences: .shared, client: AppStoreDescriptionClient(),
        appsProvider: { AppLibrary.shared.apps }, now: Date.init)

    @Published private(set) var status = DescriptionPrefetchStatus()

    private let index: DescriptionIndex
    private let preferences: AppPreferences
    private let client: any DescriptionLookupLoading
    private let appsProvider: () -> [AppEntry]
    private let now: () -> Date

    private var failedKeys = Set<String>()
    private var needsAnotherPass = false
    private var delayTask: Task<Void, Never>?
    private var runTask: Task<Void, Never>?
    private var passToken = UUID()

    private static let batchSize = 10

    init(index: DescriptionIndex, preferences: AppPreferences, client: any DescriptionLookupLoading,
         appsProvider: @escaping () -> [AppEntry], now: @escaping () -> Date = Date.init) {
        self.index = index
        self.preferences = preferences
        self.client = client
        self.appsProvider = appsProvider
        self.now = now
    }

    // MARK: - 调度

    /// 防抖延迟触发自动补齐（低优先级）。
    func schedule(delay: TimeInterval = 4) {
        delayTask?.cancel()
        let nanoseconds = UInt64(max(delay, 0) * 1_000_000_000)
        delayTask = Task(priority: .utility) { [weak self] in
            if nanoseconds > 0 {
                do {
                    try await Task.sleep(nanoseconds: nanoseconds)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }
            self?.startAutoPass()
        }
    }

    /// 手动重试：清空失败记录并立即补齐；正在运行时排队再执行一轮。
    func retry() {
        guard preferences.searchDescriptionsEnabled else { return }
        failedKeys.removeAll()
        if status.isRunning {
            needsAnotherPass = true
            return
        }
        delayTask?.cancel()
        delayTask = nil
        let apps = appsProvider()
        let language = preferences.language.resolvedIdentifier()
        let targets = index.pendingTargets(for: apps, language: language, now: now())
            .filter { !failedKeys.contains($0.key) }
        startPass(targets: targets)
    }

    /// false 取消延迟/在途任务并清失败；true 清失败并重新安排。
    func setEnabled(_ enabled: Bool) {
        if !enabled {
            delayTask?.cancel()
            delayTask = nil
            runTask?.cancel()
            runTask = nil
            passToken = UUID()
            failedKeys.removeAll()
            needsAnotherPass = false
            status.isRunning = false
            status.completed = 0
            status.total = 0
            status.lastErrorKey = nil
        } else {
            failedKeys.removeAll()
            schedule()
        }
    }

    func cancel() {
        delayTask?.cancel()
        delayTask = nil
        runTask?.cancel()
        runTask = nil
        passToken = UUID()
        needsAnotherPass = false
        status.isRunning = false
    }

    func resetFailures() {
        failedKeys.removeAll()
    }

    // MARK: - 一轮补齐

    private func startAutoPass() {
        guard preferences.searchDescriptionsEnabled else { return }
        let apps = appsProvider()
        let language = preferences.language.resolvedIdentifier()
        let targets = index.pendingTargets(for: apps, language: language, now: now())
            .filter { !failedKeys.contains($0.key) }
        startPass(targets: targets)
    }

    private func startPass(targets: [DescriptionTarget]) {
        runTask?.cancel()
        runTask = nil
        passToken = UUID()
        let token = passToken
        status = DescriptionPrefetchStatus(isRunning: !targets.isEmpty,
                                           completed: 0, total: targets.count,
                                           succeeded: 0, failed: 0,
                                           lastErrorKey: nil,
                                           lastFinishedAt: status.lastFinishedAt)
        guard !targets.isEmpty else {
            status.lastFinishedAt = now()
            return
        }
        runTask = Task(priority: .utility) { [weak self] in
            await self?.run(targets: targets, token: token)
        }
    }

    private func run(targets: [DescriptionTarget], token: UUID) async {
        let groups = Dictionary(grouping: targets, by: { "\($0.country)|\($0.language)" })
        let groupKeys = groups.keys.sorted()

        for key in groupKeys {
            guard let group = groups[key], let first = group.first else { continue }
            guard token == passToken, !Task.isCancelled else { return }
            let country = first.country
            let language = first.language

            let batchTargets = group.filter { ($0.appStoreID ?? 0) > 0 }
            let bundleTargets = group.filter { ($0.appStoreID ?? 0) <= 0 }

            var stop = false
            var cursor = 0
            while cursor < batchTargets.count && !stop {
                guard token == passToken, !Task.isCancelled else { return }
                let end = min(cursor + Self.batchSize, batchTargets.count)
                let chunk = Array(batchTargets[cursor..<end])
                cursor = end
                let ids = chunk.compactMap { $0.appStoreID }
                do {
                    let hits = try await client.fetchBatch(ids: ids, country: country, language: language)
                    guard token == passToken, !Task.isCancelled else { return }
                    var hitsByID: [Int64: DescriptionLookupHit] = [:]
                    for hit in hits where hitsByID[hit.trackId] == nil {
                        hitsByID[hit.trackId] = hit
                    }
                    var succeededCount = 0
                    var failedCount = 0
                    for target in chunk {
                        let hit = target.appStoreID.flatMap { hitsByID[$0] }
                        if apply(hit, to: target, expectedTrackID: target.appStoreID) {
                            succeededCount += 1
                        } else {
                            failedKeys.insert(target.key)
                            failedCount += 1
                        }
                    }
                    guard token == passToken else { return }
                    status.completed += chunk.count
                    status.succeeded += succeededCount
                    status.failed += failedCount
                } catch {
                    if Task.isCancelled || token != passToken || isCancellation(error) { return }
                    for target in chunk {
                        failedKeys.insert(target.key)
                    }
                    guard token == passToken else { return }
                    status.completed += chunk.count
                    status.failed += chunk.count
                    if recordFailure(error) { stop = true }
                }
            }

            for target in bundleTargets where !stop {
                guard token == passToken, !Task.isCancelled else { return }
                guard let bundleID = target.bundleID else {
                    failedKeys.insert(target.key)
                    guard token == passToken else { return }
                    status.completed += 1
                    status.failed += 1
                    continue
                }
                do {
                    let hit = try await client.fetchBundle(bundleID: bundleID, country: country, language: language)
                    guard token == passToken, !Task.isCancelled else { return }
                    if apply(hit, to: target, expectedTrackID: nil) {
                        guard token == passToken else { return }
                        status.completed += 1
                        status.succeeded += 1
                    } else {
                        failedKeys.insert(target.key)
                        guard token == passToken else { return }
                        status.completed += 1
                        status.failed += 1
                    }
                } catch {
                    if Task.isCancelled || token != passToken || isCancellation(error) { return }
                    failedKeys.insert(target.key)
                    guard token == passToken else { return }
                    status.completed += 1
                    status.failed += 1
                    if recordFailure(error) { stop = true }
                }
            }
            if stop { break }
        }

        guard token == passToken, !Task.isCancelled else { return }
        status.isRunning = false
        status.lastFinishedAt = now()
        if needsAnotherPass {
            needsAnotherPass = false
            schedule(delay: 1)
        }
    }

    /// 校验命中的身份/类型/描述并写入索引；成功返回 true。
    private func apply(_ hit: DescriptionLookupHit?, to target: DescriptionTarget,
                       expectedTrackID: Int64?) -> Bool {
        guard let hit else { return false }
        if let expectedTrackID, hit.trackId != expectedTrackID { return false }
        if let kind = hit.kind, !kind.isEmpty, kind != "mac-software", kind != "software" {
            return false
        }
        if let targetBundle = target.bundleID, let hitBundle = hit.bundleId, hitBundle != targetBundle {
            return false
        }
        let text = (hit.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let trackID: Int64? = (target.appStoreID ?? 0) > 0 ? target.appStoreID : nil
        return index.upsert(identity: target.identity, trackId: trackID, bundleID: target.bundleID,
                            country: target.country, language: target.language,
                            description: text, fetchedAt: now())
    }

    private func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    /// 记录错误映射并返回是否应终止本轮剩余请求。
    private func recordFailure(_ error: Error) -> Bool {
        if case AppleRequestError.rateLimited = error {
            status.lastErrorKey = "search.index.error.rate"
            return true
        }
        if error is URLError {
            status.lastErrorKey = "search.index.error.network"
        } else {
            status.lastErrorKey = "search.index.error.failed"
        }
        return false
    }
}
