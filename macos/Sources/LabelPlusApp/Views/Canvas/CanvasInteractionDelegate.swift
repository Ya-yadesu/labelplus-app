import CoreGraphics
import LabelPlusEngine
import SwiftUI

/// Narrowed interaction and direct-snapshot-read boundary for `InteractiveCanvasRepresentable.Coordinator`.
///
/// Preserves direct reads of FFI snapshots (`ProjectSnapshot`, `PageSnapshot`, `PageDiffSnapshot`)
/// without allocating intermediate DTO copies, while decoupling AppKit canvas pointer/gesture handling
/// from the full `WorkspaceViewModel` surface.
@MainActor
protocol CanvasInteractionDelegate: AnyObject {
    // MARK: - Direct FFI Snapshot & Workspace State Reads

    var snapshot: ProjectSnapshot { get }
    var currentPage: PageSnapshot? { get }
    var currentLabel: LabelSnapshot? { get }
    var workMode: WorkMode { get }
    var reviewMode: ReviewSessionMode { get }
    var isFocusProofreadActive: Bool { get }
    var activeCanvasAnchor: CanvasViewportAnchor { get }
    var isPickingAnchor: Bool { get }
    var isRawImagePreviewActive: Bool { get }
    var selectedLabelIndex: Int? { get set }
    var markedLabelIDs: Set<UInt64> { get }
    var categoryColorMap: [UInt32: Color] { get }
    var completedReviewLabelIDs: Set<UInt64> { get }
    var currentPageDiff: PageDiffSnapshot? { get }
    var canvasScale: Double { get set }
    var canvasViewportSize: CGSize { get set }
    var canvasCenterRequest: CanvasCenterRequest? { get }
    var hudState: WorkspaceHUDState { get }
    var canvasHoverState: CanvasHoverState { get }

    // MARK: - Pure Query Helpers

    func displayNumber(forRawLabelIndex rawIndex: Int, in page: PageSnapshot?) -> Int?
    func isLabelMarked(runtimeID: UInt64) -> Bool
    func isLabelReviewCompleted(runtimeID: UInt64) -> Bool
    func diffEntry(forCandidateLabelIndex idx: Int) -> LabelDiffEntry?

    // MARK: - Canvas Interaction Actions

    func selectLabel(_ index: Int, focusEditor: Bool, centerCanvas: Bool)
    func moveLabel(labelIndex: Int, x: Double, y: Double, coalesce: Bool)
    func addLabel(x: Double, y: Double, categoryIndex: UInt32?, translation: String)
    func removeLabel(at index: Int)
    func updateLabelCategory(labelIndex: Int, categoryIndex: UInt32)
    func toggleMark(label: LabelSnapshot, displayNumber: Int)
    func toggleReviewCompleted(runtimeID: UInt64)
    func revertSelectedLabelToReference()
    func selectDeletedReferenceEntry(_ entry: LabelDiffEntry, centerCanvas: Bool)
    func restoreDeletedReferenceLabel(_ entry: LabelDiffEntry)
}

extension CanvasInteractionDelegate {
    var isFocusProofreadActive: Bool { false }
    var activeCanvasAnchor: CanvasViewportAnchor { .center }
    var isPickingAnchor: Bool { false }
    var isRawImagePreviewActive: Bool { false }

    func addLabel(x: Double, y: Double) {
        addLabel(x: x, y: y, categoryIndex: nil, translation: "")
    }
}

extension WorkspaceViewModel: CanvasInteractionDelegate {}
