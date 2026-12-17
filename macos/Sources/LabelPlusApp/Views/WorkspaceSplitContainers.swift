import AppKit
import SwiftUI

// MARK: - Pure Proportional Split Layout Math (Unit-Testable)

struct HorizontalWorkspaceLayout: Equatable {
    let sidebarWidth: CGFloat
    let sidebarContentWidth: CGFloat
    let leftDividerWidth: CGFloat
    let canvasWidth: CGFloat
    let rightDividerWidth: CGFloat
    let rightPanelWidth: CGFloat
    let rightPanelContentWidth: CGFloat
    let mainAreaWidth: CGFloat
}

struct VerticalEditorLayout: Equatable {
    let topHeight: CGFloat
    let dividerHeight: CGFloat
    let editorTotalHeight: CGFloat
    let editorBodyHeight: CGFloat
    let editorTargetBodyHeight: CGFloat
}

enum WorkspaceSplitMath {
    static func computeHorizontalLayout(
        totalWidth: CGFloat,
        sidebarTargetWidth: CGFloat = DS.Metrics.sidebarIdealWidth,
        sidebarProgress: CGFloat,
        rightPanelProgress: CGFloat,
        rightRatio: Double,
        minCanvasWidth: CGFloat = 260,
        minRightWidth: CGFloat = DS.Metrics.rightPanelMinWidth
    ) -> HorizontalWorkspaceLayout {
        let safeTotal = max(totalWidth, 320)
        let sp = min(max(sidebarProgress, 0), 1)
        let rp = min(max(rightPanelProgress, 0), 1)

        // Cap sidebar width gently on narrow windows so main workspace stays usable.
        let effectiveSidebarTarget = min(sidebarTargetWidth, max(DS.Metrics.sidebarMinWidth, safeTotal * 0.24))
        let sidebarWidth = effectiveSidebarTarget * sp
        let leftDividerWidth: CGFloat = sp > 0.001 ? 1 : 0

        // Main area shrinks smoothly as the left sidebar opens; Canvas and Right Panel
        // share `mainAreaWidth` proportionally so both keep their exact display ratio.
        let mainAreaWidth = max(safeTotal - sidebarWidth - leftDividerWidth, 1)
        let rightDividerWidth: CGFloat = rp > 0.001 ? 1 : 0
        let usableMain = max(mainAreaWidth - rightDividerWidth, 1)

        let clampedRatio = CGFloat(WorkspaceLayoutState.clampRightRatio(rightRatio))
        let effectiveMinRight = min(minRightWidth, usableMain * 0.48)
        let effectiveMinCanvas = min(minCanvasWidth, usableMain * 0.48)
        let maxRight = max(usableMain - effectiveMinCanvas, effectiveMinRight)

        let targetRightWidth = min(max(usableMain * clampedRatio, effectiveMinRight), maxRight)
        let rightPanelWidth = targetRightWidth * rp
        let canvasWidth = max(mainAreaWidth - rightPanelWidth - rightDividerWidth, 1)

        return HorizontalWorkspaceLayout(
            sidebarWidth: sidebarWidth,
            sidebarContentWidth: effectiveSidebarTarget,
            leftDividerWidth: leftDividerWidth,
            canvasWidth: canvasWidth,
            rightDividerWidth: rightDividerWidth,
            rightPanelWidth: rightPanelWidth,
            rightPanelContentWidth: targetRightWidth,
            mainAreaWidth: mainAreaWidth
        )
    }

    static func computeVerticalLayout(
        totalHeight: CGFloat,
        editorHeaderHeight: CGFloat = DS.Metrics.subBarHeight,
        editorExpandProgress: CGFloat,
        editorHeightRatio: Double,
        minTopHeight: CGFloat = 120,
        minEditorBodyHeight: CGFloat = 78
    ) -> VerticalEditorLayout {
        let safeTotal = max(totalHeight, editorHeaderHeight + 80)
        let ep = min(max(editorExpandProgress, 0), 1)
        let dividerHeight: CGFloat = 1

        let maxEditorTotal = max(safeTotal - minTopHeight - dividerHeight, editorHeaderHeight)
        let minEditorTotal = min(editorHeaderHeight + minEditorBodyHeight, maxEditorTotal)
        let clampedRatio = CGFloat(WorkspaceLayoutState.clampEditorRatio(editorHeightRatio))
        let targetEditorTotal = min(max(safeTotal * clampedRatio, minEditorTotal), maxEditorTotal)
        let targetBodyHeight = max(targetEditorTotal - editorHeaderHeight, 0)

        let currentBodyHeight = targetBodyHeight * ep
        let editorTotalHeight = editorHeaderHeight + currentBodyHeight
        let topHeight = max(safeTotal - editorTotalHeight - dividerHeight, 1)

        return VerticalEditorLayout(
            topHeight: topHeight,
            dividerHeight: dividerHeight,
            editorTotalHeight: editorTotalHeight,
            editorBodyHeight: currentBodyHeight,
            editorTargetBodyHeight: targetBodyHeight
        )
    }
}

// MARK: - Animatable Horizontal Proportional Workspace Container

/// Drives smooth frame-by-frame horizontal animations for:
/// 1. Left thumbnail sidebar expand/collapse (proportionally scaling Canvas + Right Panel together)
/// 2. Right workspace panel hide/restore (preserving exact remembered ratio across window resizes)
/// 3. Interactive drag-to-resize divider between Canvas and Right Panel (with double-click reset)
struct ProportionalWorkspaceSplitView<Sidebar: View, Canvas: View, RightPanel: View>: View {
    let isSidebarVisible: Bool
    let isRightPanelVisible: Bool
    let rightRatio: Double
    let defaultRightRatio: Double
    let onCommitRightRatio: (Double) -> Void
    @ViewBuilder let sidebar: () -> Sidebar
    @ViewBuilder let canvas: () -> Canvas
    @ViewBuilder let rightPanel: () -> RightPanel

    @Environment(\.dsAppearance) private var ds

    private var transitionAnimation: Animation? {
        ds.reduceMotion ? nil : .easeInOut(duration: 0.22)
    }

    var body: some View {
        Color.clear
            .modifier(
                ProportionalWorkspaceAnimatableLayout(
                    sidebarProgress: isSidebarVisible ? 1 : 0,
                    rightPanelProgress: isRightPanelVisible ? 1 : 0,
                    rightRatio: rightRatio,
                    defaultRightRatio: defaultRightRatio,
                    onCommitRightRatio: onCommitRightRatio,
                    sidebar: sidebar,
                    canvas: canvas,
                    rightPanel: rightPanel
                )
            )
            .animation(transitionAnimation, value: isSidebarVisible)
            .animation(transitionAnimation, value: isRightPanelVisible)
    }
}

private struct ProportionalWorkspaceAnimatableLayout<Sidebar: View, Canvas: View, RightPanel: View>: AnimatableModifier {
    var sidebarProgress: CGFloat
    var rightPanelProgress: CGFloat
    let rightRatio: Double
    let defaultRightRatio: Double
    let onCommitRightRatio: (Double) -> Void
    @ViewBuilder let sidebar: () -> Sidebar
    @ViewBuilder let canvas: () -> Canvas
    @ViewBuilder let rightPanel: () -> RightPanel

    @Environment(\.dsAppearance) private var ds
    @State private var liveDragRatio: Double?
    @State private var dragStartRatio: Double?
    @State private var isHoveringDivider = false
    @State private var isDraggingDivider = false

    private var coordSpaceName: String { "LabelPlusMainProportionalSplitSpace" }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(sidebarProgress, rightPanelProgress) }
        set {
            sidebarProgress = newValue.first
            rightPanelProgress = newValue.second
        }
    }

    private var activeRatio: Double {
        liveDragRatio ?? rightRatio
    }

    func body(content: Content) -> some View {
        GeometryReader { geo in
            let layout = WorkspaceSplitMath.computeHorizontalLayout(
                totalWidth: geo.size.width,
                sidebarProgress: sidebarProgress,
                rightPanelProgress: rightPanelProgress,
                rightRatio: activeRatio
            )

            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    // 1. Left Thumbnail Sidebar (slides cleanly from left edge without squishing content)
                    if layout.sidebarWidth > 0.5 {
                        sidebar()
                            .frame(width: layout.sidebarContentWidth, height: geo.size.height)
                            .frame(width: layout.sidebarWidth, height: geo.size.height, alignment: .trailing)
                            .clipped()
                            .allowsHitTesting(sidebarProgress > 0.5)
                    }

                    if layout.leftDividerWidth > 0 {
                        DSSeparator(.vertical, weight: .panel)
                    }

                    // 2. Center Canvas (scales proportionally with Right Panel when Sidebar opens/closes)
                    canvas()
                        .frame(width: layout.canvasWidth, height: geo.size.height)

                    if layout.rightDividerWidth > 0 {
                        Rectangle()
                            .fill((isHoveringDivider || isDraggingDivider) ? DS.Colors.accent.opacity(0.75) : ds.panelSeparator)
                            .frame(width: 1, height: geo.size.height)
                    }

                    // 3. Right Workspace Panel (slides smoothly off/on right edge, keeps exact content width)
                    if layout.rightPanelWidth > 0.5 {
                        rightPanel()
                            .frame(width: layout.rightPanelContentWidth, height: geo.size.height)
                            .frame(width: layout.rightPanelWidth, height: geo.size.height, alignment: .leading)
                            .clipped()
                            .allowsHitTesting(rightPanelProgress > 0.5)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)

                // Draggable resize handle overlaid on the Canvas | Right Panel seam
                if rightPanelProgress > 0.95 {
                    let dividerX = layout.sidebarWidth + layout.leftDividerWidth + layout.canvasWidth
                    let handleWidth: CGFloat = 9
                    ZStack {
                        if isHoveringDivider || isDraggingDivider {
                            Rectangle()
                                .fill(DS.Colors.accent.opacity(0.75))
                                .frame(width: 2)
                        }
                        SplitCursorHelperView(axis: .horizontal)
                    }
                    .frame(width: handleWidth, height: geo.size.height)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        isHoveringDivider = hovering
                    }
                    .onTapGesture(count: 2) {
                        withAnimation(ds.fastAnimation) {
                            liveDragRatio = nil
                            onCommitRightRatio(defaultRightRatio)
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(coordSpaceName))
                            .onChanged { value in
                                if dragStartRatio == nil {
                                    dragStartRatio = activeRatio
                                    isDraggingDivider = true
                                }
                                let base = dragStartRatio ?? rightRatio
                                let usableMain = max(layout.mainAreaWidth - 1, 200)
                                let delta = Double(-value.translation.width / usableMain)
                                liveDragRatio = WorkspaceLayoutState.clampRightRatio(base + delta)
                            }
                            .onEnded { _ in
                                if let committed = liveDragRatio {
                                    onCommitRightRatio(committed)
                                }
                                liveDragRatio = nil
                                dragStartRatio = nil
                                isDraggingDivider = false
                            }
                    )
                    .offset(x: dividerX + 0.5 - handleWidth * 0.5, y: 0)
                    .zIndex(10)
                }
            }
            .coordinateSpace(name: coordSpaceName)
        }
    }
}

// MARK: - Animatable Vertical Split Container (Label List + Collapsible Editor)

/// Smoothly animates bottom editor collapse/expand down to the 32pt header bar and back up,
/// with an interactive drag-to-resize horizontal divider (double-click to reset).
struct AnimatedVerticalSplitView<TopContent: View, EditorHeader: View, EditorBody: View>: View {
    let isEditorExpanded: Bool
    let editorHeightRatio: Double
    let defaultEditorHeightRatio: Double
    let onCommitEditorHeightRatio: (Double) -> Void
    @ViewBuilder let topContent: () -> TopContent
    @ViewBuilder let editorHeader: () -> EditorHeader
    @ViewBuilder let editorBody: () -> EditorBody

    @Environment(\.dsAppearance) private var ds

    private var transitionAnimation: Animation? {
        ds.reduceMotion ? nil : .easeInOut(duration: 0.20)
    }

    var body: some View {
        Color.clear
            .modifier(
                VerticalEditorAnimatableLayout(
                    editorExpandProgress: isEditorExpanded ? 1 : 0,
                    editorHeightRatio: editorHeightRatio,
                    defaultEditorHeightRatio: defaultEditorHeightRatio,
                    onCommitEditorHeightRatio: onCommitEditorHeightRatio,
                    topContent: topContent,
                    editorHeader: editorHeader,
                    editorBody: editorBody
                )
            )
            .animation(transitionAnimation, value: isEditorExpanded)
    }
}

private struct VerticalEditorAnimatableLayout<TopContent: View, EditorHeader: View, EditorBody: View>: AnimatableModifier {
    var editorExpandProgress: CGFloat
    let editorHeightRatio: Double
    let defaultEditorHeightRatio: Double
    let onCommitEditorHeightRatio: (Double) -> Void
    @ViewBuilder let topContent: () -> TopContent
    @ViewBuilder let editorHeader: () -> EditorHeader
    @ViewBuilder let editorBody: () -> EditorBody

    @Environment(\.dsAppearance) private var ds
    @State private var liveDragRatio: Double?
    @State private var dragStartRatio: Double?
    @State private var isHoveringDivider = false
    @State private var isDraggingDivider = false

    private var coordSpaceName: String { "LabelPlusRightVerticalSplitSpace" }

    var animatableData: CGFloat {
        get { editorExpandProgress }
        set { editorExpandProgress = newValue }
    }

    private var activeRatio: Double {
        liveDragRatio ?? editorHeightRatio
    }

    func body(content: Content) -> some View {
        GeometryReader { geo in
            let layout = WorkspaceSplitMath.computeVerticalLayout(
                totalHeight: geo.size.height,
                editorHeaderHeight: DS.Metrics.subBarHeight,
                editorExpandProgress: editorExpandProgress,
                editorHeightRatio: activeRatio
            )

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    // Upper section: GroupBar + Label List / Proofread Table + Proofread Footer
                    topContent()
                        .frame(width: geo.size.width, height: layout.topHeight)
                        .clipped()

                    // Structural divider above editor header
                    Rectangle()
                        .fill((isHoveringDivider || isDraggingDivider) ? DS.Colors.accent.opacity(0.75) : ds.panelSeparator)
                        .frame(width: geo.size.width, height: layout.dividerHeight)

                    // Lower section: Persistent 32pt editor header + smoothly collapsing/expanding body
                    VStack(spacing: 0) {
                        editorHeader()
                            .frame(width: geo.size.width, height: DS.Metrics.subBarHeight)

                        if layout.editorBodyHeight > 0.5 {
                            DSSeparator(.horizontal, weight: .subtle)
                            editorBody()
                                .frame(width: geo.size.width, height: max(layout.editorTargetBodyHeight - 1, 1))
                                .frame(width: geo.size.width, height: max(layout.editorBodyHeight - 1, 0), alignment: .top)
                                .clipped()
                                .opacity(min(Double(editorExpandProgress) * 1.4, 1.0))
                                .allowsHitTesting(editorExpandProgress > 0.5)
                        }
                    }
                    .frame(width: geo.size.width, height: layout.editorTotalHeight, alignment: .top)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)

                // Draggable horizontal resize handle when editor is expanded
                if editorExpandProgress > 0.95 {
                    let dividerY = layout.topHeight
                    let handleHeight: CGFloat = 9
                    ZStack {
                        if isHoveringDivider || isDraggingDivider {
                            Rectangle()
                                .fill(DS.Colors.accent.opacity(0.75))
                                .frame(height: 2)
                        }
                        SplitCursorHelperView(axis: .vertical)
                    }
                    .frame(width: geo.size.width, height: handleHeight)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        isHoveringDivider = hovering
                    }
                    .onTapGesture(count: 2) {
                        withAnimation(ds.fastAnimation) {
                            liveDragRatio = nil
                            onCommitEditorHeightRatio(defaultEditorHeightRatio)
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(coordSpaceName))
                            .onChanged { value in
                                if dragStartRatio == nil {
                                    dragStartRatio = activeRatio
                                    isDraggingDivider = true
                                }
                                let base = dragStartRatio ?? editorHeightRatio
                                let safeH = max(geo.size.height, 200)
                                let delta = Double(-value.translation.height / safeH)
                                liveDragRatio = WorkspaceLayoutState.clampEditorRatio(base + delta)
                            }
                            .onEnded { _ in
                                if let committed = liveDragRatio {
                                    onCommitEditorHeightRatio(committed)
                                }
                                liveDragRatio = nil
                                dragStartRatio = nil
                                isDraggingDivider = false
                            }
                    )
                    .offset(x: 0, y: dividerY + 0.5 - handleHeight * 0.5)
                    .zIndex(10)
                }
            }
            .coordinateSpace(name: coordSpaceName)
        }
    }
}

// MARK: - Proofread Editor Vertical Split (Reference Context | Translation Input)

/// Draggable vertical split container inside the proofread editor body separating the read-only
/// original reference context pane from the editable translation input (`MacTextEditor`).
/// Supports smooth drag resizing without live UserDefaults writes and double-click to reset.
struct ProofreadEditorVerticalSplitView<Reference: View, Editor: View>: View {
    let referenceHeightRatio: Double
    let defaultReferenceHeightRatio: Double
    let onCommitReferenceHeightRatio: (Double) -> Void
    @ViewBuilder let referenceContent: () -> Reference
    @ViewBuilder let editorContent: () -> Editor

    @Environment(\.dsAppearance) private var ds
    @State private var liveDragRatio: Double?
    @State private var dragStartRatio: Double?
    @State private var isHoveringDivider: Bool = false
    @State private var isDraggingDivider: Bool = false

    private let coordSpaceName = "LabelPlusProofreadEditorVSplitSpace"
    private let dividerHeight: CGFloat = 1
    private let minReferenceHeight: CGFloat = 54
    private let minEditorHeight: CGFloat = 56

    private var activeRatio: Double {
        WorkspaceLayoutState.clampProofreadReferenceRatio(liveDragRatio ?? referenceHeightRatio)
    }

    var body: some View {
        GeometryReader { geo in
            let totalH = max(geo.size.height, 1)
            let availableH = max(totalH - dividerHeight, 1)
            let rawRefH = availableH * CGFloat(activeRatio)
            let maxRefH = max(availableH - minEditorHeight, min(availableH * 0.5, minReferenceHeight))
            let minRefH = min(minReferenceHeight, maxRefH)
            let refH = min(max(rawRefH, minRefH), maxRefH)
            let editorH = max(availableH - refH, 1)

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    referenceContent()
                        .frame(width: geo.size.width, height: refH, alignment: .topLeading)
                        .clipped()

                    Rectangle()
                        .fill((isHoveringDivider || isDraggingDivider) ? DS.Colors.accent.opacity(0.75) : ds.subtleSeparator)
                        .frame(width: geo.size.width, height: dividerHeight)

                    editorContent()
                        .frame(width: geo.size.width, height: editorH, alignment: .topLeading)
                        .clipped()
                }
                .frame(width: geo.size.width, height: totalH, alignment: .top)

                let handleHeight: CGFloat = 9
                ZStack {
                    if isHoveringDivider || isDraggingDivider {
                        Rectangle()
                            .fill(DS.Colors.accent.opacity(0.75))
                            .frame(height: 2)
                    }
                    SplitCursorHelperView(axis: .vertical)
                }
                .frame(width: geo.size.width, height: handleHeight)
                .contentShape(Rectangle())
                .onHover { hovering in
                    isHoveringDivider = hovering
                }
                .onTapGesture(count: 2) {
                    withAnimation(ds.fastAnimation) {
                        liveDragRatio = nil
                        onCommitReferenceHeightRatio(defaultReferenceHeightRatio)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(coordSpaceName))
                        .onChanged { value in
                            if dragStartRatio == nil {
                                dragStartRatio = Double(refH / availableH)
                                isDraggingDivider = true
                            }
                            let base = dragStartRatio ?? activeRatio
                            let safeH = max(availableH, 100)
                            let delta = Double(value.translation.height / safeH)
                            liveDragRatio = WorkspaceLayoutState.clampProofreadReferenceRatio(base + delta)
                        }
                        .onEnded { _ in
                            if let committed = liveDragRatio {
                                onCommitReferenceHeightRatio(committed)
                            }
                            liveDragRatio = nil
                            dragStartRatio = nil
                            isDraggingDivider = false
                        }
                )
                .offset(x: 0, y: refH + 0.5 - handleHeight * 0.5)
                .zIndex(10)
            }
            .coordinateSpace(name: coordSpaceName)
        }
    }
}

// MARK: - Native AppKit Split Resize Cursor Helper

private struct SplitCursorHelperView: NSViewRepresentable {
    enum Axis {
        case horizontal // left-right resize cursor
        case vertical   // up-down resize cursor
    }

    let axis: Axis

    func makeNSView(context: Context) -> CursorNSView {
        let view = CursorNSView()
        view.axis = axis
        return view
    }

    func updateNSView(_ nsView: CursorNSView, context: Context) {
        if nsView.axis != axis {
            nsView.axis = axis
            nsView.window?.invalidateCursorRects(for: nsView)
        }
    }

    final class CursorNSView: NSView {
        var axis: Axis = .horizontal

        override func resetCursorRects() {
            let cursor: NSCursor = (axis == .horizontal) ? .resizeLeftRight : .resizeUpDown
            addCursorRect(bounds, cursor: cursor)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }
}
