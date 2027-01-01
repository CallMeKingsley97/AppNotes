import SwiftUI

/// 搜索范围菜单：短标签、四范围勾选、底部索引状态与重试入口。
struct SearchScopeMenu: View {
    @EnvironmentObject private var preferences: AppPreferences
    @Binding var scope: SearchScope
    @ObservedObject var index: DescriptionIndex
    @ObservedObject var prefetcher: DescriptionPrefetcher

    init(scope: Binding<SearchScope>, index: DescriptionIndex, prefetcher: DescriptionPrefetcher) {
        _scope = scope
        _index = ObservedObject(wrappedValue: index)
        _prefetcher = ObservedObject(wrappedValue: prefetcher)
    }

    private var isActive: Bool { scope != .all }

    private var statusText: String {
        if !preferences.searchDescriptionsEnabled {
            return preferences.text("search.index.disabled")
        }
        let status = prefetcher.status
        if status.isRunning {
            return preferences.text("search.index.progress", status.completed, status.total)
        }
        if let key = status.lastErrorKey {
            return preferences.text(key)
        }
        if status.failed > 0 {
            return preferences.text("search.index.failed")
        }
        return preferences.text("search.index.idle", index.records.count)
    }

    var body: some View {
        Menu {
            ForEach(SearchScope.allCases) { option in
                Toggle(preferences.text(option.titleKey), isOn: Binding(
                    get: { scope == option },
                    set: { isOn in if isOn { scope = option } }))
            }
            Divider()
            Text(statusText)
            if preferences.searchDescriptionsEnabled && !prefetcher.status.isRunning {
                Button(preferences.text("search.index.retry")) { prefetcher.retry() }
            }
        } label: {
            HStack(spacing: 3) {
                Text(preferences.text(scope.titleKey))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(.system(size: 11, weight: isActive ? .semibold : .regular))
            .foregroundStyle(isActive ? AppSurface.accent : AppSurface.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(isActive ? AppSurface.accent.opacity(0.14) : AppSurface.pill, in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(preferences.text("search.scope.menu"))
    }
}

/// 把命中词用字重与颜色同时高亮的文本。
struct HighlightedText: View {
    private let text: String
    private let terms: [String]
    private let font: Font
    private let color: Color
    private let highlightColor: Color

    init(_ text: String, terms: [String], font: Font = .system(size: 13),
         color: Color = .primary, highlightColor: Color = AppSurface.accent) {
        self.text = text
        self.terms = terms
        self.font = font
        self.color = color
        self.highlightColor = highlightColor
    }

    var body: some View {
        combined
    }

    private var combined: Text {
        let ranges = terms.isEmpty ? [] : SearchEngine.highlightRanges(in: text, terms: terms)
        guard !ranges.isEmpty else {
            return Text(text).font(font).foregroundStyle(color)
        }
        var result = Text("")
        var cursor = text.startIndex
        for range in ranges {
            if cursor < range.lowerBound {
                result = result + Text(String(text[cursor..<range.lowerBound]))
                    .font(font).foregroundStyle(color)
            }
            result = result + Text(String(text[range]))
                .font(font.weight(.semibold)).foregroundStyle(highlightColor)
            cursor = range.upperBound
        }
        if cursor < text.endIndex {
            result = result + Text(String(text[cursor...])).font(font).foregroundStyle(color)
        }
        return result
    }
}

/// 描述命中时的来源胶囊 + 高亮上下文摘要。
struct DescriptionSnippetLabel: View {
    @EnvironmentObject private var preferences: AppPreferences
    private let snippet: String
    private let terms: [String]
    private let font: Font
    private let lineLimit: Int

    init(snippet: String, terms: [String], font: Font = .caption, lineLimit: Int = 1) {
        self.snippet = snippet
        self.terms = terms
        self.font = font
        self.lineLimit = lineLimit
    }

    var body: some View {
        HStack(spacing: 5) {
            Text(preferences.text("search.source.description"))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(AppSurface.accent)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(AppSurface.accent.opacity(0.14), in: Capsule())
                .fixedSize()
            HighlightedText(snippet, terms: terms, font: font, color: .secondary,
                            highlightColor: AppSurface.accent)
                .lineLimit(lineLimit)
        }
    }
}

/// 搜索结果副标题：描述命中优先摘要，其次备注高亮，否则保留原副标题。
struct SearchResultSubtitle: View {
    @EnvironmentObject private var preferences: AppPreferences
    private let result: SearchResult
    private let note: String
    private let suggestion: AppSuggestion?
    private let font: Font
    private let lineLimit: Int

    init(result: SearchResult, note: String, suggestion: AppSuggestion? = nil,
         font: Font = .caption, lineLimit: Int = 1) {
        self.result = result
        self.note = note
        self.suggestion = suggestion
        self.font = font
        self.lineLimit = lineLimit
    }

    var body: some View {
        if result.matchedDescription, !result.matchedNote, let snippet = result.descriptionSnippet {
            DescriptionSnippetLabel(snippet: snippet, terms: result.descriptionMatchedTerms,
                                    font: font, lineLimit: lineLimit)
        } else if note.isEmpty {
            Text(suggestion?.text ?? preferences.text("detail.noNote"))
                .font(font).foregroundStyle(.secondary).lineLimit(lineLimit)
        } else {
            HighlightedText(note, terms: result.matchedNote ? result.noteMatchedTerms : [],
                            font: font, color: .secondary)
                .lineLimit(lineLimit)
        }
    }
}

/// 查询非空但无结果时的搜索空状态：进度、失败重试、未收录、关闭提示、范围引导。
struct SearchEmptyStateView: View {
    @EnvironmentObject private var preferences: AppPreferences
    private let scope: SearchScope
    private let apps: [AppEntry]
    @ObservedObject private var index: DescriptionIndex
    @ObservedObject private var prefetcher: DescriptionPrefetcher
    private let compact: Bool
    private let onResetScope: () -> Void

    init(scope: SearchScope, apps: [AppEntry], index: DescriptionIndex,
         prefetcher: DescriptionPrefetcher, compact: Bool, onResetScope: @escaping () -> Void) {
        self.scope = scope
        self.apps = apps
        _index = ObservedObject(wrappedValue: index)
        _prefetcher = ObservedObject(wrappedValue: prefetcher)
        self.compact = compact
        self.onResetScope = onResetScope
    }

    private var descriptionScope: Bool { scope == .all || scope == .description }

    var body: some View {
        let enabled = preferences.searchDescriptionsEnabled
        let status = prefetcher.status
        let language = preferences.language.resolvedIdentifier()
        let coverage = index.coverage(for: apps, language: language)
        VStack(spacing: 12) {
            if enabled, descriptionScope, status.isRunning {
                EmptyState(symbol: "arrow.down.circle",
                           title: preferences.text("search.index.progress", status.completed, status.total),
                           message: preferences.text("search.index.fetching.help"),
                           compact: compact)
                ProgressView(value: Double(status.completed), total: Double(max(status.total, 1)))
                    .frame(maxWidth: 220)
            } else if enabled, descriptionScope, status.lastErrorKey != nil || status.failed > 0 {
                EmptyState(symbol: "exclamationmark.triangle",
                           title: preferences.text("search.index.failed"),
                           message: preferences.text(status.lastErrorKey ?? "search.index.error.failed"),
                           compact: compact)
                HStack(spacing: 8) {
                    Button(preferences.text("search.index.retry")) { prefetcher.retry() }
                        .buttonStyle(AppActionStyle())
                    if scope != .all {
                        Button(preferences.text("search.scope.switchAll")) { onResetScope() }
                            .buttonStyle(AppActionStyle())
                    }
                }
            } else if enabled, descriptionScope, coverage.covered < coverage.total {
                EmptyState(symbol: "magnifyingglass",
                           title: preferences.text("search.index.notice"),
                           message: preferences.text("search.index.notice.help"),
                           compact: compact)
                HStack(spacing: 8) {
                    Button(preferences.text("search.index.fetch")) { prefetcher.retry() }
                        .buttonStyle(AppActionStyle())
                    if scope != .all {
                        Button(preferences.text("search.scope.switchAll")) { onResetScope() }
                            .buttonStyle(AppActionStyle())
                    }
                }
            } else if !enabled, descriptionScope {
                EmptyState(symbol: "magnifyingglass",
                           title: preferences.text("search.noResults"),
                           message: preferences.text("search.noResults.descriptionOff"),
                           compact: compact)
                if scope != .all {
                    Button(preferences.text("search.scope.switchAll")) { onResetScope() }
                        .buttonStyle(AppActionStyle())
                }
            } else if scope != .all {
                EmptyState(symbol: "magnifyingglass",
                           title: preferences.text("search.noResults.scope"),
                           message: preferences.text("search.noResults.scope.help"),
                           compact: compact)
                Button(preferences.text("search.scope.switchAll")) { onResetScope() }
                    .buttonStyle(AppActionStyle())
            } else {
                EmptyState(symbol: "magnifyingglass",
                           title: preferences.text("search.noResults"),
                           message: preferences.text("search.tryAgain"),
                           compact: compact)
            }
        }
    }
}

/// 结果匹配来源的无障碍文案。
enum SearchResultPresentation {
    static func matchSources(for result: SearchResult, preferences: AppPreferences) -> String {
        var labels: [String] = []
        if result.matchedName { labels.append(preferences.text("search.match.name")) }
        if result.matchedNote { labels.append(preferences.text("search.match.note")) }
        if result.matchedDescription { labels.append(preferences.text("search.match.description")) }
        if result.matchedFields.contains(.identifier) { labels.append(preferences.text("search.match.identifier")) }
        return labels.joined(separator: preferences.text("search.match.separator"))
    }
}
