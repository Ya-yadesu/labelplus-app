import Combine
import Foundation
import LabelPlusEngine

/// Isolated observable state for the non-blocking inline Search & Replace bar (`⌘F`).
/// Keeping these properties off `WorkspaceViewModel` prevents typing search queries or
/// refreshing match lists from triggering canvas or label-tree redraws.
@MainActor
final class SearchReplaceState: ObservableObject {
    @Published var isShowing: Bool = false
    @Published var searchQuery: String = ""
    @Published var replaceQuery: String = ""
    @Published var ignoreCase: Bool = true
    @Published var wrapAround: Bool = true
    @Published var useRegex: Bool = false
    @Published var focusTrigger: Int = 0
    @Published var matches: [SearchMatch] = []
    @Published var currentMatchIndex: Int?
    @Published var regexError: String?
}

/// Isolated observable state for workspace modal sheets, alerts, and format-checker results.
/// Keeps modal routing changes isolated from the main document workspace views.
@MainActor
final class WorkspaceSheetRouter: ObservableObject {
    @Published var formatCheckerIssues: [FormatIssue] = []
    @Published var isShowingFormatChecker: Bool = false
    @Published var projectPicturesSheetMode: ProjectPicturesSheetMode?
    @Published var activeImageConflict: PendingImageConflict?
    @Published var isShowingPictureRemapSheet: Bool = false
    @Published var isShowingEnterProofreadSheet: Bool = false
    @Published var activeReconcileReport: ReconcileReport?
    @Published var isShowingMultiMergeSheet: Bool = false
    @Published var multiMergeInitialDirectory: URL?
    @Published var multiMergeInitialFiles: [URL] = []
    @Published var lastErrorMessage: String?
}
