import Foundation
import LabelPlusEngine

/// Pure, UI-independent cross-page label navigation queue supporting active-only traversal
/// and filtered proofread queues (`all`, `changedOnly`, `unreviewed`, `completed`).
/// Automatically skips empty pages and soft-deleted labels with symmetric forward/backward stepping.
enum LabelNavigationQueue {
    struct Position: Equatable, Hashable {
        let pageIndex: Int
        let labelIndex: Int
        let runtimeId: UInt64
    }

    enum Direction: Equatable {
        case forward
        case backward
    }

    enum StepResult: Equatable {
        case target(Position)
        case reachedBoundary
    }

    /// Returns all active (`!isDeleted`) label positions across the entire project in reading order.
    static func activePositions(in snapshot: ProjectSnapshot) -> [Position] {
        var result: [Position] = []
        for (pIdx, page) in snapshot.pages.enumerated() {
            for (lIdx, label) in page.labels.enumerated() where !label.isDeleted {
                result.append(Position(pageIndex: pIdx, labelIndex: lIdx, runtimeId: label.runtimeId))
            }
        }
        return result
    }

    /// Returns all active (`!isDeleted`) proofread label positions matching `filter` across all pages.
    static func filteredProofreadPositions(
        in snapshot: ProjectSnapshot,
        diffByPageName: [String: PageDiffSnapshot],
        filter: ReviewFilterMode
    ) -> [Position] {
        var result: [Position] = []
        for (pIdx, page) in snapshot.pages.enumerated() {
            let changedRuntimeIDs: Set<UInt64>? = {
                guard filter == .changedOnly else { return nil }
                let pageDiff = diffByPageName[page.name]
                    ?? ProofreadTableBuilder.buildV2PageDiff(page: page, categories: snapshot.categories)
                var ids: Set<UInt64> = []
                for entry in pageDiff.entries where entry.status != .unchanged {
                    if let rid = entry.candidateRuntimeId {
                        ids.insert(rid)
                    }
                }
                return ids
            }()

            for (lIdx, label) in page.labels.enumerated() where !label.isDeleted {
                let matches: Bool
                switch filter {
                case .all:
                    matches = true
                case .changedOnly:
                    matches = changedRuntimeIDs?.contains(label.runtimeId) ?? false
                case .unreviewed:
                    matches = !label.proofreadConfirmed
                case .completed:
                    matches = label.proofreadConfirmed
                }
                if matches {
                    result.append(Position(pageIndex: pIdx, labelIndex: lIdx, runtimeId: label.runtimeId))
                }
            }
        }
        return result
    }

    /// Steps one item `forward` or `backward` in `queue` relative to `(currentPageIndex, currentLabelIndex)`.
    /// Works even when the current selection is absent from `queue` (e.g. on an empty page, a deleted label,
    /// or an item that just became confirmed and dropped out of `.unreviewed`).
    static func step(
        in queue: [Position],
        from currentPageIndex: Int?,
        currentLabelIndex: Int?,
        direction: Direction,
        wrapAround: Bool
    ) -> StepResult {
        guard !queue.isEmpty else { return .reachedBoundary }

        guard let curPage = currentPageIndex else {
            return .target(direction == .forward ? queue[0] : queue[queue.count - 1])
        }

        switch direction {
        case .forward:
            if let curLabel = currentLabelIndex {
                if let next = queue.first(where: {
                    $0.pageIndex > curPage || ($0.pageIndex == curPage && $0.labelIndex > curLabel)
                }) {
                    return .target(next)
                }
            } else {
                // On an empty page with no label selected: pick the first label on this page or any later page
                if let next = queue.first(where: { $0.pageIndex >= curPage }) {
                    return .target(next)
                }
            }
            return wrapAround ? .target(queue[0]) : .reachedBoundary

        case .backward:
            if let curLabel = currentLabelIndex {
                if let prev = queue.last(where: {
                    $0.pageIndex < curPage || ($0.pageIndex == curPage && $0.labelIndex < curLabel)
                }) {
                    return .target(prev)
                }
            } else {
                // On an empty page with no label selected: pick the last label on this page or any earlier page
                if let prev = queue.last(where: { $0.pageIndex <= curPage }) {
                    return .target(prev)
                }
            }
            return wrapAround ? .target(queue[queue.count - 1]) : .reachedBoundary
        }
    }
}
