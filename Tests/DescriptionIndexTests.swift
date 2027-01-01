import Foundation

// Isolated defaults so tests never read or write the user's real preferences.
private final class TestDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
}

private final class TestClock {
    var now: Date
    init(_ now: Date) { self.now = now }
}

actor MockDescriptionClient: DescriptionLookupLoading {
    struct BatchCall: Equatable {
        let ids: [Int64]
        let country: String
        let language: String
    }
    struct BundleCall: Equatable {
        let bundleID: String
        let country: String
        let language: String
    }

    private(set) var batchCalls: [BatchCall] = []
    private(set) var bundleCalls: [BundleCall] = []

    private var trackHits: [Int64: DescriptionLookupHit] = [:]
    private var trackReplacements: [Int64: DescriptionLookupHit] = [:]
    private var bundleHits: [String: DescriptionLookupHit] = [:]
    private var batchFailures: [Int: Error] = [:]
    private var bundleFailures: [String: Error] = [:]
    private var delay: TimeInterval = 0

    func setHit(_ hit: DescriptionLookupHit, for id: Int64) { trackHits[id] = hit }
    func setReplacement(_ hit: DescriptionLookupHit, for id: Int64) { trackReplacements[id] = hit }
    func setBundleHit(_ hit: DescriptionLookupHit, for bundleID: String) { bundleHits[bundleID] = hit }
    func failBatchCall(_ index: Int, with error: Error) { batchFailures[index] = error }
    func failBundle(_ bundleID: String, with error: Error) { bundleFailures[bundleID] = error }
    func clearFailures() { batchFailures.removeAll(); bundleFailures.removeAll() }
    func setDelay(_ seconds: TimeInterval) { delay = seconds }

    func fetchBatch(ids: [Int64], country: String, language: String) async throws -> [DescriptionLookupHit] {
        batchCalls.append(BatchCall(ids: ids, country: country, language: language))
        let callIndex = batchCalls.count
        if delay > 0 {
            try await Task.sleep(nanoseconds: UInt64(max(delay, 0) * 1_000_000_000))
        }
        if let error = batchFailures[callIndex] { throw error }
        return ids.compactMap { id in
            if let hit = trackHits[id] { return hit }
            return trackReplacements[id]
        }
    }

    func fetchBundle(bundleID: String, country: String, language: String) async throws -> DescriptionLookupHit? {
        bundleCalls.append(BundleCall(bundleID: bundleID, country: country, language: language))
        if delay > 0 {
            try await Task.sleep(nanoseconds: UInt64(max(delay, 0) * 1_000_000_000))
        }
        if let error = bundleFailures[bundleID] { throw error }
        return bundleHits[bundleID]
    }
}

private final class StubDescriptionURLProtocol: URLProtocol, @unchecked Sendable {
    static var handler: ((URLRequest) throws -> (Int, [String: String], Data))!
    static var requestCount = 0

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requestCount += 1
        do {
            let (status, headers, data) = try Self.handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                           httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

@main
struct DescriptionIndexTests {
    private static let baseTime = Date(timeIntervalSince1970: 1_700_000_000)

    @MainActor static func main() async throws {
        testStaticHelpers()
        try testUpsertAndRevision()
        try testPersistenceRoundTripAndCorruption()
        testDescriptionFallbackPriority()
        testCoverageAndPendingTargets()
        try await testPrefetcherBatchesBundlesAndStatus()
        try await testPrefetcherValidationAndFailedKeys()
        try await testPrefetcherRateLimitTerminatesRound()
        try await testPrefetcherErrorMappingAndRetry()
        try await testPrefetcherCancellationAndEnableSwitch()
        try await testAppStoreDescriptionClient()
        print("Passed: DescriptionIndex identity/country/eligibility, upsert validation/revision, persistence round-trip and corruption recovery, description fallback, coverage/pendingTargets staleness, prefetcher batching/bundles/failures/rate-limit/errors/cancellation/enable-switch, and lookup client contracts.")
    }

    // MARK: - Helpers

    private static func app(_ name: String, path: String? = nil, bundleID: String? = nil,
                            appStoreID: Int64? = nil, country: String? = "us",
                            origin: AppOrigin = .installed) -> AppEntry {
        AppEntry(path: path ?? "/Applications/\(name).app", name: name, bundleID: bundleID,
                 version: "1.0", appStoreID: appStoreID, storefrontCountryCode: country, origin: origin)
    }

    private static func tempDirectory(_ label: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppNotesDescriptionIndexTests-\(label)-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func cleanup(_ directory: URL) {
        try? FileManager.default.removeItem(at: directory)
    }

    @MainActor
    private static func makePreferences(language: AppLanguage = .english, enabled: Bool = true) -> AppPreferences {
        let defaults = TestDefaults(suiteName: "AppNotes.DescriptionIndexTests.\(UUID().uuidString)")!
        let preferences = AppPreferences(defaults: defaults)
        preferences.language = language
        preferences.searchDescriptionsEnabled = enabled
        return preferences
    }

    private static func hit(_ id: Int64, bundle: String? = nil, kind: String? = "mac-software",
                            description: String?) -> DescriptionLookupHit {
        DescriptionLookupHit(trackId: id, bundleId: bundle ?? "com.example.\(id)", kind: kind, description: description)
    }

    @MainActor
    private static func waitForPass(_ prefetcher: DescriptionPrefetcher, clock: TestClock,
                                    timeout: TimeInterval = 5) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !prefetcher.status.isRunning && prefetcher.status.lastFinishedAt == clock.now {
                return
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        preconditionFailure("Prefetcher pass did not finish within \(timeout)s (status=\(prefetcher.status))")
    }

    // MARK: - Static helpers

    private static func testStaticHelpers() {
        let tracked = app("Tracked", bundleID: "com.example.tracked", appStoreID: 123, country: "us")
        precondition(DescriptionIndex.identity(for: tracked) == "track:123")
        precondition(DescriptionIndex.identity(trackId: 123, bundleID: "com.example.other") == "track:123")
        precondition(DescriptionIndex.identity(trackId: 0, bundleID: "com.example.tracked") == "bundle:com.example.tracked")
        precondition(DescriptionIndex.identity(trackId: -1, bundleID: nil) == nil)
        precondition(DescriptionIndex.identity(trackId: nil, bundleID: "  com.example.bundle \n") == "bundle:com.example.bundle")
        precondition(DescriptionIndex.identity(trackId: nil, bundleID: "   ") == nil)
        precondition(DescriptionIndex.identity(trackId: nil, bundleID: nil) == nil)
        let bundleOnly = app("BundleOnly", bundleID: "com.example.bundle", appStoreID: nil)
        precondition(DescriptionIndex.identity(for: bundleOnly) == "bundle:com.example.bundle")
        precondition(DescriptionIndex.identity(for: app("NoIdentity", bundleID: nil, appStoreID: nil)) == nil)

        let cnApp = app("CN", bundleID: "com.example.cn", country: "CN")
        precondition(DescriptionIndex.country(for: cnApp, language: "en") == "cn")
        let jpApp = app("JP", bundleID: "com.example.jp", country: "jp")
        precondition(DescriptionIndex.country(for: jpApp, language: "zh-Hans") == "jp")
        let noCountry = app("NoCountry", bundleID: "com.example.nc", country: nil)
        precondition(DescriptionIndex.country(for: noCountry, language: "zh-Hans") == "cn")
        precondition(DescriptionIndex.country(for: noCountry, language: "en") == "us")
        let invalidCountry = app("Invalid", bundleID: "com.example.invalid", country: "USA")
        precondition(DescriptionIndex.country(for: invalidCountry, language: "en") == "us")
        let emptyCountry = app("Empty", bundleID: "com.example.empty", country: "")
        precondition(DescriptionIndex.country(for: emptyCountry, language: "zh-Hans") == "us")

        precondition(DescriptionIndex.languageCode(for: "zh-Hans") == "zh_cn")
        precondition(DescriptionIndex.languageCode(for: "en") == "en_us")
        precondition(DescriptionIndex.languageCode(for: "fr") == "en_us")
        precondition(DescriptionIndex.key(identity: "track:1", country: "cn", language: "zh-Hans") == "track:1|cn|zh-Hans")
        precondition(DescriptionIndex.staleInterval == 30 * 86_400)

        precondition(!DescriptionIndex.isPrefetchEligible(app("NoId", bundleID: nil, appStoreID: nil)))
        precondition(DescriptionIndex.isPrefetchEligible(app("Good", path: "/Applications/Good.app",
                                                             bundleID: "com.example.good", appStoreID: 10)))
        precondition(DescriptionIndex.isPrefetchEligible(app("Manual", path: "/Users/me/Manual.app",
                                                             bundleID: "com.example.manual", appStoreID: nil, origin: .manual)))
        precondition(DescriptionIndex.isPrefetchEligible(app("ManualSystem", path: "/System/Users/Manual.app",
                                                             bundleID: "com.example.ms", appStoreID: 13, origin: .manual)),
                     "Manual imports are eligible whenever they have an identity")
        precondition(!DescriptionIndex.isPrefetchEligible(app("System", path: "/System/Applications/Sys.app",
                                                              bundleID: "com.example.sys", appStoreID: 11)))
        precondition(!DescriptionIndex.isPrefetchEligible(app("Apple", path: "/Applications/Safari.app",
                                                              bundleID: "com.apple.Safari", appStoreID: 12)))
        if let ownBundle = Bundle.main.bundleIdentifier {
            precondition(!DescriptionIndex.isPrefetchEligible(app("Self", path: "/Applications/Self.app",
                                                                  bundleID: ownBundle, appStoreID: 14)))
        }
    }

    // MARK: - Upsert

    @MainActor
    private static func testUpsertAndRevision() throws {
        let directory = tempDirectory("upsert")
        defer { cleanup(directory) }
        let clock = TestClock(baseTime)
        let index = DescriptionIndex(directory: directory, now: { clock.now })
        precondition(index.records.isEmpty && index.revision == 0)

        let t0 = clock.now
        let inserted = index.upsert(identity: "track:1", trackId: 1, bundleID: "com.example.one",
                                    country: "cn", language: "zh-Hans",
                                    description: "  你好 OCR\n世界  ", fetchedAt: t0)
        precondition(inserted)
        precondition(index.revision == 1)
        let record = index.records["track:1|cn|zh-Hans"]
        precondition(record == DescriptionRecord(identity: "track:1", trackId: 1, bundleID: "com.example.one",
                                                 country: "cn", language: "zh-Hans",
                                                 text: "你好 OCR\n世界",
                                                 normalizedText: SearchEngine.normalize("你好 OCR\n世界"),
                                                 fetchedAt: t0))
        precondition(record?.normalizedText == "你好 ocr 世界")

        // Reject empty identity / empty description without touching revision or records.
        precondition(!index.upsert(identity: "   ", trackId: 1, bundleID: nil, country: "cn",
                                   language: "zh-Hans", description: "desc", fetchedAt: t0))
        precondition(!index.upsert(identity: "track:2", trackId: 2, bundleID: nil, country: "cn",
                                   language: "zh-Hans", description: "  \n\t\u{3000} ", fetchedAt: t0))
        precondition(!index.upsert(identity: "track:2", trackId: 2, bundleID: nil, country: "cn",
                                   language: "zh-Hans", description: "", fetchedAt: t0))
        precondition(index.revision == 1 && index.records.count == 1)
        precondition(index.records["track:2|cn|zh-Hans"] == nil)

        // Upserting the same key overwrites the record and increments revision.
        let t1 = t0.addingTimeInterval(60)
        precondition(index.upsert(identity: "track:1", trackId: 1, bundleID: "com.example.one",
                                  country: "cn", language: "zh-Hans",
                                  description: "Updated description", fetchedAt: t1))
        precondition(index.revision == 2 && index.records.count == 1)
        precondition(index.records["track:1|cn|zh-Hans"]?.text == "Updated description")
        precondition(index.records["track:1|cn|zh-Hans"]?.fetchedAt == t1)

        // upsert(app:)
        let tracked = app("Tracked", path: "/Applications/Tracked.app", bundleID: "com.example.tracked",
                          appStoreID: 42, country: "us")
        precondition(index.upsert(app: tracked, country: "us", language: "en",
                                  description: "Tracked description", fetchedAt: t1))
        precondition(index.records["track:42|us|en"]?.trackId == 42)
        precondition(index.records["track:42|us|en"]?.bundleID == "com.example.tracked")
        let bundleOnly = app("BundleOnly", path: "/Applications/BundleOnly.app",
                             bundleID: "com.example.bo", appStoreID: nil, country: "us")
        precondition(index.upsert(app: bundleOnly, country: "us", language: "en",
                                  description: "Bundle description", fetchedAt: t1))
        precondition(index.records["bundle:com.example.bo|us|en"]?.trackId == nil)
        precondition(index.records["bundle:com.example.bo|us|en"]?.bundleID == "com.example.bo")
        let noIdentity = app("NoIdentity", path: "/Applications/NoIdentity.app", bundleID: nil, appStoreID: nil)
        precondition(!index.upsert(app: noIdentity, country: "us", language: "en",
                                   description: "No identity", fetchedAt: t1))

        // upsert(details:)
        let details = try DetailsFixtures.details(app: DetailsFixtures.app, country: "cn", language: "zh-Hans")
        precondition(index.upsert(details: details))
        let detailsKey = "track:\(details.listing.trackId)|cn|zh-Hans"
        let detailsRecord = index.records[detailsKey]
        precondition(detailsRecord?.identity == "track:\(details.listing.trackId)")
        precondition(detailsRecord?.trackId == details.listing.trackId)
        precondition(detailsRecord?.bundleID == details.listing.bundleId)
        precondition(detailsRecord?.country == "cn" && detailsRecord?.language == "zh-Hans")
        precondition(detailsRecord?.text == details.listing.description?.trimmingCharacters(in: .whitespacesAndNewlines))
        precondition(detailsRecord?.normalizedText == SearchEngine.normalize(detailsRecord!.text))
        precondition(detailsRecord?.fetchedAt == details.fetchedAt)

        // Details with empty description / no identity are rejected.
        let listing = try DetailsFixtures.listing(for: DetailsFixtures.app, language: "en")
        var raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(listing)) as! [String: Any]
        raw["description"] = "   \n "
        let emptyListing = try JSONDecoder().decode(StoreListing.self, from: JSONSerialization.data(withJSONObject: raw))
        let emptyDetails = AppDetails(listing: emptyListing, country: "cn", language: "zh-Hans",
                                      fetchedAt: t1, page: nil, schemaVersion: AppDetails.currentSchemaVersion)
        precondition(!index.upsert(details: emptyDetails))
        let noIDListing = try JSONDecoder().decode(StoreListing.self,
                                                  from: Data(#"{"trackId":0,"description":"Description"}"#.utf8))
        let noIDDetails = AppDetails(listing: noIDListing, country: "cn", language: "en",
                                     fetchedAt: t1, page: nil, schemaVersion: AppDetails.currentSchemaVersion)
        precondition(!index.upsert(details: noIDDetails))
    }

    // MARK: - Persistence

    @MainActor
    private static func testPersistenceRoundTripAndCorruption() throws {
        let directory = tempDirectory("persistence")
        defer { cleanup(directory) }
        let t0 = baseTime
        let index = DescriptionIndex(directory: directory, now: { t0 })
        precondition(index.upsert(identity: "track:123", trackId: 123, bundleID: "com.example.123",
                                  country: "cn", language: "zh-Hans",
                                  description: "持久化描述 OCR", fetchedAt: t0))
        precondition(index.upsert(identity: "bundle:com.example.b", trackId: nil, bundleID: "com.example.b",
                                  country: "us", language: "en",
                                  description: "English description", fetchedAt: t0))
        index.flush()

        let fileURL = directory.appendingPathComponent("search-descriptions.json")
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as! [String: Any]
        precondition(root["schemaVersion"] as? Int == 1)
        let records = root["records"] as! [String: Any]
        precondition(Set(records.keys) == ["track:123|cn|zh-Hans", "bundle:com.example.b|us|en"])
        let raw = records["track:123|cn|zh-Hans"] as! [String: Any]
        precondition(raw["identity"] as? String == "track:123")
        precondition((raw["trackId"] as? NSNumber)?.int64Value == 123)
        precondition(raw["bundleID"] as? String == "com.example.123")
        precondition(raw["country"] as? String == "cn")
        precondition(raw["language"] as? String == "zh-Hans")
        precondition(raw["text"] as? String == "持久化描述 OCR")
        precondition(raw["normalizedText"] as? String == SearchEngine.normalize("持久化描述 OCR"))
        precondition(raw["fetchedAt"] != nil)
        let bundleRaw = records["bundle:com.example.b|us|en"] as! [String: Any]
        precondition(bundleRaw["identity"] as? String == "bundle:com.example.b")
        precondition(bundleRaw["trackId"] == nil, "Nil optional trackId is omitted by JSONEncoder and reloads as nil")

        let reloaded = DescriptionIndex(directory: directory)
        precondition(reloaded.records == index.records)
        precondition(reloaded.records["bundle:com.example.b|us|en"]?.trackId == nil)
        precondition(reloaded.revision == 0)

        // Missing file starts empty.
        let missingDirectory = tempDirectory("missing")
        defer { cleanup(missingDirectory) }
        precondition(DescriptionIndex(directory: missingDirectory).records.isEmpty)

        // Corrupted JSON starts empty and the next write recovers a valid file.
        let corruptDirectory = tempDirectory("corrupt")
        defer { cleanup(corruptDirectory) }
        try Data("not valid json {{{".utf8).write(to: corruptDirectory.appendingPathComponent("search-descriptions.json"))
        let corrupt = DescriptionIndex(directory: corruptDirectory, now: { t0 })
        precondition(corrupt.records.isEmpty)
        precondition(corrupt.upsert(identity: "track:9", trackId: 9, bundleID: nil,
                                   country: "us", language: "en",
                                   description: "Recovered", fetchedAt: t0))
        corrupt.flush()
        let recovered = DescriptionIndex(directory: corruptDirectory)
        precondition(recovered.records["track:9|us|en"]?.text == "Recovered")
        let recoveredRoot = try JSONSerialization.jsonObject(
            with: Data(contentsOf: corruptDirectory.appendingPathComponent("search-descriptions.json"))) as! [String: Any]
        precondition(recoveredRoot["schemaVersion"] as? Int == 1)

        // Unsupported schema version is ignored rather than mis-decoded.
        let schemaDirectory = tempDirectory("schema")
        defer { cleanup(schemaDirectory) }
        let unsupportedPayload: [String: Any] = [
            "schemaVersion": 2,
            "records": [
                "track:9|us|en": [
                    "identity": "track:9", "country": "us", "language": "en",
                    "text": "Old", "normalizedText": "old", "fetchedAt": 0
                ]
            ]
        ]
        try JSONSerialization.data(withJSONObject: unsupportedPayload)
            .write(to: schemaDirectory.appendingPathComponent("search-descriptions.json"))
        let unsupported = DescriptionIndex(directory: schemaDirectory)
        precondition(unsupported.records.isEmpty)
        precondition(unsupported.upsert(identity: "track:9", trackId: 9, bundleID: nil,
                                        country: "us", language: "en",
                                        description: "New", fetchedAt: t0))
        unsupported.flush()
        let migrated = DescriptionIndex(directory: schemaDirectory)
        precondition(migrated.records.count == 1 && migrated.records["track:9|us|en"]?.text == "New")
    }

    // MARK: - Fallback priority

    @MainActor
    private static func testDescriptionFallbackPriority() {
        let directory = tempDirectory("fallback")
        defer { cleanup(directory) }
        let index = DescriptionIndex(directory: directory, now: { baseTime })

        let app10 = app("Fallback", path: "/Applications/Fallback.app",
                        bundleID: "com.example.fallback", appStoreID: 10, country: "us")
        let app10JP = app("FallbackJP", path: "/Applications/FallbackJP.app",
                          bundleID: "com.example.fallback", appStoreID: 10, country: "jp")
        precondition(index.upsert(identity: "track:10", trackId: 10, bundleID: "com.example.fallback",
                                  country: "us", language: "en", description: "exact en us",
                                  fetchedAt: baseTime.addingTimeInterval(10)))
        precondition(index.upsert(identity: "track:10", trackId: 10, bundleID: "com.example.fallback",
                                  country: "gb", language: "en", description: "same lang gb",
                                  fetchedAt: baseTime.addingTimeInterval(50)))
        precondition(index.upsert(identity: "track:10", trackId: 10, bundleID: "com.example.fallback",
                                  country: "ca", language: "en", description: "same lang ca",
                                  fetchedAt: baseTime.addingTimeInterval(90)))
        precondition(index.description(for: app10, language: "en")?.text == "exact en us",
                     "Exact identity|country|language key wins even when older")
        precondition(index.description(for: app10JP, language: "en")?.text == "same lang ca",
                     "Same-language other-country fallback picks the newest fetchedAt")

        // Same language beats cross-language even when the same country has another language.
        let app20 = app("Cross", path: "/Applications/Cross.app",
                        bundleID: "com.example.cross", appStoreID: 20, country: "us")
        precondition(index.upsert(identity: "track:20", trackId: 20, bundleID: "com.example.cross",
                                  country: "us", language: "zh-Hans", description: "zh us",
                                  fetchedAt: baseTime.addingTimeInterval(5)))
        precondition(index.upsert(identity: "track:20", trackId: 20, bundleID: "com.example.cross",
                                  country: "cn", language: "zh-Hans", description: "zh cn",
                                  fetchedAt: baseTime.addingTimeInterval(100)))
        precondition(index.upsert(identity: "track:20", trackId: 20, bundleID: "com.example.cross",
                                  country: "jp", language: "en", description: "en jp",
                                  fetchedAt: baseTime.addingTimeInterval(1)))
        precondition(index.description(for: app20, language: "en")?.text == "en jp")

        // Cross-language prefers the same country, then newest.
        let app21US = app("Cross21", path: "/Applications/Cross21.app",
                          bundleID: "com.example.cross21", appStoreID: 21, country: "us")
        let app21CN = app("Cross21CN", path: "/Applications/Cross21CN.app",
                          bundleID: "com.example.cross21", appStoreID: 21, country: "cn")
        let app21JP = app("Cross21JP", path: "/Applications/Cross21JP.app",
                          bundleID: "com.example.cross21", appStoreID: 21, country: "jp")
        precondition(index.upsert(identity: "track:21", trackId: 21, bundleID: "com.example.cross21",
                                  country: "us", language: "zh-Hans", description: "zh us",
                                  fetchedAt: baseTime.addingTimeInterval(10)))
        precondition(index.upsert(identity: "track:21", trackId: 21, bundleID: "com.example.cross21",
                                  country: "cn", language: "zh-Hans", description: "zh cn",
                                  fetchedAt: baseTime.addingTimeInterval(200)))
        precondition(index.description(for: app21US, language: "en")?.text == "zh us")
        precondition(index.description(for: app21CN, language: "en")?.text == "zh cn")
        precondition(index.description(for: app21JP, language: "en")?.text == "zh cn")

        let noID = app("NoID", path: "/Applications/NoID.app", bundleID: nil, appStoreID: nil)
        precondition(index.description(for: noID, language: "en") == nil)

        // Document mapping.
        let note = "Note text"
        let withDescription = index.document(for: app10, note: note, language: "en", includeDescriptions: true)
        precondition(withDescription.description == "exact en us")
        precondition(withDescription.normalizedDescription == SearchEngine.normalize("exact en us"))
        precondition(withDescription.note == note)
        let withoutDescription = index.document(for: app10, note: note, language: "en", includeDescriptions: false)
        precondition(withoutDescription.description == nil && withoutDescription.normalizedDescription == nil)
        let apps = [app10, app10JP, noID]
        let documents = index.documents(for: apps, note: { "note-\($0.name)" }, language: "en", includeDescriptions: true)
        precondition(documents.map(\.description) == ["exact en us", "same lang ca", nil])
        precondition(documents.map(\.note) == ["note-Fallback", "note-FallbackJP", "note-NoID"])
        let disabled = index.documents(for: apps, note: { _ in "n" }, language: "en", includeDescriptions: false)
        precondition(disabled.allSatisfy { $0.description == nil && $0.normalizedDescription == nil && $0.note == "n" })
    }

    // MARK: - Coverage & pending targets

    @MainActor
    private static func testCoverageAndPendingTargets() {
        let directory = tempDirectory("coverage")
        defer { cleanup(directory) }
        let index = DescriptionIndex(directory: directory, now: { baseTime })
        let day: TimeInterval = 86_400
        let a = app("A", path: "/Applications/A.app", bundleID: "com.example.a", appStoreID: 1, country: "cn")
        let b = app("B", path: "/Applications/B.app", bundleID: "com.example.b", appStoreID: nil, country: "us")
        let f = app("F", path: "/Applications/F.app", bundleID: "com.example.f", appStoreID: nil,
                    country: "cn", origin: .manual)
        let i = app("I", path: "/Applications/I.app", bundleID: " com.example.i ", appStoreID: nil, country: "jp")
        let noID = app("C", path: "/Applications/C.app", bundleID: nil, appStoreID: nil)
        let system = app("D", path: "/System/Applications/D.app", bundleID: "com.example.d",
                         appStoreID: 4, country: "us")
        let apple = app("E", path: "/Applications/E.app", bundleID: "com.apple.E",
                        appStoreID: 5, country: "us")
        let duplicateTrack = app("G", path: "/Applications/G.app", bundleID: "com.example.g",
                                 appStoreID: 6, country: "us")
        let targetTrack = app("H", path: "/Applications/H.app", bundleID: "  com.example.h  ",
                              appStoreID: 6, country: "us")
        let apps = [a, b, f, i, noID, system, apple, targetTrack]
        let pendingApps = apps + [duplicateTrack]

        precondition(index.upsert(identity: "track:1", trackId: 1, bundleID: "com.example.a",
                                  country: "cn", language: "zh-Hans", description: "A zh",
                                  fetchedAt: baseTime.addingTimeInterval(-10 * day)))
        precondition(index.upsert(identity: "bundle:com.example.b", trackId: nil, bundleID: "com.example.b",
                                  country: "us", language: "zh-Hans", description: "B zh",
                                  fetchedAt: baseTime.addingTimeInterval(-30 * day)))
        precondition(index.upsert(identity: "track:5", trackId: 5, bundleID: "com.apple.E",
                                  country: "us", language: "zh-Hans", description: "E zh",
                                  fetchedAt: baseTime.addingTimeInterval(-10 * day)))
        precondition(index.upsert(identity: "bundle:com.example.i", trackId: nil, bundleID: "com.example.i",
                                  country: "jp", language: "en", description: "I en",
                                  fetchedAt: baseTime.addingTimeInterval(-5 * day)))

        var coverage = index.coverage(for: apps, language: "zh-Hans")
        precondition(coverage == DescriptionCoverage(covered: 2, total: 5),
                     "Only eligible apps with an identity count; com.apple/system/no-identity are skipped")
        coverage = index.coverage(for: apps, language: "en")
        precondition(coverage == DescriptionCoverage(covered: 1, total: 5))

        // F is fresh (29d 23:59:59) for zh-Hans; its eligibility counts for coverage.
        precondition(index.upsert(identity: "bundle:com.example.f", trackId: nil, bundleID: "com.example.f",
                                  country: "cn", language: "zh-Hans", description: "F zh",
                                  fetchedAt: baseTime.addingTimeInterval(-(30 * day) + 1)))
        coverage = index.coverage(for: apps, language: "zh-Hans")
        precondition(coverage == DescriptionCoverage(covered: 3, total: 5))

        let zhTargets = index.pendingTargets(for: pendingApps, language: "zh-Hans", now: baseTime)
        precondition(zhTargets == [
            DescriptionTarget(identity: "bundle:com.example.i", appStoreID: nil,
                              bundleID: "com.example.i", country: "jp", language: "zh-Hans"),
            DescriptionTarget(identity: "bundle:com.example.b", appStoreID: nil,
                              bundleID: "com.example.b", country: "us", language: "zh-Hans"),
            DescriptionTarget(identity: "track:6", appStoreID: 6,
                              bundleID: "com.example.h", country: "us", language: "zh-Hans")
        ], "Targets: missing (I, track 6 deduped), exactly 30 days stale (B); fresh (A, F) and ineligible skipped")

        precondition(zhTargets.map(\.key) == [
            "bundle:com.example.i|jp|zh-Hans",
            "bundle:com.example.b|us|zh-Hans",
            "track:6|us|zh-Hans"
        ])

        let enTargets = index.pendingTargets(for: pendingApps, language: "en", now: baseTime)
        precondition(enTargets == [
            DescriptionTarget(identity: "bundle:com.example.f", appStoreID: nil,
                              bundleID: "com.example.f", country: "cn", language: "en"),
            DescriptionTarget(identity: "track:1", appStoreID: 1,
                              bundleID: "com.example.a", country: "cn", language: "en"),
            DescriptionTarget(identity: "bundle:com.example.b", appStoreID: nil,
                              bundleID: "com.example.b", country: "us", language: "en"),
            DescriptionTarget(identity: "track:6", appStoreID: 6,
                              bundleID: "com.example.h", country: "us", language: "en")
        ], "Other-language records do not satisfy the requested language; I has fresh en record")

        // Just before 30 days is still fresh; exactly 30 days is stale.
        precondition(index.pendingTargets(for: [b], language: "zh-Hans", now: baseTime).count == 1)
        precondition(index.pendingTargets(for: [f], language: "zh-Hans", now: baseTime).isEmpty)
        precondition(index.pendingTargets(for: [b], language: "zh-Hans",
                                          now: baseTime.addingTimeInterval(-1)).isEmpty,
                     "At now-1s the 30-day-old record is just inside the freshness window")
        precondition(index.pendingTargets(for: [f], language: "zh-Hans",
                                          now: baseTime.addingTimeInterval(1)).count == 1,
                     "At now+1s the 29d 23:59:59 record crosses the 30-day staleness boundary")
    }

    // MARK: - Prefetcher: batching, bundles, status

    @MainActor
    private static func testPrefetcherBatchesBundlesAndStatus() async throws {
        let directory = tempDirectory("prefetch-basic")
        defer { cleanup(directory) }
        let clock = TestClock(baseTime)
        let index = DescriptionIndex(directory: directory, now: { clock.now })
        let preferences = makePreferences(language: .english, enabled: true)
        let client = MockDescriptionClient()

        var apps: [AppEntry] = []
        for number in 1...12 {
            let id = Int64(100 + number)
            apps.append(app("US\(number)", path: "/Applications/US\(number).app",
                            bundleID: "com.example.us\(number)", appStoreID: id, country: "us"))
            await client.setHit(hit(id, bundle: "com.example.us\(number)", description: "US desc \(number)"), for: id)
        }
        for number in 1...2 {
            let id = Int64(200 + number)
            apps.append(app("CN\(number)", path: "/Applications/CN\(number).app",
                            bundleID: "com.example.cn\(number)", appStoreID: id, country: "cn"))
            await client.setHit(hit(id, bundle: "com.example.cn\(number)", description: "CN desc \(number)"), for: id)
        }
        apps.append(app("BundleOnly", path: "/Applications/BundleOnly.app",
                        bundleID: "com.example.bundleonly", appStoreID: nil, country: "us"))
        await client.setBundleHit(DescriptionLookupHit(trackId: 999, bundleId: "com.example.bundleonly",
                                                       kind: "mac-software", description: "Bundle desc"),
                                  for: "com.example.bundleonly")
        apps.append(app("NoIdentity", path: "/Applications/NoIdentity.app", bundleID: nil, appStoreID: nil))
        let appList = apps

        let prefetcher = DescriptionPrefetcher(index: index, preferences: preferences, client: client,
                                               appsProvider: { appList }, now: { clock.now })
        prefetcher.retry()
        await waitForPass(prefetcher, clock: clock)

        let batchCalls = await client.batchCalls
        let bundleCalls = await client.bundleCalls
        precondition(batchCalls.count == 3)
        precondition(batchCalls[0] == .init(ids: [201, 202], country: "cn", language: "en"))
        precondition(batchCalls[1] == .init(ids: Array(101...110), country: "us", language: "en"))
        precondition(batchCalls[2] == .init(ids: [111, 112], country: "us", language: "en"))
        precondition(batchCalls.allSatisfy { $0.ids.count <= 10 })
        precondition(batchCalls.flatMap(\.ids).sorted() == Array(101...112) + [201, 202])
        precondition(bundleCalls == [.init(bundleID: "com.example.bundleonly", country: "us", language: "en")],
                     "Bundle-only targets use fetchBundle instead of the id batch")

        let status = prefetcher.status
        precondition(!status.isRunning)
        precondition(status.total == 15 && status.completed == 15)
        precondition(status.succeeded == 15 && status.failed == 0)
        precondition(status.lastErrorKey == nil)
        precondition(status.lastFinishedAt == clock.now)

        precondition(index.records.count == 15)
        precondition(index.revision == 15)
        let first = index.records["track:101|us|en"]
        precondition(first?.text == "US desc 1" && first?.trackId == 101)
        precondition(first?.bundleID == "com.example.us1" && first?.fetchedAt == clock.now)
        precondition(index.records["track:201|cn|en"]?.text == "CN desc 1")
        let bundleRecord = index.records["bundle:com.example.bundleonly|us|en"]
        precondition(bundleRecord?.text == "Bundle desc" && bundleRecord?.trackId == nil)
        precondition(bundleRecord?.bundleID == "com.example.bundleonly")
        precondition(index.pendingTargets(for: appList, language: "en", now: clock.now).isEmpty)
    }

    // MARK: - Prefetcher: validation & failed keys

    @MainActor
    private static func testPrefetcherValidationAndFailedKeys() async throws {
        let directory = tempDirectory("prefetch-validation")
        defer { cleanup(directory) }
        let clock = TestClock(baseTime)
        let index = DescriptionIndex(directory: directory, now: { clock.now })
        let preferences = makePreferences(language: .english, enabled: true)
        let client = MockDescriptionClient()

        let good = app("Good", path: "/Applications/Good.app", bundleID: "com.example.301",
                       appStoreID: 301, country: "us")
        let badKind = app("BadKind", path: "/Applications/BadKind.app", bundleID: "com.example.302",
                          appStoreID: 302, country: "us")
        let badBundle = app("BadBundle", path: "/Applications/BadBundle.app", bundleID: "com.example.303",
                            appStoreID: 303, country: "us")
        let emptyDescription = app("EmptyDesc", path: "/Applications/EmptyDesc.app", bundleID: "com.example.304",
                                   appStoreID: 304, country: "us")
        let missing = app("Missing", path: "/Applications/Missing.app", bundleID: "com.example.305",
                          appStoreID: 305, country: "us")
        let badBundleOnly = app("BadBundleOnly", path: "/Applications/BadBundleOnly.app",
                                bundleID: "com.example.badbundle", appStoreID: nil, country: "us")
        let goodBundleOnly = app("GoodBundleOnly", path: "/Applications/GoodBundleOnly.app",
                                 bundleID: "com.example.goodbundle", appStoreID: nil, country: "us")
        let appList = [good, badKind, badBundle, emptyDescription, missing, badBundleOnly, goodBundleOnly]

        // Old stale record for 302 must survive a failed refresh.
        precondition(index.upsert(identity: "track:302", trackId: 302, bundleID: "com.example.302",
                                  country: "us", language: "en", description: "Old 302",
                                  fetchedAt: baseTime.addingTimeInterval(-31 * 86_400)))
        await client.setHit(hit(301, bundle: "com.example.301", description: "Good 301"), for: 301)
        await client.setReplacement(hit(302, bundle: "com.example.302", kind: "ipad-software",
                                        description: "Wrong kind"), for: 302)
        await client.setReplacement(hit(303, bundle: "com.other", description: "Wrong bundle"), for: 303)
        await client.setReplacement(hit(304, bundle: "com.example.304", description: "   \n"), for: 304)
        await client.setBundleHit(DescriptionLookupHit(trackId: 902, bundleId: "com.other",
                                                       kind: "mac-software", description: "Mismatched"),
                                  for: "com.example.badbundle")
        await client.setBundleHit(DescriptionLookupHit(trackId: 901, bundleId: "com.example.goodbundle",
                                                       kind: "mac-software", description: "Good bundle"),
                                  for: "com.example.goodbundle")

        let prefetcher = DescriptionPrefetcher(index: index, preferences: preferences, client: client,
                                               appsProvider: { appList }, now: { clock.now })
        prefetcher.retry()
        await waitForPass(prefetcher, clock: clock)

        var status = prefetcher.status
        precondition(status.total == 7 && status.completed == 7)
        precondition(status.succeeded == 2 && status.failed == 5)
        precondition(status.lastErrorKey == nil, "Invalid/missing hits are failures but not a network error key")
        precondition(status.lastFinishedAt == clock.now)
        precondition(index.records.count == 3)
        precondition(index.records["track:301|us|en"]?.text == "Good 301")
        precondition(index.records["track:302|us|en"]?.text == "Old 302")
        precondition(index.records["bundle:com.example.goodbundle|us|en"]?.text == "Good bundle")
        precondition(index.records["track:303|us|en"] == nil && index.records["track:304|us|en"] == nil)
        precondition(index.records["track:305|us|en"] == nil)
        precondition(index.records["bundle:com.example.badbundle|us|en"] == nil)
        let firstBatch = await client.batchCalls
        precondition(firstBatch.count == 1 && firstBatch[0].ids == [301, 302, 303, 304, 305])
        let firstBundles = await client.bundleCalls
        precondition(firstBundles.map(\.bundleID) == ["com.example.badbundle", "com.example.goodbundle"])

        // Automatic passes must not retry failed keys.
        clock.now = baseTime.addingTimeInterval(120)
        prefetcher.schedule(delay: 0)
        await waitForPass(prefetcher, clock: clock)
        let autoBatchCalls = await client.batchCalls
        let autoBundleCalls = await client.bundleCalls
        precondition(autoBatchCalls.count == 1 && autoBundleCalls.count == 2)
        status = prefetcher.status
        precondition(status.total == 0 && status.completed == 0 && status.failed == 0)
        precondition(status.lastErrorKey == nil && status.lastFinishedAt == clock.now)
        precondition(index.records.count == 3)

        // Manual retry clears failures and succeeds with fixed mock data.
        await client.setHit(hit(302, bundle: "com.example.302", description: "Fixed 302"), for: 302)
        await client.setHit(hit(303, bundle: "com.example.303", description: "Fixed 303"), for: 303)
        await client.setHit(hit(304, bundle: "com.example.304", description: "Fixed 304"), for: 304)
        await client.setHit(hit(305, bundle: "com.example.305", description: "Fixed 305"), for: 305)
        await client.setBundleHit(DescriptionLookupHit(trackId: 903, bundleId: "com.example.badbundle",
                                                       kind: "software", description: "Fixed bundle"),
                                  for: "com.example.badbundle")
        clock.now = baseTime.addingTimeInterval(180)
        prefetcher.retry()
        await waitForPass(prefetcher, clock: clock)
        status = prefetcher.status
        precondition(status.total == 5 && status.completed == 5)
        precondition(status.succeeded == 5 && status.failed == 0 && status.lastErrorKey == nil)
        precondition(index.records.count == 7)
        precondition(index.records["track:302|us|en"]?.text == "Fixed 302")
        precondition(index.records["bundle:com.example.badbundle|us|en"]?.text == "Fixed bundle")
        let secondBatches = await client.batchCalls
        precondition(secondBatches.count == 2 && secondBatches[1].ids == [302, 303, 304, 305])
    }

    // MARK: - Prefetcher: 429

    @MainActor
    private static func testPrefetcherRateLimitTerminatesRound() async throws {
        let directory = tempDirectory("prefetch-429")
        defer { cleanup(directory) }
        let clock = TestClock(baseTime)
        let index = DescriptionIndex(directory: directory, now: { clock.now })
        let preferences = makePreferences(language: .english, enabled: true)
        let client = MockDescriptionClient()

        var apps: [AppEntry] = []
        for number in 1...12 {
            let id = Int64(400 + number)
            apps.append(app("R\(number)", path: "/Applications/R\(number).app",
                            bundleID: "com.example.r\(number)", appStoreID: id, country: "us"))
            await client.setHit(hit(id, bundle: "com.example.r\(number)", description: "R desc \(number)"), for: id)
        }
        apps.append(app("RateBundle", path: "/Applications/RateBundle.app",
                        bundleID: "com.example.ratebundle", appStoreID: nil, country: "us"))
        await client.setBundleHit(DescriptionLookupHit(trackId: 950, bundleId: "com.example.ratebundle",
                                                       kind: "mac-software", description: "Bundle"),
                                  for: "com.example.ratebundle")
        let appList = apps
        await client.failBatchCall(1, with: AppleRequestError.rateLimited(baseTime.addingTimeInterval(3_600)))

        let prefetcher = DescriptionPrefetcher(index: index, preferences: preferences, client: client,
                                               appsProvider: { appList }, now: { clock.now })
        prefetcher.retry()
        await waitForPass(prefetcher, clock: clock)

        var status = prefetcher.status
        precondition(status.total == 13 && status.completed == 10)
        precondition(status.succeeded == 0 && status.failed == 10)
        precondition(status.lastErrorKey == "search.index.error.rate")
        precondition(status.lastFinishedAt == clock.now)
        let rateBatchCalls = await client.batchCalls
        let rateBundleCalls = await client.bundleCalls
        precondition(rateBatchCalls.count == 1, "429 must stop remaining batches")
        precondition(rateBatchCalls[0].ids == Array(401...410))
        precondition(rateBundleCalls.isEmpty, "429 must skip remaining bundle lookups in the round")
        precondition(index.records.isEmpty)

        // Manual retry clears failed keys and finishes all targets when the store recovers.
        await client.clearFailures()
        clock.now = baseTime.addingTimeInterval(300)
        prefetcher.retry()
        await waitForPass(prefetcher, clock: clock)
        status = prefetcher.status
        precondition(status.total == 13 && status.completed == 13)
        precondition(status.succeeded == 13 && status.failed == 0)
        precondition(status.lastErrorKey == nil && status.lastFinishedAt == clock.now)
        precondition(index.records.count == 13)
        let rateRetryBatches = await client.batchCalls
        precondition(rateRetryBatches.count == 3)
        precondition(rateRetryBatches[2].ids == [411, 412])
        let rateRetryBundles = await client.bundleCalls
        precondition(rateRetryBundles.count == 1)
    }

    // MARK: - Prefetcher: error mapping & retry

    @MainActor
    private static func testPrefetcherErrorMappingAndRetry() async throws {
        // Network error on one batch maps to .network and the round continues.
        let directory = tempDirectory("prefetch-network")
        defer { cleanup(directory) }
        let clock = TestClock(baseTime)
        let index = DescriptionIndex(directory: directory, now: { clock.now })
        let preferences = makePreferences(language: .english, enabled: true)
        let client = MockDescriptionClient()
        var apps: [AppEntry] = []
        for number in 1...12 {
            let id = Int64(500 + number)
            apps.append(app("N\(number)", path: "/Applications/N\(number).app",
                            bundleID: "com.example.n\(number)", appStoreID: id, country: "us"))
            await client.setHit(hit(id, bundle: "com.example.n\(number)", description: "N desc \(number)"), for: id)
        }
        let appList = apps
        await client.failBatchCall(1, with: URLError(.notConnectedToInternet))

        let prefetcher = DescriptionPrefetcher(index: index, preferences: preferences, client: client,
                                               appsProvider: { appList }, now: { clock.now })
        prefetcher.retry()
        await waitForPass(prefetcher, clock: clock)

        var status = prefetcher.status
        precondition(status.total == 12 && status.completed == 12)
        precondition(status.succeeded == 2 && status.failed == 10)
        precondition(status.lastErrorKey == "search.index.error.network")
        precondition(status.lastFinishedAt == clock.now)
        let networkBatchCalls = await client.batchCalls
        precondition(networkBatchCalls.count == 2)
        precondition(networkBatchCalls[1].ids == [511, 512])
        precondition(index.records.count == 2)
        precondition(index.records["track:511|us|en"] != nil && index.records["track:512|us|en"] != nil)

        await client.clearFailures()
        clock.now = baseTime.addingTimeInterval(200)
        prefetcher.retry()
        await waitForPass(prefetcher, clock: clock)
        status = prefetcher.status
        precondition(status.total == 10 && status.completed == 10)
        precondition(status.succeeded == 10 && status.failed == 0)
        precondition(status.lastErrorKey == nil)
        precondition(index.records.count == 12)
        let networkRetryBatches = await client.batchCalls
        precondition(networkRetryBatches.count == 3)
        precondition(networkRetryBatches[2].ids == Array(501...510))

        // Unknown errors map to .failed.
        let failedDirectory = tempDirectory("prefetch-failed")
        defer { cleanup(failedDirectory) }
        let failedClock = TestClock(baseTime)
        let failedIndex = DescriptionIndex(directory: failedDirectory, now: { failedClock.now })
        let failedClient = MockDescriptionClient()
        let failingApp = app("Fail", path: "/Applications/Fail.app", bundleID: "com.example.fail",
                             appStoreID: 601, country: "us")
        await failedClient.failBatchCall(1, with: DescriptionLookupError.invalidResponse)
        let failedPrefetcher = DescriptionPrefetcher(index: failedIndex, preferences: preferences, client: failedClient,
                                                     appsProvider: { [failingApp] }, now: { failedClock.now })
        failedPrefetcher.retry()
        await waitForPass(failedPrefetcher, clock: failedClock)
        let failedStatus = failedPrefetcher.status
        precondition(failedStatus.total == 1 && failedStatus.completed == 1)
        precondition(failedStatus.succeeded == 0 && failedStatus.failed == 1)
        precondition(failedStatus.lastErrorKey == "search.index.error.failed")
        precondition(failedIndex.records.isEmpty)
    }

    // MARK: - Prefetcher: cancellation & enable switch

    @MainActor
    private static func testPrefetcherCancellationAndEnableSwitch() async throws {
        // cancel() mid-flight does not count as failure and the target can be retried.
        let directory = tempDirectory("prefetch-cancel")
        defer { cleanup(directory) }
        let clock = TestClock(baseTime)
        let index = DescriptionIndex(directory: directory, now: { clock.now })
        let preferences = makePreferences(language: .english, enabled: true)
        let client = MockDescriptionClient()
        let app1 = app("Cancel", path: "/Applications/Cancel.app", bundleID: "com.example.cancel",
                       appStoreID: 701, country: "us")
        await client.setHit(hit(701, bundle: "com.example.cancel", description: "Cancel desc"), for: 701)
        await client.setDelay(1.0)
        let prefetcher = DescriptionPrefetcher(index: index, preferences: preferences, client: client,
                                               appsProvider: { [app1] }, now: { clock.now })
        prefetcher.retry()
        precondition(prefetcher.status.isRunning)
        try await Task.sleep(nanoseconds: 120_000_000)
        let cancelCallsBefore = await client.batchCalls
        precondition(cancelCallsBefore.count == 1)
        prefetcher.cancel()
        precondition(!prefetcher.status.isRunning)
        precondition(prefetcher.status.failed == 0 && prefetcher.status.completed == 0)
        precondition(prefetcher.status.lastErrorKey == nil)
        try await Task.sleep(nanoseconds: 120_000_000)
        let cancelCallsAfter = await client.batchCalls
        precondition(cancelCallsAfter.count == 1)
        precondition(index.records.isEmpty)

        await client.setDelay(0)
        prefetcher.retry()
        await waitForPass(prefetcher, clock: clock)
        precondition(prefetcher.status.total == 1 && prefetcher.status.succeeded == 1)
        precondition(index.records["track:701|us|en"]?.text == "Cancel desc")

        // setEnabled(false) cancels delayed work without issuing requests; retry is guarded while disabled.
        let disabledDirectory = tempDirectory("prefetch-disabled")
        defer { cleanup(disabledDirectory) }
        let disabledClock = TestClock(baseTime)
        let disabledIndex = DescriptionIndex(directory: disabledDirectory, now: { disabledClock.now })
        let disabledPreferences = makePreferences(language: .english, enabled: false)
        let disabledClient = MockDescriptionClient()
        let app2 = app("Disabled", path: "/Applications/Disabled.app", bundleID: "com.example.disabled",
                       appStoreID: 801, country: "us")
        await disabledClient.setHit(hit(801, bundle: "com.example.disabled", description: "Disabled desc"), for: 801)
        let disabledPrefetcher = DescriptionPrefetcher(index: disabledIndex, preferences: disabledPreferences,
                                                       client: disabledClient,
                                                       appsProvider: { [app2] }, now: { disabledClock.now })
        disabledPrefetcher.schedule(delay: 0.2)
        disabledPrefetcher.setEnabled(false)
        try await Task.sleep(nanoseconds: 400_000_000)
        let disabledCalls = await disabledClient.batchCalls
        let disabledBundleCalls = await disabledClient.bundleCalls
        precondition(disabledCalls.isEmpty, "Disabling must cancel a delayed schedule")
        precondition(disabledBundleCalls.isEmpty)
        precondition(!disabledPrefetcher.status.isRunning)
        precondition(disabledPrefetcher.status.completed == 0 && disabledPrefetcher.status.total == 0)
        precondition(disabledPrefetcher.status.lastErrorKey == nil)

        disabledPrefetcher.retry()
        try await Task.sleep(nanoseconds: 100_000_000)
        let disabledRetryCalls = await disabledClient.batchCalls
        precondition(disabledRetryCalls.isEmpty, "retry() must be a no-op while disabled")
        precondition(disabledPrefetcher.status.total == 0)
        precondition(disabledIndex.records.isEmpty)

        // Re-enabling schedules the automatic pass after the 4 second delay.
        disabledPreferences.searchDescriptionsEnabled = true
        disabledClock.now = baseTime.addingTimeInterval(60)
        disabledPrefetcher.setEnabled(true)
        try await Task.sleep(nanoseconds: 200_000_000)
        let delayedEnableCalls = await disabledClient.batchCalls
        precondition(delayedEnableCalls.isEmpty, "setEnabled(true) must wait for the scheduled delay")
        await waitForPass(disabledPrefetcher, clock: disabledClock, timeout: 6)
        let enabledCalls = await disabledClient.batchCalls
        precondition(enabledCalls.count == 1)
        precondition(enabledCalls[0].ids == [801])
        precondition(disabledPrefetcher.status.total == 1 && disabledPrefetcher.status.succeeded == 1)
        precondition(disabledPrefetcher.status.failed == 0)
        precondition(disabledPrefetcher.status.lastFinishedAt == disabledClock.now)
        precondition(disabledIndex.records["track:801|us|en"]?.text == "Disabled desc")

        // setEnabled(false) mid-flight cancels the running task and resets progress fields.
        let runningDirectory = tempDirectory("prefetch-disable-running")
        defer { cleanup(runningDirectory) }
        let runningClock = TestClock(baseTime)
        let runningIndex = DescriptionIndex(directory: runningDirectory, now: { runningClock.now })
        let runningPreferences = makePreferences(language: .english, enabled: true)
        let runningClient = MockDescriptionClient()
        let app3 = app("Running", path: "/Applications/Running.app", bundleID: "com.example.running",
                       appStoreID: 901, country: "us")
        await runningClient.setHit(hit(901, bundle: "com.example.running", description: "Running desc"), for: 901)
        await runningClient.setDelay(1.0)
        let runningPrefetcher = DescriptionPrefetcher(index: runningIndex, preferences: runningPreferences,
                                                      client: runningClient,
                                                      appsProvider: { [app3] }, now: { runningClock.now })
        runningPrefetcher.retry()
        precondition(runningPrefetcher.status.isRunning)
        try await Task.sleep(nanoseconds: 120_000_000)
        runningPreferences.searchDescriptionsEnabled = false
        runningPrefetcher.setEnabled(false)
        precondition(!runningPrefetcher.status.isRunning)
        precondition(runningPrefetcher.status.completed == 0 && runningPrefetcher.status.total == 0)
        precondition(runningPrefetcher.status.lastErrorKey == nil)
        try await Task.sleep(nanoseconds: 150_000_000)
        precondition(runningIndex.records.isEmpty)
        let runningCalls = await runningClient.batchCalls
        precondition(runningCalls.count == 1)

        // retry() with no pending targets finishes immediately with an empty completed status.
        let idleDirectory = tempDirectory("prefetch-idle")
        defer { cleanup(idleDirectory) }
        let idleClock = TestClock(baseTime)
        let idleIndex = DescriptionIndex(directory: idleDirectory, now: { idleClock.now })
        let idleClient = MockDescriptionClient()
        let idlePreferences = makePreferences(language: .english, enabled: true)
        let idlePrefetcher = DescriptionPrefetcher(index: idleIndex, preferences: idlePreferences,
                                                   client: idleClient,
                                                   appsProvider: { [] }, now: { idleClock.now })
        idlePrefetcher.retry()
        let idleStatus = idlePrefetcher.status
        precondition(!idleStatus.isRunning && idleStatus.total == 0 && idleStatus.completed == 0)
        precondition(idleStatus.succeeded == 0 && idleStatus.failed == 0)
        precondition(idleStatus.lastErrorKey == nil && idleStatus.lastFinishedAt == idleClock.now)
    }

    // MARK: - Lookup client

    @MainActor
    private static func testAppStoreDescriptionClient() async throws {
        func makeClient() -> AppStoreDescriptionClient {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [StubDescriptionURLProtocol.self]
            return AppStoreDescriptionClient(session: URLSession(configuration: configuration),
                                             queue: AppleRequestQueue(spacing: 0))
        }

        // fetchBatch: URL contract, filtering to requested ids, and empty-id short circuit.
        let batchClient = makeClient()
        StubDescriptionURLProtocol.requestCount = 0
        StubDescriptionURLProtocol.handler = { request in
            let url = request.url!
            precondition(url.scheme == "https" && url.host == "itunes.apple.com" && url.path == "/lookup")
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            precondition(items.contains(URLQueryItem(name: "id", value: "101,102")))
            precondition(items.contains(URLQueryItem(name: "country", value: "us")))
            precondition(items.contains(URLQueryItem(name: "lang", value: "zh_cn")))
            let json = """
            {"results":[
              {"trackId":101,"bundleId":"com.example.101","kind":"mac-software","description":"Desc 101"},
              {"trackId":102,"bundleId":"com.example.102","kind":"mac-software","description":"Desc 102"},
              {"trackId":999,"bundleId":"com.example.999","kind":"mac-software","description":"Extra"}
            ]}
            """
            return (200, [:], Data(json.utf8))
        }
        let hits = try await batchClient.fetchBatch(ids: [101, 102], country: "us", language: "zh-Hans")
        precondition(hits == [
            DescriptionLookupHit(trackId: 101, bundleId: "com.example.101", kind: "mac-software", description: "Desc 101"),
            DescriptionLookupHit(trackId: 102, bundleId: "com.example.102", kind: "mac-software", description: "Desc 102")
        ])
        precondition(StubDescriptionURLProtocol.requestCount == 1)
        let noIDs = try await batchClient.fetchBatch(ids: [], country: "us", language: "en")
        precondition(noIDs.isEmpty && StubDescriptionURLProtocol.requestCount == 1)

        // fetchBundle: URL contract and kind/bundle filtering.
        let bundleClient = makeClient()
        StubDescriptionURLProtocol.handler = { request in
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            precondition(items.contains(URLQueryItem(name: "bundleId", value: "com.example.bundle")))
            precondition(items.contains(URLQueryItem(name: "entity", value: "macSoftware")))
            precondition(items.contains(URLQueryItem(name: "country", value: "cn")))
            precondition(items.contains(URLQueryItem(name: "lang", value: "en_us")))
            let json = """
            {"results":[
              {"trackId":5,"bundleId":"com.example.bundle","kind":"ipad-software","description":"iOS"},
              {"trackId":6,"bundleId":"com.example.bundle","kind":"mac-software","description":"Mac desc"}
            ]}
            """
            return (200, [:], Data(json.utf8))
        }
        let bundleHit = try await bundleClient.fetchBundle(bundleID: "com.example.bundle", country: "cn", language: "en")
        precondition(bundleHit == DescriptionLookupHit(trackId: 6, bundleId: "com.example.bundle",
                                                       kind: "mac-software", description: "Mac desc"))

        StubDescriptionURLProtocol.handler = { _ in
            (200, [:], Data(#"{"results":[{"trackId":6,"bundleId":"com.example.bundle","kind":"software","description":"Software kind"}]}"#.utf8))
        }
        let softwareHit = try await bundleClient.fetchBundle(bundleID: "com.example.bundle", country: "cn", language: "en")
        precondition(softwareHit?.kind == "software" && softwareHit?.trackId == 6)

        StubDescriptionURLProtocol.handler = { _ in
            (200, [:], Data(#"{"results":[{"trackId":6,"bundleId":"com.other","kind":"mac-software","description":"Wrong bundle"}]}"#.utf8))
        }
        let wrongBundle = try await bundleClient.fetchBundle(bundleID: "com.example.bundle", country: "cn", language: "en")
        precondition(wrongBundle == nil)

        StubDescriptionURLProtocol.handler = { _ in
            (200, [:], Data(#"{"results":[{"trackId":6,"bundleId":"com.example.bundle","kind":"ipad-software","description":"Wrong kind"}]}"#.utf8))
        }
        let wrongKind = try await bundleClient.fetchBundle(bundleID: "com.example.bundle", country: "cn", language: "en")
        precondition(wrongKind == nil)

        StubDescriptionURLProtocol.handler = { _ in (200, [:], Data(#"{"results":[]}"#.utf8)) }
        let missingBundle = try await bundleClient.fetchBundle(bundleID: "com.example.bundle", country: "cn", language: "en")
        precondition(missingBundle == nil)

        // HTTP 429 maps to AppleRequestError.rateLimited honoring Retry-After.
        let rateClient = makeClient()
        StubDescriptionURLProtocol.handler = { _ in (429, ["Retry-After": "120"], Data()) }
        do {
            _ = try await rateClient.fetchBatch(ids: [1], country: "us", language: "en")
            preconditionFailure("HTTP 429 must throw rateLimited")
        } catch AppleRequestError.rateLimited(let retry) {
            let delta = retry.timeIntervalSinceNow
            precondition(delta > 100 && delta < 130, "Retry-After must be respected, got \(delta)")
        } catch {
            preconditionFailure("Unexpected error for 429: \(error)")
        }

        // Non-2xx and malformed JSON map to DescriptionLookupError.invalidResponse.
        let statusClient = makeClient()
        StubDescriptionURLProtocol.handler = { _ in (503, [:], Data(#"{"results":[]}"#.utf8)) }
        do {
            _ = try await statusClient.fetchBatch(ids: [1], country: "us", language: "en")
            preconditionFailure("HTTP 503 must throw invalidResponse")
        } catch DescriptionLookupError.invalidResponse {
        } catch {
            preconditionFailure("Unexpected error for 503: \(error)")
        }

        let decodeClient = makeClient()
        StubDescriptionURLProtocol.handler = { _ in (200, [:], Data("not json".utf8)) }
        do {
            _ = try await decodeClient.fetchBatch(ids: [1], country: "us", language: "en")
            preconditionFailure("Malformed JSON must throw invalidResponse")
        } catch DescriptionLookupError.invalidResponse {
        } catch {
            preconditionFailure("Unexpected error for malformed JSON: \(error)")
        }
    }
}
