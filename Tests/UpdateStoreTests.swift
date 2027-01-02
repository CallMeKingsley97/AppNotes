import Foundation

private enum StoreStubError: Error {
    case boom
    case missing
}

// MARK: - Stubs

private final class StubHomebrew: HomebrewProviding, @unchecked Sendable {
    struct Snapshot {
        let mappingCalls: Int
        let caskInfoCalls: [String]
        let outdatedCalls: Int
        let upgradeCalls: [String]
    }

    private let lock = NSLock()
    private var mappings: [String: HomebrewCaskMapping] = [:]
    private var infos: [String: HomebrewCaskInfo] = [:]
    private var outdated: [String: HomebrewOutdatedCask] = [:]
    private var upgradeResult = HomebrewExecResult(exitCode: 0, stdout: "", stderr: "", timedOut: false, outputTruncated: false)
    private var upgradeDelay: TimeInterval = 0
    private var mappingCalls = 0
    private var caskInfoCalls: [String] = []
    private var outdatedCalls = 0
    private var upgradeCalls: [String] = []

    func setMappings(_ value: [String: HomebrewCaskMapping]) {
        lock.lock(); mappings = value; lock.unlock()
    }
    func setInfos(_ value: [String: HomebrewCaskInfo]) {
        lock.lock(); infos = value; lock.unlock()
    }
    func setOutdated(_ value: [String: HomebrewOutdatedCask]) {
        lock.lock(); outdated = value; lock.unlock()
    }
    func setUpgradeResult(_ value: HomebrewExecResult) {
        lock.lock(); upgradeResult = value; lock.unlock()
    }
    func setUpgradeDelay(_ value: TimeInterval) {
        lock.lock(); upgradeDelay = value; lock.unlock()
    }
    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        return Snapshot(mappingCalls: mappingCalls, caskInfoCalls: caskInfoCalls,
                        outdatedCalls: outdatedCalls, upgradeCalls: upgradeCalls)
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    func caskMappings() async -> [String: HomebrewCaskMapping] {
        withLock { mappingCalls += 1; return mappings }
    }
    func caskInfo(for token: String) async -> HomebrewCaskInfo? {
        withLock { caskInfoCalls.append(token); return infos[token] }
    }
    func outdatedCasks() async -> [String: HomebrewOutdatedCask] {
        withLock { outdatedCalls += 1; return outdated }
    }
    func upgrade(token: String) async -> HomebrewExecResult {
        let info: (delay: TimeInterval, result: HomebrewExecResult) = withLock {
            upgradeCalls.append(token)
            return (upgradeDelay, upgradeResult)
        }
        if info.delay > 0 { try? await Task.sleep(for: .seconds(info.delay)) }
        return info.result
    }
}

private final class StubLookup: AppStoreUpdateLookingUp, @unchecked Sendable {
    struct Call: Equatable {
        let ids: [Int64]
        let country: String
    }

    struct MacCall: Equatable {
        let id: Int64
        let country: String
    }

    private let lock = NSLock()
    private var matches: [Int64: AppStoreLookupMatch] = [:]
    private var delay: TimeInterval = 0
    private var rateLimitedCalls: Set<Int> = []
    private var failingCalls: Set<Int> = []
    private var calls: [Call] = []
    private var macVersions: [Int64: String] = [:]
    private var macUnavailable: Set<Int64> = []
    private var macFailing: Set<Int64> = []
    private var macRateLimited: Set<Int64> = []
    private var macCalls: [MacCall] = []

    func setVersions(_ value: [Int64: String]) {
        lock.lock()
        matches = value.mapValues { AppStoreLookupMatch(version: $0, requiresMacPageVerification: false) }
        lock.unlock()
    }
    func setLookupMatches(_ value: [Int64: AppStoreLookupMatch]) {
        lock.lock(); matches = value; lock.unlock()
    }
    func setDelay(_ value: TimeInterval) { lock.lock(); delay = value; lock.unlock() }
    func setRateLimitedCalls(_ value: Set<Int>) { lock.lock(); rateLimitedCalls = value; lock.unlock() }
    func setFailingCalls(_ value: Set<Int>) { lock.lock(); failingCalls = value; lock.unlock() }
    func setMacVersions(_ value: [Int64: String]) { lock.lock(); macVersions = value; lock.unlock() }
    func setMacUnavailable(_ value: Set<Int64>) { lock.lock(); macUnavailable = value; lock.unlock() }
    func setMacFailing(_ value: Set<Int64>) { lock.lock(); macFailing = value; lock.unlock() }
    func setMacRateLimited(_ value: Set<Int64>) { lock.lock(); macRateLimited = value; lock.unlock() }
    func snapshotCalls() -> [Call] { lock.lock(); defer { lock.unlock() }; return calls }
    func snapshotMacCalls() -> [MacCall] { lock.lock(); defer { lock.unlock() }; return macCalls }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    func lookup(ids: [Int64], country: String) async throws -> [Int64: String] {
        let result = try await lookupMatches(ids: ids, country: country)
        return result.mapValues(\.version)
    }

    func lookupMatches(ids: [Int64], country: String) async throws -> [Int64: AppStoreLookupMatch] {
        let info: (rateLimited: Bool, failing: Bool, delay: TimeInterval, matches: [Int64: AppStoreLookupMatch]) = withLock {
            calls.append(Call(ids: ids, country: country))
            let callNumber = calls.count
            return (rateLimitedCalls.contains(callNumber), failingCalls.contains(callNumber), delay, matches)
        }
        if info.delay > 0 { try? await Task.sleep(for: .seconds(info.delay)) }
        if info.rateLimited { throw AppleRequestError.rateLimited(Date().addingTimeInterval(60)) }
        if info.failing { throw StoreStubError.boom }
        var result: [Int64: AppStoreLookupMatch] = [:]
        for id in ids {
            if let match = info.matches[id] { result[id] = match }
        }
        return result
    }

    func macVersion(id: Int64, country: String) async throws -> String? {
        let info: (version: String?, unavailable: Bool, failing: Bool, rateLimited: Bool) = withLock {
            macCalls.append(MacCall(id: id, country: country))
            return (macVersions[id], macUnavailable.contains(id), macFailing.contains(id), macRateLimited.contains(id))
        }
        if info.rateLimited { throw AppleRequestError.rateLimited(Date().addingTimeInterval(60)) }
        if info.failing { throw StoreStubError.boom }
        if info.unavailable { return nil }
        return info.version
    }
}

private final class StubAppcast: SparkleFeedFetching, @unchecked Sendable {
    struct Snapshot {
        let calls: [URL]
        let maxActive: Int
        let active: Int
    }

    private let lock = NSLock()
    private var payloads: [String: Data] = [:]
    private var failing: Set<String> = []
    private var delayedKeys: Set<String> = []
    private var delay: TimeInterval = 0
    private var calls: [URL] = []
    private var active = 0
    private var maxActive = 0

    func setPayload(_ data: Data, for url: URL) { lock.lock(); payloads[url.absoluteString] = data; lock.unlock() }
    func setFailing(_ urls: Set<URL>) {
        lock.lock(); failing = Set(urls.map(\.absoluteString)); lock.unlock()
    }
    func setDelay(_ value: TimeInterval) { lock.lock(); delay = value; lock.unlock() }
    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        return Snapshot(calls: calls, maxActive: maxActive, active: active)
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    func fetchFeed(url: URL) async throws -> Data {
        let key = url.absoluteString
        let info: (delay: TimeInterval, shouldFail: Bool, payload: Data?) = withLock {
            calls.append(url)
            active += 1
            maxActive = max(maxActive, active)
            return (delay, failing.contains(key), payloads[key])
        }

        if info.delay > 0 { try? await Task.sleep(for: .seconds(info.delay)) }

        withLock { active -= 1 }
        if info.shouldFail { throw StoreStubError.boom }
        guard let payload = info.payload else { throw StoreStubError.missing }
        return payload
    }
}

// MARK: - Supporting types

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        current = date
    }
    var now: Date {
        lock.lock(); defer { lock.unlock() }
        return current
    }
    func advance(_ interval: TimeInterval) {
        lock.lock(); current = current.addingTimeInterval(interval); lock.unlock()
    }
}

private final class MetadataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: SparkleMetadata] = [:]

    func set(_ metadata: SparkleMetadata, for path: String) {
        lock.lock(); values[path] = metadata; lock.unlock()
    }
    func get(_ path: String) -> SparkleMetadata {
        lock.lock(); defer { lock.unlock() }
        return values[path] ?? SparkleMetadata(feedURL: nil, publicKey: nil, hasSparkleFramework: false)
    }
}

private final class RefreshCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return _count }
    func increment() { lock.lock(); _count += 1; lock.unlock() }
}

private final class AppsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _apps: [AppEntry] = []
    private var _loadCalls = 0
    var apps: [AppEntry] {
        get { lock.lock(); defer { lock.unlock() }; return _apps }
        set { lock.lock(); _apps = newValue; lock.unlock() }
    }
    var loadCalls: Int { lock.lock(); defer { lock.unlock() }; return _loadCalls }
    func load() -> [AppEntry] {
        lock.lock(); defer { lock.unlock() }
        _loadCalls += 1
        return _apps
    }
}

private struct CacheEnvelope: Codable {
    var schemaVersion: Int
    var records: [String: UpdateCacheRecord]
}

private func writeCacheFile(directory: URL, schemaVersion: Int = 1,
                            records: [String: UpdateCacheRecord]) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let data = try JSONEncoder().encode(CacheEnvelope(schemaVersion: schemaVersion, records: records))
    try data.write(to: directory.appendingPathComponent("update-checks.json"), options: .atomic)
}

private func readCacheFile(_ directory: URL) throws -> CacheEnvelope {
    let data = try Data(contentsOf: directory.appendingPathComponent("update-checks.json"))
    return try JSONDecoder().decode(CacheEnvelope.self, from: data)
}

private func cacheRecord(installed: String? = nil, kind: UpdateSourceKind, latest: String?,
                         available: Bool, homepage: String? = nil, feed: String? = nil,
                         token: String? = nil, macPlatformVerified: Bool? = nil,
                         checkedAt: Date) -> UpdateCacheRecord {
    UpdateCacheRecord(installedVersion: installed, sourceKind: kind, latestVersion: latest,
                      updateAvailable: available, homepageURL: homepage, sparkleFeedURL: feed,
                      caskToken: token, macPlatformVerified: macPlatformVerified,
                      checkedAt: checkedAt)
}

private func makeApp(path: String, version: String? = "1.0", appStoreID: Int64? = nil,
                     country: String? = nil, origin: AppOrigin = .installed,
                     bundleID: String? = nil) -> AppEntry {
    AppEntry(path: path, name: (path as NSString).lastPathComponent, bundleID: bundleID,
             version: version, appStoreID: appStoreID, storefrontCountryCode: country, origin: origin)
}

private func makeMapping(token: String, appPath: String) -> HomebrewCaskMapping {
    HomebrewCaskMapping(token: token, installedVersion: "1.0", appPath: appPath,
                        caskroomAppPath: "/tmp/caskroom/\(token)/1.0/\((appPath as NSString).lastPathComponent)")
}

private func makeCaskInfo(token: String, version: String?, homepage: String? = nil) -> HomebrewCaskInfo {
    HomebrewCaskInfo(token: token, version: version, homepage: homepage.flatMap(URL.init(string:)),
                     autoUpdates: false)
}

private func execResult(exit: Int32 = 0, stdout: String = "", stderr: String = "",
                        timedOut: Bool = false) -> HomebrewExecResult {
    HomebrewExecResult(exitCode: exit, stdout: stdout, stderr: stderr, timedOut: timedOut,
                       outputTruncated: false)
}

private func makeTempRoot(_ label: String) -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("appnotes-\(label)-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@MainActor
private final class StoreHarness {
    let directory: URL
    let homebrew: StubHomebrew
    let lookup: StubLookup
    let appcast: StubAppcast
    let clock: TestClock
    let metadata: MetadataBox
    let refreshCounter: RefreshCounter
    let appsBox: AppsBox
    let store: UpdateStore

    init(homebrew: StubHomebrew = StubHomebrew(), lookup: StubLookup = StubLookup(),
         appcast: StubAppcast = StubAppcast(), directory: URL? = nil,
         initialRecords: [String: UpdateCacheRecord]? = nil, clock: TestClock = TestClock(),
         installedVersionReader: @escaping (String) -> String? = { _ in nil }) {
        let dir = directory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("appnotes-update-store-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let initialRecords {
            try? writeCacheFile(directory: dir, records: initialRecords)
        }
        let meta = MetadataBox()
        let counter = RefreshCounter()
        let apps = AppsBox()
        self.directory = dir
        self.homebrew = homebrew
        self.lookup = lookup
        self.appcast = appcast
        self.clock = clock
        self.metadata = meta
        self.refreshCounter = counter
        self.appsBox = apps
        self.store = UpdateStore(
            directory: dir,
            homebrew: homebrew,
            lookup: lookup,
            appcastClient: appcast,
            appsProvider: { apps.load() },
            requestLibraryRefresh: { counter.increment() },
            sparkleMetadataReader: { meta.get($0) },
            now: { clock.now },
            osVersion: { OperatingSystemVersion(majorVersion: 14, minorVersion: 2, patchVersion: 0) },
            installedVersionReader: installedVersionReader)
    }

    func cleanup() {
        store.cancel()
        store.flush()
        try? FileManager.default.removeItem(at: directory)
    }
}

@MainActor
private func waitUntil(_ timeout: TimeInterval = 3.0, _ predicate: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if predicate() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return predicate()
}

private func sparkleFeedXML(channelLink: String? = nil,
                            items: [(short: String?, version: String?, url: String?, minOS: String?)]) -> Data {
    var xml = "<?xml version='1.0' encoding='UTF-8'?>"
    xml += "<rss version='2.0' xmlns:sparkle='http://www.sparkle-project.org/xsd/sparkle-1.0'><channel><title>Feed</title>"
    if let channelLink { xml += "<link>\(channelLink)</link>" }
    for item in items {
        xml += "<item>"
        if let minOS = item.minOS { xml += "<sparkle:minimumSystemVersion>\(minOS)</sparkle:minimumSystemVersion>" }
        if let url = item.url {
            var attributes = "url='\(url)' type='application/octet-stream'"
            if let short = item.short { attributes += " sparkle:shortVersionString='\(short)'" }
            if let version = item.version { attributes += " sparkle:version='\(version)'" }
            xml += "<enclosure \(attributes) />"
        }
        xml += "</item>"
    }
    xml += "</channel></rss>"
    return Data(xml.utf8)
}

// MARK: - Tests

@main
struct UpdateStoreTests {
    @MainActor
    static func main() async throws {
        try await testEnsureLocalState()
        try await testRefreshAppStoreBatchingAndPublishing()
        try await testRefreshLocalFirstAndReentry()
        try await testAppStoreErrorHandling()
        try await testHomebrewRefresh()
        try await testSparkleRefresh()
        try await testCacheReuseAndMerge()
        try await testCacheTTLAndForce()
        try await testCachePersistenceAndInvalidInputs()
        try await testMultiplatformMacVersionVerification()
        try await testMultiplatformPageFailureIsolation()
        try await testMultiplatformSharedIDAndLegacyCacheInvalidation()
        try await testHomebrewUpgradeSuccess()
        try await testFreshInstalledVersionAfterInPlaceUpgrade()
        testHomebrewButtonAvailability()
        try await testHomebrewUpgradeAntiDowngradeBundledVersion()
        try await testHomebrewUpgradeVersionUnavailableAndFallback()
        try await testHomebrewUpgradeInvalidToken()
        try await testHomebrewUpgradeFailureMapping()
        try await testHomebrewUpgradeSingleFlightAndCancel()
        try await testScheduleCheckDebounceAndCancel()
        try await testCancelDuringRefresh()
        print("Passed: UpdateStore local resolution, App Store/Homebrew/Sparkle refresh, multi-platform Mac version verification/failure isolation/legacy cache invalidation, cache TTL/merge/persistence, Homebrew upgrade state machine/single-flight/anti-downgrade, debounce/cancel.")
    }

    @MainActor
    private static func testEnsureLocalState() async throws {
        let h = StoreHarness()
        defer { h.cleanup() }

        let system = makeApp(path: "/System/Applications/Notes.app", version: "1.0", bundleID: "com.apple.Notes")
        let manual = makeApp(path: "/Applications/Manual.app", version: "1.0", appStoreID: 555,
                             country: "CN", origin: .manual)
        let storeApp = makeApp(path: "/Applications/Pages.app", version: "1.0", appStoreID: 409201541, country: "US")
        let brewPath = "/Applications/Brew.app"
        let brew = makeApp(path: "/Applications/../Applications/Brew.app", version: "1.0")
        let mapping = makeMapping(token: "cask-brew", appPath: brewPath)
        h.homebrew.setMappings([brewPath: mapping])
        let sparkleFeed = URL(string: "https://www.iina.io/appcast.xml")!
        let sparkle = makeApp(path: "/Applications/Sparkle.app", version: "1.0")
        h.metadata.set(SparkleMetadata(feedURL: sparkleFeed, publicKey: nil, hasSparkleFramework: false),
                       for: sparkle.path)
        let website = makeApp(path: "/Applications/Web.app", version: "1.0")
        let apps = [system, manual, storeApp, brew, sparkle, website]

        for app in apps {
            await h.store.ensureLocalState(for: app)
        }
        precondition(h.store.states.count == 6)
        precondition(h.store.state(for: system)?.source == .system)
        precondition(h.store.state(for: manual)?.source == .manual(appStoreID: 555, country: "cn"))
        precondition(h.store.state(for: storeApp)?.source == .appStore(appStoreID: 409201541, country: "us"))
        precondition(h.store.state(for: brew)?.source == .homebrew(mapping))
        precondition(h.store.state(for: brew)?.caskToken == "cask-brew")
        precondition(h.store.state(for: sparkle)?.source == .builtInUpdate(feedURL: sparkleFeed))
        precondition(h.store.state(for: sparkle)?.homepage == URL(string: "https://www.iina.io/"))
        precondition(h.store.state(for: website)?.source == .website)
        precondition(h.store.state(for: website)?.homepage == nil)
        for app in apps {
            let state = h.store.state(for: app)
            precondition(state?.installedVersion == app.version)
            precondition(state?.latestVersion == nil)
            precondition(state?.updateAvailable == false)
            precondition(state?.checkedAt == nil)
            precondition(state?.homebrewPhase == nil)
        }

        let snapshot = h.homebrew.snapshot()
        precondition(snapshot.mappingCalls == 1)
        precondition(snapshot.caskInfoCalls.isEmpty && snapshot.outdatedCalls == 0 && snapshot.upgradeCalls.isEmpty)
        precondition(h.lookup.snapshotCalls().isEmpty)
        precondition(h.appcast.snapshot().calls.isEmpty)
        precondition(h.refreshCounter.count == 0)

        // Same installed version short-circuits without re-reading metadata or mappings.
        h.metadata.set(SparkleMetadata(feedURL: sparkleFeed, publicKey: nil, hasSparkleFramework: false),
                       for: website.path)
        await h.store.ensureLocalState(for: website)
        precondition(h.store.state(for: website)?.source == .website)
        precondition(h.homebrew.snapshot().mappingCalls == 1)

        // A changed installed version recomputes the source.
        let updatedWebsite = makeApp(path: website.path, version: "2.0")
        await h.store.ensureLocalState(for: updatedWebsite)
        precondition(h.store.state(for: website)?.source == .builtInUpdate(feedURL: sparkleFeed))
        precondition(h.store.state(for: website)?.installedVersion == "2.0")
        precondition(h.homebrew.snapshot().mappingCalls == 1)
    }

    @MainActor
    private static func testRefreshAppStoreBatchingAndPublishing() async throws {
        let h = StoreHarness()
        defer { h.cleanup() }
        let now = h.clock.now

        let a1 = makeApp(path: "/Applications/A1.app", version: "1.0", appStoreID: 1, country: "us")
        let a1Dup = makeApp(path: "/Applications/A1Dup.app", version: "2.0", appStoreID: 1, country: "us")
        let a1Old = makeApp(path: "/Applications/A1Old.app", version: "3.0", appStoreID: 1, country: "us")
        let a2 = makeApp(path: "/Applications/A2.app", version: "1.9", appStoreID: 2, country: "us")
        let a3 = makeApp(path: "/Applications/A3.app", version: "1.0", appStoreID: 3, country: "us")
        var usApps = [a1, a1Dup, a1Old, a2, a3]
        for id in 4...10 {
            usApps.append(makeApp(path: "/Applications/A\(id).app", version: "1.0", appStoreID: Int64(id), country: "us"))
        }
        let a11 = makeApp(path: "/Applications/A11.app", version: "4.9", appStoreID: 11, country: "us")
        usApps.append(a11)
        let cn = makeApp(path: "/Applications/CN.app", version: "10.0", appStoreID: 100, country: "CN")
        let allApps = usApps + [cn]
        precondition(usApps.count == 13)

        h.lookup.setVersions([1: "2.0", 2: "2.0", 3: "1.0", 11: "5.0", 100: "10.1"])
        await h.store.refresh(apps: allApps, force: false)

        let calls = h.lookup.snapshotCalls()
        precondition(calls.count == 3)
        precondition(calls[0] == .init(ids: [100], country: "cn"))
        precondition(calls[1] == .init(ids: (1...10).map(Int64.init), country: "us"))
        precondition(calls[2] == .init(ids: [11], country: "us"))
        precondition(calls.allSatisfy { $0.ids.count <= UpdateStore.checkBatchSize })

        precondition(h.store.states.count == allApps.count)
        func state(_ app: AppEntry) -> AppUpdateState { h.store.states[app.path]! }
        precondition(state(a1).latestVersion == "2.0" && state(a1).updateAvailable)
        precondition(state(a1).checkedAt == now && state(a1).installedVersion == "1.0" && state(a1).kind == .appStore)
        precondition(state(a1Dup).latestVersion == "2.0" && !state(a1Dup).updateAvailable)
        precondition(state(a1Old).latestVersion == "2.0" && !state(a1Old).updateAvailable)
        precondition(state(a2).latestVersion == "2.0" && state(a2).updateAvailable)
        precondition(state(a3).latestVersion == "1.0" && !state(a3).updateAvailable)
        for id in 4...10 {
            let entry = usApps.first { $0.appStoreID == Int64(id) }!
            precondition(state(entry).latestVersion == nil)
            precondition(state(entry).checkedAt == nil)
            precondition(!state(entry).updateAvailable)
        }
        precondition(state(a11).latestVersion == "5.0" && state(a11).updateAvailable)
        precondition(state(cn).latestVersion == "10.1" && state(cn).updateAvailable)
        precondition(h.store.lastCheckedAt == now)
        precondition(!h.store.isChecking)

        h.store.flush()
        let envelope = try readCacheFile(h.directory)
        precondition(envelope.schemaVersion == 1)
        precondition(envelope.records.count == 7)
        let rec = envelope.records[a1.path]!
        precondition(rec.installedVersion == "1.0")
        precondition(rec.sourceKind == .appStore)
        precondition(rec.latestVersion == "2.0")
        precondition(rec.updateAvailable)
        precondition(rec.homepageURL == nil && rec.sparkleFeedURL == nil && rec.caskToken == nil)
        precondition(rec.macPlatformVerified == true)
        precondition(abs(rec.checkedAt.timeIntervalSince(now)) < 0.001)
        precondition(envelope.records[a1Dup.path]?.updateAvailable == false)
        precondition(envelope.records[usApps[5].path] == nil)
        precondition(envelope.records[cn.path]?.latestVersion == "10.1")
    }

    @MainActor
    private static func testRefreshLocalFirstAndReentry() async throws {
        let clock = TestClock()
        let app = makeApp(path: "/Applications/LocalFirst.app", version: "1.0", appStoreID: 7, country: "us")
        let old = clock.now.addingTimeInterval(-7 * 3600)
        let seed = cacheRecord(installed: "1.0", kind: .appStore, latest: "1.5", available: true,
                               macPlatformVerified: true, checkedAt: old)
        let h = StoreHarness(initialRecords: [app.path: seed], clock: clock)
        defer { h.cleanup() }
        h.lookup.setVersions([7: "1.6"])
        h.lookup.setDelay(0.35)

        let task = Task { await h.store.refresh(apps: [app], force: true) }
        let sawLookup = await waitUntil(2.0) { h.lookup.snapshotCalls().count == 1 }
        precondition(sawLookup)
        precondition(h.store.isChecking)
        precondition(h.store.states[app.path]?.latestVersion == "1.5")
        precondition(h.store.states[app.path]?.checkedAt == old)
        precondition(h.store.states[app.path]?.updateAvailable == true)

        // Re-entrant call while the first pass is in flight must return immediately and request another pass.
        let reentryStart = Date()
        await h.store.refresh(apps: [app], force: true)
        precondition(Date().timeIntervalSince(reentryStart) < 0.2)
        precondition(h.lookup.snapshotCalls().count == 1)
        await task.value

        precondition(h.store.states[app.path]?.latestVersion == "1.6")
        precondition(h.store.states[app.path]?.checkedAt == clock.now)
        precondition(h.store.states[app.path]?.updateAvailable == true)
        precondition(h.store.lastCheckedAt == clock.now)
        precondition(!h.store.isChecking)
        precondition(h.lookup.snapshotCalls().count == 1)

        // Follow-up pass runs ~2s later with pendingForce and pulls apps from appsProvider.
        h.lookup.setDelay(0)
        h.lookup.setVersions([7: "1.7"])
        h.appsBox.apps = [app]
        let followUpRan = await waitUntil(3.5) {
            h.lookup.snapshotCalls().count == 2
                && h.store.states[app.path]?.latestVersion == "1.7"
                && !h.store.isChecking
        }
        precondition(followUpRan, "Follow-up pass did not run")
        precondition(h.appsBox.loadCalls == 1)
        precondition(h.lookup.snapshotCalls().count == 2)
        precondition(h.store.states[app.path]?.latestVersion == "1.7")
    }

    @MainActor
    private static func testAppStoreErrorHandling() async throws {
        // 1) 429 aborts remaining App Store groups while keeping prior state.
        let h = StoreHarness()
        defer { h.cleanup() }
        var usApps: [AppEntry] = []
        for id in 1...11 {
            usApps.append(makeApp(path: "/Applications/US\(id).app", version: "1.0", appStoreID: Int64(id), country: "us"))
        }
        let cnApp = makeApp(path: "/Applications/CN.app", version: "1.0", appStoreID: 100, country: "cn")
        h.lookup.setVersions([100: "2.0", 1: "2.0", 11: "5.0"])
        h.lookup.setRateLimitedCalls([2])
        await h.store.refresh(apps: usApps + [cnApp], force: true)

        var calls = h.lookup.snapshotCalls()
        precondition(calls.count == 2)
        precondition(calls[0] == .init(ids: [100], country: "cn"))
        precondition(calls[1] == .init(ids: (1...10).map(Int64.init), country: "us"))
        precondition(h.store.states[cnApp.path]?.latestVersion == "2.0")
        precondition(h.store.states[usApps[0].path]?.latestVersion == nil)
        precondition(h.store.states[usApps[10].path]?.latestVersion == nil)
        precondition(h.store.lastCheckedAt == h.clock.now)
        precondition(!h.store.isChecking)

        // 2) Generic lookup errors continue to the next chunk; removed apps are dropped from states.
        let h2 = StoreHarness()
        defer { h2.cleanup() }
        var apps2: [AppEntry] = []
        for index in 1...11 {
            apps2.append(makeApp(path: "/Applications/US2-\(index).app", version: "1.0",
                                  appStoreID: Int64(1000 + index), country: "us"))
        }
        h2.lookup.setVersions([1001: "2.0", 1011: "5.0"])
        h2.lookup.setFailingCalls([1])
        await h2.store.refresh(apps: apps2, force: true)

        calls = h2.lookup.snapshotCalls()
        precondition(calls.count == 2)
        precondition(calls[0].ids == (1001...1010).map(Int64.init))
        precondition(calls[1].ids == [1011])
        precondition(h2.store.states[apps2[0].path]?.latestVersion == nil)
        precondition(h2.store.states[apps2[10].path]?.latestVersion == "5.0")
        precondition(h2.store.lastCheckedAt == h2.clock.now)
        precondition(!h2.store.isChecking)

        let keep = apps2[10]
        await h2.store.refresh(apps: [keep], force: true)
        precondition(h2.store.states.count == 1)
        precondition(h2.store.states[keep.path]?.latestVersion == "5.0")
        precondition(h2.store.states[apps2[0].path] == nil)
    }

    @MainActor
    private static func testHomebrewRefresh() async throws {
        let h = StoreHarness()
        defer { h.cleanup() }
        let now = h.clock.now

        let a1 = makeApp(path: "/Applications/A1.app", version: "1.0")
        let a2 = makeApp(path: "/Applications/A2.app", version: "3.0")
        let b = makeApp(path: "/Applications/B.app", version: "1.0")
        let c = makeApp(path: "/Applications/C.app", version: "1.0")
        let d = makeApp(path: "/Applications/D.app", version: "1.0")
        for app in [a1, a2, b, c, d] {
            h.metadata.set(SparkleMetadata(feedURL: nil, publicKey: nil, hasSparkleFramework: false), for: app.path)
        }
        let tokenFor: [AppEntry: String] = [a1: "cask-a", a2: "cask-a", b: "cask-b", c: "cask-c", d: "cask-d"]
        var mappings: [String: HomebrewCaskMapping] = [:]
        for (app, token) in tokenFor {
            mappings[HomebrewCaskScanner.normalizedPath(app.path)] = makeMapping(token: token, appPath: app.path)
        }
        h.homebrew.setMappings(mappings)
        h.homebrew.setInfos([
            "cask-a": makeCaskInfo(token: "cask-a", version: " 2.0 ", homepage: "https://brew.example/a"),
            "cask-c": makeCaskInfo(token: "cask-c", version: "   ", homepage: "https://brew.example/c"),
            "cask-d": makeCaskInfo(token: "cask-d", version: nil),
        ])
        h.homebrew.setOutdated([
            "cask-b": HomebrewOutdatedCask(token: "cask-b", currentVersion: " 3.1 "),
            "cask-c": HomebrewOutdatedCask(token: "cask-c", currentVersion: "4.0"),
            "cask-d": HomebrewOutdatedCask(token: "cask-d", currentVersion: "   "),
        ])

        await h.store.refresh(apps: [a1, a2, b, c, d], force: true)

        let snapshot = h.homebrew.snapshot()
        precondition(snapshot.caskInfoCalls == ["cask-a", "cask-b", "cask-c", "cask-d"])
        precondition(snapshot.outdatedCalls == 1)
        precondition(snapshot.upgradeCalls.isEmpty)
        precondition(snapshot.mappingCalls == 1)

        let sA1 = h.store.states[a1.path]!
        precondition(sA1.kind == .homebrew && sA1.caskToken == "cask-a")
        precondition(sA1.latestVersion == "2.0" && sA1.updateAvailable && sA1.checkedAt == now)
        precondition(sA1.homepage == URL(string: "https://brew.example/a"))
        let sA2 = h.store.states[a2.path]!
        precondition(sA2.latestVersion == "2.0" && !sA2.updateAvailable && sA2.checkedAt == now)
        precondition(sA2.homepage == URL(string: "https://brew.example/a"))
        let sB = h.store.states[b.path]!
        precondition(sB.latestVersion == "3.1" && sB.updateAvailable && sB.checkedAt == now)
        precondition(sB.homepage == nil && sB.caskToken == "cask-b")
        let sC = h.store.states[c.path]!
        precondition(sC.latestVersion == "4.0" && sC.updateAvailable && sC.checkedAt == now)
        precondition(sC.homepage == URL(string: "https://brew.example/c") && sC.caskToken == "cask-c")
        let sD = h.store.states[d.path]!
        precondition(sD.latestVersion == nil && sD.checkedAt == nil && !sD.updateAvailable)
        precondition(sD.homepage == nil && sD.caskToken == "cask-d")
        precondition(!h.store.isChecking)

        h.store.flush()
        let envelope = try readCacheFile(h.directory)
        let rA1 = envelope.records[a1.path]!
        precondition(rA1.sourceKind == .homebrew && rA1.caskToken == "cask-a")
        precondition(rA1.latestVersion == "2.0" && rA1.updateAvailable)
        precondition(rA1.homepageURL == "https://brew.example/a")
        precondition(envelope.records[b.path]?.caskToken == "cask-b")
        precondition(envelope.records[c.path]?.homepageURL == "https://brew.example/c")
        precondition(envelope.records[d.path] == nil)
    }

    @MainActor
    private static func testSparkleRefresh() async throws {
        let clock = TestClock()
        let old = clock.now.addingTimeInterval(-3600)
        let s1 = makeApp(path: "/Applications/S1.app", version: "1.0")
        let s2 = makeApp(path: "/Applications/S2.app", version: "2.0")
        let s3 = makeApp(path: "/Applications/S3.app", version: "1.0")
        let s4 = makeApp(path: "/Applications/S4.app", version: "1.0")
        let s5 = makeApp(path: "/Applications/S5.app", version: "1.0")
        let s6 = makeApp(path: "/Applications/S6.app", version: "1.0")
        let s7 = makeApp(path: "/Applications/S7.app", version: "1.0")

        let feed1 = URL(string: "https://www.iina.io/appcast.xml")!
        let feed2 = URL(string: "https://example.com/appcast.xml")!
        let feed3 = URL(string: "https://raw.githubusercontent.com/foo/bar/appcast.xml")!
        let feed4 = URL(string: "https://bad.example.com/appcast.xml")!
        let feed5 = URL(string: "https://invalid.example.com/appcast.xml")!
        let feed6 = URL(string: "https://semver.example.com/appcast.xml")!

        let seeds: [String: UpdateCacheRecord] = [
            s3.path: cacheRecord(kind: .sparkle, latest: "1.5", available: true, feed: feed3.absoluteString, checkedAt: old),
            s4.path: cacheRecord(kind: .sparkle, latest: "9.0", available: true,
                                 homepage: "https://manual.example.org/app", feed: feed4.absoluteString, checkedAt: old),
            s5.path: cacheRecord(kind: .sparkle, latest: "1.2", available: true, feed: feed5.absoluteString, checkedAt: old),
            s6.path: cacheRecord(kind: .sparkle, latest: "2.5", available: true, feed: feed6.absoluteString, checkedAt: old),
        ]
        let h = StoreHarness(initialRecords: seeds, clock: clock)
        defer { h.cleanup() }

        func setFeed(_ feed: URL, for app: AppEntry, payload: Data? = nil, failing: Bool = false) {
            h.metadata.set(SparkleMetadata(feedURL: feed, publicKey: nil, hasSparkleFramework: false), for: app.path)
            if let payload { h.appcast.setPayload(payload, for: feed) }
            if failing { h.appcast.setFailing([feed]) }
        }
        setFeed(feed1, for: s1, payload: sparkleFeedXML(
            channelLink: "https://www.iina.io/download",
            items: [("2.0", "200", "https://www.iina.io/download/IINA.dmg", "12.0")]))
        setFeed(feed2, for: s2, payload: sparkleFeedXML(
            items: [("2.0", "200", "https://example.com/download.dmg", nil)]))
        setFeed(feed3, for: s3, payload: sparkleFeedXML(items: []))
        setFeed(feed4, for: s4, failing: true)
        setFeed(feed5, for: s5, payload: Data("<not-rss/>".utf8))
        setFeed(feed6, for: s6, payload: sparkleFeedXML(
            items: [("3.0", "300", "https://semver.example.com/download.dmg", "99.0")]))
        h.metadata.set(SparkleMetadata(feedURL: nil, publicKey: "KEY", hasSparkleFramework: false), for: s7.path)
        h.appcast.setDelay(0.15)

        await h.store.refresh(apps: [s1, s2, s3, s4, s5, s6, s7], force: true)

        let snapshot = h.appcast.snapshot()
        precondition(snapshot.calls.count == 6)
        precondition(snapshot.maxActive <= UpdateStore.appcastConcurrency)
        precondition(snapshot.maxActive >= 2)
        precondition(snapshot.active == 0)

        let now = clock.now
        let st1 = h.store.states[s1.path]!
        precondition(st1.kind == .sparkle && st1.latestVersion == "2.0" && st1.updateAvailable)
        precondition(st1.checkedAt == now && st1.homepage == URL(string: "https://www.iina.io/download"))
        let st2 = h.store.states[s2.path]!
        precondition(st2.latestVersion == "2.0" && !st2.updateAvailable && st2.checkedAt == now)
        precondition(st2.homepage == URL(string: "https://example.com/"))

        let st3 = h.store.states[s3.path]!
        precondition(st3.latestVersion == nil && !st3.updateAvailable && st3.checkedAt == now)
        precondition(st3.homepage == nil)

        let st4 = h.store.states[s4.path]!
        precondition(st4.latestVersion == "9.0" && st4.updateAvailable && st4.checkedAt == old)
        precondition(st4.homepage == URL(string: "https://manual.example.org/app"))

        let st5 = h.store.states[s5.path]!
        precondition(st5.latestVersion == "1.2" && st5.updateAvailable && st5.checkedAt == old)
        precondition(st5.homepage == URL(string: "https://invalid.example.com/"))

        let st6 = h.store.states[s6.path]!
        precondition(st6.latestVersion == nil && !st6.updateAvailable && st6.checkedAt == now)
        precondition(st6.homepage == URL(string: "https://semver.example.com/"))

        let st7 = h.store.states[s7.path]!
        precondition(st7.source == .builtInUpdate(feedURL: nil))
        precondition(st7.latestVersion == nil && st7.homepage == nil && st7.checkedAt == nil)
        precondition(h.store.lastCheckedAt == now && !h.store.isChecking)

        h.store.flush()
        let envelope = try readCacheFile(h.directory)
        precondition(Set(envelope.records.keys) == Set([s1, s2, s3, s4, s5, s6].map(\.path)))
        let r1 = envelope.records[s1.path]!
        precondition(r1.sourceKind == .sparkle && r1.sparkleFeedURL == feed1.absoluteString)
        precondition(r1.latestVersion == "2.0" && r1.updateAvailable)
        precondition(r1.homepageURL == "https://www.iina.io/download")
        let r3 = envelope.records[s3.path]!
        precondition(r3.latestVersion == nil && !r3.updateAvailable)
        precondition(abs(envelope.records[s4.path]!.checkedAt.timeIntervalSince(old)) < 0.001)
        let r6 = envelope.records[s6.path]!
        precondition(r6.latestVersion == nil && !r6.updateAvailable)
    }

    @MainActor
    private static func testCacheReuseAndMerge() async throws {
        let clock = TestClock()
        let fresh = clock.now.addingTimeInterval(-3600)
        let shop = makeApp(path: "/Applications/Shop.app", version: "1.0", appStoreID: 1, country: "us")
        let shopNewer = makeApp(path: "/Applications/ShopNewer.app", version: "4.0", appStoreID: 2, country: "us")
        let brewMatch = makeApp(path: "/Applications/BrewMatch.app", version: "1.0")
        let brewMismatch = makeApp(path: "/Applications/BrewMismatch.app", version: "1.0")
        let brewNil = makeApp(path: "/Applications/BrewNil.app", version: "1.0")
        let sparkleMatch = makeApp(path: "/Applications/SparkleMatch.app", version: "1.0")
        let sparkleMismatch = makeApp(path: "/Applications/SparkleMismatch.app", version: "1.0")
        let sparkleNilFeed = makeApp(path: "/Applications/SparkleNil.app", version: "1.0")
        let sparkleCachedHome = makeApp(path: "/Applications/SparkleHome.app", version: "1.0")
        let website = makeApp(path: "/Applications/Web.app", version: "1.0")
        let manual = makeApp(path: "/Applications/Manual.app", version: "1.0", origin: .manual)
        let system = makeApp(path: "/Applications/Sys.app", version: "1.0", bundleID: "com.apple.Sys")
        let kindMismatch = makeApp(path: "/Applications/Kind.app", version: "1.0", appStoreID: 9, country: "us")
        let invalidHome = makeApp(path: "/Applications/InvalidHome.app", version: "1.0", appStoreID: 10, country: "us")

        let feedNew = URL(string: "https://new.example/appcast.xml")!
        let feedOld = URL(string: "https://old.example/appcast.xml")!
        let seeds: [String: UpdateCacheRecord] = [
            shop.path: cacheRecord(installed: "1.0", kind: .appStore, latest: "3.0", available: false,
                                   homepage: "https://shop.example/", macPlatformVerified: true, checkedAt: fresh),
            shopNewer.path: cacheRecord(installed: "1.0", kind: .appStore, latest: "3.0", available: true,
                                        macPlatformVerified: true, checkedAt: fresh),
            brewMatch.path: cacheRecord(installed: "1.0", kind: .homebrew, latest: "2.0", available: true,
                                        token: "cask-match", checkedAt: fresh),
            brewMismatch.path: cacheRecord(installed: "1.0", kind: .homebrew, latest: "2.0", available: true,
                                           token: "cask-match", checkedAt: fresh),
            brewNil.path: cacheRecord(installed: "1.0", kind: .homebrew, latest: "2.0", available: true,
                                      token: nil, checkedAt: fresh),
            sparkleMatch.path: cacheRecord(installed: "1.0", kind: .sparkle, latest: "5.0", available: true,
                                           feed: feedNew.absoluteString, checkedAt: fresh),
            sparkleMismatch.path: cacheRecord(installed: "1.0", kind: .sparkle, latest: "5.0", available: true,
                                              homepage: "https://old.example/", feed: feedOld.absoluteString, checkedAt: fresh),
            sparkleNilFeed.path: cacheRecord(installed: "1.0", kind: .sparkle, latest: "5.0", available: true,
                                             feed: nil, checkedAt: fresh),
            sparkleCachedHome.path: cacheRecord(installed: "1.0", kind: .sparkle, latest: "5.0", available: true,
                                                homepage: "https://cached.example/path", feed: feedNew.absoluteString, checkedAt: fresh),
            website.path: cacheRecord(installed: "1.0", kind: .website, latest: "9.0", available: true,
                                      homepage: "https://site.example/", checkedAt: fresh),
            manual.path: cacheRecord(installed: "1.0", kind: .manual, latest: "9.0", available: true,
                                     homepage: "javascript:alert(1)", checkedAt: fresh),
            system.path: cacheRecord(installed: "1.0", kind: .system, latest: "9.0", available: true,
                                     homepage: "https://apple.example/", checkedAt: fresh),
            kindMismatch.path: cacheRecord(installed: "1.0", kind: .website, latest: "9.0", available: true,
                                           homepage: "https://site.example/", checkedAt: fresh),
            invalidHome.path: cacheRecord(installed: "1.0", kind: .appStore, latest: "2.0", available: true,
                                          homepage: "ftp://bad.example/", macPlatformVerified: true, checkedAt: fresh),
        ]
        let h = StoreHarness(initialRecords: seeds, clock: clock)
        defer { h.cleanup() }

        let mappings = [
            HomebrewCaskScanner.normalizedPath(brewMatch.path): makeMapping(token: "cask-match", appPath: brewMatch.path),
            HomebrewCaskScanner.normalizedPath(brewMismatch.path): makeMapping(token: "cask-other", appPath: brewMismatch.path),
            HomebrewCaskScanner.normalizedPath(brewNil.path): makeMapping(token: "cask-x", appPath: brewNil.path),
        ]
        h.homebrew.setMappings(mappings)
        for app in [sparkleMatch, sparkleMismatch, sparkleCachedHome] {
            h.metadata.set(SparkleMetadata(feedURL: feedNew, publicKey: nil, hasSparkleFramework: false), for: app.path)
        }
        h.metadata.set(SparkleMetadata(feedURL: nil, publicKey: "KEY", hasSparkleFramework: false), for: sparkleNilFeed.path)

        let apps = [shop, shopNewer, brewMatch, brewMismatch, brewNil, sparkleMatch, sparkleMismatch,
                    sparkleNilFeed, sparkleCachedHome, website, manual, system, kindMismatch, invalidHome]
        for app in apps {
            await h.store.ensureLocalState(for: app)
        }

        func state(_ app: AppEntry) -> AppUpdateState { h.store.states[app.path]! }
        precondition(state(shop).latestVersion == "3.0" && state(shop).updateAvailable)
        precondition(state(shop).checkedAt == fresh && state(shop).homepage == URL(string: "https://shop.example/"))
        precondition(state(shopNewer).latestVersion == "3.0" && !state(shopNewer).updateAvailable)
        precondition(state(shopNewer).checkedAt == fresh)
        precondition(state(brewMatch).latestVersion == "2.0" && state(brewMatch).updateAvailable)
        precondition(state(brewMatch).caskToken == "cask-match" && state(brewMatch).checkedAt == fresh)
        precondition(state(brewMismatch).latestVersion == nil && state(brewMismatch).checkedAt == nil)
        precondition(state(brewMismatch).caskToken == "cask-other")
        precondition(state(brewNil).latestVersion == nil && state(brewNil).checkedAt == nil)
        precondition(state(sparkleMatch).latestVersion == "5.0" && state(sparkleMatch).updateAvailable)
        precondition(state(sparkleMatch).homepage == URL(string: "https://new.example/"))
        precondition(state(sparkleMatch).checkedAt == fresh)
        precondition(state(sparkleMismatch).latestVersion == nil && state(sparkleMismatch).checkedAt == nil)
        precondition(state(sparkleMismatch).homepage == URL(string: "https://new.example/"))
        precondition(state(sparkleNilFeed).latestVersion == nil && state(sparkleNilFeed).checkedAt == nil)
        precondition(state(sparkleNilFeed).homepage == nil)
        precondition(state(sparkleCachedHome).latestVersion == "5.0")
        precondition(state(sparkleCachedHome).homepage == URL(string: "https://cached.example/path"))
        precondition(state(website).latestVersion == "9.0" && !state(website).updateAvailable)
        precondition(state(website).homepage == URL(string: "https://site.example/"))
        precondition(state(manual).latestVersion == "9.0" && !state(manual).updateAvailable)
        precondition(state(manual).homepage == nil)
        precondition(state(system).latestVersion == "9.0" && !state(system).updateAvailable)
        precondition(state(system).homepage == URL(string: "https://apple.example/"))
        precondition(state(kindMismatch).latestVersion == nil && state(kindMismatch).checkedAt == nil)
        precondition(state(invalidHome).latestVersion == "2.0" && state(invalidHome).updateAvailable)
        precondition(state(invalidHome).homepage == nil)

        let snapshot = h.homebrew.snapshot()
        precondition(snapshot.mappingCalls == 1)
        precondition(snapshot.caskInfoCalls.isEmpty && snapshot.outdatedCalls == 0 && snapshot.upgradeCalls.isEmpty)
        precondition(h.lookup.snapshotCalls().isEmpty)
        precondition(h.appcast.snapshot().calls.isEmpty)
    }

    @MainActor
    private static func testCacheTTLAndForce() async throws {
        let clock = TestClock()
        let app = makeApp(path: "/Applications/TTL.app", version: "1.0", appStoreID: 1, country: "us")
        let seed = cacheRecord(installed: "1.0", kind: .appStore, latest: "2.0", available: true,
                               macPlatformVerified: true,
                               checkedAt: clock.now.addingTimeInterval(-3600))
        let h = StoreHarness(initialRecords: [app.path: seed], clock: clock)
        defer { h.cleanup() }
        h.lookup.setVersions([1: "2.1"])

        // Age 1h: fresh, no remote call.
        await h.store.refresh(apps: [app], force: false)
        precondition(h.lookup.snapshotCalls().isEmpty)
        precondition(h.store.states[app.path]?.latestVersion == "2.0")

        // Age 5h59m59s: still fresh.
        clock.advance(4 * 3600 + 3599)
        await h.store.refresh(apps: [app], force: false)
        precondition(h.lookup.snapshotCalls().isEmpty)
        precondition(h.store.states[app.path]?.latestVersion == "2.0")

        // Age exactly 6h: expired boundary triggers a remote lookup.
        clock.advance(1)
        await h.store.refresh(apps: [app], force: false)
        var calls = h.lookup.snapshotCalls()
        precondition(calls.count == 1)
        precondition(h.store.states[app.path]?.latestVersion == "2.1")
        precondition(h.store.states[app.path]?.checkedAt == clock.now)
        precondition(h.store.states[app.path]?.updateAvailable == true)

        // Force bypasses fresh cache.
        h.lookup.setVersions([1: "2.2"])
        await h.store.refresh(apps: [app], force: true)
        calls = h.lookup.snapshotCalls()
        precondition(calls.count == 2)
        precondition(h.store.states[app.path]?.latestVersion == "2.2")
        precondition(h.store.states[app.path]?.checkedAt == clock.now)

        h.store.flush()
        let envelope = try readCacheFile(h.directory)
        precondition(envelope.records[app.path]?.latestVersion == "2.2")
    }

    @MainActor
    private static func testCachePersistenceAndInvalidInputs() async throws {
        let clock1 = TestClock()
        let app = makeApp(path: "/Applications/Persist.app", version: "1.0", appStoreID: 5, country: "us")
        let h1 = StoreHarness(clock: clock1)
        h1.lookup.setVersions([5: "2.0"])
        await h1.store.refresh(apps: [app], force: true)
        precondition(h1.store.states[app.path]?.latestVersion == "2.0")
        precondition(h1.store.states[app.path]?.updateAvailable == true)

        // scheduleSave writes the cache asynchronously without an explicit flush.
        let saved = await waitUntil(2.0) {
            guard let envelope = try? readCacheFile(h1.directory) else { return false }
            return envelope.schemaVersion == 1 && envelope.records[app.path]?.latestVersion == "2.0"
        }
        precondition(saved, "scheduleSave did not persist the cache")

        // A fresh store reloads the cache and re-evaluates updateAvailable against the current app version.
        let h2 = StoreHarness(directory: h1.directory, clock: clock1)
        defer {
            h2.cleanup()
            h1.cleanup()
        }
        let newerApp = makeApp(path: app.path, version: "2.5", appStoreID: 5, country: "us")
        await h2.store.ensureLocalState(for: newerApp)
        let reloaded = h2.store.states[app.path]!
        precondition(reloaded.latestVersion == "2.0")
        precondition(reloaded.updateAvailable == false)
        precondition(reloaded.checkedAt == clock1.now)
        precondition(h2.lookup.snapshotCalls().isEmpty)
        precondition(h2.homebrew.snapshot().mappingCalls == 1)
        precondition(h2.homebrew.snapshot().caskInfoCalls.isEmpty)
        precondition(h2.homebrew.snapshot().upgradeCalls.isEmpty)
        precondition(h2.appcast.snapshot().calls.isEmpty)

        // Corrupt JSON is treated as an empty cache.
        let corruptDir = makeTempRoot("corrupt-cache")
        defer { try? FileManager.default.removeItem(at: corruptDir) }
        try Data("not json".utf8).write(to: corruptDir.appendingPathComponent("update-checks.json"))
        let hCorrupt = StoreHarness(directory: corruptDir)
        defer { hCorrupt.cleanup() }
        await hCorrupt.store.ensureLocalState(for: app)
        precondition(hCorrupt.store.states[app.path]?.latestVersion == nil)
        precondition(hCorrupt.store.states[app.path]?.checkedAt == nil)

        // Unknown schemaVersion is ignored.
        let badSchemaDir = makeTempRoot("bad-schema-cache")
        defer { try? FileManager.default.removeItem(at: badSchemaDir) }
        try writeCacheFile(directory: badSchemaDir, schemaVersion: 2, records: [
            app.path: cacheRecord(installed: "1.0", kind: .appStore, latest: "9.0", available: true,
                                  checkedAt: clock1.now),
        ])
        let hBadSchema = StoreHarness(directory: badSchemaDir)
        defer { hBadSchema.cleanup() }
        await hBadSchema.store.ensureLocalState(for: app)
        precondition(hBadSchema.store.states[app.path]?.latestVersion == nil)
        precondition(hBadSchema.store.states[app.path]?.checkedAt == nil)
    }

    @MainActor
    private static func testMultiplatformMacVersionVerification() async throws {
        let h = StoreHarness()
        defer { h.cleanup() }
        let now = h.clock.now

        let draftCode = makeApp(path: "/Applications/DraftCode.app", version: "3.3",
                                appStoreID: 6770432142, country: "us")
        let realUpdate = makeApp(path: "/Applications/RealUpdate.app", version: "3.3",
                                 appStoreID: 2, country: "us")
        let installedNewer = makeApp(path: "/Applications/InstalledNewer.app", version: "3.5",
                                     appStoreID: 3, country: "us")
        let installedEqual = makeApp(path: "/Applications/InstalledEqual.app", version: "3.4",
                                     appStoreID: 4, country: "us")
        let macPageLower = makeApp(path: "/Applications/MacLower.app", version: "3.3",
                                   appStoreID: 5, country: "us")
        let macPageHigher = makeApp(path: "/Applications/MacHigher.app", version: "3.3",
                                    appStoreID: 6, country: "us")
        let pureMac = makeApp(path: "/Applications/Pinland.app", version: "1.40",
                              appStoreID: 7, country: "us")

        h.lookup.setLookupMatches([
            6770432142: AppStoreLookupMatch(version: "3.4", requiresMacPageVerification: true),
            2: AppStoreLookupMatch(version: "3.4", requiresMacPageVerification: true),
            3: AppStoreLookupMatch(version: "3.4", requiresMacPageVerification: true),
            4: AppStoreLookupMatch(version: "3.4", requiresMacPageVerification: true),
            5: AppStoreLookupMatch(version: "3.4", requiresMacPageVerification: true),
            6: AppStoreLookupMatch(version: "3.4", requiresMacPageVerification: true),
            7: AppStoreLookupMatch(version: "1.41", requiresMacPageVerification: false),
        ])
        h.lookup.setMacVersions([
            6770432142: "3.3",
            2: "3.4",
            5: "3.2",
            6: "3.5",
        ])

        let apps = [draftCode, realUpdate, installedNewer, installedEqual, macPageLower, macPageHigher, pureMac]
        await h.store.refresh(apps: apps, force: true)

        func state(_ app: AppEntry) -> AppUpdateState { h.store.states[app.path]! }
        precondition(state(draftCode).latestVersion == "3.3" && !state(draftCode).updateAvailable)
        precondition(state(draftCode).installedVersion == "3.3" && state(draftCode).checkedAt == now)
        precondition(state(realUpdate).latestVersion == "3.4" && state(realUpdate).updateAvailable)
        precondition(state(installedNewer).latestVersion == nil && !state(installedNewer).updateAvailable)
        precondition(state(installedEqual).latestVersion == nil && !state(installedEqual).updateAvailable)
        precondition(state(macPageLower).latestVersion == "3.2" && !state(macPageLower).updateAvailable)
        precondition(state(macPageHigher).latestVersion == "3.5" && state(macPageHigher).updateAvailable)
        precondition(state(pureMac).latestVersion == "1.41" && state(pureMac).updateAvailable)
        precondition(state(pureMac).checkedAt == now)

        let macCalls = h.lookup.snapshotMacCalls()
        precondition(macCalls == [
            .init(id: 6770432142, country: "us"),
            .init(id: 2, country: "us"),
            .init(id: 5, country: "us"),
            .init(id: 6, country: "us"),
        ])
        precondition(!macCalls.contains { $0.id == 3 || $0.id == 4 || $0.id == 7 })
        precondition(h.store.lastCheckedAt == now && !h.store.isChecking)

        h.store.flush()
        let envelope = try readCacheFile(h.directory)
        let draftRecord = envelope.records[draftCode.path]!
        precondition(draftRecord.latestVersion == "3.3" && !draftRecord.updateAvailable)
        precondition(draftRecord.macPlatformVerified == true)
        precondition(envelope.records[installedNewer.path]?.latestVersion == nil)
        precondition(envelope.records[installedNewer.path]?.updateAvailable == false)
        precondition(envelope.records[installedNewer.path]?.macPlatformVerified == true)
        precondition(envelope.records[pureMac.path]?.latestVersion == "1.41")
        precondition(envelope.records[pureMac.path]?.updateAvailable == true)
        precondition(envelope.records[pureMac.path]?.macPlatformVerified == true)
    }

    @MainActor
    private static func testMultiplatformPageFailureIsolation() async throws {
        // Part 1: generic page failures fail closed per ID without blocking other apps or sources.
        let h = StoreHarness()
        defer { h.cleanup() }
        let now = h.clock.now

        let failingPage = makeApp(path: "/Applications/FailingPage.app", version: "1.0", appStoreID: 10, country: "us")
        let goodPage = makeApp(path: "/Applications/GoodPage.app", version: "1.0", appStoreID: 11, country: "us")
        let unavailablePage = makeApp(path: "/Applications/UnavailablePage.app", version: "1.0", appStoreID: 12, country: "us")
        let pureMac = makeApp(path: "/Applications/PureMac.app", version: "1.0", appStoreID: 13, country: "us")
        let brewApp = makeApp(path: "/Applications/BrewPage.app", version: "1.0")
        let sparkleApp = makeApp(path: "/Applications/SparklePage.app", version: "1.0")
        let feedURL = URL(string: "https://sparkle.example/appcast.xml")!
        h.lookup.setLookupMatches([
            10: AppStoreLookupMatch(version: "2.0", requiresMacPageVerification: true),
            11: AppStoreLookupMatch(version: "2.0", requiresMacPageVerification: true),
            12: AppStoreLookupMatch(version: "2.0", requiresMacPageVerification: true),
            13: AppStoreLookupMatch(version: "1.5", requiresMacPageVerification: false),
        ])
        h.lookup.setMacVersions([11: "2.0"])
        h.lookup.setMacFailing([10])
        h.lookup.setMacUnavailable([12])
        h.homebrew.setMappings([
            HomebrewCaskScanner.normalizedPath(brewApp.path): makeMapping(token: "cask-page", appPath: brewApp.path),
        ])
        h.homebrew.setInfos(["cask-page": makeCaskInfo(token: "cask-page", version: "2.0")])
        h.metadata.set(SparkleMetadata(feedURL: feedURL, publicKey: nil, hasSparkleFramework: false), for: sparkleApp.path)
        h.appcast.setPayload(sparkleFeedXML(items: [("2.0", "200", "https://sparkle.example/download.dmg", nil)]), for: feedURL)

        await h.store.refresh(apps: [failingPage, goodPage, unavailablePage, pureMac, brewApp, sparkleApp], force: true)

        func state(_ app: AppEntry) -> AppUpdateState { h.store.states[app.path]! }
        precondition(state(failingPage).latestVersion == nil && !state(failingPage).updateAvailable)
        precondition(state(failingPage).checkedAt == now)
        precondition(state(unavailablePage).latestVersion == nil && !state(unavailablePage).updateAvailable)
        precondition(state(goodPage).latestVersion == "2.0" && state(goodPage).updateAvailable)
        precondition(state(pureMac).latestVersion == "1.5" && state(pureMac).updateAvailable)
        precondition(state(brewApp).latestVersion == "2.0" && state(brewApp).updateAvailable)
        precondition(state(sparkleApp).latestVersion == "2.0" && state(sparkleApp).updateAvailable)
        precondition(h.lookup.snapshotMacCalls().map(\.id) == [10, 11, 12])
        precondition(h.homebrew.snapshot().caskInfoCalls == ["cask-page"])
        precondition(h.appcast.snapshot().calls == [feedURL])
        precondition(h.store.lastCheckedAt == now && !h.store.isChecking)

        h.store.flush()
        let envelope = try readCacheFile(h.directory)
        precondition(envelope.records[failingPage.path]?.latestVersion == nil)
        precondition(envelope.records[failingPage.path]?.updateAvailable == false)
        precondition(envelope.records[failingPage.path]?.macPlatformVerified == true)
        precondition(envelope.records[goodPage.path]?.latestVersion == "2.0")

        // Part 2: rate limiting the Mac page stops further page requests but keeps pure-Mac and other sources working.
        let h2 = StoreHarness()
        defer { h2.cleanup() }
        let limited = makeApp(path: "/Applications/Limited.app", version: "1.0", appStoreID: 20, country: "us")
        let afterLimited = makeApp(path: "/Applications/AfterLimited.app", version: "1.0", appStoreID: 21, country: "us")
        let pureMac2 = makeApp(path: "/Applications/PureMac2.app", version: "1.0", appStoreID: 22, country: "us")
        let brewApp2 = makeApp(path: "/Applications/BrewPage2.app", version: "1.0")
        let sparkleApp2 = makeApp(path: "/Applications/SparklePage2.app", version: "1.0")
        h2.lookup.setLookupMatches([
            20: AppStoreLookupMatch(version: "2.0", requiresMacPageVerification: true),
            21: AppStoreLookupMatch(version: "2.0", requiresMacPageVerification: true),
            22: AppStoreLookupMatch(version: "1.5", requiresMacPageVerification: false),
        ])
        h2.lookup.setMacVersions([20: "2.0", 21: "2.0"])
        h2.lookup.setMacRateLimited([20])
        h2.homebrew.setMappings([
            HomebrewCaskScanner.normalizedPath(brewApp2.path): makeMapping(token: "cask-page2", appPath: brewApp2.path),
        ])
        h2.homebrew.setInfos(["cask-page2": makeCaskInfo(token: "cask-page2", version: "2.0")])
        h2.metadata.set(SparkleMetadata(feedURL: feedURL, publicKey: nil, hasSparkleFramework: false), for: sparkleApp2.path)
        h2.appcast.setPayload(sparkleFeedXML(items: [("2.0", "200", "https://sparkle.example/download.dmg", nil)]), for: feedURL)

        await h2.store.refresh(apps: [limited, afterLimited, pureMac2, brewApp2, sparkleApp2], force: true)

        func state2(_ app: AppEntry) -> AppUpdateState { h2.store.states[app.path]! }
        precondition(state2(limited).latestVersion == nil && !state2(limited).updateAvailable)
        precondition(state2(afterLimited).latestVersion == nil && !state2(afterLimited).updateAvailable)
        precondition(state2(pureMac2).latestVersion == "1.5" && state2(pureMac2).updateAvailable)
        precondition(state2(brewApp2).latestVersion == "2.0" && state2(brewApp2).updateAvailable)
        precondition(state2(sparkleApp2).latestVersion == "2.0" && state2(sparkleApp2).updateAvailable)
        precondition(h2.lookup.snapshotMacCalls().map(\.id) == [20])
        precondition(h2.homebrew.snapshot().caskInfoCalls == ["cask-page2"])
        precondition(h2.appcast.snapshot().calls == [feedURL])
        precondition(h2.store.lastCheckedAt == h2.clock.now && !h2.store.isChecking)
    }

    @MainActor
    private static func testMultiplatformSharedIDAndLegacyCacheInvalidation() async throws {
        // Part 1: one Mac page fetch per App ID per refresh, reused across shared entries and countries.
        let h = StoreHarness()
        defer { h.cleanup() }
        let sharedCN = makeApp(path: "/Applications/SharedCN.app", version: "3.3", appStoreID: 42, country: "cn")
        let sharedUS = makeApp(path: "/Applications/SharedUS.app", version: "3.2", appStoreID: 42, country: "us")
        let sharedOld = makeApp(path: "/Applications/SharedOld.app", version: "4.0", appStoreID: 42, country: "us")
        h.lookup.setLookupMatches([42: AppStoreLookupMatch(version: "3.4", requiresMacPageVerification: true)])
        h.lookup.setMacVersions([42: "3.3"])
        await h.store.refresh(apps: [sharedCN, sharedUS, sharedOld], force: true)
        func state(_ app: AppEntry) -> AppUpdateState { h.store.states[app.path]! }
        precondition(state(sharedCN).latestVersion == "3.3" && !state(sharedCN).updateAvailable)
        precondition(state(sharedUS).latestVersion == "3.3" && state(sharedUS).updateAvailable)
        precondition(state(sharedOld).latestVersion == nil && !state(sharedOld).updateAvailable)
        precondition(h.lookup.snapshotMacCalls() == [.init(id: 42, country: "cn")])
        precondition(h.lookup.snapshotCalls().count == 2)

        // Part 2: legacy App Store cache (no macPlatformVerified marker) is ignored immediately while Homebrew/Sparkle caches survive.
        let clock = TestClock()
        let fresh = clock.now.addingTimeInterval(-3600)
        let draft = makeApp(path: "/Applications/DraftCode.app", version: "3.3", appStoreID: 6770432142, country: "us")
        let brew = makeApp(path: "/Applications/KeepBrew.app", version: "1.0")
        let sparkle = makeApp(path: "/Applications/KeepSparkle.app", version: "1.0")
        let feed = URL(string: "https://legacy.example/appcast.xml")!
        let seeds: [String: UpdateCacheRecord] = [
            draft.path: cacheRecord(installed: "3.3", kind: .appStore, latest: "3.4", available: true, checkedAt: fresh),
            brew.path: cacheRecord(installed: "1.0", kind: .homebrew, latest: "2.0", available: true,
                                   token: "cask-keep", checkedAt: fresh),
            sparkle.path: cacheRecord(installed: "1.0", kind: .sparkle, latest: "5.0", available: true,
                                      feed: feed.absoluteString, checkedAt: fresh),
        ]
        let h2 = StoreHarness(initialRecords: seeds, clock: clock)
        defer { h2.cleanup() }
        h2.homebrew.setMappings([
            HomebrewCaskScanner.normalizedPath(brew.path): makeMapping(token: "cask-keep", appPath: brew.path),
        ])
        h2.metadata.set(SparkleMetadata(feedURL: feed, publicKey: nil, hasSparkleFramework: false), for: sparkle.path)
        h2.lookup.setLookupMatches([6770432142: AppStoreLookupMatch(version: "3.4", requiresMacPageVerification: true)])
        h2.lookup.setMacVersions([6770432142: "3.3"])

        for app in [draft, brew, sparkle] {
            await h2.store.ensureLocalState(for: app)
        }
        func state2(_ app: AppEntry) -> AppUpdateState { h2.store.states[app.path]! }
        precondition(state2(draft).latestVersion == nil && !state2(draft).updateAvailable)
        precondition(state2(draft).checkedAt == nil)
        precondition(state2(brew).latestVersion == "2.0" && state2(brew).updateAvailable)
        precondition(state2(brew).checkedAt == fresh)
        precondition(state2(sparkle).latestVersion == "5.0" && state2(sparkle).updateAvailable)
        precondition(state2(sparkle).checkedAt == fresh)

        await h2.store.refresh(apps: [draft, brew, sparkle], force: false)
        precondition(state2(draft).latestVersion == "3.3" && !state2(draft).updateAvailable)
        precondition(state2(draft).checkedAt == clock.now)
        precondition(state2(brew).latestVersion == "2.0" && state2(brew).updateAvailable)
        precondition(state2(brew).checkedAt == fresh)
        precondition(state2(sparkle).latestVersion == "5.0" && state2(sparkle).updateAvailable)
        precondition(state2(sparkle).checkedAt == fresh)
        precondition(h2.lookup.snapshotCalls() == [.init(ids: [6770432142], country: "us")])
        precondition(h2.lookup.snapshotMacCalls() == [.init(id: 6770432142, country: "us")])
        precondition(h2.homebrew.snapshot().caskInfoCalls.isEmpty)
        precondition(h2.appcast.snapshot().calls.isEmpty)

        h2.store.flush()
        let envelope = try readCacheFile(h2.directory)
        precondition(envelope.schemaVersion == 1)
        precondition(envelope.records.count == 3)
        precondition(envelope.records[draft.path]?.latestVersion == "3.3")
        precondition(envelope.records[draft.path]?.updateAvailable == false)
        precondition(envelope.records[draft.path]?.macPlatformVerified == true)
        precondition(envelope.records[brew.path]?.latestVersion == "2.0")
        precondition(envelope.records[brew.path]?.macPlatformVerified == nil)
        precondition(envelope.records[sparkle.path]?.latestVersion == "5.0")
        precondition(envelope.records[sparkle.path]?.macPlatformVerified == nil)
    }

    @MainActor
    private static func testHomebrewUpgradeSuccess() async throws {
        let clock = TestClock()
        let h = StoreHarness(clock: clock)
        defer { h.cleanup() }
        let app = makeApp(path: "/Applications/OK.app", version: "1.0")
        h.homebrew.setMappings([HomebrewCaskScanner.normalizedPath(app.path): makeMapping(token: "cask-ok", appPath: app.path)])
        h.homebrew.setInfos(["cask-ok": makeCaskInfo(token: "cask-ok", version: "2.0")])
        h.homebrew.setUpgradeResult(execResult(exit: 0, stdout: "installed", stderr: ""))

        await h.store.startHomebrewUpdate(for: app)

        let state = h.store.states[app.path]!
        precondition(state.homebrewPhase == .succeeded(version: "2.0"))
        precondition(state.installedVersion == "2.0")
        precondition(state.latestVersion == "2.0")
        precondition(state.updateAvailable == false)
        precondition(state.checkedAt == clock.now)
        precondition(state.isKnownHomebrewUpToDate)
        precondition(!state.canStartHomebrewUpdate)
        precondition(h.store.activeHomebrewPath == nil)
        precondition(h.store.lastCheckedAt == nil)
        precondition(h.refreshCounter.count == 1)
        let snapshot = h.homebrew.snapshot()
        precondition(snapshot.mappingCalls == 1)
        precondition(snapshot.caskInfoCalls == ["cask-ok"])
        precondition(snapshot.outdatedCalls == 0)
        precondition(snapshot.upgradeCalls == ["cask-ok"])

        h.store.flush()
        let envelope = try readCacheFile(h.directory)
        let record = envelope.records[app.path]!
        precondition(record.sourceKind == .homebrew)
        precondition(record.caskToken == "cask-ok")
        precondition(record.installedVersion == "2.0")
        precondition(record.latestVersion == "2.0")
        precondition(record.updateAvailable == false)
        precondition(abs(record.checkedAt.timeIntervalSince(clock.now)) < 0.001)
    }

    @MainActor
    private static func testFreshInstalledVersionAfterInPlaceUpgrade() async throws {
        let clock = TestClock()
        let root = makeTempRoot("in-place-upgrade")
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("InPlace.app", isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        func writeVersion(_ version: String) throws {
            let plist: [String: Any] = ["CFBundleIdentifier": "com.example.inplace",
                                        "CFBundleShortVersionString": version]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
        }
        try writeVersion("1.0")
        // Prime Foundation's in-process Bundle cache with the pre-upgrade version.
        precondition(Bundle(path: bundle.path)?
            .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == "1.0")
        try writeVersion("2.0")
        precondition(Bundle(path: bundle.path)?
            .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == "1.0",
                     "Expected Foundation Bundle cache to retain the old version")
        precondition(AppBundleMetadata.installedVersion(atPath: bundle.path) == "2.0")

        let staleApp = makeApp(path: bundle.path, version: "1.0")
        let h = StoreHarness(clock: clock,
                             installedVersionReader: AppBundleMetadata.installedVersion(atPath:))
        defer { h.cleanup() }
        let key = HomebrewCaskScanner.normalizedPath(staleApp.path)
        h.homebrew.setMappings([key: makeMapping(token: "cask-inplace", appPath: staleApp.path)])
        h.homebrew.setInfos(["cask-inplace": makeCaskInfo(token: "cask-inplace", version: "2.0")])

        // A refresh fed with a stale AppEntry snapshot still reads the upgraded disk version.
        await h.store.refresh(apps: [staleApp], force: true)
        let refreshed = h.store.states[staleApp.path]!
        precondition(refreshed.installedVersion == "2.0")
        precondition(refreshed.latestVersion == "2.0")
        precondition(!refreshed.updateAvailable)

        // Repeating the refresh must not restore the update badge from the stale snapshot or cache.
        await h.store.refresh(apps: [staleApp], force: true)
        precondition(h.store.states[staleApp.path]?.updateAvailable == false)
        precondition(h.store.states[staleApp.path]?.installedVersion == "2.0")

        // Clicking update after an in-place upgrade must detect up-to-date and skip brew upgrade.
        await h.store.startHomebrewUpdate(for: staleApp)
        let afterClick = h.store.states[staleApp.path]!
        precondition(afterClick.homebrewPhase == .upToDate(installed: "2.0"))
        precondition(afterClick.installedVersion == "2.0")
        precondition(!afterClick.updateAvailable)
        precondition(!afterClick.canStartHomebrewUpdate)
        precondition(h.homebrew.snapshot().upgradeCalls.isEmpty)
    }

    @MainActor
    private static func testHomebrewButtonAvailability() {
        let mapping = makeMapping(token: "cask-button", appPath: "/Applications/Button.app")
        func state(updateAvailable: Bool,
                   latest: String? = "2.0",
                   checkedAt: Date? = Date(),
                   phase: HomebrewUpdatePhase? = nil) -> AppUpdateState {
            AppUpdateState(path: "/Applications/Button.app",
                           source: .homebrew(mapping),
                           installedVersion: "1.0",
                           latestVersion: latest,
                           updateAvailable: updateAvailable,
                           homepage: nil,
                           caskToken: "cask-button",
                           checkedAt: checkedAt,
                           homebrewPhase: phase)
        }
        precondition(state(updateAvailable: true).canStartHomebrewUpdate)
        precondition(state(updateAvailable: false, latest: nil, checkedAt: nil).canStartHomebrewUpdate)
        precondition(state(updateAvailable: true,
                           phase: .failed(reason: .commandFailed, detail: nil,
                                          command: "brew upgrade --cask cask-button"))
            .canStartHomebrewUpdate)
        precondition(!state(updateAvailable: false,
                            phase: .succeeded(version: "2.0")).canStartHomebrewUpdate)
        precondition(!state(updateAvailable: false,
                            phase: .upToDate(installed: "2.0")).canStartHomebrewUpdate)
        precondition(!state(updateAvailable: false, latest: "2.0", checkedAt: Date()).canStartHomebrewUpdate)
        precondition(state(updateAvailable: true,
                           latest: "2.1",
                           phase: .succeeded(version: "2.0")).canStartHomebrewUpdate)
        precondition(!state(updateAvailable: true, phase: .running).canStartHomebrewUpdate)

        let websiteState = AppUpdateState(path: "/Applications/Button.app",
                                          source: .website,
                                          installedVersion: "1.0",
                                          latestVersion: "2.0",
                                          updateAvailable: true,
                                          homepage: nil,
                                          caskToken: nil,
                                          checkedAt: Date(),
                                          homebrewPhase: nil)
        precondition(!websiteState.canStartHomebrewUpdate)
    }

    @MainActor
    private static func testHomebrewUpgradeAntiDowngradeBundledVersion() async throws {
        let clock = TestClock()
        let root = makeTempRoot("bundled-version")
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("Installed.app", isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": "com.example.installed",
                                    "CFBundleShortVersionString": "3.0"]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))

        let app = makeApp(path: bundle.path, version: "1.0")
        let h = StoreHarness(clock: clock,
                             installedVersionReader: AppBundleMetadata.installedVersion(atPath:))
        defer { h.cleanup() }
        let key = HomebrewCaskScanner.normalizedPath(app.path)
        h.homebrew.setMappings([key: makeMapping(token: "cask-current", appPath: app.path)])
        h.homebrew.setInfos(["cask-current": makeCaskInfo(token: "cask-current", version: "3.0")])

        await h.store.startHomebrewUpdate(for: app)

        let state = h.store.states[app.path]!
        precondition(state.homebrewPhase == .upToDate(installed: "3.0"))
        precondition(state.installedVersion == "3.0")
        precondition(state.latestVersion == "3.0")
        precondition(state.updateAvailable == false)
        precondition(state.checkedAt == clock.now)
        precondition(h.store.activeHomebrewPath == nil)
        precondition(h.refreshCounter.count == 0)
        let snapshot = h.homebrew.snapshot()
        precondition(snapshot.caskInfoCalls == ["cask-current"])
        precondition(snapshot.upgradeCalls.isEmpty)

        h.store.flush()
        let record = try readCacheFile(h.directory).records[app.path]!
        precondition(record.installedVersion == "3.0")
        precondition(record.latestVersion == "3.0")
        precondition(record.updateAvailable == false)
    }

    @MainActor
    private static func testHomebrewUpgradeVersionUnavailableAndFallback() async throws {
        let clock = TestClock()
        let old = clock.now.addingTimeInterval(-1000)
        let missing = makeApp(path: "/Applications/Missing.app", version: "1.0")
        let fallback = makeApp(path: "/Applications/Fallback.app", version: "1.0")
        let seed = cacheRecord(installed: "1.0", kind: .homebrew, latest: "2.0", available: true,
                               token: "cask-missing", checkedAt: old)
        let h = StoreHarness(initialRecords: [missing.path: seed], clock: clock)
        defer { h.cleanup() }
        h.homebrew.setMappings([
            HomebrewCaskScanner.normalizedPath(missing.path): makeMapping(token: "cask-missing", appPath: missing.path),
            HomebrewCaskScanner.normalizedPath(fallback.path): makeMapping(token: "cask-fallback", appPath: fallback.path),
        ])
        h.homebrew.setOutdated([
            "cask-fallback": HomebrewOutdatedCask(token: "cask-fallback", currentVersion: "4.0"),
        ])

        await h.store.startHomebrewUpdate(for: missing)

        let missingState = h.store.states[missing.path]!
        precondition(missingState.homebrewPhase == .versionUnavailable(command: "brew upgrade --cask cask-missing"))
        precondition(missingState.latestVersion == "2.0")
        precondition(missingState.updateAvailable == true)
        precondition(missingState.installedVersion == "1.0")
        precondition(missingState.checkedAt == old)
        precondition(h.store.activeHomebrewPath == nil)
        var snapshot = h.homebrew.snapshot()
        precondition(snapshot.caskInfoCalls == ["cask-missing"])
        precondition(snapshot.outdatedCalls == 1)
        precondition(snapshot.upgradeCalls.isEmpty)
        precondition(h.refreshCounter.count == 0)

        await h.store.startHomebrewUpdate(for: fallback)

        let fallbackState = h.store.states[fallback.path]!
        precondition(fallbackState.homebrewPhase == .succeeded(version: "4.0"))
        precondition(fallbackState.installedVersion == "4.0")
        precondition(fallbackState.latestVersion == "4.0")
        precondition(fallbackState.updateAvailable == false)
        precondition(fallbackState.checkedAt == clock.now)
        precondition(h.store.activeHomebrewPath == nil)
        snapshot = h.homebrew.snapshot()
        precondition(snapshot.caskInfoCalls == ["cask-missing", "cask-fallback"])
        precondition(snapshot.outdatedCalls == 2)
        precondition(snapshot.upgradeCalls == ["cask-fallback"])
        precondition(h.refreshCounter.count == 1)
    }

    @MainActor
    private static func testHomebrewUpgradeInvalidToken() async throws {
        let h = StoreHarness()
        defer { h.cleanup() }
        let app = makeApp(path: "/Applications/Bad.app", version: "1.0")
        h.homebrew.setMappings([
            HomebrewCaskScanner.normalizedPath(app.path): makeMapping(token: "bad token!", appPath: app.path),
        ])

        await h.store.startHomebrewUpdate(for: app)

        let state = h.store.states[app.path]!
        precondition(state.homebrewPhase == .failed(reason: .invalidToken, detail: nil,
                                                    command: "brew upgrade --cask bad token!"))
        precondition(state.installedVersion == "1.0")
        precondition(state.latestVersion == nil)
        precondition(h.store.activeHomebrewPath == nil)
        let snapshot = h.homebrew.snapshot()
        precondition(snapshot.mappingCalls == 1)
        precondition(snapshot.caskInfoCalls.isEmpty)
        precondition(snapshot.outdatedCalls == 0)
        precondition(snapshot.upgradeCalls.isEmpty)
        precondition(h.refreshCounter.count == 0)

        h.store.flush()
        let envelope = try readCacheFile(h.directory)
        precondition(envelope.records[app.path] == nil)
    }

    @MainActor
    private static func testHomebrewUpgradeFailureMapping() async throws {
        let clock = TestClock()
        let old = clock.now.addingTimeInterval(-500)
        let perm = makeApp(path: "/Applications/Perm.app", version: "1.0")
        let timeout = makeApp(path: "/Applications/Timeout.app", version: "1.0")
        let failed = makeApp(path: "/Applications/Failed.app", version: "1.0")
        let seeds: [String: UpdateCacheRecord] = [
            perm.path: cacheRecord(installed: "1.0", kind: .homebrew, latest: "2.0", available: true,
                                   token: "cask-perm", checkedAt: old),
            timeout.path: cacheRecord(installed: "1.0", kind: .homebrew, latest: "3.0", available: true,
                                      token: "cask-timeout", checkedAt: old),
            failed.path: cacheRecord(installed: "1.0", kind: .homebrew, latest: "2.0", available: true,
                                     token: "cask-fail", checkedAt: old),
        ]
        let h = StoreHarness(initialRecords: seeds, clock: clock)
        defer { h.cleanup() }
        h.homebrew.setMappings([
            HomebrewCaskScanner.normalizedPath(perm.path): makeMapping(token: "cask-perm", appPath: perm.path),
            HomebrewCaskScanner.normalizedPath(timeout.path): makeMapping(token: "cask-timeout", appPath: timeout.path),
            HomebrewCaskScanner.normalizedPath(failed.path): makeMapping(token: "cask-fail", appPath: failed.path),
        ])
        h.homebrew.setInfos([
            "cask-perm": makeCaskInfo(token: "cask-perm", version: "2.0"),
            "cask-timeout": makeCaskInfo(token: "cask-timeout", version: "3.0"),
            "cask-fail": makeCaskInfo(token: "cask-fail", version: "2.0"),
        ])
        h.homebrew.setOutdated([:])

        h.homebrew.setUpgradeResult(execResult(exit: 1, stderr: "Error: Password required; sudo needed"))
        await h.store.startHomebrewUpdate(for: perm)
        let permState = h.store.states[perm.path]!
        precondition(permState.homebrewPhase == .needsPermission(command: "brew upgrade --cask cask-perm"))
        precondition(permState.latestVersion == "2.0" && permState.updateAvailable && permState.checkedAt == old)
        precondition(h.store.activeHomebrewPath == nil)

        h.homebrew.setUpgradeResult(execResult(exit: 1, stderr: "", timedOut: true))
        await h.store.startHomebrewUpdate(for: timeout)
        let timeoutState = h.store.states[timeout.path]!
        precondition(timeoutState.homebrewPhase == .failed(reason: .timeout, detail: nil,
                                                           command: "brew upgrade --cask cask-timeout"))
        precondition(timeoutState.latestVersion == "3.0" && timeoutState.updateAvailable)
        precondition(timeoutState.checkedAt == old)
        precondition(h.store.activeHomebrewPath == nil)

        h.homebrew.setUpgradeResult(execResult(exit: 1, stderr: "Warning: retrying\nError: boom failed"))
        await h.store.startHomebrewUpdate(for: failed)
        let failedState = h.store.states[failed.path]!
        precondition(failedState.homebrewPhase == .failed(reason: .commandFailed, detail: "Error: boom failed",
                                                          command: "brew upgrade --cask cask-fail"))
        precondition(failedState.latestVersion == "2.0" && failedState.updateAvailable)
        precondition(failedState.checkedAt == old)
        precondition(h.store.activeHomebrewPath == nil)

        let snapshot = h.homebrew.snapshot()
        precondition(snapshot.caskInfoCalls == ["cask-perm", "cask-timeout", "cask-fail"])
        precondition(snapshot.outdatedCalls == 0)
        precondition(snapshot.upgradeCalls == ["cask-perm", "cask-timeout", "cask-fail"])
        precondition(h.refreshCounter.count == 0)
        precondition(h.store.lastCheckedAt == nil)

        // clearHomebrewPhase clears only the phase and leaves unknown/empty paths untouched.
        h.store.clearHomebrewPhase(for: perm.path)
        let cleared = h.store.states[perm.path]!
        precondition(cleared.homebrewPhase == nil)
        precondition(cleared.latestVersion == "2.0" && cleared.updateAvailable && cleared.checkedAt == old)
        let before = h.store.states
        h.store.clearHomebrewPhase(for: "/Applications/Unknown.app")
        h.store.clearHomebrewPhase(for: perm.path)
        precondition(h.store.states == before)

        h.store.flush()
        let record = try readCacheFile(h.directory).records[perm.path]!
        precondition(record.latestVersion == "2.0" && record.updateAvailable)
        precondition(record.caskToken == "cask-perm")
    }

    @MainActor
    private static func testHomebrewUpgradeSingleFlightAndCancel() async throws {
        let h = StoreHarness()
        defer { h.cleanup() }
        let sf1 = makeApp(path: "/Applications/SF1.app", version: "1.0")
        let sf2 = makeApp(path: "/Applications/SF2.app", version: "1.0")
        h.homebrew.setMappings([
            HomebrewCaskScanner.normalizedPath(sf1.path): makeMapping(token: "cask-sf1", appPath: sf1.path),
            HomebrewCaskScanner.normalizedPath(sf2.path): makeMapping(token: "cask-sf2", appPath: sf2.path),
        ])
        h.homebrew.setInfos([
            "cask-sf1": makeCaskInfo(token: "cask-sf1", version: "2.0"),
            "cask-sf2": makeCaskInfo(token: "cask-sf2", version: "2.0"),
        ])
        h.homebrew.setUpgradeDelay(0.3)

        let task1 = Task { await h.store.startHomebrewUpdate(for: sf1) }
        let started = await waitUntil(2.0) { h.homebrew.snapshot().upgradeCalls == ["cask-sf1"] }
        precondition(started)
        precondition(h.store.activeHomebrewPath == sf1.path)
        precondition(h.store.states[sf1.path]?.homebrewPhase == .running)

        // Both a different app and the same app are rejected while one upgrade is active.
        let blockedStart = Date()
        await h.store.startHomebrewUpdate(for: sf2)
        await h.store.startHomebrewUpdate(for: sf1)
        precondition(Date().timeIntervalSince(blockedStart) < 0.2)
        precondition(h.store.activeHomebrewPath == sf1.path)
        precondition(h.store.states[sf1.path]?.homebrewPhase == .running)
        precondition(h.store.states[sf2.path] == nil)
        precondition(h.homebrew.snapshot().upgradeCalls == ["cask-sf1"])
        precondition(!h.homebrew.snapshot().caskInfoCalls.contains("cask-sf2"))

        await task1.value
        precondition(h.store.activeHomebrewPath == nil)
        precondition(h.store.states[sf1.path]?.homebrewPhase == .succeeded(version: "2.0"))
        precondition(h.refreshCounter.count == 1)

        // After the active upgrade completes, the next app can proceed; cancel() does not abort it.
        let task2 = Task { await h.store.startHomebrewUpdate(for: sf2) }
        let started2 = await waitUntil(2.0) { h.homebrew.snapshot().upgradeCalls.contains("cask-sf2") }
        precondition(started2)
        precondition(h.store.activeHomebrewPath == sf2.path)
        precondition(h.store.states[sf2.path]?.homebrewPhase == .running)
        h.store.cancel()
        precondition(h.store.activeHomebrewPath == sf2.path)
        precondition(!h.store.isChecking)
        await task2.value
        precondition(h.store.activeHomebrewPath == nil)
        precondition(h.store.states[sf2.path]?.homebrewPhase == .succeeded(version: "2.0"))
        precondition(h.refreshCounter.count == 2)
        precondition(h.homebrew.snapshot().upgradeCalls == ["cask-sf1", "cask-sf2"])
    }

    @MainActor
    private static func testScheduleCheckDebounceAndCancel() async throws {
        let h = StoreHarness()
        defer { h.cleanup() }
        let app = makeApp(path: "/Applications/Scheduled.app", version: "1.0", appStoreID: 42, country: "us")
        h.appsBox.apps = [app]
        h.lookup.setVersions([42: "2.0"])

        // Second scheduling resets the debounce: only one pass and one appsProvider load occur.
        h.store.scheduleCheck(delay: 0.25)
        try? await Task.sleep(for: .milliseconds(50))
        let secondSchedule = Date()
        h.store.scheduleCheck(delay: 0.25)
        let ran = await waitUntil(1.5) {
            h.lookup.snapshotCalls().count == 1 && h.store.states[app.path]?.latestVersion == "2.0"
                && !h.store.isChecking
        }
        precondition(ran)
        precondition(Date().timeIntervalSince(secondSchedule) >= 0.18)
        precondition(h.appsBox.loadCalls == 1)
        precondition(h.lookup.snapshotCalls().count == 1)
        precondition(h.store.states[app.path]?.latestVersion == "2.0")

        // Subsequent scheduled check is non-forced: fresh cache suppresses a network lookup.
        h.store.scheduleCheck(delay: 0.05)
        let secondRun = await waitUntil(1.0) { h.appsBox.loadCalls == 2 }
        precondition(secondRun)
        try? await Task.sleep(for: .milliseconds(150))
        precondition(h.lookup.snapshotCalls().count == 1)

        // cancel() prevents a pending scheduled check from firing.
        h.store.scheduleCheck(delay: 0.2)
        h.store.cancel()
        try? await Task.sleep(for: .milliseconds(350))
        precondition(h.appsBox.loadCalls == 2)
        precondition(h.lookup.snapshotCalls().count == 1)
    }

    @MainActor
    private static func testCancelDuringRefresh() async throws {
        let h = StoreHarness()
        defer { h.cleanup() }
        let app = makeApp(path: "/Applications/CancelRefresh.app", version: "1.0", appStoreID: 77, country: "us")
        h.lookup.setVersions([77: "3.0"])
        h.lookup.setDelay(0.3)

        let task = Task { await h.store.refresh(apps: [app], force: true) }
        let sawLookup = await waitUntil(2.0) { h.lookup.snapshotCalls().count == 1 }
        precondition(sawLookup)
        precondition(h.store.isChecking)
        h.store.cancel()
        precondition(!h.store.isChecking)
        await task.value

        precondition(!h.store.isChecking)
        precondition(h.store.lastCheckedAt == nil)
        precondition(h.store.states[app.path]?.latestVersion == nil)
        precondition(h.store.states[app.path]?.checkedAt == nil)
        precondition(h.lookup.snapshotCalls().count == 1)
    }
}
