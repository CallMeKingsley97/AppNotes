import Foundation

/// 搜索范围：全部、名称、备注、描述。
enum SearchScope: String, CaseIterable, Identifiable, Sendable {
    case all, name, note, description

    var id: Self { self }

    /// 本地化键，取值 `search.scope.<rawValue>`。
    var titleKey: String { "search.scope.\(rawValue)" }
}

/// 搜索命中的字段。
enum SearchMatchField: String, Hashable, Sendable {
    case name, identifier, note, description
}

/// 单个应用的搜索结果与命中信息。
struct SearchResult: Identifiable, Equatable, Sendable {
    let app: AppEntry
    let matchedFields: Set<SearchMatchField>
    let terms: [String]
    let nameMatchedTerms: [String]
    let noteMatchedTerms: [String]
    let descriptionMatchedTerms: [String]
    let descriptionSnippet: String?

    var id: String { app.id }
    var matchedName: Bool { matchedFields.contains(.name) }
    var matchedNote: Bool { matchedFields.contains(.note) }
    var matchedDescription: Bool { matchedFields.contains(.description) }
}

/// 搜索输入：应用、备注与可选的商店描述（含预计算的规范化文本）。
struct SearchDocument: Sendable {
    let app: AppEntry
    let note: String
    let description: String?
    let normalizedDescription: String?

    init(app: AppEntry, note: String, description: String? = nil, normalizedDescription: String? = nil) {
        self.app = app
        self.note = note
        self.description = description
        self.normalizedDescription = normalizedDescription
    }
}

/// 纯 Foundation 搜索核心：规范化、范围过滤、多词匹配、分层排序、摘要与高亮区间。
enum SearchEngine {
    static let snippetContextRadius = 25

    private static let matchOptions: String.CompareOptions = [
        .caseInsensitive, .diacriticInsensitive, .widthInsensitive
    ]
    private static let matchLocale = Locale(identifier: "en_US_POSIX")

    // MARK: - 规范化

    /// 忽略大小写、变音、全半角差异，并把连续空白/换行/全角空格折叠为单个空格后去除首尾空白。
    static func normalize(_ text: String) -> String {
        let compatibility = text.precomposedStringWithCompatibilityMapping
        let folded = compatibility.folding(options: matchOptions, locale: matchLocale)
        return foldWhitespace(folded)
    }

    /// 按空白（含全角空格）拆分查询，按规范化结果去重并保留首次出现的原始词。
    static func queryTokens(_ query: String) -> [String] {
        var seen = Set<String>()
        var tokens: [String] = []
        for part in query.split(whereSeparator: { $0.isWhitespace }) {
            let token = String(part)
            let key = normalize(token)
            guard !key.isEmpty else { continue }
            if seen.insert(key).inserted {
                tokens.append(token)
            }
        }
        return tokens
    }

    static func normalizedQuery(_ tokens: [String]) -> String {
        normalize(tokens.joined(separator: " "))
    }

    // MARK: - 高亮与摘要

    /// 对原文查找每个非空词的全部出现区间，排序并合并重叠区间。
    static func highlightRanges(in text: String, terms: [String]) -> [Range<String.Index>] {
        guard !text.isEmpty else { return [] }
        var ranges: [Range<String.Index>] = []
        for term in terms where !term.isEmpty {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let range = text.range(of: term, options: matchOptions,
                                         range: searchStart..<text.endIndex, locale: matchLocale) {
                ranges.append(range)
                searchStart = range.upperBound
            }
        }
        guard !ranges.isEmpty else { return [] }
        ranges.sort { lhs, rhs in
            if lhs.lowerBound != rhs.lowerBound { return lhs.lowerBound < rhs.lowerBound }
            return lhs.upperBound < rhs.upperBound
        }
        var merged: [Range<String.Index>] = []
        for range in ranges {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                let upper = last.upperBound > range.upperBound ? last.upperBound : range.upperBound
                merged[merged.count - 1] = last.lowerBound..<upper
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    /// 在折叠空白后的描述中截取最早命中词前后各约 `radius` 个字符的摘要，截断侧追加省略号。
    static func snippet(for description: String, terms: [String], radius: Int = snippetContextRadius) -> String? {
        let collapsed = foldWhitespace(description)
        guard !collapsed.isEmpty else { return nil }
        let span = max(radius, 0)
        var earliest: Range<String.Index>?
        for term in terms where !term.isEmpty {
            guard let range = collapsed.range(of: term, options: matchOptions,
                                              range: collapsed.startIndex..<collapsed.endIndex,
                                              locale: matchLocale) else { continue }
            if let current = earliest {
                if range.lowerBound < current.lowerBound { earliest = range }
            } else {
                earliest = range
            }
        }
        guard let hit = earliest else { return nil }
        let start = collapsed.index(hit.lowerBound, offsetBy: -span, limitedBy: collapsed.startIndex)
            ?? collapsed.startIndex
        let end = collapsed.index(hit.upperBound, offsetBy: span, limitedBy: collapsed.endIndex)
            ?? collapsed.endIndex
        let prefix = start > collapsed.startIndex ? "…" : ""
        let suffix = end < collapsed.endIndex ? "…" : ""
        return prefix + String(collapsed[start..<end]) + suffix
    }

    // MARK: - 搜索

    /// query 去空白为空时返回全部文档按名称排序（忽略 scope）；否则按范围过滤、所有词 AND / 字段 OR、分层排序后截断。
    static func search(_ documents: [SearchDocument], query: String, scope: SearchScope,
                       limit: Int? = nil) -> [SearchResult] {
        let tokens = queryTokens(query)
        if tokens.isEmpty {
            let sorted = documents.sorted { lhs, rhs in
                let order = lhs.app.name.localizedCaseInsensitiveCompare(rhs.app.name)
                if order != .orderedSame { return order == .orderedAscending }
                return lhs.app.id < rhs.app.id
            }
            let results = sorted.map { document in
                SearchResult(app: document.app, matchedFields: [], terms: [],
                             nameMatchedTerms: [], noteMatchedTerms: [],
                             descriptionMatchedTerms: [], descriptionSnippet: nil)
            }
            return applyLimit(results, limit: limit)
        }

        let normalizedTokens = tokens.map(normalize)
        let queryNorm = normalizedTokens.joined(separator: " ")
        let allowed = allowedFields(for: scope)
        var scored: [(tier: Int, result: SearchResult)] = []
        scored.reserveCapacity(documents.count)

        for document in documents {
            let app = document.app
            let nameNorm = normalize(app.name)
            let fileNorm = normalize(app.fileName)
            let bundleNorm = normalize(app.bundleID ?? "")
            let noteNorm = normalize(document.note)
            let descriptionNorm = document.normalizedDescription ?? normalize(document.description ?? "")

            var fields = Set<SearchMatchField>()
            var nameTerms: [String] = []
            var noteTerms: [String] = []
            var descriptionTerms: [String] = []
            var matchedAll = true

            for (token, tokenNorm) in zip(tokens, normalizedTokens) {
                var matched = false
                if allowed.contains(.name), nameNorm.contains(tokenNorm) {
                    fields.insert(.name)
                    nameTerms.append(token)
                    matched = true
                }
                if allowed.contains(.identifier),
                   fileNorm.contains(tokenNorm) || bundleNorm.contains(tokenNorm) {
                    fields.insert(.identifier)
                    matched = true
                }
                if allowed.contains(.note), noteNorm.contains(tokenNorm) {
                    fields.insert(.note)
                    noteTerms.append(token)
                    matched = true
                }
                if allowed.contains(.description), descriptionNorm.contains(tokenNorm) {
                    fields.insert(.description)
                    descriptionTerms.append(token)
                    matched = true
                }
                if !matched {
                    matchedAll = false
                    break
                }
            }
            guard matchedAll else { continue }

            let tier: Int
            if fields.contains(.name) {
                tier = (nameNorm == queryNorm || nameNorm.hasPrefix(queryNorm)) ? 0 : 1
            } else if fields.contains(.note) {
                tier = 2
            } else if fields.contains(.description) {
                tier = 3
            } else {
                tier = 4
            }

            let snippet: String?
            if fields.contains(.description) && !fields.contains(.note) {
                snippet = Self.snippet(for: document.description ?? "", terms: descriptionTerms)
            } else {
                snippet = nil
            }

            let result = SearchResult(app: app, matchedFields: fields, terms: tokens,
                                      nameMatchedTerms: nameTerms, noteMatchedTerms: noteTerms,
                                      descriptionMatchedTerms: descriptionTerms,
                                      descriptionSnippet: snippet)
            scored.append((tier, result))
        }

        scored.sort { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            let order = lhs.result.app.name.localizedCaseInsensitiveCompare(rhs.result.app.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.result.app.id < rhs.result.app.id
        }
        return applyLimit(scored.map(\.result), limit: limit)
    }

    // MARK: - Helpers

    private static func allowedFields(for scope: SearchScope) -> Set<SearchMatchField> {
        switch scope {
        case .all: return [.name, .identifier, .note, .description]
        case .name: return [.name, .identifier]
        case .note: return [.note]
        case .description: return [.description]
        }
    }

    private static func applyLimit(_ results: [SearchResult], limit: Int?) -> [SearchResult] {
        guard let limit else { return results }
        return Array(results.prefix(max(limit, 0)))
    }

    private static func foldWhitespace(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var pendingSpace = false
        for character in text {
            if character.isWhitespace {
                if !result.isEmpty { pendingSpace = true }
            } else {
                if pendingSpace {
                    result.append(" ")
                    pendingSpace = false
                }
                result.append(character)
            }
        }
        return result
    }
}
