import SwiftUI
import AppKit

struct UpdateBadgeView: View {
    @EnvironmentObject private var preferences: AppPreferences
    let update: AppUpdateState?

    var body: some View {
        if let update, update.updateAvailable {
            let tooltip = preferences.text("update.badge.help",
                                           preferences.text(update.kind.titleKey),
                                           update.latestVersion ?? "—",
                                           update.installedVersion ?? "—")
            HStack(spacing: 3) {
                Image(systemName: "arrow.down.circle.fill")
                Text(preferences.text("update.badge"))
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(AppSurface.accent)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(AppSurface.accent.opacity(0.12), in: Capsule())
            .fixedSize()
            .help(tooltip)
            .accessibilityLabel(tooltip)
            .accessibilityIdentifier("sidebar.updateBadge")
        } else {
            EmptyView()
        }
    }
}

struct AppUpdateActionsView: View {
    @EnvironmentObject private var preferences: AppPreferences
    let app: AppEntry
    @ObservedObject var updates: UpdateStore
    let storeURL: URL?

    private var languageCode: String { preferences.language.resolvedIdentifier() }

    var body: some View {
        Group {
            if let state = updates.state(for: app) {
                actionView(for: state)
            } else {
                EmptyView()
            }
        }
        .task(id: app.path) {
            await updates.ensureLocalState(for: app)
        }
    }

    @ViewBuilder
    private func actionView(for state: AppUpdateState) -> some View {
        switch state.source {
        case .system:
            EmptyView()
        case .manual(let appStoreID, let country):
            Button {
                let target = UpdateURL.web(url: storeURL)
                    ?? appStoreID.map {
                        UpdateDestination.appStoreURL(appStoreID: $0, country: country, language: languageCode)
                    }
                    ?? UpdateDestination.searchURL(appName: app.name)
                open(target)
            } label: {
                Label(preferences.text("update.manual.action"), systemImage: "arrow.down.circle")
            }
            .buttonStyle(AppActionStyle(.primary))
            .help(preferences.text("update.manual.help"))
            .accessibilityIdentifier("detail.updateAction")
        case .appStore(let appStoreID, let country):
            Button {
                let target = UpdateURL.web(url: storeURL)
                    ?? UpdateDestination.appStoreURL(appStoreID: appStoreID, country: country, language: languageCode)
                open(target)
            } label: {
                Label(preferences.text("update.appStore.action"), systemImage: "arrow.up.right.square")
            }
            .buttonStyle(AppActionStyle(.primary))
            .help(combinedHelp("update.appStore.help", state: state))
            .accessibilityIdentifier("detail.updateAction")
        case .homebrew(let mapping):
            homebrewButton(mapping: mapping, state: state)
        case .builtInUpdate:
            websiteButton(homepage: state.homepage,
                          state: state,
                          actionKey: "update.sparkle.action",
                          searchActionKey: "update.sparkle.searchAction",
                          helpKey: "update.sparkle.help",
                          searchHelpKey: "update.sparkle.searchHelp")
        case .website:
            websiteButton(homepage: state.homepage,
                          state: state,
                          actionKey: "update.website.action",
                          searchActionKey: "update.website.searchAction",
                          helpKey: "update.website.help",
                          searchHelpKey: "update.website.searchHelp")
        }
    }

    private func homebrewButton(mapping: HomebrewCaskMapping, state: AppUpdateState) -> some View {
        let isRunning = state.homebrewPhase == .running || updates.activeHomebrewPath == app.path
        let isBusy = updates.activeHomebrewPath != nil && updates.activeHomebrewPath != app.path
        let isCurrent = !isRunning && state.isKnownHomebrewUpToDate
        let canStart = state.canStartHomebrewUpdate
        let helpText: String
        if isCurrent {
            helpText = preferences.text("update.homebrew.upToDateHelp",
                                        state.installedVersion ?? state.latestVersion ?? "—")
        } else if isBusy {
            helpText = preferences.text("update.homebrew.busy")
        } else {
            helpText = combinedHelp(preferences.text("update.homebrew.help", mapping.token), state: state)
        }
        return Button {
            Task { await updates.startHomebrewUpdate(for: app) }
        } label: {
            if isRunning {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(preferences.text("update.homebrew.runningAction"))
                }
            } else if isCurrent {
                Label(preferences.text("update.homebrew.upToDate"), systemImage: "checkmark.circle")
            } else {
                Label(preferences.text("update.homebrew.action"), systemImage: "arrow.down.circle")
            }
        }
        .buttonStyle(AppActionStyle(.primary))
        .disabled(updates.activeHomebrewPath != nil || isRunning || !canStart)
        .help(helpText)
        .accessibilityIdentifier("detail.updateAction")
    }

    private func websiteButton(homepage: URL?,
                               state: AppUpdateState,
                               actionKey: String,
                               searchActionKey: String,
                               helpKey: String,
                               searchHelpKey: String) -> some View {
        let hasHomepage = UpdateURL.web(url: homepage) != nil
        let target = UpdateDestination.websiteURL(homepage: homepage, appName: app.name)
        return Button {
            open(target)
        } label: {
            Label(preferences.text(hasHomepage ? actionKey : searchActionKey),
                  systemImage: hasHomepage ? "arrow.up.right.square" : "magnifyingglass")
        }
        .buttonStyle(AppActionStyle(.primary))
        .help(combinedHelp(hasHomepage ? helpKey : searchHelpKey, state: state))
        .accessibilityIdentifier("detail.updateAction")
    }

    private func combinedHelp(_ baseKey: String, state: AppUpdateState?) -> String {
        let base = preferences.text(baseKey)
        guard let state, state.updateAvailable,
              let latest = state.latestVersion,
              !latest.isEmpty else { return base }
        let appended = preferences.text("update.badge.help",
                                        preferences.text(state.kind.titleKey),
                                        latest,
                                        state.installedVersion ?? "—")
        return base + "\n" + appended
    }

    private func open(_ url: URL) {
        _ = NSWorkspace.shared.open(url)
    }
}

struct UpdateStatusView: View {
    @EnvironmentObject private var preferences: AppPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let app: AppEntry
    @ObservedObject var updates: UpdateStore

    var body: some View {
        if let state = updates.state(for: app),
           state.kind == .homebrew,
           let phase = state.homebrewPhase {
            phaseContent(phase)
                .accessibilityIdentifier("detail.updateStatus")
                .animation(Motion.content(reduced: reduceMotion), value: phase)
        } else {
            EmptyView()
        }
    }

    @ViewBuilder
    private func phaseContent(_ phase: HomebrewUpdatePhase) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch phase {
            case .running:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(preferences.text("update.homebrew.running"))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            case .succeeded(let version):
                Label(version.map { preferences.text("update.homebrew.succeededVersion", $0) }
                        ?? preferences.text("update.homebrew.succeeded"),
                      systemImage: "checkmark.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppSurface.success)
            case .upToDate(let installed):
                VStack(alignment: .leading, spacing: 3) {
                    Label(preferences.text("update.homebrew.upToDate"), systemImage: "checkmark.circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppSurface.success)
                    Text(preferences.text("update.homebrew.upToDateHelp", installed ?? "—"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .needsPermission(let command):
                VStack(alignment: .leading, spacing: 6) {
                    Label(preferences.text("update.homebrew.needsPermission"), systemImage: "lock")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppSurface.warning)
                    commandRow(command)
                }
            case .versionUnavailable(let command):
                VStack(alignment: .leading, spacing: 6) {
                    Label(preferences.text("update.homebrew.versionUnknown"), systemImage: "exclamationmark.triangle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppSurface.warning)
                    commandRow(command)
                }
            case .failed(let reason, let detail, let command):
                VStack(alignment: .leading, spacing: 6) {
                    Label(preferences.text("update.homebrew.failed"), systemImage: "exclamationmark.triangle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppSurface.warning)
                    if reason == .timeout {
                        Text(preferences.text("update.homebrew.failed.timeout"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if reason == .invalidToken {
                        Text(preferences.text("update.homebrew.failed.invalidToken"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    commandRow(command)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(AppSurface.inset, in: Radius.shape(Radius.group))
        .overlay {
            Radius.shape(Radius.group)
                .strokeBorder(AppSurface.line, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func commandRow(_ command: String) -> some View {
        HStack(spacing: 8) {
            Text(command)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            CopyButton(text: command)
        }
    }
}
