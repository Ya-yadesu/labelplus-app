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

@MainActor
final class WorkspaceViewModel: ObservableObject {
    let settingsStore: AppSettingsStore

    @Published private(set) var snapshot: ProjectSnapshot
    @Published var selectedPageIndex: Int? {
        didSet {
            if oldValue != selectedPageIndex {
                refreshCachedCurrentImageURL()
            }
        }
    }
    @Published var selectedLabelIndex: Int?
    /// Active category selected in the top GroupBar (used when placing new labels).
    @Published var activeCategoryIndex: UInt32 = 0

    @Published var workMode: WorkMode = .label
    @Published var viewMode: ViewMode
    @Published var canvasScale: Double = 0.8
    @Published var canvasViewportSize: CGSize = .zero
    @Published var canvasCenterRequest: CanvasCenterRequest?
    @Published private(set) var cachedCurrentImageURL: URL?
    @Published var isEditorExpanded: Bool = true
    @Published private(set) var markedLabelIDs: Set<UInt64> = []
    @Published var formatCheckerIssues: [FormatIssue] = []
    @Published var isShowingFormatChecker: Bool = false
    @Published var projectPicturesSheetMode: ProjectPicturesSheetMode?
    @Published var activeImageConflict: PendingImageConflict?
    @Published var isShowingPictureRemapSheet: Bool = false
    @Published private(set) var isConvertingScript: Bool = false
    @Published private(set) var isCheckingUpdates: Bool = false

    // Dual-File Review & Proofread Mode (3-state: translation / proofreadDual / proofreadSingleHidden)
    @Published private(set) var reviewMode: ReviewSessionMode = .translation
    @Published var reviewFilter: ReviewFilterMode = .all
    @Published var isShowingEnterProofreadSheet: Bool = false
    @Published private(set) var referenceTranslationSnapshot: ProjectSnapshot?
    @Published private(set) var referenceTranslationURL: URL?
    @Published private(set) var projectDiff: ProjectDiffSnapshot?
    @Published private(set) var completedReviewLabelIDs: Set<UInt64> = []
    @Published var selectedDeletedReferenceEntry: LabelDiffEntry?

    // Full-project Search & Replace (`⌘F`)
    @Published var isShowingSearchReplace: Bool = false
    @Published var searchQuery: String = ""
    @Published var replaceQuery: String = ""
    @Published var searchIgnoreCase: Bool = true
    @Published var searchWrapAround: Bool = true
    @Published var searchUseRegex: Bool = false
    @Published var searchFocusTrigger: Int = 0
    @Published private(set) var searchMatches: [SearchMatch] = []
    @Published var currentSearchMatchIndex: Int?
    @Published private(set) var searchRegexError: String?
    @Published var editorSelectionRequest: EditorSelectionRequest?

    @Published var focusEditorTrigger: Int = 0
    @Published private(set) var sessionGeneration: Int = 0
    @Published private(set) var totalCharCount: Int = 0

    @Published var currentFileURL: URL?
    @Published var imagesDirectoryURL: URL? {
        didSet {
            if oldValue != imagesDirectoryURL {
                imageLoader.invalidateAll()
                refreshCachedCurrentImageURL()
                refreshMissingPageCountOnDisk(force: true)
            }
        }
    }
    @Published private(set) var missingPageCountOnDisk: Int = 0
    @Published var lastErrorMessage: String?
    @Published var statusMessage: String = "就绪"

    /// Isolated high-frequency HUD state (hover coords & elapsed timer) so updates
    /// only redraw `StatsBarView` instead of invalidating the canvas.
    let hudState = WorkspaceHUDState()
    /// Async image decoder and bounded `NSCache` for page images.
    let imageLoader = PageImageLoader()

    private var session: DocumentSession
    private var listenerToken: UInt64?
    private var timerCancellable: AnyCancellable?
    private var backupTimerCancellable: AnyCancellable?
    private var settingsCancellable: AnyCancellable?
    private var didRunStartupTasks: Bool = false
    private var pendingSaveAfterFormatCheck: (() -> Void)?
    private var formatCheckerPageIndexFilter: Int?
    private var pendingFitWindowAfterImageLoad: Bool = false
    private var pendingAutoCenterAfterImageLoad: Bool = false
    private var lastTranslationEditTarget: (pageIndex: Int, labelIndex: Int)?
    private var lastTranslationEditTime: Date?
    private let translationCoalesceWindow: TimeInterval = 1.2
    private var selectionRequestCounter: Int = 0
    private var canvasCenterCounter: Int = 0
    private var diffCacheCandidateSnapshot: ProjectSnapshot?
    private var diffCacheByPageName: [String: PageDiffSnapshot] = [:]
    private var remainingImageConflicts: [PendingImageConflict] = []
    private var lastCheckedPageNamesForMissingCount: [String] = []
    private var lastCheckedImagesDirForMissingCount: URL?
    private var recoveredSuggestedBaseName: String?

    init(settingsStore: AppSettingsStore? = nil) {
        let store = settingsStore ?? AppSettingsStore()
        self.settingsStore = store
        self.viewMode = store.labelModeDefaultViewMode

        let initialSession = Self.createBlankSession(using: store)
        self.session = initialSession
        let initialSnapshot = initialSession.snapshot()
        self.snapshot = initialSnapshot
        self.totalCharCount = Self.computeTotalCharCount(initialSnapshot)

        // Forward only settings properties read indirectly through `viewModel.settingsStore`
        // so editing ligature rules, quick inputs, presets, or recent progress never redraws the workspace.
        self.settingsCancellable = Publishers.MergeMany(
            store.$appLanguage.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$uiTheme.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$showStatsBar.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$shortcuts.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$defaultSaveFormat.dropFirst().map { _ in () }.eraseToAnyPublisher()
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

    private static func createBlankSession(using store: AppSettingsStore) -> DocumentSession {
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
        let defaultExt = settingsStore.defaultSaveFormat == .lpText ? "txt" : "json"
        let name = currentFileURL?.lastPathComponent ?? "未命名翻译.\(defaultExt)"
        let prefix: String
        switch reviewMode {
        case .translation:
            prefix = ""
        case .proofreadDual:
            prefix = "[校对模式] "
        case .proofreadSingleHidden:
            prefix = "[校对中·单栏] "
        }
        return snapshot.isDirty ? "\(prefix)\(name) * - LabelPlus" : "\(prefix)\(name) - LabelPlus"
    }

    var currentPageDiff: PageDiffSnapshot? {
        guard reviewMode == .proofreadDual,
              let pageName = currentPage?.name else {
            return nil
        }
        return projectDiff?.pages.first(where: { $0.pageName == pageName })
    }

    func diffEntry(forCandidateLabelIndex index: Int) -> LabelDiffEntry? {
        currentPageDiff?.entries.first(where: { $0.candidateIndex == UInt32(index) })
    }

    var currentSelectedDiffEntry: LabelDiffEntry? {
        if let deleted = selectedDeletedReferenceEntry {
            return deleted
        }
        guard let idx = selectedLabelIndex else { return nil }
        if isProofreadSession, let label = currentLabel, label.isDeleted {
            return currentPageDiff?.entries.first(where: { $0.candidateRuntimeId == label.runtimeId })
        }
        return diffEntry(forCandidateLabelIndex: idx)
    }

    func displayNumber(forRawLabelIndex rawIndex: Int, in page: PageSnapshot? = nil) -> Int? {
        guard let targetPage = page ?? currentPage else { return nil }
        return ProofreadTableBuilder.displayNumber(forRawLabelIndex: rawIndex, in: targetPage)
    }

    func adjacentActiveLabelIndex(from rawIndex: Int, delta: Int) -> Int? {
        guard let page = currentPage else { return nil }
        return ProofreadTableBuilder.adjacentActiveLabelIndex(from: rawIndex, delta: delta, in: page)
    }

    /// Unified rows for the two-column proofread correspondence table ("翻译 | 校对"),
    /// transparently supporting both v2 proofread projects and legacy dual-file sessions.
    func proofreadTableRows(for page: PageSnapshot) -> [ProofreadTableRow] {
        let pageDiff = projectDiff?.pages.first(where: { $0.pageName == page.name })
        if isProofreadSession {
            return ProofreadTableBuilder.buildRowsForV2(
                page: page,
                categories: snapshot.categories,
                pageDiff: pageDiff,
                markedLabelIDs: markedLabelIDs,
                filter: reviewFilter
            )
        }
        return ProofreadTableBuilder.buildRowsForLegacy(
            page: page,
            categories: snapshot.categories,
            pageDiff: pageDiff,
            completedIDs: completedReviewLabelIDs,
            markedLabelIDs: markedLabelIDs,
            filter: reviewFilter
        )
    }

    func selectProofreadRow(_ row: ProofreadTableRow, focusEditor: Bool = false) {
        if let rawIdx = row.proofreadRawIndex {
            selectLabel(rawIdx, focusEditor: focusEditor)
            return
        }
        switch row.restoreAction {
        case .v2SoftDeleted(let rawIdx):
            selectedDeletedReferenceEntry = nil
            selectedLabelIndex = rawIdx
            isEditorExpanded = true
            requestAutoCenterOnCurrentLabel(animated: true)
        case .legacyDeletedReference(let entry):
            selectDeletedReferenceEntry(entry)
        case nil:
            if let entry = row.diffEntry, entry.status == .deleted {
                selectDeletedReferenceEntry(entry)
            }
        }
    }

    func restoreProofreadRow(_ row: ProofreadTableRow) {
        switch row.restoreAction {
        case .v2SoftDeleted(let rawIdx):
            restoreLabel(at: rawIdx)
        case .legacyDeletedReference(let entry):
            restoreDeletedReferenceLabel(entry)
        case nil:
            if let entry = row.diffEntry, entry.status == .deleted {
                restoreDeletedReferenceLabel(entry)
            }
        }
    }

    func isProofreadRowSelected(_ row: ProofreadTableRow) -> Bool {
        if let rawIdx = row.proofreadRawIndex {
            return selectedLabelIndex == rawIdx && selectedDeletedReferenceEntry == nil
        }
        switch row.restoreAction {
        case .v2SoftDeleted(let rawIdx):
            if selectedLabelIndex == rawIdx && selectedDeletedReferenceEntry == nil {
                return true
            }
            if let del = selectedDeletedReferenceEntry,
               let entry = row.diffEntry,
               del.candidateRuntimeId != nil && del.candidateRuntimeId == entry.candidateRuntimeId {
                return true
            }
            return false
        case .legacyDeletedReference(let entry):
            return selectedDeletedReferenceEntry?.referenceIndex == entry.referenceIndex
        case nil:
            return false
        }
    }

    func isLabelReviewCompleted(runtimeID: UInt64) -> Bool {
        if isProofreadSession {
            return completedReviewLabelIDs.contains(runtimeID)
        }
        return reviewMode.isInProofreadSession && completedReviewLabelIDs.contains(runtimeID)
    }

    var reviewCompletionStats: (completed: Int, total: Int) {
        var total = 0
        var completed = 0
        for page in snapshot.pages {
            for label in page.labels where !label.isDeleted {
                total += 1
                let isDone = isProofreadSession
                    ? label.proofreadConfirmed
                    : completedReviewLabelIDs.contains(label.runtimeId)
                if isDone {
                    completed += 1
                }
            }
        }
        return (completed, total)
    }

    var currentPageReviewStats: (completed: Int, total: Int) {
        guard let page = currentPage else { return (0, 0) }
        var total = 0
        var completed = 0
        for label in page.labels where !label.isDeleted {
            total += 1
            let isDone = isProofreadSession
                ? label.proofreadConfirmed
                : completedReviewLabelIDs.contains(label.runtimeId)
            if isDone {
                completed += 1
            }
        }
        return (completed, total)
    }

    private func syncCompletedIDsFromV2Snapshot() {
        guard isProofreadSession else { return }
        var ids: Set<UInt64> = []
        for page in snapshot.pages {
            for label in page.labels where !label.isDeleted && label.proofreadConfirmed {
                ids.insert(label.runtimeId)
            }
        }
        completedReviewLabelIDs = ids
    }

    private func activateV2ProofreadReviewMode() {
        guard isProofreadSession else { return }
        reviewMode = .proofreadDual
        reviewFilter = .all
        selectedDeletedReferenceEntry = nil
        syncCompletedIDsFromV2Snapshot()
        recomputeProjectDiff(forceFull: true)
    }

    /// Reference pages that were completely deleted from the editable proofread document.
    var missingReferencePages: [PageDiffSnapshot] {
        guard reviewMode == .proofreadDual, let diff = projectDiff else { return [] }
        let currentNames = Set(snapshot.pages.map(\.name))
        return diff.pages.filter { !currentNames.contains($0.pageName) }
    }

    var pendingImageConflictCount: Int {
        (activeImageConflict != nil ? 1 : 0) + remainingImageConflicts.count
    }

    func refreshMissingPageCountOnDisk(force: Bool = false) {
        let pageNames = snapshot.pages.map(\.name)
        if !force,
           lastCheckedImagesDirForMissingCount == imagesDirectoryURL,
           lastCheckedPageNamesForMissingCount == pageNames {
            return
        }
        lastCheckedImagesDirForMissingCount = imagesDirectoryURL
        lastCheckedPageNamesForMissingCount = pageNames

        guard let dir = imagesDirectoryURL else {
            if missingPageCountOnDisk != 0 {
                missingPageCountOnDisk = 0
            }
            return
        }
        let count = pageNames.reduce(0) { acc, name in
            acc + (Self.safeImageURL(in: dir, pageName: name) == nil ? 1 : 0)
        }
        if missingPageCountOnDisk != count {
            missingPageCountOnDisk = count
        }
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

    func color(forCategoryIndex index: UInt32) -> Color {
        guard let category = snapshot.categories.first(where: { $0.index == index }) else {
            return .red
        }
        return Color(hex: category.colorHex)
    }

    func categoryName(forIndex index: UInt32) -> String {
        snapshot.categories.first(where: { $0.index == index })?.name ?? "分组 \(index + 1)"
    }

    func imageURL(forPageName name: String) -> URL? {
        guard let dir = imagesDirectoryURL else { return nil }
        return Self.safeImageURL(in: dir, pageName: name)
    }

    /// Resolves a page image path strictly within `directory`, normalizing Windows subdirectory
    /// backslashes (`ch01\001.jpg` -> `ch01/001.jpg`) while preventing `..`, drive prefixes, and symlink traversal.
    nonisolated static func safeImageURL(in directory: URL, pageName name: String) -> URL? {
        let normalized = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        guard !normalized.isEmpty,
              !normalized.hasPrefix("/") else {
            return nil
        }
        // Reject Windows drive-letter absolute paths (e.g. `C:/foo.jpg`)
        if normalized.count >= 2 {
            let secondIdx = normalized.index(normalized.startIndex, offsetBy: 1)
            if normalized[normalized.startIndex].isASCII && normalized[normalized.startIndex].isLetter && normalized[secondIdx] == ":" {
                return nil
            }
        }

        let baseDir = directory.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = baseDir.appendingPathComponent(normalized).standardizedFileURL
        let resolvedCandidate = candidate.resolvingSymlinksInPath()

        let basePath = baseDir.path.hasSuffix("/") ? baseDir.path : baseDir.path + "/"
        guard resolvedCandidate.path.hasPrefix(basePath) else {
            return nil
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolvedCandidate.path, isDirectory: &isDir),
              !isDir.boolValue else {
            return nil
        }
        return resolvedCandidate
    }

    // MARK: - Mode, Scale & Navigation

    func toggleWorkMode() {
        workMode = workMode.toggled
        viewMode = (workMode == .input)
            ? settingsStore.inputModeDefaultViewMode
            : settingsStore.labelModeDefaultViewMode
        let lang = settingsStore.appLanguage
        statusMessage = "\(workMode.localizedName(for: lang)) · \(viewMode.localizedName(for: lang))"
    }

    func toggleViewMode() {
        viewMode = viewMode.toggled
    }

    func selectCategoryByNumber(_ oneBasedNumber: Int) -> Bool {
        let targetIndex = oneBasedNumber - 1
        guard targetIndex >= 0, targetIndex < snapshot.categories.count else {
            return false
        }
        activeCategoryIndex = UInt32(targetIndex)
        if viewMode == .group, let selectedLabelIndex {
            // Keep selected label or let group bar reflect active group cleanly
            _ = selectedLabelIndex
        }
        statusMessage = "当前分组：[\(oneBasedNumber)] \(snapshot.categories[targetIndex].name)"
        return true
    }

    func selectPage(_ index: Int) {
        selectPage(index, preferredLabelIndex: nil)
    }

    private func selectPage(_ index: Int, preferredLabelIndex: Int?) {
        guard index >= 0, index < snapshot.pages.count else { return }
        let changedPage = (selectedPageIndex != index)
        resetTranslationCoalescing()
        selectedDeletedReferenceEntry = nil
        selectedPageIndex = index
        let pageLabels = snapshot.pages[index].labels
        if let preferred = preferredLabelIndex, preferred >= 0, preferred < pageLabels.count {
            selectedLabelIndex = preferred
        } else {
            selectedLabelIndex = pageLabels.isEmpty ? nil : 0
        }
        if let label = currentLabel {
            activeCategoryIndex = label.categoryIndex
        }
        refreshCachedCurrentImageURL()
        if changedPage {
            applyPageSwitchScaleStrategy()
        }
        requestAutoCenterOnCurrentLabel(animated: !changedPage)
        persistCurrentFileProgress()
    }

    func selectPreviousPage() {
        guard !snapshot.pages.isEmpty else { return }
        let current = selectedPageIndex ?? 0
        let target = (current - 1 + snapshot.pages.count) % snapshot.pages.count
        selectPage(target)
    }

    func selectNextPage() {
        guard !snapshot.pages.isEmpty else { return }
        let current = selectedPageIndex ?? 0
        let target = (current + 1) % snapshot.pages.count
        selectPage(target)
    }

    var isCurrentPageImageReady: Bool {
        guard let url = cachedCurrentImageURL else { return true }
        return imageLoader.currentURL == url && !imageLoader.isLoading
    }

    private func applyPageSwitchScaleStrategy() {
        switch settingsStore.newPictureScaleStrategy {
        case .keepPrevious:
            pendingFitWindowAfterImageLoad = false
        case .defaultScale:
            pendingFitWindowAfterImageLoad = false
            canvasScale = 0.8
        case .fullSize:
            pendingFitWindowAfterImageLoad = false
            canvasScale = 1.0
        case .fitWindow:
            fitCurrentPageToWindow()
        }
    }

    func fitCurrentPageToWindow() {
        if let url = cachedCurrentImageURL {
            if imageLoader.currentURL == url && !imageLoader.isLoading {
                pendingFitWindowAfterImageLoad = false
                let pixelSize = imageLoader.loadedImage?.pixelSize ?? CGSize(width: 720, height: 1000)
                applyFitWindowScale(for: pixelSize)
            } else {
                // Defer fit calculation until async imageLoader finishes decoding the target page
                pendingFitWindowAfterImageLoad = true
            }
        } else {
            pendingFitWindowAfterImageLoad = false
            applyFitWindowScale(for: CGSize(width: 720, height: 1000))
        }
    }

    func handlePageImageLoadFinished(pixelSize: CGSize?) {
        if pendingFitWindowAfterImageLoad {
            pendingFitWindowAfterImageLoad = false
            applyFitWindowScale(for: pixelSize ?? CGSize(width: 720, height: 1000))
        }
        if pendingAutoCenterAfterImageLoad {
            pendingAutoCenterAfterImageLoad = false
            requestAutoCenterOnCurrentLabel(animated: false)
        }
    }

    func requestAutoCenterOnCurrentLabel(animated: Bool = true) {
        guard settingsStore.autoCenterLabel else { return }
        let targetPoint: (x: Double, y: Double)?
        if let label = currentLabel {
            targetPoint = (label.x, label.y)
        } else if let deleted = selectedDeletedReferenceEntry,
                  let rx = deleted.referenceX,
                  let ry = deleted.referenceY {
            targetPoint = (rx, ry)
        } else {
            targetPoint = nil
        }
        guard let targetPoint else { return }

        if !isCurrentPageImageReady || pendingFitWindowAfterImageLoad {
            pendingAutoCenterAfterImageLoad = true
            return
        }
        pendingAutoCenterAfterImageLoad = false
        canvasCenterCounter &+= 1
        canvasCenterRequest = CanvasCenterRequest(
            x: targetPoint.x,
            y: targetPoint.y,
            animated: animated,
            token: canvasCenterCounter
        )
    }

    func refreshCachedCurrentImageURL() {
        guard let page = currentPage else {
            if cachedCurrentImageURL != nil {
                cachedCurrentImageURL = nil
            }
            return
        }
        let resolved = imageURL(forPageName: page.name)
        if cachedCurrentImageURL != resolved {
            cachedCurrentImageURL = resolved
        }
    }

    func applyFitWindowScale(for pixelSize: CGSize) {
        guard pixelSize.width > 0, pixelSize.height > 0,
              canvasViewportSize.width > 80, canvasViewportSize.height > 80 else {
            return
        }
        let availW = max(canvasViewportSize.width - 48, 80)
        let availH = max(canvasViewportSize.height - 48, 80)
        let ratio = min(availW / pixelSize.width, availH / pixelSize.height)
        canvasScale = min(max(Double(ratio), 0.1), 4.0)
    }

    func selectPreviousLabel(crossPage: Bool = false) {
        guard let page = currentPage else { return }
        resetTranslationCoalescing()
        let activeIndices = ProofreadTableBuilder.activeLabelIndices(in: page)
        if let idx = selectedLabelIndex,
           let prevActive = activeIndices.last(where: { $0 < idx }) {
            selectedDeletedReferenceEntry = nil
            selectedLabelIndex = prevActive
            if let label = currentLabel {
                activeCategoryIndex = label.categoryIndex
            }
            requestAutoCenterOnCurrentLabel(animated: true)
            persistCurrentFileProgress()
            return
        }
        if crossPage {
            guard !snapshot.pages.isEmpty else { return }
            let current = selectedPageIndex ?? 0
            let target = (current - 1 + snapshot.pages.count) % snapshot.pages.count
            let prevActive = ProofreadTableBuilder.activeLabelIndices(in: snapshot.pages[target]).last
            selectPage(target, preferredLabelIndex: prevActive)
        } else if let lastActive = activeIndices.last {
            selectedDeletedReferenceEntry = nil
            selectedLabelIndex = lastActive
            if let label = currentLabel {
                activeCategoryIndex = label.categoryIndex
            }
            requestAutoCenterOnCurrentLabel(animated: true)
            persistCurrentFileProgress()
        }
    }

    func selectNextLabel(crossPage: Bool = false) {
        guard let page = currentPage else { return }
        resetTranslationCoalescing()
        let activeIndices = ProofreadTableBuilder.activeLabelIndices(in: page)
        if let idx = selectedLabelIndex,
           let nextActive = activeIndices.first(where: { $0 > idx }) {
            selectedDeletedReferenceEntry = nil
            selectedLabelIndex = nextActive
            if let label = currentLabel {
                activeCategoryIndex = label.categoryIndex
            }
            requestAutoCenterOnCurrentLabel(animated: true)
            persistCurrentFileProgress()
            return
        }
        if crossPage {
            guard let current = selectedPageIndex, current + 1 < snapshot.pages.count else { return }
            let nextActive = ProofreadTableBuilder.activeLabelIndices(in: snapshot.pages[current + 1]).first
            selectPage(current + 1, preferredLabelIndex: nextActive)
        } else if let firstActive = activeIndices.first {
            selectedDeletedReferenceEntry = nil
            selectedLabelIndex = firstActive
            if let label = currentLabel {
                activeCategoryIndex = label.categoryIndex
            }
            requestAutoCenterOnCurrentLabel(animated: true)
            persistCurrentFileProgress()
        }
    }

    func selectLabel(_ index: Int, focusEditor: Bool = false, centerCanvas: Bool = true) {
        if selectedLabelIndex != index {
            resetTranslationCoalescing()
        }
        selectedDeletedReferenceEntry = nil
        selectedLabelIndex = index
        if let label = currentLabel {
            activeCategoryIndex = label.categoryIndex
        }
        if focusEditor {
            isEditorExpanded = true
            focusEditorTrigger &+= 1
        }
        if centerCanvas {
            requestAutoCenterOnCurrentLabel(animated: true)
        }
        persistCurrentFileProgress()
    }

    // MARK: - Label Marks & Quick Adjustments

    func isLabelMarked(runtimeID: UInt64) -> Bool {
        markedLabelIDs.contains(runtimeID)
    }

    func toggleMark(label: LabelSnapshot, displayNumber: Int) {
        if markedLabelIDs.contains(label.runtimeId) {
            markedLabelIDs.remove(label.runtimeId)
            statusMessage = "已取消标号 #\(displayNumber) 的标记"
        } else {
            markedLabelIDs.insert(label.runtimeId)
            statusMessage = "已标记标号 #\(displayNumber)"
        }
    }

    func toggleMarkOnSelectedLabel() {
        guard let label = currentLabel, let labelIndex = selectedLabelIndex, !label.isDeleted else { return }
        let number = displayNumber(forRawLabelIndex: labelIndex) ?? (labelIndex + 1)
        toggleMark(label: label, displayNumber: number)
    }

    func moveSelectedLabelIndex(delta: Int) {
        guard let currentIdx = selectedLabelIndex else { return }
        moveLabelByActiveStep(from: currentIdx, delta: delta)
    }

    /// Reorders an active label by `delta` (`-1` or `+1`) in sequential active order,
    /// skipping any soft-deleted slots so each step changes the visible display number by ±1.
    func moveLabelByActiveStep(from rawIndex: Int, delta: Int) {
        guard let targetIdx = adjacentActiveLabelIndex(from: rawIndex, delta: delta) else { return }
        reorderLabel(from: rawIndex, to: targetIdx)
    }

    func cycleSelectedLabelCategory(delta: Int) {
        let count = snapshot.categories.count
        guard count > 0 else { return }
        if let label = currentLabel, let labelIdx = selectedLabelIndex {
            let currentCat = Int(label.categoryIndex)
            let nextCat = (currentCat + delta % count + count) % count
            updateLabelCategory(labelIndex: labelIdx, categoryIndex: UInt32(nextCat))
        } else {
            let currentCat = Int(activeCategoryIndex)
            let nextCat = (currentCat + delta % count + count) % count
            activeCategoryIndex = UInt32(nextCat)
        }
    }

    func applyPresetColorsToCurrentSession() {
        session.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
        fetchAndApplySnapshot()
        statusMessage = "已同步预设分组颜色"
    }

    // MARK: - File Operations & Unsaved Guard

    /// Prompts the user to save or discard unsaved changes before a destructive action.
    /// Returns `true` if the caller may proceed, `false` if the user cancelled or save failed.
    func confirmDiscardUnsavedChanges(actionDescription: String) -> Bool {
        persistCurrentFileProgress()
        guard snapshot.isDirty else { return true }

        let defaultExt = settingsStore.defaultSaveFormat == .lpText ? "txt" : "json"
        let fileName = currentFileURL?.lastPathComponent ?? "未命名翻译.\(defaultExt)"
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "当前文档有未保存的修改"
        alert.informativeText = "在\(actionDescription)之前，是否保存对「\(fileName)」的更改？"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "不保存")
        alert.addButton(withTitle: "取消")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return saveDocument(bypassFormatCheck: true) && !snapshot.isDirty
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    func discardChangesAndReset() {
        replaceSession(Self.createBlankSession(using: settingsStore), fileURL: nil)
        hudState.elapsedSeconds = 0
        hudState.lastBackupDate = nil
        statusMessage = "就绪"
    }

    func newDocument() {
        guard confirmDiscardUnsavedChanges(actionDescription: "新建翻译") else { return }
        persistCurrentFileProgress()
        replaceSession(Self.createBlankSession(using: settingsStore), fileURL: nil)
        hudState.elapsedSeconds = 0
        hudState.lastBackupDate = nil
        statusMessage = "已新建空白翻译（预设分组：\(snapshot.categories.map(\.name).joined(separator: " / "))）"
    }

    // MARK: - New Translation, Project Pictures Management & Drag-and-Drop

    /// Step 1 of creating a new translation: native macOS Save Panel with format picker
    /// -> opens Step 2 dual-pane picture shuttle WITHOUT writing an empty file yet.
    /// The translation file is only written to disk when the user selects pictures and confirms Step 2.
    func presentNewTranslationPanel(initialDirectory: URL? = nil) {
        guard confirmDiscardUnsavedChanges(actionDescription: "新建翻译") else { return }

        let panel = NSSavePanel()
        panel.title = "新建翻译文件"
        panel.prompt = "下一步"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        let targetDir = initialDirectory ?? currentFileURL?.deletingLastPathComponent() ?? imagesDirectoryURL
        if let targetDir {
            panel.directoryURL = targetDir
        }

        let initialFormat = settingsStore.defaultSaveFormat
        let defaultExt = initialFormat == .lpText ? "txt" : "json"
        let folderStem = targetDir?.lastPathComponent ?? "未命名翻译"
        panel.nameFieldStringValue = "\(folderStem).\(defaultExt)"
        panel.allowedContentTypes = [initialFormat == .lpText ? .plainText : .json]
        panel.allowsOtherFileTypes = false

        let formatAccessory = NewTranslationFormatAccessory(initialFormat: initialFormat, panel: panel)
        panel.accessoryView = formatAccessory.containerView

        guard panel.runModal() == .OK, let rawURL = panel.url else { return }
        let chosenFormat = formatAccessory.selectedFormat
        let expectedExt = chosenFormat == .lpText ? "txt" : "json"
        let finalURL: URL
        if rawURL.pathExtension.lowercased() == expectedExt {
            finalURL = rawURL
        } else {
            finalURL = rawURL.deletingPathExtension().appendingPathExtension(expectedExt)
        }

        // Guard against overwriting read-only reference translation file
        if reviewMode.isInProofreadSession,
           let refURL = referenceTranslationURL,
           finalURL.standardizedFileURL == refURL.standardizedFileURL {
            lastErrorMessage = "校对模式下禁止覆盖只读的原翻译稿「\(refURL.lastPathComponent)」。"
            return
        }

        // Secondary overwrite confirmation if extension normalization changed rawURL to an existing file
        if finalURL.standardizedFileURL != rawURL.standardizedFileURL,
           FileManager.default.fileExists(atPath: finalURL.path) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "文件「\(finalURL.lastPathComponent)」已存在"
            alert.informativeText = "新建翻译将在选择图片并确认后覆盖该已有文件，是否继续？"
            alert.addButton(withTitle: "继续")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        beginNewTranslationPictureSelection(targetFileURL: finalURL, format: chosenFormat.engineFormat)
    }

    /// Opens Step 2 dual-pane picture shuttle for a pending new translation file without touching disk yet.
    func beginNewTranslationPictureSelection(targetFileURL: URL, format: DocumentFormat) {
        let projectDir = targetFileURL.deletingLastPathComponent()
        let images = ProjectImageScanner.scanImageFilenames(in: projectDir)
        projectPicturesSheetMode = .newProject(
            directory: projectDir,
            targetFileURL: targetFileURL,
            targetFormat: format,
            availableImages: images
        )
        statusMessage = "请为「\(targetFileURL.lastPathComponent)」选择要纳入的图片（确认后正式落盘）"
    }

    /// Finalizes the New Translation flow after the user picks pictures and confirms:
    /// writes the translation file atomically to disk and transitions cleanly into editing.
    @discardableResult
    func finalizeNewTranslationFile(
        at fileURL: URL,
        format: DocumentFormat,
        directoryURL: URL,
        selectedImageNames: [String]
    ) -> Bool {
        guard !selectedImageNames.isEmpty else { return false }
        if reviewMode.isInProofreadSession,
           let refURL = referenceTranslationURL,
           fileURL.standardizedFileURL == refURL.standardizedFileURL {
            lastErrorMessage = "校对模式下禁止覆盖只读的原翻译稿「\(refURL.lastPathComponent)」。"
            return false
        }

        persistCurrentFileProgress()
        do {
            let presets = settingsStore.engineCreationPresets
            let cleanSession = try DocumentSession.withPresetsAndPages(
                presets: presets,
                pageNames: selectedImageNames,
                defaultFormat: format
            )
            try cleanSession.saveToFile(path: fileURL.path, format: format)
            cleanSession.markSaved()

            replaceSession(cleanSession, fileURL: fileURL)
            imagesDirectoryURL = directoryURL
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            settingsStore.recordRecentFile(url: fileURL, pageIndex: 0, labelIndex: -1)
            applyPageSwitchScaleStrategy()
            statusMessage = "已创建「\(fileURL.lastPathComponent)」并导入 \(selectedImageNames.count) 张图片"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    func createNewDocumentFromFolder(directoryURL: URL, selectedImageNames: [String]) {
        guard !selectedImageNames.isEmpty else { return }
        persistCurrentFileProgress()
        do {
            let presets = settingsStore.engineCreationPresets
            let format = settingsStore.defaultSaveFormat.engineFormat
            let newSession = try DocumentSession.withPresetsAndPages(
                presets: presets,
                pageNames: selectedImageNames,
                defaultFormat: format
            )
            replaceSession(newSession, fileURL: nil)
            imagesDirectoryURL = directoryURL
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            applyPageSwitchScaleStrategy()
            statusMessage = "已从「\(directoryURL.lastPathComponent)」导入 \(selectedImageNames.count) 张图片"
        } catch {
            reportError(error)
        }
    }

    func presentEditProjectPicturesPanel() {
        guard !isProofreadSession else { return }
        guard let targetDirectory = imagesDirectoryURL ?? currentFileURL?.deletingLastPathComponent() else {
            lastErrorMessage = "当前尚未打开或新建翻译项目，请先新建或打开一个翻译文件。"
            return
        }
        let images = ProjectImageScanner.scanImageFilenames(in: targetDirectory)
        projectPicturesSheetMode = .editExisting(directory: targetDirectory, availableImages: images)
    }

    func presentPictureRemapSheet() {
        guard !isProofreadSession else { return }
        guard !snapshot.pages.isEmpty else {
            statusMessage = "当前项目暂无页面需要匹配图片"
            return
        }
        guard (imagesDirectoryURL ?? currentFileURL?.deletingLastPathComponent()) != nil else {
            lastErrorMessage = "当前尚未确定项目所在文件夹，请先保存或打开翻译文件。"
            return
        }
        isShowingPictureRemapSheet = true
    }

    func applyProjectPictureSelection(
        directoryURL: URL,
        selectedImageNames: [String]
    ) {
        guard !selectedImageNames.isEmpty else { return }
        imagesDirectoryURL = directoryURL

        let currentNames = snapshot.pages.map(\.name)
        guard currentNames != selectedImageNames else {
            statusMessage = "项目图片列表无变更"
            return
        }

        let selectedSet = Set(selectedImageNames)
        let existingSet = Set(currentNames)
        let removedCount = currentNames.filter { !selectedSet.contains($0) }.count
        let addedCount = selectedImageNames.filter { !existingSet.contains($0) }.count

        perform {
            try session.syncPages(desiredPageNames: selectedImageNames, description: "管理项目图片")
            sessionGeneration &+= 1
            statusMessage = "已更新项目图片（共 \(selectedImageNames.count) 页，新增 \(addedCount) 页，移除 \(removedCount) 页，支持 ⌘Z 单步撤销）"
        }
        applyPageSwitchScaleStrategy()
    }

    func applyPictureRemaps(targetNamesByPageIndex: [Int: String]) {
        let entries: [PageRenameEntry] = targetNamesByPageIndex
            .sorted(by: { $0.key < $1.key })
            .compactMap { idx, rawName in
                let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard idx >= 0,
                      idx < snapshot.pages.count,
                      !trimmed.isEmpty,
                      snapshot.pages[idx].name != trimmed else {
                    return nil
                }
                return PageRenameEntry(pageIndex: UInt32(idx), newName: trimmed)
            }
        guard !entries.isEmpty else {
            statusMessage = "图片文件名未发生变更"
            return
        }

        perform {
            let changed = try session.batchRenamePages(renames: entries, description: "匹配图片文件名")
            statusMessage = "已完成 \(changed) 个页面的图片文件名匹配（支持 ⌘Z 单步撤销）"
        }
        imageLoader.invalidateAll()
        refreshCachedCurrentImageURL()
        refreshMissingPageCountOnDisk(force: true)
        imageLoader.load(url: cachedCurrentImageURL)
    }

    func addExternalPicturesPanel() {
        guard !isProofreadSession else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.title = "添加外部图片到当前项目"
        panel.prompt = "添加图片"
        if let dir = imagesDirectoryURL ?? currentFileURL?.deletingLastPathComponent() {
            panel.directoryURL = dir
        }
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        importExternalImageURLs(panel.urls)
    }

    func importExternalImageURLs(_ urls: [URL]) {
        guard !isProofreadSession else { return }
        let validImages = urls
            .filter { $0.isFileURL && ProjectImageScanner.isSupportedImageFile($0) }
            .sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
        guard !validImages.isEmpty else {
            statusMessage = "未选择受支持的图片文件"
            return
        }

        let targetDir: URL
        if let existingDir = imagesDirectoryURL ?? currentFileURL?.deletingLastPathComponent() {
            imagesDirectoryURL = existingDir
            targetDir = existingDir
        } else {
            let inferredDir = validImages[0].deletingLastPathComponent()
            imagesDirectoryURL = inferredDir
            targetDir = inferredDir
        }

        let resolvedTargetDir = targetDir.standardizedFileURL.resolvingSymlinksInPath()
        let fm = FileManager.default
        var existingPageNames = Set(snapshot.pages.map(\.name))
        var namesToAdd: [String] = []
        var skippedDuplicates: [String] = []
        var conflicts: [PendingImageConflict] = []

        for sourceURL in validImages {
            let fileName = sourceURL.lastPathComponent
            let sourceDir = sourceURL.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
            if sourceDir.path != resolvedTargetDir.path {
                let destURL = resolvedTargetDir.appendingPathComponent(fileName)
                if fm.fileExists(atPath: destURL.path) {
                    conflicts.append(
                        PendingImageConflict(
                            filename: fileName,
                            existingURL: destURL,
                            incomingURL: sourceURL,
                            destinationDirectory: resolvedTargetDir
                        )
                    )
                    continue
                }
                do {
                    try fm.copyItem(at: sourceURL, to: destURL)
                } catch {
                    reportError(error)
                    return
                }
            }

            if existingPageNames.contains(fileName) {
                skippedDuplicates.append(fileName)
            } else {
                existingPageNames.insert(fileName)
                namesToAdd.append(fileName)
            }
        }

        if !namesToAdd.isEmpty {
            perform {
                var lastIdx: UInt32 = 0
                for name in namesToAdd {
                    lastIdx = try session.addPage(name: name)
                }
                selectedPageIndex = Int(lastIdx)
                selectedLabelIndex = nil
            }
            applyPageSwitchScaleStrategy()
        }

        if !conflicts.isEmpty {
            enqueueImageConflicts(conflicts)
            statusMessage = namesToAdd.isEmpty
                ? "发现 \(conflicts.count) 个同名图片冲突，请在弹窗中选择处理方式"
                : "已添加 \(namesToAdd.count) 张图片，另有 \(conflicts.count) 个同名冲突待确认"
        } else if !namesToAdd.isEmpty {
            statusMessage = "已添加 \(namesToAdd.count) 张图片到当前项目"
        } else if !skippedDuplicates.isEmpty {
            statusMessage = "所选 \(skippedDuplicates.count) 张图片已在当前项目中"
        }
    }

    private func enqueueImageConflicts(_ conflicts: [PendingImageConflict]) {
        guard !conflicts.isEmpty else { return }
        if activeImageConflict == nil {
            activeImageConflict = conflicts[0]
            remainingImageConflicts.append(contentsOf: conflicts.dropFirst())
        } else {
            remainingImageConflicts.append(contentsOf: conflicts)
        }
    }

    func resolveActiveImageConflict(_ choice: ImageConflictChoice) {
        guard let conflict = activeImageConflict else { return }
        let fm = FileManager.default
        let existingPageNames = Set(snapshot.pages.map(\.name))

        do {
            switch choice {
            case .keepExisting:
                if !existingPageNames.contains(conflict.filename) {
                    perform {
                        let idx = try session.addPage(name: conflict.filename)
                        selectedPageIndex = Int(idx)
                        selectedLabelIndex = nil
                    }
                    applyPageSwitchScaleStrategy()
                }
                statusMessage = "已保留项目目录中的已有图片「\(conflict.filename)」"

            case .replaceWithIncoming:
                let tempCopy = conflict.destinationDirectory
                    .appendingPathComponent(".lp_replace_\(UUID().uuidString)_\(conflict.filename)")
                try fm.copyItem(at: conflict.incomingURL, to: tempCopy)
                defer { try? fm.removeItem(at: tempCopy) }
                _ = try fm.replaceItemAt(conflict.existingURL, withItemAt: tempCopy)

                imageLoader.invalidateAll()
                if !existingPageNames.contains(conflict.filename) {
                    perform {
                        let idx = try session.addPage(name: conflict.filename)
                        selectedPageIndex = Int(idx)
                        selectedLabelIndex = nil
                    }
                    applyPageSwitchScaleStrategy()
                }
                refreshCachedCurrentImageURL()
                imageLoader.load(url: cachedCurrentImageURL)
                statusMessage = "已使用外部图片替换「\(conflict.filename)」"

            case .autoRenameIncoming:
                let newName = PictureMatchingService.uniqueAutoRenameFilename(
                    for: conflict.filename,
                    in: conflict.destinationDirectory
                )
                let newDestURL = conflict.destinationDirectory.appendingPathComponent(newName)
                try fm.copyItem(at: conflict.incomingURL, to: newDestURL)
                perform {
                    let idx = try session.addPage(name: newName)
                    selectedPageIndex = Int(idx)
                    selectedLabelIndex = nil
                }
                applyPageSwitchScaleStrategy()
                statusMessage = "已自动重命名并共存导入「\(newName)」"

            case .skip:
                statusMessage = "已跳过冲突图片「\(conflict.filename)」"
            }
        } catch {
            reportError(error)
        }

        if !remainingImageConflicts.isEmpty {
            activeImageConflict = remainingImageConflicts.removeFirst()
        } else {
            activeImageConflict = nil
        }
        refreshMissingPageCountOnDisk(force: true)
    }

    func handleDroppedFileURLs(_ urls: [URL]) {
        switch ProjectImageScanner.classifyDroppedURLs(urls) {
        case .translationFile(let url):
            openFile(url: url, skipUnsavedCheck: false, promptForBackup: true)
        case .backupFile(let url):
            guard confirmDiscardUnsavedChanges(actionDescription: "从备份「\(url.lastPathComponent)」恢复") else {
                return
            }
            loadBackupFile(at: url)
        case .directory(let dir):
            presentNewTranslationPanel(initialDirectory: dir)
        case .imageFiles(let imageURLs):
            if currentFileURL == nil && imagesDirectoryURL == nil && !snapshot.isDirty,
               let firstDir = imageURLs.first?.deletingLastPathComponent() {
                presentNewTranslationPanel(initialDirectory: firstDir)
            } else {
                importExternalImageURLs(imageURLs)
            }
        case .unsupported:
            statusMessage = "不支持拖放的文件类型（请拖入 .txt/.json 翻译文件、.bak 备份、图片或图片文件夹）"
        }
    }

    func openDocumentPanel() {
        guard confirmDiscardUnsavedChanges(actionDescription: "打开其他翻译文件") else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "打开翻译文件（.txt / .json）"
        if panel.runModal() == .OK, let url = panel.url {
            openFile(url: url, skipUnsavedCheck: true, promptForBackup: true)
        }
    }

    func openRecentFile(_ entry: RecentFileEntry) {
        let url = entry.url
        guard FileManager.default.fileExists(atPath: url.path) else {
            settingsStore.removeRecentFile(path: entry.path)
            lastErrorMessage = "文件不存在，已从最近列表中移除：\(entry.displayName)"
            return
        }
        openFile(url: url, skipUnsavedCheck: false, promptForBackup: true)
    }

    func openFile(url: URL, skipUnsavedCheck: Bool = false, promptForBackup: Bool = true) {
        if !skipUnsavedCheck {
            guard confirmDiscardUnsavedChanges(actionDescription: "打开「\(url.lastPathComponent)」") else {
                return
            }
        }
        persistCurrentFileProgress()
        do {
            var loaded = try DocumentSession.fromAnyFile(path: url.path)
            if loaded.sessionKind() == .proofread, !validateProjectName(url) { return }
            let originalFormat = loaded.snapshot().sourceFormat
            if originalFormat == .lpText {
                loaded.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
            }

            var recoveredFromBackupName: String?
            if loaded.sessionKind() != .proofread && promptForBackup && settingsStore.autoCheckBackup,
               let newerBackup = BackupManager.findNewerDifferentBackup(
                   for: url,
                   currentSnapshot: loaded.snapshot()
               ) {
                let alert = NSAlert()
                alert.alertStyle = .informational
                alert.messageText = "检测到更新的自动备份"
                alert.informativeText = "备份文件「\(newerBackup.lastPathComponent)」比当前翻译文件更新且内容存在差异，是否加载该备份内容？（加载后文档标记为未保存，按 ⌘S 将按原文件格式保存覆盖）"
                alert.addButton(withTitle: "从备份恢复")
                alert.addButton(withTitle: "打开原文件")
                if alert.runModal() == .alertFirstButtonReturn {
                    loaded = try DocumentSession.fromFile(path: newerBackup.path)
                    loaded.markRecovered(targetFormat: originalFormat)
                    recoveredFromBackupName = newerBackup.lastPathComponent
                }
            }

            let savedProgress = settingsStore.recentProgress(for: url)
            replaceSession(loaded, fileURL: url)
            imagesDirectoryURL = url.deletingLastPathComponent()
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            if isProofreadSession {
                activateV2ProofreadReviewMode()
            }

            // Restore prior page & label progress if still valid
            if let savedProgress,
               savedProgress.pageIndex >= 0,
               savedProgress.pageIndex < snapshot.pages.count {
                selectedPageIndex = savedProgress.pageIndex
                let labelsCount = snapshot.pages[savedProgress.pageIndex].labels.count
                if savedProgress.labelIndex >= 0 && savedProgress.labelIndex < labelsCount {
                    selectedLabelIndex = savedProgress.labelIndex
                } else {
                    selectedLabelIndex = labelsCount > 0 ? 0 : nil
                }
                if let label = currentLabel {
                    activeCategoryIndex = label.categoryIndex
                }
            }
            refreshCachedCurrentImageURL()

            settingsStore.recordRecentFile(
                url: url,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            applyPageSwitchScaleStrategy()
            requestAutoCenterOnCurrentLabel(animated: false)
            if let backupName = recoveredFromBackupName {
                statusMessage = "已从备份 \(backupName) 恢复（确认后请按 ⌘S 保存）"
            } else {
                statusMessage = "已打开 \(url.lastPathComponent)（\(formatName(snapshot.sourceFormat))）"
            }
        } catch {
            reportError(error)
        }
    }

    var isProofreadSession: Bool {
        session.sessionKind() == .proofread
    }

    private func validateProjectName(_ url: URL) -> Bool {
        let suffix = ".proofread.json"
        guard url.lastPathComponent.hasSuffix(suffix), url.lastPathComponent.count > suffix.count else {
            lastErrorMessage = "请先将工程重命名为「名称.proofread.json」，保存时会同时写入同目录的「名称.txt」。"
            return false
        }
        return true
    }

    /// Opens a v2 proofread project (.proofread.json) as the workspace document.
    @discardableResult
    func openProofreadProject(url: URL) -> Bool {
        guard validateProjectName(url) else { return false }
        guard confirmDiscardUnsavedChanges(
            actionDescription: "打开校对工程「" + url.lastPathComponent + "」"
        ) else {
            return false
        }
        persistCurrentFileProgress()
        do {
            let loaded = try DocumentSession.fromProofreadFile(path: url.path)
            replaceSession(loaded, fileURL: url)
            imagesDirectoryURL = url.deletingLastPathComponent()
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            fetchAndApplySnapshot()
            activateV2ProofreadReviewMode()
            settingsStore.recordRecentFile(url: url, pageIndex: 0, labelIndex: -1)
            statusMessage = "已打开校对工程「" + url.lastPathComponent + "」"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    /// Creates a v2 proofread project from LP text and opens it.
    @discardableResult
    func createProofreadProject(
        lpText: String, proofreadURL: URL, referenceURL: URL?,
        confirmSwitch: (() -> Bool)? = nil
    ) -> Bool {
        lastErrorMessage = nil
        let destination = proofreadURL.standardizedFileURL.resolvingSymlinksInPath()
        guard proofreadURL.pathExtension == "txt",
              destination != referenceURL?.standardizedFileURL.resolvingSymlinksInPath(),
              destination != currentFileURL?.standardizedFileURL.resolvingSymlinksInPath() else {
            lastErrorMessage = "请为校对稿选择新的 .txt 文件，不能覆盖原翻译稿或当前文档。"
            return false
        }
        let projectURL = proofreadURL.deletingPathExtension().appendingPathExtension("proofread.json")
        if let existing = [proofreadURL, projectURL].first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            lastErrorMessage = "「\(existing.lastPathComponent)」已存在，请选择新名称或打开已有工程。"
            return false
        }
        if snapshot.isDirty {
            let confirmed = confirmSwitch?() ?? confirmDiscardUnsavedChanges(actionDescription: "创建校对工程并切换文档")
            guard confirmed else { return false }
        }
        persistCurrentFileProgress()
        do {
            let loaded = try DocumentSession.createProofreadFromLpText(
                lp: lpText,
                proofreadPath: proofreadURL.path,
                presets: settingsStore.engineColorMatchingPresets,
                overwrite: false
            )
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            replaceSession(loaded, fileURL: projectURL)
            imagesDirectoryURL = proofreadURL.deletingLastPathComponent()
            fetchAndApplySnapshot()
            activateV2ProofreadReviewMode()
            settingsStore.recordRecentFile(url: projectURL, pageIndex: 0, labelIndex: -1)
            statusMessage = "已创建校对工程「" + projectURL.lastPathComponent + "」"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    /// LP text of the in-memory document (includes unsaved edits).
    func currentLpText() -> String {
        session.exportLpText()
    }

    @discardableResult
    func saveProofreadDocument() -> Bool {
        do {
            try session.saveProofread()
            resetTranslationCoalescing()
            fetchAndApplySnapshot()
            statusMessage = "已保存校对工程「" + (currentFileURL?.lastPathComponent ?? "") + "」"
            return true
        } catch {
            fetchAndApplySnapshot(force: true)
            reportError(error)
            return false
        }
    }

    func recoverFromBackupPanel() {
        guard confirmDiscardUnsavedChanges(actionDescription: "从备份中恢复") else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "选择要恢复的备份文件（.bak）"
        if let url = currentFileURL {
            let perFileBakDir = BackupManager.backupDirectory(for: url)
            let rootBakDir = BackupManager.backupRootDirectory(for: url)
            if FileManager.default.fileExists(atPath: perFileBakDir.path) {
                panel.directoryURL = perFileBakDir
            } else if FileManager.default.fileExists(atPath: rootBakDir.path) {
                panel.directoryURL = rootBakDir
            } else {
                panel.directoryURL = url.deletingLastPathComponent()
            }
        }
        guard panel.runModal() == .OK, let bakURL = panel.url else { return }

        loadBackupFile(at: bakURL)
    }

    func loadBackupFile(at bakURL: URL, targetFormat: DocumentFormat? = nil) {
        do {
            let loaded = try DocumentSession.fromFile(path: bakURL.path)
            let inferredFormat = targetFormat ?? BackupManager.inferredSourceFormat(
                forBackupURL: bakURL,
                fallback: settingsStore.defaultSaveFormat.engineFormat
            )
            loaded.markRecovered(targetFormat: inferredFormat)
            replaceSession(loaded, fileURL: nil)
            recoveredSuggestedBaseName = BackupManager.inferredSourceFilename(forBackupURL: bakURL).map {
                let stem = ($0 as NSString).deletingPathExtension
                return stem.isEmpty ? $0 : stem
            }
            imagesDirectoryURL = BackupManager.inferredProjectDirectory(forBackupURL: bakURL)
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            applyPageSwitchScaleStrategy()
            statusMessage = "已加载备份 \(bakURL.lastPathComponent)（\(formatName(inferredFormat))，未保存，请按 ⌘S 落盘）"
        } catch {
            reportError(error)
        }
    }

    @discardableResult
    func performBackupNow(force: Bool = false) -> URL? {
        guard !isProofreadSession, force || settingsStore.autoCheckBackup else { return nil }
        guard let url = currentFileURL, snapshot.isDirty else { return nil }
        // Never back up the read-only translation reference while in proofread / pseudo-translation mode
        if reviewMode.isInProofreadSession,
           let refURL = referenceTranslationURL,
           url.standardizedFileURL == refURL.standardizedFileURL {
            return nil
        }
        do {
            let bakURL = try BackupManager.createBackup(session: session, for: url)
            hudState.lastBackupDate = Date()
            return bakURL
        } catch {
            return nil
        }
    }

    @discardableResult
    func saveDocument(bypassFormatCheck: Bool = false) -> Bool {
        if interceptWithFormatCheckIfNeeded(bypassFormatCheck: bypassFormatCheck, onProceed: { [weak self] in
            _ = self?.saveDocument(bypassFormatCheck: true)
        }) {
            return false
        }
        if let url = currentFileURL {
            return saveDocument(to: url, format: snapshot.sourceFormat)
        } else {
            return saveDocumentAs(
                format: snapshot.sourceFormat,
                useExportTemplate: false,
                bypassFormatCheck: true
            )
        }
    }

    @discardableResult
    func saveDocumentAs(
        format: DocumentFormat,
        useExportTemplate: Bool = true,
        bypassFormatCheck: Bool = false
    ) -> Bool {
        if isProofreadSession && (!useExportTemplate || format != .lpText) {
            lastErrorMessage = "校对工程仅支持原地保存或导出 LP 副本。"
            return false
        }
        if interceptWithFormatCheckIfNeeded(bypassFormatCheck: bypassFormatCheck, onProceed: { [weak self] in
            _ = self?.saveDocumentAs(
                format: format,
                useExportTemplate: useExportTemplate,
                bypassFormatCheck: true
            )
        }) {
            return false
        }
        let panel = NSSavePanel()
        let ext = format == .lpText ? "txt" : "json"
        let baseName: String
        if !useExportTemplate, currentFileURL == nil, let recovered = recoveredSuggestedBaseName, !recovered.isEmpty {
            baseName = recovered
        } else {
            baseName = ExportTemplateFormatter.resolveBaseName(
                useTemplate: useExportTemplate && settingsStore.useExportNameTemplate,
                template: settingsStore.exportNameTemplate,
                currentFileURL: currentFileURL,
                imagesDirectoryURL: imagesDirectoryURL
            )
        }
        panel.nameFieldStringValue = "\(baseName).\(ext)"
        if let dir = currentFileURL?.deletingLastPathComponent() ?? imagesDirectoryURL {
            panel.directoryURL = dir
        }
        if isProofreadSession {
            panel.allowedContentTypes = [.plainText]
            panel.message = "导出压平的 LP 副本。请选择新的 .txt 文件，不会覆盖已有文件。"
        }
        panel.title = useExportTemplate ? "导出为 \(formatName(format))" : "保存为 \(formatName(format))"
        if panel.runModal() == .OK, let url = panel.url {
            if isProofreadSession { return exportProofreadLP(to: url) }
            return saveDocument(to: url, format: format)
        }
        return false
    }

    /// Export is a copy: it must not change the paired files, identity or undo checkpoint.
    @discardableResult
    func exportProofreadLP(to url: URL) -> Bool {
        guard isProofreadSession, let project = currentFileURL else { return false }
        let pairedLP = project.deletingPathExtension().deletingPathExtension().appendingPathExtension("txt")
        guard url.pathExtension == "txt",
              url.resolvingSymlinksInPath().standardizedFileURL != pairedLP.resolvingSymlinksInPath().standardizedFileURL else {
            lastErrorMessage = "请选择独立的 .txt 副本，工程配套文件请使用 ⌘S 保存。"
            return false
        }
        guard !FileManager.default.fileExists(atPath: url.path) else {
            lastErrorMessage = "为防止覆盖原翻译稿，请为 LP 副本选择新文件名。"
            return false
        }
        do {
            try session.exportProofreadLpCopy(path: url.path)
            statusMessage = "已导出校对稿：\(url.lastPathComponent)"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    @discardableResult
    func saveDocument(to url: URL, format: DocumentFormat) -> Bool {
        if isProofreadSession {
            guard url.standardizedFileURL == currentFileURL?.standardizedFileURL, format == .lpText else { return false }
            return saveProofreadDocument()
        }
        if reviewMode.isInProofreadSession,
           let refURL = referenceTranslationURL,
           url.standardizedFileURL == refURL.standardizedFileURL {
            lastErrorMessage = "校对模式下禁止覆盖只读的原翻译稿「\(refURL.lastPathComponent)」，请保存到校对稿文件。"
            return false
        }
        do {
            try session.saveToFile(path: url.path, format: format)
            resetTranslationCoalescing()
            currentFileURL = url
            recoveredSuggestedBaseName = nil
            if imagesDirectoryURL == nil {
                imagesDirectoryURL = url.deletingLastPathComponent()
            }
            fetchAndApplySnapshot()
            if reviewMode.isInProofreadSession {
                persistReviewProgress()
            }
            settingsStore.recordRecentFile(
                url: url,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            settingsStore.updateRecentProgress(
                url: url,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex
            )
            statusMessage = "已保存 \(url.lastPathComponent)（\(formatName(format))）"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    // MARK: - Dual-File Review & Proofread Mode

    func handlePrimaryReviewModeButtonTap() {
        switch reviewMode {
        case .translation:
            isShowingEnterProofreadSheet = true
        case .proofreadDual:
            switchProofreadViewToSingleColumn()
        case .proofreadSingleHidden:
            resumeDualProofreadMode()
        }
    }

    /// Ensures unsaved edits on the original translation document are never silently dropped or
    /// left out-of-sync with disk when transitioning into Dual-File Proofread Mode.
    private func prepareOriginalDocumentForProofreadSwitch(
        actionDescription: String,
        skipUnsavedCheck: Bool
    ) -> Bool {
        guard !skipUnsavedCheck && snapshot.isDirty else { return true }
        guard confirmDiscardUnsavedChanges(actionDescription: actionDescription) else {
            return false
        }
        // If user chose "不保存" and the original file exists on disk, reload clean disk state so
        // frozen reference (and any cloned proofread file) stays 100% consistent with disk.
        if snapshot.isDirty, let origURL = currentFileURL {
            do {
                let cleanDiskSession = try DocumentSession.fromFile(path: origURL.path)
                if cleanDiskSession.snapshot().sourceFormat == .lpText {
                    cleanDiskSession.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
                }
                replaceSession(cleanDiskSession, fileURL: origURL, resetReviewSession: false)
            } catch {
                reportError(error)
                return false
            }
        }
        return true
    }

    @discardableResult
    func enterProofreadModeByCloningCurrentDocument(
        destinationURL: URL? = nil,
        skipUnsavedCheck: Bool = false
    ) -> Bool {
        guard prepareOriginalDocumentForProofreadSwitch(
            actionDescription: "创建校对副本并进入校对模式",
            skipUnsavedCheck: skipUnsavedCheck
        ) else {
            return false
        }

        let targetURL: URL
        if let explicit = destinationURL {
            targetURL = explicit
        } else if let refURL = currentFileURL {
            targetURL = ReviewProgressStore.suggestedProofreadCopyURL(for: refURL)
        } else {
            let panel = NSSavePanel()
            let ext = settingsStore.defaultSaveFormat == .lpText ? "txt" : "json"
            panel.nameFieldStringValue = "未命名翻译_校对.\(ext)"
            if let dir = imagesDirectoryURL {
                panel.directoryURL = dir
            }
            panel.title = "创建校对稿文件（立即落盘）"
            panel.prompt = "创建校对稿"
            guard panel.runModal() == .OK, let picked = panel.url else { return false }
            targetURL = picked
        }

        if let refURL = currentFileURL,
           targetURL.standardizedFileURL == refURL.standardizedFileURL {
            lastErrorMessage = "校对稿路径不能与原翻译稿相同，避免覆盖原稿。"
            return false
        }

        let frozenReferenceSnapshot = snapshot
        let frozenReferenceURL = currentFileURL
        let previousPageIndex = selectedPageIndex
        let previousLabelIndex = selectedLabelIndex
        let targetFormat = frozenReferenceURL != nil
            ? frozenReferenceSnapshot.sourceFormat
            : settingsStore.defaultSaveFormat.engineFormat

        do {
            // Immediately write proofread copy atomically to disk without modifying the original translation file
            try session.saveToFile(path: targetURL.path, format: targetFormat)
            let proofreadSession = try DocumentSession.fromFile(path: targetURL.path)
            if targetFormat == .lpText {
                proofreadSession.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
            }

            replaceSession(proofreadSession, fileURL: targetURL, resetReviewSession: false)
            if imagesDirectoryURL == nil {
                imagesDirectoryURL = targetURL.deletingLastPathComponent()
            }

            referenceTranslationSnapshot = frozenReferenceSnapshot
            referenceTranslationURL = frozenReferenceURL
            reviewMode = .proofreadDual
            reviewFilter = .all
            selectedDeletedReferenceEntry = nil
            completedReviewLabelIDs = []

            if let p = previousPageIndex, p >= 0, p < snapshot.pages.count {
                selectedPageIndex = p
                if let l = previousLabelIndex, l >= 0, l < snapshot.pages[p].labels.count {
                    selectedLabelIndex = l
                }
            }

            recomputeProjectDiff(forceFull: true)
            persistReviewProgress()
            settingsStore.recordRecentFile(
                url: targetURL,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            statusMessage = "已创建校对稿「\(targetURL.lastPathComponent)」并进入双文件校对（原翻译稿只读）"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    /// Whether the workspace currently holds a real open or edited document that can serve as one side
    /// of a dual-file proofread session (false in the clean blank startup state).
    var hasOpenDocumentForProofread: Bool {
        currentFileURL != nil || !snapshot.pages.isEmpty
    }

    @discardableResult
    func enterProofreadModeWithPair(
        referenceURL: URL,
        proofreadURL: URL,
        skipUnsavedCheck: Bool = false
    ) -> Bool {
        let normalizedRef = referenceURL.standardizedFileURL
        let normalizedProof = proofreadURL.standardizedFileURL
        guard normalizedRef != normalizedProof else {
            lastErrorMessage = "原翻译稿与校对稿不能是同一个文件。"
            return false
        }
        guard FileManager.default.fileExists(atPath: normalizedRef.path) else {
            lastErrorMessage = "原翻译稿文件不存在：\(normalizedRef.lastPathComponent)"
            return false
        }
        guard FileManager.default.fileExists(atPath: normalizedProof.path) else {
            lastErrorMessage = "校对稿文件不存在：\(normalizedProof.lastPathComponent)"
            return false
        }

        if !skipUnsavedCheck && snapshot.isDirty {
            guard confirmDiscardUnsavedChanges(actionDescription: "打开翻译稿与校对稿进入校对模式") else {
                return false
            }
        }

        do {
            // Validate & load both files before mutating any workspace state.
            let refSession = try DocumentSession.fromFile(path: normalizedRef.path)
            if refSession.snapshot().sourceFormat == .lpText {
                refSession.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
            }
            let proofreadSession = try DocumentSession.fromFile(path: normalizedProof.path)
            if proofreadSession.snapshot().sourceFormat == .lpText {
                proofreadSession.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
            }

            let frozenReferenceSnapshot = refSession.snapshot()
            replaceSession(proofreadSession, fileURL: normalizedProof, resetReviewSession: false)

            // Automatically bind the images directory to the newly opened chapter's folder
            // (falling back to the reference folder if images live alongside the translation file).
            let proofreadDir = normalizedProof.deletingLastPathComponent()
            let referenceDir = normalizedRef.deletingLastPathComponent()
            if proofreadDir.standardizedFileURL == referenceDir.standardizedFileURL {
                imagesDirectoryURL = proofreadDir
            } else {
                let proofreadHasImage = snapshot.pages.contains {
                    Self.safeImageURL(in: proofreadDir, pageName: $0.name) != nil
                }
                let referenceHasImage = snapshot.pages.contains {
                    Self.safeImageURL(in: referenceDir, pageName: $0.name) != nil
                }
                imagesDirectoryURL = (!proofreadHasImage && referenceHasImage) ? referenceDir : proofreadDir
            }

            referenceTranslationSnapshot = frozenReferenceSnapshot
            referenceTranslationURL = normalizedRef
            reviewMode = .proofreadDual
            reviewFilter = .all
            selectedDeletedReferenceEntry = nil

            let restored = ReviewProgressStore.loadCompletedRuntimeIDs(
                for: snapshot,
                proofreadFileURL: normalizedProof
            )
            completedReviewLabelIDs = restored.completedIDs
            recomputeProjectDiff(forceFull: true)
            persistReviewProgress()
            settingsStore.recordRecentFile(
                url: normalizedProof,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            statusMessage = "已加载校对稿「\(normalizedProof.lastPathComponent)」对照只读翻译稿「\(normalizedRef.lastPathComponent)」"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    @discardableResult
    func enterProofreadModeWithExistingProofread(
        proofreadURL: URL,
        skipUnsavedCheck: Bool = false
    ) -> Bool {
        if let refURL = currentFileURL {
            return enterProofreadModeWithPair(
                referenceURL: refURL,
                proofreadURL: proofreadURL,
                skipUnsavedCheck: skipUnsavedCheck
            )
        }
        guard !snapshot.pages.isEmpty else {
            lastErrorMessage = "当前尚未打开翻译稿，请同时选择原翻译稿与校对稿后再进入校对模式。"
            return false
        }
        guard prepareOriginalDocumentForProofreadSwitch(
            actionDescription: "打开已有校对稿进行对照审阅",
            skipUnsavedCheck: skipUnsavedCheck
        ) else {
            return false
        }

        let frozenReferenceSnapshot = snapshot

        do {
            let proofreadSession = try DocumentSession.fromFile(path: proofreadURL.path)
            if proofreadSession.snapshot().sourceFormat == .lpText {
                proofreadSession.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
            }

            replaceSession(proofreadSession, fileURL: proofreadURL, resetReviewSession: false)
            imagesDirectoryURL = proofreadURL.deletingLastPathComponent()

            referenceTranslationSnapshot = frozenReferenceSnapshot
            referenceTranslationURL = nil
            reviewMode = .proofreadDual
            reviewFilter = .all
            selectedDeletedReferenceEntry = nil

            let restored = ReviewProgressStore.loadCompletedRuntimeIDs(
                for: snapshot,
                proofreadFileURL: proofreadURL
            )
            completedReviewLabelIDs = restored.completedIDs
            recomputeProjectDiff(forceFull: true)
            persistReviewProgress()
            settingsStore.recordRecentFile(
                url: proofreadURL,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            statusMessage = "已加载校对稿「\(proofreadURL.lastPathComponent)」对照只读翻译稿"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    @discardableResult
    func enterProofreadModeWithReference(referenceURL: URL) -> Bool {
        if let currentURL = currentFileURL,
           referenceURL.standardizedFileURL == currentURL.standardizedFileURL {
            lastErrorMessage = "参照翻译稿不能与当前正在编辑的校对稿是同一个文件。"
            return false
        }
        do {
            let refSession = try DocumentSession.fromFile(path: referenceURL.path)
            referenceTranslationSnapshot = refSession.snapshot()
            referenceTranslationURL = referenceURL
            reviewMode = .proofreadDual
            reviewFilter = .all
            selectedDeletedReferenceEntry = nil

            if let proofURL = currentFileURL {
                let restored = ReviewProgressStore.loadCompletedRuntimeIDs(
                    for: snapshot,
                    proofreadFileURL: proofURL
                )
                completedReviewLabelIDs = restored.completedIDs
                persistReviewProgress()
            } else {
                completedReviewLabelIDs = []
            }
            recomputeProjectDiff(forceFull: true)
            statusMessage = "已载入只读翻译稿「\(referenceURL.lastPathComponent)」进入双文件校对"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    func switchProofreadViewToSingleColumn() {
        guard reviewMode == .proofreadDual else { return }
        reviewMode = .proofreadSingleHidden
        selectedDeletedReferenceEntry = nil
        persistReviewProgress()
        statusMessage = "已隐藏原翻译稿（校对中·单栏：当前仍在编辑校对稿，点击顶部按钮可随时恢复对照）"
    }

    func resumeDualProofreadMode() {
        guard reviewMode == .proofreadSingleHidden,
              isProofreadSession || referenceTranslationSnapshot != nil else { return }
        reviewMode = .proofreadDual
        recomputeProjectDiff(forceFull: true)
        let stats = reviewCompletionStats
        statusMessage = "已恢复校对对照模式（延续进度：已完成 \(stats.completed) / \(stats.total)）"
    }

    func exitProofreadMode() {
        guard reviewMode.isInProofreadSession, !isProofreadSession else { return }
        persistReviewProgress()
        resetReviewSessionState()
        statusMessage = "已退出双文件校对模式"
    }

    func recomputeProjectDiff(forceFull: Bool = false) {
        if isProofreadSession {
            guard reviewMode == .proofreadDual else {
                projectDiff = nil
                diffCacheCandidateSnapshot = nil
                diffCacheByPageName.removeAll()
                return
            }
            let full = ProofreadTableBuilder.buildV2ProjectDiff(snapshot: snapshot)
            projectDiff = full
            diffCacheCandidateSnapshot = snapshot
            diffCacheByPageName = Dictionary(
                uniqueKeysWithValues: full.pages.map { ($0.pageName, $0) }
            )
            return
        }

        guard reviewMode == .proofreadDual,
              let refSnap = referenceTranslationSnapshot else {
            projectDiff = nil
            diffCacheCandidateSnapshot = nil
            diffCacheByPageName.removeAll()
            return
        }

        let canUseIncremental: Bool = {
            guard !forceFull,
                  let prev = diffCacheCandidateSnapshot,
                  !diffCacheByPageName.isEmpty,
                  prev.categories == snapshot.categories,
                  prev.pages.count == snapshot.pages.count else {
                return false
            }
            for i in snapshot.pages.indices where snapshot.pages[i].name != prev.pages[i].name {
                return false
            }
            return true
        }()

        if !canUseIncremental {
            let full = diffProjects(reference: refSnap, candidate: snapshot)
            projectDiff = full
            diffCacheCandidateSnapshot = snapshot
            diffCacheByPageName = Dictionary(
                uniqueKeysWithValues: full.pages.map { ($0.pageName, $0) }
            )
            return
        }

        guard let prev = diffCacheCandidateSnapshot else { return }
        let refPagesByName = Dictionary(
            uniqueKeysWithValues: refSnap.pages.map { ($0.name, $0) }
        )

        var anyPageUpdated = false
        for i in snapshot.pages.indices {
            let currPage = snapshot.pages[i]
            if currPage != prev.pages[i] {
                anyPageUpdated = true
                let refLabels = refPagesByName[currPage.name]?.labels ?? []
                let updatedPageDiff = diffSinglePage(
                    pageName: currPage.name,
                    referenceCategories: refSnap.categories,
                    candidateCategories: snapshot.categories,
                    referenceLabels: refLabels,
                    candidateLabels: currPage.labels
                )
                diffCacheByPageName[currPage.name] = updatedPageDiff
            }
        }
        diffCacheCandidateSnapshot = snapshot
        guard anyPageUpdated, let existingDiff = projectDiff else { return }

        var rebuiltPages: [PageDiffSnapshot] = []
        rebuiltPages.reserveCapacity(existingDiff.pages.count)
        var totalUnchanged: UInt32 = 0
        var totalModified: UInt32 = 0
        var totalAdded: UInt32 = 0
        var totalDeleted: UInt32 = 0

        for oldPage in existingDiff.pages {
            let pageDiff = diffCacheByPageName[oldPage.pageName] ?? oldPage
            rebuiltPages.append(pageDiff)
            totalUnchanged += pageDiff.unchangedCount
            totalModified += pageDiff.modifiedCount
            totalAdded += pageDiff.addedCount
            totalDeleted += pageDiff.deletedCount
        }

        projectDiff = ProjectDiffSnapshot(
            pages: rebuiltPages,
            totalUnchanged: totalUnchanged,
            totalModified: totalModified,
            totalAdded: totalAdded,
            totalDeleted: totalDeleted
        )
    }

    func restoreMissingReferencePage(named pageName: String) {
        guard reviewMode == .proofreadDual,
              let refSnap = referenceTranslationSnapshot,
              let refPage = refSnap.pages.first(where: { $0.name == pageName }),
              !snapshot.pages.contains(where: { $0.name == pageName }) else {
            return
        }

        let refCatNames: [UInt32: String] = Dictionary(
            uniqueKeysWithValues: refSnap.categories.map { ($0.index, $0.name) }
        )
        let candCatByName: [String: UInt32] = Dictionary(
            uniqueKeysWithValues: snapshot.categories.map { ($0.name, $0.index) }
        )

        let restoreInputs: [RestoreLabelInput] = refPage.labels.map { label in
            let targetCat = refCatNames[label.categoryIndex].flatMap { candCatByName[$0] } ?? 0
            return RestoreLabelInput(
                x: min(max(label.x, 0.0), 1.0),
                y: min(max(label.y, 0.0), 1.0),
                categoryIndex: targetCat,
                translation: label.effectiveText
            )
        }

        perform {
            let newPageIdx = try session.restorePageWithLabels(
                pageName: refPage.name,
                labels: restoreInputs,
                description: "恢复缺失页面"
            )
            selectedPageIndex = Int(newPageIdx)
            selectedLabelIndex = refPage.labels.isEmpty ? nil : 0
            statusMessage = "已恢复原翻译稿缺失页面「\(refPage.name)」（含 \(refPage.labels.count) 条标号，支持 ⌘Z 单步撤销）"
        }
        recomputeProjectDiff(forceFull: true)
    }

    func toggleReviewCompleted(runtimeID: UInt64) {
        if isProofreadSession {
            for (pIdx, page) in snapshot.pages.enumerated() {
                if let lIdx = page.labels.firstIndex(where: { $0.runtimeId == runtimeID }),
                   !page.labels[lIdx].isDeleted {
                    let target = !page.labels[lIdx].proofreadConfirmed
                    perform {
                        try session.setProofreadConfirmed(
                            pageIndex: UInt32(pIdx),
                            labelIndex: UInt32(lIdx),
                            confirmed: target
                        )
                    }
                    return
                }
            }
            return
        }

        guard reviewMode.isInProofreadSession else { return }
        if completedReviewLabelIDs.contains(runtimeID) {
            completedReviewLabelIDs.remove(runtimeID)
        } else {
            completedReviewLabelIDs.insert(runtimeID)
        }
        persistReviewProgress()
    }

    func toggleReviewCompletedOnSelectedLabel() {
        guard reviewMode.isInProofreadSession, let label = currentLabel, !label.isDeleted else { return }
        toggleReviewCompleted(runtimeID: label.runtimeId)
        let done = isLabelReviewCompleted(runtimeID: label.runtimeId)
        statusMessage = done ? "已标记为校对完成 ✓" : "已取消校对完成标记"
    }

    func confirmAndJumpToNextUnreviewed() {
        guard reviewMode == .proofreadDual else {
            selectNextLabel(crossPage: true)
            return
        }
        if let label = currentLabel, !label.isDeleted {
            if isProofreadSession {
                if let pageIndex = selectedPageIndex,
                   let labelIndex = selectedLabelIndex,
                   !label.proofreadConfirmed {
                    perform {
                        try session.setProofreadConfirmed(
                            pageIndex: UInt32(pageIndex),
                            labelIndex: UInt32(labelIndex),
                            confirmed: true
                        )
                    }
                }
            } else {
                completedReviewLabelIDs.insert(label.runtimeId)
                persistReviewProgress()
            }
        }

        guard !snapshot.pages.isEmpty else { return }
        let startPage = selectedPageIndex ?? 0
        let startLabel = (selectedLabelIndex ?? -1) + 1

        func isUnreviewed(_ label: LabelSnapshot) -> Bool {
            guard !label.isDeleted else { return false }
            return isProofreadSession ? !label.proofreadConfirmed : !completedReviewLabelIDs.contains(label.runtimeId)
        }

        // Search forward across all pages, wrapping once to catch earlier unreviewed items
        for pageOffset in 0..<snapshot.pages.count {
            let pIdx = (startPage + pageOffset) % snapshot.pages.count
            let page = snapshot.pages[pIdx]
            let firstIdx = (pageOffset == 0) ? startLabel : 0
            if firstIdx < page.labels.count {
                for lIdx in firstIdx..<page.labels.count {
                    if isUnreviewed(page.labels[lIdx]) {
                        if selectedPageIndex != pIdx {
                            selectPage(pIdx)
                        }
                        selectLabel(lIdx, focusEditor: true, centerCanvas: true)
                        return
                    }
                }
            }
        }
        // Check labels before startLabel on startPage
        if startPage < snapshot.pages.count {
            let page = snapshot.pages[startPage]
            let upper = min(startLabel, page.labels.count)
            for lIdx in 0..<upper {
                if isUnreviewed(page.labels[lIdx]) {
                    selectLabel(lIdx, focusEditor: true, centerCanvas: true)
                    return
                }
            }
        }
        statusMessage = "全项目标号均已校对完成 ✓"
    }

    func jumpToNextDiffEntry() {
        jumpDiffEntry(forward: true)
    }

    func jumpToPreviousDiffEntry() {
        jumpDiffEntry(forward: false)
    }

    private func jumpDiffEntry(forward: Bool) {
        guard reviewMode == .proofreadDual, let diff = projectDiff else { return }

        struct DiffTarget {
            let pageIndex: Int
            let entry: LabelDiffEntry
        }

        var targets: [DiffTarget] = []
        for (pIdx, page) in snapshot.pages.enumerated() {
            guard let pageDiff = diff.pages.first(where: { $0.pageName == page.name }) else { continue }
            for entry in pageDiff.entries where entry.status != .unchanged {
                targets.append(DiffTarget(pageIndex: pIdx, entry: entry))
            }
        }
        guard !targets.isEmpty else {
            if !missingReferencePages.isEmpty {
                let names = missingReferencePages.prefix(3).map(\.pageName).joined(separator: "、")
                statusMessage = "当前页面无标号差异，但校对稿缺失原翻译稿中的 \(missingReferencePages.count) 个页面（\(names)）"
            } else {
                statusMessage = "当前校对稿与原翻译稿无差异"
            }
            return
        }

        let currentTargetIdx: Int? = targets.firstIndex { t in
            guard t.pageIndex == selectedPageIndex else { return false }
            if let del = selectedDeletedReferenceEntry {
                return t.entry.status == .deleted && t.entry.referenceIndex == del.referenceIndex
            }
            if let sel = selectedLabelIndex {
                return t.entry.candidateIndex == UInt32(sel)
            }
            return false
        }

        let nextIdx: Int
        if let cur = currentTargetIdx {
            nextIdx = forward
                ? (cur + 1) % targets.count
                : (cur - 1 + targets.count) % targets.count
        } else {
            let curPage = selectedPageIndex ?? 0
            let curLabel = selectedLabelIndex ?? -1
            if forward {
                nextIdx = targets.firstIndex(where: { t in
                    if t.pageIndex != curPage { return t.pageIndex > curPage }
                    let idxVal = Int(t.entry.candidateIndex ?? t.entry.referenceIndex ?? 0)
                    return idxVal > curLabel
                }) ?? 0
            } else {
                nextIdx = targets.lastIndex(where: { t in
                    if t.pageIndex != curPage { return t.pageIndex < curPage }
                    let idxVal = Int(t.entry.candidateIndex ?? t.entry.referenceIndex ?? 0)
                    return idxVal < curLabel
                }) ?? (targets.count - 1)
            }
        }

        let chosen = targets[nextIdx]
        if selectedPageIndex != chosen.pageIndex {
            selectPage(chosen.pageIndex)
        }
        if let candIdx = chosen.entry.candidateIndex {
            selectLabel(Int(candIdx), focusEditor: false, centerCanvas: true)
        } else {
            selectDeletedReferenceEntry(chosen.entry, centerCanvas: true)
        }
    }

    func selectDeletedReferenceEntry(_ entry: LabelDiffEntry, centerCanvas: Bool = true) {
        guard entry.status == .deleted else { return }
        selectedLabelIndex = nil
        selectedDeletedReferenceEntry = entry
        isEditorExpanded = true
        if centerCanvas {
            requestAutoCenterOnCurrentLabel(animated: true)
        }
        statusMessage = "已选中翻译稿中被删除的标号（原 #\(Int(entry.referenceIndex ?? 0) + 1)），双击虚影或点击下方按钮可恢复"
    }

    func restoreDeletedReferenceLabel(_ entry: LabelDiffEntry) {
        guard entry.status == .deleted else { return }
        if isProofreadSession {
            if let page = currentPage {
                let rawIdx = entry.candidateRuntimeId.flatMap { rid in
                    page.labels.firstIndex(where: { $0.runtimeId == rid && $0.isDeleted })
                } ?? entry.referenceIndex.flatMap { refIdx in
                    page.labels.firstIndex(where: { $0.originIndex == refIdx && $0.isDeleted })
                }
                if let rawIdx {
                    selectedDeletedReferenceEntry = nil
                    restoreLabel(at: rawIdx)
                    requestAutoCenterOnCurrentLabel(animated: true)
                }
            }
            return
        }

        guard let pageIndex = selectedPageIndex,
              let rx = entry.referenceX,
              let ry = entry.referenceY else { return }

        let targetCategory: UInt32
        if let catName = entry.referenceCategoryName,
           let matchedCat = snapshot.categories.first(where: { $0.name == catName }) {
            targetCategory = matchedCat.index
        } else {
            targetCategory = 0
        }

        selectedDeletedReferenceEntry = nil
        perform {
            let newIdx = try session.addLabel(
                pageIndex: UInt32(pageIndex),
                x: min(max(rx, 0.0), 1.0),
                y: min(max(ry, 0.0), 1.0),
                categoryIndex: targetCategory,
                translation: entry.referenceText
            )
            selectedLabelIndex = Int(newIdx)
            statusMessage = "已从原翻译稿恢复标号 #\(Int(newIdx) + 1)（支持 ⌘Z 撤销）"
        }
        requestAutoCenterOnCurrentLabel(animated: true)
    }

    func revertLabelToReference(at labelIndex: Int) {
        guard reviewMode == .proofreadDual,
              let pageIndex = selectedPageIndex,
              let page = currentPage,
              page.labels.indices.contains(labelIndex),
              !page.labels[labelIndex].isDeleted else {
            return
        }
        let targetText: String
        if isProofreadSession {
            let label = page.labels[labelIndex]
            guard label.originIndex != nil, let originText = label.originText, originText != label.effectiveText else {
                return
            }
            targetText = originText
        } else {
            guard let entry = diffEntry(forCandidateLabelIndex: labelIndex),
                  entry.referenceIndex != nil,
                  entry.textChanged else {
                return
            }
            targetText = entry.referenceText
        }
        let displayNum = displayNumber(forRawLabelIndex: labelIndex, in: page) ?? (labelIndex + 1)
        perform {
            try session.setLabelTranslation(
                pageIndex: UInt32(pageIndex),
                labelIndex: UInt32(labelIndex),
                translation: targetText,
                coalesce: false
            )
            statusMessage = "已还原标号 #\(displayNum) 为原翻译稿文本（支持 ⌘Z 撤销）"
        }
    }

    func revertSelectedLabelToReference() {
        guard let labelIndex = selectedLabelIndex else { return }
        revertLabelToReference(at: labelIndex)
    }

    func markCurrentPageReviewCompleted() {
        guard reviewMode.isInProofreadSession, let page = currentPage else { return }
        if isProofreadSession, let pageIndex = selectedPageIndex {
            let activeCount = page.labels.filter { !$0.isDeleted }.count
            perform {
                try session.confirmAll(pageIndex: UInt32(pageIndex))
            }
            statusMessage = "已将当前页 \(activeCount) 条标号全部标为校对完成 ✓"
            return
        }
        for label in page.labels {
            completedReviewLabelIDs.insert(label.runtimeId)
        }
        persistReviewProgress()
        statusMessage = "已将当前页 \(page.labels.count) 条标号全部标为校对完成 ✓"
    }

    func markAllProjectReviewCompleted() {
        guard reviewMode.isInProofreadSession else { return }
        if isProofreadSession {
            perform {
                for pIdx in snapshot.pages.indices {
                    try session.confirmAll(pageIndex: UInt32(pIdx))
                }
            }
            statusMessage = "已将全项目标号全部标为校对完成 ✓"
            return
        }
        for page in snapshot.pages {
            for label in page.labels {
                completedReviewLabelIDs.insert(label.runtimeId)
            }
        }
        persistReviewProgress()
        statusMessage = "已将全项目标号全部标为校对完成 ✓"
    }

    func persistReviewProgress() {
        guard !isProofreadSession,
              reviewMode.isInProofreadSession,
              let proofURL = currentFileURL else {
            return
        }
        ReviewProgressStore.saveProgress(
            snapshot: snapshot,
            completedRuntimeIDs: completedReviewLabelIDs,
            proofreadFileURL: proofURL,
            referenceFileURL: referenceTranslationURL
        )
    }

    private func autoCompleteIfInSingleHiddenProofread(runtimeID: UInt64?) {
        guard reviewMode == .proofreadSingleHidden, let runtimeID else { return }
        if isProofreadSession {
            if let pageIndex = selectedPageIndex,
               let page = currentPage,
               let lIdx = page.labels.firstIndex(where: { $0.runtimeId == runtimeID }),
               !page.labels[lIdx].isDeleted,
               !page.labels[lIdx].proofreadConfirmed {
                perform {
                    try session.setProofreadConfirmed(
                        pageIndex: UInt32(pageIndex),
                        labelIndex: UInt32(lIdx),
                        confirmed: true
                    )
                }
            }
            return
        }
        if completedReviewLabelIDs.insert(runtimeID).inserted {
            persistReviewProgress()
        }
    }

    private func resetReviewSessionState() {
        reviewMode = .translation
        reviewFilter = .all
        referenceTranslationSnapshot = nil
        referenceTranslationURL = nil
        projectDiff = nil
        diffCacheCandidateSnapshot = nil
        diffCacheByPageName.removeAll()
        completedReviewLabelIDs.removeAll()
        selectedDeletedReferenceEntry = nil
    }

    // MARK: - Full-Project Search & Replace (`⌘F`)

    func openSearchReplaceBar() {
        isShowingSearchReplace = true
        searchFocusTrigger &+= 1
        refreshSearchMatches(autoJumpToFirst: false)
    }

    func closeSearchReplaceBar() {
        isShowingSearchReplace = false
        editorSelectionRequest = nil
    }

    func refreshSearchMatches(autoJumpToFirst: Bool = false) {
        let previousMatch: SearchMatch? = {
            guard let idx = currentSearchMatchIndex, idx >= 0, idx < searchMatches.count else {
                return nil
            }
            return searchMatches[idx]
        }()

        let result = SearchReplaceService.findAllMatches(
            in: snapshot,
            query: searchQuery,
            ignoreCase: searchIgnoreCase,
            useRegex: searchUseRegex
        )
        searchMatches = result.matches
        searchRegexError = result.regexError

        guard !result.matches.isEmpty else {
            currentSearchMatchIndex = nil
            return
        }

        if let prev = previousMatch,
           let matchedIdx = result.matches.firstIndex(where: {
               $0.pageIndex == prev.pageIndex
                   && $0.runtimeId == prev.runtimeId
                   && $0.utf16Range == prev.utf16Range
           }) {
            currentSearchMatchIndex = matchedIdx
        } else if autoJumpToFirst {
            jumpToSearchMatch(at: 0)
        } else {
            currentSearchMatchIndex = nil
        }
    }

    func findNextSearchMatch() {
        if searchMatches.isEmpty && !searchQuery.isEmpty {
            refreshSearchMatches(autoJumpToFirst: false)
        }
        guard let nextIdx = SearchReplaceService.nextMatchIndex(
            in: searchMatches,
            currentIndex: currentSearchMatchIndex,
            anchorPageIndex: selectedPageIndex,
            anchorLabelIndex: selectedLabelIndex,
            wrapAround: searchWrapAround
        ) else {
            if !searchMatches.isEmpty {
                statusMessage = "已到达最后一个匹配项"
            }
            return
        }
        jumpToSearchMatch(at: nextIdx)
    }

    func findPreviousSearchMatch() {
        if searchMatches.isEmpty && !searchQuery.isEmpty {
            refreshSearchMatches(autoJumpToFirst: false)
        }
        guard let prevIdx = SearchReplaceService.previousMatchIndex(
            in: searchMatches,
            currentIndex: currentSearchMatchIndex,
            anchorPageIndex: selectedPageIndex,
            anchorLabelIndex: selectedLabelIndex,
            wrapAround: searchWrapAround
        ) else {
            if !searchMatches.isEmpty {
                statusMessage = "已到达第一个匹配项"
            }
            return
        }
        jumpToSearchMatch(at: prevIdx)
    }

    func jumpToSearchMatch(at index: Int) {
        guard index >= 0, index < searchMatches.count else { return }
        let match = searchMatches[index]
        currentSearchMatchIndex = index

        if selectedPageIndex != match.pageIndex {
            selectPage(match.pageIndex)
        }
        isEditorExpanded = true
        selectLabel(match.labelIndex, focusEditor: false)

        selectionRequestCounter &+= 1
        let targetID = "\(sessionGeneration)-\(match.runtimeId)"
        editorSelectionRequest = EditorSelectionRequest(
            targetID: targetID,
            range: match.utf16Range,
            token: selectionRequestCounter
        )
        statusMessage = "匹配项 \(index + 1) / \(searchMatches.count) · \(match.pageName) #\(match.labelIndex + 1)"
    }

    func replaceCurrentSearchMatch() {
        guard !searchQuery.isEmpty else { return }
        if searchMatches.isEmpty {
            refreshSearchMatches(autoJumpToFirst: false)
        }
        guard !searchMatches.isEmpty else { return }

        let targetIdx: Int
        if let current = currentSearchMatchIndex, current >= 0, current < searchMatches.count {
            targetIdx = current
        } else if let anchorNext = SearchReplaceService.nextMatchIndex(
            in: searchMatches,
            currentIndex: nil,
            anchorPageIndex: selectedPageIndex,
            anchorLabelIndex: selectedLabelIndex,
            wrapAround: true
        ) {
            targetIdx = anchorNext
        } else {
            targetIdx = 0
        }

        let match = searchMatches[targetIdx]
        guard match.pageIndex >= 0,
              match.pageIndex < snapshot.pages.count,
              match.labelIndex >= 0,
              match.labelIndex < snapshot.pages[match.pageIndex].labels.count else {
            refreshSearchMatches(autoJumpToFirst: false)
            return
        }

        let oldText = snapshot.pages[match.pageIndex].labels[match.labelIndex].translation
        guard let newText = SearchReplaceService.replaceSingleMatch(
            in: oldText,
            utf16Range: match.utf16Range,
            replacement: replaceQuery,
            query: searchQuery,
            ignoreCase: searchIgnoreCase,
            useRegex: searchUseRegex
        ) else {
            return
        }

        let deltaLen = (newText as NSString).length - (oldText as NSString).length
        let afterOffset = max(0, match.utf16Range.location + match.utf16Range.length + deltaLen)

        perform {
            try session.setLabelTranslation(
                pageIndex: UInt32(match.pageIndex),
                labelIndex: UInt32(match.labelIndex),
                translation: newText,
                coalesce: false
            )
            statusMessage = "已替换 1 处匹配（\(match.pageName) #\(match.labelIndex + 1)）"
        }

        // Advance cleanly to the next match after the replacement offset to avoid infinite loops
        refreshSearchMatches(autoJumpToFirst: false)
        if let nextAfter = searchMatches.firstIndex(where: { m in
            if m.pageIndex != match.pageIndex { return m.pageIndex > match.pageIndex }
            if m.labelIndex != match.labelIndex { return m.labelIndex > match.labelIndex }
            return m.utf16Range.location >= afterOffset
        }) {
            jumpToSearchMatch(at: nextAfter)
        } else if searchWrapAround && !searchMatches.isEmpty {
            jumpToSearchMatch(at: 0)
        } else {
            currentSearchMatchIndex = nil
        }
    }

    func replaceAllSearchMatches() {
        guard !isProofreadSession else { return }
        guard !searchQuery.isEmpty else { return }
        let plan = SearchReplaceService.buildReplaceAllUpdates(
            in: snapshot,
            query: searchQuery,
            replacement: replaceQuery,
            ignoreCase: searchIgnoreCase,
            useRegex: searchUseRegex
        )
        searchRegexError = plan.regexError
        if plan.regexError != nil {
            return
        }
        guard !plan.updates.isEmpty else {
            statusMessage = "全部替换：未产生文本改动"
            return
        }

        perform {
            let labelCount = try session.batchSetTranslations(
                updates: plan.updates,
                description: "查找并全部替换"
            )
            statusMessage = "已替换 \(plan.replacementCount) 处匹配（涉及 \(labelCount) 条标号，支持 ⌘Z 单步撤销）"
        }
        refreshSearchMatches(autoJumpToFirst: false)
    }

    // MARK: - Format Checker

    var hasPendingSaveAfterFormatCheck: Bool {
        pendingSaveAfterFormatCheck != nil
    }

    private func interceptWithFormatCheckIfNeeded(
        pageIndex: Int? = nil,
        bypassFormatCheck: Bool,
        onProceed: @escaping () -> Void
    ) -> Bool {
        guard !bypassFormatCheck && settingsStore.checkFormatWhenSave else {
            return false
        }
        let issues = FormatCheckerService.scan(snapshot: snapshot, pageIndex: pageIndex)
        guard !issues.isEmpty else { return false }
        formatCheckerPageIndexFilter = pageIndex
        formatCheckerIssues = issues
        pendingSaveAfterFormatCheck = onProceed
        isShowingFormatChecker = true
        return true
    }

    func runManualFormatCheck() {
        pendingSaveAfterFormatCheck = nil
        formatCheckerPageIndexFilter = nil
        formatCheckerIssues = FormatCheckerService.scan(snapshot: snapshot)
        if formatCheckerIssues.isEmpty {
            statusMessage = "格式检查完成：未发现多余空行或不规范省略号"
        } else {
            isShowingFormatChecker = true
        }
    }

    func refreshFormatCheckerIssues() {
        formatCheckerIssues = FormatCheckerService.scan(
            snapshot: snapshot,
            pageIndex: formatCheckerPageIndexFilter
        )
    }

    func jumpToFormatIssue(_ issue: FormatIssue) {
        if selectedPageIndex != issue.pageIndex {
            selectPage(issue.pageIndex)
        }
        selectLabel(issue.labelIndex, focusEditor: true)
    }

    func fixFormatIssue(_ issue: FormatIssue) {
        guard issue.pageIndex >= 0,
              issue.pageIndex < snapshot.pages.count,
              issue.labelIndex >= 0,
              issue.labelIndex < snapshot.pages[issue.pageIndex].labels.count else {
            refreshFormatCheckerIssues()
            return
        }
        let original = snapshot.pages[issue.pageIndex].labels[issue.labelIndex].effectiveText
        let fixed = FormatCheckerService.autoFixText(original, onlyKind: issue.kind)
        guard fixed != original else {
            refreshFormatCheckerIssues()
            return
        }
        perform {
            try session.setLabelTranslation(
                pageIndex: UInt32(issue.pageIndex),
                labelIndex: UInt32(issue.labelIndex),
                translation: fixed,
                coalesce: false
            )
        }
        refreshFormatCheckerIssues()
    }

    func fixAllFormatIssues() {
        guard !isProofreadSession else { return }
        let updates = FormatCheckerService.buildBatchFixUpdates(
            snapshot: snapshot,
            pageIndex: formatCheckerPageIndexFilter
        )
        guard !updates.isEmpty else {
            refreshFormatCheckerIssues()
            return
        }
        perform {
            let count = try session.batchSetTranslations(updates: updates, description: "格式批量更正")
            statusMessage = "已一键更正 \(count) 条标号的格式问题"
        }
        refreshFormatCheckerIssues()
    }

    func continuePendingSaveAfterFormatCheck() {
        let action = pendingSaveAfterFormatCheck
        pendingSaveAfterFormatCheck = nil
        formatCheckerPageIndexFilter = nil
        isShowingFormatChecker = false
        action?()
    }

    func cancelPendingFormatCheckSave() {
        pendingSaveAfterFormatCheck = nil
        formatCheckerPageIndexFilter = nil
        isShowingFormatChecker = false
    }

    // MARK: - Traditional <-> Simplified Batch Conversion

    func convertAllTranslations(direction: ScriptConversionDirection) async {
        guard !isProofreadSession else { return }
        guard !isConvertingScript else { return }
        let startRevision = snapshot.revision
        var targets: [(pageIndex: Int, labelIndex: Int, text: String)] = []
        for (pIdx, page) in snapshot.pages.enumerated() {
            for (lIdx, label) in page.labels.enumerated() {
                if !label.translation.isEmpty {
                    targets.append((pIdx, lIdx, label.translation))
                }
            }
        }
        guard !targets.isEmpty else {
            statusMessage = "\(direction.displayName)：当前文档无待转换译文"
            return
        }

        isConvertingScript = true
        statusMessage = "正在执行「\(direction.displayName)」…"
        defer { isConvertingScript = false }

        do {
            let api = settingsStore.selectedTranslationAPI
            let creds: (appId: String, secretKey: String) = api == .baiduTranslate
                ? settingsStore.loadBaiduCredentials()
                : (appId: "", secretKey: "")
            let convertedTexts = try await ScriptConversionService.convertBatch(
                texts: targets.map(\.text),
                direction: direction,
                api: api,
                baiduAppId: creds.appId,
                baiduSecretKey: creds.secretKey
            )

            // Guard against concurrent document edits or file switches while remote API was in flight
            guard snapshot.revision == startRevision else {
                statusMessage = "\(direction.displayName)已取消：转换期间文档发生变更，请重试"
                return
            }

            var updates: [TranslationUpdate] = []
            for (target, newText) in zip(targets, convertedTexts) where newText != target.text {
                updates.append(
                    TranslationUpdate(
                        pageIndex: UInt32(target.pageIndex),
                        labelIndex: UInt32(target.labelIndex),
                        translation: newText
                    )
                )
            }
            guard !updates.isEmpty else {
                statusMessage = "\(direction.displayName)完成：无需修改"
                return
            }

            perform {
                let changedCount = try session.batchSetTranslations(
                    updates: updates,
                    description: direction.displayName
                )
                statusMessage = "\(direction.displayName)完成：已更新 \(changedCount) 条标号（支持 ⌘Z 单步撤销）"
            }
        } catch {
            reportError(error)
        }
    }

    // MARK: - Update Checker

    func checkForUpdates(userInitiated: Bool) async {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        if userInitiated {
            statusMessage = "正在检查更新…"
        }
        defer { isCheckingUpdates = false }

        do {
            let result = try await UpdateCheckerService.checkLatestRelease()
            if result.hasUpdate {
                let alert = NSAlert()
                alert.alertStyle = .informational
                alert.messageText = "发现新版本 \(result.latestVersion)"
                alert.informativeText = "当前版本为 \(result.currentVersion)，最新版本 \(result.latestVersion) 已发布。是否前往下载页面查看更新说明？"
                alert.addButton(withTitle: "前往下载页面")
                alert.addButton(withTitle: "7 天后提醒我")
                alert.addButton(withTitle: "关闭")

                switch alert.runModal() {
                case .alertFirstButtonReturn:
                    NSWorkspace.shared.open(result.releaseURL)
                case .alertSecondButtonReturn:
                    settingsStore.lastUpdateNoticeTimestamp = Date().timeIntervalSince1970
                default:
                    break
                }
            } else if userInitiated {
                let alert = NSAlert()
                alert.alertStyle = .informational
                alert.messageText = "当前已是最新版本"
                alert.informativeText = "LabelPlus 当前版本 \(result.currentVersion) 已是最新。"
                alert.addButton(withTitle: "好")
                alert.runModal()
                statusMessage = "当前已是最新版本（\(result.currentVersion)）"
            }
        } catch {
            if userInitiated {
                reportError(error)
            }
        }
    }

    func exportCurrentPageAsLP(bypassFormatCheck: Bool = false) {
        guard !isProofreadSession else { return }
        guard let pageIndex = selectedPageIndex, let page = currentPage else { return }
        if interceptWithFormatCheckIfNeeded(
            pageIndex: pageIndex,
            bypassFormatCheck: bypassFormatCheck,
            onProceed: { [weak self] in
                self?.exportCurrentPageAsLP(bypassFormatCheck: true)
            }
        ) {
            return
        }
        let panel = NSSavePanel()
        let pageStem = (page.name as NSString).deletingPathExtension
        let safeStem = pageStem.isEmpty ? page.name : pageStem
        panel.nameFieldStringValue = "\(safeStem).txt"
        if let dir = imagesDirectoryURL ?? currentFileURL?.deletingLastPathComponent() {
            panel.directoryURL = dir
        }
        panel.title = "导出当前页（\(page.name)）为 LP 文件"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try session.savePageLpText(pageIndex: UInt32(pageIndex), path: url.path)
                statusMessage = "已导出当前页：\(url.lastPathComponent)"
            } catch {
                reportError(error)
            }
        }
    }

    // MARK: - Editing Actions

    func addPage(name: String) {
        perform {
            let idx = try session.addPage(name: name)
            selectedPageIndex = Int(idx)
            selectedLabelIndex = nil
            statusMessage = "已添加页面：\(name)"
        }
    }

    func removeSelectedPage() {
        guard let pageIndex = selectedPageIndex else { return }
        perform {
            try session.removePage(pageIndex: UInt32(pageIndex))
            sessionGeneration &+= 1
            clampSelection()
            statusMessage = "已移除当前页面"
        }
    }

    func addLabel(x: Double, y: Double, categoryIndex: UInt32? = nil, translation: String = "") {
        guard let pageIndex = selectedPageIndex else { return }
        let targetCategory = categoryIndex ?? activeCategoryIndex
        perform {
            let labelIdx = try session.addLabel(
                pageIndex: UInt32(pageIndex),
                x: min(max(x, 0.0), 1.0),
                y: min(max(y, 0.0), 1.0),
                categoryIndex: targetCategory,
                translation: translation
            )
            selectedLabelIndex = Int(labelIdx)
            if workMode == .input || settingsStore.instantTranslate {
                isEditorExpanded = true
                focusEditorTrigger &+= 1
            }
        }
        autoCompleteIfInSingleHiddenProofread(runtimeID: currentLabel?.runtimeId)
    }

    func restoreLabel(at labelIndex: Int) {
        guard let pageIndex = selectedPageIndex, let page = currentPage,
              page.labels.indices.contains(labelIndex), page.labels[labelIndex].isDeleted else { return }
        perform {
            try session.restoreLabel(pageIndex: UInt32(pageIndex), labelIndex: UInt32(labelIndex))
            selectedLabelIndex = labelIndex
        }
    }

    func removeLabel(at labelIndex: Int) {
        guard let page = currentPage, page.labels.indices.contains(labelIndex), !page.labels[labelIndex].isDeleted else { return }
        guard let pageIndex = selectedPageIndex else { return }
        perform {
            try session.removeLabel(pageIndex: UInt32(pageIndex), labelIndex: UInt32(labelIndex))
            sessionGeneration &+= 1
            clampSelection()
        }
    }

    func removeSelectedLabel() {
        guard let labelIndex = selectedLabelIndex else { return }
        removeLabel(at: labelIndex)
    }

    func moveLabel(labelIndex: Int, x: Double, y: Double, coalesce: Bool) {
        guard let page = currentPage, page.labels.indices.contains(labelIndex), !page.labels[labelIndex].isDeleted else { return }
        guard let pageIndex = selectedPageIndex else { return }
        perform {
            try session.moveLabelPosition(
                pageIndex: UInt32(pageIndex),
                labelIndex: UInt32(labelIndex),
                x: min(max(x, 0.0), 1.0),
                y: min(max(y, 0.0), 1.0),
                coalesce: coalesce
            )
        }
        if let page = currentPage, labelIndex >= 0, labelIndex < page.labels.count {
            autoCompleteIfInSingleHiddenProofread(runtimeID: page.labels[labelIndex].runtimeId)
        }
    }

    func reorderLabel(from fromIndex: Int, to toIndex: Int) {
        guard let page = currentPage, page.labels.indices.contains(fromIndex), !page.labels[fromIndex].isDeleted else { return }
        guard let pageIndex = selectedPageIndex, fromIndex != toIndex else { return }
        perform {
            try session.reorderLabel(
                pageIndex: UInt32(pageIndex),
                fromIndex: UInt32(fromIndex),
                toIndex: UInt32(toIndex)
            )
            selectedLabelIndex = toIndex
        }
    }

    func updateSelectedTranslation(_ text: String) {
        guard let pageIndex = selectedPageIndex,
              let labelIndex = selectedLabelIndex,
              currentLabel?.isDeleted == false, currentLabel?.effectiveText != text else { return }

        let now = Date()
        let isSameTarget = lastTranslationEditTarget?.pageIndex == pageIndex
            && lastTranslationEditTarget?.labelIndex == labelIndex
        let withinWindow = lastTranslationEditTime.map {
            now.timeIntervalSince($0) <= translationCoalesceWindow
        } ?? false
        let shouldCoalesce = isSameTarget && withinWindow

        perform(resetTranslationBurst: false) {
            try session.setLabelTranslation(
                pageIndex: UInt32(pageIndex),
                labelIndex: UInt32(labelIndex),
                translation: text,
                coalesce: shouldCoalesce
            )
            lastTranslationEditTarget = (pageIndex, labelIndex)
            lastTranslationEditTime = now
        }
        autoCompleteIfInSingleHiddenProofread(runtimeID: currentLabel?.runtimeId)
    }

    func updateLabelCategory(labelIndex: Int, categoryIndex: UInt32) {
        guard let page = currentPage, page.labels.indices.contains(labelIndex), !page.labels[labelIndex].isDeleted else { return }
        guard let pageIndex = selectedPageIndex else { return }
        perform {
            try session.setLabelCategory(
                pageIndex: UInt32(pageIndex),
                labelIndex: UInt32(labelIndex),
                categoryIndex: categoryIndex
            )
            activeCategoryIndex = categoryIndex
        }
        if let page = currentPage, labelIndex >= 0, labelIndex < page.labels.count {
            autoCompleteIfInSingleHiddenProofread(runtimeID: page.labels[labelIndex].runtimeId)
        }
    }

    func updateSelectedCategory(_ categoryIndex: UInt32) {
        guard let labelIndex = selectedLabelIndex else {
            activeCategoryIndex = categoryIndex
            return
        }
        updateLabelCategory(labelIndex: labelIndex, categoryIndex: categoryIndex)
    }

    func updateComment(_ comment: String) {
        guard snapshot.comment != comment else { return }
        perform {
            try session.setComment(comment: comment)
            statusMessage = "已更新项目注释"
        }
    }

    func addCategory(name: String, colorHex: String? = nil) {
        perform {
            let newIdx = try session.addCategory(name: name, colorHex: colorHex)
            activeCategoryIndex = newIdx
            statusMessage = "已新增分组：\(name)"
        }
    }

    func updateCategory(index: UInt32, name: String, colorHex: String) {
        perform {
            try session.updateCategory(index: index, name: name, colorHex: colorHex)
            statusMessage = "已更新分组：\(name)"
        }
    }

    func removeCategory(index: UInt32) {
        perform {
            try session.removeCategory(index: index)
            if Int(activeCategoryIndex) >= snapshot.categories.count {
                activeCategoryIndex = UInt32(max(0, snapshot.categories.count - 1))
            }
            statusMessage = "已删除分组"
        }
    }

    func undo() {
        guard snapshot.canUndo else { return }
        perform {
            try session.undo()
            clampSelection()
        }
    }

    func redo() {
        guard snapshot.canRedo else { return }
        perform {
            try session.redo()
            clampSelection()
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

    private func resetTranslationCoalescing() {
        lastTranslationEditTarget = nil
        lastTranslationEditTime = nil
    }

    private(set) var snapshotFetchCount: Int = 0
    private(set) var listenerDuplicateSkipCount: Int = 0

    private func fetchAndApplySnapshot(force: Bool = false) {
        snapshotFetchCount += 1
        applySnapshot(session.snapshot(), force: force)
    }

    private func applySnapshot(_ newSnapshot: ProjectSnapshot, force: Bool = false) {
        if !force && snapshot.revision == newSnapshot.revision {
            return
        }
        let pagesChanged = force
            || snapshot.pages.count != newSnapshot.pages.count
            || zip(snapshot.pages, newSnapshot.pages).contains { $0.name != $1.name }

        snapshot = newSnapshot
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

    private func replaceSession(
        _ newSession: DocumentSession,
        fileURL: URL?,
        resetReviewSession: Bool = true
    ) {
        resetTranslationCoalescing()
        markedLabelIDs.removeAll()
        editorSelectionRequest = nil
        currentSearchMatchIndex = nil
        recoveredSuggestedBaseName = nil
        if resetReviewSession {
            if reviewMode.isInProofreadSession {
                persistReviewProgress()
            }
            resetReviewSessionState()
        }
        if let token = listenerToken {
            session.removeListener(token: token)
            listenerToken = nil
        }
        session = newSession
        sessionGeneration &+= 1
        currentFileURL = fileURL
        fetchAndApplySnapshot(force: true)
        selectedPageIndex = snapshot.pages.isEmpty ? nil : 0
        selectedLabelIndex = snapshot.pages.first?.labels.isEmpty == false ? 0 : nil
        activeCategoryIndex = 0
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

    private func perform(resetTranslationBurst: Bool = true, _ action: () throws -> Void) {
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

    private func clampSelection() {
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

    private func reportError(_ error: Error) {
        lastErrorMessage = error.localizedDescription
        statusMessage = "错误：\(error.localizedDescription)"
    }

    private func formatName(_ format: DocumentFormat) -> String {
        switch format {
        case .lpText: return "LP 文本"
        case .meoJson: return "MEO JSON"
        }
    }
}

/// Native AppKit accessory view for the New Translation `NSSavePanel` letting the user pick
/// `.txt` (LP Text) or `.json` (MEO JSON) and auto-syncing the filename extension.
@MainActor
private final class NewTranslationFormatAccessory: NSObject {
    let containerView: NSView
    private let popup: NSPopUpButton
    private weak var panel: NSSavePanel?
    private let formats: [DefaultSaveFormat] = [.lpText, .meoJson]
    private(set) var selectedFormat: DefaultSaveFormat

    init(initialFormat: DefaultSaveFormat, panel: NSSavePanel) {
        self.selectedFormat = initialFormat
        self.panel = panel
        self.containerView = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 42))
        self.popup = NSPopUpButton(frame: NSRect(x: 108, y: 8, width: 220, height: 26), pullsDown: false)
        super.init()

        let label = NSTextField(labelWithString: "保存格式：")
        label.frame = NSRect(x: 16, y: 12, width: 86, height: 18)
        label.alignment = .right

        for fmt in formats {
            popup.addItem(withTitle: fmt.displayName)
        }
        if let idx = formats.firstIndex(of: initialFormat) {
            popup.selectItem(at: idx)
        }
        popup.target = self
        popup.action = #selector(formatChanged(_:))

        containerView.addSubview(label)
        containerView.addSubview(popup)
    }

    @objc private func formatChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard idx >= 0, idx < formats.count else { return }
        selectedFormat = formats[idx]
        guard let panel else { return }
        panel.allowedContentTypes = [selectedFormat == .lpText ? .plainText : .json]
        panel.allowsOtherFileTypes = false
        let ext = selectedFormat == .lpText ? "txt" : "json"
        let currentName = panel.nameFieldStringValue
        let stem = (currentName as NSString).deletingPathExtension
        let safeStem = stem.isEmpty ? "未命名翻译" : stem
        panel.nameFieldStringValue = "\(safeStem).\(ext)"
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        if cleaned.count == 8 {
            let r = Double((value >> 24) & 0xFF) / 255.0
            let g = Double((value >> 16) & 0xFF) / 255.0
            let b = Double((value >> 8) & 0xFF) / 255.0
            let a = Double(value & 0xFF) / 255.0
            self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
        } else {
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            self.init(red: r, green: g, blue: b)
        }
    }

    func toHexString() -> String {
        let nsColor = NSColor(self).usingColorSpace(.sRGB) ?? NSColor.red
        let r = Int(round(nsColor.redComponent * 255))
        let g = Int(round(nsColor.greenComponent * 255))
        let b = Int(round(nsColor.blueComponent * 255))
        return String(format: "%02X%02X%02X", r, g, b)
    }
}
