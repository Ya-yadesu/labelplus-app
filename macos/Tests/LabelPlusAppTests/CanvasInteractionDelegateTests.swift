import AppKit
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import SwiftUI
import XCTest

/// Lightweight test double proving `InteractiveCanvasRepresentable.Coordinator`
/// operates solely against `CanvasInteractionDelegate` without `WorkspaceViewModel`.
@MainActor
private final class StubCanvasInteractionDelegate: CanvasInteractionDelegate {
    var snapshot: ProjectSnapshot
    var currentPage: PageSnapshot? { snapshot.pages.first }
    var currentLabel: LabelSnapshot? {
        guard let idx = selectedLabelIndex,
              let page = currentPage,
              page.labels.indices.contains(idx) else { return nil }
        return page.labels[idx]
    }

    var workMode: WorkMode = .label
    var reviewMode: ReviewSessionMode = .translation
    var selectedLabelIndex: Int?
    var markedLabelIDs: Set<UInt64> = []
    var categoryColorMap: [UInt32: Color] = [0: .red]
    var completedReviewLabelIDs: Set<UInt64> = []
    var currentPageDiff: PageDiffSnapshot?
    var canvasScale: Double = 1.0
    var canvasViewportSize: CGSize = CGSize(width: 800, height: 600)
    var canvasCenterRequest: CanvasCenterRequest?
    let hudState = WorkspaceHUDState()
    let canvasHoverState = CanvasHoverState()

    var selectedCalls: [(index: Int, focusEditor: Bool, centerCanvas: Bool)] = []
    var movedCalls: [(labelIndex: Int, x: Double, y: Double, coalesce: Bool)] = []
    var addedCalls: [(x: Double, y: Double)] = []
    var removedIndices: [Int] = []
    var categoryChanges: [(labelIndex: Int, categoryIndex: UInt32)] = []
    var toggledMarkIDs: [UInt64] = []
    var toggledReviewIDs: [UInt64] = []
    var revertCount: Int = 0
    var selectedDeletedEntries: [(entry: LabelDiffEntry, centerCanvas: Bool)] = []
    var restoredDeletedEntries: [LabelDiffEntry] = []

    init(snapshot: ProjectSnapshot) {
        self.snapshot = snapshot
    }

    func displayNumber(forRawLabelIndex rawIndex: Int, in page: PageSnapshot?) -> Int? {
        guard let targetPage = page ?? currentPage,
              targetPage.labels.indices.contains(rawIndex),
              !targetPage.labels[rawIndex].isDeleted else { return nil }
        return rawIndex + 1
    }

    func isLabelMarked(runtimeID: UInt64) -> Bool {
        markedLabelIDs.contains(runtimeID)
    }

    func isLabelReviewCompleted(runtimeID: UInt64) -> Bool {
        completedReviewLabelIDs.contains(runtimeID)
    }

    func diffEntry(forCandidateLabelIndex idx: Int) -> LabelDiffEntry? {
        currentPageDiff?.entries.first(where: { $0.candidateIndex.map(Int.init) == idx })
    }

    func selectLabel(_ index: Int, focusEditor: Bool, centerCanvas: Bool) {
        selectedLabelIndex = index
        selectedCalls.append((index, focusEditor, centerCanvas))
    }

    func moveLabel(labelIndex: Int, x: Double, y: Double, coalesce: Bool) {
        movedCalls.append((labelIndex, x, y, coalesce))
    }

    func addLabel(x: Double, y: Double, categoryIndex: UInt32?, translation: String) {
        addedCalls.append((x, y))
    }

    func removeLabel(at index: Int) {
        removedIndices.append(index)
    }

    func updateLabelCategory(labelIndex: Int, categoryIndex: UInt32) {
        categoryChanges.append((labelIndex, categoryIndex))
    }

    func toggleMark(label: LabelSnapshot, displayNumber: Int) {
        toggledMarkIDs.append(label.runtimeId)
    }

    func toggleReviewCompleted(runtimeID: UInt64) {
        toggledReviewIDs.append(runtimeID)
    }

    func revertSelectedLabelToReference() {
        revertCount += 1
    }

    func selectDeletedReferenceEntry(_ entry: LabelDiffEntry, centerCanvas: Bool) {
        selectedDeletedEntries.append((entry, centerCanvas))
    }

    func restoreDeletedReferenceLabel(_ entry: LabelDiffEntry) {
        restoredDeletedEntries.append(entry)
    }
}

final class CanvasInteractionDelegateTests: XCTestCase {
    @MainActor
    private func makeFixture() throws -> (
        coordinator: InteractiveCanvasRepresentable.Coordinator,
        stub: StubCanvasInteractionDelegate,
        suiteName: String
    ) {
        let suiteName = "com.labelplus.canvas_delegate.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        let session = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg"],
            defaultFormat: .lpText
        )
        _ = try session.addLabel(pageIndex: 0, x: 0.25, y: 0.50, categoryIndex: 0, translation: "台词一")

        let stub = StubCanvasInteractionDelegate(snapshot: session.snapshot())
        let appearance = DSAppearance.resolve(
            preference: .light,
            systemIsDark: false,
            stageStyle: .default,
            warmPaperEditorEnabled: false,
            listDensity: .standard
        )
        let coordinator = InteractiveCanvasRepresentable.Coordinator(
            delegate: stub,
            settingsStore: store,
            appearance: appearance
        )
        coordinator.currentScale = 1.0
        coordinator.currentMetrics = CanvasLayoutMetrics(
            scaledSize: CGSize(width: 400, height: 400),
            documentSize: CGSize(width: 400, height: 400),
            imageOrigin: .zero
        )
        return (coordinator, stub, suiteName)
    }

    private func cleanupDefaults(_ suiteName: String) {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    @MainActor
    func testPinSelectDragAndCanvasAddForwardToDelegateWithoutWorkspaceViewModel() throws {
        let (coordinator, stub, suiteName) = try makeFixture()
        defer { cleanupDefaults(suiteName) }

        // 1. Selecting a pin in .input mode focuses editor without jumping canvas
        stub.workMode = .input
        coordinator.handlePinSelected(0)
        XCTAssertEqual(stub.selectedCalls.count, 1)
        XCTAssertEqual(stub.selectedCalls[0].index, 0)
        XCTAssertTrue(stub.selectedCalls[0].focusEditor)
        XCTAssertFalse(stub.selectedCalls[0].centerCanvas)

        // 2. Dragging a pin converts document coordinates to normalized [0, 1] space
        coordinator.handlePinDragged(0, documentPoint: CGPoint(x: 300, y: 100), coalesce: true)
        XCTAssertEqual(stub.movedCalls.count, 1)
        XCTAssertEqual(stub.movedCalls[0].labelIndex, 0)
        XCTAssertEqual(stub.movedCalls[0].x, 0.75, accuracy: 0.0001)
        XCTAssertEqual(stub.movedCalls[0].y, 0.25, accuracy: 0.0001)
        XCTAssertTrue(stub.movedCalls[0].coalesce)

        // 3. Single click in .label mode adds a label; single unmodified click in .input mode does not
        stub.workMode = .input
        coordinator.handleCanvasClick(atDocumentPoint: CGPoint(x: 200, y: 200), clickCount: 1, modifiers: [])
        XCTAssertTrue(stub.addedCalls.isEmpty)

        stub.workMode = .label
        coordinator.handleCanvasClick(atDocumentPoint: CGPoint(x: 200, y: 100), clickCount: 1, modifiers: [])
        XCTAssertEqual(stub.addedCalls.count, 1)
        XCTAssertEqual(stub.addedCalls[0].x, 0.50, accuracy: 0.0001)
        XCTAssertEqual(stub.addedCalls[0].y, 0.25, accuracy: 0.0001)
    }

    @MainActor
    func testHoverCoordsAndDeletedGhostClickActionsForwardToDelegate() throws {
        let (coordinator, stub, suiteName) = try makeFixture()
        defer { cleanupDefaults(suiteName) }

        // Hover coordinate updates HUD normalized cursor coords
        coordinator.updateHoverCoords(atDocumentPoint: CGPoint(x: 100, y: 300))
        let coords = try XCTUnwrap(stub.hudState.cursorCoords)
        XCTAssertEqual(coords.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(coords.y, 0.75, accuracy: 0.0001)

        coordinator.updateHoverCoords(atDocumentPoint: nil)
        XCTAssertNil(stub.hudState.cursorCoords)

        // Deleted ghost single-click selects without centering; double-click restores
        let deletedEntry = LabelDiffEntry(
            status: .deleted,
            referenceIndex: 0,
            candidateIndex: nil,
            candidateRuntimeId: nil,
            referenceText: "已删原文",
            candidateText: "",
            textChanged: false,
            positionMoved: false,
            categoryChanged: false,
            referenceX: 0.5,
            referenceY: 0.5,
            referenceCategoryIndex: 0,
            referenceCategoryName: "框内"
        )
        coordinator.handleDeletedGhostSelected(deletedEntry, clickCount: 1)
        XCTAssertEqual(stub.selectedDeletedEntries.count, 1)
        XCTAssertFalse(stub.selectedDeletedEntries[0].centerCanvas)
        XCTAssertTrue(stub.restoredDeletedEntries.isEmpty)

        coordinator.handleDeletedGhostSelected(deletedEntry, clickCount: 2)
        XCTAssertEqual(stub.restoredDeletedEntries.count, 1)
        XCTAssertEqual(stub.restoredDeletedEntries[0].referenceText, "已删原文")
    }
}
