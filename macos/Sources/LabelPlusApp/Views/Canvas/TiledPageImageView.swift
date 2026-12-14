import AppKit
import LabelPlusEngine
import QuartzCore
import SwiftUI

// MARK: - On-Demand CATiledLayer Renderer for Ultra-Tall Webtoons (>8192pt / >16384px)

private final class InstantTiledLayer: CATiledLayer {
    override class func fadeDuration() -> CFTimeInterval {
        0.0
    }
}

private final class TiledPageImageLayerDelegate: NSObject, CALayerDelegate {
    private let lock = NSLock()
    private var currentImage: CGImage?

    func setImage(_ image: CGImage?) {
        lock.lock()
        currentImage = image
        lock.unlock()
    }

    func draw(_ layer: CALayer, in ctx: CGContext) {
        lock.lock()
        let image = currentImage
        lock.unlock()
        guard let image else { return }

        let layerBounds = layer.bounds
        guard layerBounds.width > 0, layerBounds.height > 0 else { return }

        let dirtyRect = ctx.boundingBoxOfClipPath.intersection(layerBounds)
        guard !dirtyRect.isNull, dirtyRect.width > 0, dirtyRect.height > 0 else { return }

        let imgW = CGFloat(image.width)
        let imgH = CGFloat(image.height)
        let scaleX = imgW / layerBounds.width
        let scaleY = imgH / layerBounds.height

        // `layer.isGeometryFlipped == true`, so y=0 is top of image matching CGImage cropping coords.
        let cropX = max(floor(dirtyRect.minX * scaleX), 0)
        let cropY = max(floor(dirtyRect.minY * scaleY), 0)
        let cropMaxX = min(ceil(dirtyRect.maxX * scaleX), imgW)
        let cropMaxY = min(ceil(dirtyRect.maxY * scaleY), imgH)
        let cropRect = CGRect(
            x: cropX,
            y: cropY,
            width: max(cropMaxX - cropX, 1),
            height: max(cropMaxY - cropY, 1)
        )

        guard let tile = image.cropping(to: cropRect) else { return }

        let destRect = CGRect(
            x: cropRect.minX / scaleX,
            y: cropRect.minY / scaleY,
            width: cropRect.width / scaleX,
            height: cropRect.height / scaleY
        )

        ctx.saveGState()
        ctx.interpolationQuality = .high
        // Compensate for flipped context so CGContext.draw renders right-side-up in flipped coordinates.
        ctx.translateBy(x: 0, y: destRect.minY + destRect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(tile, in: destRect)
        ctx.restoreGState()
    }
}

/// Hosts an `InstantTiledLayer` whose `bounds` stays fixed at the image's natural pixel dimensions
/// while zoom is applied via `CATransform3DMakeScale`. Continuous pinch/wheel zooming therefore
/// scales existing tiles smoothly on the GPU without ever clearing contents or flashing blank.
final class TiledPageImageNSView: NSView {
    private let tileDelegate = TiledPageImageLayerDelegate()
    private let tiledLayer: InstantTiledLayer = {
        let tiled = InstantTiledLayer()
        tiled.tileSize = CGSize(width: 512, height: 512)
        tiled.levelsOfDetail = 5
        tiled.levelsOfDetailBias = 2
        tiled.isGeometryFlipped = true
        tiled.anchorPoint = CGPoint(x: 0, y: 0)
        tiled.position = .zero
        tiled.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        return tiled
    }()
    private var lastImageIdentity: ObjectIdentifier?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        tiledLayer.delegate = tileDelegate
        layer?.addSublayer(tiledLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        tileDelegate.setImage(nil)
        tiledLayer.delegate = nil
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let scale = window?.backingScaleFactor {
            tiledLayer.contentsScale = scale
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil // All pointer input is handled by parent `CanvasDocumentNSView`.
    }

    func update(cgImage: CGImage?, frame newFrame: CGRect) {
        let newIdentity = cgImage.map { ObjectIdentifier($0) }
        let imageChanged = newIdentity != lastImageIdentity

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if frame != newFrame {
            frame = newFrame
        }

        guard let cgImage else {
            if imageChanged {
                lastImageIdentity = nil
                tileDelegate.setImage(nil)
                tiledLayer.contents = nil
                tiledLayer.bounds = .zero
                tiledLayer.transform = CATransform3DIdentity
            }
            return
        }

        let naturalSize = CGSize(width: CGFloat(cgImage.width), height: CGFloat(cgImage.height))
        if imageChanged {
            lastImageIdentity = newIdentity
            tileDelegate.setImage(cgImage)
            tiledLayer.contents = nil
            tiledLayer.bounds = CGRect(origin: .zero, size: naturalSize)
            tiledLayer.position = .zero
            tiledLayer.setNeedsDisplay()
        } else if tiledLayer.bounds.size != naturalSize {
            tiledLayer.bounds = CGRect(origin: .zero, size: naturalSize)
        }

        let scaleX = naturalSize.width > 0 ? newFrame.width / naturalSize.width : 1.0
        let scaleY = naturalSize.height > 0 ? newFrame.height / naturalSize.height : 1.0
        tiledLayer.transform = CATransform3DMakeScale(scaleX, scaleY, 1.0)
    }
}
