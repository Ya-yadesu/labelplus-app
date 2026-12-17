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
    @Published var statusMessage: String = "就绪"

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

/// Asynchronous image decoder + bounded `NSCache` with sliding-window prefetching for manga pages.
/// Decodes via `ImageIO` off the main thread with immediate bitmap caching, in-flight task
/// coalescing (foreground loads reuse active prefetches), bounded prefetch concurrency, and
/// true pixel dimensions so high-DPI (e.g. 300 DPI) scans are not shrunk by `NSImage.size`.
@MainActor
final class PageImageLoader: ObservableObject {
    nonisolated static let defaultPrefetchRadius: Int = 3
    nonisolated static let defaultMaxConcurrentPrefetches: Int = 2

    @Published private(set) var currentURL: URL?
    @Published private(set) var loadedImage: CachedPageImage?
    @Published private(set) var isLoading: Bool = false

    private let cache: NSCache<NSString, CachedPageImage> = {
        let c = NSCache<NSString, CachedPageImage>()
        c.countLimit = 24
        c.totalCostLimit = 384 * 1024 * 1024 // 384 MB decoded bitmap budget (fits ±3 high-res pages)
        return c
    }()

    private let maxConcurrentPrefetches: Int
    private let decoder: @Sendable (URL) -> CachedPageImage?

    private var currentLoadKey: String?
    private var currentLoadTask: Task<Void, Never>?
    private var inFlightDecodes: [String: Task<CachedPageImage?, Never>] = [:]
    private var pendingPrefetchQueue: [(url: URL, key: String)] = []
    private var desiredPrefetchKeys: Set<String> = []
    private var activePrefetchWorkers: Int = 0
    private var prefetchWorkerTasks: [UUID: Task<Void, Never>] = [:]

    init(
        maxConcurrentPrefetches: Int = PageImageLoader.defaultMaxConcurrentPrefetches,
        decoder: @escaping @Sendable (URL) -> CachedPageImage? = { PageImageLoader.decodeImage(at: $0) }
    ) {
        self.maxConcurrentPrefetches = max(1, maxConcurrentPrefetches)
        self.decoder = decoder
    }

    deinit {
        currentLoadTask?.cancel()
        for task in prefetchWorkerTasks.values {
            task.cancel()
        }
        for task in inFlightDecodes.values {
            task.cancel()
        }
    }

    /// Computes proximity-ordered neighbor indices (`+1, -1, +2, -2, ...`) around `currentIndex`.
    nonisolated static func neighborIndices(
        around currentIndex: Int,
        totalCount: Int,
        radius: Int = defaultPrefetchRadius
    ) -> [Int] {
        guard totalCount > 1,
              currentIndex >= 0,
              currentIndex < totalCount,
              radius > 0 else {
            return []
        }
        var indices: [Int] = []
        indices.reserveCapacity(min(totalCount - 1, radius * 2))
        for distance in 1...radius {
            let nextIdx = currentIndex + distance
            if nextIdx < totalCount {
                indices.append(nextIdx)
            }
            let prevIdx = currentIndex - distance
            if prevIdx >= 0 {
                indices.append(prevIdx)
            }
        }
        return indices
    }

    func isCached(url: URL) -> Bool {
        let key = cacheKey(for: url)
        return cache.object(forKey: key as NSString) != nil
    }

    var inFlightDecodeCount: Int {
        inFlightDecodes.count
    }

    func invalidateAll() {
        currentLoadTask?.cancel()
        currentLoadTask = nil
        currentLoadKey = nil
        cancelAllPrefetches()
        for task in inFlightDecodes.values {
            task.cancel()
        }
        inFlightDecodes.removeAll()
        cache.removeAllObjects()
        currentURL = nil
        loadedImage = nil
        isLoading = false
    }

    func load(url: URL?) {
        guard let url else {
            currentLoadTask?.cancel()
            currentLoadTask = nil
            currentLoadKey = nil
            cancelAllPrefetches()
            currentURL = nil
            loadedImage = nil
            isLoading = false
            return
        }

        let key = cacheKey(for: url)
        if currentURL == url, currentLoadKey == key, (loadedImage != nil || isLoading) {
            return
        }

        if let cached = cache.object(forKey: key as NSString) {
            currentLoadTask?.cancel()
            currentLoadTask = nil
            currentLoadKey = key
            currentURL = url
            loadedImage = cached
            isLoading = false
            return
        }

        currentLoadTask?.cancel()
        currentURL = url
        currentLoadKey = key
        loadedImage = nil
        isLoading = true

        // Reuse an in-flight prefetch decode if one is already running for this exact key.
        let decodeTask = startOrReuseDecode(url: url, key: key, priority: .userInitiated)
        currentLoadTask = Task { [weak self] in
            let decoded = await decodeTask.value
            guard !Task.isCancelled, let self, self.currentURL == url, self.currentLoadKey == key else { return }
            self.loadedImage = decoded
            self.isLoading = false
            self.currentLoadTask = nil
        }
    }

    /// Pre-decodes neighbor page images in proximity order using bounded background concurrency.
    /// Automatically skips cached/in-flight images and cancels decodes that have scrolled outside
    /// the current sliding window.
    func prefetch(urls: [URL]) {
        var desired: [(url: URL, key: String)] = []
        var desiredKeys = Set<String>()
        desired.reserveCapacity(urls.count)

        for url in urls {
            let key = cacheKey(for: url)
            guard desiredKeys.insert(key).inserted else { continue }
            if key == currentLoadKey { continue }
            if cache.object(forKey: key as NSString) != nil { continue }
            desired.append((url: url, key: key))
        }

        desiredPrefetchKeys = desiredKeys

        // Cancel in-flight background decodes that are neither the current page nor in the new window.
        for (key, task) in inFlightDecodes where key != currentLoadKey && !desiredKeys.contains(key) {
            task.cancel()
            inFlightDecodes.removeValue(forKey: key)
        }

        pendingPrefetchQueue = desired.filter { inFlightDecodes[$0.key] == nil }
        spawnPrefetchWorkersIfNeeded()
    }

    private func cancelAllPrefetches() {
        desiredPrefetchKeys.removeAll()
        pendingPrefetchQueue.removeAll()
        for task in prefetchWorkerTasks.values {
            task.cancel()
        }
        prefetchWorkerTasks.removeAll()
        activePrefetchWorkers = 0
    }

    private func spawnPrefetchWorkersIfNeeded() {
        while activePrefetchWorkers < maxConcurrentPrefetches && !pendingPrefetchQueue.isEmpty {
            let workerID = UUID()
            activePrefetchWorkers += 1
            let worker = Task<Void, Never> { [weak self] in
                guard let self else { return }
                await self.runPrefetchWorker(workerID: workerID)
            }
            prefetchWorkerTasks[workerID] = worker
        }
    }

    private func runPrefetchWorker(workerID: UUID) async {
        defer {
            activePrefetchWorkers = max(0, activePrefetchWorkers - 1)
            prefetchWorkerTasks.removeValue(forKey: workerID)
        }

        while !Task.isCancelled {
            guard !pendingPrefetchQueue.isEmpty else { return }
            let next = pendingPrefetchQueue.removeFirst()

            guard desiredPrefetchKeys.contains(next.key),
                  cache.object(forKey: next.key as NSString) == nil,
                  inFlightDecodes[next.key] == nil else {
                continue
            }

            let decodeTask = startOrReuseDecode(url: next.url, key: next.key, priority: .utility)
            _ = await decodeTask.value
        }
    }

    private func startOrReuseDecode(
        url: URL,
        key: String,
        priority: TaskPriority
    ) -> Task<CachedPageImage?, Never> {
        if let existing = inFlightDecodes[key] {
            return existing
        }

        let decodeClosure = decoder
        let task = Task<CachedPageImage?, Never> { [weak self] in
            let decoded = await Task.detached(priority: priority) {
                decodeClosure(url)
            }.value

            guard let self else { return decoded }
            if self.inFlightDecodes[key] != nil {
                self.inFlightDecodes.removeValue(forKey: key)
            }
            if !Task.isCancelled, let decoded {
                self.cache.setObject(decoded, forKey: key as NSString, cost: decoded.byteCost)
            }
            return decoded
        }
        inFlightDecodes[key] = task
        return task
    }

    private func cacheKey(for url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return "\(url.path)#\(size)#\(Int64(mtime * 1000))"
    }

    nonisolated static func decodeImage(at url: URL) -> CachedPageImage? {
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
