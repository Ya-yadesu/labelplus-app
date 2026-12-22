import LabelPlusEngine
import SwiftUI

/// Focus Proofreading workspace built on `ProportionalWorkspaceSplitView`:
/// - By default both Left Page Sidebar and Right Label List are collapsed, giving a 100% full-bleed canvas.
/// - Expanding either side smoothly slides the panel in and proportionally yields canvas space
///   (identical to Classic mode's `ProportionalWorkspaceSplitView`), so users can keep sidebars open
///   while continuing to proofread without the drawers obscuring the canvas or floating card.
/// - Left & Right edges inside the center canvas host symmetric expand grabbers (when collapsed) and
///   hover-revealed collapse handles (when expanded).
/// - Right panel mounts `LabelTreePanelView(showsEditorSection: false)` so `FocusProofreadCard` remains
///   the sole active `MacTextEditor` (strict single-editor invariant).
struct FocusProofreadWorkspace: View {
    static let coordinateSpaceName = "LabelPlusFocusWorkspaceSpace"

    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var layoutState: WorkspaceLayoutState
    @Environment(\.dsAppearance) private var ds

    @State private var dragStartCardOrigin: CGPoint?
    @State private var liveDragTranslation: CGSize?

    init(viewModel: WorkspaceViewModel, layoutState: WorkspaceLayoutState) {
        self.viewModel = viewModel
        self.settingsStore = viewModel.settingsStore
        self.layoutState = layoutState
    }

    private var isDraggingCard: Bool {
        dragStartCardOrigin != nil && liveDragTranslation != nil
    }

    private var cardHeightAnimation: Animation? {
        guard !isDraggingCard else { return nil }
        return ds.reduceMotion ? nil : .easeOut(duration: 0.14)
    }

    var body: some View {
        ProportionalWorkspaceSplitView(
            isSidebarVisible: layoutState.isFocusLeftDrawerVisible,
            isRightPanelVisible: layoutState.isFocusRightDrawerVisible,
            rightRatio: layoutState.focusRightRatio,
            defaultRightRatio: WorkspaceLayoutState.defaultFocusRightRatio,
            onCommitRightRatio: { newRatio in
                layoutState.focusRightRatio = newRatio
            },
            sidebar: {
                PageThumbnailSidebarView(
                    viewModel: viewModel,
                    layoutState: layoutState
                )
            },
            canvas: {
                focusCenterCanvasArea
            },
            rightPanel: {
                VStack(spacing: 0) {
                    rightDrawerHeader
                    DSSeparator(.horizontal, weight: .subtle)
                    LabelTreePanelView(
                        viewModel: viewModel,
                        layoutState: layoutState,
                        showsEditorSection: false
                    )
                }
                .background(ds.panelBackground)
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Center Focus Canvas + Floating Card + Symmetric Edge Grabber/Collapse Handles

    private var focusCenterCanvasArea: some View {
        GeometryReader { geo in
            let cardSpec = resolvedCardSpec(for: geo.size)
            let layout = cardSpec.layout
            let sectionHeights = cardSpec.sections

            ZStack(alignment: .topLeading) {
                // Layer 0: Canvas filling 100% of the yielding center area
                CanvasView(
                    viewModel: viewModel,
                    settingsStore: settingsStore,
                    imageLoader: viewModel.imageLoader
                )
                .frame(width: geo.size.width, height: geo.size.height)

                // Layer 1: Zoom & Page Switcher corner capsules (stay cleanly inside the center area)
                if viewModel.currentPage != nil {
                    CanvasCornerHUDLayer(
                        viewModel: viewModel,
                        viewportState: viewModel.viewportState,
                        viewportWidth: geo.size.width,
                        showsWorkModeCapsule: false
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                }

                // Layer 2: Draggable, anchor-coupled FocusProofreadCard (hidden during anchor picking,
                // faded out seamlessly during long-press pure `⌥` raw-manga preview without unmounting editor)
                if !viewModel.snapshot.pages.isEmpty && !viewModel.viewportState.isPickingAnchor {
                    FocusRawPreviewFadeContainer(viewportState: viewModel.viewportState) {
                        FocusProofreadCard(
                            viewModel: viewModel,
                            layoutState: layoutState,
                            sectionHeights: sectionHeights,
                            cardWidth: layout.cardFrame.width,
                            dragCoordinateSpace: Self.coordinateSpaceName,
                            isDraggingCard: isDraggingCard,
                            onDragChanged: { translation in
                                if dragStartCardOrigin == nil {
                                    dragStartCardOrigin = layout.cardFrame.origin
                                    viewModel.resetOptionPreview()
                                    viewModel.viewportState.setDraggingFocusCard(true)
                                }
                                liveDragTranslation = translation
                            },
                            onDragEnded: { translation in
                                let startOrigin = dragStartCardOrigin ?? layout.cardFrame.origin
                                let candidateOrigin = CGPoint(
                                    x: startOrigin.x + translation.width,
                                    y: startOrigin.y + translation.height
                                )
                                let rawRelative = FocusProofreadLayout.relativeOffset(
                                    forCardOrigin: candidateOrigin,
                                    anchor: settingsStore.focusCanvasAnchor,
                                    viewportSize: geo.size
                                )
                                let clampedLayout = FocusProofreadLayout.computeLayout(
                                    FocusCardLayoutInput(
                                        viewportSize: geo.size,
                                        preferredAnchor: settingsStore.focusCanvasAnchor,
                                        preferredSide: layoutState.focusCardSide,
                                        desiredCardHeight: sectionHeights.totalCardHeight,
                                        customRelativeOffset: rawRelative
                                    )
                                )
                                let persistedRelative = FocusProofreadLayout.relativeOffset(
                                    forCardOrigin: clampedLayout.cardFrame.origin,
                                    anchor: settingsStore.focusCanvasAnchor,
                                    viewportSize: geo.size
                                )
                                dragStartCardOrigin = nil
                                liveDragTranslation = nil
                                viewModel.viewportState.setDraggingFocusCard(false)
                                layoutState.focusCardCustomOffset = persistedRelative
                                layoutState.focusCardSide = (clampedLayout.placement == .leading) ? .leading : .trailing
                            },
                            onResetPosition: {
                                dragStartCardOrigin = nil
                                liveDragTranslation = nil
                                viewModel.viewportState.setDraggingFocusCard(false)
                                withAnimation(ds.fastAnimation) {
                                    layoutState.resetFocusCardOffset()
                                }
                            }
                        )
                    }
                    .frame(width: layout.cardFrame.width, height: layout.cardFrame.height)
                    .offset(x: layout.cardFrame.minX, y: layout.cardFrame.minY)
                    .animation(cardHeightAnimation, value: layout.cardFrame.height)
                    .animation(cardHeightAnimation, value: layout.placement)
                }

                // Layer 3: Symmetric Left & Right Edge Handles inside the canvas boundary
                // - Collapsed: subtle frosted vertical grabber; hover reveals arrow to expand
                // - Expanded: invisible at rest; hover reveals arrow to collapse (identical to Classic mode)
                HStack(spacing: 0) {
                    if layoutState.isFocusLeftDrawerVisible {
                        CanvasLeftCollapseHandle(
                            helpText: settingsStore.f(
                                "sidebar.pages.collapse_help_fmt",
                                settingsStore.binding(for: .toggleLeftSidebar).displayString
                            )
                        ) {
                            layoutState.isFocusLeftDrawerVisible = false
                        }
                    } else {
                        CanvasLeftGrabberHandle(
                            helpText: settingsStore.f(
                                "sidebar.pages.grabber_help_fmt",
                                settingsStore.binding(for: .toggleLeftSidebar).displayString
                            )
                        ) {
                            layoutState.isFocusLeftDrawerVisible = true
                        }
                    }

                    Spacer(minLength: 0)

                    if layoutState.isFocusRightDrawerVisible {
                        CanvasRightCollapseHandle(
                            helpText: settingsStore.f(
                                "focus.drawer.right_collapse_help_fmt",
                                settingsStore.binding(for: .toggleRightPanel).displayString
                            )
                        ) {
                            layoutState.focusRightDrawerOpenedBySearch = false
                            layoutState.isFocusRightDrawerVisible = false
                        }
                    } else {
                        CanvasRightGrabberHandle(
                            helpText: settingsStore.f(
                                "focus.drawer.right_grabber_help_fmt",
                                settingsStore.binding(for: .toggleRightPanel).displayString
                            )
                        ) {
                            layoutState.focusRightDrawerOpenedBySearch = false
                            layoutState.isFocusRightDrawerVisible = true
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
            }
            .coordinateSpace(name: Self.coordinateSpaceName)
            .onAppear {
                syncEffectiveAnchor(layout.effectiveCanvasAnchor, recenterIfChanged: false)
                if viewModel.currentLabel != nil {
                    viewModel.requestAutoCenterOnCurrentLabel(animated: false)
                }
            }
            .onChange(of: layout.effectiveCanvasAnchor) { newAnchor in
                syncEffectiveAnchor(newAnchor, recenterIfChanged: true)
            }
            .onDisappear {
                viewModel.viewportState.focusEffectiveAnchor = nil
                viewModel.viewportState.setDraggingFocusCard(false)
                viewModel.resetOptionPreview()
            }
        }
    }

    private var rightDrawerHeader: some View {
        HStack(spacing: DS.Spacing.xs) {
            Text(settingsStore.t("focus.drawer.right_title"))
                .font(DS.Typography.sectionTitle)
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(1)

            Spacer(minLength: DS.Spacing.xs)

            DSIconButton(
                systemImage: "magnifyingglass",
                accessibilityLabel: settingsStore.t("toolbar.search_help"),
                helpText: settingsStore.t("toolbar.search_help"),
                isActive: viewModel.searchState.isShowing,
                size: 22,
                iconSize: 11
            ) {
                if viewModel.searchState.isShowing {
                    viewModel.closeSearchReplaceBar()
                } else {
                    viewModel.openSearchReplaceBar()
                }
            }
        }
        .padding(.horizontal, DS.Spacing.md)
        .frame(height: DS.Metrics.subBarHeight)
        .background(ds.subHeaderFill)
    }

    private func activeCustomOffset(for viewportSize: CGSize) -> CGSize? {
        if let startOrigin = dragStartCardOrigin, let translation = liveDragTranslation {
            let liveOrigin = CGPoint(
                x: startOrigin.x + translation.width,
                y: startOrigin.y + translation.height
            )
            return FocusProofreadLayout.relativeOffset(
                forCardOrigin: liveOrigin,
                anchor: settingsStore.focusCanvasAnchor,
                viewportSize: viewportSize
            )
        }
        return layoutState.focusCardCustomOffset
    }

    private func resolvedCardSpec(
        for viewportSize: CGSize
    ) -> (layout: FocusCardLayoutResult, sections: FocusCardSectionHeights) {
        let currentCustomOffset = activeCustomOffset(for: viewportSize)

        // Pass 1: resolve horizontal placement, cardWidth, and maxCardHeight (height-independent!).
        let probeLayout = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: viewportSize,
                preferredAnchor: settingsStore.focusCanvasAnchor,
                preferredSide: layoutState.focusCardSide,
                desiredCardHeight: FocusProofreadLayout.defaultMinCardHeight,
                customRelativeOffset: currentCustomOffset
            )
        )

        let showsRef = viewModel.reviewMode == .proofreadDual
        let label = viewModel.currentLabel
        let sections: FocusCardSectionHeights
        if viewModel.isFocusQueueCompleted || label == nil || label?.isDeleted == true {
            let fixedHeight = min(probeLayout.maxCardHeight, 232)
            sections = FocusCardSectionHeights(
                referenceHeight: 0,
                editorHeight: max(FocusProofreadLayout.minEditorHeight, fixedHeight - 98),
                totalCardHeight: fixedHeight,
                referenceScrolls: false,
                editorScrolls: false
            )
        } else if let label {
            let isAdded = label.originIndex == nil
            let refText = label.originText ?? viewModel.currentSelectedDiffEntry?.referenceText
            sections = FocusProofreadLayout.estimateSectionHeights(
                referenceText: refText,
                showsReferencePane: showsRef,
                isAddedLabel: isAdded,
                proofreadText: label.effectiveText,
                cardWidth: probeLayout.cardFrame.width,
                editorFontSize: settingsStore.editorFontSize,
                maxCardHeight: probeLayout.maxCardHeight
            )
        } else {
            sections = FocusCardSectionHeights(
                referenceHeight: 0,
                editorHeight: FocusProofreadLayout.minEditorHeight,
                totalCardHeight: FocusProofreadLayout.defaultMinCardHeight,
                referenceScrolls: false,
                editorScrolls: false
            )
        }

        // Pass 2: compute final frame using measured totalCardHeight (top edge stays invariant on side/custom dock;
        // bottom edge stays invariant on bottom dock).
        let finalLayout = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: viewportSize,
                preferredAnchor: settingsStore.focusCanvasAnchor,
                preferredSide: layoutState.focusCardSide,
                desiredCardHeight: sections.totalCardHeight,
                customRelativeOffset: currentCustomOffset
            )
        )
        return (finalLayout, sections)
    }

    private func syncEffectiveAnchor(_ anchor: CanvasViewportAnchor, recenterIfChanged: Bool) {
        guard viewModel.viewportState.focusEffectiveAnchor != anchor else { return }
        DispatchQueue.main.async {
            guard viewModel.isFocusProofreadActive else { return }
            if viewModel.viewportState.focusEffectiveAnchor != anchor {
                viewModel.viewportState.focusEffectiveAnchor = anchor
                if recenterIfChanged && viewModel.currentLabel != nil {
                    viewModel.requestAutoCenterOnCurrentLabel(animated: true)
                }
            }
        }
    }
}

/// Isolated opacity wrapper observing `CanvasViewportState.isRawImagePreviewActive` so holding `⌥`
/// fades out `FocusProofreadCard` smoothly without unmounting `MacTextEditor` or losing focus/IME state.
private struct FocusRawPreviewFadeContainer<Content: View>: View {
    @ObservedObject var viewportState: CanvasViewportState
    @ViewBuilder let content: () -> Content
    @Environment(\.dsAppearance) private var ds

    var body: some View {
        content()
            .opacity(viewportState.isRawImagePreviewActive ? 0.0 : 1.0)
            .allowsHitTesting(!viewportState.isRawImagePreviewActive)
            .animation(ds.reduceMotion ? nil : .easeOut(duration: 0.12), value: viewportState.isRawImagePreviewActive)
    }
}
