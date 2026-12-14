import Foundation
import LabelPlusEngine

/// Single source of truth for which workspace actions are currently permitted.
///
/// Centralizing these guards prevents menu bar commands, context menus, toolbars,
/// and sheets from drifting out of sync across translation, legacy dual-file proofread,
/// and v2 proofread project sessions.
struct WorkspaceCapabilities: Equatable {
    // Document & structural capabilities
    let canSaveAs: Bool
    let canExportSinglePage: Bool
    let canEditProjectPictures: Bool
    let canAddExternalPictures: Bool
    let canRemapPictures: Bool
    let canEditComment: Bool
    let canEditCategories: Bool
    let canDeleteCategory: Bool
    let canRemovePage: Bool
    let canAutoBackup: Bool

    // Batch text transform capabilities
    let canRunBatchReplaceAll: Bool
    let canRunBatchFormatFix: Bool
    let canConvertScript: Bool

    // Selected-label editing capabilities
    let canEditSelectedLabel: Bool
    let canDeleteSelectedLabel: Bool
    let canCycleSelectedLabelCategory: Bool
    let canMoveSelectedLabelUp: Bool
    let canMoveSelectedLabelDown: Bool

    // Proofread & review capabilities
    let canToggleSelectedLabelReviewDone: Bool
    let canJumpDiff: Bool
    let canRevertSelectedLabel: Bool
    let canExitProofreadMode: Bool

    @MainActor
    static func resolve(for viewModel: WorkspaceViewModel) -> WorkspaceCapabilities {
        let isProofreadProject = viewModel.isProofreadSession
        let hasPages = !viewModel.snapshot.pages.isEmpty
        let hasCurrentPage = viewModel.currentPage != nil
        let hasDirectoryContext = viewModel.currentFileURL != nil || viewModel.imagesDirectoryURL != nil
        let currentLabel = viewModel.currentLabel
        let isSelectedLabelActive = currentLabel?.isDeleted == false
        let isSelectedLabelDeleted = currentLabel?.isDeleted == true
        let selectedIdx = viewModel.selectedLabelIndex

        let canMoveUp: Bool = {
            guard isSelectedLabelActive, let idx = selectedIdx else { return false }
            return viewModel.adjacentActiveLabelIndex(from: idx, delta: -1) != nil
        }()
        let canMoveDown: Bool = {
            guard isSelectedLabelActive, let idx = selectedIdx else { return false }
            return viewModel.adjacentActiveLabelIndex(from: idx, delta: 1) != nil
        }()

        let selectedDiff = viewModel.currentSelectedDiffEntry
        let canRevert = viewModel.reviewMode == .proofreadDual
            && isSelectedLabelActive
            && selectedDiff?.textChanged == true
            && selectedDiff?.referenceIndex != nil

        return WorkspaceCapabilities(
            canSaveAs: !isProofreadProject,
            canExportSinglePage: !isProofreadProject && hasCurrentPage,
            canEditProjectPictures: !isProofreadProject && hasDirectoryContext,
            canAddExternalPictures: !isProofreadProject && hasDirectoryContext,
            canRemapPictures: !isProofreadProject && hasPages && viewModel.imagesDirectoryURL != nil,
            canEditComment: !isProofreadProject,
            canEditCategories: !isProofreadProject,
            canDeleteCategory: !isProofreadProject && viewModel.snapshot.categories.count > 1,
            canRemovePage: !isProofreadProject && hasCurrentPage,
            canAutoBackup: !isProofreadProject,
            canRunBatchReplaceAll: !isProofreadProject,
            canRunBatchFormatFix: !isProofreadProject,
            canConvertScript: !isProofreadProject && !viewModel.isConvertingScript && hasPages,
            canEditSelectedLabel: isSelectedLabelActive,
            canDeleteSelectedLabel: isSelectedLabelActive,
            canCycleSelectedLabelCategory: !isSelectedLabelDeleted && viewModel.snapshot.categories.count > 1,
            canMoveSelectedLabelUp: canMoveUp,
            canMoveSelectedLabelDown: canMoveDown,
            canToggleSelectedLabelReviewDone: viewModel.reviewMode.isInProofreadSession && isSelectedLabelActive,
            canJumpDiff: viewModel.reviewMode == .proofreadDual,
            canRevertSelectedLabel: canRevert,
            canExitProofreadMode: viewModel.reviewMode.isInProofreadSession && !isProofreadProject
        )
    }
}
