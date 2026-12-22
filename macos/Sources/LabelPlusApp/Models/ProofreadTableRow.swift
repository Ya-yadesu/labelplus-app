import Foundation
import LabelPlusEngine

/// Presentation row for the two-column Proofread Correspondence Table ("翻译 | 校对").
///
/// Backed by a v2 proofread project (`DocumentSession` with `sessionKind == .proofread`), using exact
/// `originIndex` / `originText` / `isDeleted` / `proofreadConfirmed` data.
struct ProofreadTableRow: Identifiable, Equatable {
    enum ChangeKind: Equatable {
        case unchanged
        case modified(textChanged: Bool, positionChanged: Bool, categoryChanged: Bool)
        case added
        case deleted
    }

    enum RestoreAction: Equatable {
        case v2SoftDeleted(rawLabelIndex: Int)
    }

    let id: String
    let kind: ChangeKind

    // Left column: frozen translation baseline (nil for proofread-added labels)
    let translationNumber: Int?
    let translationText: String?
    let translationCategoryName: String?

    // Right column: editable proofread layer with sequential display numbering (nil for deleted labels)
    let proofreadDisplayNumber: Int?
    let proofreadRawIndex: Int?
    let proofreadRuntimeId: UInt64?
    let proofreadText: String?
    let proofreadCategoryIndex: UInt32?
    let isConfirmed: Bool
    let isMarked: Bool

    // Category index used to bucket this row in Group View
    let groupCategoryIndex: UInt32

    // Restore payload when `kind == .deleted`
    let restoreAction: RestoreAction?

    // Backing diff entry for editor reference diff pane & revert action
    let diffEntry: LabelDiffEntry?

    var isDeleted: Bool { kind == .deleted }
    var isAdded: Bool { kind == .added }
    var isChanged: Bool { kind != .unchanged }
}

enum ProofreadTableBuilder {
    /// Maps each active (`!isDeleted`) raw label index on `page` to its 1-based sequential display number.
    static func displayNumberMap(for page: PageSnapshot) -> [Int: Int] {
        var map: [Int: Int] = [:]
        map.reserveCapacity(page.labels.count)
        var nextNumber = 1
        for (rawIdx, label) in page.labels.enumerated() where !label.isDeleted {
            map[rawIdx] = nextNumber
            nextNumber += 1
        }
        return map
    }

    /// Returns the 1-based sequential display number of `rawIndex` on `page`, or `nil` if deleted/out of bounds.
    static func displayNumber(forRawLabelIndex rawIndex: Int, in page: PageSnapshot) -> Int? {
        guard page.labels.indices.contains(rawIndex), !page.labels[rawIndex].isDeleted else {
            return nil
        }
        var count = 0
        for idx in 0...rawIndex where !page.labels[idx].isDeleted {
            count += 1
        }
        return count
    }

    /// Returns all raw label indices that are active (`!isDeleted`) in order.
    static func activeLabelIndices(in page: PageSnapshot) -> [Int] {
        page.labels.enumerated().compactMap { $0.element.isDeleted ? nil : $0.offset }
    }

    /// Finds the adjacent active (`!isDeleted`) raw label index stepping by `delta` (`-1` or `+1`),
    /// skipping any soft-deleted slots in between.
    static func adjacentActiveLabelIndex(from rawIndex: Int, delta: Int, in page: PageSnapshot) -> Int? {
        guard delta != 0 else { return nil }
        let active = activeLabelIndices(in: page)
        guard let pos = active.firstIndex(of: rawIndex) else { return nil }
        let targetPos = pos + delta
        guard active.indices.contains(targetPos) else { return nil }
        return active[targetPos]
    }

    // MARK: - v2 Proofread Project Diff Facades (Engine-Backed)

    static func buildV2ProjectDiff(session: DocumentSession) throws -> ProjectDiffSnapshot {
        try session.proofreadProjectDiff()
    }

    static func buildV2ProjectDiff(snapshot: ProjectSnapshot) -> ProjectDiffSnapshot {
        LabelPlusEngine.diffV2ProofreadProject(snapshot: snapshot)
    }

    static func buildV2PageDiff(
        session: DocumentSession,
        pageIndex: Int
    ) throws -> PageDiffSnapshot {
        guard let index = UInt32(exactly: pageIndex) else {
            throw EngineError.InvalidArgument(message: "Invalid page index: \(pageIndex)")
        }
        return try session.proofreadPageDiff(pageIndex: index)
    }

    static func buildV2PageDiff(
        page: PageSnapshot,
        categories: [CategorySnapshot]
    ) -> PageDiffSnapshot {
        LabelPlusEngine.diffV2ProofreadPage(page: page, categories: categories)
    }

    // MARK: - Unified Table Row Builders

    static func buildRowsForV2(
        page: PageSnapshot,
        categories: [CategorySnapshot],
        pageDiff: PageDiffSnapshot?,
        markedLabelIDs: Set<UInt64>,
        filter: ReviewFilterMode
    ) -> [ProofreadTableRow] {
        let resolvedDiff = pageDiff ?? buildV2PageDiff(page: page, categories: categories)
        let catNames: [UInt32: String] = Dictionary(
            uniqueKeysWithValues: categories.map { ($0.index, $0.name) }
        )

        var diffByRuntimeID: [UInt64: LabelDiffEntry] = [:]
        diffByRuntimeID.reserveCapacity(resolvedDiff.entries.count)
        for entry in resolvedDiff.entries {
            if let rid = entry.candidateRuntimeId {
                diffByRuntimeID[rid] = entry
            }
        }

        var rows: [ProofreadTableRow] = []
        rows.reserveCapacity(page.labels.count)
        var nextDisplayNumber = 1

        for (rawIdx, label) in page.labels.enumerated() {
            let entry = diffByRuntimeID[label.runtimeId]
            let row: ProofreadTableRow

            if label.isDeleted {
                let refCatIndex = label.originCategoryIndex ?? label.categoryIndex
                row = ProofreadTableRow(
                    id: "v2-\(label.runtimeId)",
                    kind: .deleted,
                    translationNumber: label.originIndex.map { Int($0) + 1 },
                    translationText: label.originText ?? label.effectiveText,
                    translationCategoryName: catNames[refCatIndex],
                    proofreadDisplayNumber: nil,
                    proofreadRawIndex: nil,
                    proofreadRuntimeId: nil,
                    proofreadText: nil,
                    proofreadCategoryIndex: nil,
                    isConfirmed: false,
                    isMarked: false,
                    groupCategoryIndex: refCatIndex,
                    restoreAction: .v2SoftDeleted(rawLabelIndex: rawIdx),
                    diffEntry: entry
                )
            } else {
                let displayNum = nextDisplayNumber
                nextDisplayNumber += 1

                let kind: ProofreadTableRow.ChangeKind
                let transNum: Int?
                let transText: String?
                let transCatName: String?

                if let originIdx = label.originIndex {
                    transNum = Int(originIdx) + 1
                    transText = label.originText ?? ""
                    transCatName = catNames[label.originCategoryIndex ?? label.categoryIndex]
                    if let entry, entry.status == .modified {
                        kind = .modified(
                            textChanged: entry.textChanged,
                            positionChanged: entry.positionChanged,
                            categoryChanged: entry.categoryChanged
                        )
                    } else {
                        kind = .unchanged
                    }
                } else {
                    transNum = nil
                    transText = nil
                    transCatName = nil
                    kind = .added
                }

                row = ProofreadTableRow(
                    id: "v2-\(label.runtimeId)",
                    kind: kind,
                    translationNumber: transNum,
                    translationText: transText,
                    translationCategoryName: transCatName,
                    proofreadDisplayNumber: displayNum,
                    proofreadRawIndex: rawIdx,
                    proofreadRuntimeId: label.runtimeId,
                    proofreadText: label.effectiveText,
                    proofreadCategoryIndex: label.categoryIndex,
                    isConfirmed: label.proofreadConfirmed,
                    isMarked: markedLabelIDs.contains(label.runtimeId),
                    groupCategoryIndex: label.categoryIndex,
                    restoreAction: nil,
                    diffEntry: entry
                )
            }

            if matchesFilter(row, filter: filter) {
                rows.append(row)
            }
        }

        return rows
    }


    private static func matchesFilter(_ row: ProofreadTableRow, filter: ReviewFilterMode) -> Bool {
        switch filter {
        case .all:
            return true
        case .changedOnly:
            return row.isChanged
        case .unreviewed:
            if row.isDeleted { return true }
            return !row.isConfirmed
        case .completed:
            return !row.isDeleted && row.isConfirmed
        }
    }

    // MARK: - Character-level inline diff (Engine-Backed)

    static func computeInlineTextDiff(old: String, new: String) -> [DiffSegment] {
        LabelPlusEngine.computeInlineTextDiff(oldText: old, newText: new)
    }
}
