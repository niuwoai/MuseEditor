import AppKit
import SwiftUI

struct QeditorSettingsView: View {
    @EnvironmentObject private var preferences: EditorPreferences

    var body: some View {
        TabView {
            appearance
                .tabItem { Label(L10n.appearance, systemImage: "paintbrush") }
            editing
                .tabItem { Label(L10n.editing, systemImage: "text.cursor") }
            files
                .tabItem { Label(L10n.files, systemImage: "doc") }
            updates
                .tabItem { Label(L10n.updates, systemImage: "arrow.triangle.2.circlepath") }
        }
        .padding(20)
        .frame(width: 520, height: 330)
    }

    private var appearance: some View {
        Form {
            Picker(L10n.theme, selection: $preferences.appearance) {
                ForEach(QeditorAppearance.allCases) { value in
                    Text(value.title).tag(value)
                }
            }
            Picker(L10n.font, selection: $preferences.fontName) {
                ForEach(["SFMono-Regular", "Menlo-Regular", "Monaco"], id: \.self) { name in
                    Text(name.replacingOccurrences(of: "-Regular", with: "")).tag(name)
                }
            }
            HStack {
                Slider(value: $preferences.fontSize, in: 10...28, step: 1)
                Text("\(Int(preferences.fontSize)) pt")
                    .monospacedDigit()
                    .frame(width: 48)
            }
            Toggle(L10n.lineNumbers, isOn: $preferences.showsLineNumbers)
            Toggle(L10n.wordWrap, isOn: $preferences.wordWrap)
        }
        .formStyle(.grouped)
    }

    private var editing: some View {
        Form {
            Picker(L10n.indentWidth, selection: $preferences.indentWidth) {
                ForEach([2, 4, 8], id: \.self) { width in
                    Text("\(width)").tag(width)
                }
            }
            Toggle(L10n.insertSpaces, isOn: $preferences.insertsSpaces)
            Toggle(L10n.trimWhitespace, isOn: $preferences.trimsTrailingWhitespace)
            Toggle(L10n.finalNewline, isOn: $preferences.ensuresFinalNewline)
        }
        .formStyle(.grouped)
    }

    private var files: some View {
        Form {
            Picker(L10n.defaultEncoding, selection: $preferences.defaultEncoding) {
                ForEach(QeditorTextEncoding.allCases) { value in
                    Text(value.title).tag(value)
                }
            }
            Picker(L10n.defaultLineEnding, selection: $preferences.defaultLineEnding) {
                ForEach(QeditorLineEnding.allCases) { value in
                    Text(value.title).tag(value)
                }
            }
            Text(L10n.localStorageNotice)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }

    private var updates: some View {
        Form {
            LabeledContent(L10n.installedVersion) {
                Text(versionLabel).monospacedDigit()
            }
            Text(L10n.updateChannelNotice)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(L10n.checkForUpdates) {
                AppUpdateController.shared.checkForUpdates()
            }
        }
        .formStyle(.grouped)
    }

    private var versionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }
}
