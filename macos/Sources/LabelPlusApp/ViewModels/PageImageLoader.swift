import AppKit
import Combine
import Foundation
import ImageIO

/// High-frequency HUD state isolated from `WorkspaceViewModel` so 60-120fps hover
/// coordinates and 1Hz timer ticks only redraw `StatsBarView`, never the canvas or label tree.
@MainActor
final class WorkspaceHUDState: ObservableObject {
    @Published var cursorCoords: (x: Double, y: Double)?
    @Published var elapsedSeconds: Int = 0
    @Published var lastBackupDate: Date?

    var formattedElapsedTime: String {
        let hours = elapsedSeconds / 3600
        let minutes = (elapsedSeconds % 3600) / 60
        let seconds = elapsedSeconds % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
    }

    var formattedLastBackupTime: String? {
        guard let date = lastBackupDate else { return nil }
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }
}

final class CachedPageImage: @unchecked Sendable {
    let image: NSImage
    let cgImage: CGImage
    /// True pixel dimensions (orientation-applied, independent of DPI metadata).
    let pixelSize: CGSize
    let byteCost: Int

    /// Metal caps 2D textures at 16384px; on 2x Retina displays, images exceeding 8192pt/px
    /// in either dimension switch to `CATiledLayer` on-demand tile rendering.
    static let tiledRenderingDimensionThreshold: CGFloat = 8192

    static func shouldUseTiledRendering(pixelSize: CGSize, scaledSize: CGSize) -> Bool {
        max(pixelSize.width, pixelSize.height) > tiledRenderingDimensionThreshold
            || max(scaledSize.width, scaledSize.height) > tiledRenderingDimensionThreshold
    }

    init(image: NSImage, cgImage: CGImage, pixelSize: CGSize, byteCost: Int) {
        self.image = image
        self.cgImage = cgImage
        self.pixelSize = pixelSize
        self.byteCost = byteCost
    }
}

/// Asynchronous image decoder + bounded `NSCache` for manga/comic page images.
/// Decodes via `ImageIO` off the main thread with immediate bitmap caching and
/// true pixel dimensions so high-DPI (e.g. 300 DPI) scans are not shrunk by `NSImage.size`.
@MainActor
final class PageImageLoader: ObservableObject {
    @Published private(set) var currentURL: URL?
    @Published private(set) var loadedImage: CachedPageImage?
    @Published private(set) var isLoading: Bool = false

    private let cache: NSCache<NSString, CachedPageImage> = {
        let c = NSCache<NSString, CachedPageImage>()
        c.countLimit = 24
        c.totalCostLimit = 256 * 1024 * 1024 // 256 MB decoded bitmap budget
        return c
    }()

    private var inFlightTask: Task<Void, Never>?

    deinit {
        inFlightTask?.cancel()
    }

    func invalidateAll() {
        inFlightTask?.cancel()
        inFlightTask = nil
        cache.removeAllObjects()
        currentURL = nil
        loadedImage = nil
        isLoading = false
    }

    func load(url: URL?) {
        guard let url else {
            inFlightTask?.cancel()
            inFlightTask = nil
            currentURL = nil
            loadedImage = nil
            isLoading = false
            return
        }

        let key = cacheKey(for: url)
        if currentURL == url, loadedImage != nil {
            return
        }

        if let cached = cache.object(forKey: key as NSString) {
            inFlightTask?.cancel()
            inFlightTask = nil
            currentURL = url
            loadedImage = cached
            isLoading = false
            return
        }

        inFlightTask?.cancel()
        currentURL = url
        loadedImage = nil
        isLoading = true

        inFlightTask = Task { [weak self] in
            let decoded = await Task.detached(priority: .userInitiated) {
                Self.decodeImage(at: url)
            }.value

            guard !Task.isCancelled, let self, self.currentURL == url else { return }
            if let decoded {
                self.cache.setObject(decoded, forKey: key as NSString, cost: decoded.byteCost)
            }
            self.loadedImage = decoded
            self.isLoading = false
        }
    }

    private func cacheKey(for url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return "\(url.path)#\(size)#\(Int64(mtime * 1000))"
    }

    private nonisolated static func decodeImage(at url: URL) -> CachedPageImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawWidth = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let rawHeight = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let maxDim = max(rawWidth, rawHeight)

        let cgImage: CGImage?
        if maxDim > 0 {
            // Use thumbnail API with full pixel max dimension + transform so EXIF orientation
            // is applied and bitmap decoding completes off the main thread.
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDim,
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(
                    source,
                    0,
                    [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                )
        } else {
            cgImage = CGImageSourceCreateImageAtIndex(
                source,
                0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            )
        }

        guard let decoded = cgImage, decoded.width > 0, decoded.height > 0 else {
            return nil
        }

        let pixelSize = CGSize(width: decoded.width, height: decoded.height)
        let nsImage = NSImage(cgImage: decoded, size: pixelSize)
        let byteCost = max(decoded.bytesPerRow * decoded.height, 1)
        return CachedPageImage(image: nsImage, cgImage: decoded, pixelSize: pixelSize, byteCost: byteCost)
    }
}
