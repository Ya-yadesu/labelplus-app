import AppKit
import CoreGraphics
import Foundation

/// Resolved dock placement of `FocusProofreadCard` after applying the narrow-window degradation chain.
enum FocusCardPlacement: Equatable {
    case leading
    case trailing
    case bottom
}

/// Fixed visual edge from which `FocusProofreadCard` grows as label text length changes.
/// Keeping this edge invariant prevents vertical eye-jump when stepping between short and long labels.
enum FocusCardGrowthAnchor: Equatable {
    /// Docked left/right: top edge stays locked, card grows strictly downward.
    case topEdge
    /// Docked at bottom on narrow viewports: bottom edge stays locked, card grows strictly upward.
    case bottomEdge
}

struct FocusCardLayoutInput: Equatable {
    let viewportSize: CGSize
    let preferredAnchor: CanvasViewportAnchor
    let preferredSide: FocusCardSide
    let desiredCardHeight: CGFloat
    var customRelativeOffset: CGSize? = nil

    var preferredCardWidth: CGFloat = FocusProofreadLayout.defaultCardWidth
    var minCardWidth: CGFloat = FocusProofreadLayout.minCardWidth
    var preferredAnchorGap: CGFloat = FocusProofreadLayout.defaultAnchorGap
    var minAnchorGap: CGFloat = FocusProofreadLayout.minAnchorGap
    var edgePadding: CGFloat = FocusProofreadLayout.defaultEdgePadding
    var topSafeInset: CGFloat = FocusProofreadLayout.defaultTopSafeInset
    var bottomSafeInset: CGFloat = FocusProofreadLayout.defaultBottomSafeInset
    var maxViewportHeightFraction: CGFloat = FocusProofreadLayout.defaultMaxViewportHeightFraction
    var minCardHeight: CGFloat = FocusProofreadLayout.defaultMinCardHeight
}

struct FocusCardLayoutResult: Equatable {
    let placement: FocusCardPlacement
    let growthAnchor: FocusCardGrowthAnchor
    let cardFrame: CGRect
    let effectiveCanvasAnchor: CanvasViewportAnchor
    let maxCardHeight: CGFloat
    let actualAnchorGap: CGFloat
}

struct FocusCardSectionHeights: Equatable {
    let referenceHeight: CGFloat
    let editorHeight: CGFloat
    let totalCardHeight: CGFloat
    let referenceScrolls: Bool
    let editorScrolls: Bool
}

/// Pure, unit-testable geometry engine for Focus Proofreading Mode:
/// - Couples `FocusProofreadCard` placement to `focusCanvasAnchor` and `FocusCardSide`
/// - Enforces the narrow-window degradation chain:
///     1) compress anchor gap down to `48pt`
///     2) narrow card width down to `300pt`
///     3) degrade to bottom-center dock with canvas anchor shifted up to `32%` viewport height
/// - Guarantees fixed-edge single-direction growth (top-fixed when side-docked; bottom-fixed when bottom-docked)
///   so switching between 1-line and multi-line labels never causes the card header or first line to jump.
enum FocusProofreadLayout {
    static let defaultCardWidth: CGFloat = 368
    static let minCardWidth: CGFloat = 300
    static let maxBottomDockCardWidth: CGFloat = 480
    static let defaultAnchorGap: CGFloat = 84
    static let minAnchorGap: CGFloat = 48
    static let defaultEdgePadding: CGFloat = 18
    static let defaultTopSafeInset: CGFloat = 18
    static let defaultBottomSafeInset: CGFloat = 58
    static let defaultMaxViewportHeightFraction: CGFloat = 0.58
    static let defaultMinCardHeight: CGFloat = 184
    static let bottomDockCanvasAnchorY: Double = 0.32
    static let sideDockHeaderAnchorOffset: CGFloat = 112

    static let dragHandleStripHeight: CGFloat = 16
    static let headerBarHeight: CGFloat = 36
    static let footerBarHeight: CGFloat = 42
    static let addedBannerHeight: CGFloat = 30
    static let referenceHeaderHeight: CGFloat = 24
    static let minReferenceTextHeight: CGFloat = 36
    static let minEditorHeight: CGFloat = 78

    static func computeLayout(_ input: FocusCardLayoutInput) -> FocusCardLayoutResult {
        let vpW = (input.viewportSize.width.isFinite && input.viewportSize.width > 1) ? input.viewportSize.width : 320
        let vpH = (input.viewportSize.height.isFinite && input.viewportSize.height > 1) ? input.viewportSize.height : 260
        let clampedAnchor = input.preferredAnchor.clamped

        let effectiveEdgePadding = min(input.edgePadding, max(6, floor(vpW * 0.04)))
        let availableVerticalSpan = max(vpH - input.topSafeInset - input.bottomSafeInset, input.minCardHeight)
        let maxCardHeight = min(
            availableVerticalSpan,
            max(input.minCardHeight, floor(vpH * input.maxViewportHeightFraction))
        )
        let resolvedHeight = min(max(input.desiredCardHeight, input.minCardHeight), maxCardHeight)

        let anchorX = vpW * CGFloat(clampedAnchor.x)
        let anchorY = vpH * CGFloat(clampedAnchor.y)

        // If user dragged the card to a custom relative offset from the label anchor, keep that
        // exact relative vector clamped inside the viewport safe area.
        // `fixedTopY` stays independent of `desiredCardHeight` so switching between short and long
        // labels never causes vertical eye-jump; when parked low on screen, the card caps its height
        // to the remaining vertical room and scrolls internally instead of jumping upward.
        if let customOffset = input.customRelativeOffset {
            let maxPossibleWidth = max(vpW - effectiveEdgePadding * 2, 1)
            let cardW = min(max(input.preferredCardWidth, input.minCardWidth), maxPossibleWidth)
            let rawX = anchorX + customOffset.width
            let maxX = max(effectiveEdgePadding, vpW - effectiveEdgePadding - cardW)
            let clampedX = min(max(rawX, effectiveEdgePadding), maxX)

            let maxCustomTop = max(input.topSafeInset, vpH - input.bottomSafeInset - input.minCardHeight)
            let fixedTopY = min(max(anchorY + customOffset.height, input.topSafeInset), maxCustomTop)
            let remainingBelow = max(input.minCardHeight, (vpH - input.bottomSafeInset) - fixedTopY)
            let effectiveMaxHeight = min(maxCardHeight, remainingBelow)
            let customHeight = ceil(min(max(input.desiredCardHeight, input.minCardHeight), effectiveMaxHeight))

            let placement: FocusCardPlacement = (clampedX + cardW * 0.5 >= anchorX) ? .trailing : .leading
            return FocusCardLayoutResult(
                placement: placement,
                growthAnchor: .topEdge,
                cardFrame: CGRect(x: floor(clampedX), y: floor(fixedTopY), width: floor(cardW), height: customHeight),
                effectiveCanvasAnchor: clampedAnchor,
                maxCardHeight: effectiveMaxHeight,
                actualAnchorGap: max(0, placement == .trailing ? clampedX - anchorX : anchorX - (clampedX + cardW))
            )
        }

        // Check available horizontal span on preferredSide from the anchor point.
        let availableHorizontal: CGFloat
        switch input.preferredSide {
        case .trailing:
            availableHorizontal = (vpW - effectiveEdgePadding) - anchorX
        case .leading:
            availableHorizontal = anchorX - effectiveEdgePadding
        }

        let minNeededForSide = input.minAnchorGap + input.minCardWidth
        if availableHorizontal >= minNeededForSide {
            // Degradation step 1 & 2: keep preferred width while compressing gap down to minAnchorGap,
            // then narrow width down to minCardWidth.
            let width: CGFloat
            let gap: CGFloat
            if availableHorizontal >= input.preferredAnchorGap + input.preferredCardWidth {
                width = input.preferredCardWidth
                gap = input.preferredAnchorGap
            } else if availableHorizontal >= input.minAnchorGap + input.preferredCardWidth {
                width = input.preferredCardWidth
                gap = availableHorizontal - width
            } else {
                gap = input.minAnchorGap
                width = min(input.preferredCardWidth, max(input.minCardWidth, availableHorizontal - gap))
            }

            let cardX: CGFloat
            let placement: FocusCardPlacement
            switch input.preferredSide {
            case .trailing:
                cardX = anchorX + gap
                placement = .trailing
            case .leading:
                cardX = anchorX - gap - width
                placement = .leading
            }

            // Top edge depends ONLY on viewport height, anchorY, and maxCardHeight — NEVER on resolvedHeight.
            // Because fixedTopY <= vpH - bottomSafeInset - maxCardHeight, growing resolvedHeight up to maxCardHeight
            // never pushes the card past the bottom inset and keeps cardFrame.minY 100% stationary!
            let maxFixedTop = max(input.topSafeInset, vpH - input.bottomSafeInset - maxCardHeight)
            let preferredTop = anchorY - sideDockHeaderAnchorOffset
            let fixedTopY = min(max(preferredTop, input.topSafeInset), maxFixedTop)

            return FocusCardLayoutResult(
                placement: placement,
                growthAnchor: .topEdge,
                cardFrame: CGRect(x: floor(cardX), y: floor(fixedTopY), width: floor(width), height: ceil(resolvedHeight)),
                effectiveCanvasAnchor: clampedAnchor,
                maxCardHeight: maxCardHeight,
                actualAnchorGap: gap
            )
        }

        // Degradation step 3: bottom-center dock with canvas anchor elevated to 32% viewport height.
        let usableWidth = max(vpW - effectiveEdgePadding * 2, 1)
        let bottomWidth = min(max(input.preferredCardWidth + 56, input.minCardWidth), min(maxBottomDockCardWidth, usableWidth))
        let bottomX = max(0, floor((vpW - bottomWidth) * 0.5))
        let fixedBottomY = vpH - input.bottomSafeInset
        // Bottom dock limits height so the card never climbs above the elevated canvas anchor (~32% height).
        let bottomMaxHeight = min(
            maxCardHeight,
            max(input.minCardHeight, fixedBottomY - (vpH * CGFloat(bottomDockCanvasAnchorY) + 44))
        )
        let bottomHeight = ceil(min(max(input.desiredCardHeight, input.minCardHeight), bottomMaxHeight))
        let topY = max(input.topSafeInset, fixedBottomY - bottomHeight)

        let shiftedAnchor = CanvasViewportAnchor(
            x: clampedAnchor.x,
            y: bottomDockCanvasAnchorY
        ).clamped

        return FocusCardLayoutResult(
            placement: .bottom,
            growthAnchor: .bottomEdge,
            cardFrame: CGRect(x: bottomX, y: topY, width: floor(bottomWidth), height: bottomHeight),
            effectiveCanvasAnchor: shiftedAnchor,
            maxCardHeight: bottomMaxHeight,
            actualAnchorGap: 0
        )
    }

    private struct SectionHeightsCacheKey: Equatable {
        let referenceText: String?
        let showsReferencePane: Bool
        let isAddedLabel: Bool
        let proofreadText: String
        let roundedCardWidth: Int
        let editorFontSizeBits: UInt64
        let roundedMaxCardHeight: Int
    }

    private final class SectionHeightsMemoCache {
        let lock = NSLock()
        var lastKey: SectionHeightsCacheKey?
        var lastValue: FocusCardSectionHeights?
    }

    private static let sectionHeightsCache = SectionHeightsMemoCache()

    /// Estimates reference + editor + total card heights from wrapped text content so the card
    /// expands smoothly up to `maxCardHeight` and switches each region to internal scrolling beyond its cap.
    static func estimateSectionHeights(
        referenceText: String?,
        showsReferencePane: Bool,
        isAddedLabel: Bool,
        proofreadText: String,
        cardWidth: CGFloat,
        editorFontSize: Double,
        maxCardHeight: CGFloat
    ) -> FocusCardSectionHeights {
        let key = SectionHeightsCacheKey(
            referenceText: referenceText,
            showsReferencePane: showsReferencePane,
            isAddedLabel: isAddedLabel,
            proofreadText: proofreadText,
            roundedCardWidth: Int(cardWidth.rounded()),
            editorFontSizeBits: editorFontSize.bitPattern,
            roundedMaxCardHeight: Int(maxCardHeight.rounded())
        )
        sectionHeightsCache.lock.lock()
        if sectionHeightsCache.lastKey == key, let cached = sectionHeightsCache.lastValue {
            sectionHeightsCache.lock.unlock()
            return cached
        }
        sectionHeightsCache.lock.unlock()

        let computed = computeSectionHeightsUncached(
            referenceText: referenceText,
            showsReferencePane: showsReferencePane,
            isAddedLabel: isAddedLabel,
            proofreadText: proofreadText,
            cardWidth: cardWidth,
            editorFontSize: editorFontSize,
            maxCardHeight: maxCardHeight
        )
        sectionHeightsCache.lock.lock()
        sectionHeightsCache.lastKey = key
        sectionHeightsCache.lastValue = computed
        sectionHeightsCache.lock.unlock()
        return computed
    }

    private static func computeSectionHeightsUncached(
        referenceText: String?,
        showsReferencePane: Bool,
        isAddedLabel: Bool,
        proofreadText: String,
        cardWidth: CGFloat,
        editorFontSize: Double,
        maxCardHeight: CGFloat
    ) -> FocusCardSectionHeights {
        let chromeHeight = dragHandleStripHeight + headerBarHeight + footerBarHeight + 2 // +2 for hairline separators (96pt)
        let effectiveMaxHeight = max(maxCardHeight, defaultMinCardHeight)
        let availableBody = max(effectiveMaxHeight - chromeHeight, 44)

        let contentWidth = max(cardWidth - 36, 120)
        let editorFont = NSFont.systemFont(ofSize: CGFloat(editorFontSize))
        let editorLineSpacing = DS.ContentTypography.editorLineSpacing(for: editorFontSize)
        let measuredEditorText = measureTextHeight(
            proofreadText.isEmpty ? " " : proofreadText,
            width: contentWidth,
            font: editorFont,
            lineSpacing: editorLineSpacing
        )
        let desiredEditorHeight = max(minEditorHeight, ceil(measuredEditorText + 24))

        guard showsReferencePane else {
            // Fill at least up to defaultMinCardHeight so single-column mode leaves zero dead whitespace.
            let minSingleEditor = max(minEditorHeight, defaultMinCardHeight - chromeHeight)
            let finalEditor = min(max(desiredEditorHeight, minSingleEditor), availableBody)
            return FocusCardSectionHeights(
                referenceHeight: 0,
                editorHeight: finalEditor,
                totalCardHeight: chromeHeight + finalEditor,
                referenceScrolls: false,
                editorScrolls: desiredEditorHeight > finalEditor + 1
            )
        }

        if isAddedLabel {
            let editorBudget = max(availableBody - addedBannerHeight - 1, 24)
            let minAddedEditor = min(max(minEditorHeight, defaultMinCardHeight - chromeHeight - addedBannerHeight - 1), editorBudget)
            let finalEditor = min(max(desiredEditorHeight, minAddedEditor), editorBudget)
            return FocusCardSectionHeights(
                referenceHeight: addedBannerHeight,
                editorHeight: finalEditor,
                totalCardHeight: chromeHeight + addedBannerHeight + 1 + finalEditor,
                referenceScrolls: false,
                editorScrolls: desiredEditorHeight > finalEditor + 1
            )
        }

        let refFontSize = max(12.0, min(editorFontSize - 1.5, 16.0))
        let refFont = NSFont.systemFont(ofSize: CGFloat(refFontSize))
        let refText = (referenceText?.isEmpty == false) ? (referenceText ?? "") : " "
        let measuredRefText = measureTextHeight(
            refText,
            width: contentWidth - 8,
            font: refFont,
            lineSpacing: DS.ContentTypography.referenceLineSpacing
        )
        let desiredRefHeight = referenceHeaderHeight + max(minReferenceTextHeight, ceil(measuredRefText + 16))
        let minRefTotal = referenceHeaderHeight + minReferenceTextHeight
        let bodyBudget = max(availableBody - 1, 48) // -1 for separator between reference & editor

        let finalRef: CGFloat
        let finalEditor: CGFloat
        if bodyBudget >= minRefTotal + minEditorHeight {
            let maxRefHeight = max(minRefTotal, floor(bodyBudget * 0.40))
            finalRef = min(desiredRefHeight, maxRefHeight)
            let maxEditor = max(minEditorHeight, bodyBudget - finalRef)
            finalEditor = min(desiredEditorHeight, maxEditor)
        } else {
            // Tight height budget (e.g. maxCardHeight == 184pt): compress proportionally so
            // totalCardHeight <= effectiveMaxHeight strictly holds without clipping footer/editor.
            let targetRef = min(desiredRefHeight, max(36, floor(bodyBudget * 0.42)))
            finalRef = min(targetRef, max(36, bodyBudget - 28))
            finalEditor = max(24, bodyBudget - finalRef)
        }

        return FocusCardSectionHeights(
            referenceHeight: finalRef,
            editorHeight: finalEditor,
            totalCardHeight: chromeHeight + finalRef + 1 + finalEditor,
            referenceScrolls: desiredRefHeight > finalRef + 1,
            editorScrolls: desiredEditorHeight > finalEditor + 1
        )
    }

    static func measureTextHeight(
        _ text: String,
        width: CGFloat,
        font: NSFont,
        lineSpacing: CGFloat
    ) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.lineBreakMode = .byWordWrapping
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph,
        ]
        // Append trailing space when ending with newline so trailing empty lines contribute height.
        let sample = text.hasSuffix("\n") ? (text + " ") : text
        let rect = (sample as NSString).boundingRect(
            with: NSSize(width: max(width, 60), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        return max(rect.height, font.pointSize + lineSpacing)
    }

    /// Converts a card top-left origin inside `viewportSize` into a relative offset from `anchor`.
    static func relativeOffset(
        forCardOrigin origin: CGPoint,
        anchor: CanvasViewportAnchor,
        viewportSize: CGSize
    ) -> CGSize {
        let clamped = anchor.clamped
        let anchorX = max(viewportSize.width, 1) * CGFloat(clamped.x)
        let anchorY = max(viewportSize.height, 1) * CGFloat(clamped.y)
        return CGSize(width: origin.x - anchorX, height: origin.y - anchorY)
    }

    /// Horizontally mirrors a custom relative offset symmetrically across the label anchor X axis.
    static func mirroredRelativeOffset(_ offset: CGSize, cardWidth: CGFloat) -> CGSize {
        CGSize(width: -(offset.width + cardWidth), height: offset.height)
    }

    static func leftDrawerWidth(for viewportWidth: CGFloat) -> CGFloat {
        min(DS.Metrics.sidebarIdealWidth, max(DS.Metrics.sidebarMinWidth, floor(viewportWidth * 0.22)))
    }

    static func rightDrawerWidth(for viewportWidth: CGFloat) -> CGFloat {
        min(420, max(300, floor(viewportWidth * 0.34)))
    }
}
