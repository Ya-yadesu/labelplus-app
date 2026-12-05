import Foundation
import LabelPlusEngine

enum PictureRemapConfidence: Equatable {
    case exactStem      // e.g. 002.png -> 002.jpg
    case numericMatch   // e.g. 002.jpg -> 02.jpg or 2.png
    case fallbackOrder  // positional fallback among remaining unused images
}

struct PictureRemapSuggestion: Equatable {
    let pageIndex: Int
    let originalName: String
    let suggestedName: String
    let confidence: PictureRemapConfidence
}

struct SafeRenameOperation: Equatable {
    let pageIndex: Int
    let newName: String
}

/// Intelligent filename remapper for real-world scanlation handoffs where a translation `.txt`
/// references e.g. `002.jpg` or `002.png` while the local folder contains `02.jpg` or `002.jpg`.
enum PictureMatchingService {
    /// Produces collision-free non-repeating rename suggestions for missing page names.
    /// When `directory` is provided, checks actual OS filesystem resolution (`safeImageURL`)
    /// so case-insensitive APFS volumes treat `001.JPG` ↔ `001.jpg` consistently with the canvas.
    static func suggestRemaps(
        pages: [PageSnapshot],
        availableImages: [String],
        directory: URL? = nil
    ) -> [PictureRemapSuggestion] {
        let availableSet = Set(availableImages)
        let sortedAvailable = ProjectImageScanner.naturalSort(availableImages)

        func existsOnDisk(_ name: String) -> Bool {
            if let dir = directory {
                return WorkspaceViewModel.safeImageURL(in: dir, pageName: name) != nil
            }
            return availableSet.contains(name)
        }

        let occupiedResolvedPaths: Set<String> = {
            guard let dir = directory else { return [] }
            return Set(pages.compactMap { WorkspaceViewModel.safeImageURL(in: dir, pageName: $0.name)?.path })
        }()

        // Pages whose image already exists on disk keep their image untouched
        let existingValidNames = Set(pages.map(\.name).filter { existsOnDisk($0) })
        var remainingImages = sortedAvailable.filter { diskName in
            if existingValidNames.contains(diskName) { return false }
            if let dir = directory,
               let resolved = WorkspaceViewModel.safeImageURL(in: dir, pageName: diskName)?.path,
               occupiedResolvedPaths.contains(resolved) {
                return false
            }
            return true
        }

        let missingPages: [(index: Int, name: String)] = pages.enumerated().compactMap { idx, page in
            existsOnDisk(page.name) ? nil : (idx, page.name)
        }
        guard !missingPages.isEmpty, !remainingImages.isEmpty else { return [] }

        var suggestions: [Int: PictureRemapSuggestion] = [:]
        var unresolved: [(index: Int, name: String)] = []

        // Pass 1: Exact case-insensitive stem match (e.g. 002.png <-> 002.jpg, 001.JPG <-> 001.jpg)
        for item in missingPages {
            let targetStem = stemLowercased(item.name)
            if let matchIdx = remainingImages.firstIndex(where: { stemLowercased($0) == targetStem }) {
                let matched = remainingImages.remove(at: matchIdx)
                suggestions[item.index] = PictureRemapSuggestion(
                    pageIndex: item.index,
                    originalName: item.name,
                    suggestedName: matched,
                    confidence: .exactStem
                )
            } else {
                unresolved.append(item)
            }
        }

        // Pass 2: Normalized numeric token sequence match (e.g. 002.jpg -> [2] <-> 02.jpg / 2.png)
        var stillUnresolved: [(index: Int, name: String)] = []
        for item in unresolved {
            let targetNums = numericSignature(item.name)
            if !targetNums.isEmpty,
               let matchIdx = remainingImages.firstIndex(where: { numericSignature($0) == targetNums }) {
                let matched = remainingImages.remove(at: matchIdx)
                suggestions[item.index] = PictureRemapSuggestion(
                    pageIndex: item.index,
                    originalName: item.name,
                    suggestedName: matched,
                    confidence: .numericMatch
                )
            } else {
                stillUnresolved.append(item)
            }
        }

        // Pass 2b: Last-number fallback when prefix differs (e.g. page_02.jpg <-> ch01_002.jpg)
        // Only match when the trailing number uniquely identifies a single remaining candidate.
        var finalUnresolved: [(index: Int, name: String)] = []
        for item in stillUnresolved {
            if let lastNum = numericSignature(item.name).last {
                let matchingIndices = remainingImages.indices.filter {
                    numericSignature(remainingImages[$0]).last == lastNum
                }
                if matchingIndices.count == 1 {
                    let matched = remainingImages.remove(at: matchingIndices[0])
                    suggestions[item.index] = PictureRemapSuggestion(
                        pageIndex: item.index,
                        originalName: item.name,
                        suggestedName: matched,
                        confidence: .numericMatch
                    )
                    continue
                }
            }
            finalUnresolved.append(item)
        }

        // Pass 3: Positional natural-order fallback if remaining count aligns cleanly
        if !finalUnresolved.isEmpty && finalUnresolved.count == remainingImages.count {
            for (item, candidate) in zip(finalUnresolved, remainingImages) {
                suggestions[item.index] = PictureRemapSuggestion(
                    pageIndex: item.index,
                    originalName: item.name,
                    suggestedName: candidate,
                    confidence: .fallbackOrder
                )
            }
        }

        return missingPages.compactMap { suggestions[$0.index] }
    }

    /// Converts a dictionary of `[pageIndex: targetName]` into a collision-free sequence of
    /// `session.renamePage` steps (using temporary placeholder names when chains or swaps occur).
    static func planSafeRenameSteps(
        currentPageNames: [String],
        targetNamesByIndex: [Int: String]
    ) -> [SafeRenameOperation] {
        var working = currentPageNames
        var pending: [(index: Int, target: String)] = targetNamesByIndex
            .sorted(by: { $0.key < $1.key })
            .compactMap { idx, rawTarget in
                let target = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
                guard idx >= 0, idx < working.count, !target.isEmpty, working[idx] != target else {
                    return nil
                }
                return (idx, target)
            }

        guard !pending.isEmpty else { return [] }

        // Reject duplicate final target names up front
        var finalNames = working
        for item in pending {
            finalNames[item.index] = item.target
        }
        guard Set(finalNames).count == finalNames.count else { return [] }

        var steps: [SafeRenameOperation] = []
        var tempCounter = 0

        while !pending.isEmpty {
            // Find any rename whose target is not currently occupied by another page
            if let readyPos = pending.firstIndex(where: { !working.contains($0.target) }) {
                let op = pending.remove(at: readyPos)
                working[op.index] = op.target
                steps.append(SafeRenameOperation(pageIndex: op.index, newName: op.target))
            } else {
                // Break swap / cycle by moving the first pending item to a unique temp name
                let first = pending[0]
                var tempName = ""
                repeat {
                    tempCounter += 1
                    tempName = "__lp_remap_tmp_\(tempCounter)_\(first.target)"
                } while working.contains(tempName) || finalNames.contains(tempName)

                working[first.index] = tempName
                steps.append(SafeRenameOperation(pageIndex: first.index, newName: tempName))
            }
        }

        return steps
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

    private static func stemLowercased(_ filename: String) -> String {
        (filename as NSString).deletingPathExtension.lowercased()
    }

    /// Extracts integer runs from the stem (stripping leading zeros), e.g. `"ch01_002.png"` -> `[1, 2]`.
    static func numericSignature(_ filename: String) -> [Int] {
        let stem = (filename as NSString).deletingPathExtension
        var numbers: [Int] = []
        var buffer = ""
        for ch in stem {
            if ch.isASCII && ch.isNumber {
                buffer.append(ch)
            } else if !buffer.isEmpty {
                if let val = Int(buffer) {
                    numbers.append(val)
                }
                buffer.removeAll(keepingCapacity: true)
            }
        }
        if !buffer.isEmpty, let val = Int(buffer) {
            numbers.append(val)
        }
        return numbers
    }
}
