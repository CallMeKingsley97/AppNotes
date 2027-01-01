import SwiftUI

struct CategoryMembershipItems: View {
    @EnvironmentObject private var preferences: AppPreferences
    let app: AppEntry
    @ObservedObject var store: CustomCategoryStore
    let onCreate: () -> Void

    var body: some View {
        ForEach(store.categories) { category in
            Toggle(category.name, isOn: Binding(
                get: { store.contains(app, in: category) },
                set: { store.setMembership(app, in: category, included: $0) }))
        }
        if !store.categories.isEmpty { Divider() }
        Button(action: onCreate) {
            Label(preferences.text("category.new"), systemImage: "folder.badge.plus")
        }
    }
}

struct CategoryPickerButton: View {
    @EnvironmentObject private var preferences: AppPreferences
    let app: AppEntry
    @ObservedObject var store: CustomCategoryStore
    let onCreate: () -> Void
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Label(preferences.text("category.addTo"), systemImage: "folder.badge.plus")
        }
        .buttonStyle(IconButtonStyle())
        .help(preferences.text("category.addTo"))
        .accessibilityLabel(preferences.text("category.addTo"))
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            CategoryPickerPanel(app: app, store: store) {
                isPresented = false
                onCreate()
            }
        }
    }
}

private struct CategoryPickerPanel: View {
    @EnvironmentObject private var preferences: AppPreferences
    let app: AppEntry
    @ObservedObject var store: CustomCategoryStore
    let onCreate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(preferences.text("category.addTo"))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)

            if store.categories.isEmpty {
                Text(preferences.text("category.editorHelp"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 5) {
                    ForEach(store.categories) { category in
                        CategoryPickerRow(
                            app: app,
                            category: category,
                            isSelected: store.contains(app, in: category)
                        ) {
                            store.setMembership(
                                app,
                                in: category,
                                included: !store.contains(app, in: category)
                            )
                        }
                    }
                }
            }

            Divider()

            Button(action: onCreate) {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                    Text(preferences.text("category.new"))
                        .font(.callout.weight(.medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(AppSurface.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(AppSurface.pill, in: Radius.shape(Radius.control))
                .contentShape(Radius.shape(Radius.control))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(preferences.text("category.new"))
        }
        .padding(14)
        .frame(width: 272)
        .elevatedCard()
    }
}

private struct CategoryPickerRow: View {
    let app: AppEntry
    let category: CustomAppCategory
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private var emblemTint: Color { isSelected ? AppSurface.ink : .secondary }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: isSelected ? "folder.fill" : "folder")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(emblemTint)
                    .frame(width: 22, height: 22)
                    .background(emblemTint.opacity(0.10), in: Radius.shape(Radius.control))

                Text(category.name)
                    .font(.callout.weight(isSelected ? .medium : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppSurface.ink)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                Radius.shape(Radius.control)
                    .fill(isSelected || isHovering ? AppSurface.pill : AppSurface.card)
            )
            .contentShape(Radius.shape(Radius.control))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(Motion.content(reduced: reduceMotion), value: isHovering)
        .animation(Motion.content(reduced: reduceMotion), value: isSelected)
        .accessibilityLabel(category.name)
        .accessibilityValue(isSelected ? "1" : "0")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct CategoryEditor: View {
    @EnvironmentObject private var preferences: AppPreferences
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CustomCategoryStore
    let category: CustomAppCategory?
    let including: AppEntry?
    let onCreate: (CustomAppCategory) -> Void
    @State private var name: String
    @FocusState private var focused: Bool

    init(store: CustomCategoryStore, category: CustomAppCategory? = nil, including: AppEntry? = nil,
         onCreate: @escaping (CustomAppCategory) -> Void = { _ in }) {
        self.store = store
        self.category = category
        self.including = including
        self.onCreate = onCreate
        _name = State(initialValue: category?.name ?? "")
    }

    private var validation: String? { store.nameError(name, excluding: category?.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeading(title: preferences.text(category == nil ? "category.new" : "category.rename"),
                subtitle: preferences.text("category.editorHelp"), symbol: "folder")
            DetailCard {
                Text(preferences.text("category.name")).font(.callout.weight(.medium))
                TextField(preferences.text("category.namePlaceholder"), text: $name)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .focused($focused)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .fieldChrome(focused: focused)
                    .accessibilityLabel(preferences.text("category.name"))
                    .accessibilityIdentifier("category.name")
                    .onSubmit(save)
                if let validation, !name.isEmpty {
                    Text(preferences.text(validation)).font(.caption).foregroundStyle(.secondary)
                }
                if let including {
                    Label(preferences.text("category.includeApp", including.name), systemImage: "plus.app")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error = store.errorKey {
                    Text(preferences.text(error)).font(.caption).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button(preferences.text("fetch.cancel")) { dismiss() }
                    .buttonStyle(AppActionStyle()).keyboardShortcut(.cancelAction)
                Button(preferences.text(category == nil ? "category.create" : "category.save"), action: save)
                    .buttonStyle(AppActionStyle(.primary)).keyboardShortcut(.defaultAction)
                    .disabled(validation != nil).accessibilityIdentifier("category.save")
            }
        }
        .padding(PageStyle.inset).frame(width: 460)
        .background(AppSurface.canvas)
        .onAppear { focused = true }
    }

    private func save() {
        guard validation == nil else { return }
        if let category {
            if store.rename(category, to: name) { dismiss() }
        } else if let created = store.create(name: name, including: including) {
            onCreate(created)
            dismiss()
        }
    }
}

struct CategoryAppsEditor: View {
    @EnvironmentObject private var preferences: AppPreferences
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CustomCategoryStore
    @ObservedObject var library: AppLibrary
    @ObservedObject var descriptionIndex = DescriptionIndex.shared
    @ObservedObject var descriptionPrefetcher = DescriptionPrefetcher.shared
    let category: CustomAppCategory
    @State private var query = ""
    @State private var scope: SearchScope = .all
    @State private var selectedPaths: Set<String>

    init(store: CustomCategoryStore, library: AppLibrary, category: CustomAppCategory) {
        self.store = store
        self.library = library
        self.category = category
        _selectedPaths = State(initialValue: Set(store.memberships.filter { $0.value.contains(category.id) }.keys))
    }

    private var visibleResults: [SearchResult] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let docs = descriptionIndex.documents(for: library.apps, note: { _ in "" },
                                              language: preferences.language.resolvedIdentifier(),
                                              includeDescriptions: preferences.searchDescriptionsEnabled)
        if term.isEmpty {
            return SearchEngine.search(docs, query: "", scope: .all)
        }
        return SearchEngine.search(docs, query: term, scope: scope)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                PageHeading(title: category.name, subtitle: preferences.text("category.manageHelp"), symbol: "folder")
                SearchField(text: $query, prompt: preferences.text("category.search"),
                            scope: $scope, index: descriptionIndex, prefetcher: descriptionPrefetcher)
            }
            .padding(PageStyle.inset)
            Divider()
            List {
                ForEach(visibleResults) { result in
                    Toggle(isOn: Binding(
                        get: { selectedPaths.contains(result.app.path) },
                        set: { included in
                            if included { selectedPaths.insert(result.app.path) }
                            else { selectedPaths.remove(result.app.path) }
                        })) {
                        HStack(spacing: 10) {
                            AppIcon(app: result.app, size: 32)
                            VStack(alignment: .leading, spacing: 3) {
                                HighlightedText(result.app.name,
                                                terms: result.matchedName ? result.nameMatchedTerms : [],
                                                font: .callout.weight(.medium))
                                    .lineLimit(1)
                                if result.matchedDescription, !result.matchedNote,
                                   let snippet = result.descriptionSnippet {
                                    DescriptionSnippetLabel(snippet: snippet,
                                                            terms: result.descriptionMatchedTerms,
                                                            font: .caption, lineLimit: 1)
                                } else {
                                    Text(result.app.path).font(.caption).foregroundStyle(.secondary)
                                        .lineLimit(1).truncationMode(.middle)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, 6).padding(.vertical, 5)
                    }
                    .toggleStyle(.checkbox).help(result.app.path)
                    .accessibilityLabel(result.app.name)
                    .accessibilityIdentifier("category.app." + result.app.path)
                    .accessibilityValue(SearchResultPresentation.matchSources(for: result, preferences: preferences))
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .overlay {
                if visibleResults.isEmpty {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        EmptyState(symbol: "magnifyingglass", title: preferences.text("search.noResults"),
                                   message: preferences.text("category.searchHelp"), compact: true)
                    } else {
                        SearchEmptyStateView(scope: scope, apps: library.apps, index: descriptionIndex,
                                             prefetcher: descriptionPrefetcher, compact: true,
                                             onResetScope: { scope = .all })
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                if let error = store.errorKey {
                    Text(preferences.text(error)).font(.caption).foregroundStyle(.red)
                }
                HStack {
                    Text(preferences.text("category.selectedCount", library.apps.filter { selectedPaths.contains($0.path) }.count))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button(preferences.text("fetch.cancel")) { dismiss() }
                        .buttonStyle(AppActionStyle()).keyboardShortcut(.cancelAction)
                    Button(preferences.text("category.save")) {
                        if store.update(category, apps: library.apps, selectedPaths: selectedPaths) { dismiss() }
                    }
                    .buttonStyle(AppActionStyle(.primary)).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("category.saveApps")
                }
            }
            .padding(20)
        }
        .frame(width: 540, height: 560)
        .background(AppSurface.canvas)
        .onAppear { scope = .all }
        .onChange(of: query) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { scope = .all }
        }
    }
}
