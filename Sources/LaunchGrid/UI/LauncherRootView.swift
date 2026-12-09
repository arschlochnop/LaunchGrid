import AppKit
import LaunchGridCore
import Observation
import SwiftUI

private struct GridItemFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private enum GridDropIntent: Equatable {
    case createFolder(ontoAppKey: String, targetID: String)
    case addToFolder(folderID: UUID, targetID: String)
    case insertRelative(anchorID: String, placeAfter: Bool)
    case appendToPage(page: Int)
    case moveToNewTrailingPage
}

private enum DragEdgeSide: Equatable {
    case left
    case right
}

/// Isolated observable pointer position so dragging only invalidates the floating icon preview
/// instead of recomputing the entire multi-page grid on every pointer move.
@MainActor
@Observable
private final class GridDragCursorState {
    var location: CGPoint = .zero
}

struct LauncherRootView: View {
    @Bindable var viewModel: LauncherViewModel
    var onRegisterSearchField: ((NSTextField) -> Void)?

    @State private var itemFrames: [String: CGRect] = [:]
    @State private var draggingItem: LaunchGridCore.GridItem? = nil
    @State private var dragOriginPage: Int? = nil
    @State private var dragCursor = GridDragCursorState()
    @State private var dropIntent: GridDropIntent? = nil
    @State private var activeEdgeSide: DragEdgeSide? = nil
    @State private var edgeFlipTask: Task<Void, Never>? = nil
    @State private var isMouseSwipingPage: Bool = false

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let isTrashConfirmationShown = viewModel.trashConfirmation != nil
            let isModalOverlayShown = viewModel.openFolder != nil || isTrashConfirmationShown

            ZStack {
                // Soft dark vignette layer over NSVisualEffectView for crisp label contrast + blank-space dismissal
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
                    if viewModel.openFolderID != nil {
                        viewModel.closeFolder()
                    } else if draggingItem == nil && !isMouseSwipingPage {
                        viewModel.onRequestClose?()
                    }
                }
                .gesture(mousePageSwipeGesture(pageWidth: size.width))

                VStack(spacing: 0) {
                    topBar
                        .padding(.top, max(30, size.height * 0.038))
                        .padding(.bottom, 12)

                    categoryFilterBar(availableWidth: size.width)
                        .padding(.bottom, max(12, size.height * 0.018))

                    if viewModel.isShowingFlatGrid {
                        flatGridView(availableSize: size)
                    } else {
                        pagedGridView(availableSize: size)
                    }

                    bottomBar
                        .padding(.top, 12)
                        .padding(.bottom, max(24, size.height * 0.030))
                }
                .blur(radius: isModalOverlayShown ? 4 : 0)
                .scaleEffect(isModalOverlayShown ? 0.985 : 1.0)
                .animation(.easeOut(duration: 0.18), value: viewModel.openFolderID)
                .animation(.easeOut(duration: 0.18), value: isTrashConfirmationShown)

                // Cross-page drag edge indicators
                if draggingItem != nil {
                    dragEdgeIndicators()
                }

                // Isolated floating preview of dragged item
                if let draggingItem {
                    GridDragPreviewOverlay(
                        item: draggingItem,
                        appsByKey: viewModel.appsByKey,
                        iconCache: viewModel.iconCache,
                        iconSize: viewModel.dimensions.iconSize,
                        revision: viewModel.iconWarmupRevision,
                        cursorState: dragCursor
                    )
                }

                // Open folder modal overlay
                if let openFolder = viewModel.openFolder {
                    FolderOverlayView(
                        viewModel: viewModel,
                        folder: openFolder,
                        canvasSize: size
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }

                // "Move to Trash" confirmation: drawn inside the launcher so it is always above
                // the grid and the folder overlay, with no separate window to fall behind the panel.
                if let confirmation = viewModel.trashConfirmation {
                    TrashConfirmationOverlayView(
                        viewModel: viewModel,
                        confirmation: confirmation,
                        canvasSize: size
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(10)
                }

                // Undo toast shown briefly after hiding an app from any context menu
                if let toast = viewModel.hideUndoToast {
                    VStack {
                        Spacer()
                        hideUndoToastBanner(toast)
                            .padding(.bottom, max(24, size.height * 0.028))
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(9)
                }
            }
            .coordinateSpace(name: "launchgrid.canvas")
            .onPreferenceChange(GridItemFramesKey.self) { frames in
                itemFrames = frames
            }
            .animation(.easeOut(duration: 0.18), value: viewModel.openFolderID)
            .animation(.easeOut(duration: 0.18), value: isTrashConfirmationShown)
            .animation(.easeOut(duration: 0.20), value: viewModel.hideUndoToast)
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        ZStack {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))

                LauncherSearchField(
                    text: $viewModel.searchQuery,
                    placeholder: searchPlaceholder,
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

            HStack(spacing: 10) {
                Spacer()
                Button {
                    viewModel.onRequestOpenSmartOrganize?()
                } label: {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))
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
                .help("智能整理")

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

    private var searchPlaceholder: String {
        switch viewModel.selectedCategoryFilter {
        case .all:
            return "搜索应用（支持中文、拼音、首字母）"
        case .frequent, .category:
            return "在「\(viewModel.selectedCategoryFilter.displayName)」中搜索…"
        }
    }

    // MARK: - Category Filter Bar

    private func categoryFilterBar(availableWidth: CGFloat) -> some View {
        let filters = viewModel.availableCategoryFilters
        let horizontalInset = max(40, availableWidth * 0.05)

        return ScrollViewReader { scrollProxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(filters) { filter in
                        categoryPillButton(
                            filter: filter,
                            isActive: viewModel.selectedCategoryFilter == filter
                        )
                        .id(filter.id)
                    }
                }
                .padding(.horizontal, horizontalInset)
                .frame(minWidth: availableWidth)
            }
            .frame(height: 32)
            .onChange(of: viewModel.selectedCategoryFilter) { _, newFilter in
                withAnimation(.easeOut(duration: 0.16)) {
                    scrollProxy.scrollTo(newFilter.id, anchor: .center)
                }
            }
        }
    }

    private func categoryPillButton(filter: LauncherCategoryFilter, isActive: Bool) -> some View {
        let textColor: Color = isActive ? .white : .white.opacity(0.76)
        let fillColor: Color = isActive ? .white.opacity(0.24) : .white.opacity(0.08)
        let strokeColor: Color = isActive ? .white.opacity(0.50) : .white.opacity(0.14)
        let weight: Font.Weight = isActive ? .semibold : .medium

        return Button {
            withAnimation(.easeOut(duration: 0.16)) {
                viewModel.selectCategoryFilter(filter)
            }
        } label: {
            Text(filter.displayName)
                .font(.system(size: 12.5, weight: weight))
                .foregroundStyle(textColor)
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(fillColor)
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(strokeColor, lineWidth: 1)
                        )
                )
        }
        .buttonStyle(.plain)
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
            var indices = lower <= upper ? Array(lower...upper) : []
            // Keep the drag source page mounted while dragging across multiple pages so SwiftUI
            // does not cancel the active DragGesture when flipping more than 1 page away.
            if let origin = dragOriginPage, pages.indices.contains(origin), !indices.contains(origin) {
                indices.append(origin)
            }
            return indices
        }()

        return ZStack {
            // Blank-space click-to-dismiss + mouse left-drag-to-swipe layer sitting strictly behind icons
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    if viewModel.openFolderID != nil {
                        viewModel.closeFolder()
                    } else if draggingItem == nil && !isMouseSwipingPage {
                        viewModel.onRequestClose?()
                    }
                }
                .gesture(mousePageSwipeGesture(pageWidth: pageWidth))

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
                        canvasSize: availableSize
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
        canvasSize: CGSize
    ) -> some View {
        let columns = Array(
            repeating: SwiftUI.GridItem(.flexible(minimum: 90), spacing: 18, alignment: .top),
            count: viewModel.dimensions.columns
        )
        let rowSpacing = CGFloat(
            GridDimensions.recommendedRowSpacing(
                canvasHeight: Double(canvasSize.height),
                rows: viewModel.dimensions.rows,
                iconSize: viewModel.dimensions.iconSize,
                hasCategoryBar: true
            )
        )

        return LazyVGrid(columns: columns, alignment: .center, spacing: rowSpacing) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let isSelected = isCurrentPage && viewModel.selectedIndex == index
                let isBeingDragged = draggingItem?.id == item.id
                let isFolderMergeTarget = isCurrentPage && isMergeTarget(itemID: item.id)
                let insertEdge = isCurrentPage ? insertionEdge(for: item.id) : nil

                gridItemCell(
                    item: item,
                    isSelected: isSelected,
                    isBeingDragged: isBeingDragged,
                    isFolderMergeTarget: isFolderMergeTarget,
                    insertEdge: insertEdge,
                    isCurrentPage: isCurrentPage,
                    canvasSize: canvasSize
                )
            }
        }
        .padding(.horizontal, horizontalInset)
        .padding(.top, 10)
    }

    @ViewBuilder
    private func gridItemCell(
        item: LaunchGridCore.GridItem,
        isSelected: Bool,
        isBeingDragged: Bool,
        isFolderMergeTarget: Bool,
        insertEdge: HorizontalEdge?,
        isCurrentPage: Bool,
        canvasSize: CGSize
    ) -> some View {
        Group {
            switch item {
            case .app(let key):
                if let app = viewModel.appsByKey[key] {
                    AppTileView(
                        app: app,
                        iconCache: viewModel.iconCache,
                        iconSize: viewModel.dimensions.iconSize,
                        isSelected: isSelected,
                        isFolderMergeTarget: isFolderMergeTarget,
                        revision: viewModel.iconWarmupRevision,
                        onLaunch: { viewModel.launchApp(app) },
                        onRevealInFinder: { viewModel.revealInFinder(app) },
                        onHide: { viewModel.hideAppWithUndo(app) },
                        onMoveToTrash: { viewModel.requestMoveToTrash(app) }
                    )
                }
            case .folder(let folder):
                FolderTileView(
                    folder: folder,
                    appsByKey: viewModel.appsByKey,
                    iconCache: viewModel.iconCache,
                    iconSize: viewModel.dimensions.iconSize,
                    isSelected: isSelected,
                    isFolderMergeTarget: isFolderMergeTarget,
                    revision: viewModel.iconWarmupRevision
                ) {
                    viewModel.openFolder(folder.id, selectFirst: false)
                }
            }
        }
        .opacity(isBeingDragged ? 0.22 : 1.0)
        .scaleEffect(isBeingDragged ? 0.92 : 1.0)
        .overlay(alignment: .leading) {
            if insertEdge == .leading {
                insertionBar
                    .offset(x: -6)
            }
        }
        .overlay(alignment: .trailing) {
            if insertEdge == .trailing {
                insertionBar
                    .offset(x: 6)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: GridItemFramesKey.self,
                    value: isCurrentPage
                        ? [item.id: proxy.frame(in: .named("launchgrid.canvas"))]
                        : [:]
                )
            }
        )
        .gesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named("launchgrid.canvas"))
                .onChanged { value in
                    guard !viewModel.isShowingFlatGrid, viewModel.openFolderID == nil else { return }
                    if draggingItem == nil {
                        draggingItem = item
                        dragOriginPage = viewModel.currentPage
                        viewModel.selectedIndex = nil
                    }
                    dragCursor.location = value.location
                    updateDragState(draggedItem: item, at: value.location, canvasSize: canvasSize)
                }
                .onEnded { value in
                    guard let activeItem = draggingItem else { return }
                    let finalIntent = resolveDropIntent(
                        draggedItem: activeItem,
                        at: value.location,
                        canvasSize: canvasSize
                    )
                    endDrag()
                    if let finalIntent {
                        withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                            commitDrop(draggedItem: activeItem, intent: finalIntent)
                        }
                    }
                }
        )
    }

    /// Mouse left-click-and-drag horizontal swipe on empty grid/background space to flip pages smoothly.
    private func mousePageSwipeGesture(pageWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .named("launchgrid.canvas"))
            .onChanged { value in
                guard !viewModel.isShowingFlatGrid,
                      viewModel.openFolderID == nil,
                      draggingItem == nil,
                      viewModel.pageCount > 1 else { return }

                let dx = value.translation.width
                let dy = value.translation.height
                if !isMouseSwipingPage {
                    guard abs(dx) >= abs(dy) * 0.7 else { return }
                    isMouseSwipingPage = true
                }

                let resistance: CGFloat
                if (dx > 0 && viewModel.currentPage == 0) ||
                    (dx < 0 && viewModel.currentPage >= viewModel.pageCount - 1) {
                    resistance = 0.25
                } else {
                    resistance = 1.0
                }
                viewModel.pageSwipeOffset = dx * resistance
            }
            .onEnded { value in
                guard isMouseSwipingPage else { return }
                let dx = value.translation.width
                let predicted = value.predictedEndTranslation.width
                let threshold = max(64.0, pageWidth * 0.08)

                if (dx < -threshold || predicted < -threshold * 1.4) && viewModel.currentPage < viewModel.pageCount - 1 {
                    viewModel.nextPage()
                } else if (dx > threshold || predicted > threshold * 1.4) && viewModel.currentPage > 0 {
                    viewModel.previousPage()
                } else {
                    viewModel.pageSwipeOffset = 0
                }

                // Clear flag on next tick so trailing tap recognizer cannot dismiss the launcher
                DispatchQueue.main.async {
                    isMouseSwipingPage = false
                }
            }
    }

    private var insertionBar: some View {
        Capsule()
            .fill(Color.white.opacity(0.90))
            .frame(width: 4, height: viewModel.dimensions.iconSize * 0.82)
            .shadow(color: .white.opacity(0.65), radius: 6)
    }

    // MARK: - Drag State & Hit-Testing

    private func updateDragState(
        draggedItem: LaunchGridCore.GridItem,
        at point: CGPoint,
        canvasSize: CGSize
    ) {
        let nextIntent = resolveDropIntent(draggedItem: draggedItem, at: point, canvasSize: canvasSize)
        if dropIntent != nextIntent {
            dropIntent = nextIntent
        }

        let edgeZone: CGFloat = 110
        let newEdge: DragEdgeSide?
        if point.x < edgeZone && viewModel.currentPage > 0 {
            newEdge = .left
        } else if point.x > canvasSize.width - edgeZone &&
                    (viewModel.currentPage < viewModel.pageCount - 1 || viewModel.currentPageItems.count > 1) {
            newEdge = .right
        } else {
            newEdge = nil
        }

        if newEdge != activeEdgeSide {
            activeEdgeSide = newEdge
            edgeFlipTask?.cancel()
            edgeFlipTask = nil

            if let newEdge {
                edgeFlipTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(380))
                    while !Task.isCancelled, draggingItem != nil, activeEdgeSide == newEdge {
                        switch newEdge {
                        case .left:
                            if viewModel.currentPage > 0 {
                                viewModel.goToPage(viewModel.currentPage - 1)
                            } else {
                                return
                            }
                        case .right:
                            if viewModel.currentPage < viewModel.pageCount - 1 {
                                viewModel.goToPage(viewModel.currentPage + 1)
                            } else {
                                return
                            }
                        }
                        try? await Task.sleep(for: .milliseconds(650))
                    }
                }
            }
        }
    }

    private func endDrag() {
        edgeFlipTask?.cancel()
        edgeFlipTask = nil
        activeEdgeSide = nil
        draggingItem = nil
        dragOriginPage = nil
        dropIntent = nil
    }

    private func resolveDropIntent(
        draggedItem: LaunchGridCore.GridItem,
        at point: CGPoint,
        canvasSize: CGSize
    ) -> GridDropIntent? {
        if point.x > canvasSize.width - 76 &&
            viewModel.currentPage == viewModel.pageCount - 1 &&
            viewModel.currentPageItems.count > 1 {
            return .moveToNewTrailingPage
        }

        let items = viewModel.currentPageItems
        let isDraggingApp: String?
        if case .app(let key) = draggedItem {
            isDraggingApp = key
        } else {
            isDraggingApp = nil
        }

        for candidate in items {
            guard candidate.id != draggedItem.id,
                  let rect = itemFrames[candidate.id] else {
                continue
            }

            let mergeRect = rect.insetBy(dx: rect.width * 0.22, dy: rect.height * 0.22)
            if isDraggingApp != nil, mergeRect.contains(point) {
                switch candidate {
                case .app(let targetKey):
                    return .createFolder(ontoAppKey: targetKey, targetID: candidate.id)
                case .folder(let folder):
                    return .addToFolder(folderID: folder.id, targetID: candidate.id)
                }
            }

            let expandedRect = rect.insetBy(dx: -12, dy: -12)
            if expandedRect.contains(point) {
                let placeAfter = point.x >= rect.midX
                return .insertRelative(anchorID: candidate.id, placeAfter: placeAfter)
            }
        }

        if let loc = LayoutEngine.locateItem(id: draggedItem.id, in: viewModel.layout),
           loc.pageIndex != viewModel.currentPage {
            if let lastItem = items.last, lastItem.id != draggedItem.id {
                return .insertRelative(anchorID: lastItem.id, placeAfter: true)
            }
            return .appendToPage(page: viewModel.currentPage)
        }
        return nil
    }

    private func commitDrop(draggedItem: LaunchGridCore.GridItem, intent: GridDropIntent) {
        switch intent {
        case .createFolder(let targetAppKey, _):
            if case .app(let draggedKey) = draggedItem {
                viewModel.mergeAppsIntoFolder(draggedAppKey: draggedKey, ontoAppKey: targetAppKey)
            }
        case .addToFolder(let folderID, _):
            if case .app(let draggedKey) = draggedItem {
                viewModel.addAppToFolder(appKey: draggedKey, folderID: folderID)
            }
        case .insertRelative(let anchorID, let placeAfter):
            viewModel.moveTopLevelItemRelativeToAnchor(
                itemID: draggedItem.id,
                anchorID: anchorID,
                placeAfter: placeAfter
            )
        case .appendToPage(let targetPage):
            viewModel.moveTopLevelItem(
                itemID: draggedItem.id,
                toPage: targetPage,
                toIndex: Int.max
            )
        case .moveToNewTrailingPage:
            viewModel.moveTopLevelItemToNewTrailingPage(itemID: draggedItem.id)
        }
    }

    private func isMergeTarget(itemID: String) -> Bool {
        switch dropIntent {
        case .createFolder(_, let targetID), .addToFolder(_, let targetID):
            return targetID == itemID
        default:
            return false
        }
    }

    private func insertionEdge(for itemID: String) -> HorizontalEdge? {
        if case .insertRelative(let anchorID, let placeAfter) = dropIntent, anchorID == itemID {
            return placeAfter ? .trailing : .leading
        }
        return nil
    }

    @ViewBuilder
    private func dragEdgeIndicators() -> some View {
        HStack {
            if activeEdgeSide == .left && viewModel.currentPage > 0 {
                edgePill(icon: "chevron.left", title: "上一页")
                    .padding(.leading, 18)
            }
            Spacer()
            if activeEdgeSide == .right {
                if viewModel.currentPage < viewModel.pageCount - 1 {
                    edgePill(icon: "chevron.right", title: "下一页")
                        .padding(.trailing, 18)
                } else if viewModel.currentPageItems.count > 1 {
                    edgePill(icon: "plus", title: "松开新建页")
                        .padding(.trailing, 18)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.16), value: activeEdgeSide)
    }

    private func edgePill(icon: String, title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
            Text(title)
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.white.opacity(0.18))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.white.opacity(0.32), lineWidth: 1)
                )
        )
    }

    // MARK: - Flat Grid (Category Filter & Search Results with Auto-Scroll)

    private func flatGridView(availableSize: CGSize) -> some View {
        let results = viewModel.flatGridApps
        let horizontalInset = max(64, availableSize.width * 0.085)
        let columns = Array(
            repeating: SwiftUI.GridItem(.flexible(minimum: 90), spacing: 18, alignment: .top),
            count: viewModel.dimensions.columns
        )

        return Group {
            if results.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: viewModel.isSearching ? "magnifyingglass" : "square.grid.2x2")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(.white.opacity(0.40))
                    Text(emptyFlatGridMessage)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: columns, alignment: .center, spacing: 24) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, app in
                                AppTileView(
                                    app: app,
                                    iconCache: viewModel.iconCache,
                                    iconSize: viewModel.dimensions.iconSize,
                                    isSelected: viewModel.selectedIndex == index,
                                    isFolderMergeTarget: false,
                                    revision: viewModel.iconWarmupRevision,
                                    shortcutBadgeNumber: (viewModel.isSearching && index < 9) ? (index + 1) : nil,
                                    onLaunch: { viewModel.launchApp(app) },
                                    onRevealInFinder: { viewModel.revealInFinder(app) },
                                    onHide: { viewModel.hideAppWithUndo(app) },
                                    onMoveToTrash: { viewModel.requestMoveToTrash(app) }
                                )
                                .id(app.id)
                            }
                        }
                        .padding(.horizontal, horizontalInset)
                        .padding(.top, 10)
                        .padding(.bottom, 24)
                    }
                    .onChange(of: viewModel.selectedIndex) { _, newIdx in
                        guard let newIdx, results.indices.contains(newIdx) else { return }
                        withAnimation(.easeOut(duration: 0.14)) {
                            scrollProxy.scrollTo(results[newIdx].id, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyFlatGridMessage: String {
        if viewModel.isSearching {
            if viewModel.isFilteringByCategory {
                return "在「\(viewModel.selectedCategoryFilter.displayName)」中没有找到匹配「\(viewModel.searchQuery)」的应用"
            }
            return "没有找到匹配「\(viewModel.searchQuery)」的应用"
        }
        if viewModel.selectedCategoryFilter == .frequent {
            return "暂无常用应用记录，日常打开应用后会自动汇总到这里"
        }
        return "「\(viewModel.selectedCategoryFilter.displayName)」中暂无应用"
    }

    // MARK: - Bottom Page Dots

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if !viewModel.isShowingFlatGrid && viewModel.pageCount > 1 {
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

    private func hideUndoToastBanner(_ toast: HiddenAppUndoToast) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "eye.slash")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))

            Text("已隐藏「\(toast.displayName)」")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)

            Button {
                viewModel.undoHideApp()
            } label: {
                Text("撤销")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.accentColor.opacity(0.90))
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule(style: .continuous)
                        .fill(Color.black.opacity(0.45))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(.white.opacity(0.24), lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.35), radius: 16, x: 0, y: 8)
    }
}

// MARK: - Isolated Floating Drag Preview

private struct GridDragPreviewOverlay: View {
    let item: LaunchGridCore.GridItem
    let appsByKey: [String: AppItem]
    let iconCache: IconCache
    let iconSize: Double
    let revision: Int
    let cursorState: GridDragCursorState

    var body: some View {
        Group {
            switch item {
            case .app(let key):
                if let app = appsByKey[key] {
                    VStack(spacing: 8) {
                        AsyncAppIconView(
                            app: app,
                            iconCache: iconCache,
                            size: iconSize,
                            revision: revision
                        )
                        .shadow(color: .black.opacity(0.45), radius: 14, x: 0, y: 8)
                        .scaleEffect(1.12)

                        Text(app.displayName)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 3, x: 0, y: 1)
                    }
                }
            case .folder(let folder):
                FolderTileView(
                    folder: folder,
                    appsByKey: appsByKey,
                    iconCache: iconCache,
                    iconSize: iconSize,
                    isSelected: false,
                    isFolderMergeTarget: false,
                    revision: revision,
                    onOpen: {}
                )
                .scaleEffect(1.08)
                .shadow(color: .black.opacity(0.42), radius: 14, x: 0, y: 8)
            }
        }
        .position(cursorState.location)
        .allowsHitTesting(false)
    }
}

// MARK: - App Context Menu

struct AppContextMenuContent: View {
    let app: AppItem
    let onRevealInFinder: () -> Void
    let onHide: () -> Void
    let onMoveToTrash: () -> Void

    var body: some View {
        Button {
            onRevealInFinder()
        } label: {
            Label("在访达中显示", systemImage: "folder")
        }

        Button {
            onHide()
        } label: {
            Label("在启动器中隐藏", systemImage: "eye.slash")
        }

        Divider()

        if AppActionPolicy.canMoveToTrash(url: app.url) {
            Button(role: .destructive) {
                onMoveToTrash()
            } label: {
                Label("移到废纸篓", systemImage: "trash")
            }
        } else {
            Button {} label: {
                Label("移到废纸篓（系统应用受保护）", systemImage: "trash.slash")
            }
            .disabled(true)
        }
    }
}

// MARK: - App Icon Tile

private struct AppTileView: View {
    let app: AppItem
    let iconCache: IconCache
    let iconSize: Double
    let isSelected: Bool
    let isFolderMergeTarget: Bool
    let revision: Int
    var shortcutBadgeNumber: Int? = nil
    let onLaunch: () -> Void
    let onRevealInFinder: () -> Void
    let onHide: () -> Void
    let onMoveToTrash: () -> Void

    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if isFolderMergeTarget {
                    RoundedRectangle(cornerRadius: iconSize * 0.26, style: .continuous)
                        .fill(.white.opacity(0.24))
                        .overlay(
                            RoundedRectangle(cornerRadius: iconSize * 0.26, style: .continuous)
                                .strokeBorder(.white.opacity(0.85), lineWidth: 2)
                        )
                        .frame(width: iconSize + 14, height: iconSize + 14)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }

                AsyncAppIconView(
                    app: app,
                    iconCache: iconCache,
                    size: iconSize,
                    revision: revision
                )
                .shadow(color: .black.opacity(0.32), radius: 8, x: 0, y: 4)
                .scaleEffect(isFolderMergeTarget ? 0.88 : (isHovering ? 1.06 : 1.0))
                .animation(.easeOut(duration: 0.14), value: isHovering)
                .animation(.easeOut(duration: 0.14), value: isFolderMergeTarget)

                if let badge = shortcutBadgeNumber {
                    VStack {
                        HStack {
                            Spacer()
                            Text("⌘\(badge)")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.95))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.black.opacity(0.68))
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .strokeBorder(.white.opacity(0.32), lineWidth: 0.8)
                                        )
                                )
                                .shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: 1)
                        }
                        Spacer()
                    }
                    .frame(width: iconSize + 10, height: iconSize + 10)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: iconSize + 14, height: iconSize + 14)

            Text(app.displayName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .shadow(color: .black.opacity(0.55), radius: 3, x: 0, y: 1)
                .frame(maxWidth: iconSize + 36)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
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
        .onTapGesture {
            onLaunch()
        }
        .contextMenu {
            AppContextMenuContent(
                app: app,
                onRevealInFinder: onRevealInFinder,
                onHide: onHide,
                onMoveToTrash: onMoveToTrash
            )
        }
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

// MARK: - Folder Tile

private struct FolderTileView: View {
    let folder: FolderItem
    let appsByKey: [String: AppItem]
    let iconCache: IconCache
    let iconSize: Double
    let isSelected: Bool
    let isFolderMergeTarget: Bool
    let revision: Int
    let onOpen: () -> Void

    @State private var isHovering = false

    var body: some View {
        let previewKeys = Array(folder.appKeys.prefix(9))
        let innerPadding = max(7, iconSize * 0.10)
        let miniGap: CGFloat = 3
        let miniSize = max(12, (iconSize - innerPadding * 2 - miniGap * 2) / 3.0)

        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: iconSize * 0.24, style: .continuous)
                    .fill(.white.opacity(isFolderMergeTarget ? 0.28 : 0.17))
                    .overlay(
                        RoundedRectangle(cornerRadius: iconSize * 0.24, style: .continuous)
                            .strokeBorder(
                                .white.opacity(isFolderMergeTarget ? 0.85 : 0.28),
                                lineWidth: isFolderMergeTarget ? 2 : 1
                            )
                    )
                    .shadow(color: .black.opacity(0.28), radius: 8, x: 0, y: 4)

                LazyVGrid(
                    columns: Array(repeating: SwiftUI.GridItem(.fixed(miniSize), spacing: miniGap), count: 3),
                    spacing: miniGap
                ) {
                    ForEach(previewKeys, id: \.self) { key in
                        if let app = appsByKey[key] {
                            AsyncAppIconView(
                                app: app,
                                iconCache: iconCache,
                                size: miniSize,
                                revision: revision
                            )
                        }
                    }
                }
                .padding(innerPadding)
            }
            .frame(width: iconSize, height: iconSize)
            .scaleEffect(isFolderMergeTarget ? 1.10 : (isHovering ? 1.05 : 1.0))
            .animation(.easeOut(duration: 0.14), value: isHovering)
            .animation(.easeOut(duration: 0.14), value: isFolderMergeTarget)
            .frame(width: iconSize + 14, height: iconSize + 14)

            Text(folder.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .shadow(color: .black.opacity(0.55), radius: 3, x: 0, y: 1)
                .frame(maxWidth: iconSize + 36)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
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
        .onTapGesture {
            onOpen()
        }
        .onHover { hovering in
            isHovering = hovering
        }
    }
}
