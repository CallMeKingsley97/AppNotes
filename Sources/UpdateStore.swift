import Foundation
import Combine

enum HomebrewFailureReason: Equatable, Sendable {
    case timeout
    case invalidToken
    case commandFailed
}

enum HomebrewUpdatePhase: Equatable, Sendable {
    case running
    case succeeded(version: String?)
    case upToDate(installed: String?)
    case needsPermission(command: String)
    case versionUnavailable(command: String)
    case failed(reason: HomebrewFailureReason, detail: String?, command: String)
}

struct AppUpdateState: Equatable, Sendable {
    let path: String
    let source: UpdateSource
    var installedVersion: String?
    var latestVersion: String?
    var updateAvailable: Bool
    var homepage: URL?
    var caskToken: String?
    var checkedAt: Date?
    var homebrewPhase: HomebrewUpdatePhase?

    var kind: UpdateSourceKind { source.kind }

    /// 已知最新版本不低于当前安装版本（或升级已成功/确认无需升级）时，不再允许重复触发 Homebrew 更新。
    var isKnownHomebrewUpToDate: Bool {
        guard kind == .homebrew, !updateAvailable else { return false }
        switch homebrewPhase {
        case .running:
            return false
        case .succeeded, .upToDate:
            return true
        default:
            return checkedAt != nil && latestVersion != nil
        }
    }

    var canStartHomebrewUpdate: Bool {
        kind == .homebrew && homebrewPhase != .running && !isKnownHomebrewUpToDate
    }
}

struct UpdateCacheRecord: Codable, Equatable, Sendable {
    var installedVersion: String?
    var sourceKind: UpdateSourceKind
    var latestVersion: String?
    var updateAvailable: Bool
    var homepageURL: String?
    var sparkleFeedURL: String?
    var caskToken: String?
    /// App Store 记录仅在按 Mac 平台版本校验后写入；旧缓存（无此标记）不复用，避免多平台误报残留。
    var macPlatformVerified: Bool? = nil
    var checkedAt: Date
}

@MainActor
final class UpdateStore: ObservableObject {
    static let shared = UpdateStore(
        directory: nil,
        homebrew: HomebrewClient(),
        lookup: AppStoreUpdateClient(),
        appcastClient: SparkleFeedClient(),
        appsProvider: { AppLibrary.shared.apps },
        requestLibraryRefresh: { AppLibrary.shared.refresh() },
        sparkleMetadataReader: { SparkleMetadata.read(bundlePath: $0) },
        now: Date.init,
        osVersion: { ProcessInfo.processInfo.operatingSystemVersion })

    static let cacheInterval: TimeInterval = 6 * 3600
    static let checkBatchSize = 10
    static let appcastConcurrency = 4

    @Published private(set) var states: [String: AppUpdateState] = [:]
    @Published private(set) var isChecking: Bool = false
    @Published private(set) var activeHomebrewPath: String? = nil
    @Published private(set) var lastCheckedAt: Date? = nil

    private struct CacheFile: Codable {
        var schemaVersion: Int
        var records: [String: UpdateCacheRecord]
    }

    private enum MacVersionLookupOutcome {
        case version(String)
        case unavailable
    }

    private struct RemoteApp {
        let app: AppEntry
        let state: AppUpdateState
    }

    private let directory: URL
    private let cacheURL: URL
    private let saveQueue = DispatchQueue(label: "AppNotes.update-cache")
    private let homebrew: any HomebrewProviding
    private let lookup: any AppStoreUpdateLookingUp
    private let appcastClient: any SparkleFeedFetching
    private let appsProvider: () -> [AppEntry]
    private let requestLibraryRefresh: () -> Void
    private let sparkleMetadataReader: (String) -> SparkleMetadata
    private let now: () -> Date
    private let osVersion: () -> OperatingSystemVersion
    private let installedVersionReader: (String) -> String?

    private var records: [String: UpdateCacheRecord] = [:]
    private var caskMappingsCache: [String: HomebrewCaskMapping]?
    private var debounceTask: Task<Void, Never>?
    private var followUpTask: Task<Void, Never>?
    private var passToken: UUID?
    private var needsAnotherPass = false
    private var pendingForce = false

    init(directory: URL? = nil,
         homebrew: any HomebrewProviding = HomebrewClient(),
         lookup: any AppStoreUpdateLookingUp = AppStoreUpdateClient(),
         appcastClient: any SparkleFeedFetching = SparkleFeedClient(),
         appsProvider: @escaping () -> [AppEntry] = { [] },
         requestLibraryRefresh: @escaping () -> Void = {},
         sparkleMetadataReader: @escaping (String) -> SparkleMetadata = SparkleMetadata.read(bundlePath:),
         now: @escaping () -> Date = Date.init,
         osVersion: @escaping () -> OperatingSystemVersion = { ProcessInfo.processInfo.operatingSystemVersion },
         installedVersionReader: @escaping (String) -> String? = AppBundleMetadata.installedVersion(atPath:)) {
        let base = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AppNotes", isDirectory: true)
        self.directory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.cacheURL = base.appendingPathComponent("update-checks.json")
        self.homebrew = homebrew
        self.lookup = lookup
        self.appcastClient = appcastClient
        self.appsProvider = appsProvider
        self.requestLibraryRefresh = requestLibraryRefresh
        self.sparkleMetadataReader = sparkleMetadataReader
        self.now = now
        self.osVersion = osVersion
        self.installedVersionReader = installedVersionReader
        self.records = Self.loadRecords(from: base.appendingPathComponent("update-checks.json"))
    }

    func state(for app: AppEntry) -> AppUpdateState? {
        states[app.path]
    }

    func ensureLocalState(for app: AppEntry) async {
        let installed = currentInstalledVersion(for: app, recorded: states[app.path]?.installedVersion)
        if let existing = states[app.path], existing.installedVersion == installed { return }
        if caskMappingsCache == nil {
            caskMappingsCache = await homebrew.caskMappings()
        }
        let metadata = await readSparkleMetadata(paths: [app.path])[app.path]
            ?? SparkleMetadata(feedURL: nil, publicKey: nil, hasSparkleFramework: false)
        let mapping = caskMappingsCache?[HomebrewCaskScanner.normalizedPath(app.path)]
        let source = UpdateSourceResolver.resolve(app: app, cask: mapping, sparkle: metadata)
        let state = buildState(app: app,
                               installedVersion: installed,
                               source: source,
                               cached: records[app.path],
                               phase: states[app.path]?.homebrewPhase)
        publish(state)
    }

    func scheduleCheck(delay: TimeInterval = 5) {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, delay)))
            guard !Task.isCancelled, let self else { return }
            await self.refresh(apps: self.appsProvider(), force: false)
        }
    }

    func refresh(apps: [AppEntry], force: Bool = false) async {
        if isChecking {
            needsAnotherPass = true
            pendingForce = pendingForce || force
            return
        }

        isChecking = true
        let token = UUID()
        passToken = token
        needsAnotherPass = false
        pendingForce = false

        let mappings = await homebrew.caskMappings()
        guard isActive(token) else {
            abortRefresh(token)
            return
        }
        caskMappingsCache = mappings

        let metadataByPath = await readSparkleMetadata(paths: apps.map(\.path))
        guard isActive(token) else {
            abortRefresh(token)
            return
        }
        let diskVersions = await readInstalledVersions(paths: apps.map(\.path))
        guard isActive(token) else {
            abortRefresh(token)
            return
        }

        var localEntries: [RemoteApp] = []
        var localStates: [String: AppUpdateState] = [:]
        for app in apps {
            let mapping = mappings[HomebrewCaskScanner.normalizedPath(app.path)]
            let metadata = metadataByPath[app.path]
                ?? SparkleMetadata(feedURL: nil, publicKey: nil, hasSparkleFramework: false)
            let source = UpdateSourceResolver.resolve(app: app, cask: mapping, sparkle: metadata)
            let installed = resolvedInstalledVersion(app: app,
                                                      recorded: states[app.path]?.installedVersion,
                                                      diskVersion: diskVersions[app.path])
            let state = buildState(app: app,
                                   installedVersion: installed,
                                   source: source,
                                   cached: records[app.path],
                                   phase: states[app.path]?.homebrewPhase)
            localEntries.append(RemoteApp(app: app, state: state))
            localStates[app.path] = state
        }
        states = localStates

        var appStoreGroups: [String: [(AppEntry, Int64)]] = [:]
        var homebrewGroups: [String: [AppEntry]] = [:]
        var homebrewOrder: [String] = []
        var sparkleEntries: [(AppEntry, URL)] = []

        for entry in localEntries {
            guard force || !isCacheFresh(entry.state) else { continue }
            switch entry.state.source {
            case .appStore(let id, let country):
                appStoreGroups[country, default: []].append((entry.app, id))
            case .homebrew:
                if let token = entry.state.caskToken ?? entry.state.source.caskToken {
                    if homebrewGroups[token] == nil { homebrewOrder.append(token) }
                    homebrewGroups[token, default: []].append(entry.app)
                }
            case .builtInUpdate(let feedURL):
                if let feedURL {
                    sparkleEntries.append((entry.app, feedURL))
                }
            default:
                break
            }
        }

        // 1) App Store：按 country 分组，每批 ≤ 10，顺序调用。
        // 多平台应用（kind=software）的 lookup 版本可能来自 iOS，仅当高于已安装版本时抓取 Mac 商店页面确认。
        var macVersionCache: [Int64: MacVersionLookupOutcome] = [:]
        var macPageUnavailable = false
        appStoreLoop: for country in appStoreGroups.keys.sorted() {
            let pairs = appStoreGroups[country] ?? []
            var appsByID: [Int64: [AppEntry]] = [:]
            var orderedIDs: [Int64] = []
            for (app, id) in pairs {
                if appsByID[id] == nil { orderedIDs.append(id) }
                appsByID[id, default: []].append(app)
            }
            var offset = 0
            while offset < orderedIDs.count {
                let end = min(offset + Self.checkBatchSize, orderedIDs.count)
                let chunk = Array(orderedIDs[offset..<end])
                offset = end
                guard isActive(token) else {
                    abortRefresh(token)
                    return
                }
                let matches: [Int64: AppStoreLookupMatch]
                do {
                    matches = try await lookup.lookupMatches(ids: chunk, country: country)
                } catch is CancellationError {
                    abortRefresh(token)
                    return
                } catch is AppleRequestError {
                    break appStoreLoop
                } catch {
                    if Task.isCancelled {
                        abortRefresh(token)
                        return
                    }
                    continue
                }
                guard isActive(token) else {
                    abortRefresh(token)
                    return
                }
                for id in chunk {
                    guard let appsForID = appsByID[id],
                          let match = matches[id],
                          let lookupVersion = cleanVersion(match.version) else { continue }
                    var installedByApp: [(app: AppEntry, installed: String?)] = []
                    var hasCandidate = false
                    for app in appsForID {
                        guard isActive(token) else {
                            abortRefresh(token)
                            return
                        }
                        let installed = currentInstalledVersion(for: app,
                                                                recorded: states[app.path]?.installedVersion)
                        installedByApp.append((app: app, installed: installed))
                        if match.requiresMacPageVerification,
                           UpdateVersion.isNewer(lookupVersion, than: installed) {
                            hasCandidate = true
                        }
                    }

                    var macOutcome: MacVersionLookupOutcome?
                    if match.requiresMacPageVerification, hasCandidate {
                        if let cached = macVersionCache[id] {
                            macOutcome = cached
                        } else if macPageUnavailable {
                            macOutcome = .unavailable
                            macVersionCache[id] = .unavailable
                        } else {
                            do {
                                let raw = try await lookup.macVersion(id: id, country: country)
                                guard isActive(token) else {
                                    abortRefresh(token)
                                    return
                                }
                                let version = cleanVersion(raw)
                                macOutcome = version.map(MacVersionLookupOutcome.version) ?? .unavailable
                            } catch is CancellationError {
                                abortRefresh(token)
                                return
                            } catch is AppleRequestError {
                                macPageUnavailable = true
                                macOutcome = .unavailable
                            } catch {
                                if Task.isCancelled {
                                    abortRefresh(token)
                                    return
                                }
                                macOutcome = .unavailable
                            }
                            macVersionCache[id] = macOutcome ?? .unavailable
                        }
                    }

                    let date = now()
                    for (app, installed) in installedByApp {
                        guard isActive(token) else {
                            abortRefresh(token)
                            return
                        }
                        guard var state = states[app.path] else { continue }
                        state.installedVersion = installed
                        if match.requiresMacPageVerification {
                            if UpdateVersion.isNewer(lookupVersion, than: installed),
                               let macOutcome,
                               case .version(let macVersion) = macOutcome {
                                state.latestVersion = macVersion
                                state.updateAvailable = UpdateVersion.isNewer(macVersion, than: installed)
                            } else {
                                state.latestVersion = nil
                                state.updateAvailable = false
                            }
                        } else {
                            state.latestVersion = lookupVersion
                            state.updateAvailable = UpdateVersion.isNewer(lookupVersion, than: installed)
                        }
                        state.checkedAt = date
                        records[app.path] = makeRecord(for: state, app: app, sparkleFeedURL: nil)
                        publish(state)
                    }
                }
            }
        }

        // 2) Homebrew：按 token 分组查询 caskInfo；失败时本轮懒加载一次 outdatedCasks 回退。
        var outdatedCache: [String: HomebrewOutdatedCask]?
        for tokenKey in homebrewOrder {
            guard isActive(token) else {
                abortRefresh(token)
                return
            }
            guard let appsForToken = homebrewGroups[tokenKey], !appsForToken.isEmpty else { continue }
            let info = await homebrew.caskInfo(for: tokenKey)
            guard isActive(token) else {
                abortRefresh(token)
                return
            }
            var latest = info?.version?.trimmingCharacters(in: .whitespacesAndNewlines)
            if latest?.isEmpty == true { latest = nil }
            if latest == nil {
                if outdatedCache == nil {
                    let outdated = await homebrew.outdatedCasks()
                    guard isActive(token) else {
                        abortRefresh(token)
                        return
                    }
                    outdatedCache = outdated
                }
                let fallback = outdatedCache?[tokenKey]?.currentVersion?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                latest = (fallback?.isEmpty == true) ? nil : fallback
            }
            guard let latestVersion = latest, !latestVersion.isEmpty else { continue }
            let date = now()
            for app in appsForToken {
                guard isActive(token) else {
                    abortRefresh(token)
                    return
                }
                guard var state = states[app.path] else { continue }
                let installed = currentInstalledVersion(for: app, recorded: state.installedVersion)
                state.installedVersion = installed
                state.latestVersion = latestVersion
                state.updateAvailable = UpdateVersion.isNewer(latestVersion, than: installed)
                if let homepage = info?.homepage {
                    state.homepage = homepage
                }
                state.caskToken = tokenKey
                state.checkedAt = date
                records[app.path] = makeRecord(for: state, app: app, sparkleFeedURL: nil)
                publish(state)
            }
        }

        // 3) Sparkle：每批并发 ≤ 4，组间检查取消/passToken。
        let fetchClient = appcastClient
        var sparkleOffset = 0
        while sparkleOffset < sparkleEntries.count {
            guard isActive(token) else {
                abortRefresh(token)
                return
            }
            let end = min(sparkleOffset + Self.appcastConcurrency, sparkleEntries.count)
            let batch = Array(sparkleEntries[sparkleOffset..<end])
            sparkleOffset = end

            let fetched: [(AppEntry, URL, Data?)] = await withTaskGroup(of: (AppEntry, URL, Data?).self) { group in
                for (app, feedURL) in batch {
                    group.addTask {
                        do {
                            let data = try await fetchClient.fetchFeed(url: feedURL)
                            return (app, feedURL, data)
                        } catch {
                            return (app, feedURL, nil)
                        }
                    }
                }
                var results: [(AppEntry, URL, Data?)] = []
                for await result in group {
                    results.append(result)
                }
                return results
            }

            guard isActive(token) else {
                abortRefresh(token)
                return
            }
            let currentOS = osVersion()
            for (app, feedURL, data) in fetched {
                guard isActive(token) else {
                    abortRefresh(token)
                    return
                }
                guard let data,
                      let parsed = SparkleAppcastParser.parse(data: data,
                                                               currentOSVersion: currentOS,
                                                               channel: nil) else { continue }
                guard var state = states[app.path] else { continue }
                let latest = parsed.latest?.displayVersion?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let latestVersion = (latest?.isEmpty == false) ? latest : nil
                let homepage = WebsiteResolver.resolve(caskHomepage: nil,
                                                       appcastLink: parsed.channelLink,
                                                       feedURL: feedURL) ?? state.homepage
                let installed = currentInstalledVersion(for: app, recorded: state.installedVersion)
                state.installedVersion = installed
                state.latestVersion = latestVersion
                state.updateAvailable = latestVersion.map {
                    UpdateVersion.isNewer($0, than: installed)
                } ?? false
                state.homepage = homepage
                state.checkedAt = now()
                records[app.path] = makeRecord(for: state, app: app, sparkleFeedURL: feedURL.absoluteString)
                publish(state)
            }
        }

        guard isActive(token) else {
            abortRefresh(token)
            return
        }
        lastCheckedAt = now()
        scheduleSave()
        isChecking = false

        if needsAnotherPass {
            let nextForce = pendingForce
            needsAnotherPass = false
            pendingForce = false
            followUpTask?.cancel()
            followUpTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { return }
                await self.refresh(apps: self.appsProvider(), force: nextForce)
            }
        }
    }

    func startHomebrewUpdate(for app: AppEntry) async {
        guard activeHomebrewPath == nil else { return }
        activeHomebrewPath = app.path
        defer {
            activeHomebrewPath = nil
            scheduleSave()
        }
        if states[app.path] == nil {
            await ensureLocalState(for: app)
        }
        guard let initial = states[app.path] else { return }
        guard case .homebrew(let mapping) = initial.source else { return }

        let token = mapping.token
        let command = "brew upgrade --cask \(token)"

        guard HomebrewCaskScanner.isValidToken(token) else {
            var state = states[app.path] ?? initial
            state.homebrewPhase = .failed(reason: .invalidToken, detail: nil, command: command)
            publish(state)
            return
        }

        var runningState = states[app.path] ?? initial
        runningState.homebrewPhase = .running
        publish(runningState)

        let installed = currentInstalledVersion(for: app, recorded: states[app.path]?.installedVersion) ?? app.version

        let info = await homebrew.caskInfo(for: token)
        var latest = info?.version?.trimmingCharacters(in: .whitespacesAndNewlines)
        if latest?.isEmpty == true { latest = nil }
        if latest == nil {
            let outdated = await homebrew.outdatedCasks()
            let fallback = outdated[token]?.currentVersion?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            latest = (fallback?.isEmpty == true) ? nil : fallback
        }

        guard let latestVersion = latest, !latestVersion.isEmpty else {
            var state = states[app.path] ?? runningState
            state.homebrewPhase = .versionUnavailable(command: command)
            publish(state)
            return
        }

        guard UpdateVersion.isNewer(latestVersion, than: installed) else {
            var state = states[app.path] ?? runningState
            let date = now()
            state.installedVersion = installed
            state.latestVersion = latestVersion
            state.updateAvailable = false
            state.checkedAt = date
            state.homebrewPhase = .upToDate(installed: installed)
            publish(state)
            records[app.path] = makeRecord(for: state, app: app, sparkleFeedURL: nil)
            scheduleSave()
            return
        }

        let result = await homebrew.upgrade(token: token)
        let outcome = HomebrewClient.classifyUpgradeResult(result, token: token)
        var state = states[app.path] ?? runningState
        let date = now()
        switch outcome {
        case .succeeded:
            state.installedVersion = latestVersion
            state.latestVersion = latestVersion
            state.updateAvailable = false
            state.checkedAt = date
            state.homebrewPhase = .succeeded(version: latestVersion)
            publish(state)
            records[app.path] = makeRecord(for: state, app: app, sparkleFeedURL: nil)
            scheduleSave()
            requestLibraryRefresh()
        case .needsPermission(let permissionCommand):
            state.homebrewPhase = .needsPermission(command: permissionCommand)
            publish(state)
        case .timedOut:
            state.homebrewPhase = .failed(reason: .timeout, detail: nil, command: command)
            publish(state)
        case .invalidToken:
            state.homebrewPhase = .failed(reason: .invalidToken, detail: nil, command: command)
            publish(state)
        case .failed(let detail):
            state.homebrewPhase = .failed(reason: .commandFailed, detail: detail, command: command)
            publish(state)
        }
    }

    func clearHomebrewPhase(for path: String) {
        guard var state = states[path], state.homebrewPhase != nil else { return }
        state.homebrewPhase = nil
        publish(state)
    }

    func cancel() {
        debounceTask?.cancel()
        debounceTask = nil
        followUpTask?.cancel()
        followUpTask = nil
        passToken = nil
        needsAnotherPass = false
        pendingForce = false
        isChecking = false
    }

    func flush() {
        let snapshot = records
        let url = cacheURL
        saveQueue.sync {
            Self.writeRecords(snapshot, to: url)
        }
    }

    // MARK: - Cache

    private nonisolated static func loadRecords(from url: URL) -> [String: UpdateCacheRecord] {
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(CacheFile.self, from: data),
              file.schemaVersion == 1 else { return [:] }
        return file.records
    }

    private nonisolated static func writeRecords(_ records: [String: UpdateCacheRecord], to url: URL) {
        let file = CacheFile(schemaVersion: 1, records: records)
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private func scheduleSave() {
        let snapshot = records
        let url = cacheURL
        saveQueue.async {
            Self.writeRecords(snapshot, to: url)
        }
    }

    private func isCacheFresh(_ state: AppUpdateState) -> Bool {
        guard let checkedAt = state.checkedAt else { return false }
        return now().timeIntervalSince(checkedAt) < Self.cacheInterval
    }

    private func makeRecord(for state: AppUpdateState, app: AppEntry, sparkleFeedURL: String?) -> UpdateCacheRecord {
        UpdateCacheRecord(installedVersion: state.installedVersion ?? app.version,
                          sourceKind: state.kind,
                          latestVersion: state.latestVersion,
                          updateAvailable: state.updateAvailable,
                          homepageURL: state.homepage?.absoluteString,
                          sparkleFeedURL: sparkleFeedURL,
                          caskToken: state.caskToken ?? state.source.caskToken,
                          macPlatformVerified: state.kind == .appStore ? true : nil,
                          checkedAt: state.checkedAt ?? now())
    }

    // MARK: - State building

    private func buildState(app: AppEntry,
                            installedVersion: String?,
                            source: UpdateSource,
                            cached: UpdateCacheRecord?,
                            phase: HomebrewUpdatePhase?) -> AppUpdateState {
        let localHomepage: URL?
        if case .builtInUpdate(let feedURL) = source {
            localHomepage = WebsiteResolver.sparkleHomepage(feedURL: feedURL, appcastLink: nil)
        } else {
            localHomepage = nil
        }

        var state = AppUpdateState(path: app.path,
                                   source: source,
                                   installedVersion: installedVersion,
                                   latestVersion: nil,
                                   updateAvailable: false,
                                   homepage: localHomepage,
                                   caskToken: source.caskToken,
                                   checkedAt: nil,
                                   homebrewPhase: phase)

        if let cached, canReuse(cached, for: source) {
            state.latestVersion = cached.latestVersion
            switch source.kind {
            case .website, .manual, .system:
                state.updateAvailable = false
            default:
                state.updateAvailable = UpdateVersion.isNewer(cached.latestVersion, than: installedVersion)
            }
            state.homepage = UpdateURL.web(string: cached.homepageURL) ?? localHomepage
            state.caskToken = cached.caskToken ?? source.caskToken
            state.checkedAt = cached.checkedAt
        }
        return state
    }

    private func canReuse(_ cached: UpdateCacheRecord, for source: UpdateSource) -> Bool {
        guard cached.sourceKind == source.kind else { return false }
        switch source {
        case .appStore:
            return cached.macPlatformVerified == true
        case .homebrew(let mapping):
            return cached.caskToken == mapping.token
        case .builtInUpdate(let feedURL):
            guard let feedURL else { return false }
            return cached.sparkleFeedURL == feedURL.absoluteString
        default:
            return true
        }
    }

    private func publish(_ state: AppUpdateState) {
        var updated = states
        updated[state.path] = state
        states = updated
    }

    private func isActive(_ token: UUID) -> Bool {
        passToken == token && !Task.isCancelled
    }

    private func abortRefresh(_ token: UUID) {
        if passToken == token {
            passToken = nil
            needsAnotherPass = false
            pendingForce = false
            isChecking = false
        }
    }

    private func cleanVersion(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// 取磁盘实际版本与已记录状态中较新的一个，避免升级成功后并发刷新或旧快照把版本回退到旧值。
    private func resolvedInstalledVersion(app: AppEntry, recorded: String?, diskVersion: String?) -> String? {
        var best = cleanVersion(diskVersion) ?? cleanVersion(recorded)
        if let fallback = cleanVersion(app.version), UpdateVersion.isNewer(fallback, than: best) {
            best = fallback
        }
        if let recorded = cleanVersion(recorded), UpdateVersion.isNewer(recorded, than: best) {
            best = recorded
        }
        return best
    }

    private func currentInstalledVersion(for app: AppEntry, recorded: String?) -> String? {
        resolvedInstalledVersion(app: app, recorded: recorded, diskVersion: installedVersionReader(app.path))
    }

    private func readInstalledVersions(paths: [String]) async -> [String: String] {
        let reader = installedVersionReader
        return await Task.detached(priority: .utility) {
            var result: [String: String] = [:]
            for path in paths {
                let raw = reader(path)?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let raw, !raw.isEmpty { result[path] = raw }
            }
            return result
        }.value
    }

    private func readSparkleMetadata(paths: [String]) async -> [String: SparkleMetadata] {
        let reader = sparkleMetadataReader
        return await Task.detached(priority: .utility) {
            var result: [String: SparkleMetadata] = [:]
            for path in paths {
                result[path] = reader(path)
            }
            return result
        }.value
    }
}
