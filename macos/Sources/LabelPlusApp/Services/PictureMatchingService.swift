import Foundation
import LabelPlusEngine

struct SafeRenameOperation: Equatable {
    let pageIndex: Int
    let newName: String
}

/// Thin macOS facade delegating intelligent filename remapping and collision-free rename
/// planning to `LabelPlusEngine`, while resolving case-insensitive OS paths when a directory is given.
enum PictureMatchingService {
    /// Produces collision-free non-repeating rename suggestions for missing page names.
    /// When `directory` is provided, checks actual OS filesystem resolution (`safeImageURL`)
    /// so case-insensitive APFS volumes treat `001.JPG` ↔ `001.jpg` consistently with the canvas.
    static func suggestRemaps(
        pages: [PageSnapshot],
        availableImages: [String],
        directory: URL? = nil
    ) -> [PictureRemapSuggestion] {
        let pageNames = pages.map(\.name)
        let existingPageIndices: [UInt32]?
        let occupiedAvailableImages: [String]

        if let dir = directory {
            var existingIndices: [UInt32] = []
            var occupiedPaths = Set<String>()
            for (idx, page) in pages.enumerated() {
                if let resolved = WorkspaceViewModel.safeImageURL(in: dir, pageName: page.name) {
                    existingIndices.append(UInt32(idx))
                    occupiedPaths.insert(resolved.path)
                }
            }
            existingPageIndices = existingIndices
            occupiedAvailableImages = availableImages.filter { diskName in
                guard let resolved = WorkspaceViewModel.safeImageURL(in: dir, pageName: diskName) else {
                    return false
                }
                return occupiedPaths.contains(resolved.path)
            }
        } else {
            existingPageIndices = nil
            occupiedAvailableImages = []
        }

        return LabelPlusEngine.suggestPictureRemaps(
            pageNames: pageNames,
            existingPageIndices: existingPageIndices,
            availableImages: availableImages,
            occupiedAvailableImages: occupiedAvailableImages
        )
    }

    /// Converts a dictionary of `[pageIndex: targetName]` into a collision-free sequence of
    /// `session.renamePage` steps (using temporary placeholder names when chains or swaps occur).
    static func planSafeRenameSteps(
        currentPageNames: [String],
        targetNamesByIndex: [Int: String]
    ) -> [SafeRenameOperation] {
        let targets: [PageRenameEntry] = targetNamesByIndex.compactMap { idx, name in
            guard idx >= 0 else { return nil }
            return PageRenameEntry(pageIndex: UInt32(idx), newName: name)
        }
        return LabelPlusEngine.planSafeRenameSteps(
            currentPageNames: currentPageNames,
            targets: targets
        ).map { SafeRenameOperation(pageIndex: Int($0.pageIndex), newName: $0.newName) }
    }

    /// Generates a non-colliding filename such as `001_1.jpg`, `001_2.jpg` inside `directory`.
    static func uniqueAutoRenameFilename(for originalFilename: String, in directory: URL) -> String {
        let ns = originalFilename as NSString
        let ext = ns.pathExtension
        let stem = ns.deletingPathExtension
        let fm = FileManager.default

        for idx in 1...9999 {
            let candidate = ext.isEmpty ? "\(stem)_\(idx)" : "\(stem)_\(idx).\(ext)"
            let candidateURL = directory.appendingPathComponent(candidate)
            if !fm.fileExists(atPath: candidateURL.path) {
                return candidate
            }
        }
        let ts = Int(Date().timeIntervalSince1970)
        return ext.isEmpty ? "\(stem)_\(ts)" : "\(stem)_\(ts).\(ext)"
    }

    /// Extracts integer runs from the stem (stripping leading zeros), e.g. `"ch01_002.png"` -> `[1, 2]`.
    static func numericSignature(_ filename: String) -> [Int] {
        LabelPlusEngine.extractNumericSignature(filename: filename).map(Int.init)
    }
}
