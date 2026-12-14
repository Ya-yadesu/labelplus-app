import AppKit
import SwiftUI

struct GroupSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var viewModel: WorkspaceViewModel

    private var validationWarning: String? {
        var seen = Set<String>()
        for item in settingsStore.presetGroups {
            let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return settingsStore.t("settings.group.warn_empty")
            }
            if !PresetGroupItem.isValidGroupName(trimmed) {
                return settingsStore.f("settings.group.warn_invalid", trimmed)
            }
            if !seen.insert(trimmed).inserted {
                return settingsStore.f("settings.group.warn_duplicate", trimmed)
            }
        }
        if settingsStore.engineCreationPresets.isEmpty {
            return settingsStore.t("settings.group.warn_none_selected")
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(settingsStore.t("settings.group.desc"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 12)

            // Header
            HStack(spacing: 12) {
                Text(settingsStore.t("settings.group.col_name"))
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(settingsStore.t("settings.group.col_color"))
                    .font(.caption.weight(.semibold))
                    .frame(width: 120, alignment: .leading)
                Text(settingsStore.t("settings.group.col_create_on_new"))
                    .font(.caption.weight(.semibold))
                    .frame(width: 100, alignment: .center)
                Text(settingsStore.t("common.actions"))
                    .font(.caption.weight(.semibold))
                    .frame(width: 54, alignment: .center)
            }
            .padding(.horizontal, 20)

            Divider()

            if settingsStore.presetGroups.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text(settingsStore.t("settings.group.empty"))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                List {
                    ForEach($settingsStore.presetGroups) { $item in
                        HStack(spacing: 12) {
                            TextField(settingsStore.t("settings.group.placeholder"), text: $item.name)
                                .textFieldStyle(.roundedBorder)

                            HStack(spacing: 6) {
                                ColorPicker(
                                    "",
                                    selection: Binding(
                                        get: { Color(hex: item.colorHex) },
                                        set: { item.colorHex = $0.toHexString() }
                                    ),
                                    supportsOpacity: false
                                )
                                .labelsHidden()
                                Text("#\(item.colorHex)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 120, alignment: .leading)

                            Toggle("", isOn: $item.createOnNew)
                                .labelsHidden()
                                .disabled(item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .frame(width: 100, alignment: .center)

                            Button(role: .destructive) {
                                settingsStore.presetGroups.removeAll { $0.id == item.id }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .frame(width: 54, alignment: .center)
                            .help(settingsStore.t("settings.group.delete_help"))
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset)
            }

            if let warning = validationWarning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
            }

            Divider()

            HStack {
                Button(settingsStore.t("common.restore_defaults")) {
                    settingsStore.presetGroups = PresetGroupItem.defaultItems
                }
                Button(settingsStore.t("settings.group.sync_colors")) {
                    viewModel.applyPresetColorsToCurrentSession()
                }
                .help(settingsStore.t("settings.group.sync_colors_help"))

                Spacer()

                Button {
                    let nextIdx = settingsStore.presetGroups.count
                    let defaultHex = PresetGroupItem.defaultPalette[nextIdx % PresetGroupItem.defaultPalette.count]
                    settingsStore.presetGroups.append(
                        PresetGroupItem(
                            name: settingsStore.f("settings.group.default_new_name", nextIdx + 1),
                            colorHex: defaultHex,
                            createOnNew: true
                        )
                    )
                } label: {
                    Label(settingsStore.t("settings.group.add"), systemImage: "plus")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }
}

// MARK: - 3. Ligature Tab

struct LigatureSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore

    private var shadowWarnings: [LigatureShadowWarning] {
        LigatureEngine.detectPrefixShadowing(in: settingsStore.ligatureRules)
    }

    private var duplicateTriggers: Set<String> {
        LigatureEngine.detectDuplicateTriggers(in: settingsStore.ligatureRules)
    }

    private var shadowedByTrigger: [String: String] {
        Dictionary(
            uniqueKeysWithValues: shadowWarnings.map { ($0.shadowedTrigger, $0.shadowingTrigger) }
        )
    }

    var body: some View {
        let warnings = shadowWarnings
        let duplicates = duplicateTriggers
        let shadowMap = shadowedByTrigger

        VStack(alignment: .leading, spacing: 10) {
            Text(settingsStore.t("settings.ligature.desc"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 12)

            if !warnings.isEmpty || !duplicates.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if !duplicates.isEmpty {
                        let dupList = duplicates.sorted().prefix(3).map { "\\\($0)" }.joined(separator: ", ")
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color.orange)
                            Text(settingsStore.f("settings.ligature.warn_dup_banner", dupList))
                                .font(.caption)
                                .foregroundStyle(Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !warnings.isEmpty {
                        let sample = warnings.prefix(2).map { "\\\($0.shadowingTrigger) → \\\($0.shadowedTrigger)" }.joined(separator: ", ")
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color.orange)
                            Text(settingsStore.f("settings.ligature.warn_shadow_banner", sample))
                                .font(.caption)
                                .foregroundStyle(Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.orange.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.orange.opacity(0.45), lineWidth: 1)
                )
                .padding(.horizontal, 16)
            }

            HStack(spacing: 12) {
                Text(settingsStore.t("settings.ligature.col_from"))
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(settingsStore.t("settings.ligature.col_to"))
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(settingsStore.t("common.actions"))
                    .font(.caption.weight(.semibold))
                    .frame(width: 54, alignment: .center)
            }
            .padding(.horizontal, 20)

            Divider()

            if settingsStore.ligatureRules.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text(settingsStore.t("settings.ligature.empty"))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                List {
                    ForEach($settingsStore.ligatureRules) { $rule in
                        let blocker = shadowMap[rule.trigger]
                        let isDuplicate = duplicates.contains(rule.trigger)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 12) {
                                HStack(spacing: 4) {
                                    Text("\\")
                                        .font(.body.monospaced())
                                        .foregroundStyle(.secondary)
                                    TextField(settingsStore.t("settings.ligature.trigger_placeholder"), text: $rule.trigger)
                                        .textFieldStyle(.roundedBorder)
                                }
                                .frame(maxWidth: .infinity)

                                TextField(settingsStore.t("settings.ligature.replacement_placeholder"), text: $rule.replacement)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(maxWidth: .infinity)

                                Button(role: .destructive) {
                                    settingsStore.ligatureRules.removeAll { $0.id == rule.id }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .frame(width: 54, alignment: .center)
                            }

                            if isDuplicate {
                                Label(
                                    settingsStore.f("settings.ligature.warn_dup_row", rule.trigger),
                                    systemImage: "exclamationmark.triangle.fill"
                                )
                                .font(.caption2)
                                .foregroundStyle(Color.orange)
                                .padding(.leading, 14)
                            }

                            if let blocker {
                                Label(
                                    settingsStore.f("settings.ligature.warn_shadow_row", blocker, rule.trigger),
                                    systemImage: "exclamationmark.triangle.fill"
                                )
                                .font(.caption2)
                                .foregroundStyle(Color.orange)
                                .padding(.leading, 14)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                Button(settingsStore.t("common.restore_defaults")) {
                    settingsStore.ligatureRules = LigatureRuleItem.defaultItems
                }
                Spacer()
                Button {
                    settingsStore.ligatureRules.append(LigatureRuleItem(trigger: "", replacement: ""))
                } label: {
                    Label(settingsStore.t("settings.ligature.add"), systemImage: "plus")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }
}

// MARK: - 4. Quick Input Tab

struct QuickInputSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(settingsStore.t("settings.quick_input.desc"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 12)

            Divider()

            if settingsStore.quickInputItems.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text(settingsStore.t("settings.quick_input.empty"))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                List {
                    ForEach($settingsStore.quickInputItems) { $item in
                        HStack(spacing: 12) {
                            TextField(settingsStore.t("settings.quick_input.placeholder"), text: $item.text)
                                .textFieldStyle(.roundedBorder)

                            Button(role: .destructive) {
                                settingsStore.quickInputItems.removeAll { $0.id == item.id }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .frame(width: 40, alignment: .center)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                Button(settingsStore.t("common.restore_defaults")) {
                    settingsStore.quickInputItems = QuickInputItem.defaultItems
                }
                Spacer()
                Button {
                    settingsStore.quickInputItems.append(QuickInputItem(text: ""))
                } label: {
                    Label(settingsStore.t("settings.quick_input.add"), systemImage: "plus")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }
}

// MARK: - 5. Shortcuts Tab

