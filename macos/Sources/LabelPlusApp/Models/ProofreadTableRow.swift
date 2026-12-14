import Foundation
import LabelPlusEngine

/// Unified presentation row for the two-column Proofread Correspondence Table ("翻译 | 校对").
///
/// Backed by either:
/// - A v2 proofread project (`DocumentSession` with `sessionKind == .proofread`), using exact
///   `originIndex` / `originText` / `isDeleted` / `proofreadConfirmed` data; or
/// - A legacy dual-file proofread session (`.txt` + `.review.json`), adapting `PageDiffSnapshot`.
struct ProofreadTableRow: Identifiable, Equatable {
    enum ChangeKind: Equatable {
        case unchanged
        case modified(textChanged: Bool, positionChanged: Bool, categoryChanged: Bool)
        case added
        case deleted
    }

    enum RestoreAction: Equatable {
        case v2SoftDeleted(rawLabelIndex: Int)
        case legacyDeletedReference(LabelDiffEntry)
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
    static let positionChangedEpsilon: Double = 0.015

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

    // MARK: - v2 Proofread Project Diff Synthesis

    static func buildV2ProjectDiff(snapshot: ProjectSnapshot) -> ProjectDiffSnapshot {
        var pages: [PageDiffSnapshot] = []
        pages.reserveCapacity(snapshot.pages.count)
        var totalUnchanged: UInt32 = 0
        var totalModified: UInt32 = 0
        var totalAdded: UInt32 = 0
        var totalDeleted: UInt32 = 0

        for page in snapshot.pages {
            let pageDiff = buildV2PageDiff(page: page, categories: snapshot.categories)
            totalUnchanged += pageDiff.unchangedCount
            totalModified += pageDiff.modifiedCount
            totalAdded += pageDiff.addedCount
            totalDeleted += pageDiff.deletedCount
            pages.append(pageDiff)
        }

        return ProjectDiffSnapshot(
            pages: pages,
            totalUnchanged: totalUnchanged,
            totalModified: totalModified,
            totalAdded: totalAdded,
            totalDeleted: totalDeleted
        )
    }

    static func buildV2PageDiff(
        page: PageSnapshot,
        categories: [CategorySnapshot]
    ) -> PageDiffSnapshot {
        let catNames: [UInt32: String] = Dictionary(
            uniqueKeysWithValues: categories.map { ($0.index, $0.name) }
        )

        var entries: [LabelDiffEntry] = []
        entries.reserveCapacity(page.labels.count)
        var unchangedCount: UInt32 = 0
        var modifiedCount: UInt32 = 0
        var addedCount: UInt32 = 0
        var deletedCount: UInt32 = 0

        for (rawIdx, label) in page.labels.enumerated() {
            let candCatName = catNames[label.categoryIndex]
            if label.isDeleted {
                deletedCount += 1
                let refCatIndex = label.originCategoryIndex ?? label.categoryIndex
                let refCatName = catNames[refCatIndex]
                let refText = label.originText ?? label.effectiveText
                let textDiff: [DiffSegment] = refText.isEmpty
                    ? []
                    : [DiffSegment(kind: .delete, text: refText)]
                entries.append(
                    LabelDiffEntry(
                        status: .deleted,
                        referenceIndex: label.originIndex,
                        candidateIndex: nil,
                        candidateRuntimeId: label.runtimeId,
                        referenceX: label.originX ?? label.x,
                        referenceY: label.originY ?? label.y,
                        candidateX: nil,
                        candidateY: nil,
                        referenceCategoryName: refCatName,
                        candidateCategoryName: nil,
                        referenceText: refText,
                        candidateText: "",
                        textChanged: true,
                        positionChanged: false,
                        categoryChanged: false,
                        textDiff: textDiff
                    )
                )
            } else if let originIdx = label.originIndex {
                let refText = label.originText ?? ""
                let candText = label.effectiveText
                let refX = label.originX ?? label.x
                let refY = label.originY ?? label.y
                let refCatIndex = label.originCategoryIndex ?? label.categoryIndex
                let refCatName = catNames[refCatIndex]

                let textChanged = refText != candText
                let positionChanged = hypot(refX - label.x, refY - label.y) > positionChangedEpsilon
                let categoryChanged = refCatIndex != label.categoryIndex

                let status: LabelDiffStatus
                let textDiff: [DiffSegment]
                if textChanged || positionChanged || categoryChanged {
                    modifiedCount += 1
                    status = .modified
                    textDiff = textChanged ? computeInlineTextDiff(old: refText, new: candText) : []
                } else {
                    unchangedCount += 1
                    status = .unchanged
                    textDiff = []
                }

                entries.append(
                    LabelDiffEntry(
                        status: status,
                        referenceIndex: originIdx,
                        candidateIndex: UInt32(rawIdx),
                        candidateRuntimeId: label.runtimeId,
                        referenceX: refX,
                        referenceY: refY,
                        candidateX: label.x,
                        candidateY: label.y,
                        referenceCategoryName: refCatName,
                        candidateCategoryName: candCatName,
                        referenceText: refText,
                        candidateText: candText,
                        textChanged: textChanged,
                        positionChanged: positionChanged,
                        categoryChanged: categoryChanged,
                        textDiff: textDiff
                    )
                )
            } else {
                addedCount += 1
                let candText = label.effectiveText
                let textDiff: [DiffSegment] = candText.isEmpty
                    ? []
                    : [DiffSegment(kind: .insert, text: candText)]
                entries.append(
                    LabelDiffEntry(
                        status: .added,
                        referenceIndex: nil,
                        candidateIndex: UInt32(rawIdx),
                        candidateRuntimeId: label.runtimeId,
                        referenceX: nil,
                        referenceY: nil,
                        candidateX: label.x,
                        candidateY: label.y,
                        referenceCategoryName: nil,
                        candidateCategoryName: candCatName,
                        referenceText: "",
                        candidateText: candText,
                        textChanged: true,
                        positionChanged: false,
                        categoryChanged: false,
                        textDiff: textDiff
                    )
                )
            }
        }

        return PageDiffSnapshot(
            pageName: page.name,
            entries: entries,
            unchangedCount: unchangedCount,
            modifiedCount: modifiedCount,
            addedCount: addedCount,
            deletedCount: deletedCount
        )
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

    static func buildRowsForLegacy(
        page: PageSnapshot,
        categories: [CategorySnapshot],
        pageDiff: PageDiffSnapshot?,
        completedIDs: Set<UInt64>,
        markedLabelIDs: Set<UInt64>,
        filter: ReviewFilterMode
    ) -> [ProofreadTableRow] {
        guard let pageDiff else {
            // Graceful fallback during transient nil-diff frames so the table never flashes blank.
            var fallbackRows: [ProofreadTableRow] = []
            fallbackRows.reserveCapacity(page.labels.count)
            for (idx, label) in page.labels.enumerated() where !label.isDeleted {
                let row = ProofreadTableRow(
                    id: "legacy-fallback-\(label.runtimeId)",
                    kind: .unchanged,
                    translationNumber: nil,
                    translationText: nil,
                    translationCategoryName: nil,
                    proofreadDisplayNumber: fallbackRows.count + 1,
                    proofreadRawIndex: idx,
                    proofreadRuntimeId: label.runtimeId,
                    proofreadText: label.effectiveText,
                    proofreadCategoryIndex: label.categoryIndex,
                    isConfirmed: completedIDs.contains(label.runtimeId),
                    isMarked: markedLabelIDs.contains(label.runtimeId),
                    groupCategoryIndex: label.categoryIndex,
                    restoreAction: nil,
                    diffEntry: nil
                )
                if matchesFilter(row, filter: filter) {
                    fallbackRows.append(row)
                }
            }
            return fallbackRows
        }
        let catIndexByName: [String: UInt32] = Dictionary(
            categories.map { ($0.name, $0.index) },
            uniquingKeysWith: { first, _ in first }
        )
        let fallbackCat = categories.first?.index ?? 0

        // Separate active candidate entries (ordered by candidateIndex so proofread display
        // numbers strictly increase 1, 2, 3...) and deleted reference entries (ordered by referenceIndex).
        let activeEntries = pageDiff.entries
            .filter { entry in
                if let candIdx = entry.candidateIndex.map(Int.init) {
                    return candIdx >= 0 && candIdx < page.labels.count
                }
                return false
            }
            .sorted { ($0.candidateIndex ?? 0) < ($1.candidateIndex ?? 0) }

        let deletedEntries = pageDiff.entries
            .filter { $0.status == .deleted && $0.candidateIndex == nil }
            .sorted { ($0.referenceIndex ?? 0) < ($1.referenceIndex ?? 0) }

        // Interleave deleted reference entries right after all active entries whose referenceIndex
        // precedes them, preserving natural correspondence order (e.g. 1, 2, 3, ~~4~~, 5->4).
        var orderedEntries: [LabelDiffEntry] = []
        orderedEntries.reserveCapacity(activeEntries.count + deletedEntries.count)

        // Suffix minimum of matched reference indices across remaining active entries.
        var suffixMinRef = Array(repeating: UInt32.max, count: activeEntries.count + 1)
        if !activeEntries.isEmpty {
            for i in stride(from: activeEntries.count - 1, through: 0, by: -1) {
                let refVal = activeEntries[i].referenceIndex ?? UInt32.max
                suffixMinRef[i] = min(refVal, suffixMinRef[i + 1])
            }
        }

        var delCursor = 0
        for (i, active) in activeEntries.enumerated() {
            while delCursor < deletedEntries.count,
                  let delRef = deletedEntries[delCursor].referenceIndex,
                  delRef < suffixMinRef[i] {
                orderedEntries.append(deletedEntries[delCursor])
                delCursor += 1
            }
            orderedEntries.append(active)
        }
        while delCursor < deletedEntries.count {
            orderedEntries.append(deletedEntries[delCursor])
            delCursor += 1
        }

        var rows: [ProofreadTableRow] = []
        rows.reserveCapacity(orderedEntries.count)
        var nextDisplayNumber = 1

        for entry in orderedEntries {
            let row: ProofreadTableRow
            if let candIdx = entry.candidateIndex.map(Int.init),
               candIdx < page.labels.count {
                let label = page.labels[candIdx]
                let displayNum = nextDisplayNumber
                nextDisplayNumber += 1

                let kind: ProofreadTableRow.ChangeKind
                switch entry.status {
                case .unchanged:
                    kind = .unchanged
                case .added:
                    kind = .added
                case .modified:
                    kind = .modified(
                        textChanged: entry.textChanged,
                        positionChanged: entry.positionChanged,
                        categoryChanged: entry.categoryChanged
                    )
                case .deleted:
                    kind = .deleted
                }

                row = ProofreadTableRow(
                    id: "legacy-c-\(label.runtimeId)",
                    kind: kind,
                    translationNumber: entry.referenceIndex.map { Int($0) + 1 },
                    translationText: entry.referenceIndex != nil ? entry.referenceText : nil,
                    translationCategoryName: entry.referenceCategoryName,
                    proofreadDisplayNumber: displayNum,
                    proofreadRawIndex: candIdx,
                    proofreadRuntimeId: label.runtimeId,
                    proofreadText: label.effectiveText,
                    proofreadCategoryIndex: label.categoryIndex,
                    isConfirmed: completedIDs.contains(label.runtimeId),
                    isMarked: markedLabelIDs.contains(label.runtimeId),
                    groupCategoryIndex: label.categoryIndex,
                    restoreAction: nil,
                    diffEntry: entry
                )
            } else {
                let refIdx = entry.referenceIndex ?? 0
                let groupCat = entry.referenceCategoryName.flatMap { catIndexByName[$0] } ?? fallbackCat
                row = ProofreadTableRow(
                    id: "legacy-d-\(refIdx)",
                    kind: .deleted,
                    translationNumber: Int(refIdx) + 1,
                    translationText: entry.referenceText,
                    translationCategoryName: entry.referenceCategoryName,
                    proofreadDisplayNumber: nil,
                    proofreadRawIndex: nil,
                    proofreadRuntimeId: nil,
                    proofreadText: nil,
                    proofreadCategoryIndex: nil,
                    isConfirmed: false,
                    isMarked: false,
                    groupCategoryIndex: groupCat,
                    restoreAction: .legacyDeletedReference(entry),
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

    // MARK: - Character-level inline diff (mirrors engine/src/diff.rs)

    static func computeInlineTextDiff(old: String, new: String) -> [DiffSegment] {
        if old == new {
            return old.isEmpty ? [] : [DiffSegment(kind: .equal, text: old)]
        }

        let a = Array(old)
        let b = Array(new)
        let n = a.count
        let m = b.count

        var prefix = 0
        while prefix < n && prefix < m && a[prefix] == b[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < (n - prefix) && suffix < (m - prefix) && a[n - 1 - suffix] == b[m - 1 - suffix] {
            suffix += 1
        }

        var segments: [DiffSegment] = []
        func append(_ kind: DiffSegmentKind, _ text: String) {
            guard !text.isEmpty else { return }
            if let last = segments.last, last.kind == kind {
                segments[segments.count - 1] = DiffSegment(kind: kind, text: last.text + text)
            } else {
                segments.append(DiffSegment(kind: kind, text: text))
            }
        }

        if prefix > 0 {
            append(.equal, String(a[0..<prefix]))
        }

        let aMid = Array(a[prefix..<(n - suffix)])
        let bMid = Array(b[prefix..<(m - suffix)])
        let na = aMid.count
        let nb = bMid.count

        if na == 0 && nb > 0 {
            append(.insert, String(bMid))
        } else if nb == 0 && na > 0 {
            append(.delete, String(aMid))
        } else if na * nb <= 250_000 {
            var dp = Array(repeating: Array(repeating: 0, count: nb + 1), count: na + 1)
            for i in stride(from: na - 1, through: 0, by: -1) {
                for j in stride(from: nb - 1, through: 0, by: -1) {
                    if aMid[i] == bMid[j] {
                        dp[i][j] = dp[i + 1][j + 1] + 1
                    } else {
                        dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                    }
                }
            }
            var i = 0
            var j = 0
            while i < na && j < nb {
                if aMid[i] == bMid[j] {
                    append(.equal, String(aMid[i]))
                    i += 1
                    j += 1
                } else if dp[i + 1][j] >= dp[i][j + 1] {
                    append(.delete, String(aMid[i]))
                    i += 1
                } else {
                    append(.insert, String(bMid[j]))
                    j += 1
                }
            }
            while i < na {
                append(.delete, String(aMid[i]))
                i += 1
            }
            while j < nb {
                append(.insert, String(bMid[j]))
                j += 1
            }
        } else {
            append(.delete, String(aMid))
            append(.insert, String(bMid))
        }

        if suffix > 0 {
            append(.equal, String(a[(n - suffix)..<n]))
        }

        return segments
    }
}
