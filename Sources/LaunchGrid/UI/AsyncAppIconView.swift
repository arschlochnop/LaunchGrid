import AppKit
import LaunchGridCore
import SwiftUI

/// Renders an app icon from `IconCache` without ever blocking the main thread on disk I/O or rasterization.
struct AsyncAppIconView: View {
    let app: AppItem
    let iconCache: IconCache
    let size: Double
    let revision: Int

    @State private var loadedImage: NSImage?

    var body: some View {
        let _ = revision
        let image = iconCache.cachedIcon(for: app) ?? loadedImage

        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
            } else {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(.white.opacity(0.12))
            }
        }
        .frame(width: size, height: size)
        .task(id: app.iconCacheKey) {
            if iconCache.cachedIcon(for: app) == nil {
                let fetched = await iconCache.loadIconAsync(for: app)
                loadedImage = fetched
            } else {
                loadedImage = nil
            }
        }
    }
}
