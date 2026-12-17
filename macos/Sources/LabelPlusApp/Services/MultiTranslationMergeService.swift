import Foundation
import LabelPlusEngine

/// Represents one loaded translation source file (`.txt` or MEO `.json`) participating in a multi-file merge.
struct LoadedTranslationSource: Identifiable {
    let id: UUID
    let url: URL
    let fileName: String
    let snapshot: ProjectSnapshot

    init(id: UUID = UUID(), url: URL, snapshot: ProjectSnapshot) {
        self.id = id
        self.url = url
        self.fileName = url.lastPathComponent
        self.snapshot = snapshot
    }

    var nonEmptyPageCount: Int {
        snapshot.pages.filter { !$0.labels.isEmpty }.count
    }

    var totalLabelCount: Int {
        snapshot.pages.reduce(0) { $0 + $1.labels.count }
    }
}

/// Stable page-level identity for a candidate translation so multiple same-basename pages
/// within the same source file (e.g. `chapter01/001.jpg` and `chapter02/001.jpg`) remain distinct.
struct TranslationCandidateID: Hashable {
    let sourceID: UUID
    let pageIndex: Int
}

/// One candidate translation for a specific image coming from one loaded translation file.
struct ImageTranslationCandidate: Identifiable, Equatable {
    let sourceID: UUID
    let pageIndex: Int
    let sourceFileName: String
    let pageNameInSource: String
    let labelCount: Int
    let firstLinePreview: String

    var id: TranslationCandidateID {
        TranslationCandidateID(sourceID: sourceID, pageIndex: pageIndex)
    }
}

/// Per-image alignment slot showing whether an image on disk matched one, multiple, or zero translation files.
struct ImageMergeSlot: Identifiable, Equatable {
    let imageName: String
    let isOnDisk: Bool
    let candidates: [ImageTranslationCandidate]
    var selectedCandidateID: TranslationCandidateID?

    var id: String { imageName }

    var isMatched: Bool {
        selectedCandidateID != nil
    }

    var selectedSourceID: UUID? {
        selectedCandidateID?.sourceID
    }

    var hasSameSourceMultipleMatches: Bool {
        Set(candidates.map(\.sourceID)).count < candidates.count
    }

    var hasConflict: Bool {
        candidates.filter { $0.labelCount > 0 }.count > 1
            || (candidates.count > 1 && candidates.allSatisfy { $0.labelCount == 0 })
            || hasSameSourceMultipleMatches
    }

    var selectedCandidate: ImageTranslationCandidate? {
        guard let selectedCandidateID else { return nil }
        return candidates.first(where: { $0.id == selectedCandidateID })
    }
}

/// Complete merge alignment plan between a project image directory and multiple translation files.
struct MultiTranslationMergePlan {
    let imagesDirectory: URL
    let sources: [LoadedTranslationSource]
    var diskSlots: [ImageMergeSlot]
    var extraSlots: [ImageMergeSlot]
    private let diskSlotIndexByImageName: [String: Int]
    private let extraSlotIndexByImageName: [String: Int]

    init(
        imagesDirectory: URL,
        sources: [LoadedTranslationSource],
        diskSlots: [ImageMergeSlot],
        extraSlots: [ImageMergeSlot],
        diskSlotIndexByImageName: [String: Int]? = nil,
        extraSlotIndexByImageName: [String: Int]? = nil
    ) {
        self.imagesDirectory = imagesDirectory
        self.sources = sources
        self.diskSlots = diskSlots
        self.extraSlots = extraSlots
        self.diskSlotIndexByImageName = diskSlotIndexByImageName
            ?? Dictionary(
                diskSlots.enumerated().map { ($0.element.imageName, $0.offset) },
                uniquingKeysWith: { first, _ in first }
            )
        self.extraSlotIndexByImageName = extraSlotIndexByImageName
            ?? Dictionary(
                extraSlots.enumerated().map { ($0.element.imageName, $0.offset) },
                uniquingKeysWith: { first, _ in first }
            )
    }

    var totalDiskImages: Int { diskSlots.count }
    var matchedDiskImages: Int { diskSlots.filter(\.isMatched).count }
    var unmatchedDiskImages: Int { diskSlots.filter { !$0.isMatched }.count }
    var conflictDiskImages: Int { diskSlots.filter(\.hasConflict).count }

    /// Returns a new plan with only the target slot's `selectedCandidateID` updated in O(1),
    /// reusing precomputed image-name-to-index maps without rescanning disk or traversing all slots.
    func updatingSelection(
        _ candidateID: TranslationCandidateID?,
        for imageName: String
    ) -> MultiTranslationMergePlan {
        var updatedDisk = diskSlots
        var updatedExtra = extraSlots
        var changed = false

        if let idx = diskSlotIndexByImageName[imageName], idx < updatedDisk.count {
            let slot = updatedDisk[idx]
            updatedDisk[idx] = ImageMergeSlot(
                imageName: slot.imageName,
                isOnDisk: slot.isOnDisk,
                candidates: slot.candidates,
                selectedCandidateID: candidateID
            )
            changed = true
        }
        if let idx = extraSlotIndexByImageName[imageName], idx < updatedExtra.count {
            let slot = updatedExtra[idx]
            updatedExtra[idx] = ImageMergeSlot(
                imageName: slot.imageName,
                isOnDisk: slot.isOnDisk,
                candidates: slot.candidates,
                selectedCandidateID: candidateID
            )
            changed = true
        }
        guard changed else { return self }

        return MultiTranslationMergePlan(
            imagesDirectory: imagesDirectory,
            sources: sources,
            diskSlots: updatedDisk,
            extraSlots: updatedExtra,
            diskSlotIndexByImageName: diskSlotIndexByImageName,
            extraSlotIndexByImageName: extraSlotIndexByImageName
        )
    }
}

enum MultiTranslationMergeError: LocalizedError {
    case noPagesToMerge
    case unsupportedProofreadProject(String)

    var errorDescription: String? {
        switch self {
        case .noPagesToMerge:
            return "没有可合并的页面，请先选择包含图片的目录或加载翻译文件。"
        case .unsupportedProofreadProject(let name):
            return "「\(name)」是 v2 校对工程文件，多文件合并仅支持普通翻译稿（.txt / MEO .json）。"
        }
    }
}

/// Loads, aligns, and merges multiple translator `.txt` / `.json` files against a single project image directory.
enum MultiTranslationMergeService {
    static func loadSource(from url: URL) throws -> LoadedTranslationSource {
        if isProofreadProjectFile(path: url.path) {
            throw MultiTranslationMergeError.unsupportedProofreadProject(url.lastPathComponent)
        }
        let session = try DocumentSession.fromFile(path: url.path)
        return LoadedTranslationSource(url: url, snapshot: session.snapshot())
    }

    /// Normalizes a full relative page path (unifies `\` -> `/`, trims leading `./` & `/`, lowercases).
    static func normalizedRelativePathKey(for rawName: String) -> String {
        let unified = rawName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        let components = unified
            .split(separator: "/", omittingEmptySubsequences: true)
            .filter { $0 != "." }
        return components.joined(separator: "/").lowercased()
    }

    /// Normalizes a page name to its lowercased basename (handles Windows backslash paths like `sub\001.jpg`).
    static func normalizedMatchKey(for rawName: String) -> String {
        let rel = normalizedRelativePathKey(for: rawName)
        return (rel as NSString).lastPathComponent
    }

    /// Builds an alignment plan mapping each image in `imagesDirectory` to matching pages across `sources`.
    /// Matching priority:
    /// 1. Exact normalized relative path match.
    /// 2. Basename fallback (retaining all matching pages as distinct page-level candidates).
    static func buildPlan(
        imagesDirectory: URL,
        sources: [LoadedTranslationSource],
        existingSelections: [String: TranslationCandidateID?] = [:]
    ) -> MultiTranslationMergePlan {
        let diskImages = ProjectImageScanner.scanImageFilenames(in: imagesDirectory)
        return buildPlan(
            imagesDirectory: imagesDirectory,
            diskImages: diskImages,
            sources: sources,
            existingSelections: existingSelections
        )
    }

    /// Pure alignment plan builder using a pre-scanned list of disk image names,
    /// allowing callers to reuse cached directory listings across source edits and UI updates.
    static func buildPlan(
        imagesDirectory: URL,
        diskImages: [String],
        sources: [LoadedTranslationSource],
        existingSelections: [String: TranslationCandidateID?] = [:]
    ) -> MultiTranslationMergePlan {
        let diskRelKeys = Set(diskImages.map { normalizedRelativePathKey(for: $0) })
        let diskBaseKeys = Set(diskImages.map { normalizedMatchKey(for: $0) })

        // Index pages by both full normalized relative path and basename for O(1) lookup.
        var candidatesByRelKey: [String: [ImageTranslationCandidate]] = [:]
        var candidatesByBaseKey: [String: [ImageTranslationCandidate]] = [:]
        var extraNamesByRelKey: [String: String] = [:]

        for source in sources {
            for (pageIndex, page) in source.snapshot.pages.enumerated() {
                let relKey = normalizedRelativePathKey(for: page.name)
                let baseKey = normalizedMatchKey(for: page.name)
                let preview = page.labels
                    .first(where: { !$0.effectiveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?
                    .effectiveText
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\n", with: " ↵ ") ?? ""
                let candidate = ImageTranslationCandidate(
                    sourceID: source.id,
                    pageIndex: pageIndex,
                    sourceFileName: source.fileName,
                    pageNameInSource: page.name,
                    labelCount: page.labels.count,
                    firstLinePreview: String(preview.prefix(48))
                )
                candidatesByRelKey[relKey, default: []].append(candidate)
                candidatesByBaseKey[baseKey, default: []].append(candidate)
                if !diskRelKeys.contains(relKey) && !diskBaseKeys.contains(baseKey),
                   extraNamesByRelKey[relKey] == nil {
                    extraNamesByRelKey[relKey] = page.name
                }
            }
        }

        func resolveDefaultSelection(
            imageName: String,
            candidates: [ImageTranslationCandidate]
        ) -> TranslationCandidateID? {
            if let existingEntry = existingSelections[imageName] {
                if let keptID = existingEntry, candidates.contains(where: { $0.id == keptID }) {
                    return keptID
                }
                if existingEntry == nil {
                    return nil
                }
            }
            // Prefer the first candidate that actually has labels for this page; fall back to first match.
            if let nonEmpty = candidates.first(where: { $0.labelCount > 0 }) {
                return nonEmpty.id
            }
            return candidates.first?.id
        }

        let diskSlots: [ImageMergeSlot] = diskImages.map { imageName in
            let relKey = normalizedRelativePathKey(for: imageName)
            let baseKey = normalizedMatchKey(for: imageName)
            let exactRelMatches = candidatesByRelKey[relKey] ?? []
            let cands: [ImageTranslationCandidate]
            if !exactRelMatches.isEmpty {
                // If an exact normalized path match exists, prefer it unless another basename candidate
                // also exists for flat disk names (where relKey == baseKey, e.g. `1.jpg` vs `sub\1.jpg`).
                if relKey == baseKey {
                    let baseMatches = candidatesByBaseKey[baseKey] ?? exactRelMatches
                    cands = baseMatches
                } else {
                    cands = exactRelMatches
                }
            } else {
                cands = candidatesByBaseKey[baseKey] ?? []
            }
            return ImageMergeSlot(
                imageName: imageName,
                isOnDisk: true,
                candidates: cands,
                selectedCandidateID: resolveDefaultSelection(imageName: imageName, candidates: cands)
            )
        }

        let sortedExtraNames = ProjectImageScanner.naturalSort(Array(extraNamesByRelKey.values))
        let extraSlots: [ImageMergeSlot] = sortedExtraNames.map { pageName in
            let relKey = normalizedRelativePathKey(for: pageName)
            let cands = candidatesByRelKey[relKey] ?? []
            return ImageMergeSlot(
                imageName: pageName,
                isOnDisk: false,
                candidates: cands,
                selectedCandidateID: resolveDefaultSelection(imageName: pageName, candidates: cands)
            )
        }

        return MultiTranslationMergePlan(
            imagesDirectory: imagesDirectory,
            sources: sources,
            diskSlots: diskSlots,
            extraSlots: extraSlots
        )
    }

    /// Merges the selected slots into a brand-new `DocumentSession`, unifying categories by name
    /// and remapping every label's `categoryIndex` seamlessly in O(1) per page/label.
    static func buildMergedSession(
        plan: MultiTranslationMergePlan,
        includeUnmatchedDiskImages: Bool = true,
        includeExtraNonDiskPages: Bool = false,
        presets: [CategoryPreset],
        defaultFormat: DocumentFormat = .lpText
    ) throws -> DocumentSession {
        let sourceByID = Dictionary(
            plan.sources.map { ($0.id, $0) },
            uniquingKeysWith: { _, last in last }
        )

        var targetSlots: [ImageMergeSlot] = plan.diskSlots.filter {
            includeUnmatchedDiskImages || $0.selectedCandidateID != nil
        }
        if includeExtraNonDiskPages {
            targetSlots.append(contentsOf: plan.extraSlots.filter { $0.selectedCandidateID != nil })
        }

        guard !targetSlots.isEmpty else {
            throw MultiTranslationMergeError.noPagesToMerge
        }

        // 1. Unify categories across all sources (preserving order & matching preset colors).
        var unifiedPresets: [CategoryPreset] = []
        var catIndexByName: [String: UInt32] = [:]
        let presetColorByName: [String: String] = Dictionary(
            presets.map { ($0.name.trimmingCharacters(in: .whitespacesAndNewlines), $0.colorHex) },
            uniquingKeysWith: { _, last in last }
        )

        for source in plan.sources {
            for cat in source.snapshot.categories {
                let name = cat.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, catIndexByName[name] == nil else { continue }
                let idx = UInt32(unifiedPresets.count)
                catIndexByName[name] = idx
                let colorHex = presetColorByName[name] ?? cat.colorHex
                unifiedPresets.append(CategoryPreset(name: name, colorHex: colorHex))
            }
        }
        if unifiedPresets.isEmpty {
            unifiedPresets = presets
            for (idx, preset) in presets.enumerated() {
                catIndexByName[preset.name.trimmingCharacters(in: .whitespacesAndNewlines)] = UInt32(idx)
            }
        }

        // Precompute per-source category index remap table once (R8).
        var categoryRemapBySourceID: [UUID: [UInt32: UInt32]] = [:]
        categoryRemapBySourceID.reserveCapacity(plan.sources.count)
        for source in plan.sources {
            var remap: [UInt32: UInt32] = [:]
            remap.reserveCapacity(source.snapshot.categories.count)
            for cat in source.snapshot.categories {
                let name = cat.name.trimmingCharacters(in: .whitespacesAndNewlines)
                remap[cat.index] = catIndexByName[name] ?? 0
            }
            categoryRemapBySourceID[source.id] = remap
        }

        let pageNames = targetSlots.map(\.imageName)
        let session = try DocumentSession.withPresetsAndPages(
            presets: unifiedPresets,
            pageNames: pageNames,
            defaultFormat: defaultFormat
        )

        // 2. Merge unique non-empty project comments
        var seenComments = Set<String>()
        var mergedComments: [String] = []
        for source in plan.sources {
            let trimmed = source.snapshot.comment.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seenComments.insert(trimmed).inserted {
                mergedComments.append(trimmed)
            }
        }
        if !mergedComments.isEmpty {
            try session.setComment(comment: mergedComments.joined(separator: "\n"))
        }

        // 3. Populate labels for each page directly via O(1) pageIndex & precomputed category remap.
        for (pageIdx, slot) in targetSlots.enumerated() {
            guard let candidateID = slot.selectedCandidateID,
                  let source = sourceByID[candidateID.sourceID],
                  candidateID.pageIndex >= 0,
                  candidateID.pageIndex < source.snapshot.pages.count else {
                continue
            }
            let sourcePage = source.snapshot.pages[candidateID.pageIndex]
            let remap = categoryRemapBySourceID[source.id] ?? [:]
            for label in sourcePage.labels where !label.isDeleted {
                let targetCat = remap[label.categoryIndex] ?? 0
                _ = try session.addLabel(
                    pageIndex: UInt32(pageIdx),
                    x: min(max(label.x, 0.0), 1.0),
                    y: min(max(label.y, 0.0), 1.0),
                    categoryIndex: targetCat,
                    translation: label.effectiveText
                )
            }
        }

        session.markRecovered(targetFormat: defaultFormat)
        return session
    }
}
