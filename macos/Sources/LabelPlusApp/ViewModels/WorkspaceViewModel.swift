import AppKit
import Combine
import Foundation
import LabelPlusEngine
import SwiftUI
import UniformTypeIdentifiers

enum WorkMode: String, CaseIterable {
    case label = "标号模式"
    case input = "输入模式"

    var toggled: WorkMode {
        self == .label ? .input : .label
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .label: return L10n.t("mode.work.label", language: language)
        case .input: return L10n.t("mode.work.input", language: language)
        }
    }
}

enum ViewMode: String, CaseIterable {
    case index = "顺序浏览"
    case group = "分组浏览"

    var toggled: ViewMode {
        self == .index ? .group : .index
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .index: return L10n.t("mode.view.index", language: language)
        case .group: return L10n.t("mode.view.group", language: language)
        }
    }
}

private extension DocumentEvent {
    var eventRevision: UInt64 {
        switch self {
        case .projectReloaded(let revision),
             .commentChanged(let revision),
             .categoriesChanged(let revision),
             .pagesChanged(let revision),
             .pageLabelsChanged(_, let revision),
             .labelUpdated(_, _, let revision),
             .savedStateChanged(_, let revision):
            return revision
        }
    }
}

private final class EngineEventBridge: SessionEventListener, @unchecked Sendable {
    private let handler: @Sendable (DocumentEvent) -> Void

    init(handler: @escaping @Sendable (DocumentEvent) -> Void) {
        self.handler = handler
    }

    func onEvent(event: DocumentEvent) {
        handler(event)
    }
}

/// One-shot request instructing the canvas viewport to center on a normalized image coordinate.
struct CanvasCenterRequest: Equatable {
    let x: Double
    let y: Double
    let animated: Bool
    let token: Int
}

/// Companion `.txt` conflict detected when opening a v2 proofread project that has no portable
/// sidecar metadata yet and encounters an existing sibling `.txt` that may be the original translation.
struct AmbiguousProofreadCompanion: Equatable {
    let projectURL: URL
    let candidateLPURL: URL
    let matchesReferenceBaseline: Bool
}

@MainActor
final class WorkspaceViewModel: ObservableObject {
    let settingsStore: AppSettingsStore
    let dialogs: any WorkspaceDialogPresenting

    @Published private(set) var snapshot: ProjectSnapshot
    @Published var selectedPageIndex: Int? {
        didSet {
            if oldValue != selectedPageIndex {
                canvasHoverState.clear()
                refreshCachedCurrentImageURL()
            }
        }
    }
    @Published var selectedLabelIndex: Int?
    /// Active category selected in the top GroupBar (used when placing new labels).
    @Published var activeCategoryIndex: UInt32 = 0

    @Published var workMode: WorkMode = .label
    @Published var viewMode: ViewMode
    @Published var cachedCurrentImageURL: URL?
    @Published var isEditorExpanded: Bool = true
    @Published var markedLabelIDs: Set<UInt64> = []
    @Published var isConvertingScript: Bool = false

    // Proofread Project Mode (translation / proofreadDual / proofreadSingleHidden)
    @Published var reviewMode: ReviewSessionMode = .translation {
        didSet {
            if oldValue != reviewMode {
                isFocusQueueCompleted = false
            }
        }
    }
    @Published var reviewFilter: ReviewFilterMode = .all {
        didSet {
            if oldValue != reviewFilter {
                isFocusQueueCompleted = false
                if isFocusProofreadActive {
                    syncSelectionAfterFocusFilterChange()
                }
            }
        }
    }
    @Published var isFocusQueueCompleted: Bool = false
    @Published var pendingAmbiguousCompanion: AmbiguousProofreadCompanion?
    @Published var referenceTranslationURL: URL?
    @Published var projectDiff: ProjectDiffSnapshot?
    @Published var completedReviewLabelIDs: Set<UInt64> = []

    @Published var editorSelectionRequest: EditorSelectionRequest?

    @Published var focusEditorTrigger: Int = 0
    @Published var editorForceSyncTrigger: Int = 0
    @Published var sessionGeneration: Int = 0
    @Published private(set) var totalCharCount: Int = 0

    @Published var currentFileURL: URL? {
        didSet {
            if exportPreviewState.currentFileURL != currentFileURL {
                exportPreviewState.currentFileURL = currentFileURL
            }
        }
    }
    @Published var imagesDirectoryURL: URL? {
        didSet {
            if oldValue != imagesDirectoryURL {
                if exportPreviewState.imagesDirectoryURL != imagesDirectoryURL {
                    exportPreviewState.imagesDirectoryURL = imagesDirectoryURL
                }
                imageLoader.invalidateAll()
                refreshCachedCurrentImageURL()
                refreshMissingPageCountOnDisk(force: true)
            }
        }
    }
    @Published var missingPageCountOnDisk: Int = 0

    /// Isolated high-frequency HUD state (hover coords, elapsed timer & status message)
    /// so updates only redraw `StatsBarView` instead of invalidating the canvas.
    let hudState = WorkspaceHUDState()
    /// Isolated update-check state so checking for updates never invalidates workspace views.
    let updateState = UpdateCheckState()
    /// Isolated file/directory context for Export Settings template preview.
    let exportPreviewState = ExportPreviewContextState()
    /// Isolated high-frequency canvas viewport state (zoom, viewport size, auto-center).
    let viewportState = CanvasViewportState()
    /// Isolated hover preview state for canvas label floating popovers.
    let canvasHoverState = CanvasHoverState()
    /// Isolated Search & Replace state so typing queries never redraws the canvas or label list.
    let searchState = SearchReplaceState()
    /// Isolated sheet/alert router so presenting modals never invalidates the main workspace views.
    let sheetRouter = WorkspaceSheetRouter()
    /// Async image decoder and bounded `NSCache` for page images.
    let imageLoader = PageImageLoader()

    // MARK: - Sub-State Forwarding Accessors (do not fire `WorkspaceViewModel.objectWillChange`)

    var statusMessage: String {
        get { hudState.statusMessage }
        set { hudState.statusMessage = newValue }
    }
    var isCheckingUpdates: Bool {
        get { updateState.isCheckingUpdates }
        set { updateState.isCheckingUpdates = newValue }
    }
    var canvasScale: Double {
        get { viewportState.scale }
        set { viewportState.scale = newValue }
    }
    var canvasViewportSize: CGSize {
        get { viewportState.viewportSize }
        set { viewportState.viewportSize = newValue }
    }
    var canvasCenterRequest: CanvasCenterRequest? {
        get { viewportState.centerRequest }
        set { viewportState.centerRequest = newValue }
    }

    var formatCheckerIssues: [FormatIssue] {
        get { sheetRouter.formatCheckerIssues }
        set { sheetRouter.formatCheckerIssues = newValue }
    }
    var isShowingFormatChecker: Bool {
        get { sheetRouter.isShowingFormatChecker }
        set { sheetRouter.isShowingFormatChecker = newValue }
    }
    var projectPicturesSheetMode: ProjectPicturesSheetMode? {
        get { sheetRouter.projectPicturesSheetMode }
        set { sheetRouter.projectPicturesSheetMode = newValue }
    }
    var activeImageConflict: PendingImageConflict? {
        get { sheetRouter.activeImageConflict }
        set { sheetRouter.activeImageConflict = newValue }
    }
    var isShowingPictureRemapSheet: Bool {
        get { sheetRouter.isShowingPictureRemapSheet }
        set { sheetRouter.isShowingPictureRemapSheet = newValue }
    }
    var isShowingEnterProofreadSheet: Bool {
        get { sheetRouter.isShowingEnterProofreadSheet }
        set { sheetRouter.isShowingEnterProofreadSheet = newValue }
    }
    var activeReconcileReport: ReconcileReport? {
        get { sheetRouter.activeReconcileReport }
        set { sheetRouter.activeReconcileReport = newValue }
    }
    var isShowingMultiMergeSheet: Bool {
        get { sheetRouter.isShowingMultiMergeSheet }
        set { sheetRouter.isShowingMultiMergeSheet = newValue }
    }
    var multiMergeInitialDirectory: URL? {
        get { sheetRouter.multiMergeInitialDirectory }
        set { sheetRouter.multiMergeInitialDirectory = newValue }
    }
    var multiMergeInitialFiles: [URL] {
        get { sheetRouter.multiMergeInitialFiles }
        set { sheetRouter.multiMergeInitialFiles = newValue }
    }
    var lastErrorMessage: String? {
        get { sheetRouter.lastErrorMessage }
        set { sheetRouter.lastErrorMessage = newValue }
    }

    var isShowingSearchReplace: Bool {
        get { searchState.isShowing }
        set { searchState.isShowing = newValue }
    }
    var searchQuery: String {
        get { searchState.searchQuery }
        set { searchState.searchQuery = newValue }
    }
    var replaceQuery: String {
        get { searchState.replaceQuery }
        set { searchState.replaceQuery = newValue }
    }
    var searchIgnoreCase: Bool {
        get { searchState.ignoreCase }
        set { searchState.ignoreCase = newValue }
    }
    var searchWrapAround: Bool {
        get { searchState.wrapAround }
        set { searchState.wrapAround = newValue }
    }
    var searchUseRegex: Bool {
        get { searchState.useRegex }
        set { searchState.useRegex = newValue }
    }
    var searchFocusTrigger: Int {
        get { searchState.focusTrigger }
        set { searchState.focusTrigger = newValue }
    }
    var searchMatches: [SearchMatch] {
        get { searchState.matches }
        set { searchState.matches = newValue }
    }
    var currentSearchMatchIndex: Int? {
        get { searchState.currentMatchIndex }
        set { searchState.currentMatchIndex = newValue }
    }
    var searchRegexError: String? {
        get { searchState.regexError }
        set { searchState.regexError = newValue }
    }

    // MARK: - Internal Extension State (for WorkspaceViewModel+*.swift domain extensions only; Views must not mutate directly)

    var session: DocumentSession
    private var listenerToken: UInt64?
    private var timerCancellable: AnyCancellable?
    private var backupTimerCancellable: AnyCancellable?
    private var settingsCancellable: AnyCancellable?
    private var didRunStartupTasks: Bool = false
    var pendingSaveAfterFormatCheck: (() -> Void)?
    var formatCheckerPageIndexFilter: Int?
    var pendingFitWindowAfterImageLoad: Bool = false
    var pendingAutoCenterAfterImageLoad: Bool = false
    var lastTranslationEditTarget: (pageIndex: Int, labelIndex: Int)?
    var lastTranslationEditTime: Date?
    let translationCoalesceWindow: TimeInterval = 1.2
    var selectionRequestCounter: Int = 0
    var canvasCenterCounter: Int = 0
    var diffCacheCandidateSnapshot: ProjectSnapshot?
    var diffCacheByPageName: [String: PageDiffSnapshot] = [:]
    var diffCacheRevision: UInt64 = 0
    private var cachedSessionKind: SessionKind = .translation
    private var cachedCategoryColorMap: [UInt32: Color] = [:]
    private var cachedCategoryNameMap: [UInt32: String] = [:]
    private var cachedCategoriesKey: [CategorySnapshot] = []
    struct ProofreadTableCacheKey: Equatable {
        let sessionGeneration: Int
        let snapshotRevision: UInt64
        let pageIndex: UInt32
        let pageName: String
        let diffRevision: UInt64
        let filter: ReviewFilterMode
        let markedIDs: Set<UInt64>
    }
    var cachedProofreadTableKey: ProofreadTableCacheKey?
    var cachedProofreadTableRows: [ProofreadTableRow] = []
    struct FocusNavQueueCacheKey: Equatable {
        let sessionGeneration: Int
        let snapshotRevision: UInt64
        let diffCacheRevision: UInt64
        let reviewFilter: ReviewFilterMode
        let isProofreadSession: Bool
    }
    var cachedFocusNavQueueKey: FocusNavQueueCacheKey?
    var cachedFocusNavQueue: [LabelNavigationQueue.Position] = []
    var cachedReviewStatsGeneration: Int = -1
    var cachedReviewStatsRevision: UInt64 = 0
    var cachedReviewStatsPages: [PageSnapshot] = []
    var cachedReviewPageStats: [(completed: Int, total: Int)] = []
    var cachedReviewTotalStats: (completed: Int, total: Int) = (0, 0)
    var remainingImageConflicts: [PendingImageConflict] = []
    var lastCheckedPageNamesForMissingCount: [String] = []
    var lastCheckedImagesDirForMissingCount: URL?
    var recoveredSuggestedBaseName: String?
    var focusPreFilterAnchor: LabelNavigationQueue.Position?
    var onAnchorPickingEnded: (@MainActor () -> Void)?
    var onResetOptionPreview: (@MainActor () -> Void)?

    init(
        settingsStore: AppSettingsStore? = nil,
        dialogs: (any WorkspaceDialogPresenting)? = nil
    ) {
        let store = settingsStore ?? AppSettingsStore()
        self.settingsStore = store
        self.dialogs = dialogs ?? WorkspaceDialogService()
        self.viewMode = store.labelModeDefaultViewMode

        let initialSession = Self.createBlankSession(using: store)
        self.session = initialSession
        self.cachedSessionKind = initialSession.sessionKind()
        let initialSnapshot = initialSession.snapshot()
        self.snapshot = initialSnapshot
        self.totalCharCount = Self.computeTotalCharCount(initialSnapshot)
        refreshCategoryLookupCaches(for: initialSnapshot.categories)

        // Forward only settings properties read indirectly through `viewModel.settingsStore`
        // so editing ligature rules, quick inputs, presets, or recent progress never redraws the workspace.
        self.settingsCancellable = Publishers.MergeMany(
            store.$appLanguage.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$uiTheme.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$showStatsBar.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$shortcuts.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$defaultSaveFormat.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$preferredProofreadPresentation.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$focusAutoConfirmOnNext.dropFirst().map { _ in () }.eraseToAnyPublisher()
        ).sink { [weak self] _ in
            self?.objectWillChange.send()
        }

        attachListener(to: initialSession)
        statusMessage = "引擎 v\(engineVersion()) 已就绪（按 ⌘N 新建翻译，或直接拖入文件/文件夹）"
        startEditTimer()
        startAutoBackupTimer()
    }

    deinit {
        if let token = listenerToken {
            session.removeListener(token: token)
        }
        timerCancellable?.cancel()
        backupTimerCancellable?.cancel()
        settingsCancellable?.cancel()
    }

    /// Runs opt-in startup behaviors (auto-open last file & auto-check updates) once after UI launch.
    func performStartupTasksIfNeeded() {
        guard !didRunStartupTasks else { return }
        didRunStartupTasks = true

        if settingsStore.autoOpenLastFile,
           let lastEntry = settingsStore.recentFiles.first,
           FileManager.default.fileExists(atPath: lastEntry.path) {
            openFile(url: lastEntry.url, skipUnsavedCheck: true, promptForBackup: true)
        }

        if settingsStore.autoCheckUpdate,
           UpdateCheckerService.shouldRunAutoCheck(
               lastSuppressedTimestamp: settingsStore.lastUpdateNoticeTimestamp
           ) {
            Task { [weak self] in
                await self?.checkForUpdates(userInitiated: false)
            }
        }
    }

    func persistCurrentFileProgress() {
        guard let url = currentFileURL, let pageIndex = selectedPageIndex else { return }
        settingsStore.updateRecentProgress(url: url, pageIndex: pageIndex, labelIndex: selectedLabelIndex)
    }

    static func createBlankSession(using store: AppSettingsStore) -> DocumentSession {
        let presets = store.engineCreationPresets
        let format = store.defaultSaveFormat.engineFormat
        if let configured = try? DocumentSession.withPresets(presets: presets, defaultFormat: format) {
            return configured
        }
        return DocumentSession()
    }

    // MARK: - Derived Properties

    var currentPage: PageSnapshot? {
        guard let idx = selectedPageIndex, idx >= 0, idx < snapshot.pages.count else {
            return nil
        }
        return snapshot.pages[idx]
    }

    var currentLabel: LabelSnapshot? {
        guard let page = currentPage,
              let idx = selectedLabelIndex,
              idx >= 0,
              idx < page.labels.count else {
            return nil
        }
        return page.labels[idx]
    }

    var windowTitle: String {
        if let fileURL = currentFileURL {
            return fileURL.lastPathComponent
        }
        if snapshot.pages.isEmpty {
            return "LabelPlus"
        }
        let defaultExt = settingsStore.defaultSaveFormat == .lpText ? "txt" : "json"
        return "未命名翻译.\(defaultExt)"
    }

    var capabilities: WorkspaceCapabilities {
        WorkspaceCapabilities.resolve(for: self)
    }

    private static func computeTotalCharCount(_ snapshot: ProjectSnapshot) -> Int {
        snapshot.pages.reduce(0) { acc, page in
            acc + page.labels.reduce(0) { labelAcc, label in
                label.isDeleted ? labelAcc : labelAcc + label.effectiveText.filter { !$0.isWhitespace }.count
            }
        }
    }

    var localizedUndoDescription: String? {
        snapshot.undoDescription.map {
            L10n.localizeCommandDescription($0, language: settingsStore.appLanguage)
        }
    }

    var localizedRedoDescription: String? {
        snapshot.redoDescription.map {
            L10n.localizeCommandDescription($0, language: settingsStore.appLanguage)
        }
    }

    /// Cached category color lookup map shared with canvas and panel views without per-frame allocations.
    var categoryColorMap: [UInt32: Color] {
        cachedCategoryColorMap
    }

    func color(forCategoryIndex index: UInt32) -> Color {
        cachedCategoryColorMap[index] ?? .red
    }

    func categoryName(forIndex index: UInt32) -> String {
        cachedCategoryNameMap[index] ?? "分组 \(index + 1)"
    }

    private func refreshCategoryLookupCaches(for categories: [CategorySnapshot]) {
        guard categories != cachedCategoriesKey else { return }
        cachedCategoriesKey = categories
        cachedCategoryColorMap = Dictionary(
            categories.map { ($0.index, Color(hex: $0.colorHex)) },
            uniquingKeysWith: { _, last in last }
        )
        cachedCategoryNameMap = Dictionary(
            categories.map { ($0.index, $0.name) },
            uniquingKeysWith: { _, last in last }
        )
    }


    var isProofreadSession: Bool {
        cachedSessionKind == .proofread
    }

    /// Active presentation mode for the workspace:
    /// - Always `.classic` when `reviewMode == .translation` (preserving `preferredProofreadPresentation`).
    /// - Restores `settingsStore.preferredProofreadPresentation` whenever in a proofread session.
    var activeProofreadPresentation: ProofreadPresentation {
        reviewMode.isInProofreadSession ? settingsStore.preferredProofreadPresentation : .classic
    }

    var isFocusProofreadActive: Bool {
        activeProofreadPresentation == .focus
    }

    var activeCanvasAnchor: CanvasViewportAnchor {
        if isFocusProofreadActive {
            return (viewportState.focusEffectiveAnchor ?? settingsStore.focusCanvasAnchor).clamped
        }
        return settingsStore.classicCanvasAnchor.clamped
    }

    var isPickingAnchor: Bool {
        viewportState.isPickingAnchor
    }

    var isRawImagePreviewActive: Bool {
        isFocusProofreadActive && viewportState.isRawImagePreviewActive
    }

    func resetOptionPreview() {
        onResetOptionPreview?()
        viewportState.setRawImagePreviewActive(false)
    }

    /// Resolves active CJK IME marked-text composition before programmatic Undo/Redo/Revert or `⌘↩`:
    /// - `commitFirst == true` (`⌘↩`): commits any in-progress IME buffer to the selected label so
    ///   typed CJK text isn't dropped or carried into the next label.
    /// - `commitFirst == false` (Undo/Redo/Revert): discards the stale IME composition buffer and
    ///   bumps `editorForceSyncTrigger` so `MacTextEditor` overwrites its text view with the model.
    func resolveActiveEditorMarkedText(commitFirst: Bool) {
        if let app = NSApp,
           let textView = app.keyWindow?.firstResponder as? NSTextView,
           textView.hasMarkedText() {
            if commitFirst {
                textView.unmarkText()
                let committed = textView.string
                if currentLabel?.isDeleted == false, currentLabel?.effectiveText != committed {
                    updateSelectedTranslation(committed)
                }
            } else {
                textView.inputContext?.discardMarkedText()
                textView.unmarkText()
            }
        }
        if !commitFirst {
            editorForceSyncTrigger &+= 1
        }
    }


    // MARK: - Internal

    private func startEditTimer() {
        timerCancellable = Timer.publish(every: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self, !self.snapshot.pages.isEmpty else { return }
                self.hudState.elapsedSeconds += 1
            }
    }

    private func startAutoBackupTimer() {
        backupTimerCancellable = Timer.publish(every: 180, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self, self.settingsStore.autoCheckBackup else { return }
                _ = self.performBackupNow()
            }
    }

    func resetTranslationCoalescing() {
        lastTranslationEditTarget = nil
        lastTranslationEditTime = nil
    }

    private(set) var snapshotFetchCount: Int = 0
    private(set) var listenerDuplicateSkipCount: Int = 0

    func fetchAndApplySnapshot(force: Bool = false) {
        snapshotFetchCount += 1
        applySnapshot(session.snapshot(), force: force)
    }

    func applySnapshot(_ newSnapshot: ProjectSnapshot, force: Bool = false) {
        if !force && snapshot.revision == newSnapshot.revision {
            return
        }
        let pagesChanged = force
            || snapshot.pages.count != newSnapshot.pages.count
            || zip(snapshot.pages, newSnapshot.pages).contains { $0.name != $1.name }

        snapshot = newSnapshot
        refreshCategoryLookupCaches(for: newSnapshot.categories)
        totalCharCount = Self.computeTotalCharCount(newSnapshot)
        if isProofreadSession {
            syncCompletedIDsFromV2Snapshot()
        }

        if pagesChanged {
            refreshCachedCurrentImageURL()
            refreshMissingPageCountOnDisk(force: false)
        }
        if reviewMode == .proofreadDual {
            recomputeProjectDiff()
        }
        if isShowingSearchReplace {
            refreshSearchMatches(autoJumpToFirst: false)
        }
    }

    func replaceSession(
        _ newSession: DocumentSession,
        fileURL: URL?,
        resetReviewSession: Bool = true
    ) {
        resetTranslationCoalescing()
        markedLabelIDs.removeAll()
        isFocusQueueCompleted = false
        focusPreFilterAnchor = nil
        viewportState.focusEffectiveAnchor = nil
        editorSelectionRequest = nil
        currentSearchMatchIndex = nil
        recoveredSuggestedBaseName = nil
        if resetReviewSession {
            resetReviewSessionState()
        }
        if let token = listenerToken {
            session.removeListener(token: token)
            listenerToken = nil
        }
        session = newSession
        cachedSessionKind = newSession.sessionKind()
        cachedProofreadTableKey = nil
        cachedProofreadTableRows = []
        cachedFocusNavQueueKey = nil
        cachedFocusNavQueue = []
        cachedReviewStatsGeneration = -1
        cachedReviewStatsRevision = 0
        cachedReviewStatsPages = []
        cachedReviewPageStats = []
        cachedReviewTotalStats = (0, 0)
        sessionGeneration &+= 1
        currentFileURL = fileURL
        fetchAndApplySnapshot(force: true)
        selectedPageIndex = snapshot.pages.isEmpty ? nil : 0
        selectedLabelIndex = snapshot.pages.first.flatMap {
            ProofreadTableBuilder.activeLabelIndices(in: $0).first
        }
        activeCategoryIndex = currentLabel?.categoryIndex ?? 0
        refreshCachedCurrentImageURL()
        refreshMissingPageCountOnDisk(force: true)
        attachListener(to: newSession)
    }

    private func attachListener(to target: DocumentSession) {
        let bridge = EngineEventBridge { [weak self, weak boundSession = target] event in
            let eventRev = event.eventRevision
            Task { @MainActor [weak self, weak boundSession] in
                guard let self,
                      let boundSession,
                      self.session === boundSession else {
                    return
                }
                if eventRev <= self.snapshot.revision {
                    self.listenerDuplicateSkipCount += 1
                    return
                }
                self.fetchAndApplySnapshot()
                self.clampSelection()
            }
        }
        listenerToken = target.addListener(listener: bridge)
    }

    func perform(resetTranslationBurst: Bool = true, _ action: () throws -> Void) {
        if resetTranslationBurst {
            resetTranslationCoalescing()
        }
        do {
            lastErrorMessage = nil
            try action()
            fetchAndApplySnapshot()
            clampSelection()
        } catch {
            reportError(error)
        }
    }

    func clampSelection() {
        if snapshot.pages.isEmpty {
            selectedPageIndex = nil
            selectedLabelIndex = nil
            refreshCachedCurrentImageURL()
            return
        }
        if let p = selectedPageIndex {
            if p >= snapshot.pages.count {
                selectedPageIndex = snapshot.pages.count - 1
            }
        } else {
            selectedPageIndex = 0
        }
        refreshCachedCurrentImageURL()
        if Int(activeCategoryIndex) >= snapshot.categories.count {
            activeCategoryIndex = UInt32(max(0, snapshot.categories.count - 1))
        }
        guard let page = currentPage else {
            selectedLabelIndex = nil
            return
        }
        if page.labels.isEmpty {
            selectedLabelIndex = nil
        } else if let l = selectedLabelIndex, l >= page.labels.count {
            selectedLabelIndex = page.labels.count - 1
        }
    }

    func reportError(_ error: Error) {
        lastErrorMessage = error.localizedDescription
        statusMessage = "错误：\(error.localizedDescription)"
    }

    func formatName(_ format: DocumentFormat) -> String {
        switch format {
        case .lpText: return "LP 文本"
        case .meoJson: return "MEO JSON"
        }
    }
}

