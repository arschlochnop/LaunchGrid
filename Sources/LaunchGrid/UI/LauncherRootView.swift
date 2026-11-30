import AppKit
import LaunchGridCore
import SwiftUI

struct LauncherRootView: View {
    @Bindable var viewModel: LauncherViewModel
    var onRegisterSearchField: ((NSTextField) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size

            ZStack {
                // Soft dark vignette layer over NSVisualEffectView for crisp label contrast on any wallpaper
                RadialGradient(
                    colors: [
                        Color.black.opacity(0.24),
                        Color.black.opacity(0.44)
                    ],
                    center: .center,
                    startRadius: min(size.width, size.height) * 0.15,
                    endRadius: max(size.width, size.height) * 0.78
                )
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    viewModel.onRequestClose?()
                }

                VStack(spacing: 0) {
                    topBar
                        .padding(.top, max(36, size.height * 0.048))
                        .padding(.bottom, max(20, size.height * 0.028))

                    if viewModel.isSearching {
                        searchResultsView(availableSize: size)
                    } else {
                        pagedGridView(availableSize: size)
                    }

                    bottomBar
                        .padding(.top, 16)
                        .padding(.bottom, max(28, size.height * 0.036))
                }
            }
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        ZStack {
            // Centered search pill
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))

                LauncherSearchField(
                    text: $viewModel.searchQuery,
                    placeholder: "搜索应用（支持中文、拼音、首字母）",
                    onRegisterField: onRegisterSearchField
                )
                .frame(height: 22)

                if !viewModel.searchQuery.isEmpty {
                    Button {
                        viewModel.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.62))
                    }
                    .buttonStyle(.plain)
                    .help("清空搜索")
                }
            }
            .padding(.horizontal, 14)
            .frame(width: 340, height: 38)
            .background(
                Capsule(style: .continuous)
                    .fill(.white.opacity(0.14))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(.white.opacity(0.24), lineWidth: 1)
                    )
            )

            // Top-right settings button
            HStack {
                Spacer()
                Button {
                    viewModel.onRequestOpenSettings?()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(width: 34, height: 34)
                        .background(
                            Circle()
                                .fill(.white.opacity(0.10))
                                .overlay(
                                    Circle()
                                        .strokeBorder(.white.opacity(0.16), lineWidth: 1)
                                )
                        )
                }
                .buttonStyle(.plain)
                .help("设置 (⌘,)")
                .padding(.trailing, 32)
            }
        }
    }

    // MARK: - Paged Grid

    private func pagedGridView(availableSize: CGSize) -> some View {
        let pages = viewModel.layout.pages
        let horizontalInset = max(64, availableSize.width * 0.085)
        let pageWidth = availableSize.width
        let visibleIndices: [Int] = {
            guard !pages.isEmpty else { return [] }
            let lower = max(0, viewModel.currentPage - 1)
            let upper = min(pages.count - 1, viewModel.currentPage + 1)
            return lower <= upper ? Array(lower...upper) : []
        }()

        return ZStack {
            if pages.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(.white)
                    Text(viewModel.isScanning ? "正在扫描应用…" : "未找到可启动的应用")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(visibleIndices, id: \.self) { pageIndex in
                    let page = pages[pageIndex]
                    gridPageContent(
                        items: page.items,
                        isCurrentPage: pageIndex == viewModel.currentPage,
                        horizontalInset: horizontalInset,
                        availableHeight: availableSize.height
                    )
                    .frame(minWidth: pageWidth, maxWidth: pageWidth, maxHeight: .infinity, alignment: .top)
                    .offset(x: CGFloat(pageIndex - viewModel.currentPage) * pageWidth + viewModel.pageSwipeOffset)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(
            viewModel.pageSwipeOffset == 0
                ? .interactiveSpring(response: 0.28, dampingFraction: 0.88)
                : nil,
            value: viewModel.currentPage
        )
        .animation(
            viewModel.pageSwipeOffset == 0
                ? .interactiveSpring(response: 0.24, dampingFraction: 0.88)
                : nil,
            value: viewModel.pageSwipeOffset
        )
    }

    private func gridPageContent(
        items: [LaunchGridCore.GridItem],
        isCurrentPage: Bool,
        horizontalInset: CGFloat,
        availableHeight: CGFloat
    ) -> some View {
        let columns = Array(
            repeating: SwiftUI.GridItem(.flexible(minimum: 96), spacing: 18, alignment: .top),
            count: viewModel.dimensions.columns
        )
        let rowSpacing = max(24, min(42, (availableHeight - 240 - CGFloat(viewModel.dimensions.rows) * (viewModel.dimensions.iconSize + 44)) / CGFloat(max(1, viewModel.dimensions.rows - 1))))

        return LazyVGrid(columns: columns, alignment: .center, spacing: rowSpacing) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let isSelected = isCurrentPage && viewModel.selectedIndex == index
                switch item {
                case .app(let key):
                    if let app = viewModel.appsByKey[key] {
                        AppTileView(
                            app: app,
                            icon: viewModel.iconCache.icon(for: app),
                            iconSize: viewModel.dimensions.iconSize,
                            isSelected: isSelected,
                            revision: viewModel.iconWarmupRevision
                        ) {
                            viewModel.launchApp(app)
                        }
                    }
                case .folder(let folder):
                    FolderTilePlaceholderView(
                        folder: folder,
                        appsByKey: viewModel.appsByKey,
                        iconCache: viewModel.iconCache,
                        iconSize: viewModel.dimensions.iconSize,
                        isSelected: isSelected
                    )
                }
            }
        }
        .padding(.horizontal, horizontalInset)
        .padding(.top, 10)
    }

    // MARK: - Search Results

    private func searchResultsView(availableSize: CGSize) -> some View {
        let results = viewModel.searchResults
        let horizontalInset = max(64, availableSize.width * 0.085)
        let columns = Array(
            repeating: SwiftUI.GridItem(.flexible(minimum: 96), spacing: 18, alignment: .top),
            count: viewModel.dimensions.columns
        )

        return Group {
            if results.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(.white.opacity(0.40))
                    Text("没有找到匹配「\(viewModel.searchQuery)」的应用")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, alignment: .center, spacing: 26) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, app in
                            AppTileView(
                                app: app,
                                icon: viewModel.iconCache.icon(for: app),
                                iconSize: viewModel.dimensions.iconSize,
                                isSelected: viewModel.selectedIndex == index,
                                revision: viewModel.iconWarmupRevision
                            ) {
                                viewModel.launchApp(app)
                            }
                        }
                    }
                    .padding(.horizontal, horizontalInset)
                    .padding(.top, 10)
                    .padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Bottom Page Dots

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if !viewModel.isSearching && viewModel.pageCount > 1 {
                ForEach(0..<viewModel.pageCount, id: \.self) { index in
                    let isActive = index == viewModel.currentPage
                    Button {
                        viewModel.goToPage(index)
                    } label: {
                        Circle()
                            .fill(isActive ? Color.white : Color.white.opacity(0.32))
                            .frame(width: isActive ? 9 : 7.5, height: isActive ? 9 : 7.5)
                            .padding(4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .animation(.easeOut(duration: 0.16), value: viewModel.currentPage)
                }
            } else {
                Color.clear.frame(height: 17)
            }
        }
        .frame(height: 24)
    }
}

// MARK: - App Icon Tile

private struct AppTileView: View {
    let app: AppItem
    let icon: NSImage
    let iconSize: Double
    let isSelected: Bool
    let revision: Int
    let onLaunch: () -> Void

    @State private var isHovering = false

    var body: some View {
        let _ = revision
        Button(action: onLaunch) {
            VStack(spacing: 8) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .frame(width: iconSize, height: iconSize)
                    .shadow(color: .black.opacity(0.32), radius: 8, x: 0, y: 4)
                    .scaleEffect(isHovering ? 1.06 : 1.0)
                    .animation(.easeOut(duration: 0.12), value: isHovering)

                Text(app.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .shadow(color: .black.opacity(0.55), radius: 3, x: 0, y: 1)
                    .frame(maxWidth: iconSize + 36)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.white.opacity(0.22)
                            : (isHovering ? Color.white.opacity(0.08) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.white.opacity(0.52) : Color.clear,
                                lineWidth: 1.5
                            )
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

private struct FolderTilePlaceholderView: View {
    let folder: FolderItem
    let appsByKey: [String: AppItem]
    let iconCache: IconCache
    let iconSize: Double
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 8) {
            let previewKeys = Array(folder.appKeys.prefix(9))
            let miniSize = (iconSize - 24) / 3.0
            ZStack {
                RoundedRectangle(cornerRadius: iconSize * 0.24, style: .continuous)
                    .fill(.white.opacity(0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: iconSize * 0.24, style: .continuous)
                            .strokeBorder(.white.opacity(0.24), lineWidth: 1)
                    )

                LazyVGrid(
                    columns: Array(repeating: SwiftUI.GridItem(.fixed(miniSize), spacing: 3), count: 3),
                    spacing: 3
                ) {
                    ForEach(previewKeys, id: \.self) { key in
                        if let app = appsByKey[key] {
                            Image(nsImage: iconCache.icon(for: app))
                                .resizable()
                                .frame(width: miniSize, height: miniSize)
                        }
                    }
                }
                .padding(8)
            }
            .frame(width: iconSize, height: iconSize)

            Text(folder.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .shadow(color: .black.opacity(0.55), radius: 3, x: 0, y: 1)
                .frame(maxWidth: iconSize + 36)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isSelected ? Color.white.opacity(0.22) : Color.clear)
        )
    }
}
