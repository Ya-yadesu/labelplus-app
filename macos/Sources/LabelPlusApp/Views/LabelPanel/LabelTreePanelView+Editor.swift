import AppKit
import LabelPlusEngine
import SwiftUI

extension LabelTreePanelView {
    // MARK: - Lower Collapsible Inspector Editor Section (Header + Animated Body)

    var editorHeaderBar: some View {
        HStack(spacing: DS.Spacing.xs) {
            Button {
                viewModel.isEditorExpanded.toggle()
            } label: {
                HStack(spacing: DS.Spacing.xs + 2) {
                    Image(systemName: viewModel.isEditorExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)

                    if let label = viewModel.currentLabel, let idx = viewModel.selectedLabelIndex {
                        if label.isDeleted {
                            Image(systemName: "trash.slash")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.Colors.destructive)
                            Text("原 #\(Int(label.originIndex ?? UInt32(idx)) + 1)（已删除）")
                                .font(DS.Typography.sectionTitle)
                                .foregroundStyle(DS.Colors.destructive)
                        } else {
                            let displayNum = viewModel.displayNumber(forRawLabelIndex: idx) ?? (idx + 1)
                            Text("\(displayNum)")
                                .font(DS.Typography.sectionTitle.monospacedDigit())
                                .foregroundStyle(DS.Colors.textPrimary)

                            if viewModel.reviewMode == .proofreadDual,
                               let origIdx = label.originIndex,
                               Int(origIdx) + 1 != displayNum {
                                Text("原 #\(Int(origIdx) + 1)")
                                    .font(DS.Typography.microDigits)
                                    .foregroundStyle(DS.Colors.textSecondary)
                                    .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                                    .padding(.vertical, DS.Metrics.badgeVerticalInset)
                                    .background(Capsule().fill(ds.controlSubtleFill))
                            }
                        }
                    } else if let deleted = viewModel.selectedDeletedReferenceEntry {
                        Image(systemName: "trash.slash")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.Colors.destructive)
                        Text("原 #\(Int(deleted.referenceIndex ?? 0) + 1)（已删除）")
                            .font(DS.Typography.sectionTitle)
                            .foregroundStyle(DS.Colors.destructive)
                    } else {
                        Text(settingsStore.t("panel.editor.empty_header"))
                            .font(DS.Typography.callout)
                            .foregroundStyle(DS.Colors.textSecondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Inline clickable category switcher for the currently selected label
            if let label = viewModel.currentLabel, !label.isDeleted {
                selectedLabelCategoryMenu(label: label)
            }

            // Inline Search & Replace toggle placed alongside label number and category pill ("标号 | 框内框外 | 搜索")
            DSSeparator(.vertical, weight: .subtle)
                .frame(height: 14)
                .padding(.horizontal, 2)

            DSIconButton(
                systemImage: "magnifyingglass",
                accessibilityLabel: settingsStore.t("toolbar.search_help"),
                helpText: settingsStore.t("toolbar.search_help"),
                isActive: searchState.isShowing,
                size: 22,
                iconSize: 11.5
            ) {
                if searchState.isShowing {
                    viewModel.closeSearchReplaceBar()
                } else {
                    if !viewModel.isEditorExpanded {
                        viewModel.isEditorExpanded = true
                    }
                    viewModel.openSearchReplaceBar()
                }
            }

            Spacer(minLength: DS.Spacing.xs)

            if let label = viewModel.currentLabel, !label.isDeleted {
                Text(String(format: "%.3f, %.3f", label.x, label.y))
                    .font(DS.Typography.captionDigits)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                    .padding(.vertical, DS.Metrics.badgeVerticalInset)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                            .fill(ds.controlSubtleFill)
                    )
            }

            ShortcutHelpInfoButton(
                settingsStore: settingsStore,
                isProofreadMode: viewModel.reviewMode.isInProofreadSession
            )
        }
        .padding(.horizontal, DS.Spacing.md)
        .frame(height: DS.Metrics.subBarHeight)
        .background(ds.subHeaderFill)
    }

    var editorBodyContent: some View {
        VStack(spacing: 0) {
            AnimatedInlineSearchDrawer(isShowing: searchState.isShowing) {
                VStack(spacing: 0) {
                    SearchReplaceBarView(viewModel: viewModel, searchState: searchState)
                    DSSeparator(.horizontal, weight: .subtle)
                }
            }

            editorMainPaneContent
        }
    }

    @ViewBuilder
    private var editorMainPaneContent: some View {
        if viewModel.reviewMode == .proofreadDual,
           let deletedEntry = viewModel.selectedDeletedReferenceEntry {
                    deletedEntryRecoveryPane(
                        title: "原翻译稿中被删除的标号（原 #\(Int(deletedEntry.referenceIndex ?? 0) + 1)）",
                        buttonTitle: "从原翻译稿恢复此标号",
                        metadata: {
                            if let cat = deletedEntry.referenceCategoryName,
                               let rx = deletedEntry.referenceX,
                               let ry = deletedEntry.referenceY {
                                return "原分组：\(cat)  ·  原坐标：\(String(format: "%.3f, %.3f", rx, ry))"
                            }
                            return nil
                        }(),
                        text: deletedEntry.referenceText,
                        strikethroughText: false
                    ) {
                        viewModel.restoreDeletedReferenceLabel(deletedEntry)
                    }
                } else if let label = viewModel.currentLabel, label.isDeleted, let idx = viewModel.selectedLabelIndex {
                    let origNum = Int(label.originIndex ?? UInt32(idx)) + 1
                    let origText = label.originText ?? label.effectiveText
                    let origCat = viewModel.categoryName(forIndex: label.originCategoryIndex ?? label.categoryIndex)
                    let origX = label.originX ?? label.x
                    let origY = label.originY ?? label.y
                    deletedEntryRecoveryPane(
                        title: "原翻译稿中被删除的标号（原 #\(origNum)）",
                        buttonTitle: settingsStore.t("proofread.restore_label"),
                        metadata: "原分组：\(origCat)  ·  原坐标：\(String(format: "%.3f, %.3f", origX, origY))",
                        text: origText,
                        strikethroughText: true
                    ) {
                        viewModel.restoreLabel(at: idx)
                    }
                } else if let currentLabel = viewModel.currentLabel {
                    let editorTargetID = "\(viewModel.sessionGeneration)-\(currentLabel.runtimeId)"
                    let editorHighlightColors = MacTextEditorSearchHighlightColors(
                        bounceFill: ds.searchBounceFillNSColor,
                        bounceStroke: ds.searchBounceStrokeNSColor,
                        bounceText: ds.searchBounceTextNSColor,
                        activeFill: ds.searchActiveHighlightFillNSColor,
                        activeStroke: ds.searchActiveHighlightStrokeNSColor,
                        secondaryFill: ds.searchSecondaryHighlightFillNSColor
                    )
                    let textEditor = MacTextEditor(
                        text: Binding(
                            get: { viewModel.currentLabel?.effectiveText ?? "" },
                            set: { viewModel.updateSelectedTranslation($0) }
                        ),
                        targetID: editorTargetID,
                        isEditable: true,
                        focusTrigger: viewModel.focusEditorTrigger,
                        selectionRequest: viewModel.editorSelectionRequest,
                        searchHighlightRanges: searchState.matchRanges(for: currentLabel.runtimeId),
                        activeSearchHighlightRange: searchState.activeMatchRange(for: currentLabel.runtimeId),
                        searchHighlightColors: editorHighlightColors,
                        reduceMotion: ds.reduceMotion,
                        fontSize: settingsStore.editorFontSize,
                        backgroundColor: ds.editorBackgroundNSColor,
                        textColor: ds.editorTextNSColor,
                        textInset: DS.Metrics.editorInset,
                        lineSpacing: DS.ContentTypography.editorLineSpacing(for: settingsStore.editorFontSize),
                        ligatureRules: settingsStore.ligatureRules,
                        quickInputItems: settingsStore.quickInputItems,
                        onAdjustFontSize: { delta in
                            settingsStore.adjustEditorFontSize(delta: delta)
                        }
                    )

                    VStack(spacing: 0) {
                        if viewModel.reviewMode == .proofreadDual {
                            ProofreadEditorVerticalSplitView(
                                referenceHeightRatio: layoutState.proofreadReferenceHeightRatio,
                                defaultReferenceHeightRatio: WorkspaceLayoutState.defaultProofreadReferenceHeightRatio,
                                onCommitReferenceHeightRatio: { newRatio in
                                    layoutState.proofreadReferenceHeightRatio = newRatio
                                },
                                referenceContent: {
                                    ReviewReferenceDiffPane(
                                        entry: viewModel.currentSelectedDiffEntry,
                                        editorFontSize: settingsStore.editorFontSize,
                                        language: settingsStore.appLanguage,
                                        onRevertToReference: {
                                            viewModel.revertSelectedLabelToReference()
                                        }
                                    )
                                },
                                editorContent: {
                                    textEditor
                                }
                            )
                        } else {
                            textEditor
                        }

                        if viewModel.reviewMode == .proofreadDual {
                            DSSeparator(.horizontal, weight: .subtle)
                            let isDone = viewModel.isLabelReviewCompleted(runtimeID: currentLabel.runtimeId)
                            HStack(spacing: DS.Spacing.sm) {
                                Button {
                                    viewModel.confirmAndJumpToNextUnreviewed()
                                } label: {
                                    Label(settingsStore.t("panel.editor.confirm_next"), systemImage: "checkmark.circle.fill")
                                        .font(DS.Typography.captionMedium)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(DS.Colors.confirmed)
                                .controlSize(.small)
                                .help(settingsStore.t("panel.editor.confirm_next_help"))

                                Button(isDone ? settingsStore.t("panel.editor.unmark_done") : settingsStore.t("panel.editor.mark_done")) {
                                    viewModel.toggleReviewCompletedOnSelectedLabel()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(settingsStore.t("panel.editor.toggle_done_help"))

                                Spacer()

                                DSIconButton(
                                    systemImage: "chevron.up",
                                    accessibilityLabel: settingsStore.t("menu.review.prev_diff"),
                                    helpText: settingsStore.t("panel.editor.prev_diff_help"),
                                    size: 24,
                                    iconSize: 11
                                ) {
                                    viewModel.jumpToPreviousDiffEntry()
                                }

                                DSIconButton(
                                    systemImage: "chevron.down",
                                    accessibilityLabel: settingsStore.t("menu.review.next_diff"),
                                    helpText: settingsStore.t("panel.editor.next_diff_help"),
                                    size: 24,
                                    iconSize: 11
                                ) {
                                    viewModel.jumpToNextDiffEntry()
                                }
                            }
                            .padding(.horizontal, DS.Spacing.md)
                            .padding(.vertical, DS.Spacing.xs + 2)
                            .background(ds.panelBackground)
                        }
                    }
                } else {
                    VStack {
                        Spacer()
                        Text(settingsStore.t("panel.editor.empty_body"))
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.textTertiary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: ds.editorBackgroundNSColor))
                }
    }

    private func selectedLabelCategoryMenu(label: LabelSnapshot) -> some View {
        EditorCategoryPickerPill(
            selectedCategoryIndex: label.categoryIndex,
            categoryName: viewModel.categoryName(forIndex: label.categoryIndex),
            categoryHex: categoryHexString(forIndex: label.categoryIndex),
            categories: viewModel.snapshot.categories,
            isDisabled: !viewModel.capabilities.canCycleSelectedLabelCategory,
            helpText: settingsStore.t("panel.change_group_help")
        ) { newIndex in
            viewModel.updateSelectedCategory(newIndex)
        }
    }

    private func deletedEntryRecoveryPane(
        title: String,
        buttonTitle: String,
        metadata: String?,
        text: String,
        strikethroughText: Bool,
        onRestore: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack {
                Image(systemName: "trash.slash")
                    .foregroundStyle(DS.Colors.destructive)
                Text(title)
                    .font(DS.Typography.sectionTitle)
                Spacer()
                Button(buttonTitle, action: onRestore)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            if let metadata {
                Text(metadata)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            ScrollView {
                Text(text.isEmpty ? "（空文本）" : text)
                    .font(.system(size: CGFloat(settingsStore.editorFontSize)))
                    .strikethrough(strikethroughText)
                    .foregroundStyle(strikethroughText ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(DS.Spacing.sm + 2)
            .background(ds.textBackground)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
            )
        }
        .padding(DS.Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ds.panelBackground)
    }
}

/// Custom-rendered category capsule button + compact popover for the editor header.
/// Avoids macOS SwiftUI `Menu(.borderlessButton)` stripping color dots and capsule fills.
private struct EditorCategoryPickerPill: View {
    let selectedCategoryIndex: UInt32
    let categoryName: String
    let categoryHex: String
    let categories: [CategorySnapshot]
    let isDisabled: Bool
    let helpText: String
    let onSelect: (UInt32) -> Void

    @Environment(\.dsAppearance) private var ds
    @State private var isPopoverPresented: Bool = false
    @State private var isHovered: Bool = false
    @State private var hoveredRowIndex: UInt32?

    var body: some View {
        let resolved = ds.categoryStyle(hex: categoryHex, isSelected: false)

        Button {
            isPopoverPresented.toggle()
        } label: {
            HStack(spacing: DS.Spacing.xs) {
                Circle()
                    .fill(resolved.dotColor)
                    .frame(width: 7, height: 7)
                Text(categoryName)
                    .font(DS.Typography.micro)
                    .foregroundStyle(resolved.foreground)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(resolved.foreground.opacity(0.72))
            }
            .padding(.horizontal, DS.Metrics.badgeHorizontalInset + 2)
            .padding(.vertical, DS.Metrics.badgeVerticalInset + 1)
            .background(
                Capsule()
                    .fill(resolved.background)
            )
            .overlay {
                if let border = resolved.border ?? (isHovered ? resolved.dotColor.opacity(0.45) : nil) {
                    Capsule().strokeBorder(border, lineWidth: 0.75)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help(helpText)
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                isHovered = hovering
            }
        }
        .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                ForEach(categories, id: \.index) { cat in
                    let isCurrent = cat.index == selectedCategoryIndex
                    let rowHovered = hoveredRowIndex == cat.index
                    Button {
                        onSelect(cat.index)
                        isPopoverPresented = false
                    } label: {
                        HStack(spacing: DS.Spacing.sm) {
                            Circle()
                                .fill(Color(hex: cat.colorHex))
                                .frame(width: 8, height: 8)
                            Text(cat.name)
                                .font(DS.Typography.callout)
                                .foregroundStyle(DS.Colors.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: DS.Spacing.md)
                            if isCurrent {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(DS.Colors.accent)
                            }
                        }
                        .padding(.horizontal, DS.Spacing.sm)
                        .padding(.vertical, DS.Spacing.xs + 1)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                .fill(rowHovered ? ds.hoverFill : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredRowIndex = hovering ? cat.index : (hoveredRowIndex == cat.index ? nil : hoveredRowIndex)
                    }
                }
            }
            .padding(DS.Spacing.xs + 2)
            .frame(minWidth: 148)
        }
    }
}
