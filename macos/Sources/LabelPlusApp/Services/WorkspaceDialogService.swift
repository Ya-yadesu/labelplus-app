import AppKit
import Foundation
import UniformTypeIdentifiers

enum UnsavedChangesDecision: Equatable {
    case save
    case discard
    case cancel
}

enum UpdatePromptDecision: Equatable {
    case download
    case remindLater
    case close
}

enum DialogAlertStyle: Equatable {
    case warning
    case informational
    case critical

    fileprivate var nsAlertStyle: NSAlert.Style {
        switch self {
        case .warning: return .warning
        case .informational: return .informational
        case .critical: return .critical
        }
    }
}

/// Protocol abstracting synchronous modal dialogs and file panels so workspace workflows
/// can be deterministically unit-tested with scriptable stubs without launching AppKit panels.
@MainActor
protocol WorkspaceDialogPresenting {
    func confirmUnsavedChanges(
        actionDescription: String,
        documentName: String
    ) -> UnsavedChangesDecision

    func presentBinaryConfirmation(
        title: String,
        message: String,
        primaryTitle: String,
        secondaryTitle: String,
        style: DialogAlertStyle
    ) -> Bool

    func showInfoAlert(title: String, message: String)

    func presentUpdateAvailable(
        latestVersion: String,
        currentVersion: String
    ) -> UpdatePromptDecision

    func presentNewTranslationDestination(
        initialFormat: DefaultSaveFormat,
        initialDirectory: URL?,
        title: String,
        prompt: String,
        suggestedStem: String?,
        message: String?
    ) -> (rawURL: URL, finalURL: URL, format: DefaultSaveFormat)?

    func presentOpenFile(
        title: String?,
        allowedContentTypes: [UTType]?,
        initialDirectory: URL?
    ) -> URL?

    func presentOpenFiles(
        title: String?,
        prompt: String?,
        allowedContentTypes: [UTType]?,
        initialDirectory: URL?,
        allowsMultipleSelection: Bool
    ) -> [URL]

    func presentDirectoryPicker(
        title: String,
        prompt: String,
        initialDirectory: URL?
    ) -> URL?

    func chooseExternalImages(initialDirectory: URL?) -> [URL]

    func presentSaveFile(
        title: String,
        prompt: String?,
        defaultName: String,
        initialDirectory: URL?,
        allowedContentTypes: [UTType]?,
        message: String?,
        canCreateDirectories: Bool
    ) -> URL?
}

@MainActor
extension WorkspaceDialogPresenting {
    func confirmBinary(
        title: String,
        message: String,
        primaryTitle: String,
        secondaryTitle: String,
        style: DialogAlertStyle = .informational
    ) -> Bool {
        presentBinaryConfirmation(
            title: title,
            message: message,
            primaryTitle: primaryTitle,
            secondaryTitle: secondaryTitle,
            style: style
        )
    }

    func chooseNewTranslationDestination(
        initialFormat: DefaultSaveFormat,
        initialDirectory: URL?,
        title: String = "新建翻译文件",
        prompt: String = "下一步",
        suggestedStem: String? = nil,
        message: String? = nil
    ) -> (rawURL: URL, finalURL: URL, format: DefaultSaveFormat)? {
        presentNewTranslationDestination(
            initialFormat: initialFormat,
            initialDirectory: initialDirectory,
            title: title,
            prompt: prompt,
            suggestedStem: suggestedStem,
            message: message
        )
    }

    func chooseOpenFile(
        title: String? = nil,
        allowedContentTypes: [UTType]? = nil,
        initialDirectory: URL? = nil
    ) -> URL? {
        presentOpenFile(
            title: title,
            allowedContentTypes: allowedContentTypes,
            initialDirectory: initialDirectory
        )
    }

    func chooseOpenFiles(
        title: String? = nil,
        prompt: String? = nil,
        allowedContentTypes: [UTType]? = nil,
        initialDirectory: URL? = nil,
        allowsMultipleSelection: Bool = true
    ) -> [URL] {
        presentOpenFiles(
            title: title,
            prompt: prompt,
            allowedContentTypes: allowedContentTypes,
            initialDirectory: initialDirectory,
            allowsMultipleSelection: allowsMultipleSelection
        )
    }

    func chooseDirectory(
        title: String,
        prompt: String = "选择目录",
        initialDirectory: URL? = nil
    ) -> URL? {
        presentDirectoryPicker(
            title: title,
            prompt: prompt,
            initialDirectory: initialDirectory
        )
    }

    func chooseSaveFile(
        title: String,
        prompt: String? = nil,
        defaultName: String,
        initialDirectory: URL?,
        allowedContentTypes: [UTType]? = nil,
        message: String? = nil,
        canCreateDirectories: Bool = false
    ) -> URL? {
        presentSaveFile(
            title: title,
            prompt: prompt,
            defaultName: defaultName,
            initialDirectory: initialDirectory,
            allowedContentTypes: allowedContentTypes,
            message: message,
            canCreateDirectories: canCreateDirectories
        )
    }
}

/// Default AppKit modal dialog & file panel implementation of `WorkspaceDialogPresenting`.
@MainActor
struct WorkspaceDialogService: WorkspaceDialogPresenting {
    func confirmUnsavedChanges(
        actionDescription: String,
        documentName: String
    ) -> UnsavedChangesDecision {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "当前文档有未保存的修改"
        alert.informativeText = "在\(actionDescription)之前，是否保存对「\(documentName)」的更改？"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "不保存")
        alert.addButton(withTitle: "取消")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .save
        case .alertSecondButtonReturn:
            return .discard
        default:
            return .cancel
        }
    }

    func presentBinaryConfirmation(
        title: String,
        message: String,
        primaryTitle: String,
        secondaryTitle: String,
        style: DialogAlertStyle
    ) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = style.nsAlertStyle
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: primaryTitle)
        alert.addButton(withTitle: secondaryTitle)
        return alert.runModal() == .alertFirstButtonReturn
    }

    func showInfoAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    func presentUpdateAvailable(
        latestVersion: String,
        currentVersion: String
    ) -> UpdatePromptDecision {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "发现新版本 \(latestVersion)"
        alert.informativeText = "当前版本为 \(currentVersion)，最新版本 \(latestVersion) 已发布。是否前往下载页面查看更新说明？"
        alert.addButton(withTitle: "前往下载页面")
        alert.addButton(withTitle: "7 天后提醒我")
        alert.addButton(withTitle: "关闭")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .download
        case .alertSecondButtonReturn:
            return .remindLater
        default:
            return .close
        }
    }

    func presentNewTranslationDestination(
        initialFormat: DefaultSaveFormat,
        initialDirectory: URL?,
        title: String,
        prompt: String,
        suggestedStem: String?,
        message: String?
    ) -> (rawURL: URL, finalURL: URL, format: DefaultSaveFormat)? {
        let panel = NSSavePanel()
        panel.title = title
        panel.prompt = prompt
        if let message {
            panel.message = message
        }
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        if let targetDir = initialDirectory {
            panel.directoryURL = targetDir
        }

        let defaultExt = initialFormat == .lpText ? "txt" : "json"
        let rawStem = suggestedStem?.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderStem = (rawStem?.isEmpty == false ? rawStem : nil)
            ?? initialDirectory?.lastPathComponent
            ?? "未命名翻译"
        panel.nameFieldStringValue = "\(folderStem).\(defaultExt)"
        panel.allowedContentTypes = [initialFormat == .lpText ? .plainText : .json]
        panel.allowsOtherFileTypes = false

        let formatAccessory = NewTranslationFormatAccessory(initialFormat: initialFormat, panel: panel)
        panel.accessoryView = formatAccessory.containerView

        guard panel.runModal() == .OK, let rawURL = panel.url else {
            return nil
        }

        let chosenFormat = formatAccessory.selectedFormat
        let expectedExt = chosenFormat == .lpText ? "txt" : "json"
        let finalURL: URL
        if rawURL.pathExtension.lowercased() == expectedExt {
            finalURL = rawURL
        } else {
            finalURL = rawURL.deletingPathExtension().appendingPathExtension(expectedExt)
        }
        return (rawURL, finalURL, chosenFormat)
    }

    func presentOpenFile(
        title: String?,
        allowedContentTypes: [UTType]?,
        initialDirectory: URL?
    ) -> URL? {
        presentOpenFiles(
            title: title,
            prompt: nil,
            allowedContentTypes: allowedContentTypes,
            initialDirectory: initialDirectory,
            allowsMultipleSelection: false
        ).first
    }

    func presentOpenFiles(
        title: String?,
        prompt: String?,
        allowedContentTypes: [UTType]?,
        initialDirectory: URL?,
        allowsMultipleSelection: Bool
    ) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = allowsMultipleSelection
        if let allowedContentTypes {
            panel.allowedContentTypes = allowedContentTypes
        }
        if let title {
            panel.title = title
        }
        if let prompt {
            panel.prompt = prompt
        }
        if let dir = initialDirectory {
            panel.directoryURL = dir
        }
        return panel.runModal() == .OK ? panel.urls : []
    }

    func presentDirectoryPicker(
        title: String,
        prompt: String,
        initialDirectory: URL?
    ) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = title
        panel.prompt = prompt
        if let dir = initialDirectory {
            panel.directoryURL = dir
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    func chooseExternalImages(initialDirectory: URL?) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.title = "添加外部图片到当前项目"
        panel.prompt = "添加图片"
        if let dir = initialDirectory {
            panel.directoryURL = dir
        }
        return panel.runModal() == .OK ? panel.urls : []
    }

    func presentSaveFile(
        title: String,
        prompt: String?,
        defaultName: String,
        initialDirectory: URL?,
        allowedContentTypes: [UTType]?,
        message: String?,
        canCreateDirectories: Bool
    ) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        if let prompt {
            panel.prompt = prompt
        }
        panel.nameFieldStringValue = defaultName
        if let dir = initialDirectory {
            panel.directoryURL = dir
        }
        if let allowedContentTypes {
            panel.allowedContentTypes = allowedContentTypes
        }
        if let message {
            panel.message = message
        }
        if canCreateDirectories {
            panel.canCreateDirectories = true
        }
        return panel.runModal() == .OK ? panel.url : nil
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
