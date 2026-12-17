import SwiftUI

/// Interactive organizer sheet for loading multiple translator `.txt` / `.json` files against
/// a project image directory, inspecting per-image matches & source provenance, resolving overlaps,
/// and merging into either normal editing or a v2 proofread project.
struct MultiTranslationMergeSheet: View {
    @ObservedObject private var settingsStore: AppSettingsStore
    @StateObject private var model: MultiTranslationMergeSheetModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsAppearance) private var ds

    init(
        viewModel: WorkspaceViewModel,
        initialDirectory: URL?,
        initialFiles: [URL]
    ) {
        self.settingsStore = viewModel.settingsStore
        _model = StateObject(
            wrappedValue: MultiTranslationMergeSheetModel(
                workspace: viewModel,
                initialDirectory: initialDirectory,
                initialFiles: initialFiles
            )
        )
    }

    private func t(_ key: String) -> String {
        settingsStore.t(key)
    }

    private func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: settingsStore.t(key), arguments: args)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(t("merge.title"))
                    .font(DS.Typography.sheetTitle)
                Text(t("merge.subtitle"))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DSSeparator(.horizontal, weight: .subtle)

            // Step 1: Project image directory picker
            HStack(spacing: DS.Spacing.sm + 2) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(DS.Colors.accent)
                VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                    Text(t("merge.step1.title"))
                        .font(DS.Typography.captionMedium)
                    if let dir = model.imagesDirectory {
                        Text(dir.path)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text(t("merge.step1.unselected"))
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.warning)
                    }
                }
                Spacer()
                if model.imagesDirectory != nil {
                    Button {
                        model.refreshImageDirectory()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(t("merge.step1.refresh"))
                }
                Button(model.imagesDirectory == nil ? t("merge.step1.choose") : t("merge.step1.change")) {
                    model.chooseImageDirectory()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(DS.Spacing.sm + 2)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(ds.elevatedBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
            )

            // Step 2: Loaded translation source files
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(f("merge.step2.title", model.sources.count))
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button {
                        model.addTranslationFiles()
                    } label: {
                        Label(t("merge.step2.add"), systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if model.sources.isEmpty {
                    Text(t("merge.step2.empty_hint"))
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .padding(.vertical, 4)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(model.sources) { src in
                                HStack(spacing: 6) {
                                    Image(systemName: "doc.text")
                                        .font(.caption2)
                                        .foregroundStyle(Color.accentColor)
                                    Text(src.fileName)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Text(f("merge.step2.source_stats", src.nonEmptyPageCount, src.totalLabelCount))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(Color.secondary)
                                    Button {
                                        model.removeSource(src.id)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(Color.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, DS.Spacing.sm)
                                .padding(.vertical, DS.Spacing.xs)
                                .background(
                                    Capsule()
                                        .fill(ds.controlSubtleFill)
                                )
                            }
                        }
                    }
                }
            }
            .padding(DS.Spacing.sm + 2)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(ds.elevatedBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
            )

            if let inlineError = model.inlineError, !inlineError.isEmpty {
                Label(inlineError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.red)
            }

            // Step 3: Per-image match status table
            if let plan = model.plan {
                HStack(spacing: 10) {
                    Text(f("merge.stats.total", plan.totalDiskImages))
                        .font(.caption.weight(.semibold))
                    Label(f("merge.stats.matched", plan.matchedDiskImages), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.green)
                    if plan.unmatchedDiskImages > 0 {
                        Label(f("merge.stats.unmatched", plan.unmatchedDiskImages), systemImage: "circle.dashed")
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                    }
                    if plan.conflictDiskImages > 0 {
                        Label(f("merge.stats.conflicts", plan.conflictDiskImages), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.orange)
                    }

                    Spacer()

                    Picker("", selection: $model.filter) {
                        ForEach(MultiTranslationMergeSheetModel.SlotFilter.allCases) { item in
                            Text(item.localizedTitle(for: settingsStore.appLanguage)).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }

                ScrollView {
                    LazyVStack(spacing: 6) {
                        if model.filteredDiskSlots.isEmpty {
                            Text(plan.totalDiskImages == 0 ? t("merge.empty.no_images") : t("merge.empty.filtered"))
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                                .padding(.vertical, 24)
                        } else {
                            ForEach(model.filteredDiskSlots) { slot in
                                slotRow(slot)
                            }
                        }

                        if !plan.extraSlots.isEmpty && model.filter == .all {
                            Divider()
                                .padding(.vertical, 4)
                            HStack {
                                Text(f("merge.extra.header", plan.extraSlots.count))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.orange)
                                Spacer()
                                Toggle(t("merge.extra.keep_toggle"), isOn: $model.includeExtraNonDiskPages)
                                    .font(.caption)
                            }
                            ForEach(plan.extraSlots) { slot in
                                slotRow(slot)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: .infinity)
            } else {
                Spacer()
            }

            Toggle(t("merge.keep_unmatched_toggle"), isOn: $model.includeUnmatchedDiskImages)
                .font(.caption)

            DSSeparator(.horizontal, weight: .subtle)

            HStack {
                Button(t("common.cancel")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(t("merge.action.edit")) {
                    if model.mergeIntoEditing() {
                        dismiss()
                    }
                }
                .buttonStyle(.bordered)
                .disabled(!model.canMerge)

                Button(t("merge.action.proofread")) {
                    if model.mergeAndCreateProofreadProject() {
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canMerge)
            }
        }
        .padding(DS.Spacing.xl)
        .frame(width: 740, height: 600)
        .background(ds.panelBackground)
        .onAppear {
            model.initializeIfNeeded()
        }
    }

    private func slotRow(_ slot: ImageMergeSlot) -> some View {
        HStack(spacing: 10) {
            if !slot.isOnDisk {
                Image(systemName: "questionmark.square.dashed")
                    .foregroundStyle(Color.orange)
                    .frame(width: 16)
            } else if slot.hasConflict {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.orange)
                    .frame(width: 16)
            } else if slot.isMatched {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.green)
                    .frame(width: 16)
            } else {
                Image(systemName: "circle.dashed")
                    .foregroundStyle(Color.secondary)
                    .frame(width: 16)
            }

            Text(slot.imageName)
                .font(.callout.monospaced())
                .frame(width: 160, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.middle)

            if slot.candidates.isEmpty {
                Text(t("merge.slot.unmatched"))
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                Spacer()
            } else if slot.candidates.count == 1, let only = slot.candidates.first {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(only.sourceFileName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.primary)
                        Text(f("merge.slot.label_count", only.labelCount))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.secondary)
                    }
                    if !only.firstLinePreview.isEmpty {
                        Text(only.firstLinePreview)
                            .font(.caption2)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            } else {
                Picker(
                    "",
                    selection: Binding<TranslationCandidateID?>(
                        get: { slot.selectedCandidateID },
                        set: { model.selectCandidate($0, for: slot.imageName) }
                    )
                ) {
                    ForEach(slot.candidates) { cand in
                        let pathHint = (slot.hasSameSourceMultipleMatches || cand.pageNameInSource != slot.imageName)
                            ? " [\(cand.pageNameInSource)]"
                            : ""
                        let snippet = cand.firstLinePreview.isEmpty ? "" : " · \(cand.firstLinePreview)"
                        Text(f("merge.candidate.item_format", cand.sourceFileName, pathHint, cand.labelCount, snippet))
                            .tag(Optional(cand.id))
                    }
                    Text(t("merge.slot.skip")).tag(TranslationCandidateID?.none)
                }
                .labelsHidden()
                .controlSize(.small)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, DS.Spacing.sm + 2)
        .padding(.vertical, DS.Spacing.xs + 2)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .fill(ds.elevatedBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .strokeBorder(
                    slot.hasConflict ? DS.Colors.warning.opacity(0.45) : ds.subtleSeparator,
                    lineWidth: 0.75
                )
        )
    }
}
