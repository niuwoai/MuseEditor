//
//  EditorSettingsView.swift
//  Qeditor
//
//  Preferences UI for editor appearance.
//

import SwiftUI
import AppKit

struct EditorSettingsView: View {
    @State var sharesPerformanceReports = PerformanceWatchdog.shared.isEnabled
    @EnvironmentObject var appState: AppState
    @ObservedObject private var settingsNavigation = EditorSettingsNavigation.shared
    @State var cliInstallState: CommandLineToolInstallState = .notInstalled
    @State var cliStatusMessage = ""
    @State var isInstallingCLI = false
    @State var isInstallingWorkspaceWallpaper = false
    @State var workspaceWallpaperErrorMessage = ""

    @State private var appLanguagePreference = AppLocale.preference
    /// 非 nil = 用户这一轮改过语言但还没重启,横幅要一直挂着。
    @State private var pendingLanguageRestart: AppLanguagePreference?
    @State private var showLanguageRestartAlert = false

    var body: some View {
        HStack(spacing: 0) {
            settingsSidebar
            Divider()
            settingsContent
        }
        .frame(
            minWidth: 760,
            idealWidth: 920,
            maxWidth: .infinity,
            minHeight: 560,
            idealHeight: 700,
            maxHeight: .infinity
        )
        .background(SettingsKeyboardShortcutHandler())
        .background(SettingsWindowResizableEnforcer())
        .settingsFocusDisabled()
        .onAppear {
            refreshCLIState()
        }
    }

    private var settingsSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(SettingsGroup.allCases) { group in
                    Button {
                        settingsNavigation.selectedTab = group.tabs.first ?? settingsNavigation.selectedTab
                    } label: {
                        let isSelected = settingsNavigation.selectedTab.group == group
                        HStack(spacing: 8) {
                            Image(systemName: group.icon)
                                .frame(width: 16, alignment: .center)
                            Text(group.title)
                            Spacer(minLength: 0)
                        }
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.accentColor.opacity(0.16))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .settingsFocusDisabled()
                    .help(group.title)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 16)
        }
        .frame(width: 190)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial)
        .settingsFocusDisabled()
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(settingsNavigation.selectedTab.group.title)
                .font(.title3.weight(.semibold))

            settingsGroupContainer(settingsNavigation.selectedTab.group)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .settingsFocusDisabled()
    }

    // MARK: Sidebar tab navigation

    @ViewBuilder
    private func settingsGroupContainer(_ group: SettingsGroup) -> some View {
        VStack(spacing: 12) {
            if group.tabs.count > 1 {
                Picker("", selection: subTabBinding(for: group)) {
                    ForEach(group.tabs, id: \.self) { tab in
                        Text(tab.shortTitle).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .settingsFocusDisabled()
            }
            settingsPage(for: resolvedTab(in: group))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .settingsFocusDisabled()
            if group == .general {
                Divider()
                languageSettings
            }
        }
        .settingsFocusDisabled()
    }

    private var languageSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.Settings.Language.title)
                .font(.headline)
            HStack {
                Text(L10n.Settings.Language.pickerLabel)
                Spacer(minLength: 20)
                Picker("", selection: $appLanguagePreference) {
                    Text(L10n.Settings.Language.system).tag(AppLanguagePreference.system)
                    Text(L10n.Settings.Language.simplifiedChinese).tag(AppLanguagePreference.simplifiedChinese)
                    Text(L10n.Settings.Language.english).tag(AppLanguagePreference.english)
                    Text(L10n.Settings.Language.japanese).tag(AppLanguagePreference.japanese)
                    Text(L10n.Settings.Language.spanish).tag(AppLanguagePreference.spanish)
                    Text(L10n.Settings.Language.french).tag(AppLanguagePreference.french)
                }
                .labelsHidden()
                .frame(width: 190)
                .onChange(of: appLanguagePreference) { preference in
                    AppLocale.setPreference(preference)
                    // 点了一圈又点回本进程正在用的语言 = 什么都没变,
                    // 不该再催重启。
                    guard preference != AppLocale.launchPreference else {
                        pendingLanguageRestart = nil
                        return
                    }
                    // 界面语言只有重启才换得掉,静默生效会让用户以为
                    // 「点了没反应」。弹窗喊一嗓子,横幅留在原地兜底
                    // (用户点了「稍后」也还看得见)。
                    pendingLanguageRestart = preference
                    showLanguageRestartAlert = true
                }
            }
            if let pending = pendingLanguageRestart {
                languageRestartBanner(for: pending)
            } else {
                Text(L10n.Settings.Language.restartNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 2)
        .alert(
            L10n.Settings.Language.changedAlertTitle,
            isPresented: $showLanguageRestartAlert
        ) {
            Button(L10n.Settings.Language.relaunchButton) {
                AppRelaunch.relaunch()
            }
            Button(L10n.Settings.Language.laterButton, role: .cancel) {}
        } message: {
            Text(
                L10n.Settings.Language.changedAlertMessage(
                    (pendingLanguageRestart ?? appLanguagePreference).nativeDisplayName
                )
            )
        }
    }

    /// 常驻横幅:弹窗关掉之后仍然提醒「这个改动还没生效」。
    private func languageRestartBanner(for preference: AppLanguagePreference) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.Settings.Language.changedBannerTitle)
                    .font(.callout.weight(.semibold))
                Text(L10n.Settings.Language.changedBannerDetail(preference.nativeDisplayName))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L10n.Settings.Language.coverageNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button(L10n.Settings.Language.relaunchButton) {
                AppRelaunch.relaunch()
            }
            .buttonStyle(.borderedProminent)
            .settingsFocusDisabled()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.12))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
                }
        }
    }

    /// Second-level segmented-picker binding, scoped to one group.
    private func subTabBinding(for group: SettingsGroup) -> Binding<EditorSettingsTab> {
        Binding(
            get: { resolvedTab(in: group) },
            set: { settingsNavigation.selectedTab = $0 }
        )
    }

    /// The selected pane if it belongs to `group`, otherwise the group's first.
    private func resolvedTab(in group: SettingsGroup) -> EditorSettingsTab {
        let current = settingsNavigation.selectedTab
        return current.group == group ? current : (group.tabs.first ?? current)
    }

    @ViewBuilder
    private func settingsPage(for tab: EditorSettingsTab) -> some View {
        switch tab {
        case .updates: updatesSettings
        case .editing: editingSettings
        case .typography: typographySettings
        case .appearance: appearanceSettings
        case .workspace: workspaceSettings
        case .terminal: terminalSettings
        }
    }

    var cliStatusText: String {
        switch cliInstallState {
        case .installed:
            return L10n.Settings.Tools.installedAt(CommandLineToolInstaller.installURL.path)
        case .needsUpdate:
            return L10n.Settings.Tools.needsUpdateAt(CommandLineToolInstaller.installURL.path)
        case .occupied(let path):
            return L10n.Settings.Tools.occupiedAt(path.path)
        case .notInstalled:
            return L10n.Settings.Tools.notInstalled
        }
    }

    var cliButtonTitle: String {
        if isInstallingCLI {
            return L10n.Settings.Tools.installingButton
        }

        switch cliInstallState {
        case .installed:
            return L10n.Settings.Tools.reinstallButton
        case .needsUpdate:
            return L10n.Settings.Tools.updateButton
        case .notInstalled, .occupied:
            return L10n.Settings.Tools.installButton
        }
    }

    var canInstallCLI: Bool {
        if case .occupied = cliInstallState { return false }
        return !isInstallingCLI
    }

    func refreshCLIState() {
        cliInstallState = CommandLineToolInstaller.installState()
    }

    func installCLI() {
        isInstallingCLI = true
        cliStatusMessage = L10n.Settings.Tools.installingMessage

        Task.detached {
            let result: Result<Void, Error>
            do {
                try CommandLineToolInstaller.install()
                result = .success(())
            } catch {
                result = .failure(error)
            }

            await MainActor.run {
                isInstallingCLI = false
                refreshCLIState()
                switch result {
                case .success:
                    cliStatusMessage = L10n.Settings.Tools.installedMessage
                case .failure(let error):
                    cliStatusMessage = error.localizedDescription
                }
            }
        }
    }


}
