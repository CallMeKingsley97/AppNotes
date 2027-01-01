import Foundation

@main
struct SearchEngineTests {
    static func main() {
        testNormalize()
        testQueryTokens()
        testEmptyQuery()
        testScopesAndIdentifier()
        testMultiWordAndAcrossFields()
        testTiersAndOrdering()
        testSnippet()
        testSnippetConditions()
        testHighlightRanges()
        testPrecomputedNormalizedDescription()
        print("Passed: SearchEngine normalization, tokens, scopes, multi-word AND, five tiers, ordering, empty query, limit, snippets and highlight ranges.")
    }

    // MARK: - Helpers

    private static func app(_ name: String, path: String? = nil, bundleID: String? = "com.example." + "app",
                            appStoreID: Int64? = nil, country: String? = "us",
                            origin: AppOrigin = .installed) -> AppEntry {
        AppEntry(path: path ?? "/Applications/\(name).app", name: name, bundleID: bundleID,
                 version: "1.0", appStoreID: appStoreID, storefrontCountryCode: country, origin: origin)
    }

    private static func substrings(_ ranges: [Range<String.Index>], in text: String) -> [String] {
        ranges.map { String(text[$0]) }
    }

    // MARK: - normalize

    private static func testNormalize() {
        precondition(SearchEngine.normalize("  Café  ＡＢＣ１２３\n\t灵感　笔记  ") == "cafe abc123 灵感 笔记")
        precondition(SearchEngine.normalize("Café") == "cafe")
        precondition(SearchEngine.normalize("CAFÉ") == "cafe")
        precondition(SearchEngine.normalize("ＡＢＣ") == "abc")
        precondition(SearchEngine.normalize("１２３") == "123")
        precondition(SearchEngine.normalize("a\n\nb\tc\u{3000}d") == "a b c d")
        precondition(SearchEngine.normalize(" \n\t\u{3000} ") == "")
        precondition(SearchEngine.normalize("") == "")
        // NFKC compatibility mapping normalizes ligatures and circled digits.
        precondition(SearchEngine.normalize("ﬁle ①") == "file 1")
        precondition(SearchEngine.normalize("OCR") == "ocr")
    }

    // MARK: - queryTokens

    private static func testQueryTokens() {
        precondition(SearchEngine.queryTokens("").isEmpty)
        precondition(SearchEngine.queryTokens(" \n\t\u{3000} ").isEmpty)
        precondition(SearchEngine.queryTokens("  Cafe   CAFÉ　café  ") == ["Cafe"],
                     "Tokens must be deduplicated by normalized key while preserving the first original token")
        precondition(SearchEngine.queryTokens("OCR ｏｃｒ OCR") == ["OCR"])
        precondition(SearchEngine.queryTokens("alpha\tbeta\ngamma") == ["alpha", "beta", "gamma"])
        precondition(SearchEngine.queryTokens("文字 編集　OCR") == ["文字", "編集", "OCR"])
        precondition(SearchEngine.normalizedQuery(["Cafe", "OCR"]) == "cafe ocr")
        precondition(SearchEngine.normalizedQuery([]) == "")
    }

    // MARK: - Empty query

    private static func testEmptyQuery() {
        let docs = [
            SearchDocument(app: app("beta", path: "/Applications/beta.app", bundleID: "com.example.beta"),
                           note: "note", description: "desc", normalizedDescription: "desc"),
            SearchDocument(app: app("Alpha", path: "/Applications/AlphaB.app", bundleID: "com.example.ab"),
                           note: "", description: nil),
            SearchDocument(app: app("alpha", path: "/Applications/AlphaA.app", bundleID: "com.example.aa"),
                           note: "x", description: "y")
        ]
        for scope in SearchScope.allCases {
            let results = SearchEngine.search(docs, query: "   ", scope: scope)
            precondition(results.map(\.app.id) == ["/Applications/AlphaA.app", "/Applications/AlphaB.app", "/Applications/beta.app"],
                         "Empty query ignores scope and sorts by name then id")
            precondition(results.allSatisfy { $0.matchedFields.isEmpty && $0.terms.isEmpty &&
                $0.nameMatchedTerms.isEmpty && $0.noteMatchedTerms.isEmpty &&
                $0.descriptionMatchedTerms.isEmpty && $0.descriptionSnippet == nil })
            precondition(results.allSatisfy { !$0.matchedName && !$0.matchedNote && !$0.matchedDescription })
        }
        let limited = SearchEngine.search(docs, query: "", scope: .note, limit: 2)
        precondition(limited.map(\.app.id) == ["/Applications/AlphaA.app", "/Applications/AlphaB.app"])
        precondition(SearchEngine.search(docs, query: "", scope: .all, limit: 0).isEmpty)
        precondition(SearchEngine.search(docs, query: "", scope: .all, limit: -1).isEmpty)
        precondition(SearchEngine.search(docs, query: "", scope: .all, limit: 99).count == 3)
    }

    // MARK: - Scopes

    private static func testScopesAndIdentifier() {
        let doc = SearchDocument(
            app: app("ZetaName", path: "/Applications/ZetaFile.app", bundleID: "com.example.zeta"),
            note: "ZetaNote", description: "ZetaDescription", normalizedDescription: "zetadescription")
        let docs = [doc]

        func fields(_ query: String, _ scope: SearchScope) -> Set<SearchMatchField> {
            SearchEngine.search(docs, query: query, scope: scope).first?.matchedFields ?? []
        }

        // Name token.
        precondition(fields("zetaname", .all) == [.name])
        precondition(fields("zetaname", .name) == [.name])
        precondition(fields("zetaname", .note).isEmpty)
        precondition(fields("zetaname", .description).isEmpty)
        // Note token.
        precondition(fields("zetanote", .all) == [.note])
        precondition(fields("zetanote", .note) == [.note])
        precondition(fields("zetanote", .name).isEmpty)
        precondition(fields("zetanote", .description).isEmpty)
        // Description token.
        precondition(fields("zetadescription", .all) == [.description])
        precondition(fields("zetadescription", .description) == [.description])
        precondition(fields("zetadescription", .name).isEmpty)
        precondition(fields("zetadescription", .note).isEmpty)
        // Identifier tokens (fileName and bundleID) are searchable in .all and .name only.
        precondition(fields("zetafile", .all) == [.identifier])
        precondition(fields("zetafile", .name) == [.identifier])
        precondition(fields("zetafile", .note).isEmpty)
        precondition(fields("zetafile", .description).isEmpty)
        precondition(fields("com.example.zeta", .all) == [.identifier])
        precondition(fields("com.example.zeta", .name) == [.identifier])
        // Case, diacritic and full-width insensitivity.
        precondition(fields("ＺＥＴＡＮＡＭＥ", .all) == [.name])
        precondition(fields("zetaFILE", .name) == [.identifier])

        // A token present in note and description returns both fields; snippet only when note is not matched.
        let shared = SearchDocument(app: app("Sample"), note: "shared token", description: "shared description")
        let sharedAll = SearchEngine.search([shared], query: "shared", scope: .all).first!
        precondition(sharedAll.matchedFields == [.note, .description])
        precondition(sharedAll.descriptionSnippet == nil, "Note match suppresses description snippet")
        let sharedNote = SearchEngine.search([shared], query: "shared", scope: .note).first!
        precondition(sharedNote.matchedFields == [.note] && sharedNote.descriptionSnippet == nil)
        let sharedDescription = SearchEngine.search([shared], query: "shared", scope: .description).first!
        precondition(sharedDescription.matchedFields == [.description])
        precondition(sharedDescription.descriptionSnippet == "shared description",
                     "Description-only scope can produce a snippet even when the note also contains the term")

        // Cascading scope still produces description snippet in .all when note is matched; verify token mapping.
        precondition(sharedAll.noteMatchedTerms == ["shared"] && sharedAll.descriptionMatchedTerms == ["shared"])
        precondition(sharedAll.nameMatchedTerms.isEmpty)
    }

    // MARK: - Multi-word AND

    private static func testMultiWordAndAcrossFields() {
        let a = SearchDocument(
            app: app("Pixelmator Pro", path: "/Applications/PM Pro.app", bundleID: "com.example.pm"),
            note: "图像编辑", description: "Advanced photo editing with machine learning")
        let b = SearchDocument(app: app("Photo", path: "/Applications/Photo.app", bundleID: "com.example.photo"),
                               note: "", description: "Photo viewer")
        let c = SearchDocument(app: app("Editor", path: "/Applications/Editor.app", bundleID: "com.example.editor"),
                               note: "pixelmator 图像", description: "no english word here")
        let docs = [a, b, c]

        // Each token must match at least one allowed field; tokens may match different fields.
        let combined = SearchEngine.search(docs, query: "pixelmator 图像 photo", scope: .all)
        precondition(combined.map(\.app.name) == ["Pixelmator Pro"])
        precondition(combined[0].matchedFields == [.name, .note, .description])
        precondition(combined[0].nameMatchedTerms == ["pixelmator"])
        precondition(combined[0].noteMatchedTerms == ["图像"])
        precondition(combined[0].descriptionMatchedTerms == ["photo"])
        precondition(combined[0].descriptionSnippet == nil, "Note also matched, so the description snippet must be suppressed")

        // Cross-field AND without note match produces a snippet.
        let nameAndDescription = SearchEngine.search(docs, query: "pixelmator photo", scope: .all)
        precondition(nameAndDescription.map(\.app.name) == ["Pixelmator Pro"])
        precondition(nameAndDescription[0].matchedFields == [.name, .description])
        precondition(nameAndDescription[0].descriptionSnippet == "Advanced photo editing with machine lea…")
        precondition(nameAndDescription[0].nameMatchedTerms == ["pixelmator"])
        precondition(nameAndDescription[0].descriptionMatchedTerms == ["photo"])
        precondition(nameAndDescription[0].noteMatchedTerms.isEmpty)

        // Missing any token yields no result, even when the other tokens match.
        precondition(SearchEngine.search(docs, query: "pixelmator 图像 photo missing", scope: .all).isEmpty)
        let deduped = SearchEngine.search(docs, query: "pixelmator 图像 图像", scope: .all)
        precondition(deduped.map(\.app.name) == ["Pixelmator Pro", "Editor"])
        precondition(deduped[0].terms == ["pixelmator", "图像"])

        // Duplicate tokens are deduplicated and case/width-insensitive.
        let allCases = SearchEngine.search(docs, query: "PIXELMATOR　ｐｈｏｔｏ pixelmator", scope: .all)
        precondition(allCases.map(\.app.name) == ["Pixelmator Pro"])
        precondition(allCases[0].terms == ["PIXELMATOR", "ｐｈｏｔｏ"])
        precondition(allCases[0].matchedFields == [.name, .description])
    }

    // MARK: - Tiers & ordering

    private static func testTiersAndOrdering() {
        let docs = [
            SearchDocument(app: app("Tool", path: "/Applications/OrbitHelper.app", bundleID: "com.example.tool"), note: ""),
            SearchDocument(app: app("Sky", path: "/Applications/Sky.app", bundleID: "com.example.sky"), note: "",
                           description: "orbit path"),
            SearchDocument(app: app("Notebook", path: "/Applications/Notebook.app", bundleID: "com.example.notebook"),
                           note: "orbit focus"),
            SearchDocument(app: app("Gamma Orbit", path: "/Applications/Gamma Orbit.app", bundleID: "com.example.gamma"), note: ""),
            SearchDocument(app: app("Alpha Orbit", path: "/Applications/Alpha Orbit.app", bundleID: "com.example.alpha"), note: ""),
            SearchDocument(app: app("Orbit Notes", path: "/Applications/Orbit Notes.app", bundleID: "com.example.orbitnotes"), note: ""),
            SearchDocument(app: app("Orbit", path: "/Applications/Orbit.app", bundleID: "com.example.orbit"), note: ""),
            SearchDocument(app: app("Orbit", path: "/Applications/OrbitB.app", bundleID: "com.example.orbitb"), note: ""),
            SearchDocument(app: app("Orbit", path: "/Applications/OrbitA.app", bundleID: "com.example.orbita"), note: "")
        ]
        let results = SearchEngine.search(docs, query: "ORBIT", scope: .all)
        precondition(results.map(\.app.name) == [
            "Orbit", "Orbit", "Orbit", "Orbit Notes",
            "Alpha Orbit", "Gamma Orbit",
            "Notebook",
            "Sky",
            "Tool"
        ], "Tier order: prefix/exact name, contains name, note, description, identifier; then name and id")
        // Same name falls back to app.id (path) ascending.
        precondition(results.prefix(3).map(\.app.id) == [
            "/Applications/Orbit.app", "/Applications/OrbitA.app", "/Applications/OrbitB.app"
        ])
        precondition(results[0].matchedName && results[3].matchedName)
        precondition(results[4].matchedName && results[5].matchedName)
        precondition(results[6].matchedFields == [.note] && !results[6].matchedName)
        precondition(results[7].matchedFields == [.description] && results[7].descriptionSnippet != nil)
        precondition(results[8].matchedFields == [.identifier])
        precondition(results[0].terms == ["ORBIT"])

        // Exact vs prefix multi-word query.
        let prefixDocs = [
            SearchDocument(app: app("Orbit Notes", path: "/Applications/ON.app", bundleID: "com.example.on"), note: ""),
            SearchDocument(app: app("Orbit Notes Pro", path: "/Applications/ONP.app", bundleID: "com.example.onp"), note: ""),
            SearchDocument(app: app("Scribble", path: "/Applications/S.app", bundleID: "com.example.s"), note: "orbit notes")
        ]
        let prefixResults = SearchEngine.search(prefixDocs, query: "orbit notes", scope: .all)
        precondition(prefixResults.map(\.app.name) == ["Orbit Notes", "Orbit Notes Pro", "Scribble"])
        precondition(prefixResults.map(\.matchedFields) == [[.name], [.name], [.note]])

        // Limit applies after sorting.
        let limited = SearchEngine.search(docs, query: "orbit", scope: .all, limit: 3)
        precondition(limited.map(\.app.name) == ["Orbit", "Orbit", "Orbit"])
        precondition(limited.map(\.app.id) == results.prefix(3).map(\.app.id))
    }

    // MARK: - Snippet

    private static func testSnippet() {
        // Middle hit with radius 5 on both sides.
        precondition(SearchEngine.snippet(for: "0123456789HELLOabcdefghij", terms: ["hello"], radius: 5)
                     == "…56789HELLOabcde…")
        // Hit at start: no prefix ellipsis, suffix ellipsis when truncated.
        precondition(SearchEngine.snippet(for: "HELLO world", terms: ["hello"], radius: 3) == "HELLO wo…")
        // Hit at end: prefix ellipsis, no suffix ellipsis.
        precondition(SearchEngine.snippet(for: "world HELLO", terms: ["hello"], radius: 3) == "…ld HELLO")
        // Whole description fits: no ellipses.
        precondition(SearchEngine.snippet(for: "say HELLO now", terms: ["hello"], radius: 25) == "say HELLO now")
        // Whitespace (newlines, tabs, ideographic space) is folded before windowing.
        precondition(SearchEngine.snippet(for: "line1\n\nline2   HELLO\tline3\u{3000}end", terms: ["hello"], radius: 25)
                     == "line1 line2 HELLO line3 end")
        // Case / diacritic / full-width insensitive matching preserves original text.
        let accented = SearchEngine.snippet(for: "x Café ＡＢＣ y", terms: ["cafe"], radius: 25)
        precondition(accented == "x Café ＡＢＣ y")
        let fullWidth = SearchEngine.snippet(for: "x Café ＡＢＣ y", terms: ["abc"], radius: 25)
        precondition(fullWidth == "x Café ＡＢＣ y")
        // Earliest occurrence across multiple terms wins.
        precondition(SearchEngine.snippet(for: "one two three one", terms: ["three", "two"], radius: 2)
                     == "…e two t…")
        // Radius zero returns only the matched term with ellipses on both truncated sides.
        precondition(SearchEngine.snippet(for: "abc HELLO xyz", terms: ["hello"], radius: 0) == "…HELLO…")
        // No match / empty inputs.
        precondition(SearchEngine.snippet(for: "no match here", terms: ["hello"]) == nil)
        precondition(SearchEngine.snippet(for: "", terms: ["hello"]) == nil)
        precondition(SearchEngine.snippet(for: "   \n\t", terms: ["hello"]) == nil)
        precondition(SearchEngine.snippet(for: "hello", terms: []) == nil)
        precondition(SearchEngine.snippet(for: "hello", terms: [""]) == nil)
        precondition(SearchEngine.snippetContextRadius == 25)
    }

    // MARK: - Snippet conditions in search

    private static func testSnippetConditions() {
        let descriptionOnly = SearchDocument(
            app: app("One"), note: "", description: "A very long description containing the target word ocean in the middle of many other words")
        let noteAndDescription = SearchDocument(
            app: app("Two"), note: "ocean note", description: "ocean description")
        let nameOnly = SearchDocument(app: app("Ocean App"), note: "ocean note", description: "ocean description")
        let docs = [descriptionOnly, noteAndDescription, nameOnly]

        let results = SearchEngine.search(docs, query: "ocean", scope: .all)
        precondition(results.map(\.app.name) == ["Ocean App", "Two", "One"])
        let one = results.first { $0.app.name == "One" }!
        precondition(one.matchedDescription && !one.matchedNote && one.matchedName == false)
        precondition(one.descriptionSnippet != nil && one.descriptionSnippet!.contains("ocean"))
        let two = results.first { $0.app.name == "Two" }!
        precondition(two.matchedNote && two.matchedDescription && two.descriptionSnippet == nil,
                     "Note match takes precedence and suppresses description snippet")
        let oceanApp = results.first { $0.app.name == "Ocean App" }!
        precondition(oceanApp.matchedName && oceanApp.matchedNote && oceanApp.matchedDescription)
        precondition(oceanApp.descriptionSnippet == nil)

        // Description matched without an actual substring in original description yields no snippet.
        let inconsistent = SearchDocument(app: app("Three"), note: "", description: "original text",
                                          normalizedDescription: "something else")
        let none = SearchEngine.search([inconsistent], query: "something", scope: .description).first!
        precondition(none.matchedDescription && none.descriptionSnippet == nil)
    }

    // MARK: - Highlight ranges

    private static func testHighlightRanges() {
        // Multiple terms are sorted and overlapping ranges merged.
        let mergedText = "foobar"
        let merged = SearchEngine.highlightRanges(in: mergedText, terms: ["bar", "foo", "ob"])
        precondition(substrings(merged, in: mergedText) == ["foobar"])

        // Same-start overlapping ranges keep the longest upper bound.
        let sameStartText = "abc"
        let sameStart = SearchEngine.highlightRanges(in: sameStartText, terms: ["ab", "abc"])
        precondition(substrings(sameStart, in: sameStartText) == ["abc"])

        // Non-overlapping ranges are sorted by position regardless of term order.
        let separateText = "alpha beta gamma"
        let separate = SearchEngine.highlightRanges(in: separateText, terms: ["gamma", "alpha"])
        precondition(substrings(separate, in: separateText) == ["alpha", "gamma"])

        // Repeated occurrences separated by whitespace are returned individually.
        let repeatedText = "foo foo foo"
        let repeated = SearchEngine.highlightRanges(in: repeatedText, terms: ["foo"])
        precondition(substrings(repeated, in: repeatedText) == ["foo", "foo", "foo"])

        // Case, diacritic and full-width insensitivity.
        let variedText = "Café ＡＢＣ café"
        let varied = SearchEngine.highlightRanges(in: variedText, terms: ["cafe", "abc"])
        precondition(substrings(varied, in: variedText) == ["Café", "ＡＢＣ", "café"])

        // Invalid/empty inputs.
        precondition(SearchEngine.highlightRanges(in: "", terms: ["a"]).isEmpty)
        precondition(SearchEngine.highlightRanges(in: "abc", terms: []).isEmpty)
        precondition(SearchEngine.highlightRanges(in: "abc", terms: [""]).isEmpty)
        precondition(SearchEngine.highlightRanges(in: "abc", terms: ["zzz"]).isEmpty)
    }

    // MARK: - Precomputed normalized description

    private static func testPrecomputedNormalizedDescription() {
        let doc = SearchDocument(
            app: app("Precomputed", bundleID: "com.example.precomputed"), note: "",
            description: "Café UniqueTerm 描述", normalizedDescription: SearchEngine.normalize("Café UniqueTerm 描述"))
        let hit = SearchEngine.search([doc], query: "uniqueTerm", scope: .description).first!
        precondition(hit.matchedDescription)
        precondition(hit.descriptionSnippet == "Café UniqueTerm 描述")
        let miss = SearchEngine.search([doc], query: "absent", scope: .description)
        precondition(miss.isEmpty)

        // Chinese substring matching and full-width query normalization.
        let chinese = SearchDocument(app: app("笔记"), note: "记录灵感", description: "支持本地保存与快捷搜索")
        precondition(SearchEngine.search([chinese], query: "快捷", scope: .description).count == 1)
        precondition(SearchEngine.search([chinese], query: "灵感", scope: .note).count == 1)
        precondition(SearchEngine.search([chinese], query: "笔记", scope: .name).count == 1)
        precondition(SearchEngine.search([chinese], query: "快捷", scope: .note).isEmpty)
        precondition(SearchEngine.search([chinese], query: "ｑｕｉｃｋ", scope: .description).isEmpty)
    }
}
