import AppKit
import SwiftUI

private final class ReviewDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
}

// Offline client so UIReview never reaches the network or the real description index.
private actor ReviewDescriptionClient: DescriptionLookupLoading {
    func fetchBatch(ids: [Int64], country: String, language: String) async throws -> [DescriptionLookupHit] { [] }
    func fetchBundle(bundleID: String, country: String, language: String) async throws -> DescriptionLookupHit? { nil }
}

// Offline update stubs so UIReview never runs real brew commands, network requests or Caskroom scans.
private actor ReviewUpdateHomebrew: HomebrewProviding {
    private let mappings: [String: HomebrewCaskMapping]
    private let infos: [String: HomebrewCaskInfo]
    private let outdated: [String: HomebrewOutdatedCask]
    private let upgradeResults: [String: HomebrewExecResult]
    private let upgradeDelays: [String: TimeInterval]
    private var recordedUpgradeCalls: [String] = []
    private var recordedCaskInfoCalls: [String] = []

    var upgradeCalls: [String] { recordedUpgradeCalls }
    var caskInfoCalls: [String] { recordedCaskInfoCalls }

    init(mappings: [String: HomebrewCaskMapping] = [:],
         infos: [String: HomebrewCaskInfo] = [:],
         outdated: [String: HomebrewOutdatedCask] = [:],
         upgradeResults: [String: HomebrewExecResult] = [:],
         upgradeDelays: [String: TimeInterval] = [:]) {
        self.mappings = mappings
        self.infos = infos
        self.outdated = outdated
        self.upgradeResults = upgradeResults
        self.upgradeDelays = upgradeDelays
    }

    func caskMappings() async -> [String: HomebrewCaskMapping] { mappings }

    func caskInfo(for token: String) async -> HomebrewCaskInfo? {
        recordedCaskInfoCalls.append(token)
        return infos[token]
    }

    func outdatedCasks() async -> [String: HomebrewOutdatedCask] { outdated }

    func upgrade(token: String) async -> HomebrewExecResult {
        recordedUpgradeCalls.append(token)
        if let delay = upgradeDelays[token], delay > 0 {
            try? await Task.sleep(for: .seconds(delay))
        }
        return upgradeResults[token] ?? HomebrewExecResult(exitCode: 0, stdout: "", stderr: "",
                                                           timedOut: false, outputTruncated: false)
    }
}

private actor ReviewUpdateLookup: AppStoreUpdateLookingUp {
    private let versions: [Int64: String]
    init(versions: [Int64: String] = [:]) { self.versions = versions }
    func lookup(ids: [Int64], country: String) async throws -> [Int64: String] {
        var result: [Int64: String] = [:]
        for id in ids {
            if let version = versions[id] { result[id] = version }
        }
        return result
    }
}

private actor ReviewUpdateAppcast: SparkleFeedFetching {
    private let payloads: [String: Data]
    init(payloads: [String: Data] = [:]) { self.payloads = payloads }
    func fetchFeed(url: URL) async throws -> Data {
        guard let data = payloads[url.absoluteString] else { throw URLError(.badServerResponse) }
        return data
    }
}

private struct UpdatePreviewCanvas<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct UpdateSidebarRowPreview: View {
    let app: AppEntry
    let note: String
    let update: AppUpdateState?

    var body: some View {
        SidebarRow(app: app, note: note, suggestion: nil, result: nil, update: update)
            .padding(.horizontal, 12)
            .frame(width: 380, height: 52, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct UpdateActionsCardPreview: View {
    let apps: [AppEntry]
    @ObservedObject var updates: UpdateStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(apps) { app in
                HStack(spacing: 12) {
                    Text(app.name)
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 150, alignment: .leading)
                    AppUpdateActionsView(app: app, updates: updates, storeURL: nil)
                }
            }
        }
        .padding(16)
        .frame(width: 480, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct UpdateStatusCardPreview: View {
    let apps: [AppEntry]
    @ObservedObject var updates: UpdateStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(apps) { app in
                UpdateStatusView(app: app, updates: updates)
            }
        }
        .padding(16)
        .frame(width: 480, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private final class AppearanceState {
    var colorScheme: ColorScheme?
}

private struct AppearanceProbe: NSViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    let state: AppearanceState

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) { state.colorScheme = colorScheme }
}

private struct AppearanceFailure: Error, CustomStringConvertible {
    let description: String
}

private final class ScanCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() {
        lock.lock()
        value += 1
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func reset() {
        lock.lock()
        value = 0
        lock.unlock()
    }
}

private struct BottomBarControls {
    let table: NSTableView
    let fetch: NSButton
    let refresh: NSButton
    let tableFrame: NSRect
    let fetchFrame: NSRect
    let refreshFrame: NSRect
    let fetchEnabled: Bool
    let refreshEnabled: Bool
}

private struct BottomBarSnapshot {
    let image: NSBitmapImageRep
    let controls: BottomBarControls
    let fetchPixels: [UInt8]
    let refreshPixels: [UInt8]
    let statusInk: Int
}

/// Instantiates the shared search components (new SearchField signature, scope menu, highlight,
/// description snippet, result subtitle and empty states) for visual/compile coverage.
private struct SearchComponentsPreview: View {
    @EnvironmentObject private var preferences: AppPreferences
    let apps: [AppEntry]
    @ObservedObject var index: DescriptionIndex
    @ObservedObject var prefetcher: DescriptionPrefetcher

    private var descriptionResult: SearchResult? {
        let text = "支持 OCR 文字识别与团队协作"
        let document = SearchDocument(app: apps[1], note: "", description: text,
                                      normalizedDescription: SearchEngine.normalize(text))
        return SearchEngine.search([document], query: "OCR", scope: .all).first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SearchField(text: .constant("OCR"), prompt: preferences.text("search.placeholder"),
                        scope: .constant(.description), index: index, prefetcher: prefetcher)
            SearchField(text: .constant(""), prompt: preferences.text("search.placeholder"),
                        scope: .constant(.all), index: index, prefetcher: prefetcher)
            HighlightedText("支持 OCR 文字识别与团队协作", terms: ["OCR"], font: .callout)
                .lineLimit(1)
            DescriptionSnippetLabel(snippet: "…支持 OCR 文字识别与团队协作…", terms: ["OCR"])
            if let result = descriptionResult {
                VStack(alignment: .leading, spacing: 4) {
                    HighlightedText(result.app.name, terms: result.matchedName ? result.nameMatchedTerms : [])
                    SearchResultSubtitle(result: result, note: "")
                }
            }
            SearchEmptyStateView(scope: .description, apps: apps, index: index, prefetcher: prefetcher,
                                 compact: true, onResetScope: {})
            SearchEmptyStateView(scope: .all, apps: apps, index: index, prefetcher: prefetcher,
                                 compact: true, onResetScope: {})
        }
        .padding(20)
        .frame(width: 560, height: 460, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

@main
struct UIReview {
    static func main() {
        let app = NSApplication.shared
        let delegate = ReviewDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}

private final class ReviewDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            do {
                try await review()
                NSApp.terminate(nil)
            } catch {
                fputs("UI review failed: \(error)\n", stderr)
                exit(1)
            }
        }
    }

    @MainActor private func review() async throws {
        let output = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("appnotes-ui-review")
        let dataDirectory = output.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        let preferences = AppPreferences(defaults: ReviewDefaults(suiteName: "AppNotes.UIReview")!)
        let appearanceStates = Dictionary(uniqueKeysWithValues:
            ["manager", "settings", "search", "hud", "suggestion", "reminders", "watches"].map { ($0, AppearanceState()) })
        let notes = NotesStore(directory: dataDirectory)
        let suggestions = SuggestionStore(directory: dataDirectory)
        let detailsStore = AppDetailsStore(directory: dataDirectory, loader: FixtureDetailsLoader())
        let categories = CustomCategoryStore(directory: dataDirectory)
        let imports = ManualImportStore(directory: dataDirectory)
        let priceFixture = PriceFixtures.state()
        try JSONEncoder().encode(priceFixture).write(to: dataDirectory.appendingPathComponent("price-monitoring.json"))
        let monitor = PriceMonitorStore(directory: dataDirectory, loader: FixturePriceLoader())
        let reminderNavigation = MonitorNavigation()
        reminderNavigation.showReminders()
        let watchNavigation = MonitorNavigation()
        watchNavigation.showWatches(priceFixture.watches[0].id)
        let network = categories.create(name: "翻墙")!
        _ = categories.create(name: "设计与创作")
        let apps = [
            AppEntry(path: "/System/Applications/Notes.app", name: "Notes", bundleID: "com.apple.Notes",
                     version: "4.12", appStoreID: nil, storefrontCountryCode: nil),
            AppEntry(path: "/Applications/Pages.app", name: "Pages", bundleID: "com.apple.iWork.Pages",
                     version: "14.4", appStoreID: 409201541, storefrontCountryCode: "us"),
            AppEntry(path: "/Applications/Visual Studio Code.app", name: "Visual Studio Code — Development Workspace",
                     bundleID: "com.microsoft.VSCode", version: "1.100", appStoreID: nil, storefrontCountryCode: nil),
            AppEntry(path: "/Applications/Shadowrocket.app", name: "Shadowrocket", bundleID: "test.shadowrocket",
                     version: "1.0", appStoreID: nil, storefrontCountryCode: nil),
            AppEntry(path: "/Applications/Egern.app", name: "Egern", bundleID: "test.egern",
                     version: "1.0", appStoreID: nil, storefrontCountryCode: nil)
        ]
        let library = AppLibrary(apps: apps)
        // Keep description search and prefetching isolated in a temp directory with an offline client.
        let descriptionIndex = DescriptionIndex(directory: dataDirectory.appendingPathComponent("search-descriptions"))
        let descriptionPrefetcher = DescriptionPrefetcher(index: descriptionIndex, preferences: preferences,
                                                          client: ReviewDescriptionClient(),
                                                          appsProvider: { apps }, now: Date.init)
        let reviewUpdateStore = makeIsolatedUpdateStore(directory: dataDirectory.appendingPathComponent("update-store"))
        let seedDate = Date()
        precondition(descriptionIndex.upsert(identity: "track:409201541", trackId: 409201541,
                                             bundleID: "com.apple.iWork.Pages", country: "us", language: "en",
                                             description: "Create beautiful documents, OCR text recognition, and collaborate with your team.",
                                             fetchedAt: seedDate))
        precondition(descriptionIndex.upsert(identity: "track:409201541", trackId: 409201541,
                                             bundleID: "com.apple.iWork.Pages", country: "us", language: "zh-Hans",
                                             description: "创建精美文档，支持 OCR 文字识别与团队协作。",
                                             fetchedAt: seedDate))
        categories.setMembership(apps[3], in: network, included: true)
        categories.setMembership(apps[4], in: network, included: true)
        let originalNote = "项目灵感与日常记录。\nCapture ideas, checklists, and things worth remembering.\n⌘N — 新建备忘录"
        notes.set(originalNote, for: apps[0].path)
        notes.flush()
        suggestions.set(AppSuggestion(text: "Create beautiful documents and collaborate with your team.",
                                      source: "appstore", title: "Pages", seller: "Apple", score: 1,
                                      appStoreID: 409201541), for: apps[1].path)
        suggestions.flush()
        if CommandLine.arguments.contains("--bottom-bar-only") {
            NSApp.activate(ignoringOtherApps: true)
            let scanCounter = ScanCounter()
            let bottomBarLibrary = AppLibrary(apps: apps, scanner: {
                scanCounter.increment()
                Thread.sleep(forTimeInterval: 0.5)
                return apps
            })
            for (language, appearance) in [(AppLanguage.chinese, AppAppearance.light),
                                           (AppLanguage.english, AppAppearance.light),
                                           (AppLanguage.chinese, AppAppearance.dark),
                                           (AppLanguage.english, AppAppearance.dark)] {
                preferences.language = language
                preferences.appearance = appearance
                NSApp.appearance = appearance.nativeAppearance
                let barWindow = window(AppRoot(preferences: preferences) {
                    ManagerView(store: notes, suggestionStore: suggestions, library: bottomBarLibrary,
                                detailsStore: detailsStore, categoryStore: categories, imports: imports,
                                monitor: monitor, monitorNavigation: MonitorNavigation(),
                                descriptionIndex: descriptionIndex, descriptionPrefetcher: descriptionPrefetcher,
                                updateStore: reviewUpdateStore,
                                onSettings: {}, onSearch: {})
                }, size: NSSize(width: 1080, height: 700), manager: true)
                barWindow.makeKeyAndOrderFront(nil)
                try await verifyBottomBarRefresh(window: barWindow, library: bottomBarLibrary,
                                                 counter: scanCounter, apps: apps, output: output,
                                                 context: "\(language.rawValue)-\(appearance.rawValue)")
                barWindow.close()
            }
            preferences.appearance = .system
            NSApp.appearance = nil
            print("Passed bottom bar-only UI review: refresh keeps layout and control pixels stable while disabled, shows inline feedback and ignores repeat clicks.")
            print("Review images: \(output.path)")
            return
        }
        if CommandLine.arguments.contains("--search-only") {
            NSApp.activate(ignoringOtherApps: true)
            preferences.language = .english
            let managerWindow = window(AppRoot(preferences: preferences) {
                ManagerView(store: notes, suggestionStore: suggestions, library: library, detailsStore: detailsStore,
                            categoryStore: categories, imports: imports, monitor: monitor,
                            monitorNavigation: MonitorNavigation(),
                            descriptionIndex: descriptionIndex, descriptionPrefetcher: descriptionPrefetcher,
                            updateStore: reviewUpdateStore,
                            onSettings: {}, onSearch: {})
            }, size: NSSize(width: 1080, height: 700), manager: true)
            try await verifySearchFlow(window: managerWindow, preferences: preferences, index: descriptionIndex,
                                       notes: notes, apps: apps)
            for language in [AppLanguage.english, .chinese] {
                preferences.language = language
                for appearance in [AppAppearance.light, .dark] {
                    preferences.appearance = appearance
                    NSApp.appearance = appearance.nativeAppearance
                    let previewWindow = window(AppRoot(preferences: preferences) {
                        SearchComponentsPreview(apps: apps, index: descriptionIndex, prefetcher: descriptionPrefetcher)
                    }, size: NSSize(width: 560, height: 460))
                    previewWindow.makeKeyAndOrderFront(nil)
                    try await Task.sleep(for: .milliseconds(200))
                    let view = previewWindow.contentView!
                    view.layoutSubtreeIfNeeded()
                    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    try bitmap.representation(using: .png, properties: [:])!.write(
                        to: output.appendingPathComponent("search-components-\(language.rawValue)-\(appearance.rawValue).png"))
                    previewWindow.close()
                }
            }
            preferences.appearance = .system
            NSApp.appearance = nil
            print("Passed search-only UI review: isolated manager description search + search component renders.")
            print("Review images: \(output.path)")
            return
        }
        if CommandLine.arguments.contains("--sidebar-only") {
            NSApp.activate(ignoringOtherApps: true)
            for language in [AppLanguage.chinese, .english] {
                preferences.language = language
                for appearance in [AppAppearance.light, .dark] {
                    preferences.appearance = appearance
                    NSApp.appearance = appearance.nativeAppearance
                    let sidebarWindow = window(AppRoot(preferences: preferences) {
                        ManagerView(store: notes, suggestionStore: suggestions, library: library, detailsStore: detailsStore,
                                    categoryStore: categories, imports: imports, monitor: monitor,
                                    monitorNavigation: MonitorNavigation(),
                                    descriptionIndex: descriptionIndex, descriptionPrefetcher: descriptionPrefetcher,
                                    updateStore: reviewUpdateStore,
                                    onSettings: {}, onSearch: {})
                    }, size: NSSize(width: 1080, height: 700), manager: true)
                    sidebarWindow.makeKeyAndOrderFront(nil)
                    try await Task.sleep(for: .milliseconds(400))
                    let view = sidebarWindow.contentView!
                    view.layoutSubtreeIfNeeded()
                    let imageURL = output.appendingPathComponent("sidebar-\(language.rawValue)-\(appearance.rawValue).png")
                    try captureWindow(sidebarWindow, to: imageURL)
                    let sidebarOutlines = nativeViews(in: view, as: NSOutlineView.self).filter {
                        $0.convert($0.bounds, to: view).minX < 1 && $0.numberOfRows == 15
                    }
                    guard let sidebar = sidebarOutlines.first,
                          let rep = NSBitmapImageRep(data: try Data(contentsOf: imageURL)) else {
                        throw AppearanceFailure(description: "sidebar outline or captured image missing for \(language.rawValue)-\(appearance.rawValue)")
                    }
                    try verifySidebarStyle(rep: rep, outline: sidebar, view: view,
                                           context: "\(language.rawValue)-\(appearance.rawValue)")
                    if language == .chinese && appearance == .light {
                        try await verifySidebarInteractions(window: sidebarWindow, outline: sidebar)
                    }
                    sidebarWindow.close()
                }
            }
            preferences.appearance = .system
            NSApp.appearance = nil
            print("Passed sidebar-only UI review: bilingual light/dark sidebar renders.")
            print("Review images: \(output.path)")
            return
        }
        if CommandLine.arguments.contains("--update-only") {
            try await verifyUpdateFlow(preferences: preferences, dataDirectory: dataDirectory, output: output)
            preferences.appearance = .system
            NSApp.appearance = nil
            return
        }
        let windows: [(String, NSWindow)] = [
            ("manager", window(AppRoot(preferences: preferences) {
                ManagerView(store: notes, suggestionStore: suggestions, library: library, detailsStore: detailsStore, categoryStore: categories,
                            imports: imports, monitor: monitor, monitorNavigation: MonitorNavigation(),
                            descriptionIndex: descriptionIndex, descriptionPrefetcher: descriptionPrefetcher,
                            updateStore: reviewUpdateStore,
                            onSettings: {}, onSearch: {})
                    .background(AppearanceProbe(state: appearanceStates["manager"]!))
            }, size: NSSize(width: 1080, height: 700), manager: true)),
            ("settings", window(AppRoot(preferences: preferences) {
                SettingsView(monitor: monitor, descriptionIndex: descriptionIndex,
                             descriptionPrefetcher: descriptionPrefetcher, library: library)
                    .background(AppearanceProbe(state: appearanceStates["settings"]!))
            }, size: NSSize(width: 520, height: 620))),
            ("search", window(AppRoot(preferences: preferences) {
                SearchOverlayView(store: notes, library: library, onClose: {},
                                  descriptionIndex: descriptionIndex, descriptionPrefetcher: descriptionPrefetcher)
                    .background(AppearanceProbe(state: appearanceStates["search"]!))
            }, size: NSSize(width: 580, height: 430), useHostingView: true)),
            ("hud", window(AppRoot(preferences: preferences) {
                HUDView(appName: "Notes", note: originalNote, appPath: apps[0].path)
                    .background(AppearanceProbe(state: appearanceStates["hud"]!))
            }, size: NSSize(width: 390, height: 120), useHostingView: true)),
            ("suggestion", window(AppRoot(preferences: preferences) {
                DetailView(app: apps[1], store: notes, suggestionStore: suggestions, detailsStore: detailsStore, categoryStore: categories, monitor: monitor, updateStore: reviewUpdateStore)
                    .background(AppearanceProbe(state: appearanceStates["suggestion"]!))
            }, size: NSSize(width: 430, height: 780))),
            ("reminders", window(AppRoot(preferences: preferences) {
                ManagerView(store: notes, suggestionStore: suggestions, library: library, detailsStore: detailsStore,
                            categoryStore: categories, imports: imports, monitor: monitor, monitorNavigation: reminderNavigation,
                            descriptionIndex: descriptionIndex, descriptionPrefetcher: descriptionPrefetcher,
                            updateStore: reviewUpdateStore,
                            onSettings: {}, onSearch: {})
                    .background(AppearanceProbe(state: appearanceStates["reminders"]!))
            }, size: NSSize(width: 1080, height: 700), manager: true)),
            ("watches", window(AppRoot(preferences: preferences) {
                ManagerView(store: notes, suggestionStore: suggestions, library: library, detailsStore: detailsStore,
                            categoryStore: categories, imports: imports, monitor: monitor, monitorNavigation: watchNavigation,
                            descriptionIndex: descriptionIndex, descriptionPrefetcher: descriptionPrefetcher,
                            updateStore: reviewUpdateStore,
                            onSettings: {}, onSearch: {})
                    .background(AppearanceProbe(state: appearanceStates["watches"]!))
            }, size: NSSize(width: 880, height: 580), manager: true))
        ]
        // Reuse these windows through every switch to exercise live observation, not just initial rendering.
        NSApp.activate(ignoringOtherApps: true)
        if !CommandLine.arguments.contains("--appearance-only") {
            let emptyMonitor = PriceMonitorStore(directory: dataDirectory.appendingPathComponent("empty"), loader: FixturePriceLoader())
            for language in [AppLanguage.english, .chinese] {
                preferences.language = language
                for appearance in [AppAppearance.dark, .light] {
                    preferences.appearance = appearance
                    NSApp.appearance = appearance.nativeAppearance
                    for size in [NSSize(width: 1080, height: 700), NSSize(width: 880, height: 580)] {
                        for (name, fixture) in [("populated", monitor), ("empty", emptyMonitor)] {
                            let layoutWindow = window(AppRoot(preferences: preferences) {
                                ManagerView(store: notes, suggestionStore: suggestions, library: library, detailsStore: detailsStore,
                                            categoryStore: categories, imports: imports, monitor: fixture,
                                            monitorNavigation: MonitorNavigation(),
                                            descriptionIndex: descriptionIndex, descriptionPrefetcher: descriptionPrefetcher,
                                            updateStore: reviewUpdateStore,
                                            onSettings: {}, onSearch: {})
                            }, size: size, manager: true)
                            let scenario = "\(name)-\(language.rawValue)-\(appearance.rawValue)-\(Int(size.width))"
                            try await verifyWindowLayout(window: layoutWindow, scenario: scenario,
                                                         populated: name == "populated", output: output)
                            layoutWindow.close()
                        }
                    }
                }
            }
            // Layout clicks select fixture events; restore unread state for the behavioral checks below.
            await monitor.markRead(Set(priceFixture.events.filter(\.isUnread).map(\.id)), read: false)
            if CommandLine.arguments.contains("--window-layout-only") { return }
        }
        if !CommandLine.arguments.contains("--appearance-only") {
            try await verifySearchFlow(window: windows[0].1, preferences: preferences, index: descriptionIndex,
                                       notes: notes, apps: apps)
        }
        if !CommandLine.arguments.contains("--appearance-only") {
            try await verifyCategoryFlow(window: windows[0].1, store: categories, apps: apps)
        }
        if !CommandLine.arguments.contains("--appearance-only") {
            try await verifyMonitorFlow(window: windows.first { $0.0 == "reminders" }!.1,
                                        monitor: monitor, navigation: reminderNavigation)
            try await verifyWatchEditor(window: windows.first { $0.0 == "watches" }!.1, monitor: monitor)
        }
        let languages: [AppLanguage] = CommandLine.arguments.contains("--appearance-only") ? [] : [.chinese, .english]
        for language in languages {
            preferences.language = language
            for appearance in [AppAppearance.light, .dark] {
                preferences.appearance = appearance
                NSApp.appearance = appearance.nativeAppearance
                for (name, window) in windows {
                    window.makeKeyAndOrderFront(nil)
                    try await Task.sleep(nanoseconds: 200_000_000)
                    let view = window.contentView!
                    view.layoutSubtreeIfNeeded()
                    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    let path = output.appendingPathComponent("\(name)-\(language.rawValue)-\(appearance.rawValue).png")
                    try bitmap.representation(using: .png, properties: [:])!.write(to: path)
                    window.orderOut(nil)
                }
                let fixture = try DetailsFixtures.details(language: language.resolvedIdentifier())
                var categoryAppsEditor = CategoryAppsEditor(store: categories, library: library, category: network)
                categoryAppsEditor.descriptionIndex = descriptionIndex
                categoryAppsEditor.descriptionPrefetcher = descriptionPrefetcher
                let cardWindows: [(String, NSWindow)] = [
                    ("watch-editor", window(AppRoot(preferences: preferences) {
                        PriceWatchEditor(monitor: monitor, existing: priceFixture.watches[0])
                    }, size: NSSize(width: 578, height: 550))),
                    ("category-editor", window(AppRoot(preferences: preferences) {
                        CategoryEditor(store: categories, including: apps[3])
                    }, size: NSSize(width: 420, height: 250))),
                    ("category-apps", window(AppRoot(preferences: preferences) {
                        categoryAppsEditor
                    }, size: NSSize(width: 540, height: 560))),
                    ("search-components", window(AppRoot(preferences: preferences) {
                        SearchComponentsPreview(apps: apps, index: descriptionIndex, prefetcher: descriptionPrefetcher)
                    }, size: NSSize(width: 560, height: 460))),
                    ("information", window(AppRoot(preferences: preferences) {
                        AppInformationCard(app: DetailsFixtures.app, details: fixture,
                                           local: LocalAppDetails(copyright: "© 2026 Example Studio"))
                            .padding(24).frame(width: 430, height: 1100, alignment: .top)
                            .background(Color(nsColor: .windowBackgroundColor))
                    }, size: NSSize(width: 430, height: 1100))),
                    ("purchases", window(AppRoot(preferences: preferences) {
                        InAppPurchasesCard(details: fixture, loading: false)
                            .padding(24).frame(width: 430, height: 430, alignment: .top)
                            .background(Color(nsColor: .windowBackgroundColor))
                    }, size: NSSize(width: 430, height: 430))),
                    ("updates", window(AppRoot(preferences: preferences) {
                        AppUpdatesCard(updates: fixture.page?.releaseNotes ?? [], country: fixture.country, loading: false)
                            .padding(24).frame(width: 430, height: 430, alignment: .top)
                            .background(Color(nsColor: .windowBackgroundColor))
                    }, size: NSSize(width: 430, height: 430))),
                    ("unavailable", window(AppRoot(preferences: preferences) {
                        VStack(spacing: 18) {
                            AppIntroductionCard(details: nil, suggestion: nil, loading: false)
                            AppInformationCard(app: apps[2], details: nil, local: LocalAppDetails())
                            InAppPurchasesCard(details: nil, loading: false)
                        }
                        .padding(24).frame(width: 430, height: 760, alignment: .top)
                        .background(Color(nsColor: .windowBackgroundColor))
                    }, size: NSSize(width: 430, height: 760)))
                ]
                for (name, window) in cardWindows {
                    window.makeKeyAndOrderFront(nil)
                    try await Task.sleep(for: .milliseconds(200))
                    let view = window.contentView!
                    view.layoutSubtreeIfNeeded()
                    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    try bitmap.representation(using: .png, properties: [:])!.write(
                        to: output.appendingPathComponent("\(name)-\(language.rawValue)-\(appearance.rawValue).png"))
                    window.close()
                }
                precondition(notes.note(for: apps[0].path) == originalNote)
                precondition(NotesStore(directory: dataDirectory).note(for: apps[0].path) == originalNote)
            }
        }
        // Match production: NSApp owns the override; every window and hosting view inherits it.
        preferences.appearance = .system
        NSApp.appearance = nil
        let systemAppearance = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])!
        for manual in [AppAppearance.dark, .light] {
            preferences.appearance = manual
            NSApp.appearance = manual.nativeAppearance
            try await verifyAppearance(manual.nativeAppearance!.name, windows: windows, states: appearanceStates,
                                       transition: manual.rawValue, output: output)
            preferences.appearance = .system
            NSApp.appearance = nil
            try await verifyAppearance(systemAppearance, windows: windows, states: appearanceStates,
                                       transition: "system-after-\(manual.rawValue)", output: output)
        }
        // Emulate inherited appearance changes inside this test process without changing macOS settings.
        for inherited in [NSAppearance.Name.darkAqua, .aqua] {
            NSApp.appearance = NSAppearance(named: inherited)
            try await verifyAppearance(inherited, windows: windows, states: appearanceStates,
                                       transition: "system-inherited-\(inherited.rawValue)", output: output)
        }
        NSApp.appearance = nil
        try await verifyAppearance(systemAppearance, windows: windows, states: appearanceStates,
                                   transition: "system-restored", output: output)
        let reopenedState = AppearanceState()
        let reopenedWindow = window(AppRoot(preferences: preferences) {
            SettingsView(monitor: monitor, descriptionIndex: descriptionIndex,
                         descriptionPrefetcher: descriptionPrefetcher, library: library)
                .background(AppearanceProbe(state: reopenedState))
        }, size: NSSize(width: 520, height: 620))
        try await verifyAppearance(systemAppearance, windows: [("settings", reopenedWindow)],
                                   states: ["settings": reopenedState], transition: "system-reopened", output: output)
        precondition(notes.note(for: apps[0].path) == originalNote)
        precondition(NotesStore(directory: dataDirectory).note(for: apps[0].path) == originalNote)
        precondition(CustomCategoryStore(directory: dataDirectory).apps(in: network, from: library.apps).count == 2)
        print("Passed: bilingual light/dark renders including free offers, watches at minimum width and watch editor; native/SwiftUI appearance checks, persisted notes and categories unchanged.")
        print("Review images: \(output.path)")
    }

    @MainActor private func makeIsolatedUpdateStore(directory: URL,
                                                    homebrew: any HomebrewProviding = ReviewUpdateHomebrew(),
                                                    lookup: any AppStoreUpdateLookingUp = ReviewUpdateLookup(),
                                                    appcastClient: any SparkleFeedFetching = ReviewUpdateAppcast(),
                                                    metadata: [String: SparkleMetadata] = [:],
                                                    appsProvider: @escaping () -> [AppEntry] = { [] }) -> UpdateStore {
        UpdateStore(directory: directory, homebrew: homebrew, lookup: lookup, appcastClient: appcastClient,
                    appsProvider: appsProvider, requestLibraryRefresh: {},
                    sparkleMetadataReader: { path in
                        metadata[path] ?? SparkleMetadata(feedURL: nil, publicKey: nil, hasSparkleFramework: false)
                    },
                    now: Date.init,
                    osVersion: { OperatingSystemVersion(majorVersion: 14, minorVersion: 2, patchVersion: 0) })
    }

    @MainActor private func verifyUpdateFlow(preferences: AppPreferences, dataDirectory: URL,
                                             output: URL) async throws {
        NSApp.activate(ignoringOtherApps: true)
        let updateOutput = output.appendingPathComponent("update-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: updateOutput, withIntermediateDirectories: true)
        let updatesDirectory = dataDirectory.appendingPathComponent("updates")

        func makeApp(_ path: String, _ name: String, bundleID: String, version: String = "1.0",
                     appStoreID: Int64? = nil, country: String? = nil,
                     origin: AppOrigin = .installed) -> AppEntry {
            AppEntry(path: path, name: name, bundleID: bundleID, version: version,
                     appStoreID: appStoreID, storefrontCountryCode: country, origin: origin)
        }

        let systemApp = makeApp("/System/Applications/UpdateSystem.app", "系统更新", bundleID: "com.apple.UpdateSystem")
        let manualApp = makeApp("/Applications/UpdateManual.app", "手动应用", bundleID: "test.update.manual",
                                appStoreID: 123456, country: "cn", origin: .manual)
        let storeApp = makeApp("/Applications/UpdateStore.app", "商店应用", bundleID: "test.update.store",
                               appStoreID: 409201541, country: "us")
        let brewApp = makeApp("/Applications/UpdateBrew.app", "Homebrew 应用", bundleID: "test.update.brew")
        let sparkleApp = makeApp("/Applications/UpdateSparkle.app", "Sparkle 应用", bundleID: "test.update.sparkle")
        let websiteApp = makeApp("/Applications/UpdateWebsite.app", "官网应用", bundleID: "test.update.website")
        let phaseSlow = makeApp("/Applications/PhaseSlow.app", "运行中", bundleID: "test.update.slow")
        let phaseOK = makeApp("/Applications/PhaseOK.app", "成功", bundleID: "test.update.ok")
        let phasePerm = makeApp("/Applications/PhasePerm.app", "需权限", bundleID: "test.update.perm")
        let phaseTimeout = makeApp("/Applications/PhaseTimeout.app", "超时", bundleID: "test.update.timeout")
        let phaseMissing = makeApp("/Applications/PhaseMissing.app", "无版本", bundleID: "test.update.missing")
        let phaseFail = makeApp("/Applications/PhaseFail.app", "失败", bundleID: "test.update.fail")
        let phaseInvalid = makeApp("/Applications/PhaseInvalid.app", "无效令牌", bundleID: "test.update.invalid")

        let bundleRoot = dataDirectory.appendingPathComponent("uptodate-bundle", isDirectory: true)
        let bundleURL = bundleRoot.appendingPathComponent("PhaseCurrent.app", isDirectory: true)
        let bundleContents = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleContents, withIntermediateDirectories: true)
        let bundlePlist: [String: Any] = ["CFBundleIdentifier": "test.update.current",
                                          "CFBundleShortVersionString": "3.0"]
        try PropertyListSerialization.data(fromPropertyList: bundlePlist, format: .xml, options: 0)
            .write(to: bundleContents.appendingPathComponent("Info.plist"))
        let upToDateApp = makeApp(bundleURL.path, "已最新", bundleID: "test.update.current")

        var mappings: [String: HomebrewCaskMapping] = [:]
        func register(_ app: AppEntry, token: String) {
            mappings[HomebrewCaskScanner.normalizedPath(app.path)] = HomebrewCaskMapping(
                token: token, installedVersion: app.version ?? "1.0", appPath: app.path,
                caskroomAppPath: "/tmp/caskroom/\(token)/1.0/\((app.path as NSString).lastPathComponent)")
        }
        register(brewApp, token: "demo-cask")
        register(phaseSlow, token: "cask-slow")
        register(phaseOK, token: "cask-ok")
        register(phasePerm, token: "cask-perm")
        register(phaseTimeout, token: "cask-timeout")
        register(phaseMissing, token: "cask-missing")
        register(phaseFail, token: "cask-fail")
        register(phaseInvalid, token: "bad token!")
        register(upToDateApp, token: "cask-uptodate")

        func caskInfo(_ token: String, _ version: String?, homepage: String? = nil) -> HomebrewCaskInfo {
            HomebrewCaskInfo(token: token, version: version, homepage: homepage.flatMap(URL.init(string:)),
                             autoUpdates: false)
        }
        let success = HomebrewExecResult(exitCode: 0, stdout: "installed", stderr: "",
                                         timedOut: false, outputTruncated: false)
        let infos: [String: HomebrewCaskInfo] = [
            "demo-cask": caskInfo("demo-cask", "2.0", homepage: "https://brew.example/demo"),
            "cask-slow": caskInfo("cask-slow", "2.0"),
            "cask-ok": caskInfo("cask-ok", "2.0"),
            "cask-perm": caskInfo("cask-perm", "2.0"),
            "cask-timeout": caskInfo("cask-timeout", "2.0"),
            "cask-fail": caskInfo("cask-fail", "2.0"),
            "cask-uptodate": caskInfo("cask-uptodate", "3.0"),
        ]
        let upgradeResults: [String: HomebrewExecResult] = [
            "cask-slow": success,
            "cask-ok": success,
            "cask-perm": HomebrewExecResult(exitCode: 1, stdout: "",
                                            stderr: "Error: Password required; sudo needed",
                                            timedOut: false, outputTruncated: false),
            "cask-timeout": HomebrewExecResult(exitCode: 1, stdout: "", stderr: "",
                                               timedOut: true, outputTruncated: false),
            "cask-fail": HomebrewExecResult(exitCode: 1, stdout: "",
                                            stderr: "Warning: retrying\nError: boom detail",
                                            timedOut: false, outputTruncated: false),
        ]
        let homebrew = ReviewUpdateHomebrew(mappings: mappings, infos: infos, outdated: [:],
                                            upgradeResults: upgradeResults, upgradeDelays: ["cask-slow": 0.45])

        let feedURL = URL(string: "https://www.iina.io/appcast.xml")!
        let feedData = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.sparkle-project.org/xsd/sparkle-1.0">
        <channel>
        <title>AppNotes Update Review</title>
        <link>https://www.iina.io/download</link>
        <item>
        <sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion>
        <enclosure url="https://www.iina.io/download/IINA.dmg" sparkle:shortVersionString="2.0" sparkle:version="200" type="application/octet-stream" />
        </item>
        </channel>
        </rss>
        """.utf8)
        let metadata: [String: SparkleMetadata] = [
            sparkleApp.path: SparkleMetadata(feedURL: feedURL, publicKey: nil, hasSparkleFramework: false),
        ]
        let store = makeIsolatedUpdateStore(directory: updatesDirectory, homebrew: homebrew,
                                            lookup: ReviewUpdateLookup(versions: [409201541: "2.0"]),
                                            appcastClient: ReviewUpdateAppcast(payloads: [feedURL.absoluteString: feedData]),
                                            metadata: metadata)

        let allApps = [systemApp, manualApp, storeApp, brewApp, sparkleApp, websiteApp,
                       phaseSlow, phaseOK, phasePerm, phaseTimeout, phaseMissing, phaseFail,
                       phaseInvalid, upToDateApp]
        await store.refresh(apps: allApps, force: true)

        // Refresh resolves all six source kinds without ever invoking a real upgrade.
        precondition(store.states[systemApp.path]?.kind == .system)
        precondition(store.states[manualApp.path]?.source == .manual(appStoreID: 123456, country: "cn"))
        let storeState = store.states[storeApp.path]!
        precondition(storeState.kind == .appStore && storeState.latestVersion == "2.0" && storeState.updateAvailable)
        let brewState = store.states[brewApp.path]!
        precondition(brewState.kind == .homebrew && brewState.latestVersion == "2.0" && brewState.updateAvailable)
        precondition(brewState.homepage == URL(string: "https://brew.example/demo"))
        let sparkleState = store.states[sparkleApp.path]!
        precondition(sparkleState.kind == .sparkle && sparkleState.latestVersion == "2.0" && sparkleState.updateAvailable)
        precondition(sparkleState.homepage == URL(string: "https://www.iina.io/download"))
        precondition(store.states[websiteApp.path]?.kind == .website)
        let refreshUpgrades = await homebrew.upgradeCalls
        precondition(refreshUpgrades.isEmpty, "Refresh must not start any Homebrew upgrade")

        preferences.language = .chinese
        preferences.appearance = .light
        NSApp.appearance = nil

        // 1) Badge only renders when an update is available.
        let badgeRep = try await renderUpdatePreview(
            UpdatePreviewCanvas { UpdateBadgeView(update: brewState) },
            size: NSSize(width: 240, height: 48), name: "update-badge-available",
            preferences: preferences, output: updateOutput)
        let badgeScan = try updateInkScan(badgeRep)
        precondition(badgeScan.count > 20, "Available badge should render ink")
        precondition(badgeScan.saturated > 0, "Available badge should use accent color")
        let hiddenBadgeState: AppUpdateState = {
            var state = brewState
            state.updateAvailable = false
            return state
        }()
        let nilBadge = try await renderUpdatePreview(
            UpdatePreviewCanvas { UpdateBadgeView(update: nil) },
            size: NSSize(width: 240, height: 48), name: "update-badge-none",
            preferences: preferences, output: updateOutput)
        precondition(updateIsBlank(nilBadge), "Badge with nil update must be blank")
        let hiddenBadge = try await renderUpdatePreview(
            UpdatePreviewCanvas { UpdateBadgeView(update: hiddenBadgeState) },
            size: NSSize(width: 240, height: 48), name: "update-badge-hidden",
            preferences: preferences, output: updateOutput)
        precondition(updateIsBlank(hiddenBadge), "Badge without updateAvailable must be blank")

        // 2) Detail action buttons: system shows none, every other source shows a button.
        let actionCases: [(AppEntry, Bool, String)] = [
            (systemApp, false, "system"), (manualApp, true, "manual"),
            (storeApp, true, "appStore"), (brewApp, true, "homebrew"),
            (sparkleApp, true, "sparkle"), (websiteApp, true, "website"),
        ]
        for (app, expectsInk, label) in actionCases {
            let rep = try await renderUpdatePreview(
                UpdatePreviewCanvas { AppUpdateActionsView(app: app, updates: store, storeURL: nil) },
                size: NSSize(width: 380, height: 68), name: "update-action-\(label)",
                preferences: preferences, output: updateOutput)
            if expectsInk {
                precondition(updateHasInk(rep), "Expected action button for \(label)")
            } else {
                precondition(updateIsBlank(rep), "System app must not show an update action")
            }
        }

        // 3) Homebrew running state shows progress in both the action and the status area.
        let slowTask = Task { await store.startHomebrewUpdate(for: phaseSlow) }
        var waited = 0.0
        while store.states[phaseSlow.path]?.homebrewPhase != .running && waited < 2.0 {
            try? await Task.sleep(for: .milliseconds(10))
            waited += 0.01
        }
        precondition(store.states[phaseSlow.path]?.homebrewPhase == .running, "Expected running phase")
        precondition(store.activeHomebrewPath == phaseSlow.path)
        let runningStatus = try await renderUpdatePreview(
            UpdatePreviewCanvas { UpdateStatusView(app: phaseSlow, updates: store) },
            size: NSSize(width: 460, height: 140), name: "update-status-running",
            preferences: preferences, output: updateOutput)
        precondition(updateHasInk(runningStatus), "Running status should render")
        let runningAction = try await renderUpdatePreview(
            UpdatePreviewCanvas { AppUpdateActionsView(app: phaseSlow, updates: store, storeURL: nil) },
            size: NSSize(width: 380, height: 68), name: "update-action-running",
            preferences: preferences, output: updateOutput)
        precondition(updateHasInk(runningAction), "Running action should render progress state")
        await slowTask.value
        precondition(store.states[phaseSlow.path]?.homebrewPhase == .succeeded(version: "2.0"))
        precondition(store.states[phaseSlow.path]?.updateAvailable == false)
        precondition(store.states[phaseSlow.path]?.isKnownHomebrewUpToDate == true)
        precondition(store.states[phaseSlow.path]?.canStartHomebrewUpdate == false)
        precondition(store.activeHomebrewPath == nil)
        let slowDone = try await renderUpdatePreview(
            UpdatePreviewCanvas { UpdateStatusView(app: phaseSlow, updates: store) },
            size: NSSize(width: 460, height: 140), name: "update-status-slow-done",
            preferences: preferences, output: updateOutput)
        precondition(updateHasInk(slowDone))
        let slowDoneAction = try await renderUpdatePreview(
            UpdatePreviewCanvas { AppUpdateActionsView(app: phaseSlow, updates: store, storeURL: nil) },
            size: NSSize(width: 380, height: 68), name: "update-action-slow-succeeded",
            preferences: preferences, output: updateOutput)
        precondition(updateHasInk(slowDoneAction), "Succeeded action should render the up-to-date state")

        // 4) Remaining Homebrew phases render non-empty status; empty states render blank.
        let phaseCases: [(AppEntry, HomebrewUpdatePhase, String)] = [
            (phaseOK, .succeeded(version: "2.0"), "ok"),
            (phasePerm, .needsPermission(command: "brew upgrade --cask cask-perm"), "permission"),
            (phaseTimeout, .failed(reason: .timeout, detail: nil,
                                   command: "brew upgrade --cask cask-timeout"), "timeout"),
            (phaseMissing, .versionUnavailable(command: "brew upgrade --cask cask-missing"), "unavailable"),
            (phaseFail, .failed(reason: .commandFailed, detail: "Error: boom detail",
                                command: "brew upgrade --cask cask-fail"), "failed"),
            (phaseInvalid, .failed(reason: .invalidToken, detail: nil,
                                   command: "brew upgrade --cask bad token!"), "invalidToken"),
            (upToDateApp, .upToDate(installed: "3.0"), "upToDate"),
        ]
        for (app, expectedPhase, label) in phaseCases {
            await store.startHomebrewUpdate(for: app)
            precondition(store.states[app.path]?.homebrewPhase == expectedPhase,
                         "Unexpected Homebrew phase for \(label): \(String(describing: store.states[app.path]?.homebrewPhase))")
            if case .succeeded = expectedPhase {
                precondition(store.states[app.path]?.updateAvailable == false)
                precondition(store.states[app.path]?.canStartHomebrewUpdate == false)
            }
            if case .upToDate = expectedPhase {
                precondition(store.states[app.path]?.updateAvailable == false)
                precondition(store.states[app.path]?.canStartHomebrewUpdate == false)
            }
            precondition(store.activeHomebrewPath == nil)
            let rep = try await renderUpdatePreview(
                UpdatePreviewCanvas { UpdateStatusView(app: app, updates: store) },
                size: NSSize(width: 460, height: 140), name: "update-status-\(label)",
                preferences: preferences, output: updateOutput)
            precondition(updateHasInk(rep), "Status \(label) should render ink")
        }
        let upgrades = await homebrew.upgradeCalls
        precondition(upgrades == ["cask-slow", "cask-ok", "cask-perm", "cask-timeout", "cask-fail"],
                     "Unexpected upgrade invocation sequence: \(upgrades)")

        store.clearHomebrewPhase(for: phaseOK.path)
        let clearedStatus = try await renderUpdatePreview(
            UpdatePreviewCanvas { UpdateStatusView(app: phaseOK, updates: store) },
            size: NSSize(width: 460, height: 100), name: "update-status-cleared",
            preferences: preferences, output: updateOutput)
        precondition(updateIsBlank(clearedStatus), "Cleared Homebrew phase must hide status")
        let systemStatus = try await renderUpdatePreview(
            UpdatePreviewCanvas { UpdateStatusView(app: systemApp, updates: store) },
            size: NSSize(width: 460, height: 100), name: "update-status-system",
            preferences: preferences, output: updateOutput)
        precondition(updateIsBlank(systemStatus), "System app must not show Homebrew status")
        let storeStatus = try await renderUpdatePreview(
            UpdatePreviewCanvas { UpdateStatusView(app: storeApp, updates: store) },
            size: NSSize(width: 460, height: 100), name: "update-status-appstore",
            preferences: preferences, output: updateOutput)
        precondition(updateIsBlank(storeStatus), "App Store app must not show Homebrew status")

        // 5) Isolated DetailView fixtures for integration rendering.
        let detailDirectory = dataDirectory.appendingPathComponent("update-detail", isDirectory: true)
        try FileManager.default.createDirectory(at: detailDirectory, withIntermediateDirectories: true)
        let detailNotes = NotesStore(directory: detailDirectory)
        let detailSuggestions = SuggestionStore(directory: detailDirectory)
        let detailDetails = AppDetailsStore(directory: detailDirectory, loader: FixtureDetailsLoader())
        let detailCategories = CustomCategoryStore(directory: detailDirectory)
        let detailImports = ManualImportStore(directory: detailDirectory)
        let detailMonitor = PriceMonitorStore(directory: detailDirectory.appendingPathComponent("price"),
                                              loader: FixturePriceLoader())
        let detailLibrary = AppLibrary(apps: [phasePerm, storeApp, brewApp, sparkleApp, websiteApp, systemApp, manualApp])

        // 6) Bilingual light/dark row layout, composite cards and DetailView smoke renders.
        for language in [AppLanguage.chinese, .english] {
            for appearance in [AppAppearance.light, .dark] {
                preferences.language = language
                preferences.appearance = appearance
                NSApp.appearance = appearance.nativeAppearance
                let suffix = "\(language.rawValue)-\(appearance.rawValue)"

                let badgeRow = try await renderUpdatePreview(
                    UpdateSidebarRowPreview(app: brewApp, note: "有备注", update: brewState),
                    size: NSSize(width: 380, height: 52), name: "update-sidebar-badge-\(suffix)",
                    preferences: preferences, output: updateOutput)
                let noteRow = try await renderUpdatePreview(
                    UpdateSidebarRowPreview(app: brewApp, note: "有备注", update: nil),
                    size: NSSize(width: 380, height: 52), name: "update-sidebar-note-\(suffix)",
                    preferences: preferences, output: updateOutput)
                let hiddenRow = try await renderUpdatePreview(
                    UpdateSidebarRowPreview(app: brewApp, note: "有备注", update: hiddenBadgeState),
                    size: NSSize(width: 380, height: 52), name: "update-sidebar-hidden-\(suffix)",
                    preferences: preferences, output: updateOutput)
                let half = badgeRow.pixelsWide / 2
                let badgeScan = try updateInkScan(badgeRow, xRange: half..<badgeRow.pixelsWide)
                let noteScan = try updateInkScan(noteRow, xRange: half..<noteRow.pixelsWide)
                let hiddenScan = try updateInkScan(hiddenRow, xRange: half..<hiddenRow.pixelsWide)
                precondition(noteScan.count > 0, "Note icon missing from right half (\(suffix))")
                precondition(noteScan.saturated == 0, "Note-only row should not add saturated pixels (\(suffix))")
                precondition(hiddenScan.saturated == 0, "Hidden badge must match note-only row (\(suffix))")
                precondition(badgeScan.saturated > 0, "Badge should add accent pixels in right half (\(suffix))")
                precondition(badgeScan.count > noteScan.count, "Badge row should add ink (\(suffix))")
                precondition(abs(badgeScan.maxX - noteScan.maxX) <= 3,
                             "Badge must not shift trailing note icon (\(suffix)): \(badgeScan.maxX) vs \(noteScan.maxX)")
                precondition(abs(hiddenScan.maxX - noteScan.maxX) <= 1)
                precondition(abs(hiddenScan.count - noteScan.count) <= 4)

                let actionsCard = try await renderUpdatePreview(
                    UpdateActionsCardPreview(apps: [manualApp, storeApp, brewApp, sparkleApp, websiteApp],
                                             updates: store),
                    size: NSSize(width: 480, height: 280), name: "update-actions-card-\(suffix)",
                    preferences: preferences, output: updateOutput)
                precondition(updateHasInk(actionsCard), "Actions card should render (\(suffix))")

                let statusCard = try await renderUpdatePreview(
                    UpdateStatusCardPreview(apps: [phasePerm, phaseTimeout, phaseMissing, phaseFail,
                                                   phaseInvalid, upToDateApp],
                                            updates: store),
                    size: NSSize(width: 480, height: 680), name: "update-status-card-\(suffix)",
                    preferences: preferences, output: updateOutput)
                precondition(updateHasInk(statusCard), "Status card should render (\(suffix))")

                let detailRep = try await renderUpdatePreview(
                    DetailView(app: phasePerm, store: detailNotes, suggestionStore: detailSuggestions,
                               detailsStore: detailDetails, categoryStore: detailCategories,
                               imports: detailImports, library: detailLibrary, monitor: detailMonitor,
                               updateStore: store),
                    size: NSSize(width: 720, height: 600), name: "update-detail-\(suffix)",
                    preferences: preferences, output: updateOutput)
                precondition(updateHasInk(detailRep), "Detail update integration should render (\(suffix))")
            }
        }

        preferences.language = .chinese
        preferences.appearance = .system
        NSApp.appearance = nil
        print("Passed update-only UI review: badge/actions/status/sidebar-row/DetailView rendered from isolated six-source UpdateStore with stubbed Homebrew, URL-free lookup and feed; no real network or brew upgrades.")
        print("Review images: \(updateOutput.path)")
    }

    @MainActor private func renderUpdatePreview<V: View>(_ view: V, size: NSSize, name: String,
                                                         preferences: AppPreferences, output: URL) async throws -> NSBitmapImageRep {
        let previewWindow = window(AppRoot(preferences: preferences) { view }, size: size)
        previewWindow.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(220))
        let hostView = previewWindow.contentView!
        hostView.layoutSubtreeIfNeeded()
        let bitmap = hostView.bitmapImageRepForCachingDisplay(in: hostView.bounds)!
        hostView.cacheDisplay(in: hostView.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("\(name).png"))
        previewWindow.orderOut(nil)
        previewWindow.close()
        return bitmap
    }

    private func updateInkScan(_ rep: NSBitmapImageRep, xRange: Range<Int>? = nil, step: Int = 1,
                               threshold: CGFloat = 0.12) throws -> (count: Int, saturated: Int, minX: Int, maxX: Int) {
        let background = try pixelRGB(rep, x: 1, y: 1)
        let lower = max(0, xRange?.lowerBound ?? 0)
        let upper = min(rep.pixelsWide, xRange?.upperBound ?? rep.pixelsWide)
        var count = 0
        var saturated = 0
        var minX = Int.max
        var maxX = -1
        var y = 0
        while y < rep.pixelsHigh {
            var x = lower
            while x < upper {
                let color = try pixelRGB(rep, x: x, y: y)
                if colorDifference(color, background) > threshold {
                    count += 1
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                    if max(color.r, color.g, color.b) - min(color.r, color.g, color.b) > 0.12 {
                        saturated += 1
                    }
                }
                x += step
            }
            y += step
        }
        return (count, saturated, minX == .max ? -1 : minX, maxX)
    }

    private func updateHasInk(_ rep: NSBitmapImageRep, minimumPixels: Int = 8) -> Bool {
        (try? updateHasInkScan(rep, minimumPixels: minimumPixels)) ?? false
    }

    private func updateHasInkScan(_ rep: NSBitmapImageRep, minimumPixels: Int) throws -> Bool {
        let background = try pixelRGB(rep, x: 1, y: 1)
        var found = 0
        var y = 0
        while y < rep.pixelsHigh {
            var x = 0
            while x < rep.pixelsWide {
                let color = try pixelRGB(rep, x: x, y: y)
                if colorDifference(color, background) > 0.12 {
                    found += 1
                    if found >= minimumPixels { return true }
                }
                x += 2
            }
            y += 2
        }
        return false
    }

    private func updateIsBlank(_ rep: NSBitmapImageRep) -> Bool {
        ((try? updateInkScan(rep, step: 2).count) ?? Int.max) <= 2
    }

    @MainActor private func verifyAppearance(_ expected: NSAppearance.Name, windows: [(String, NSWindow)],
                                             states: [String: AppearanceState], transition: String, output: URL) async throws {
        let expectedScheme: ColorScheme = expected == .darkAqua ? .dark : .light
        for (name, window) in windows {
            window.makeKeyAndOrderFront(nil)
            try await Task.sleep(nanoseconds: 200_000_000)
            let view = window.contentView!
            let windowAppearance = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            let contentAppearance = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            let scheme = states[name]!.colorScheme
            if name == "settings" {
                view.layoutSubtreeIfNeeded()
                let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(
                    to: output.appendingPathComponent("settings-\(transition).png"))
            }
            guard window.appearance == nil, view.appearance == nil,
                  windowAppearance == expected, contentAppearance == expected, scheme == expectedScheme else {
                throw AppearanceFailure(description: "\(transition), \(name): expected=\(expected.rawValue), window=\(windowAppearance?.rawValue ?? "nil"), content=\(contentAppearance?.rawValue ?? "nil"), SwiftUI=\(String(describing: scheme))")
            }
            window.orderOut(nil)
        }
    }

    @MainActor private func verifyWindowLayout(window: NSWindow, scenario: String, populated: Bool, output: URL) async throws {
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(250))
        guard let outline = nativeViews(in: window.contentView!, as: NSOutlineView.self).first else {
            throw AppearanceFailure(description: "Manager sidebar missing")
        }
        // Fixture sidebar: Library (0), All (1), Noted (2), Sources (3…7), Monitoring (8…10).
        for (name, row) in [("all", 1), ("offers", 9), ("watches", 10), ("all-again", 1), ("offers-again", 9), ("watches-again", 10)] {
            outline.scrollRowToVisible(row)
            clickRow(outline, row: row, x: 80)
            try await Task.sleep(for: .milliseconds(250))
            if outline.selectedRow != row {
                // A shared graphical session may activate a different window
                // during tracking. Retry the same visible click once; never
                // substitute programmatic selection for the user's action.
                window.makeKeyAndOrderFront(nil)
                outline.scrollRowToVisible(row)
                clickRow(outline, row: row, x: 80)
                try await Task.sleep(for: .milliseconds(250))
            }
            guard outline.selectedRow == row else {
                throw AppearanceFailure(description: "\(scenario), \(name): sidebar click did not select the requested page")
            }
            try verifyContentBounds(window, context: "\(scenario)-\(name)")
            if name == "offers" || name == "watches" {
                // Capture the real title bar and traffic lights, not only the hosting view.
                let frame = window.contentView!.superview!
                let image = frame.bitmapImageRepForCachingDisplay(in: frame.bounds)!
                frame.cacheDisplay(in: frame.bounds, to: image)
                try image.representation(using: .png, properties: [:])!.write(
                    to: output.appendingPathComponent("window-layout-\(scenario)-\(name).png"))
            }
            if populated && name.hasSuffix("-again") && row != 1 {
                let split = nativeViews(in: window.contentView!, as: NSSplitView.self).first!
                let table = nativeViews(in: split.arrangedSubviews[1], as: NSTableView.self).first!
                guard table.numberOfRows > 0 else { throw AppearanceFailure(description: "\(scenario): missing fixture rows") }
                clickRow(table, row: 0, x: 80)
                try await Task.sleep(for: .milliseconds(250))
                guard table.selectedRow == 0 else { throw AppearanceFailure(description: "\(scenario): detail was not selected") }
                try verifyContentBounds(window, context: "\(scenario)-\(name)-selected")
            }
        }
        // Resize the same live hierarchy while the watching page (and, if populated, its detail) is open.
        let originalSize = window.contentView!.bounds.size
        let otherSize = originalSize.width > 1000 ? NSSize(width: 880, height: 580) : NSSize(width: 1080, height: 700)
        for size in [otherSize, originalSize] {
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(250))
            try verifyContentBounds(window, context: "\(scenario)-resized-\(Int(size.width))")
        }
        print("Passed window layout: \(scenario); sidebar switching, details and live resizing.")
    }

    @MainActor private func verifyContentBounds(_ window: NSWindow, context: String) throws {
        let content = window.contentView!
        content.layoutSubtreeIfNeeded()
        guard let split = nativeViews(in: content, as: NSSplitView.self).first,
              split.arrangedSubviews.count == 3,
              let field = nativeViews(in: split.arrangedSubviews[1], as: NSTextField.self).first(where: \.isEditable) else {
            throw AppearanceFailure(description: "\(context): missing three-column layout or search field")
        }
        let splitRect = split.convert(split.bounds, to: content)
        guard splitRect.minY >= content.bounds.minY - 1, splitRect.maxY <= content.bounds.maxY + 1 else {
            throw AppearanceFailure(description: "\(context): split view exceeds window bounds: \(splitRect), content: \(content.bounds)")
        }
        // A search field sits below the page title. Checking it against AppKit's actual
        // content layout rect catches headers pushed into the title bar after a route change.
        let fieldRect = field.convert(field.bounds, to: nil)
        let gap = window.contentLayoutRect.maxY - fieldRect.maxY
        guard gap >= 30, fieldRect.minY >= window.contentLayoutRect.minY else {
            throw AppearanceFailure(description: "\(context): search/header overlaps the title bar; gap=\(gap)")
        }
    }

    @MainActor private func verifyMonitorFlow(window: NSWindow, monitor: PriceMonitorStore, navigation: MonitorNavigation) async throws {
        let unread = monitor.unreadCount
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(350))
        precondition(monitor.unreadCount == unread, "Opening reminders must not automatically read the first event")
        let event = monitor.state.events.first { $0.kind == .inAppPurchase }!
        let initialSplit = nativeViews(in: window.contentView!, as: NSSplitView.self).first!
        guard let search = nativeViews(in: initialSplit.arrangedSubviews[1], as: NSTextField.self).first(where: \.isEditable) else {
            throw AppearanceFailure(description: "Reminder search field was not rendered")
        }
        window.makeFirstResponder(search)
        search.currentEditor()?.insertText("no-matching-offer")
        try await Task.sleep(for: .milliseconds(200))
        navigation.showReminders(event.id)
        try await Task.sleep(for: .milliseconds(350))
        precondition(monitor.unreadCount == unread - 1, "Menu deep link must read only the selected event")
        await monitor.markRead([event.id], read: false)
        try await Task.sleep(for: .milliseconds(150))
        precondition(monitor.unreadCount == unread, "Mark unread must remain unread while selected")
        guard let split = nativeViews(in: window.contentView!, as: NSSplitView.self).first,
              split.arrangedSubviews.count == 3,
              let table = nativeViews(in: split.arrangedSubviews[1], as: NSTableView.self).first,
              table.numberOfRows == monitor.state.events.count else {
            throw AppearanceFailure(description: "Menu route must clear old search filters and render all app and IAP offers")
        }
        window.orderOut(nil)
        print("Passed: reminders open without reading all offers; menu route reads only its target; explicit unread state remains stable.")
    }

    @MainActor private func verifyWatchEditor(window: NSWindow, monitor: PriceMonitorStore) async throws {
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(250))
        guard let split = nativeViews(in: window.contentView!, as: NSSplitView.self).first,
              let add = nativeViews(in: split.arrangedSubviews[1], as: NSButton.self)
                .max(by: { $0.convert($0.bounds, to: nil).midY < $1.convert($1.bounds, to: nil).midY }) else {
            throw AppearanceFailure(description: "Add watch button was not available")
        }
        add.performClick(nil)
        try await Task.sleep(for: .milliseconds(250))
        guard let sheet = window.sheets.first,
              let field = nativeViews(in: sheet.contentView!, as: NSTextField.self).first(where: \.isEditable) else {
            throw AppearanceFailure(description: "Add watch sheet did not open")
        }
        sheet.makeFirstResponder(field)
        field.currentEditor()?.insertText("https://apps.apple.com/cn/app/id123456789")
        try await Task.sleep(for: .milliseconds(200))
        // SwiftUI identifiers live on drawing nodes, not necessarily the native NSButton.
        // The verification and save actions occupy the upper/lower trailing corners.
        func trailingControls() -> [NSButton] {
            nativeViews(in: sheet.contentView!, as: NSButton.self).filter {
                $0.convert($0.bounds, to: nil).midX > sheet.contentView!.bounds.width * 0.65
            }
        }
        func saveControl() -> NSButton? {
            trailingControls().min {
                let left = $0.convert($0.bounds, to: nil)
                let right = $1.convert($1.bounds, to: nil)
                return abs(left.midY - right.midY) < 2 ? left.midX > right.midX : left.midY < right.midY
            }
        }
        guard let lookup = trailingControls().max(by: { $0.convert($0.bounds, to: nil).midY < $1.convert($1.bounds, to: nil).midY }),
              let save = saveControl() else {
            throw AppearanceFailure(description: "Watch verification controls were not available")
        }
        precondition(!save.isEnabled, "Cannot save before verifying the app")
        lookup.performClick(nil)
        try await Task.sleep(for: .milliseconds(250))
        let verifiedSave = saveControl()!
        precondition(verifiedSave.isEnabled, "Verified fixture should enable follow")
        verifiedSave.performClick(nil)
        try await Task.sleep(for: .milliseconds(300))
        guard window.sheets.isEmpty,
              let watch = monitor.state.watches.first(where: { $0.app.storeID == 123456789 }),
              watch.watchesApplication && watch.watchesPurchases else {
            throw AppearanceFailure(description: "Verified app was not saved with both watch scopes")
        }
        await monitor.remove(watchID: watch.id)
        window.orderOut(nil)
        print("Passed: native watch sheet verifies an app with an offline fixture, saves both scopes and dismisses.")
    }

    @MainActor private func verifySearchFlow(window: NSWindow, preferences: AppPreferences, index: DescriptionIndex,
                                             notes: NotesStore, apps: [AppEntry]) async throws {
        let originalLanguage = preferences.language
        let originalEnabled = preferences.searchDescriptionsEnabled
        preferences.language = .english
        preferences.searchDescriptionsEnabled = true
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(350))
        guard let split = nativeViews(in: window.contentView!, as: NSSplitView.self).first,
              split.arrangedSubviews.count == 3,
              let table = nativeViews(in: split.arrangedSubviews[1], as: NSTableView.self).first,
              let field = nativeViews(in: split.arrangedSubviews[1], as: NSTextField.self).first(where: \.isEditable) else {
            throw AppearanceFailure(description: "Manager search UI was not rendered")
        }
        guard table.numberOfRows == apps.count else {
            throw AppearanceFailure(description: "Manager must show all fixture apps before searching, got \(table.numberOfRows)")
        }

        // Pure engine/index checks use the same isolated index as the window.
        let docs = index.documents(for: apps, note: { notes.note(for: $0.path) }, language: "en", includeDescriptions: true)
        let descriptionResults = SearchEngine.search(docs, query: "ocr", scope: .all)
        precondition(descriptionResults.count == 1, "Only Pages should match the isolated description token")
        precondition(descriptionResults[0].app.name == "Pages")
        precondition(descriptionResults[0].matchedDescription && !descriptionResults[0].matchedName)
        precondition(descriptionResults[0].descriptionSnippet?.contains("OCR") == true)
        precondition(SearchEngine.search(docs, query: "ocr", scope: .name).isEmpty)
        precondition(SearchResultPresentation.matchSources(for: descriptionResults[0], preferences: preferences)
                     == preferences.text("search.match.description"))
        let noteResult = SearchEngine.search(docs, query: "ideas", scope: .all).first!
        precondition(noteResult.app.name == "Notes" && noteResult.matchedNote)
        precondition(SearchResultPresentation.matchSources(for: noteResult, preferences: preferences)
                     == preferences.text("search.match.note"))

        // Typing a description-only token in the real manager search field filters the list.
        replaceSearchText(in: window, field: field, with: "ocr")
        try await Task.sleep(for: .milliseconds(300))
        guard table.numberOfRows == 1 else {
            throw AppearanceFailure(description: "Description search in Manager should return Pages only, got \(table.numberOfRows)")
        }

        // Turning description search off removes description-only matches and shows the disabled state.
        preferences.searchDescriptionsEnabled = false
        try await Task.sleep(for: .milliseconds(250))
        guard table.numberOfRows == 0 else {
            throw AppearanceFailure(description: "Disabling description search must remove description-only matches, got \(table.numberOfRows)")
        }
        replaceSearchText(in: window, field: field, with: "")
        try await Task.sleep(for: .milliseconds(300))
        guard table.numberOfRows == apps.count else {
            throw AppearanceFailure(description: "Clearing the search must restore all fixture apps, got \(table.numberOfRows)")
        }
        preferences.searchDescriptionsEnabled = originalEnabled
        preferences.language = originalLanguage
        try await Task.sleep(for: .milliseconds(150))
        precondition(notes.note(for: apps[0].path).contains("Capture ideas"))
        window.orderOut(nil)
        print("Passed search UI: SearchField/scope-menu/snippet components, description search via isolated index, switch-off filtering and query clearing.")
    }

    @MainActor private func replaceSearchText(in window: NSWindow, field: NSTextField, with text: String) {
        window.makeFirstResponder(field)
        if let editor = field.currentEditor() as? NSTextView {
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
        } else {
            field.stringValue = text
            field.sendAction(field.action, to: field.target)
        }
    }

    @MainActor private func verifyCategoryFlow(window: NSWindow, store: CustomCategoryStore, apps: [AppEntry]) async throws {
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(300))
        // Operate AppKit controls in this process; SwiftUI drawing nodes may not expose AX children without an external client.
        guard let outline = nativeViews(in: window.contentView!, as: NSOutlineView.self).first else {
            throw AppearanceFailure(description: "Category sidebar was not rendered")
        }
        clickRow(outline, row: outline.numberOfRows - 1, x: 48)
        try await Task.sleep(for: .milliseconds(350))
        guard let sheet = window.sheets.first,
              let field = nativeViews(in: sheet.contentView!, as: NSTextField.self).first(where: { $0.isEditable }) else {
            throw AppearanceFailure(description: "Category naming sheet did not open")
        }
        sheet.makeFirstResponder(field)
        field.currentEditor()?.insertText("网络工具")
        try await Task.sleep(for: .milliseconds(150))
        pressKey(in: sheet, characters: "\r", keyCode: 36)
        try await Task.sleep(for: .milliseconds(350))
        guard let created = store.categories.first(where: { $0.name == "网络工具" }) else {
            throw AppearanceFailure(description: "Category name cannot be saved")
        }
        // SwiftUI uses custom button content, so locate the first action in the app-list column by its native frame.
        let split = nativeViews(in: window.contentView!, as: NSSplitView.self).first!
        let buttons = nativeViews(in: split.arrangedSubviews[1], as: NSButton.self)
        guard let manage = buttons.max(by: { $0.convert($0.bounds, to: nil).midY < $1.convert($1.bounds, to: nil).midY }) else {
            throw AppearanceFailure(description: "Manage Apps button was not rendered")
        }
        manage.performClick(nil)
        try await Task.sleep(for: .milliseconds(350))
        guard let picker = window.sheets.first,
              let table = nativeViews(in: picker.contentView!, as: NSTableView.self).first else {
            throw AppearanceFailure(description: "Manage Apps sheet did not open")
        }
        precondition(table.numberOfRows == apps.count)
        // SwiftUI checkbox gestures depend on the real pointer location. Exercise cancellation here;
        // persistence tests cover membership changes and the dedicated renders cover checkbox state.
        pressKey(in: picker, characters: "\u{1b}", keyCode: 53)
        try await Task.sleep(for: .milliseconds(350))
        guard window.sheets.isEmpty, store.apps(in: created, from: apps).isEmpty else {
            throw AppearanceFailure(description: "Cancelling Manage Apps changed category membership")
        }
        precondition(store.update(created, apps: apps, selectedPaths: [apps[3].path, apps[4].path]))
        try await Task.sleep(for: .milliseconds(350))
        guard let appTable = nativeViews(in: split.arrangedSubviews[1], as: NSTableView.self).first,
              appTable.numberOfRows == 2 else {
            throw AppearanceFailure(description: "The selected category did not show its two apps")
        }
        window.orderOut(nil)
        print("Passed: native UI creates and selects a category, opens and cancels Manage Apps, and refreshes its app list after membership changes.")
    }

    @MainActor private func verifyBottomBarRefresh(window: NSWindow, library: AppLibrary, counter: ScanCounter,
                                                   apps: [AppEntry], output: URL, context: String) async throws {
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(350))
        counter.reset()
        let before = try bottomBarSnapshot(in: window)
        guard before.controls.fetchEnabled, before.controls.refreshEnabled else {
            throw AppearanceFailure(description: "\(context): bottom bar controls must start enabled")
        }
        if before.statusInk > 4 {
            throw AppearanceFailure(description: "\(context): status slot should be empty before scanning (ink=\(before.statusInk))")
        }
        try writeSnapshot(before.image, to: output.appendingPathComponent("bottom-bar-\(context)-before.png"))
        before.controls.refresh.performClick(nil)
        guard library.isScanning else {
            throw AppearanceFailure(description: "\(context): clicking the refresh button did not start scanning")
        }
        try await Task.sleep(for: .milliseconds(220))
        guard library.isScanning else {
            throw AppearanceFailure(description: "\(context): fixture scan ended before the mid-scan snapshot")
        }
        let during = try bottomBarSnapshot(in: window)
        try writeSnapshot(during.image, to: output.appendingPathComponent("bottom-bar-\(context)-during.png"))
        try requireSameFrame(during.controls.tableFrame, before.controls.tableFrame,
                             label: "app list frame", context: context)
        try requireSameFrame(during.controls.fetchFrame, before.controls.fetchFrame,
                             label: "fetch button frame", context: context)
        try requireSameFrame(during.controls.refreshFrame, before.controls.refreshFrame,
                             label: "refresh button frame", context: context)
        if during.controls.fetchEnabled || during.controls.refreshEnabled {
            throw AppearanceFailure(description: "\(context): bottom bar controls must keep disabled semantics while scanning")
        }
        let fetchDiff = maxPixelDifference(before.fetchPixels, during.fetchPixels)
        if fetchDiff > 1 {
            throw AppearanceFailure(description: "\(context): fetch button appearance changed while scanning (max channel diff \(fetchDiff))")
        }
        let refreshDiff = maxPixelDifference(before.refreshPixels, during.refreshPixels)
        if refreshDiff > 1 {
            throw AppearanceFailure(description: "\(context): refresh button appearance changed while scanning (max channel diff \(refreshDiff))")
        }
        if during.statusInk <= 10 {
            throw AppearanceFailure(description: "\(context): scanning status feedback is not visible (ink=\(during.statusInk))")
        }
        // A second click during scanning must not start another scan.
        during.controls.refresh.performClick(nil)
        try await Task.sleep(for: .milliseconds(120))
        guard counter.count == 1 else {
            throw AppearanceFailure(description: "\(context): scanning refresh triggered \(counter.count) scans")
        }
        while library.isScanning { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(300))
        let after = try bottomBarSnapshot(in: window)
        try writeSnapshot(after.image, to: output.appendingPathComponent("bottom-bar-\(context)-after.png"))
        guard !library.isScanning, counter.count == 1 else {
            throw AppearanceFailure(description: "\(context): unexpected scan state after completion")
        }
        try requireSameFrame(after.controls.tableFrame, before.controls.tableFrame,
                             label: "app list frame", context: context)
        try requireSameFrame(after.controls.fetchFrame, before.controls.fetchFrame,
                             label: "fetch button frame", context: context)
        try requireSameFrame(after.controls.refreshFrame, before.controls.refreshFrame,
                             label: "refresh button frame", context: context)
        guard after.controls.fetchEnabled, after.controls.refreshEnabled else {
            throw AppearanceFailure(description: "\(context): bottom bar controls must be enabled after scanning")
        }
        if maxPixelDifference(before.fetchPixels, after.fetchPixels) > 1 {
            throw AppearanceFailure(description: "\(context): fetch button appearance changed after scanning")
        }
        if maxPixelDifference(before.refreshPixels, after.refreshPixels) > 1 {
            throw AppearanceFailure(description: "\(context): refresh button appearance changed after scanning")
        }
        if after.statusInk > 4 {
            throw AppearanceFailure(description: "\(context): status slot did not clear after scanning (ink=\(after.statusInk))")
        }
        guard after.controls.table.numberOfRows == apps.count else {
            throw AppearanceFailure(description: "\(context): app list rows changed after scanning: \(after.controls.table.numberOfRows)")
        }
        // The found-summary status shares the same fixed-height slot without shifting the bar.
        let previousFound = FetchProgress.shared.found
        FetchProgress.shared.found = 3
        try await Task.sleep(for: .milliseconds(150))
        let found = try bottomBarSnapshot(in: window)
        FetchProgress.shared.found = previousFound
        try requireSameFrame(found.controls.tableFrame, before.controls.tableFrame,
                             label: "app list frame", context: context)
        try requireSameFrame(found.controls.fetchFrame, before.controls.fetchFrame,
                             label: "fetch button frame", context: context)
        try requireSameFrame(found.controls.refreshFrame, before.controls.refreshFrame,
                             label: "refresh button frame", context: context)
        if found.statusInk <= 10 {
            throw AppearanceFailure(description: "\(context): found status is not visible (ink=\(found.statusInk))")
        }
        if maxPixelDifference(before.refreshPixels, found.refreshPixels) > 1 {
            throw AppearanceFailure(description: "\(context): refresh button appearance changed with found status")
        }
        print("Passed bottom bar refresh: \(context); layout/control pixels stable, inline status visible, repeat click ignored.")
    }

    @MainActor private func bottomBarSnapshot(in window: NSWindow) throws -> BottomBarSnapshot {
        let view = window.contentView!
        view.layoutSubtreeIfNeeded()
        let controls = try bottomBarControls(in: window)
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw AppearanceFailure(description: "Could not capture manager content view")
        }
        view.cacheDisplay(in: view.bounds, to: image)
        return BottomBarSnapshot(
            image: image,
            controls: controls,
            fetchPixels: try pixelCrop(image, rect: controls.fetchFrame, viewSize: view.bounds.size),
            refreshPixels: try pixelCrop(image, rect: controls.refreshFrame, viewSize: view.bounds.size),
            statusInk: try statusInk(image, controls: controls, viewSize: view.bounds.size))
    }

    @MainActor private func bottomBarControls(in window: NSWindow) throws -> BottomBarControls {
        let view = window.contentView!
        view.layoutSubtreeIfNeeded()
        guard let split = nativeViews(in: view, as: NSSplitView.self).first,
              split.arrangedSubviews.count == 3 else {
            throw AppearanceFailure(description: "Manager three-column split view was not rendered")
        }
        let column = split.arrangedSubviews[1]
        guard let table = nativeViews(in: column, as: NSTableView.self).first else {
            throw AppearanceFailure(description: "Manager app list table was not rendered")
        }
        let bottomButtons = nativeViews(in: column, as: NSButton.self).filter { button in
            let frame = button.convert(button.bounds, to: view)
            return frame.minY >= view.bounds.maxY - 70 && frame.maxY <= view.bounds.maxY + 1
        }
        guard bottomButtons.count == 2 else {
            throw AppearanceFailure(description: "Manager bottom bar should expose fetch and refresh buttons, got \(bottomButtons.count)")
        }
        let sorted = bottomButtons.sorted {
            $0.convert($0.bounds, to: view).minX < $1.convert($1.bounds, to: view).minX
        }
        let fetch = sorted[0]
        let refresh = sorted[1]
        let fetchFrame = fetch.convert(fetch.bounds, to: view)
        let refreshFrame = refresh.convert(refresh.bounds, to: view)
        guard fetchFrame.maxX < refreshFrame.minX else {
            throw AppearanceFailure(description: "Bottom bar controls overlap: fetch=\(fetchFrame), refresh=\(refreshFrame)")
        }
        return BottomBarControls(
            table: table,
            fetch: fetch,
            refresh: refresh,
            tableFrame: table.convert(table.bounds, to: view),
            fetchFrame: fetchFrame,
            refreshFrame: refreshFrame,
            fetchEnabled: fetch.isEnabled,
            refreshEnabled: refresh.isEnabled)
    }

    private func pixelCrop(_ rep: NSBitmapImageRep, rect: NSRect, viewSize: NSSize) throws -> [UInt8] {
        let scaleX = CGFloat(rep.pixelsWide) / viewSize.width
        let scaleY = CGFloat(rep.pixelsHigh) / viewSize.height
        let x0 = max(0, Int(floor(rect.minX * scaleX)))
        let x1 = min(rep.pixelsWide, Int(ceil(rect.maxX * scaleX)))
        let y0 = max(0, Int(floor(rect.minY * scaleY)))
        let y1 = min(rep.pixelsHigh, Int(ceil(rect.maxY * scaleY)))
        guard x1 > x0, y1 > y0 else {
            throw AppearanceFailure(description: "Invalid pixel crop \(rect) in \(rep.pixelsWide)x\(rep.pixelsHigh)")
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity((x1 - x0) * (y1 - y0) * 3)
        for y in y0..<y1 {
            for x in x0..<x1 {
                let color = try pixelRGB(rep, x: x, y: y)
                bytes.append(UInt8((min(max(color.r, 0), 1) * 255).rounded()))
                bytes.append(UInt8((min(max(color.g, 0), 1) * 255).rounded()))
                bytes.append(UInt8((min(max(color.b, 0), 1) * 255).rounded()))
            }
        }
        return bytes
    }

    private func statusInk(_ rep: NSBitmapImageRep, controls: BottomBarControls, viewSize: NSSize) throws -> Int {
        let left = controls.fetchFrame.maxX + 4
        let right = controls.refreshFrame.minX - 4
        guard right - left > 8 else { return 0 }
        let rect = NSRect(x: left, y: controls.refreshFrame.minY,
                          width: right - left, height: controls.refreshFrame.height)
        let scaleX = CGFloat(rep.pixelsWide) / viewSize.width
        let scaleY = CGFloat(rep.pixelsHigh) / viewSize.height
        let x0 = max(0, Int(floor(rect.minX * scaleX)))
        let x1 = min(rep.pixelsWide, Int(ceil(rect.maxX * scaleX)))
        let y0 = max(0, Int(floor(rect.minY * scaleY)))
        let y1 = min(rep.pixelsHigh, Int(ceil(rect.maxY * scaleY)))
        guard x1 > x0, y1 > y0 else { return 0 }
        let background = try pixelRGB(rep, x: x0, y: y0)
        var ink = 0
        for y in y0..<y1 {
            for x in x0..<x1 where colorDifference(try pixelRGB(rep, x: x, y: y), background) > 0.18 {
                ink += 1
            }
        }
        return ink
    }

    private func maxPixelDifference(_ lhs: [UInt8], _ rhs: [UInt8]) -> Int {
        guard lhs.count == rhs.count else { return 255 }
        var difference = 0
        for index in lhs.indices {
            difference = max(difference, abs(Int(lhs[index]) - Int(rhs[index])))
        }
        return difference
    }

    private func requireSameFrame(_ lhs: NSRect, _ rhs: NSRect, label: String, context: String) throws {
        let tolerance: CGFloat = 0.5
        guard abs(lhs.minX - rhs.minX) <= tolerance, abs(lhs.minY - rhs.minY) <= tolerance,
              abs(lhs.width - rhs.width) <= tolerance, abs(lhs.height - rhs.height) <= tolerance else {
            throw AppearanceFailure(description: "\(context): \(label) moved: \(rhs) -> \(lhs)")
        }
    }

    private func writeSnapshot(_ image: NSBitmapImageRep, to url: URL) throws {
        try image.representation(using: .png, properties: [:])!.write(to: url)
    }

    @MainActor private func nativeViews<T: NSView>(in root: NSView, as type: T.Type) -> [T] {
        (root as? T).map { [$0] } ?? root.subviews.flatMap { nativeViews(in: $0, as: type) }
    }

    @MainActor private func verifySidebarInteractions(window: NSWindow, outline: NSOutlineView) async throws {
        window.makeKeyAndOrderFront(nil)
        outline.scrollRowToVisible(12)
        clickRow(outline, row: 12, x: 80)
        try await Task.sleep(for: .milliseconds(300))
        if outline.selectedRow != 12 {
            window.makeKeyAndOrderFront(nil)
            clickRow(outline, row: 12, x: 80)
            try await Task.sleep(for: .milliseconds(300))
        }
        guard outline.selectedRow == 12 else {
            throw AppearanceFailure(description: "Sidebar category row click did not select the category")
        }
        window.makeKeyAndOrderFront(nil)
        outline.scrollRowToVisible(14)
        clickRow(outline, row: 14, x: 80)
        try await Task.sleep(for: .milliseconds(350))
        if window.sheets.isEmpty {
            window.makeKeyAndOrderFront(nil)
            clickRow(outline, row: 14, x: 80)
            try await Task.sleep(for: .milliseconds(350))
        }
        guard let sheet = window.sheets.first else {
            throw AppearanceFailure(description: "Sidebar new category button did not open the category editor")
        }
        pressKey(in: sheet, characters: "\u{1b}", keyCode: 53)
        try await Task.sleep(for: .milliseconds(300))
        guard window.sheets.isEmpty else {
            throw AppearanceFailure(description: "Category editor did not dismiss with Escape")
        }
        print("Passed sidebar interactions: category row selection and new category editor sheet.")
    }

    private struct SidebarRowMetrics {
        let iconStart: Int
        let iconEnd: Int
        let iconCenter: CGFloat
        let textStart: Int
        let iconBluePixels: Int
        let textContrast: CGFloat

        var summary: String {
            "icon=\(iconStart)...\(iconEnd) center=\(iconCenter) textStart=\(textStart) blue=\(iconBluePixels) contrast=\(String(format: "%.2f", textContrast))"
        }
    }

    /// The fixture sidebar has 15 rows: Library header, All, Noted, Sources header,
    /// four source rows, Monitoring header, two monitor rows, Categories header,
    /// two custom categories and the New Category button.
    @MainActor private func verifySidebarStyle(rep: NSBitmapImageRep, outline: NSOutlineView,
                                               view: NSView, context: String) throws {
        let rows = [("noted", 2), ("reminders", 9), ("category1", 12), ("category2", 13), ("newCategory", 14)]
        var metrics: [String: SidebarRowMetrics] = [:]
        for (name, row) in rows {
            let rect = outline.convert(outline.rect(ofRow: row), to: view)
            let value = try sidebarRowMetrics(rep: rep, rowRect: rect, viewSize: view.bounds.size)
            metrics[name] = value
            print("sidebar \(context) \(name): \(value.summary)")
        }
        guard let noted = metrics["noted"], let reminders = metrics["reminders"],
              let category1 = metrics["category1"], let category2 = metrics["category2"],
              let newCategory = metrics["newCategory"] else {
            throw AppearanceFailure(description: "\(context): missing sidebar row metrics")
        }
        let textStarts = [noted, reminders, category1, category2, newCategory].map(\.textStart)
        guard let minText = textStarts.min(), let maxText = textStarts.max(), maxText - minText <= 4 else {
            throw AppearanceFailure(description: "\(context): sidebar text column misaligned: \(textStarts)")
        }
        let referenceCenters = [noted.iconCenter, reminders.iconCenter]
        for (name, value) in [("category1", category1), ("category2", category2), ("newCategory", newCategory)] {
            let closest = referenceCenters.map { abs(value.iconCenter - $0) }.min() ?? .infinity
            guard closest <= 4 else {
                throw AppearanceFailure(description: "\(context): \(name) icon column misaligned: center=\(value.iconCenter), reference=\(referenceCenters)")
            }
        }
        for (name, value) in metrics where value.iconBluePixels > 4 {
            throw AppearanceFailure(description: "\(context): \(name) icon is tinted blue (\(value.iconBluePixels) blue pixels)")
        }
        let baselineContrast = min(noted.textContrast, reminders.textContrast)
        guard newCategory.textContrast >= baselineContrast * 0.8 else {
            throw AppearanceFailure(description: "\(context): new category text is not primary color: contrast=\(newCategory.textContrast), baseline=\(baselineContrast)")
        }
    }

    @MainActor private func sidebarRowMetrics(rep: NSBitmapImageRep, rowRect: NSRect,
                                              viewSize: NSSize) throws -> SidebarRowMetrics {
        let scale = CGFloat(rep.pixelsWide) / viewSize.width
        let x0 = max(0, Int(4 * scale))
        let x1 = min(rep.pixelsWide, Int(min(viewSize.width, 150) * scale))
        let y0 = max(0, Int(rowRect.minY * scale))
        let y1 = min(rep.pixelsHigh, Int(rowRect.maxY * scale))
        guard y1 - y0 > 2, x1 > x0 else {
            throw AppearanceFailure(description: "invalid sidebar row rect \(rowRect) for \(rep.pixelsWide)x\(rep.pixelsHigh)")
        }
        let background = try pixelRGB(rep, x: x0, y: (y0 + y1) / 2)
        var activeColumns = Set<Int>()
        for y in y0..<y1 {
            for x in x0..<x1 {
                let color = try pixelRGB(rep, x: x, y: y)
                if colorDifference(color, background) > 0.18 { activeColumns.insert(x) }
            }
        }
        let runs = columnRuns(activeColumns, gap: 4)
        guard let iconRun = runs.first else {
            throw AppearanceFailure(description: "sidebar row has no visible content: \(rowRect)")
        }
        guard let textRun = runs.dropFirst().first else {
            throw AppearanceFailure(description: "sidebar row has no text column: \(rowRect)")
        }
        var iconLuminances: [CGFloat] = []
        var bluePixels = 0
        for y in y0..<y1 {
            for x in iconRun.lowerBound...iconRun.upperBound {
                let color = try pixelRGB(rep, x: x, y: y)
                guard colorDifference(color, background) > 0.18 else { continue }
                iconLuminances.append(luminance(color))
                if color.b - max(color.r, color.g) > 0.08 { bluePixels += 1 }
            }
        }
        var textLuminances: [CGFloat] = []
        for y in y0..<y1 {
            for x in textRun.lowerBound..<x1 {
                let color = try pixelRGB(rep, x: x, y: y)
                guard colorDifference(color, background) > 0.18 else { continue }
                textLuminances.append(luminance(color))
            }
        }
        guard median(iconLuminances) != nil, let textMedian = median(textLuminances) else {
            throw AppearanceFailure(description: "sidebar row has no foreground pixels: \(rowRect)")
        }
        return SidebarRowMetrics(iconStart: iconRun.lowerBound, iconEnd: iconRun.upperBound,
                                 iconCenter: CGFloat(iconRun.lowerBound + iconRun.upperBound) / 2,
                                 textStart: textRun.lowerBound, iconBluePixels: bluePixels,
                                 textContrast: abs(luminance(background) - textMedian))
    }

    private func pixelRGB(_ rep: NSBitmapImageRep, x: Int, y: Int) throws -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
            throw AppearanceFailure(description: "cannot read pixel \(x),\(y)")
        }
        return (color.redComponent, color.greenComponent, color.blueComponent)
    }

    private func colorDifference(_ color: (r: CGFloat, g: CGFloat, b: CGFloat),
                                 _ background: (r: CGFloat, g: CGFloat, b: CGFloat)) -> CGFloat {
        abs(color.r - background.r) + abs(color.g - background.g) + abs(color.b - background.b)
    }

    private func luminance(_ color: (r: CGFloat, g: CGFloat, b: CGFloat)) -> CGFloat {
        0.299 * color.r + 0.587 * color.g + 0.114 * color.b
    }

    private func median(_ values: [CGFloat]) -> CGFloat? {
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }

    private func columnRuns(_ columns: Set<Int>, gap: Int) -> [ClosedRange<Int>] {
        var runs: [ClosedRange<Int>] = []
        var start: Int?
        var end: Int?
        for column in columns.sorted() {
            if let previous = end, column - previous <= gap {
                end = column
            } else {
                if let start, let end { runs.append(start...end) }
                start = column
                end = column
            }
        }
        if let start, let end { runs.append(start...end) }
        return runs
    }

    @MainActor private func captureWindow(_ window: NSWindow, to url: URL) throws {
        // SwiftUI's sidebar list uses a vibrancy-backed scroll view that `cacheDisplay`
        // renders as an opaque black block; capture the composited window instead.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", String(window.windowNumber), url.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data), rep.pixelsHigh > 0 else {
            throw AppearanceFailure(description: "window capture failed for \(url.lastPathComponent)")
        }
        print("captured \(url.lastPathComponent): \(rep.pixelsWide)x\(rep.pixelsHigh)")
    }

    @MainActor private func clickRow(_ table: NSTableView, row: Int, x: CGFloat) {
        let rect = table.rect(ofRow: row)
        let point = table.convert(NSPoint(x: x, y: rect.midY), to: nil)
        guard let window = table.window else { return }
        click(in: window, at: point)
    }

    @MainActor private func click(in window: NSWindow, at point: NSPoint) {
        window.makeKeyAndOrderFront(nil)
        // Queue the release before sending the press, so native tracking loops can consume it.
        for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            if type == .leftMouseUp { NSApp.postEvent(event, atStart: true) }
            else { window.sendEvent(event) }
        }
    }

    @MainActor private func pressKey(in window: NSWindow, characters: String, keyCode: UInt16) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                    windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                    isARepeat: false, keyCode: keyCode)!
        window.sendEvent(event)
    }

    @MainActor private func window<Content: View>(_ content: Content, size: NSSize, useHostingView: Bool = false, manager: Bool = false) -> NSWindow {
        // Match AppDelegate.openManager(), including the full-size title bar and unified toolbar.
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: manager ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        if manager {
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.titleVisibility = .hidden
        }
        if useHostingView {
            window.contentView = NSHostingView(rootView: content)
        } else {
            window.contentViewController = NSHostingController(rootView: content)
        }
        if manager { window.titleVisibility = .hidden }
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}
