import Foundation

private final class NetworkStubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Stub {
        var status: Int = 200
        var data = Data()
        var headers: [String: String] = [:]
        var delay: TimeInterval = 0
        var error: Error?
    }

    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> Stub)?
    private static var requests: [URLRequest] = []

    private let stateLock = NSLock()
    private var stopped = false

    static func reset(handler: @escaping (URLRequest) -> Stub) {
        lock.lock()
        self.handler = handler
        requests = []
        lock.unlock()
    }

    static func snapshotRequests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    private static func record(_ request: URLRequest) {
        lock.lock()
        requests.append(request)
        lock.unlock()
    }

    private static func currentHandler(for request: URLRequest) -> Stub? {
        lock.lock()
        let handler = handler
        lock.unlock()
        return handler?(request)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.record(request)
        guard let stub = Self.currentHandler(for: request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        if stub.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + stub.delay) { [weak self] in
                guard let self, !self.isStopped else { return }
                self.deliver(stub)
            }
        } else {
            deliver(stub)
        }
    }

    override func stopLoading() {
        stateLock.lock()
        stopped = true
        stateLock.unlock()
    }

    private var isStopped: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopped
    }

    private func deliver(_ stub: Stub) {
        if let error = stub.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: stub.status,
                                             httpVersion: "HTTP/1.1", headerFields: stub.headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !stub.data.isEmpty {
            client?.urlProtocol(self, didLoad: stub.data)
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

private enum NetworkFixtures {
    static let expectedUserAgent = "AppNotes/\(AppVersion.current) (macOS; App updates)"

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NetworkStubURLProtocol.self]
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration)
    }

    static func makeQueue() -> AppleRequestQueue {
        AppleRequestQueue(spacing: 0, cooldownURL: nil)
    }

    static func json(_ object: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: object, options: [])
    }

    static func queryItems(for request: URLRequest) -> [URLQueryItem] {
        URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
    }

    static func queryValue(_ name: String, in request: URLRequest) -> String? {
        queryItems(for: request).first { $0.name == name }?.value
    }

    static func macPageHTML(id: String = "123",
                            platform: String? = "mac",
                            mostRecentVersion: [String: Any]? = ["items": [["primarySubtitle": "版本 3.3"]]],
                            scriptID: String = "serialized-server-data",
                            rawJSON: String? = nil,
                            includeScript: Bool = true) -> String {
        guard includeScript else { return "<html><body>no script</body></html>" }
        let script: String
        if let rawJSON {
            script = rawJSON
        } else {
            var intent: [String: Any] = ["id": id]
            if let platform { intent["platform"] = platform }
            var pageData: [String: Any] = ["shelfMapping": [String: Any]()]
            if let mostRecentVersion {
                pageData["shelfMapping"] = ["mostRecentVersion": mostRecentVersion]
            }
            let root: [String: Any] = ["data": [["intent": intent, "data": pageData]]]
            script = String(decoding: json(root), as: UTF8.self)
        }
        return "<html><body><script id=\"\(scriptID)\" type=\"application/json\">\(script)</script></body></html>"
    }

    static func sessionConfiguration(from value: Any, property: String) -> URLSessionConfiguration? {
        let mirror = Mirror(reflecting: value)
        for child in mirror.children where child.label == property {
            return (child.value as? URLSession)?.configuration
        }
        return nil
    }
}

@main
struct UpdateNetworkTests {
    static func main() async throws {
        try await testAppStoreLookup()
        try await testAppStoreLookupMatches()
        try await testAppStoreErrors()
        try await testMacStorefrontVersion()
        try await testSparkleFeedClient()
        testDefaultSessionConfiguration()
        print("Passed: App Store batch lookup/platform flags/Mac storefront version fallback/rate-limit/error mapping/default session, Sparkle feed validation/size/errors/cache policy, all offline via URLProtocol stubs.")
    }

    private static func macPage(id: String = "123", platform: String? = "mac",
                                title: String? = "版本 3.3", shelves: [String]? = nil,
                                rawJSON: String? = nil, includeScript: Bool = true) -> String {
        if let rawJSON {
            return NetworkFixtures.macPageHTML(id: id, platform: platform, mostRecentVersion: nil,
                                               rawJSON: rawJSON, includeScript: includeScript)
        }
        let mostRecent: [String: Any]?
        if title != nil || shelves != nil {
            var value: [String: Any] = [:]
            if let title { value["items"] = [["primarySubtitle": title]] }
            if let shelves {
                value["seeAllAction"] = ["pageData": ["shelves": [
                    ["items": shelves.map { ["primarySubtitle": $0] }],
                ]]]
            }
            mostRecent = value
        } else {
            mostRecent = nil
        }
        return NetworkFixtures.macPageHTML(id: id, platform: platform,
                                           mostRecentVersion: mostRecent,
                                           includeScript: includeScript)
    }

    private static func testAppStoreLookup() async throws {
        let session = NetworkFixtures.makeSession()
        defer { session.invalidateAndCancel() }
        let queue = NetworkFixtures.makeQueue()
        let client = AppStoreUpdateClient(session: session, requestQueue: queue)

        let response = NetworkFixtures.json([
            "results": [
                ["trackId": 123, "version": " 2.0.1 ", "kind": "mac-software"],
                ["trackId": 456, "version": "3.0", "kind": "software"],
                ["trackId": 555, "version": "4.0", "kind": "iPad"],
                ["trackId": 556, "version": "   ", "kind": "mac-software"],
                ["trackId": 557, "version": "5.1", "kind": "Mac-Software"],
                ["trackId": 558, "version": "6.0"],
                ["trackId": 999, "version": "9.9", "kind": ""],
                ["trackId": 789, "version": "7.0", "kind": "mac-software"],
            ],
        ])
        NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 200, data: response) }
        let versions = try await client.lookup(ids: [0, -5, 123, 456, 123, 555, 556, 557, 558, 999], country: "CN")
        precondition(versions == [123: "2.0.1", 456: "3.0", 557: "5.1", 558: "6.0", 999: "9.9"])

        var requests = NetworkStubURLProtocol.snapshotRequests()
        precondition(requests.count == 1)
        let request = requests[0]
        let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
        precondition(components?.scheme == "https")
        precondition(components?.host == "itunes.apple.com")
        precondition(components?.path == "/lookup")
        precondition(NetworkFixtures.queryValue("id", in: request) == "123,456,555,556,557,558,999")
        precondition(NetworkFixtures.queryValue("entity", in: request) == "macSoftware")
        precondition(NetworkFixtures.queryValue("country", in: request) == "cn")
        precondition(NetworkFixtures.queryValue("lang", in: request) == "en_us")
        if let method = request.httpMethod {
            precondition(method == "GET")
        }

        // More than 10 unique positive IDs are truncated to the first 10 in order.
        NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 200, data: NetworkFixtures.json(["results": []])) }
        let truncated = try await client.lookup(ids: Array(1...12), country: "us")
        precondition(truncated.isEmpty)
        requests = NetworkStubURLProtocol.snapshotRequests()
        precondition(requests.count == 1)
        precondition(NetworkFixtures.queryValue("id", in: requests[0]) == "1,2,3,4,5,6,7,8,9,10")

        // Empty or non-positive IDs never perform a request.
        NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 500) }
        let empty = try await client.lookup(ids: [], country: "us")
        let negative = try await client.lookup(ids: [0, -1, -99], country: "us")
        precondition(empty.isEmpty && negative.isEmpty)
        precondition(NetworkStubURLProtocol.snapshotRequests().isEmpty)

        // Country normalization: only lowercase 2 ASCII letters are accepted.
        let cases: [(String, String)] = [
            ("CN", "cn"), (" us ", "us"), ("fr", "fr"), ("zh", "zh"),
            ("USA", "us"), ("12", "us"), ("c", "us"), ("", "us"), ("en-US", "us"), ("éé", "us"),
        ]
        for (input, expected) in cases {
            NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 200, data: NetworkFixtures.json(["results": []])) }
            _ = try await client.lookup(ids: [42], country: input)
            let sent = NetworkStubURLProtocol.snapshotRequests()
            precondition(sent.count == 1, "Expected one request for country \(input)")
            precondition(NetworkFixtures.queryValue("country", in: sent[0]) == expected,
                         "Country \(input) normalized to \(NetworkFixtures.queryValue("country", in: sent[0]) ?? "nil")")
        }

        // Malformed JSON or missing fields return an empty dictionary without throwing.
        for payload in [Data("not json".utf8), Data("{}".utf8), NetworkFixtures.json(["results": []]),
                        NetworkFixtures.json(["results": "bad"])] {
            NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 200, data: payload) }
            let result = try await client.lookup(ids: [123], country: "us")
            precondition(result.isEmpty)
        }
        // Non-2xx/non-error 201 still decodes.
        NetworkStubURLProtocol.reset { _ in
            NetworkStubURLProtocol.Stub(status: 201, data: NetworkFixtures.json(["results": [["trackId": 123, "version": "2.1"]]]))
        }
        let created = try await client.lookup(ids: [123], country: "us")
        precondition(created == [123: "2.1"])

        // Cancellation propagates instead of hanging.
        NetworkStubURLProtocol.reset { _ in
            NetworkStubURLProtocol.Stub(status: 200, data: NetworkFixtures.json(["results": []]), delay: 2.0)
        }
        let task = Task { try await client.lookup(ids: [123], country: "us") }
        try? await Task.sleep(for: .milliseconds(150))
        task.cancel()
        let cancelStart = Date()
        do {
            _ = try await task.value
            preconditionFailure("Cancelled lookup must throw")
        } catch {
            // Expected: CancellationError or URLError.cancelled depending on URLSession propagation.
        }
        precondition(Date().timeIntervalSince(cancelStart) < 1.5, "Cancellation did not finish promptly")
        try? await Task.sleep(for: .milliseconds(100))
    }

    private static func testAppStoreErrors() async throws {
        let session = NetworkFixtures.makeSession()
        defer { session.invalidateAndCancel() }
        let queue = NetworkFixtures.makeQueue()
        let client = AppStoreUpdateClient(session: session, requestQueue: queue)

        // 429 maps to AppleRequestError.rateLimited and cools down the shared queue.
        NetworkStubURLProtocol.reset { _ in
            NetworkStubURLProtocol.Stub(status: 429, data: Data(), headers: ["Retry-After": "120"])
        }
        do {
            _ = try await client.lookup(ids: [123], country: "us")
            preconditionFailure("429 must throw")
        } catch AppleRequestError.rateLimited(let retry) {
            precondition(abs(retry.timeIntervalSinceNow - 120) < 5, "Unexpected retry date: \(retry)")
        } catch {
            preconditionFailure("Expected rateLimited, got \(error)")
        }
        precondition(NetworkStubURLProtocol.snapshotRequests().count == 1)

        // Queue cooldown suppresses the next request without calling URLSession again.
        do {
            _ = try await client.lookup(ids: [123], country: "us")
            preconditionFailure("Cooldown must throw")
        } catch AppleRequestError.rateLimited {
        } catch {
            preconditionFailure("Expected rateLimited from cooldown, got \(error)")
        }
        precondition(NetworkStubURLProtocol.snapshotRequests().count == 1)

        // 429 without Retry-After falls back to the queue's default 60s window.
        let secondQueue = NetworkFixtures.makeQueue()
        let secondClient = AppStoreUpdateClient(session: session, requestQueue: secondQueue)
        NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 429, data: Data()) }
        do {
            _ = try await secondClient.lookup(ids: [123], country: "us")
            preconditionFailure("429 without header must throw")
        } catch AppleRequestError.rateLimited(let retry) {
            precondition(abs(retry.timeIntervalSinceNow - 60) < 5, "Unexpected fallback retry date: \(retry)")
        } catch {
            preconditionFailure("Expected rateLimited, got \(error)")
        }

        // Non-2xx responses throw UpdateNetworkError.invalidResponse.
        let thirdQueue = NetworkFixtures.makeQueue()
        let thirdClient = AppStoreUpdateClient(session: session, requestQueue: thirdQueue)
        for status in [404, 500, 503] {
            NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: status, data: Data()) }
            do {
                _ = try await thirdClient.lookup(ids: [123], country: "us")
                preconditionFailure("Status \(status) must throw")
            } catch UpdateNetworkError.invalidResponse {
            } catch {
                preconditionFailure("Expected invalidResponse for \(status), got \(error)")
            }
        }

        // 5,000,000 bytes is allowed through the size gate (decode fails -> empty); 5,000,001 throws.
        NetworkStubURLProtocol.reset { _ in
            NetworkStubURLProtocol.Stub(status: 200, data: Data(count: 5_000_000))
        }
        let atLimit = try await thirdClient.lookup(ids: [123], country: "us")
        precondition(atLimit.isEmpty)
        NetworkStubURLProtocol.reset { _ in
            NetworkStubURLProtocol.Stub(status: 200, data: Data(count: 5_000_001))
        }
        do {
            _ = try await thirdClient.lookup(ids: [123], country: "us")
            preconditionFailure("Oversized response must throw")
        } catch UpdateNetworkError.invalidResponse {
        } catch {
            preconditionFailure("Expected invalidResponse for oversized body, got \(error)")
        }
    }

    private static func testAppStoreLookupMatches() async throws {
        let session = NetworkFixtures.makeSession()
        defer { session.invalidateAndCancel() }
        let client = AppStoreUpdateClient(session: session, requestQueue: NetworkFixtures.makeQueue())
        let response = NetworkFixtures.json([
            "results": [
                ["trackId": 123, "version": " 2.0.1 ", "kind": "mac-software"],
                ["trackId": 456, "version": "3.0", "kind": "software"],
                ["trackId": 457, "version": "3.1", "kind": " Software "],
                ["trackId": 558, "version": "6.0"],
                ["trackId": 999, "version": "9.9", "kind": ""],
                ["trackId": 555, "version": "4.0", "kind": "iPad"],
            ],
        ])
        NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 200, data: response) }
        let matches = try await client.lookupMatches(ids: [123, 456, 457, 558, 999, 555], country: "us")
        precondition(matches[123] == AppStoreLookupMatch(version: "2.0.1", requiresMacPageVerification: false))
        precondition(matches[456] == AppStoreLookupMatch(version: "3.0", requiresMacPageVerification: true))
        precondition(matches[457] == AppStoreLookupMatch(version: "3.1", requiresMacPageVerification: true))
        precondition(matches[558] == AppStoreLookupMatch(version: "6.0", requiresMacPageVerification: false))
        precondition(matches[999] == AppStoreLookupMatch(version: "9.9", requiresMacPageVerification: false))
        precondition(matches[555] == nil)
        precondition(NetworkStubURLProtocol.snapshotRequests().count == 1)

        // lookup keeps returning the flat version dictionary for existing callers.
        NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 200, data: response) }
        let versions = try await client.lookup(ids: [123, 456], country: "us")
        precondition(versions == [123: "2.0.1", 456: "3.0"])
    }

    private static func testMacStorefrontVersion() async throws {
        let session = NetworkFixtures.makeSession()
        defer { session.invalidateAndCancel() }
        let client = AppStoreUpdateClient(session: session, requestQueue: NetworkFixtures.makeQueue())
        let validHTML = macPage()

        // 1) /us page returns a wrong-intent landing page; fallback /cn page returns the Mac version.
        NetworkStubURLProtocol.reset { request in
            let path = request.url!.path
            if path == "/us/app/id123" {
                let landing = macPage(id: "999", platform: "iphone")
                return NetworkStubURLProtocol.Stub(status: 200, data: Data(landing.utf8))
            }
            if path == "/cn/app/id123" {
                return NetworkStubURLProtocol.Stub(status: 200, data: Data(validHTML.utf8))
            }
            return NetworkStubURLProtocol.Stub(status: 404)
        }
        let version = try await client.macVersion(id: 123, country: "US")
        precondition(version == "3.3")
        var requests = NetworkStubURLProtocol.snapshotRequests()
        precondition(requests.count == 2)
        var components = URLComponents(url: requests[0].url!, resolvingAgainstBaseURL: false)
        precondition(components?.scheme == "https" && components?.host == "apps.apple.com")
        precondition(components?.path == "/us/app/id123")
        precondition(NetworkFixtures.queryValue("platform", in: requests[0]) == "mac")
        components = URLComponents(url: requests[1].url!, resolvingAgainstBaseURL: false)
        precondition(components?.path == "/cn/app/id123")
        precondition(NetworkFixtures.queryValue("platform", in: requests[1]) == "mac")
        if let method = requests[0].httpMethod { precondition(method == "GET") }

        // 2) Dedup fallback [country, cn, us]: us tries us+cn, cn tries cn+us; all failing returns nil.
        NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 404) }
        let missingUS = try await client.macVersion(id: 123, country: "us")
        precondition(missingUS == nil)
        requests = NetworkStubURLProtocol.snapshotRequests()
        precondition(requests.map { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.path ?? "" }
            == ["/us/app/id123", "/cn/app/id123"])

        NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 404) }
        let missingCN = try await client.macVersion(id: 123, country: "cn")
        precondition(missingCN == nil)
        requests = NetworkStubURLProtocol.snapshotRequests()
        precondition(requests.map { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.path ?? "" }
            == ["/cn/app/id123", "/us/app/id123"])

        // 3) First region failures (404/500/transport) fall back to the next region.
        let firstRegionFailures = [
            NetworkStubURLProtocol.Stub(status: 404),
            NetworkStubURLProtocol.Stub(status: 500),
            NetworkStubURLProtocol.Stub(status: 200, data: Data(), error: URLError(.cannotConnectToHost)),
        ]
        for failure in firstRegionFailures {
            NetworkStubURLProtocol.reset { request in
                if request.url!.path.hasPrefix("/us/") { return failure }
                return NetworkStubURLProtocol.Stub(status: 200, data: Data(validHTML.utf8))
            }
            let fallbackVersion = try await client.macVersion(id: 123, country: "us")
            precondition(fallbackVersion == "3.3")
        }

        // 4) Chinese/English prefix parsing, shelf priority, and items[0] fallback.
        let parseCases: [(String, String, String)] = [
            ("cn", macPage(title: "版本 3.3"), "3.3"),
            ("us", macPage(title: "Version 4.2"), "4.2"),
            ("cn", macPage(title: "版本 3.4", shelves: ["3.3", "3.2"]), "3.3"),
            ("us", macPage(title: "Version 3.4", shelves: ["3.3"]), "3.3"),
        ]
        for (country, html, expected) in parseCases {
            NetworkStubURLProtocol.reset { _ in
                NetworkStubURLProtocol.Stub(status: 200, data: Data(html.utf8))
            }
            let parsed = try await client.macVersion(id: 123, country: country)
            precondition(parsed == expected, "Expected \(expected) for \(country)")
        }

        // 5) Wrong id/platform, missing mostRecentVersion, malformed JSON or script -> fail-closed.
        let invalidPages = [
            macPage(id: "999"),
            macPage(platform: "iphone"),
            macPage(platform: nil),
            macPage(title: nil, shelves: nil),
            macPage(title: ""),
            macPage(title: "版本历史记录"),
            macPage(rawJSON: "{broken"),
            macPage(includeScript: false),
            "<html><body>unexpected</body></html>",
        ]
        for html in invalidPages {
            NetworkStubURLProtocol.reset { _ in
                NetworkStubURLProtocol.Stub(status: 200, data: Data(html.utf8))
            }
            let result = try await client.macVersion(id: 123, country: "cn")
            precondition(result == nil, "Unexpected version \(result ?? "nil") for invalid page")
        }

        // 6) 429 maps to rateLimited, stops region fallback and cools down the shared queue.
        let limitedClient = AppStoreUpdateClient(session: session, requestQueue: NetworkFixtures.makeQueue())
        NetworkStubURLProtocol.reset { _ in
            NetworkStubURLProtocol.Stub(status: 429, data: Data(), headers: ["Retry-After": "120"])
        }
        do {
            _ = try await limitedClient.macVersion(id: 123, country: "cn")
            preconditionFailure("429 must throw")
        } catch AppleRequestError.rateLimited(let retry) {
            precondition(abs(retry.timeIntervalSinceNow - 120) < 5, "Unexpected retry date: \(retry)")
        } catch {
            preconditionFailure("Expected rateLimited, got \(error)")
        }
        precondition(NetworkStubURLProtocol.snapshotRequests().count == 1)
        do {
            _ = try await limitedClient.macVersion(id: 123, country: "cn")
            preconditionFailure("Cooldown must throw")
        } catch AppleRequestError.rateLimited {
        } catch {
            preconditionFailure("Expected rateLimited from cooldown, got \(error)")
        }
        precondition(NetworkStubURLProtocol.snapshotRequests().count == 1)

        // 7) Cancellation propagates instead of hanging.
        NetworkStubURLProtocol.reset { _ in
            NetworkStubURLProtocol.Stub(status: 200, data: Data(validHTML.utf8), delay: 2.0)
        }
        let cancelTask = Task { try await client.macVersion(id: 123, country: "cn") }
        try? await Task.sleep(for: .milliseconds(150))
        cancelTask.cancel()
        let cancelStart = Date()
        do {
            _ = try await cancelTask.value
            preconditionFailure("Cancelled macVersion must throw")
        } catch {
            // Expected: CancellationError or URLError.cancelled depending on URLSession propagation.
        }
        precondition(Date().timeIntervalSince(cancelStart) < 1.5, "Cancellation did not finish promptly")
        try? await Task.sleep(for: .milliseconds(100))
    }

    private static func testSparkleFeedClient() async throws {
        let session = NetworkFixtures.makeSession()
        defer { session.invalidateAndCancel() }
        let client = SparkleFeedClient(session: session)
        precondition(SparkleFeedClient.maxFeedBytes == 2_000_000)

        // Non-http(s) URLs are rejected without any network request.
        NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 200, data: Data("x".utf8)) }
        for url in [URL(string: "ftp://www.iina.io/appcast.xml")!, URL(fileURLWithPath: "/tmp/appcast.xml")] {
            do {
                _ = try await client.fetchFeed(url: url)
                preconditionFailure("Expected invalidURL for \(url)")
            } catch UpdateNetworkError.invalidURL {
            } catch {
                preconditionFailure("Expected invalidURL, got \(error)")
            }
        }
        precondition(NetworkStubURLProtocol.snapshotRequests().isEmpty)

        // Successful fetch preserves cache policy and User-Agent headers.
        let feedURL = URL(string: "https://www.iina.io/appcast.xml")!
        let payload = Data("<rss version=\"2.0\"><channel></channel></rss>".utf8)
        NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 200, data: payload) }
        let data = try await client.fetchFeed(url: feedURL)
        precondition(data == payload)
        let requests = NetworkStubURLProtocol.snapshotRequests()
        precondition(requests.count == 1)
        precondition(requests[0].url == feedURL)
        precondition(requests[0].cachePolicy == .reloadIgnoringLocalCacheData)
        precondition(requests[0].value(forHTTPHeaderField: "User-Agent") == NetworkFixtures.expectedUserAgent)

        // Response size boundary: exactly 2MB allowed, 2MB + 1 byte throws .tooLarge.
        NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 200, data: Data(count: 2_000_000)) }
        let exact = try await client.fetchFeed(url: feedURL)
        precondition(exact.count == 2_000_000)
        NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: 200, data: Data(count: 2_000_001)) }
        do {
            _ = try await client.fetchFeed(url: feedURL)
            preconditionFailure("Oversized feed must throw")
        } catch UpdateNetworkError.tooLarge {
        } catch {
            preconditionFailure("Expected tooLarge, got \(error)")
        }

        // Non-2xx responses throw .invalidResponse.
        for status in [301, 404, 500] {
            NetworkStubURLProtocol.reset { _ in NetworkStubURLProtocol.Stub(status: status, data: Data("x".utf8)) }
            do {
                _ = try await client.fetchFeed(url: feedURL)
                preconditionFailure("Status \(status) must throw")
            } catch UpdateNetworkError.invalidResponse {
            } catch {
                preconditionFailure("Expected invalidResponse for \(status), got \(error)")
            }
        }

        // Transport errors propagate unchanged.
        NetworkStubURLProtocol.reset { _ in
            NetworkStubURLProtocol.Stub(status: 200, data: Data(), error: URLError(.cannotConnectToHost))
        }
        do {
            _ = try await client.fetchFeed(url: feedURL)
            preconditionFailure("Transport error must propagate")
        } catch let error as URLError {
            precondition(error.code == .cannotConnectToHost)
        } catch {
            preconditionFailure("Expected URLError, got \(error)")
        }
    }

    private static func testDefaultSessionConfiguration() {
        let appStoreClient = AppStoreUpdateClient(requestQueue: NetworkFixtures.makeQueue())
        let appStoreSession = NetworkFixtures.sessionConfiguration(from: appStoreClient, property: "defaultSession")
        precondition(appStoreSession?.timeoutIntervalForRequest == 18)
        precondition(appStoreSession?.timeoutIntervalForResource == 30)
        precondition(appStoreSession?.httpAdditionalHeaders?["User-Agent"] as? String == NetworkFixtures.expectedUserAgent)

        let feedClient = SparkleFeedClient()
        let feedSession = NetworkFixtures.sessionConfiguration(from: feedClient, property: "defaultSession")
        precondition(feedSession?.timeoutIntervalForRequest == 15)
        precondition(feedSession?.timeoutIntervalForResource == 25)
        precondition(feedSession?.httpAdditionalHeaders?["User-Agent"] as? String == NetworkFixtures.expectedUserAgent)
    }
}
