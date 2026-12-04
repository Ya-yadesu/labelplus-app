import AppKit
import Combine
import Foundation
import LabelPlusEngine
import SwiftUI

enum WorkMode: String, CaseIterable {
    case label = "标号模式"
    case input = "输入模式"

    var toggled: WorkMode {
        self == .label ? .input : .label
    }
}

enum ViewMode: String, CaseIterable {
    case index = "顺序浏览"
    case group = "分组浏览"

    var toggled: ViewMode {
        self == .index ? .group : .index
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

@MainActor
final class WorkspaceViewModel: ObservableObject {
    @Published private(set) var snapshot: ProjectSnapshot
    @Published var selectedPageIndex: Int?
    @Published var selectedLabelIndex: Int?
    /// Active category selected in the top GroupBar (used when placing new labels).
    @Published var activeCategoryIndex: UInt32 = 0

    @Published var workMode: WorkMode = .label
    @Published var viewMode: ViewMode = .index
    @Published var canvasScale: Double = 0.8
    @Published var showStatsBar: Bool = true
    @Published var isEditorExpanded: Bool = true

    @Published var cursorCoords: (x: Double, y: Double)?
    @Published var elapsedSeconds: Int = 0
    @Published var focusEditorTrigger: Int = 0

    @Published var currentFileURL: URL?
    @Published var imagesDirectoryURL: URL?
    @Published var lastErrorMessage: String?
    @Published var statusMessage: String = "就绪"

    private var session: DocumentSession
    private var listenerToken: UInt64?
    private var timerCancellable: AnyCancellable?

    init() {
        let initialSession = DocumentSession()
        self.session = initialSession
        self.snapshot = initialSession.snapshot()
        attachListener(to: initialSession)
        seedWelcomeSampleIfEmpty()
        startEditTimer()
    }

    deinit {
        if let token = listenerToken {
            session.removeListener(token: token)
        }
        timerCancellable?.cancel()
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
        let name = currentFileURL?.lastPathComponent ?? "未命名翻译.txt"
        return snapshot.isDirty ? "\(name) * - LabelPlus" : "\(name) - LabelPlus"
    }

    var totalCharCount: Int {
        snapshot.pages.reduce(0) { acc, page in
            acc + page.labels.reduce(0) { labelAcc, label in
                labelAcc + label.effectiveText.filter { !$0.isWhitespace }.count
            }
        }
    }

    var formattedElapsedTime: String {
        let hours = elapsedSeconds / 3600
        let minutes = (elapsedSeconds % 3600) / 60
        let seconds = elapsedSeconds % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
    }

    var localizedUndoDescription: String? {
        snapshot.undoDescription.map(localizeCommandDescription)
    }

    var localizedRedoDescription: String? {
        snapshot.redoDescription.map(localizeCommandDescription)
    }

    private func localizeCommandDescription(_ raw: String) -> String {
        if raw.hasPrefix("Add Category ") {
            return raw.replacingOccurrences(of: "Add Category ", with: "新增分组 ")
        }
        if raw.hasPrefix("Update Category ") {
            return raw.replacingOccurrences(of: "Update Category ", with: "修改分组 ")
        }
        if raw.hasPrefix("Remove Category ") {
            return raw.replacingOccurrences(of: "Remove Category ", with: "删除分组 ")
        }
        if raw.hasPrefix("Add Page ") {
            return raw.replacingOccurrences(of: "Add Page ", with: "新增页面 ")
        }
        if raw.hasPrefix("Rename Page ") {
            return raw.replacingOccurrences(of: "Rename Page ", with: "重命名页面 ")
        }
        if raw.hasPrefix("Remove Page ") {
            return raw.replacingOccurrences(of: "Remove Page ", with: "删除页面 ")
        }
        switch raw {
        case "Edit Comment": return "编辑注释"
        case "Move Page": return "移动页面"
        case "Add Label": return "添加标号"
        case "Remove Label": return "删除标号"
        case "Move Label": return "移动标号"
        case "Edit Translation": return "编辑翻译"
        case "Edit Proofread": return "编辑校对"
        case "Change Label Category": return "修改标号分组"
        case "Reorder Label": return "调整标号序号"
        default: return raw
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
        let candidate = dir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    // MARK: - Mode & Navigation

    func toggleWorkMode() {
        workMode = workMode.toggled
        statusMessage = "切换到：\(workMode.rawValue)"
    }

    func toggleViewMode() {
        viewMode = viewMode.toggled
    }

    func selectPreviousPage() {
        guard !snapshot.pages.isEmpty else { return }
        let current = selectedPageIndex ?? 0
        selectedPageIndex = (current - 1 + snapshot.pages.count) % snapshot.pages.count
        selectedLabelIndex = currentPage?.labels.isEmpty == false ? 0 : nil
    }

    func selectNextPage() {
        guard !snapshot.pages.isEmpty else { return }
        let current = selectedPageIndex ?? 0
        selectedPageIndex = (current + 1) % snapshot.pages.count
        selectedLabelIndex = currentPage?.labels.isEmpty == false ? 0 : nil
    }

    func selectPreviousLabel(crossPage: Bool = false) {
        guard let page = currentPage else { return }
        if let idx = selectedLabelIndex, idx > 0 {
            selectedLabelIndex = idx - 1
            return
        }
        if crossPage {
            selectPreviousPage()
            if let prevPage = currentPage, !prevPage.labels.isEmpty {
                selectedLabelIndex = prevPage.labels.count - 1
            }
        } else if !page.labels.isEmpty {
            selectedLabelIndex = page.labels.count - 1
        }
    }

    func selectNextLabel(crossPage: Bool = false) {
        guard let page = currentPage else { return }
        if let idx = selectedLabelIndex, idx + 1 < page.labels.count {
            selectedLabelIndex = idx + 1
            return
        }
        if crossPage {
            selectNextPage()
            selectedLabelIndex = currentPage?.labels.isEmpty == false ? 0 : nil
        } else if !page.labels.isEmpty {
            selectedLabelIndex = 0
        }
    }

    func selectLabel(_ index: Int, focusEditor: Bool = false) {
        selectedLabelIndex = index
        if let label = currentLabel {
            activeCategoryIndex = label.categoryIndex
        }
        if focusEditor {
            isEditorExpanded = true
            focusEditorTrigger &+= 1
        }
    }

    // MARK: - File Operations

    func newDocument() {
        replaceSession(DocumentSession(), fileURL: nil)
        statusMessage = "已新建空白翻译"
    }

    func openDocumentPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "打开翻译文件（.txt / .json）"
        if panel.runModal() == .OK, let url = panel.url {
            openFile(url: url)
        }
    }

    func openFile(url: URL) {
        do {
            let loaded = try DocumentSession.fromFile(path: url.path)
            replaceSession(loaded, fileURL: url)
            imagesDirectoryURL = url.deletingLastPathComponent()
            elapsedSeconds = 0
            statusMessage = "已打开 \(url.lastPathComponent)（\(formatName(snapshot.sourceFormat))）"
        } catch {
            reportError(error)
        }
    }

    func chooseImagesFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "选择图片所在文件夹"
        if panel.runModal() == .OK, let url = panel.url {
            imagesDirectoryURL = url
            statusMessage = "图片目录：\(url.lastPathComponent)"
        }
    }

    func saveDocument() {
        if let url = currentFileURL {
            saveDocument(to: url, format: snapshot.sourceFormat)
        } else {
            saveDocumentAs(format: .lpText)
        }
    }

    func saveDocumentAs(format: DocumentFormat) {
        let panel = NSSavePanel()
        let ext = format == .lpText ? "txt" : "json"
        let baseName = currentFileURL?.deletingPathExtension().lastPathComponent ?? "translation"
        panel.nameFieldStringValue = "\(baseName).\(ext)"
        panel.title = "导出为 \(formatName(format))"
        if panel.runModal() == .OK, let url = panel.url {
            saveDocument(to: url, format: format)
        }
    }

    func saveDocument(to url: URL, format: DocumentFormat) {
        do {
            try session.saveToFile(path: url.path, format: format)
            currentFileURL = url
            if imagesDirectoryURL == nil {
                imagesDirectoryURL = url.deletingLastPathComponent()
            }
            statusMessage = "已保存 \(url.lastPathComponent)（\(formatName(format))）"
        } catch {
            reportError(error)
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
            if workMode == .input {
                isEditorExpanded = true
                focusEditorTrigger &+= 1
            }
        }
    }

    func removeLabel(at labelIndex: Int) {
        guard let pageIndex = selectedPageIndex else { return }
        perform {
            try session.removeLabel(pageIndex: UInt32(pageIndex), labelIndex: UInt32(labelIndex))
            clampSelection()
        }
    }

    func removeSelectedLabel() {
        guard let labelIndex = selectedLabelIndex else { return }
        removeLabel(at: labelIndex)
    }

    func moveLabel(labelIndex: Int, x: Double, y: Double, coalesce: Bool) {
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
    }

    func reorderLabel(from fromIndex: Int, to toIndex: Int) {
        guard let pageIndex = selectedPageIndex else { return }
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
              currentLabel?.translation != text else { return }
        perform {
            try session.setLabelTranslation(
                pageIndex: UInt32(pageIndex),
                labelIndex: UInt32(labelIndex),
                translation: text,
                coalesce: false
            )
        }
    }

    func updateLabelCategory(labelIndex: Int, categoryIndex: UInt32) {
        guard let pageIndex = selectedPageIndex else { return }
        perform {
            try session.setLabelCategory(
                pageIndex: UInt32(pageIndex),
                labelIndex: UInt32(labelIndex),
                categoryIndex: categoryIndex
            )
            activeCategoryIndex = categoryIndex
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
                self.elapsedSeconds += 1
            }
    }

    private func replaceSession(_ newSession: DocumentSession, fileURL: URL?) {
        if let token = listenerToken {
            session.removeListener(token: token)
            listenerToken = nil
        }
        session = newSession
        currentFileURL = fileURL
        snapshot = newSession.snapshot()
        selectedPageIndex = snapshot.pages.isEmpty ? nil : 0
        selectedLabelIndex = snapshot.pages.first?.labels.isEmpty == false ? 0 : nil
        activeCategoryIndex = 0
        attachListener(to: newSession)
    }

    private func attachListener(to target: DocumentSession) {
        let bridge = EngineEventBridge { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.snapshot = self.session.snapshot()
                self.clampSelection()
            }
        }
        listenerToken = target.addListener(listener: bridge)
    }

    private func perform(_ action: () throws -> Void) {
        do {
            lastErrorMessage = nil
            try action()
            snapshot = session.snapshot()
            clampSelection()
        } catch {
            reportError(error)
        }
    }

    private func clampSelection() {
        if snapshot.pages.isEmpty {
            selectedPageIndex = nil
            selectedLabelIndex = nil
            return
        }
        if let p = selectedPageIndex {
            if p >= snapshot.pages.count {
                selectedPageIndex = snapshot.pages.count - 1
            }
        } else {
            selectedPageIndex = 0
        }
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
        case .sdkJson: return "SDK JSON"
        case .meoJson: return "MEO JSON"
        }
    }

    private func seedWelcomeSampleIfEmpty() {
        guard snapshot.pages.isEmpty else { return }
        do {
            let pageIdx = try session.addPage(name: "001.jpg")
            _ = try session.addLabel(
                pageIndex: pageIdx,
                x: 0.32,
                y: 0.28,
                categoryIndex: 0,
                translation: "示例台词：标号模式下点击画布即可打点，拖动标号可调整位置"
            )
            _ = try session.addLabel(
                pageIndex: pageIdx,
                x: 0.68,
                y: 0.56,
                categoryIndex: 1,
                translation: "框外拟声词示例"
            )
            session.markSaved()
            snapshot = session.snapshot()
            selectedPageIndex = 0
            selectedLabelIndex = 0
            statusMessage = "引擎 v\(engineVersion()) 已就绪（动态库已加载）"
        } catch {
            reportError(error)
        }
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }

    func toHexString() -> String {
        let nsColor = NSColor(self).usingColorSpace(.sRGB) ?? NSColor.red
        let r = Int(round(nsColor.redComponent * 255))
        let g = Int(round(nsColor.greenComponent * 255))
        let b = Int(round(nsColor.blueComponent * 255))
        return String(format: "%02X%02X%02X", r, g, b)
    }
}
