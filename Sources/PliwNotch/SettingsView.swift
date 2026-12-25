import AppKit
import PliwNotchCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var config: PliwNotchConfig
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    let onCheckForUpdates: () -> Void

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Compact App Banner
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t(.appName, lang: config.language))
                        .font(.system(size: 15, weight: .bold))
                    Text("\(L10n.t(.versionLabel, lang: config.language)) \(appVersion)")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }

                Spacer()

                Button(L10n.t(.checkForUpdates, lang: config.language)) {
                    onCheckForUpdates()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 8)

            Form {
                Section(L10n.t(.generalSection, lang: config.language)) {
                    Picker(L10n.t(.languageLabel, lang: config.language), selection: $config.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle(L10n.t(.launchAtLogin, lang: config.language), isOn: $launchAtLogin)
                        .onChange(of: launchAtLogin) { enabled in
                            setLaunchAtLogin(enabled)
                        }

                    Toggle(L10n.t(.externalDisplaysLabel, lang: config.language), isOn: $config.enableOnExternalDisplays)
                    Toggle(L10n.t(.autoHideLabel, lang: config.language), isOn: $config.autoHideOnOutsideClick)

                    Picker(L10n.t(.dropCornerLabel, lang: config.language), selection: $config.dropCornerPosition) {
                        Text(L10n.t(.dropCornerBottomRight, lang: config.language)).tag(DropCornerPosition.bottomRight)
                        Text(L10n.t(.dropCornerBottomLeft, lang: config.language)).tag(DropCornerPosition.bottomLeft)
                    }
                    .pickerStyle(.segmented)
                }

                Section(L10n.t(.finderSection, lang: config.language)) {
                    Picker(L10n.t(.defaultViewLabel, lang: config.language), selection: $config.finderViewMode) {
                        Text(L10n.t(.gridView, lang: config.language)).tag(FinderViewMode.grid)
                        Text(L10n.t(.listView, lang: config.language)).tag(FinderViewMode.list)
                    }
                    .pickerStyle(.segmented)

                    Toggle(L10n.t(.showHiddenFiles, lang: config.language), isOn: $config.showHiddenFiles)
                    Toggle(L10n.t(.convertHEICLabel, lang: config.language), isOn: $config.convertHEICToJPEG)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
        }
        .frame(width: 460, height: 455)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }
}
