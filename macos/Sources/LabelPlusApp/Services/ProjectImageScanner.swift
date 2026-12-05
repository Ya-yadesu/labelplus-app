import Foundation

enum DroppedItemKind: Equatable {
    case translationFile(URL)
    case backupFile(URL)
    case directory(URL)
    case imageFiles([URL])
    case unsupported
}

/// Scans project folders for supported comic/manga images and sorts filenames in natural numeric order.
enum ProjectImageScanner {
    static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "jfif", "webp", "gif", "bmp", "tif", "tiff", "heic",
    ]

    static let supportedTranslationExtensions: Set<String> = [
        "txt", "json",
    ]

    static func isSupportedImageFile(_ url: URL) -> Bool {
        supportedImageExtensions.contains(url.pathExtension.lowercased())
    }

    static func naturalSort(_ names: [String]) -> [String] {
        names.sorted { lhs, rhs in
            let cmp = lhs.localizedStandardCompare(rhs)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs < rhs
        }
    }

    /// Scans top-level regular image files inside `directory`, sorted naturally (e.g. `1.jpg < 2.jpg < 10.jpg`).
    static func scanImageFilenames(in directory: URL) -> [String] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let names: [String] = entries.compactMap { url in
            guard isSupportedImageFile(url) else { return nil }
            let isRegular = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? true
            return isRegular ? url.lastPathComponent : nil
        }
        return naturalSort(names)
    }

    /// Classifies dropped URLs from Finder into a concrete action.
    static func classifyDroppedURLs(_ urls: [URL]) -> DroppedItemKind {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return .unsupported }

        // Prioritize explicit translation or backup file when dropped
        if let bak = fileURLs.first(where: { $0.pathExtension.lowercased() == BackupManager.backupExtension }) {
            return .backupFile(bak)
        }
        if let doc = fileURLs.first(where: { supportedTranslationExtensions.contains($0.pathExtension.lowercased()) }) {
            return .translationFile(doc)
        }
        if let dir = fileURLs.first(where: { url in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        }) {
            return .directory(dir)
        }

        let images = fileURLs.filter { isSupportedImageFile($0) }
        if !images.isEmpty {
            let sorted = images.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
            return .imageFiles(sorted)
        }

        return .unsupported
    }
}
