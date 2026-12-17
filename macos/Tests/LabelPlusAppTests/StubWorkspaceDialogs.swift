import Foundation
@testable import LabelPlusApp
import UniformTypeIdentifiers
import XCTest

/// Scriptable test double for `WorkspaceDialogPresenting` supporting FIFO queued responses,
/// call-order logging, per-method counters, and `XCTFail` on unexpected modal dialogs.
@MainActor
final class StubWorkspaceDialogs: WorkspaceDialogPresenting {
    enum DialogCall: Equatable {
        case confirmUnsavedChanges(actionDescription: String, documentName: String)
        case confirmBinary(title: String, style: DialogAlertStyle)
        case showInfoAlert(title: String)
        case presentUpdateAvailable(latestVersion: String, currentVersion: String)
        case chooseNewTranslationDestination(title: String)
        case chooseOpenFile(title: String?)
        case chooseOpenFiles(title: String?, allowsMultipleSelection: Bool)
        case chooseDirectory(title: String)
        case chooseExternalImages
        case chooseSaveFile(title: String, defaultName: String, canCreateDirectories: Bool)
    }

    var unsavedDecisions: [UnsavedChangesDecision] = []
    var binaryDecisions: [Bool] = []
    var updateDecisions: [UpdatePromptDecision] = []
    var newTranslationResults: [(rawURL: URL, finalURL: URL, format: DefaultSaveFormat)?] = []
    var openFileResults: [URL?] = []
    var openFilesResults: [[URL]] = []
    var directoryResults: [URL?] = []
    var externalImageResults: [[URL]] = []
    var saveFileResults: [URL?] = []

    /// Set to `false` only if a test explicitly allows info alerts without pre-expectation.
    var failOnUnexpectedInfoAlert: Bool = true

    private(set) var callLog: [DialogCall] = []
    private(set) var unsavedConfirmationCount = 0
    private(set) var binaryConfirmationCount = 0
    private(set) var infoAlertCount = 0
    private(set) var updatePromptCount = 0
    private(set) var newTranslationCount = 0
    private(set) var openFileCount = 0
    private(set) var openFilesCount = 0
    private(set) var directoryCount = 0
    private(set) var externalImagesCount = 0
    private(set) var saveFileCount = 0

    func confirmUnsavedChanges(
        actionDescription: String,
        documentName: String
    ) -> UnsavedChangesDecision {
        unsavedConfirmationCount += 1
        callLog.append(.confirmUnsavedChanges(actionDescription: actionDescription, documentName: documentName))
        guard !unsavedDecisions.isEmpty else {
            XCTFail("Unexpected confirmUnsavedChanges dialog: \(actionDescription) / \(documentName)")
            return .cancel
        }
        return unsavedDecisions.removeFirst()
    }

    func presentBinaryConfirmation(
        title: String,
        message: String,
        primaryTitle: String,
        secondaryTitle: String,
        style: DialogAlertStyle
    ) -> Bool {
        binaryConfirmationCount += 1
        callLog.append(.confirmBinary(title: title, style: style))
        guard !binaryDecisions.isEmpty else {
            XCTFail("Unexpected confirmBinary dialog: \(title)")
            return false
        }
        return binaryDecisions.removeFirst()
    }

    func showInfoAlert(title: String, message: String) {
        infoAlertCount += 1
        callLog.append(.showInfoAlert(title: title))
        if failOnUnexpectedInfoAlert {
            XCTFail("Unexpected showInfoAlert dialog: \(title)")
        }
    }

    func presentUpdateAvailable(
        latestVersion: String,
        currentVersion: String
    ) -> UpdatePromptDecision {
        updatePromptCount += 1
        callLog.append(.presentUpdateAvailable(latestVersion: latestVersion, currentVersion: currentVersion))
        guard !updateDecisions.isEmpty else {
            XCTFail("Unexpected presentUpdateAvailable dialog: \(latestVersion)")
            return .close
        }
        return updateDecisions.removeFirst()
    }

    func presentNewTranslationDestination(
        initialFormat: DefaultSaveFormat,
        initialDirectory: URL?,
        title: String,
        prompt: String,
        suggestedStem: String?,
        message: String?
    ) -> (rawURL: URL, finalURL: URL, format: DefaultSaveFormat)? {
        newTranslationCount += 1
        callLog.append(.chooseNewTranslationDestination(title: title))
        guard !newTranslationResults.isEmpty else {
            XCTFail("Unexpected chooseNewTranslationDestination dialog: \(title)")
            return nil
        }
        return newTranslationResults.removeFirst()
    }

    func presentOpenFile(
        title: String?,
        allowedContentTypes: [UTType]?,
        initialDirectory: URL?
    ) -> URL? {
        openFileCount += 1
        callLog.append(.chooseOpenFile(title: title))
        guard !openFileResults.isEmpty else {
            XCTFail("Unexpected chooseOpenFile dialog: \(title ?? "nil")")
            return nil
        }
        return openFileResults.removeFirst()
    }

    func presentOpenFiles(
        title: String?,
        prompt: String?,
        allowedContentTypes: [UTType]?,
        initialDirectory: URL?,
        allowsMultipleSelection: Bool
    ) -> [URL] {
        openFilesCount += 1
        callLog.append(.chooseOpenFiles(title: title, allowsMultipleSelection: allowsMultipleSelection))
        guard !openFilesResults.isEmpty else {
            XCTFail("Unexpected chooseOpenFiles dialog: \(title ?? "nil")")
            return []
        }
        return openFilesResults.removeFirst()
    }

    func presentDirectoryPicker(
        title: String,
        prompt: String,
        initialDirectory: URL?
    ) -> URL? {
        directoryCount += 1
        callLog.append(.chooseDirectory(title: title))
        guard !directoryResults.isEmpty else {
            XCTFail("Unexpected chooseDirectory dialog: \(title)")
            return nil
        }
        return directoryResults.removeFirst()
    }

    func chooseExternalImages(initialDirectory: URL?) -> [URL] {
        externalImagesCount += 1
        callLog.append(.chooseExternalImages)
        guard !externalImageResults.isEmpty else {
            XCTFail("Unexpected chooseExternalImages dialog")
            return []
        }
        return externalImageResults.removeFirst()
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
        saveFileCount += 1
        callLog.append(
            .chooseSaveFile(
                title: title,
                defaultName: defaultName,
                canCreateDirectories: canCreateDirectories
            )
        )
        guard !saveFileResults.isEmpty else {
            XCTFail("Unexpected chooseSaveFile dialog: \(title)")
            return nil
        }
        return saveFileResults.removeFirst()
    }
}
