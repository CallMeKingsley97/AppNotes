import AppKit
import Foundation

// Keep tests independent of the user's preferences and notes.
private final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]
    var legacyValues: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func persistentDomain(forName domainName: String) -> [String: Any]? {
        domainName == "com.workbuddy.appnotes" ? legacyValues : nil
    }
}

@main
struct PreferencesTests {
    static func main() throws {
        testLegacyBundleMigration()
        let bundle = Bundle(path: CommandLine.arguments[1])!
        let defaults = MemoryDefaults(suiteName: "AppNotes.InMemoryTests")!
        let preferences = AppPreferences(defaults: defaults, resourceBundle: bundle)
        precondition(preferences.appearance == .system)
        precondition(preferences.language == .system)
        precondition(!preferences.hudEnabled)
        precondition(preferences.searchDescriptionsEnabled, "Description search must default to enabled")
        precondition(AppLanguage.system.resolvedIdentifier(preferredLanguages: ["zh-TW", "en-US"]) == "zh-Hans")
        precondition(AppLanguage.system.resolvedIdentifier(preferredLanguages: ["en-GB", "zh-Hans"]) == "en")
        precondition(AppLanguage.system.resolvedIdentifier(preferredLanguages: ["fr"]) == "en")
        precondition(AppLanguage.chinese.resolvedIdentifier(preferredLanguages: ["en"]) == "zh-Hans")
        precondition(AppAppearance.system.nativeAppearance == nil)
        precondition(AppAppearance.light.nativeAppearance?.name == .aqua)
        precondition(AppAppearance.dark.nativeAppearance?.name == .darkAqua)

        var notifications = 0
        let token = NotificationCenter.default.addObserver(forName: AppPreferences.didChange, object: preferences, queue: nil) { _ in
            notifications += 1
        }
        preferences.appearance = .dark
        preferences.language = .english
        preferences.hudEnabled = true
        preferences.searchDescriptionsEnabled = false
        NotificationCenter.default.removeObserver(token)
        precondition(notifications == 4)
        precondition(preferences.text("settings.title") == "Settings")
        precondition(preferences.text("detail.characters", 42) == "42 characters")
        let restored = AppPreferences(defaults: defaults, resourceBundle: bundle)
        precondition(restored.appearance == .dark && restored.language == .english && restored.hudEnabled)
        precondition(!restored.searchDescriptionsEnabled, "Disabled description search must persist")
        let enabledDefaults = MemoryDefaults(suiteName: "AppNotes.SearchEnabledTests")!
        enabledDefaults.set(true, forKey: "searchDescriptionsEnabled")
        precondition(AppPreferences(defaults: enabledDefaults, resourceBundle: bundle).searchDescriptionsEnabled)
        let disabledDefaults = MemoryDefaults(suiteName: "AppNotes.SearchDisabledTests")!
        disabledDefaults.set(false, forKey: "searchDescriptionsEnabled")
        precondition(!AppPreferences(defaults: disabledDefaults, resourceBundle: bundle).searchDescriptionsEnabled)
        preferences.language = .chinese
        precondition(preferences.text("settings.title") == "设置")
        precondition(preferences.text("detail.characters", 42) == "42 字")
        precondition(preferences.text("fetch.progress", 3, 20) == "3 / 20")
        precondition(preferences.text("search.index.progress", 3, 7) == "正在获取商店描述 3/7…")
        preferences.language = .english
        precondition(preferences.text("fetch.progress", 3, 20) == "3 of 20")
        precondition(preferences.text("search.index.progress", 3, 7) == "Fetching store descriptions 3/7…")
        defaults.set("unknown", forKey: "appearance")
        defaults.set("unknown", forKey: "language")
        let recovered = AppPreferences(defaults: defaults, resourceBundle: bundle)
        precondition(recovered.appearance == .system && recovered.language == .system)

        let english = try strings(in: bundle, language: "en")
        let chinese = try strings(in: bundle, language: "zh-Hans")
        precondition(Set(english.keys) == Set(chinese.keys), "Translation keys differ")
        let searchKeys = [
            "search.scope.all", "search.scope.name", "search.scope.note", "search.scope.description",
            "search.scope.menu", "search.source.description", "search.match.name", "search.match.identifier",
            "search.match.note", "search.match.description", "search.match.separator", "search.index.disabled",
            "search.index.progress", "search.index.idle", "search.index.failed", "search.index.retry",
            "search.index.notice", "search.index.notice.help", "search.index.fetch", "search.index.fetching.help",
            "search.index.error.rate", "search.index.error.network", "search.index.error.failed",
            "search.noResults.scope", "search.noResults.scope.help", "search.scope.switchAll",
            "search.noResults.descriptionOff", "settings.search", "settings.search.description",
            "settings.search.description.help", "settings.search.status", "settings.search.progress"
        ]
        for key in searchKeys {
            precondition(english[key] != nil && chinese[key] != nil, "Missing search localization key: \(key)")
        }
        let updatedKeys = [
            "menu.search", "search.placeholder", "search.tryAgain", "search.empty.help",
            "settings.shortcut", "category.search", "category.searchHelp"
        ]
        for key in updatedKeys {
            precondition(english[key] != nil && chinese[key] != nil, "Missing updated localization key: \(key)")
        }
        precondition(english["menu.search"] == "Search Apps" && chinese["menu.search"] == "搜索应用")
        precondition(english["search.placeholder"] == "Search apps, notes, or descriptions")
        precondition(chinese["search.placeholder"] == "搜索应用、备注或描述")
        precondition(english["search.tryAgain"] == "Try a different app name or a word from your notes or descriptions.")
        precondition(chinese["search.tryAgain"] == "试试其他应用名称，或备注、描述中的关键词。")
        precondition(english["search.empty.help"] == "Search by app name, or words from your notes and descriptions.")
        precondition(chinese["search.empty.help"] == "输入应用名称、备注或描述中的关键词。")
        precondition(english["settings.shortcut"] == "Search apps from anywhere" && chinese["settings.shortcut"] == "随时搜索应用")
        precondition(english["category.search"] == "Search apps, notes, or descriptions"
            && chinese["category.search"] == "搜索应用、备注或描述")
        precondition(english["category.searchHelp"] == "Try another word, or clear the search to see all apps."
            && chinese["category.searchHelp"] == "试试其他关键词，或清除搜索查看全部应用。")
        precondition(english["search.scope.all"] == "All" && chinese["search.scope.all"] == "全部")
        precondition(english["search.scope.menu"] == "Search scope" && chinese["search.scope.menu"] == "搜索范围")
        precondition(english["settings.search"] == "Search" && chinese["settings.search"] == "搜索")
        let placeholders = try NSRegularExpression(pattern: "%(?:[0-9]+\\$)?(?:l[du]|@|d|f)")
        for key in english.keys {
            let en = english[key]!
            let zh = chinese[key]!
            precondition(!en.isEmpty && !zh.isEmpty, "Empty translation: \(key)")
            let formats: (String) -> [String] = { value in
                placeholders.matches(in: value, range: NSRange(value.startIndex..., in: value))
                    .map { (value as NSString).substring(with: $0.range) }.sorted()
            }
            precondition(formats(en) == formats(zh), "Format arguments differ: \(key)")
            preferences.language = .english
            precondition(preferences.text(key) == en, "English lookup failed: \(key)")
            preferences.language = .chinese
            precondition(preferences.text(key) == zh, "Chinese lookup failed: \(key)")
        }
        print("Passed: legacy bundle migration, preferences, persistence round-trip, appearance mapping, language fallback, live language changes, and \(english.count) bilingual strings.")
    }

    private static func testLegacyBundleMigration() {
        let defaults = MemoryDefaults(suiteName: "AppNotes.MigrationTests")!
        defaults.legacyValues = [
            "appearance": "dark", "language": "en", "hudEnabled": true,
            "didOpenManagerOnce": true, "clipboardImport.changeCount": 42,
            "NSWindow Frame AppNotes.manager": "100 100 1200 800 0 0 1920 1080 ",
            "unrelated": "do not migrate"
        ]
        defaults.set("light", forKey: "appearance")
        defaults.set(false, forKey: "hudEnabled")
        defaults.set(0, forKey: "clipboardImport.changeCount")
        PreferencesMigration.migrateLegacyBundle(defaults: defaults)
        precondition(defaults.string(forKey: "appearance") == "light", "Keep new-domain settings")
        precondition(defaults.string(forKey: "language") == "en", "Restore legacy language")
        precondition(!defaults.bool(forKey: "hudEnabled"), "Preserve explicit false")
        precondition(defaults.object(forKey: "clipboardImport.changeCount") as? Int == 0, "Preserve explicit zero")
        precondition(defaults.bool(forKey: "didOpenManagerOnce"))
        precondition(defaults.string(forKey: "NSWindow Frame AppNotes.manager") == "100 100 1200 800 0 0 1920 1080 ")
        precondition(defaults.object(forKey: "unrelated") == nil, "Only migrate known app preferences")
        defaults.set(nil, forKey: "language")
        PreferencesMigration.migrateLegacyBundle(defaults: defaults)
        precondition(defaults.object(forKey: "language") == nil, "Migration must run only once")

        let fresh = MemoryDefaults(suiteName: "AppNotes.FreshMigrationTests")!
        PreferencesMigration.migrateLegacyBundle(defaults: fresh)
        let preferences = AppPreferences(defaults: fresh)
        precondition(preferences.appearance == .system && preferences.language == .system && !preferences.hudEnabled)

        let legacy = MemoryDefaults(suiteName: "AppNotes.LegacyMigrationTests")!
        legacy.legacyValues = defaults.legacyValues
        PreferencesMigration.migrateLegacyBundle(defaults: legacy)
        let restored = AppPreferences(defaults: legacy)
        precondition(restored.appearance == .dark && restored.language == .english && restored.hudEnabled)
        precondition(legacy.object(forKey: "clipboardImport.changeCount") as? Int == 42)
    }

    private static func strings(in bundle: Bundle, language: String) throws -> [String: String] {
        let path = bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language)!
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: String]
    }
}
