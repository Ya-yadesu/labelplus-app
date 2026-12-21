import AppKit
import LabelPlusEngine
import SwiftUI

/// Independent-lifecycle floating proofread editor card for Focus Proofreading Mode.
/// - Hosts the sole active `MacTextEditor` when Focus mode is active (strict single-editor invariant).
/// - Collapses the original reference section when `reviewMode == .proofreadSingleHidden`.
/// - Handles Added labels, soft-deleted Ghost recovery, and Queue Completion summary states.
/// - Renders on a near-opaque system panel surface for fatigue-free legibility over B&W manga art.
struct FocusProofreadCard: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var layoutState: WorkspaceLayoutState
    @ObservedObject var searchState: SearchReplaceState
    let sectionHeights: FocusCardSectionHeights
    let cardWidth: CGFloat
    let dragCoordinateSpace: String
    let isDraggingCard: Bool
    let onDragChanged: (CGSize) -> Void
    let onDragEnded: (CGSize) -> Void
    let onResetPosition: () -> Void

    @Environment(\.dsAppearance) private var ds

    init(
        viewModel: WorkspaceViewModel,
        layoutState: WorkspaceLayoutState,
        sectionHeights: FocusCardSectionHeights,
        cardWidth: CGFloat,
        dragCoordinateSpace: String,
        isDraggingCard: Bool,
        onDragChanged: @escaping (CGSize) -> Void,
        onDragEnded: @escaping (CGSize) -> Void,
        onResetPosition: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.settingsStore = viewModel.settingsStore
        self.layoutState = layoutState
        self.searchState = viewModel.searchState
        self.sectionHeights = sectionHeights
        self.cardWidth = cardWidth
        self.dragCoordinateSpace = dragCoordinateSpace
        self.isDraggingCard = isDraggingCard
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
        self.onResetPosition = onResetPosition
    }

    private var showsReferencePane: Bool {
        viewModel.reviewMode == .proofreadDual
    }

    private var shouldShowCompletionSummary: Bool {
        if viewModel.isFocusQueueCompleted {
            return true
        }
        guard !viewModel.snapshot.pages.isEmpty else { return false }
        return viewModel.currentLabel == nil && viewModel.focusNavigationQueue().isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            FocusCardTopDragHandle(
                helpText: settingsStore.t("focus.card.drag_handle_help"),
                coordinateSpaceName: dragCoordinateSpace,
                isDraggingExternal: isDraggingCard,
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded,
                onResetPosition: onResetPosition
            )

            Group {
                if shouldShowCompletionSummary {
                    completionSummaryContent
                } else if let label = viewModel.currentLabel, label.isDeleted, let idx = viewModel.selectedLabelIndex {
                    deletedGhostContent(label: label, rawIndex: idx)
                } else if let label = viewModel.currentLabel, let idx = viewModel.selectedLabelIndex {
                    activeEditorContent(label: label, rawIndex: idx)
                } else {
                    emptySelectionContent
                }
            }
        }
        .background {
            cardBackgroundSurface
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .strokeBorder(
                    isDraggingCard ? DS.Colors.accent.opacity(0.65) : cardBorderColor,
                    lineWidth: (isDraggingCard || ds.increaseContrast) ? 1.25 : 0.85
                )
        )
        .shadow(
            color: Color.black.opacity(ds.isDark ? (isDraggingCard ? 0.54 : 0.44) : (isDraggingCard ? 0.24 : 0.16)),
            radius: isDraggingCard ? 24 : 18,
            x: 0,
            y: isDraggingCard ? 10 : 6
        )
    }

    private var cardBackgroundSurface: some View {
        ZStack {
            if !ds.reduceTransparency {
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .fill(.regularMaterial)
            }
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(ds.panelBackground.opacity(ds.reduceTransparency ? 1.0 : 0.92))
        }
    }

    private var cardBorderColor: Color {
        if ds.increaseContrast {
            return ds.isDark ? Color.white.opacity(0.32) : Color.black.opacity(0.26)
        }
        return ds.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
    }

    // MARK: - 1. Active Label Editor State

    private func activeEditorContent(label: LabelSnapshot, rawIndex: Int) -> some View {
        let displayNum = viewModel.displayNumber(forRawLabelIndex: rawIndex) ?? (rawIndex + 1)
        let catHex = categoryHexString(forIndex: label.categoryIndex)
        let diffEntry = viewModel.currentSelectedDiffEntry
        let isAdded = label.originIndex == nil
        let isMarked = viewModel.isLabelMarked(runtimeID: label.runtimeId)
        let isConfirmed = viewModel.isLabelReviewCompleted(runtimeID: label.runtimeId)

        let editorTargetID = "\(viewModel.sessionGeneration)-\(label.runtimeId)"
        let editorHighlightColors = MacTextEditorSearchHighlightColors(
            bounceFill: ds.searchBounceFillNSColor,
            bounceStroke: ds.searchBounceStrokeNSColor,
            bounceText: ds.searchBounceTextNSColor,
            activeFill: ds.searchActiveHighlightFillNSColor,
            activeStroke: ds.searchActiveHighlightStrokeNSColor,
            secondaryFill: ds.searchSecondaryHighlightFillNSColor
        )

        return VStack(spacing: 0) {
            // Compact Header
            HStack(spacing: DS.Spacing.xs + 2) {
                DSNumberBadge(
                    text: "\(displayNum)",
                    categoryHex: catHex,
                    isSelected: true
                )

                if showsReferencePane,
                   let origIdx = label.originIndex,
                   Int(origIdx) + 1 != displayNum {
                    Text("原 #\(Int(origIdx) + 1)")
                        .font(DS.Typography.microDigits)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                        .padding(.vertical, DS.Metrics.badgeVerticalInset)
                        .background(Capsule().fill(ds.controlSubtleFill))
                }

                EditorCategoryPickerPill(
                    selectedCategoryIndex: label.categoryIndex,
                    categoryName: viewModel.categoryName(forIndex: label.categoryIndex),
                    categoryHex: catHex,
                    categories: viewModel.snapshot.categories,
                    isDisabled: !viewModel.capabilities.canCycleSelectedLabelCategory,
                    helpText: settingsStore.t("panel.change_group_help")
                ) { newIndex in
                    viewModel.updateSelectedCategory(newIndex)
                }

                activeStatusPill(
                    isConfirmed: isConfirmed,
                    isAdded: isAdded,
                    diffEntry: diffEntry
                )

                Spacer(minLength: DS.Spacing.xs)

                DSIconButton(
                    systemImage: isMarked ? "flag.fill" : "flag",
                    accessibilityLabel: settingsStore.t("menu.edit.toggle_mark"),
                    helpText: "\(settingsStore.t("menu.edit.toggle_mark")) (\(settingsStore.binding(for: .labelMarkToggle).displayString))",
                    isActive: isMarked,
                    activeTint: DS.Colors.warning,
                    size: 22,
                    iconSize: 11
                ) {
                    viewModel.toggleMarkOnSelectedLabel()
                }

                if layoutState.focusCardCustomOffset != nil {
                    DSIconButton(
                        systemImage: "arrow.counterclockwise",
                        accessibilityLabel: settingsStore.t("focus.card.reset_position"),
                        helpText: settingsStore.t("focus.card.reset_position_help"),
                        size: 22,
                        iconSize: 10.5
                    ) {
                        onResetPosition()
                    }
                }

                DSIconButton(
                    systemImage: "arrow.left.arrow.right",
                    accessibilityLabel: settingsStore.t("focus.card.mirror_side"),
                    helpText: "\(settingsStore.t("focus.card.mirror_side_help")) (\(settingsStore.binding(for: .focusMirrorCard).displayString))",
                    size: 22,
                    iconSize: 10.5
                ) {
                    withAnimation(ds.fastAnimation) {
                        layoutState.toggleFocusCardSide(cardWidth: cardWidth)
                    }
                }

                ShortcutHelpInfoButton(
                    settingsStore: settingsStore,
                    isProofreadMode: true
                )
            }
            .padding(.horizontal, DS.Spacing.md)
            .frame(height: FocusProofreadLayout.headerBarHeight)
            .background(ds.subHeaderFill)

            DSSeparator(.horizontal, weight: .subtle)

            // Reference Original Translation Area (hidden when reviewMode == .proofreadSingleHidden)
            if showsReferencePane {
                if isAdded {
                    HStack(spacing: DS.Spacing.xs + 2) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(DS.Colors.diffAdded)
                        Text(settingsStore.t("focus.card.added_banner"))
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, DS.Spacing.md)
                    .frame(height: FocusProofreadLayout.addedBannerHeight)
                    .background(ds.referenceColumnTint)
                } else {
                    referenceReadOnlySection(label: label, diffEntry: diffEntry)
                        .frame(height: sectionHeights.referenceHeight)
                }
                DSSeparator(.horizontal, weight: .subtle)
            }

            // Proofread Text Editor (sole active MacTextEditor in Focus Mode)
            MacTextEditor(
                text: Binding(
                    get: { viewModel.currentLabel?.effectiveText ?? "" },
                    set: { viewModel.updateSelectedTranslation($0) }
                ),
                targetID: editorTargetID,
                isEditable: true,
                focusTrigger: viewModel.focusEditorTrigger,
                selectionRequest: viewModel.editorSelectionRequest,
                searchHighlightRanges: searchState.matchRanges(for: label.runtimeId),
                activeSearchHighlightRange: searchState.activeMatchRange(for: label.runtimeId),
                searchHighlightColors: editorHighlightColors,
                reduceMotion: ds.reduceMotion,
                fontSize: settingsStore.editorFontSize,
                backgroundColor: ds.editorBackgroundNSColor,
                textColor: ds.editorTextNSColor,
                textInset: NSSize(width: 12, height: 10),
                lineSpacing: DS.ContentTypography.editorLineSpacing(for: settingsStore.editorFontSize),
                ligatureRules: settingsStore.ligatureRules,
                quickInputPhrases: settingsStore.quickInputPhrases,
                onAdjustFontSize: { delta in
                    settingsStore.adjustEditorFontSize(delta: delta)
                }
            )
            .frame(maxWidth: .infinity)
            .frame(height: sectionHeights.editorHeight)

            DSSeparator(.horizontal, weight: .subtle)

            // Minimal Bottom Action Bar
            bottomActionBar(isConfirmed: isConfirmed)
        }
    }

    @ViewBuilder
    private func activeStatusPill(
        isConfirmed: Bool,
        isAdded: Bool,
        diffEntry: LabelDiffEntry?
    ) -> some View {
        if isConfirmed {
            DSStatusIndicator(
                title: settingsStore.t("focus.card.status_confirmed"),
                systemImage: "checkmark.circle.fill",
                tint: DS.Colors.confirmed
            )
        } else if isAdded {
            DSStatusIndicator(
                title: settingsStore.t("panel.review.diff.added"),
                systemImage: "plus",
                tint: DS.Colors.diffAdded
            )
        } else if diffEntry?.status == .modified {
            DSStatusIndicator(
                title: settingsStore.t("panel.review.diff.text_modified"),
                systemImage: "pencil",
                tint: DS.Colors.diffModified
            )
        }
    }

    private func referenceReadOnlySection(
        label: LabelSnapshot,
        diffEntry: LabelDiffEntry?
    ) -> some View {
        let originalText = label.originText ?? diffEntry?.referenceText ?? ""
        let canRevert = diffEntry?.referenceIndex != nil && diffEntry?.textChanged == true

        return VStack(alignment: .leading, spacing: DS.Spacing.xxs + 1) {
            HStack(spacing: DS.Spacing.xs) {
                Image(systemName: "lock.doc")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(DS.Colors.textTertiary)
                Text(settingsStore.t("panel.review.col_translation_readonly"))
                    .font(DS.Typography.micro)
                    .foregroundStyle(DS.Colors.textSecondary)
                Spacer(minLength: DS.Spacing.xs)
                if canRevert {
                    Button(settingsStore.t("panel.review.ref.revert")) {
                        viewModel.revertSelectedLabelToReference()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help(
                        settingsStore.f(
                            "panel.review.ref.revert_help_fmt",
                            settingsStore.binding(for: .proofreadRevertRef).displayString
                        )
                    )
                }
            }
            .frame(height: FocusProofreadLayout.referenceHeaderHeight - 4)

            ScrollView(.vertical, showsIndicators: sectionHeights.referenceScrolls) {
                Group {
                    if let diffEntry, diffEntry.textChanged, !diffEntry.textDiff.isEmpty {
                        Text(ReviewReferenceDiffPane.attributedDiff(from: diffEntry.textDiff))
                            .font(DS.ContentTypography.referenceFont(editorFontSize: settingsStore.editorFontSize))
                            .lineSpacing(DS.ContentTypography.referenceLineSpacing)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(originalText.isEmpty ? settingsStore.t("panel.review.ref.empty_text") : originalText)
                            .font(DS.ContentTypography.referenceFont(editorFontSize: settingsStore.editorFontSize))
                            .lineSpacing(DS.ContentTypography.referenceLineSpacing)
                            .foregroundStyle(originalText.isEmpty ? DS.Colors.textTertiary : DS.Colors.textPrimary.opacity(0.88))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ds.referenceColumnTint)
    }

    private func bottomActionBar(isConfirmed: Bool) -> some View {
        let queueProgress = viewModel.focusQueueProgress()
        let overall = viewModel.reviewCompletionStats
        let progressText: String = {
            if let cur = queueProgress.currentOneBased, queueProgress.total > 0 {
                return "\(cur) / \(queueProgress.total)"
            }
            return "\(overall.completed) / \(overall.total)"
        }()
        let nextKey = settingsStore.binding(for: .labelNextCross).displayString
        let prevKey = settingsStore.binding(for: .labelPrevCross).displayString
        let skipNextKey = settingsStore.binding(for: .labelNext).displayString
        let primaryLabel = settingsStore.focusAutoConfirmOnNext
            ? settingsStore.t("panel.editor.confirm_next")
            : settingsStore.t("focus.card.next_only")

        return HStack(spacing: DS.Spacing.xs) {
            DSIconButton(
                systemImage: "chevron.left",
                accessibilityLabel: settingsStore.t("menu.tools.prev_label_cross"),
                helpText: "\(settingsStore.t("menu.tools.prev_label_cross")) (\(prevKey))",
                size: 24,
                iconSize: 11
            ) {
                viewModel.selectPreviousLabel(crossPage: true)
            }

            Text(progressText)
                .font(DS.Typography.captionMediumDigits)
                .foregroundStyle(DS.Colors.textSecondary)
                .padding(.horizontal, DS.Spacing.xs)
                .help(settingsStore.f("panel.review.total_done_stats", overall.completed, overall.total))

            DSIconButton(
                systemImage: "chevron.right",
                accessibilityLabel: settingsStore.t("menu.tools.next_label"),
                helpText: "\(settingsStore.t("menu.tools.next_label")) (\(skipNextKey))",
                size: 24,
                iconSize: 11
            ) {
                viewModel.selectNextLabel(crossPage: true)
            }

            Spacer(minLength: DS.Spacing.xs)

            DSIconButton(
                systemImage: isConfirmed ? "checkmark.circle.fill" : "checkmark.circle",
                accessibilityLabel: settingsStore.t("menu.review.toggle_done"),
                helpText: settingsStore.f(
                    "panel.editor.toggle_done_help_fmt",
                    settingsStore.binding(for: .proofreadToggleDone).displayString
                ),
                isActive: isConfirmed,
                activeTint: DS.Colors.confirmed,
                size: 24,
                iconSize: 12.5
            ) {
                viewModel.toggleReviewCompletedOnSelectedLabel()
            }

            Button {
                viewModel.confirmAndJumpToNextUnreviewed()
            } label: {
                HStack(spacing: DS.Spacing.xs) {
                    if settingsStore.focusAutoConfirmOnNext {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(primaryLabel)
                        .font(DS.Typography.captionMedium)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(settingsStore.focusAutoConfirmOnNext ? DS.Colors.confirmed : DS.Colors.accent)
            .controlSize(.small)
            .help(settingsStore.f("panel.editor.confirm_next_help_fmt", nextKey))
        }
        .padding(.horizontal, DS.Spacing.md)
        .frame(height: FocusProofreadLayout.footerBarHeight)
        .background(ds.panelBackground.opacity(0.65))
    }

    // MARK: - 2. Soft-Deleted Ghost Recovery State

    private func deletedGhostContent(label: LabelSnapshot, rawIndex: Int) -> some View {
        let origNum = Int(label.originIndex ?? UInt32(rawIndex)) + 1
        let origText = label.originText ?? label.effectiveText
        let origCat = viewModel.categoryName(forIndex: label.originCategoryIndex ?? label.categoryIndex)

        return VStack(spacing: 0) {
            HStack(spacing: DS.Spacing.xs + 2) {
                DSNumberBadge(text: "#\(origNum)", categoryHex: "FF3B30", isDeleted: true)
                Text(settingsStore.f("focus.card.deleted_title_fmt", origNum))
                    .font(DS.Typography.sectionTitle)
                    .foregroundStyle(DS.Colors.destructive)
                    .lineLimit(1)
                Spacer(minLength: DS.Spacing.xs)
                Text(origCat)
                    .font(DS.Typography.micro)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                    .padding(.vertical, DS.Metrics.badgeVerticalInset)
                    .background(Capsule().fill(ds.controlSubtleFill))
            }
            .padding(.horizontal, DS.Spacing.md)
            .frame(height: FocusProofreadLayout.headerBarHeight)
            .background(DS.Colors.destructive.opacity(ds.isDark ? 0.14 : 0.08))

            DSSeparator(.horizontal, weight: .subtle)

            ScrollView {
                Text(origText.isEmpty ? settingsStore.t("panel.review.ref.empty_text") : origText)
                    .font(DS.ContentTypography.referenceFont(editorFontSize: settingsStore.editorFontSize))
                    .strikethrough(true, color: DS.Colors.destructive.opacity(0.8))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Spacing.md)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ds.referenceColumnTint)

            DSSeparator(.horizontal, weight: .subtle)

            HStack(spacing: DS.Spacing.xs) {
                DSIconButton(
                    systemImage: "chevron.left",
                    accessibilityLabel: settingsStore.t("menu.tools.prev_label_cross"),
                    size: 24,
                    iconSize: 11
                ) {
                    viewModel.selectPreviousLabel(crossPage: true)
                }
                DSIconButton(
                    systemImage: "chevron.right",
                    accessibilityLabel: settingsStore.t("menu.tools.next_label"),
                    size: 24,
                    iconSize: 11
                ) {
                    viewModel.selectNextLabel(crossPage: true)
                }
                Spacer(minLength: DS.Spacing.xs)
                Button {
                    viewModel.restoreLabel(at: rawIndex)
                } label: {
                    Label(settingsStore.t("proofread.restore_label"), systemImage: "arrow.uturn.backward.circle.fill")
                        .font(DS.Typography.captionMedium)
                }
                .buttonStyle(.borderedProminent)
                .tint(DS.Colors.destructive)
                .controlSize(.small)
            }
            .padding(.horizontal, DS.Spacing.md)
            .frame(height: FocusProofreadLayout.footerBarHeight)
            .background(ds.panelBackground.opacity(0.65))
        }
    }

    // MARK: - 3. Queue Completion Summary State

    private var completionSummaryContent: some View {
        let stats = viewModel.reviewCompletionStats
        let isFiltered = viewModel.reviewFilter != .all
        let isAllDone = stats.total > 0 && stats.completed == stats.total

        return VStack(spacing: DS.Spacing.md) {
            Spacer(minLength: DS.Spacing.xs)

            Image(systemName: isAllDone ? "checkmark.seal.fill" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(isAllDone ? DS.Colors.confirmed : DS.Colors.proofread)

            VStack(spacing: DS.Spacing.xs) {
                Text(
                    isAllDone
                        ? settingsStore.t("focus.complete.title_all_done")
                        : settingsStore.f(
                            "focus.complete.title_filtered_fmt",
                            viewModel.reviewFilter.localizedName(for: settingsStore.appLanguage)
                        )
                )
                .font(DS.Typography.sectionTitle)
                .foregroundStyle(DS.Colors.textPrimary)

                Text(settingsStore.f("focus.complete.stats_fmt", stats.completed, stats.total))
                    .font(DS.Typography.captionDigits)
                    .foregroundStyle(DS.Colors.textSecondary)
            }

            HStack(spacing: DS.Spacing.sm) {
                if isFiltered {
                    Button(settingsStore.t("focus.complete.switch_all")) {
                        viewModel.reviewFilter = .all
                        viewModel.jumpToFirstLabelInFocusQueue()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DS.Colors.proofread)
                    .controlSize(.small)
                } else if stats.total > 0 {
                    Button(settingsStore.t("focus.complete.review_from_start")) {
                        viewModel.jumpToFirstLabelInFocusQueue()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button(settingsStore.t("focus.complete.back_classic")) {
                    viewModel.setProofreadPresentation(.classic)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Spacer(minLength: DS.Spacing.xs)
        }
        .padding(DS.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 4. Empty Selection State

    private var emptySelectionContent: some View {
        let queue = viewModel.focusNavigationQueue()
        return VStack(spacing: DS.Spacing.sm) {
            Spacer(minLength: DS.Spacing.xs)
            Image(systemName: "text.cursor")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(DS.Colors.textTertiary)
            Text(settingsStore.t("panel.editor.empty_body"))
                .font(DS.Typography.callout)
                .foregroundStyle(DS.Colors.textSecondary)
            if !queue.isEmpty {
                Button(settingsStore.t("focus.complete.review_from_start")) {
                    viewModel.jumpToFirstLabelInFocusQueue()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            Spacer(minLength: DS.Spacing.xs)
        }
        .padding(DS.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func categoryHexString(forIndex index: UInt32) -> String {
        viewModel.snapshot.categories.first(where: { $0.index == index })?.colorHex ?? "FF0000"
    }
}

/// Top grabber handle bar integrated along the upper edge of `FocusProofreadCard`, echoing
/// the frosted-capsule visual language of `CanvasLeftGrabberHandle` to signal drag-to-reposition.
/// Double-clicking resets the card back to its default anchor-coupled dock position.
private struct FocusCardTopDragHandle: View {
    let helpText: String
    let coordinateSpaceName: String
    let isDraggingExternal: Bool
    let onDragChanged: (CGSize) -> Void
    let onDragEnded: (CGSize) -> Void
    let onResetPosition: () -> Void

    @Environment(\.dsAppearance) private var ds
    @State private var isHovered: Bool = false
    @State private var isDraggingLocal: Bool = false
    @State private var cursorPushed: Bool = false

    private var isActive: Bool {
        isHovered || isDraggingLocal || isDraggingExternal
    }

    var body: some View {
        ZStack {
            Capsule()
                .fill(pillFill)
                .frame(
                    width: isActive ? 48 : 36,
                    height: isActive ? 4.5 : 3.5
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            ds.isDark
                                ? Color.white.opacity(isActive ? 0.36 : 0.16)
                                : Color.black.opacity(isActive ? 0.22 : 0.10),
                            lineWidth: 0.65
                        )
                )
                .animation(ds.fastAnimation, value: isActive)
        }
        .frame(maxWidth: .infinity)
        .frame(height: FocusProofreadLayout.dragHandleStripHeight)
        .background(ds.subHeaderFill)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
            updateCursor()
        }
        .onDisappear {
            isHovered = false
            isDraggingLocal = false
            popCursorIfNeeded()
        }
        .onTapGesture(count: 2) {
            onResetPosition()
        }
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named(coordinateSpaceName))
                .onChanged { value in
                    if !isDraggingLocal {
                        isDraggingLocal = true
                        updateCursor()
                    }
                    onDragChanged(value.translation)
                }
                .onEnded { value in
                    isDraggingLocal = false
                    updateCursor()
                    onDragEnded(value.translation)
                }
        )
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(helpText))
        .help(helpText)
    }

    private var pillFill: Color {
        if isDraggingLocal || isDraggingExternal {
            return DS.Colors.accent.opacity(ds.isDark ? 0.80 : 0.72)
        }
        if ds.isDark {
            return Color.white.opacity(isHovered ? 0.48 : 0.26)
        }
        return Color.black.opacity(isHovered ? 0.34 : 0.18)
    }

    private func updateCursor() {
        if isDraggingLocal {
            if cursorPushed {
                NSCursor.closedHand.set()
            } else {
                NSCursor.closedHand.push()
                cursorPushed = true
            }
        } else if isHovered {
            if cursorPushed {
                NSCursor.openHand.set()
            } else {
                NSCursor.openHand.push()
                cursorPushed = true
            }
        } else {
            popCursorIfNeeded()
        }
    }

    private func popCursorIfNeeded() {
        if cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }
}
