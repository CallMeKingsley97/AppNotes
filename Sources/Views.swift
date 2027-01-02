import SwiftUI
import AppKit

private enum LibraryFilter: String, CaseIterable, Identifiable {
    case all, noted, system, appStore, downloaded, manual
    var id: Self { self }
    var titleKey: String {
        switch self {
        case .all: return "library.all"
        case .noted: return "library.noted"
        default: return "category.\(rawValue)"
        }
    }
    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .noted: return "note.text"
        default: return AppCategory(rawValue: rawValue)!.symbolName
        }
    }
    func contains(_ app: AppEntry, store: NotesStore) -> Bool {
        switch self {
        case .all: return true
        case .noted: return !store.note(for: app.path).isEmpty
        default: return AppCategory.of(app).rawValue == rawValue
        }
    }
}

struct ManagerView: View {
    @EnvironmentObject private var preferences: AppPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store = NotesStore.shared
    @ObservedObject var suggestionStore = SuggestionStore.shared
    @ObservedObject var library = AppLibrary.shared
    @ObservedObject var detailsStore = AppDetailsStore.shared
    @ObservedObject var categoryStore = CustomCategoryStore.shared
    @ObservedObject var imports = ManualImportStore.shared
    @ObservedObject var monitor = PriceMonitorStore.shared
    @ObservedObject var monitorNavigation = MonitorNavigation.shared
    @ObservedObject var descriptionIndex = DescriptionIndex.shared
    @ObservedObject var descriptionPrefetcher = DescriptionPrefetcher.shared
    @ObservedObject var updateStore: UpdateStore = .shared
    @State private var monitorRouteID = UUID()
    @State private var eventSelection: UUID?
    @State private var watchSelection: String?
    @State private var query = ""
    @State private var scope: SearchScope = .all
    @State private var pendingSelection: String?
    @State private var selection: String?
    @State private var filter: String? = LibraryFilter.all.rawValue
    @State private var categoryEditor: CustomAppCategory?
    @State private var showingNewCategory = false
    @State private var newCategoryApp: AppEntry?
    @State private var managingCategory: CustomAppCategory?
    let onSettings: () -> Void
    let onSearch: () -> Void

    private var isMonitorPage: Bool { filter?.hasPrefix("monitor:") == true }
    private var activeFilter: LibraryFilter? { LibraryFilter(rawValue: filter ?? "") }
    private var activeCustomCategory: CustomAppCategory? {
        guard let filter, filter.hasPrefix("custom:") else { return nil }
        return categoryStore.categories.first { $0.id.uuidString == String(filter.dropFirst(7)) }
    }
    private var filtered: [SearchResult] {
        let allowed = library.apps.filter { app in
            activeFilter?.contains(app, store: store) ?? (activeCustomCategory.map { categoryStore.contains(app, in: $0) } ?? false)
        }
        let docs = descriptionIndex.documents(for: allowed, note: { store.note(for: $0.path) },
                                              language: preferences.language.resolvedIdentifier(),
                                              includeDescriptions: preferences.searchDescriptionsEnabled)
        return SearchEngine.search(docs, query: query, scope: scope)
    }
    private var selectedApp: AppEntry? { library.apps.first { $0.id == selection } }

    private var navigation: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 195, max: 240)
        } content: {
            Group {
                if filter == "monitor:reminders" {
                    PriceReminderList(monitor: monitor, selection: $eventSelection).id(monitorRouteID)
                } else if filter == "monitor:watches" {
                    PriceWatchList(monitor: monitor, selection: $watchSelection).id(monitorRouteID)
                } else { appList }
            }
            .navigationSplitViewColumnWidth(min: 250, ideal: 300, max: 380)
        } detail: {
            Group {
                if filter == "monitor:reminders" {
                    PriceReminderDetail(monitor: monitor, eventID: eventSelection)
                } else if filter == "monitor:watches" {
                    PriceWatchDetail(monitor: monitor, watchID: watchSelection)
                } else if let app = selectedApp {
                    DetailView(app: app, store: store, suggestionStore: suggestionStore, detailsStore: detailsStore,
                               categoryStore: categoryStore, imports: imports, library: library, monitor: monitor,
                               updateStore: updateStore,
                               onCreateCategory: { beginNewCategory(including: app) })
                        .id(app.id)
                        .transition(.opacity)
                } else {
                    EmptyState(symbol: "note.text", title: preferences.text("detail.empty"),
                               message: preferences.text("detail.empty.help"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(AppSurface.canvas)
                        .transition(.opacity)
                }
            }
            .animation(Motion.content(reduced: reduceMotion), value: selectedApp?.id)
            .navigationSplitViewColumnWidth(min: 380, ideal: 520)
        }
    }

    var body: some View {
        navigation
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: onSearch) {
                    Label(preferences.text("menu.search"), systemImage: "magnifyingglass")
                }
                .help(preferences.text("menu.search") + "  ⌃⌥N")
                Button(action: onSettings) {
                    Label(preferences.text("settings.open"), systemImage: "gearshape")
                }
                .help(preferences.text("settings.open") + "  ⌘,")
            }
        }
        .frame(minWidth: 880, minHeight: 580)
        .onAppear {
            library.scanIfNeeded()
            consumeMonitorNavigation()
            if imports.focusPath == nil {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { reconcileSelection() }
            } else {
                consumeImportFocus()
            }
        }
        .onChange(of: monitorNavigation.request) { _, _ in consumeMonitorNavigation() }
        .onChange(of: imports.focusPath) { _, path in
            guard path != nil else { return }
            consumeImportFocus()
        }
        .onChange(of: filter) { _, _ in
            query = ""
            scope = .all
            guard !isMonitorPage else { return }
            if let pendingSelection, filtered.contains(where: { $0.id == pendingSelection }) {
                selection = pendingSelection
                self.pendingSelection = nil
            } else {
                self.pendingSelection = nil
                selection = filtered.first?.id
            }
        }
        .onChange(of: query) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { scope = .all }
            reconcileSelection()
        }
        .onChange(of: store.notes) { _, _ in reconcileSelection() }
        .onChange(of: library.apps) { _, _ in reconcileSelection() }
        .onChange(of: descriptionIndex.revision) { _, _ in reconcileSelection() }
        .onChange(of: categoryStore.memberships) { _, _ in reconcileSelection() }
        .onChange(of: categoryStore.categories) { _, _ in
            if !isMonitorPage && activeFilter == nil && activeCustomCategory == nil { filter = LibraryFilter.all.rawValue }
            reconcileSelection()
        }
        .sheet(isPresented: $showingNewCategory) {
            CategoryEditor(store: categoryStore, including: newCategoryApp) { category in
                filter = "custom:\(category.id.uuidString)"
            }
        }
        .sheet(item: $categoryEditor) { category in
            CategoryEditor(store: categoryStore, category: category)
        }
        .sheet(item: $managingCategory) { category in
            CategoryAppsEditor(store: categoryStore, library: library, category: category)
        }
        .alert(preferences.text("category.error"), isPresented: Binding(
            get: { categoryStore.errorKey != nil && !showingNewCategory && categoryEditor == nil && managingCategory == nil },
            set: { if !$0 { categoryStore.errorKey = nil } })) {
            Button(preferences.text("info.ok"), role: .cancel) { categoryStore.errorKey = nil }
        } message: {
            Text(preferences.text(categoryStore.errorKey ?? "category.saveFailed"))
        }
        .alert(preferences.text("import.failed.title"), isPresented: Binding(
            get: { imports.errorKey != nil },
            set: { if !$0 { imports.errorKey = nil } })) {
            Button(preferences.text("info.ok"), role: .cancel) { imports.errorKey = nil }
        } message: {
            Text(preferences.text(imports.errorKey ?? "import.saveFailed"))
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $filter) {
                Section(preferences.text("library.title")) {
                    filterRow(.all)
                    filterRow(.noted)
                }
                Section(preferences.text("library.sources")) {
                    filterRow(.system)
                    filterRow(.appStore)
                    filterRow(.downloaded)
                    filterRow(.manual)
                }
                Section(preferences.text("monitor.title")) {
                    HStack {
                        Label { Text(preferences.text("monitor.reminders")) } icon: {
                            Image(systemName: "bell").foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if monitor.unreadCount > 0 {
                            CountBadge(count: monitor.unreadCount, emphasized: true)
                        }
                    }.padding(.vertical, 3).tag("monitor:reminders")
                        .accessibilityIdentifier("monitor.reminders")
                    HStack {
                        Label { Text(preferences.text("monitor.watches")) } icon: {
                            Image(systemName: "heart").foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        CountBadge(count: monitor.state.watches.count)
                    }.padding(.vertical, 3).tag("monitor:watches")
                        .accessibilityIdentifier("monitor.watches")
                }
                Section(preferences.text("category.title")) {
                    ForEach(categoryStore.categories) { category in customCategoryRow(category) }
                    Button { beginNewCategory() } label: {
                        Label {
                            Text(preferences.text("category.new"))
                        } icon: {
                            Image(systemName: "plus").foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(QuietPressButtonStyle(cornerRadius: 6))
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("category.new")
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .font(.system(size: 12))
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 21, weight: .regular))
                        .foregroundStyle(AppSurface.ink)
                        .frame(width: 28, height: 34)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AppNotes").font(.system(size: 15, weight: .semibold))
                        Text(preferences.text("app.title")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
            }
            Divider()
            Button(action: onSettings) {
                HStack {
                    Label(preferences.text("settings.title"), systemImage: "gearshape")
                    Spacer(minLength: 4)
                    Text("⌘,").foregroundStyle(.tertiary)
                }
                .font(.system(size: 12)).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(QuietPressButtonStyle())
            .accessibilityIdentifier("navigation.settings")
            Button(action: onSearch) {
                HStack {
                    Label(preferences.text("menu.search"), systemImage: "magnifyingglass")
                    Spacer(minLength: 4)
                    Text("⌃⌥N").foregroundStyle(.tertiary)
                }
                .font(.caption)
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(QuietPressButtonStyle(cornerRadius: 0))
            .foregroundStyle(.secondary)
        }
        .background(AppSurface.canvas)
    }

    private func filterRow(_ item: LibraryFilter) -> some View {
        HStack {
            Label {
                Text(preferences.text(item.titleKey))
            } icon: {
                Image(systemName: item.symbol).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            CountBadge(count: library.apps.filter { item.contains($0, store: store) }.count)
        }
        .padding(.vertical, 3)
        .tag(item.rawValue)
    }

    private func customCategoryRow(_ category: CustomAppCategory) -> some View {
        return HStack {
            Label {
                Text(category.name).lineLimit(1)
            } icon: {
                Image(systemName: "folder").foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            CountBadge(count: categoryStore.apps(in: category, from: library.apps).count)
        }
        .padding(.vertical, 3).tag("custom:\(category.id.uuidString)")
        .help(category.name)
        .contextMenu {
            Button(preferences.text("category.manage")) { managingCategory = category }
            Button(preferences.text("category.rename")) { categoryEditor = category }
            Divider()
            Button(preferences.text("category.delete"), role: .destructive) { categoryStore.delete(category) }
                .help(preferences.text("category.deleteHelp"))
        }
    }

    private var appList: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(activeCustomCategory?.name ?? preferences.text(activeFilter?.titleKey ?? "library.all"))
                        .font(.system(size: 17, weight: .semibold)).lineLimit(2)
                    Spacer(minLength: 6)
                    Text(preferences.text("library.count", filtered.count))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                }
                if let category = activeCustomCategory {
                    HStack {
                        Button { managingCategory = category } label: {
                            Label(preferences.text("category.manage"), systemImage: "plus.circle")
                                .quietAffordance(cornerRadius: 6)
                        }
                        .accessibilityIdentifier("category.manage")
                        Spacer(minLength: 6)
                        Menu {
                            Button(preferences.text("category.rename")) { categoryEditor = category }
                            Button(preferences.text("category.delete"), role: .destructive) { categoryStore.delete(category) }
                        } label: {
                            Label(preferences.text("info.more"), systemImage: "ellipsis").labelStyle(.iconOnly)
                        }
                        .menuStyle(.borderlessButton).fixedSize()
                    }
                    .buttonStyle(.borderless).font(.callout)
                }
                SearchField(text: $query, prompt: preferences.text("search.placeholder"),
                            scope: $scope, index: descriptionIndex, prefetcher: descriptionPrefetcher)
            }
            .padding(16)
            Divider()
            List(selection: $selection) {
                ForEach(filtered) { result in
                    SidebarRow(app: result.app, note: store.note(for: result.app.path),
                               suggestion: suggestionStore.suggestion(for: result.app.path),
                               result: result,
                               update: updateStore.state(for: result.app))
                        .listRowSeparator(.hidden)
                        .tag(result.id)
                        .contextMenu {
                            if result.app.origin == .manual {
                                Button(preferences.text("info.viewStore")) { result.app.open() }
                                Button(preferences.text("import.remove")) { removeImport(result.app) }
                            } else {
                                Button(preferences.text("detail.open")) { result.app.open() }
                                Button(preferences.text("detail.reveal")) { result.app.reveal() }
                            }
                            Divider()
                            Menu(preferences.text("category.addTo")) {
                                CategoryMembershipItems(app: result.app, store: categoryStore) { beginNewCategory(including: result.app) }
                            }
                            if let category = activeCustomCategory {
                                Button(preferences.text("category.remove")) {
                                    categoryStore.setMembership(result.app, in: category, included: false)
                                }
                            }
                        }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .accessibilityLabel(preferences.text("library.list"))
            .overlay {
                if library.isScanning && library.apps.isEmpty {
                    ProgressView(preferences.text("library.scanning")).controlSize(.small)
                } else if filtered.isEmpty {
                    listEmptyState
                }
            }
            Divider()
            ManagerBottomBar(isScanning: library.isScanning, apps: library.apps, onReload: library.refresh)
        }
        .background(AppSurface.inset)
    }

    @ViewBuilder private var listEmptyState: some View {
        VStack(spacing: 12) {
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SearchEmptyStateView(scope: scope, apps: library.apps, index: descriptionIndex,
                                     prefetcher: descriptionPrefetcher, compact: true,
                                     onResetScope: { scope = .all })
            } else if activeFilter == .manual {
                EmptyState(symbol: "square.and.arrow.down", title: preferences.text("import.empty"),
                           message: preferences.text("import.empty.help"), compact: true)
            } else if activeFilter == .noted {
                EmptyState(symbol: "square.and.pencil", title: preferences.text("library.noNotes"),
                           message: preferences.text("library.noNotes.help"), compact: true)
                Button(preferences.text("library.browse")) { filter = LibraryFilter.all.rawValue }
            } else if let category = activeCustomCategory {
                EmptyState(symbol: "folder", title: preferences.text("category.empty"),
                           message: preferences.text("category.emptyHelp"), compact: true)
                Button(preferences.text("category.manage")) { managingCategory = category }
                    .buttonStyle(AppActionStyle(.primary))
            } else {
                EmptyState(symbol: activeFilter?.symbol ?? "folder", title: preferences.text("library.empty"),
                           message: preferences.text("library.empty.help"), compact: true)
            }
        }
        .padding(16)
    }

    private func reconcileSelection() {
        guard !isMonitorPage else { return }
        if let selection, filtered.contains(where: { $0.id == selection }) { return }
        selection = filtered.first?.id
    }

    private func consumeMonitorNavigation() {
        guard let request = monitorNavigation.request else { return }
        filter = request.page
        monitorRouteID = request.id
        eventSelection = request.eventID
        watchSelection = request.watchID
        if let id = request.eventID { Task { await monitor.markRead([id], read: true) } }
        // Consume once so rebuilding a window does not replay an old menu selection.
        monitorNavigation.request = nil
    }

    private func beginNewCategory(including app: AppEntry? = nil) {
        newCategoryApp = app
        showingNewCategory = true
    }

    private func consumeImportFocus() {
        guard let path = imports.focusPath else { return }
        pendingSelection = path
        if filter != LibraryFilter.manual.rawValue {
            filter = LibraryFilter.manual.rawValue
        } else {
            query = ""
            selection = path
            pendingSelection = nil
        }
        DispatchQueue.main.async {
            if self.imports.focusPath == path { self.imports.focusPath = nil }
        }
    }

    private func removeImport(_ app: AppEntry) {
        guard let id = app.appStoreID else { return }
        imports.remove(id)
        library.reloadImports()
    }
}

// Progress observation stays local so incoming descriptions do not rebuild the navigation.
struct ManagerBottomBar: View {
    @EnvironmentObject private var preferences: AppPreferences
    @ObservedObject private var progress = FetchProgress.shared
    let isScanning: Bool
    let apps: [AppEntry]
    let onReload: () -> Void

    private var statusText: String? {
        if isScanning { return preferences.text("library.scanning") }
        if progress.found > 0 { return preferences.text("fetch.found", progress.found) }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if progress.isRunning {
                HStack {
                    Text(preferences.text(progress.cancelRequested ? "fetch.cancelling" : "fetch.action"))
                        .font(.caption.weight(.medium))
                    Spacer()
                    Button(preferences.text("fetch.cancel")) { progress.cancelRequested = true }
                        .buttonStyle(.borderless).font(.caption).disabled(progress.cancelRequested)
                }
                ProgressView(value: Double(progress.current), total: Double(max(progress.total, 1)))
                HStack {
                    Text(progress.currentName).lineLimit(1)
                    Spacer()
                    Text(preferences.text("fetch.progress", progress.current, progress.total)).monospacedDigit()
                }
                .font(.caption).foregroundStyle(.secondary)
            } else {
                // Status lives inside the fixed-height button row so scanning never resizes
                // the bar or shifts the list and controls.
                HStack(spacing: 4) {
                    Button {
                        Task { await DescriptionFetcher.shared.fetchAll(apps: apps, progress: progress) }
                    } label: {
                        Label(preferences.text("fetch.action"), systemImage: "text.badge.plus")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.primary)
                    .help(preferences.text("fetch.help")).disabled(apps.isEmpty || isScanning)
                    .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 2)
                    if let statusText {
                        Text(statusText)
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.75)
                            .help(statusText)
                            .accessibilityLabel(statusText)
                    }
                    Button(action: onReload) {
                        Label(preferences.text("library.scan"), systemImage: "arrow.clockwise")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(IconButtonStyle(dimsWhenDisabled: false))
                    .help(preferences.text("library.scan")).disabled(isScanning)
                }
                .buttonStyle(.borderless).font(.callout)
                .frame(height: 30)
            }
        }
        .padding(14)
    }
}

struct NoteEditorView: View {
    @EnvironmentObject private var preferences: AppPreferences
    let app: AppEntry
    @ObservedObject var store = NotesStore.shared
    @ObservedObject var suggestionStore = SuggestionStore.shared
    @FocusState private var isEditing: Bool
    private var note: String { store.note(for: app.path) }
    private var binding: Binding<String> {
        Binding(get: { note }, set: { store.set($0, for: app.path) })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PageStyle.spacing) {
                editor
                if note.isEmpty, let suggestion = suggestionStore.suggestion(for: app.path) {
                    suggestionCard(suggestion)
                }
            }
            .padding(PageStyle.inset)
            .frame(maxWidth: PageStyle.width, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var editor: some View {
        DetailCard {
            HStack {
                Label(preferences.text("detail.note"), systemImage: "square.and.pencil").font(.headline)
                Spacer()
                Text(preferences.text("detail.characters", note.count))
                    .font(.caption).foregroundStyle(.tertiary).monospacedDigit()
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: binding)
                    .font(.system(size: 14)).lineSpacing(5)
                    .scrollContentBackground(.hidden).padding(12).focused($isEditing)
                    .accessibilityLabel(preferences.text("detail.note"))
                if note.isEmpty {
                    Text(preferences.text("detail.placeholder"))
                        .font(.system(size: 14)).lineSpacing(5).foregroundStyle(.tertiary)
                        .padding(.horizontal, 17).padding(.vertical, 12)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .frame(minHeight: 210, idealHeight: 250)
            .fieldChrome(focused: isEditing, radius: Radius.group)
            Label(preferences.text("detail.autosave"), systemImage: "checkmark.circle")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func suggestionCard(_ suggestion: AppSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(preferences.text(suggestion.source == "brew" ? "suggestion.brew" : "suggestion.appstore"),
                      systemImage: "text.quote").font(.callout.weight(.medium))
                Spacer(minLength: 0)
                if suggestion.score < 0.85 {
                    Text(preferences.text("suggestion.mismatch")).font(.caption).foregroundStyle(AppSurface.warning)
                }
            }
            Text(suggestion.text).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            HStack {
                Button(preferences.text("suggestion.use")) { store.set(suggestion.text, for: app.path) }
                Button(preferences.text("suggestion.ignore")) { suggestionStore.ignore(app.path) }
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .buttonStyle(.borderless)
            if !suggestion.seller.isEmpty {
                Text(suggestion.seller).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .padding(20).elevatedCard()
    }

}

struct SidebarRow: View {
    @EnvironmentObject private var preferences: AppPreferences
    let app: AppEntry
    let note: String
    let suggestion: AppSuggestion?
    var result: SearchResult? = nil
    var update: AppUpdateState? = nil

    var body: some View {
        HStack(spacing: 10) {
            AppIcon(app: app, size: 34)
            VStack(alignment: .leading, spacing: 4) {
                nameText
                subtitle
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                UpdateBadgeView(update: update)
                if !note.isEmpty {
                    Image(systemName: "note.text").font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 7)
        .help(app.name)
        .accessibilityElement(children: .combine)
        .accessibilityValue(matchSources)
    }

    @ViewBuilder private var nameText: some View {
        if let result {
            HighlightedText(app.name, terms: result.matchedName ? result.nameMatchedTerms : [],
                            font: .system(size: 13, weight: .medium))
                .lineLimit(1)
        } else {
            Text(app.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
        }
    }

    @ViewBuilder private var subtitle: some View {
        if let result {
            SearchResultSubtitle(result: result, note: note, suggestion: suggestion,
                                 font: .caption, lineLimit: 1)
                .frame(height: 15, alignment: .top)
        } else {
            Text(note.isEmpty ? (suggestion?.text ?? preferences.text("detail.noNote")) : note)
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).frame(height: 15, alignment: .top)
        }
    }

    private var matchSources: String {
        guard let result else { return "" }
        return SearchResultPresentation.matchSources(for: result, preferences: preferences)
    }
}
