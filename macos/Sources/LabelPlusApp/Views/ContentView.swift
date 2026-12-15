import AppKit
import LabelPlusEngine
import SwiftUI
import UniformTypeIdentifiers

/// Classic LabelPlusFX 2-column HSplitView layout:
/// - Top (optional): Non-blocking inline Search & Replace bar (`⌘F`)
/// - Left: GroupBar + LabelPane Canvas + Scale/Page bar
/// - Right: VSplitView (Label TreeView + Collapsible Translation Editor)
/// - Bottom: Optional StatsBar
struct ContentView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @Binding var isEditingComment: Bool
    var onWorkspaceWindowAttached: (@MainActor (NSWindow) -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme
    @State private var isDropTargeted: Bool = false

    private var palette: ThemePalette {
        viewModel.settingsStore.uiTheme.palette(for: colorScheme)
    }

    var body: some View {
        let p = palette
        VStack(spacing: 0) {
            SearchReplaceBarHost(
                viewModel: viewModel,
                searchState: viewModel.searchState,
                palette: p
            )

            if let pending = viewModel.pendingAmbiguousCompanion {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.orange)
                    Text(
                        pending.matchesReferenceBaseline
                            ? "检测到同名「\(pending.candidateLPURL.lastPathComponent)」内容与原翻译稿一致，已阻止自动绑定与覆盖。请指定独立的配套校对稿 (.txt) 路径。"
                            : "缺少可移植配套记录且目录中已存在同名「\(pending.candidateLPURL.lastPathComponent)」，保存前请先确认或指定配套校对稿 (.txt) 路径。"
                    )
                    .font(.caption)
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                    Spacer()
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
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.12))
                p.horizontalHairline
            }

            HSplitView {
                CanvasWorkspaceView(viewModel: viewModel)
                    .frame(minWidth: 140, idealWidth: 740, maxWidth: .infinity, maxHeight: .infinity)
                    .background(SplitViewAutosaveAnchor(autosaveName: "LabelPlusMainHSplit"))

                LabelTreePanelView(viewModel: viewModel)
                    .frame(minWidth: 160, idealWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if viewModel.settingsStore.showStatsBar {
                p.horizontalHairline
                StatsBarView(viewModel: viewModel, hudState: viewModel.hudState)
            }
        }
        .overlay {
            if isDropTargeted {
                ZStack {
                    Color.accentColor.opacity(0.12)
                    VStack(spacing: 8) {
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(Color.accentColor)
                        Text("松开以打开翻译文件、图片文件夹或添加图片")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text("支持 .txt / .json / .bak、图片文件夹以及常见图片格式")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 18)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    )
                }
                .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
        .background(
            WindowCloseGuard(
                isDirty: viewModel.snapshot.isDirty,
                onWindowAttached: onWorkspaceWindowAttached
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

private struct SearchReplaceBarHost: View {
    let viewModel: WorkspaceViewModel
    @ObservedObject var searchState: SearchReplaceState
    let palette: ThemePalette

    var body: some View {
        if searchState.isShowing {
            SearchReplaceBarView(viewModel: viewModel, searchState: searchState)
            palette.horizontalHairline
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
                    remainingCount: viewModel.pendingImageConflictCount,
                    uiTheme: viewModel.settingsStore.uiTheme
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
    @Environment(\.colorScheme) private var colorScheme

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
        let p = settingsStore.uiTheme.palette(for: colorScheme)
        VStack(alignment: .leading, spacing: 14) {
            ThemeSheetHeader(
                icon: "text.alignleft",
                tint: .accentColor,
                title: "编辑项目注释",
                subtitle: "支持 \\ 转义、右键快捷输入与 ⌘ + 滚轮缩放字号"
            )

            p.horizontalHairline

            MacTextEditor(
                text: $comment,
                targetID: "project-comment-editor",
                fontSize: settingsStore.editorFontSize,
                backgroundColor: p.editorBackgroundNSColor,
                textColor: p.editorTextNSColor,
                textInset: p.editorInset,
                lineSpacing: p.editorLineSpacing,
                ligatureRules: settingsStore.ligatureRules,
                quickInputItems: settingsStore.quickInputItems,
                onAdjustFontSize: { delta in
                    settingsStore.adjustEditorFontSize(delta: delta)
                }
            )
            .frame(width: 460, height: 170)
            .clipShape(RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous)
                    .strokeBorder(p.hairline, lineWidth: 1)
            )

            HStack {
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
        .padding(20)
        .background(p.panelBackground)
    }
}

/// Bridges SwiftUI's hosting `NSWindow` to sync `isDocumentEdited` and intercept
/// window closing when there are unsaved changes without breaking SwiftUI's own delegate.
private struct WindowCloseGuard: NSViewRepresentable {
    var isDirty: Bool
    var onWindowAttached: (@MainActor (NSWindow) -> Void)?
    var onShouldClose: @MainActor () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(onShouldClose: onShouldClose)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            attach(to: view.window, coordinator: context.coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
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
        onWindowAttached?(window)
        window.isDocumentEdited = isDirty
        if window.delegate !== coordinator {
            coordinator.originalDelegate = window.delegate
            window.delegate = coordinator
        }
    }

    final class Coordinator: NSObject, NSWindowDelegate {
        weak var originalDelegate: NSWindowDelegate?
        var onShouldClose: @MainActor () -> Bool

        init(onShouldClose: @escaping @MainActor () -> Bool) {
            self.onShouldClose = onShouldClose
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

/// Attaches a native AppKit `NSSplitView.autosaveName` to the nearest enclosing `NSSplitView`
/// so horizontal and vertical divider ratios persist cleanly across launches.
struct SplitViewAutosaveAnchor: NSViewRepresentable {
    let autosaveName: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            attach(from: view)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            attach(from: nsView)
        }
    }

    @MainActor
    private func attach(from view: NSView) {
        var cursor: NSView? = view.superview
        while let current = cursor {
            if let splitView = current as? NSSplitView {
                let targetName = NSSplitView.AutosaveName(autosaveName)
                if splitView.autosaveName != targetName {
                    splitView.autosaveName = targetName
                }
                return
            }
            cursor = current.superview
        }
    }
}
