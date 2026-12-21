import AppKit
import SwiftUI

/// Visual content shown inside the canvas hover floating popover.
enum CanvasHoverPreviewKind: Equatable {
    case standard(
        displayNumber: Int,
        categoryName: String,
        categoryColorHex: String,
        text: String
    )
    case proofreadDerived(
        displayNumber: Int,
        categoryName: String,
        categoryColorHex: String,
        originalText: String,
        proofreadText: String,
        isModified: Bool,
        isConfirmed: Bool
    )
    case proofreadAdded(
        displayNumber: Int,
        categoryName: String,
        categoryColorHex: String,
        proofreadText: String,
        isConfirmed: Bool
    )
    case proofreadDeletedGhost(
        referenceNumber: Int,
        categoryName: String?,
        originalText: String
    )
}

/// Snapshot describing a hovered label pin (or deleted ghost pin) in canvas viewport coordinates.
struct CanvasHoverPreviewModel: Equatable {
    let id: String
    let anchorInViewport: CGPoint
    let pinRadius: CGFloat
    let kind: CanvasHoverPreviewKind

    static func labelID(_ runtimeID: UInt64) -> String {
        "label-\(runtimeID)"
    }

    static func deletedGhostID(referenceNumber: Int, candidateRuntimeID: UInt64?) -> String {
        "ghost-\(referenceNumber)-\(candidateRuntimeID ?? 0)"
    }
}

/// Dedicated high-frequency observable state for canvas hover previews so pointer movement
/// only updates the lightweight floating popover without redrawing the canvas or panel tree.
/// Supports dwell-delay debouncing and post-interaction suppression to avoid flickering when
/// placing, clicking, dragging, or sweeping past label pins.
@MainActor
final class CanvasHoverState: ObservableObject {
    nonisolated static let defaultDwellDelayNanoseconds: UInt64 = 280_000_000

    @Published private(set) var activePreview: CanvasHoverPreviewModel?

    private let dwellDelayNanoseconds: UInt64
    private(set) var pendingPreview: CanvasHoverPreviewModel?
    private var pendingTask: Task<Void, Never>?
    private var suppressedPreviewID: String?

    init(dwellDelayNanoseconds: UInt64 = CanvasHoverState.defaultDwellDelayNanoseconds) {
        self.dwellDelayNanoseconds = dwellDelayNanoseconds
    }

    deinit {
        pendingTask?.cancel()
    }

    func update(_ next: CanvasHoverPreviewModel?) {
        cancelPending()
        if next == nil {
            suppressedPreviewID = nil
        }
        if activePreview != next {
            activePreview = next
        }
    }

    /// Suppresses hover previews for `id` until the pointer leaves that target (e.g. right after
    /// placing, clicking, or dragging a label pin so slight cursor movement never triggers a flash).
    func suppressUntilExit(id: String) {
        cancelPending()
        if activePreview != nil {
            activePreview = nil
        }
        suppressedPreviewID = id
    }

    /// Schedules a hover preview with dwell delay when transitioning from idle, while respecting
    /// active suppression and switching cleanly once a preview is already visible.
    func scheduleHover(_ next: CanvasHoverPreviewModel?) {
        guard let next else {
            clear(resetSuppression: true)
            return
        }

        if suppressedPreviewID == next.id {
            cancelPending()
            if activePreview != nil {
                activePreview = nil
            }
            return
        }

        suppressedPreviewID = nil

        if activePreview != nil {
            cancelPending()
            if activePreview != next {
                activePreview = next
            }
            return
        }

        if pendingPreview?.id == next.id, pendingTask != nil {
            pendingPreview = next
            return
        }

        cancelPending()
        if dwellDelayNanoseconds == 0 {
            activePreview = next
            return
        }

        pendingPreview = next
        let targetID = next.id
        let delay = dwellDelayNanoseconds
        pendingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled,
                  let self,
                  let pending = self.pendingPreview,
                  pending.id == targetID,
                  self.suppressedPreviewID != targetID else {
                return
            }
            self.pendingTask = nil
            self.pendingPreview = nil
            if self.activePreview != pending {
                self.activePreview = pending
            }
        }
    }

    func clear(resetSuppression: Bool = true) {
        cancelPending()
        if resetSuppression {
            suppressedPreviewID = nil
        }
        if activePreview != nil {
            activePreview = nil
        }
    }

    private func cancelPending() {
        pendingTask?.cancel()
        pendingTask = nil
        pendingPreview = nil
    }
}

/// Pure geometry helper for placing the hover popover near its target pin while preventing
/// clipping against any edge of the visible canvas viewport.
enum CanvasHoverLayout {
    static let fixedWidth: CGFloat = 276
    static let maxHeight: CGFloat = 340
    static let edgeMargin: CGFloat = 10
    static let anchorGap: CGFloat = 12

    static func computePopoverOrigin(
        anchorInViewport: CGPoint,
        pinRadius: CGFloat,
        popoverSize: CGSize,
        viewportSize: CGSize,
        margin: CGFloat = edgeMargin,
        gap: CGFloat = anchorGap
    ) -> CGPoint {
        let clampedRadius = max(pinRadius, 6)
        let w = max(popoverSize.width, 1)
        let h = max(popoverSize.height, 1)

        // Prefer placing to the right of the pin; flip to the left if it would clip the right edge.
        let rightCandidate = anchorInViewport.x + clampedRadius + gap
        let leftCandidate = anchorInViewport.x - clampedRadius - gap - w
        let rawX: CGFloat
        if rightCandidate + w + margin <= viewportSize.width {
            rawX = rightCandidate
        } else if leftCandidate >= margin {
            rawX = leftCandidate
        } else {
            rawX = rightCandidate
        }
        let maxX = max(margin, viewportSize.width - w - margin)
        let finalX = min(max(rawX, margin), maxX)

        // Prefer aligning slightly above pin center; flip upward if it would clip the bottom edge.
        let downwardCandidate = anchorInViewport.y - min(20, h * 0.25)
        let upwardCandidate = anchorInViewport.y - h - clampedRadius - gap * 0.5
        let rawY: CGFloat
        if downwardCandidate + h + margin <= viewportSize.height {
            rawY = downwardCandidate
        } else if upwardCandidate >= margin {
            rawY = upwardCandidate
        } else {
            rawY = viewportSize.height - h - margin
        }
        let maxY = max(margin, viewportSize.height - h - margin)
        let finalY = min(max(rawY, margin), maxY)

        return CGPoint(x: finalX, y: finalY)
    }
}

private struct PopoverSizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 0 && next.height > 0 {
            value = next
        }
    }
}

/// Viewport-anchored floating preview card (hit-test-free) displaying label translation
/// and—in proofread mode—side-by-side vertical comparison of original vs. proofread text.
struct CanvasHoverPreviewOverlay: View {
    @ObservedObject var hoverState: CanvasHoverState
    var language: AppLanguage = .system
    @State private var measuredSize: CGSize = CGSize(width: CanvasHoverLayout.fixedWidth, height: 84)

    var body: some View {
        GeometryReader { geo in
            if let preview = hoverState.activePreview {
                let origin = CanvasHoverLayout.computePopoverOrigin(
                    anchorInViewport: preview.anchorInViewport,
                    pinRadius: preview.pinRadius,
                    popoverSize: measuredSize,
                    viewportSize: geo.size
                )
                CanvasHoverPreviewCard(kind: preview.kind, language: language)
                    .frame(width: CanvasHoverLayout.fixedWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        GeometryReader { cardGeo in
                            Color.clear.preference(key: PopoverSizePreferenceKey.self, value: cardGeo.size)
                        }
                    )
                    .onPreferenceChange(PopoverSizePreferenceKey.self) { newSize in
                        if abs(newSize.width - measuredSize.width) > 0.5
                            || abs(newSize.height - measuredSize.height) > 0.5 {
                            measuredSize = newSize
                        }
                    }
                    .offset(x: origin.x, y: origin.y)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct CanvasHoverPreviewCard: View {
    let kind: CanvasHoverPreviewKind
    let language: AppLanguage

    private func t(_ key: String) -> String {
        L10n.t(key, language: language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch kind {
            case let .standard(displayNumber, categoryName, categoryColorHex, text):
                headerRow(
                    badge: "#\(displayNumber)",
                    categoryName: categoryName,
                    color: Color(hex: categoryColorHex),
                    statusTag: nil
                )
                translationBody(text, emptyPlaceholder: t("hover.empty_translation"), primary: true)

            case let .proofreadDerived(displayNumber, categoryName, categoryColorHex, originalText, proofreadText, isModified, isConfirmed):
                headerRow(
                    badge: "#\(displayNumber)",
                    categoryName: categoryName,
                    color: Color(hex: categoryColorHex),
                    statusTag: isConfirmed
                        ? (t("hover.status.confirmed"), Color.green)
                        : (isModified ? (t("hover.status.modified"), Color.orange) : (t("hover.status.unchanged"), Color.white.opacity(0.55)))
                )

                VStack(alignment: .leading, spacing: 4) {
                    sectionTitle(t("hover.section.original"), tint: Color.white.opacity(0.58))
                    translationBody(originalText, emptyPlaceholder: t("hover.empty_original"), primary: false)
                }

                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(height: 1)

                VStack(alignment: .leading, spacing: 4) {
                    sectionTitle(t("hover.section.proofread"), tint: Color(red: 0.55, green: 0.78, blue: 1.0))
                    translationBody(proofreadText, emptyPlaceholder: t("hover.empty_proofread"), primary: true)
                }

            case let .proofreadAdded(displayNumber, categoryName, categoryColorHex, proofreadText, isConfirmed):
                headerRow(
                    badge: "#\(displayNumber)",
                    categoryName: categoryName,
                    color: Color(hex: categoryColorHex),
                    statusTag: isConfirmed ? (t("hover.status.added_confirmed"), Color.green) : (t("hover.status.added"), Color.green)
                )

                VStack(alignment: .leading, spacing: 3) {
                    sectionTitle(t("hover.section.original"), tint: Color.white.opacity(0.58))
                    Text(t("hover.added_origin_note"))
                        .font(.system(size: 11.5))
                        .italic()
                        .foregroundStyle(Color.white.opacity(0.55))
                }

                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(height: 1)

                VStack(alignment: .leading, spacing: 4) {
                    sectionTitle(t("hover.section.proofread"), tint: Color(red: 0.45, green: 0.88, blue: 0.58))
                    translationBody(proofreadText, emptyPlaceholder: t("hover.empty_proofread"), primary: true)
                }

            case let .proofreadDeletedGhost(referenceNumber, categoryName, originalText):
                headerRow(
                    badge: "-\(referenceNumber)",
                    categoryName: categoryName ?? t("hover.deleted_category_fallback"),
                    color: Color.red,
                    statusTag: (t("hover.status.deleted"), Color.red)
                )

                VStack(alignment: .leading, spacing: 4) {
                    sectionTitle(t("hover.section.original"), tint: Color.white.opacity(0.62))
                    translationBody(originalText, emptyPlaceholder: t("hover.empty_original"), primary: false)
                }

                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(height: 1)

                VStack(alignment: .leading, spacing: 3) {
                    sectionTitle(t("hover.section.proofread"), tint: Color(red: 1.0, green: 0.52, blue: 0.52))
                    Text(t("hover.deleted_hint"))
                        .font(.system(size: 11.5))
                        .italic()
                        .foregroundStyle(Color(red: 1.0, green: 0.65, blue: 0.65))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(red: 0.09, green: 0.095, blue: 0.11).opacity(0.88))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.85)
        )
        .shadow(color: Color.black.opacity(0.38), radius: 10, x: 0, y: 4)
    }

    private func headerRow(
        badge: String,
        categoryName: String,
        color: Color,
        statusTag: (String, Color)?
    ) -> some View {
        HStack(spacing: 6) {
            Text(badge)
                .font(.system(size: 11.5, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(color.opacity(0.75)))

            HStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text(categoryName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.78))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let (label, tagColor) = statusTag {
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tagColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(tagColor.opacity(0.18)))
            }
        }
    }

    private func sectionTitle(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(tint)
    }

    @ViewBuilder
    private func translationBody(_ raw: String, emptyPlaceholder: String, primary: Bool) -> some View {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Text(emptyPlaceholder)
                .font(.system(size: 12.5))
                .italic()
                .foregroundStyle(Color.white.opacity(0.45))
        } else {
            Text(raw)
                .font(.system(size: 13))
                .lineSpacing(3)
                .foregroundStyle(primary ? Color.white.opacity(0.96) : Color.white.opacity(0.76))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(10)
        }
    }
}
