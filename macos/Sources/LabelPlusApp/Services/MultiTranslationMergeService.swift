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

/// Thin macOS facade delegating multi-translation alignment and session merging to `LabelPlusEngine`.
enum MultiTranslationMergeService {
    static func loadSource(from url: URL) throws -> LoadedTranslationSource {
        if isProofreadProjectFile(path: url.path) {
            throw MultiTranslationMergeError.unsupportedProofreadProject(url.lastPathComponent)
        }
        let session = try DocumentSession.fromFile(path: url.path)
        return LoadedTranslationSource(url: url, snapshot: session.snapshot())
    }

    static func normalizedRelativePathKey(for rawName: String) -> String {
        LabelPlusEngine.normalizeMergeRelativePath(rawName: rawName)
    }

    static func normalizedMatchKey(for rawName: String) -> String {
        LabelPlusEngine.normalizeMergeBasename(rawName: rawName)
    }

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

    static func buildPlan(
        imagesDirectory: URL,
        diskImages: [String],
        sources: [LoadedTranslationSource],
        existingSelections: [String: TranslationCandidateID?] = [:]
    ) -> MultiTranslationMergePlan {
        let uuidByString = Dictionary(
            sources.map { ($0.id.uuidString, $0.id) },
            uniquingKeysWith: { first, _ in first }
        )
        let engineSources = sources.map {
            MergeSourceInput(
                sourceId: $0.id.uuidString,
                fileName: $0.fileName,
                snapshot: $0.snapshot
            )
        }
        let engineSelections = existingSelections.map { imageName, selectedID in
            MergeSlotSelection(
                imageName: imageName,
                selectedCandidate: selectedID.map {
                    MergeCandidateRef(sourceId: $0.sourceID.uuidString, pageIndex: UInt32($0.pageIndex))
                }
            )
        }

        let result = LabelPlusEngine.buildMultiMergePlan(
            diskImages: diskImages,
            sources: engineSources,
            existingSelections: engineSelections
        )

        func mapSlot(_ slot: MergeImageSlot) -> ImageMergeSlot {
            let candidates: [ImageTranslationCandidate] = slot.candidates.compactMap { cand in
                guard let uuid = uuidByString[cand.sourceId] ?? UUID(uuidString: cand.sourceId) else {
                    return nil
                }
                return ImageTranslationCandidate(
                    sourceID: uuid,
                    pageIndex: Int(cand.pageIndex),
                    sourceFileName: cand.sourceFileName,
                    pageNameInSource: cand.pageNameInSource,
                    labelCount: Int(cand.labelCount),
                    firstLinePreview: cand.firstLinePreview
                )
            }
            let selectedID: TranslationCandidateID? = slot.selectedCandidate.flatMap { ref in
                guard let uuid = uuidByString[ref.sourceId] ?? UUID(uuidString: ref.sourceId) else {
                    return nil
                }
                return TranslationCandidateID(sourceID: uuid, pageIndex: Int(ref.pageIndex))
            }
            return ImageMergeSlot(
                imageName: slot.imageName,
                isOnDisk: slot.isOnDisk,
                candidates: candidates,
                selectedCandidateID: selectedID
            )
        }

        return MultiTranslationMergePlan(
            imagesDirectory: imagesDirectory,
            sources: sources,
            diskSlots: result.diskSlots.map(mapSlot),
            extraSlots: result.extraSlots.map(mapSlot)
        )
    }

    static func buildMergedSession(
        plan: MultiTranslationMergePlan,
        includeUnmatchedDiskImages: Bool = true,
        includeExtraNonDiskPages: Bool = false,
        presets: [CategoryPreset],
        defaultFormat: DocumentFormat = .lpText
    ) throws -> DocumentSession {
        var targetSlots: [ImageMergeSlot] = plan.diskSlots.filter {
            includeUnmatchedDiskImages || $0.selectedCandidateID != nil
        }
        if includeExtraNonDiskPages {
            targetSlots.append(contentsOf: plan.extraSlots.filter { $0.selectedCandidateID != nil })
        }
        guard !targetSlots.isEmpty else {
            throw MultiTranslationMergeError.noPagesToMerge
        }

        let engineSources = plan.sources.map {
            MergeSourceInput(
                sourceId: $0.id.uuidString,
                fileName: $0.fileName,
                snapshot: $0.snapshot
            )
        }
        let engineTargets = targetSlots.map { slot in
            MergeTargetSlot(
                imageName: slot.imageName,
                selectedCandidate: slot.selectedCandidateID.map {
                    MergeCandidateRef(sourceId: $0.sourceID.uuidString, pageIndex: UInt32($0.pageIndex))
                }
            )
        }

        return try LabelPlusEngine.buildMergedDocumentSession(
            sources: engineSources,
            targetSlots: engineTargets,
            presets: presets,
            defaultFormat: defaultFormat
        )
    }
}
