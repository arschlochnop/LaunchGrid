import AppKit
import Foundation

/// Caches pre-rasterized app icons in memory so launcher openings and paging stay smooth without disk I/O.
public final class IconCache: @unchecked Sendable {
    public static let shared = IconCache()

    private let cache = NSCache<NSString, NSImage>()
    private let renderPointSize: CGFloat

    public init(renderPointSize: CGFloat = 128, countLimit: Int = 512) {
        self.renderPointSize = renderPointSize
        self.cache.countLimit = countLimit
    }

    /// Returns a cached pre-rasterized icon immediately if available; otherwise loads and caches it.
    public func icon(for app: AppItem) -> NSImage {
        let cacheKey = app.id as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
        let image = rasterizeIcon(forFile: app.url.path)
        cache.setObject(image, forKey: cacheKey)
        return image
    }

    /// Returns an already cached icon without touching disk, or nil if not warmed yet.
    public func cachedIcon(forKey key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    /// Pre-loads and rasterizes icons off the main thread for fast cold-start open.
    public func prewarm(apps: [AppItem]) async {
        await withTaskGroup(of: Void.self) { group in
            let maxConcurrency = 8
            var iterator = apps.makeIterator()

            for _ in 0..<maxConcurrency {
                guard let app = iterator.next() else { break }
                group.addTask { [self] in
                    _ = self.icon(for: app)
                }
            }

            while await group.next() != nil {
                if let app = iterator.next() {
                    group.addTask { [self] in
                        _ = self.icon(for: app)
                    }
                }
            }
        }
    }

    public func invalidate(key: String) {
        cache.removeObject(forKey: key as NSString)
    }

    public func clearAll() {
        cache.removeAllObjects()
    }

    private func rasterizeIcon(forFile path: String) -> NSImage {
        let rawIcon = NSWorkspace.shared.icon(forFile: path)
        let targetPixelSize = Int(renderPointSize * 2) // Retina 2x bitmap
        let size = NSSize(width: renderPointSize, height: renderPointSize)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetPixelSize,
            pixelsHigh: targetPixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            rawIcon.size = size
            return rawIcon
        }

        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            rawIcon.draw(
                in: NSRect(origin: .zero, size: size),
                from: .zero,
                operation: .copy,
                fraction: 1.0
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        let rasterized = NSImage(size: size)
        rasterized.addRepresentation(rep)
        return rasterized
    }
}
