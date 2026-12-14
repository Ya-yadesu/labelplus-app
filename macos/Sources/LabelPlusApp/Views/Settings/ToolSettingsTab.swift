import AppKit
import SwiftUI

struct ToolSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @State private var baiduAppId: String = ""
    @State private var baiduSecretKey: String = ""
    @State private var credentialStatusMessage: String?

    var body: some View {
        Form {
            Section(settingsStore.t("settings.tool.sec_api")) {
                Picker(settingsStore.t("settings.tool.api_picker"), selection: $settingsStore.selectedTranslationAPI) {
                    ForEach(ScriptConversionAPI.allCases) { api in
                        Text(api.localizedName(for: settingsStore.appLanguage)).tag(api)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 360)

                switch settingsStore.selectedTranslationAPI {
                case .systemLocal:
                    Text(settingsStore.t("settings.tool.desc_local"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .fanhuaji:
                    HStack(spacing: 4) {
                        Text(settingsStore.t("settings.tool.desc_fanhuaji_prefix"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Link(settingsStore.t("settings.tool.desc_fanhuaji_link"), destination: URL(string: "https://zhconvert.org")!)
                            .font(.caption)
                        Text(settingsStore.t("settings.tool.desc_fanhuaji_suffix"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                case .baiduTranslate:
                    Text(settingsStore.t("settings.tool.desc_baidu"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(settingsStore.t("settings.tool.sec_baidu")) {
                TextField("APP ID", text: $baiduAppId)
                    .textFieldStyle(.roundedBorder)
                    .disabled(settingsStore.selectedTranslationAPI != .baiduTranslate)

                SecureField(settingsStore.t("settings.tool.secret_placeholder"), text: $baiduSecretKey)
                    .textFieldStyle(.roundedBorder)
                    .disabled(settingsStore.selectedTranslationAPI != .baiduTranslate)

                HStack(spacing: 10) {
                    Button(settingsStore.t("settings.tool.save_keychain")) {
                        let ok = settingsStore.saveBaiduCredentials(
                            appId: baiduAppId,
                            secretKey: baiduSecretKey
                        )
                        credentialStatusMessage = ok
                            ? settingsStore.t("settings.tool.keychain_saved")
                            : settingsStore.t("settings.tool.keychain_failed")
                    }
                    .disabled(settingsStore.selectedTranslationAPI != .baiduTranslate)

                    Button(settingsStore.t("settings.tool.clear_keychain"), role: .destructive) {
                        baiduAppId = ""
                        baiduSecretKey = ""
                        settingsStore.clearBaiduCredentials()
                        credentialStatusMessage = settingsStore.t("settings.tool.keychain_cleared")
                    }
                    .disabled(!settingsStore.hasBaiduCredentials)

                    Spacer()

                    if settingsStore.hasBaiduCredentials {
                        Label(settingsStore.t("settings.tool.configured"), systemImage: "checkmark.shield.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }

                if let msg = credentialStatusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(settingsStore.t("settings.tool.security_note"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            let creds = settingsStore.loadBaiduCredentials()
            baiduAppId = creds.appId
            baiduSecretKey = creds.secretKey
        }
    }
}

/// Interactive 3-theme visual preview card selector for live workspace styling.
