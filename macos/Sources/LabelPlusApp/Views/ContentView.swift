import AppKit
import LabelPlusEngine
import SwiftUI
import UniformTypeIdentifiers

/// Main macOS native workspace window (D3, D4):
/// - Top: Unified macOS Window Toolbar (filename leading next to traffic lights, global tools in titlebar)
/// - Optional safety banner (ambiguous companion .txt conflict — never truncated/hidden)
/// - Main Split: [Collapsible Page Thumbnail Sidebar (default hidden)] | [Edge-to-Edge Canvas] | [Collapsible Right Panel (with inline Search drawer in Editor) + Right Footer StatsBar]
struct ContentView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var layoutState: WorkspaceLayoutState
    @Binding var isEditingComment: Bool
    var onWorkspaceWindowAttached: (@MainActor (NSWindow) -> Void)? = nil
    @Environment(\.dsAppearance) private var ds
    @State private var isDropTargeted: Bool = false
    @State private var isShowingProofreadTargetsPopover: Bool = false

    private var windowSubtitle: String {
        let totalPages = viewModel.snapshot.pages.count
        guard totalPages > 0 else { return "" }
        let current = (viewModel.selectedPageIndex ?? 0) + 1
        var parts = ["\(current) / \(totalPages)"]
        if let page = viewModel.currentPage {
            parts.append(page.name)
        }
        if viewModel.isProofreadSession {
            parts.append(viewModel.settingsStore.t("canvas.blank.recent.proofread_badge"))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            if let pending = viewModel.pendingAmbiguousCompanion {
                ambiguousCompanionBanner(pending)
                DSSeparator(.horizontal, weight: .subtle)
            }

            if viewModel.isFocusProofreadActive {
                FocusProofreadWorkspace(
                    viewModel: viewModel,
                    layoutState: layoutState
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let isProofreadDual = viewModel.reviewMode == .proofreadDual
                ProportionalWorkspaceSplitView(
                    isSidebarVisible: layoutState.isThumbnailSidebarVisible,
                    isRightPanelVisible: layoutState.isRightPanelVisible,
                    rightRatio: layoutState.activeRightRatio(isProofreadDual: isProofreadDual),
                    defaultRightRatio: layoutState.defaultRightRatio(isProofreadDual: isProofreadDual),
                    onCommitRightRatio: { newRatio in
                        layoutState.setActiveRightRatio(newRatio, isProofreadDual: isProofreadDual)
                    },
                    sidebar: {
                        PageThumbnailSidebarView(
                            viewModel: viewModel,
                            layoutState: layoutState
                        )
                    },
                    canvas: {
                        CanvasWorkspaceView(
                            viewModel: viewModel,
                            layoutState: layoutState
                        )
                    },
                    rightPanel: {
                        LabelTreePanelView(
                            viewModel: viewModel,
                            layoutState: layoutState
                        )
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay {
            if isDropTargeted {
                ZStack {
                    DS.Colors.accent.opacity(0.10)
                    DSFloatingSurface(cornerRadius: DS.Radius.lg) {
                        VStack(spacing: DS.Spacing.sm) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.system(size: 34, weight: .light))
                                .foregroundStyle(DS.Colors.accent)
                            Text("松开以打开翻译文件、图片文件夹或添加图片")
                                .font(DS.Typography.sheetTitle)
                                .foregroundStyle(DS.Colors.textPrimary)
                            Text("支持 .txt / .json / .bak、图片文件夹以及常见图片格式")
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Colors.textSecondary)
                        }
                        .padding(.horizontal, DS.Spacing.xxl)
                        .padding(.vertical, DS.Spacing.xl)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                            .strokeBorder(DS.Colors.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    )
                }
                .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
        .background(
            SearchPanelVisibilityObserver(
                viewModel: viewModel,
                layoutState: layoutState,
                searchState: viewModel.searchState
            )
        )
        .background(
            WindowCloseGuard(
                isDirty: viewModel.snapshot.isDirty,
                onWindowAttached: onWorkspaceWindowAttached,
                onFullScreenChanged: { isFullScreen in
                    if viewModel.viewportState.isWindowFullScreen != isFullScreen {
                        viewModel.viewportState.isWindowFullScreen = isFullScreen
                    }
                }
            ) {
                guard viewModel.confirmDiscardUnsavedChanges(actionDescription: "关闭窗口") else {
                    return false
                }
                if viewModel.snapshot.isDirty {
                    viewModel.discardChangesAndReset()
                }
                return true
            }
        )
        .navigationTitle(viewModel.windowTitle)
        .navigationSubtitle(windowSubtitle)
        .toolbar {
            WorkspaceToolbarContent(
                viewModel: viewModel,
                layoutState: layoutState,
                isShowingProofreadTargetsPopover: $isShowingProofreadTargetsPopover
            )
        }
        .sheet(isPresented: $isEditingComment) {
            CommentEditorSheet(
                initialComment: viewModel.snapshot.comment,
                settingsStore: viewModel.settingsStore
            ) { updated in
                viewModel.updateComment(updated)
            }
        }
        .modifier(
            WorkspaceSheetsHostModifier(
                viewModel: viewModel,
                sheetRouter: viewModel.sheetRouter
            )
        )
        .onAppear {
            viewModel.performStartupTasksIfNeeded()
        }
    }

    private func ambiguousCompanionBanner(_ pending: AmbiguousProofreadCompanion) -> some View {
        HStack(spacing: DS.Spacing.sm + 2) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(DS.Colors.warning)
            Text(
                pending.matchesReferenceBaseline
                    ? "检测到同名「\(pending.candidateLPURL.lastPathComponent)」内容与原翻译稿一致，已阻止自动绑定与覆盖。请指定独立的配套校对稿 (.txt) 路径。"
                    : "缺少可移植配套记录且目录中已存在同名「\(pending.candidateLPURL.lastPathComponent)」，保存前请先确认或指定配套校对稿 (.txt) 路径。"
            )
            .font(DS.Typography.caption)
            .foregroundStyle(DS.Colors.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DS.Spacing.sm)
            if !pending.matchesReferenceBaseline {
                Button("确认使用该同名 .txt") {
                    _ = viewModel.confirmAmbiguousCompanionLP()
                }
                .controlSize(.small)
            }
            Button("指定配套校对稿路径…") {
                viewModel.presentRetargetProofreadCompanionLPPanel()
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.sm)
        .background(DS.Colors.warning.opacity(ds.isDark ? 0.16 : 0.11))
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !matching.isEmpty else { return false }

        let collector = DroppedFileURLCollector(expectedCount: matching.count) { urls in
            viewModel.handleDroppedFileURLs(urls)
        }
        for provider in matching {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL = Self.extractFileURL(from: item)
                Task { @MainActor in
                    collector.record(resolvedURL)
                }
            }
        }
        return true
    }

    private nonisolated static func extractFileURL(from item: NSSecureCoding?) -> URL? {
        if let url = item as? URL {
            return url
        }
        if let nsURL = item as? NSURL {
            return nsURL as URL
        }
        if let data = item as? Data {
            if let url = URL(dataRepresentation: data, relativeTo: nil) {
                return url
            }
            if let str = String(data: data, encoding: .utf8) {
                return URL(string: str.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        if let str = item as? String {
            return URL(string: str.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }
}

/// Lightweight observer ensuring `⌘F` automatically reveals the right workspace panel
/// and unfolds the editor area without forcing `ContentView` to redraw on search keystrokes.
private struct SearchPanelVisibilityObserver: View {
    let viewModel: WorkspaceViewModel
    let layoutState: WorkspaceLayoutState
    @ObservedObject var searchState: SearchReplaceState

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: searchState.isShowing) { isShowing in
                if isShowing {
                    revealEditorForSearch()
                } else {
                    collapseAutoOpenedFocusPanelIfNeeded()
                }
            }
            .onChange(of: searchState.focusTrigger) { _ in
                guard searchState.isShowing else { return }
                revealEditorForSearch()
            }
    }

    private func revealEditorForSearch() {
        if viewModel.isFocusProofreadActive {
            if !layoutState.isFocusRightDrawerVisible {
                layoutState.focusRightDrawerOpenedBySearch = true
                layoutState.isFocusRightDrawerVisible = true
            }
            return
        }
        if !layoutState.isRightPanelVisible {
            layoutState.isRightPanelVisible = true
        }
        if !viewModel.isEditorExpanded {
            viewModel.isEditorExpanded = true
        }
    }

    private func collapseAutoOpenedFocusPanelIfNeeded() {
        guard layoutState.focusRightDrawerOpenedBySearch else { return }
        layoutState.focusRightDrawerOpenedBySearch = false
        if viewModel.isFocusProofreadActive {
            layoutState.isFocusRightDrawerVisible = false
        }
    }
}

private struct WorkspaceSheetsHostModifier: ViewModifier {
    let viewModel: WorkspaceViewModel
    @ObservedObject var sheetRouter: WorkspaceSheetRouter

    func body(content: Content) -> some View {
        content
            .alert("操作失败", isPresented: Binding(
                get: { sheetRouter.lastErrorMessage != nil },
                set: { if !$0 { sheetRouter.lastErrorMessage = nil } }
            )) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(sheetRouter.lastErrorMessage ?? "")
            }
            .sheet(isPresented: $sheetRouter.isShowingFormatChecker) {
                FormatCheckerSheet(viewModel: viewModel, sheetRouter: sheetRouter)
            }
            .sheet(item: $sheetRouter.projectPicturesSheetMode) { mode in
                ProjectPicturesSheet(mode: mode, viewModel: viewModel)
            }
            .sheet(item: $sheetRouter.activeImageConflict) { conflict in
                ImageConflictResolutionSheet(
                    conflict: conflict,
                    remainingCount: viewModel.pendingImageConflictCount
                ) { choice in
                    viewModel.resolveActiveImageConflict(choice)
                }
            }
            .sheet(isPresented: $sheetRouter.isShowingPictureRemapSheet) {
                PictureRemapSheet(viewModel: viewModel)
            }
            .sheet(isPresented: $sheetRouter.isShowingEnterProofreadSheet) {
                EnterProofreadSheet(viewModel: viewModel)
            }
            .sheet(isPresented: Binding(
                get: { sheetRouter.activeReconcileReport != nil },
                set: { if !$0 { sheetRouter.activeReconcileReport = nil } }
            )) {
                if let report = sheetRouter.activeReconcileReport {
                    ReconcileSheet(report: report, viewModel: viewModel)
                }
            }
            .sheet(isPresented: $sheetRouter.isShowingMultiMergeSheet) {
                MultiTranslationMergeSheet(
                    viewModel: viewModel,
                    initialDirectory: sheetRouter.multiMergeInitialDirectory,
                    initialFiles: sheetRouter.multiMergeInitialFiles
                )
            }
    }
}

@MainActor
private final class DroppedFileURLCollector {
    private var remaining: Int
    private var urls: [URL] = []
    private let onComplete: @MainActor ([URL]) -> Void

    init(expectedCount: Int, onComplete: @escaping @MainActor ([URL]) -> Void) {
        self.remaining = expectedCount
        self.onComplete = onComplete
    }

    func record(_ url: URL?) {
        if let url {
            urls.append(url)
        }
        remaining -= 1
        if remaining == 0 {
            onComplete(urls)
        }
    }
}

private struct CommentEditorSheet: View {
    @State var comment: String
    @ObservedObject var settingsStore: AppSettingsStore
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsAppearance) private var ds

    init(
        initialComment: String,
        settingsStore: AppSettingsStore,
        onSave: @escaping (String) -> Void
    ) {
        self._comment = State(initialValue: initialComment)
        self.settingsStore = settingsStore
        self.onSave = onSave
    }

    var body: some View {
        DSSheetLayout(
            title: "编辑项目注释",
            subtitle: "支持 \\ 转义、右键快捷输入与 ⌘ + 滚轮缩放字号",
            widthTier: .medium
        ) {
            MacTextEditor(
                text: $comment,
                targetID: "project-comment-editor",
                fontSize: settingsStore.editorFontSize,
                backgroundColor: ds.editorBackgroundNSColor,
                textColor: ds.editorTextNSColor,
                textInset: DS.Metrics.editorInset,
                lineSpacing: DS.ContentTypography.editorLineSpacing(for: settingsStore.editorFontSize),
                ligatureRules: settingsStore.ligatureRules,
                quickInputPhrases: settingsStore.quickInputPhrases,
                onAdjustFontSize: { delta in
                    settingsStore.adjustEditorFontSize(delta: delta)
                }
            )
            .frame(height: 180)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
            )
        } footer: {
            Spacer()
            Button("取消") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            Button("保存") {
                onSave(comment)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
    }
}

/// Bridges SwiftUI's hosting `NSWindow` to sync `isDocumentEdited`, auto-hide toolbar in native
/// full-screen mode, track full-screen transitions, and intercept window closing when there are
/// unsaved changes without breaking SwiftUI's own delegate.
private struct WindowCloseGuard: NSViewRepresentable {
    var isDirty: Bool
    var onWindowAttached: (@MainActor (NSWindow) -> Void)?
    var onFullScreenChanged: (@MainActor (Bool) -> Void)?
    var onShouldClose: @MainActor () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onFullScreenChanged: onFullScreenChanged,
            onShouldClose: onShouldClose
        )
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            attach(to: view.window, coordinator: context.coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onFullScreenChanged = onFullScreenChanged
        context.coordinator.onShouldClose = onShouldClose
        DispatchQueue.main.async {
            attach(to: nsView.window, coordinator: context.coordinator)
        }
    }

    @MainActor
    private func attach(to window: NSWindow?, coordinator: Coordinator) {
        guard let window else { return }
        if window.frameAutosaveName.isEmpty {
            window.setFrameAutosaveName("LabelPlusMainWorkspaceWindow")
        }
        if window.toolbarStyle != .unified {
            window.toolbarStyle = .unified
        }
        window.titlebarSeparatorStyle = .automatic
        onWindowAttached?(window)
        onFullScreenChanged?(window.styleMask.contains(.fullScreen))
        window.isDocumentEdited = isDirty
        if window.delegate !== coordinator {
            coordinator.originalDelegate = window.delegate
            window.delegate = coordinator
        }
    }

    final class Coordinator: NSObject, NSWindowDelegate {
        weak var originalDelegate: NSWindowDelegate?
        var onFullScreenChanged: (@MainActor (Bool) -> Void)?
        var onShouldClose: @MainActor () -> Bool

        init(
            onFullScreenChanged: (@MainActor (Bool) -> Void)?,
            onShouldClose: @escaping @MainActor () -> Bool
        ) {
            self.onFullScreenChanged = onFullScreenChanged
            self.onShouldClose = onShouldClose
        }

        func window(
            _ window: NSWindow,
            willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions
        ) -> NSApplication.PresentationOptions {
            var options = originalDelegate?.window?(window, willUseFullScreenPresentationOptions: proposedOptions)
                ?? proposedOptions
            options.insert(.fullScreen)
            options.insert(.autoHideMenuBar)
            options.insert(.autoHideToolbar)
            return options
        }

        func windowWillEnterFullScreen(_ notification: Notification) {
            MainActor.assumeIsolated {
                onFullScreenChanged?(true)
            }
            originalDelegate?.windowWillEnterFullScreen?(notification)
        }

        func windowDidEnterFullScreen(_ notification: Notification) {
            MainActor.assumeIsolated {
                onFullScreenChanged?(true)
            }
            originalDelegate?.windowDidEnterFullScreen?(notification)
        }

        func windowWillExitFullScreen(_ notification: Notification) {
            MainActor.assumeIsolated {
                onFullScreenChanged?(false)
            }
            originalDelegate?.windowWillExitFullScreen?(notification)
        }

        func windowDidExitFullScreen(_ notification: Notification) {
            MainActor.assumeIsolated {
                onFullScreenChanged?(false)
            }
            originalDelegate?.windowDidExitFullScreen?(notification)
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            let allowClose = MainActor.assumeIsolated {
                onShouldClose()
            }
            guard allowClose else { return false }
            return originalDelegate?.windowShouldClose?(sender) ?? true
        }

        override func responds(to aSelector: Selector!) -> Bool {
            if super.responds(to: aSelector) {
                return true
            }
            return originalDelegate?.responds(to: aSelector) ?? false
        }

        override func forwardingTarget(for aSelector: Selector!) -> Any? {
            if let original = originalDelegate, original.responds(to: aSelector) {
                return original
            }
            return super.forwardingTarget(for: aSelector)
        }
    }
}
