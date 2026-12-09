import AppKit
import LaunchGridCore
import Observation
import SwiftUI

private struct FolderCardFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

private struct FolderItemFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

@MainActor
@Observable
private final class FolderDragCursorState {
    var location: CGPoint = .zero
}

struct FolderOverlayView: View {
    @Bindable var viewModel: LauncherViewModel
    let folder: FolderItem
    let canvasSize: CGSize

    @State private var draftName: String = ""
    @State private var isEditingTitle = false
    @FocusState private var titleFieldFocused: Bool

    @State private var cardFrame: CGRect = .zero
    @State private var itemFrames: [String: CGRect] = [:]
    @State private var draggingAppKey: String? = nil
    @State private var dragCursor = FolderDragCursorState()
    @State private var isDraggedOutsideCard: Bool = false
    @State private var hoverInsertKey: String? = nil

    var body: some View {
        let cardWidth = min(760, max(440, canvasSize.width * 0.56))
        let cardMaxHeight = min(560, max(360, canvasSize.height * 0.66))
        let folderApps: [AppItem] = folder.appKeys.compactMap { viewModel.appsByKey[$0] }

        ZStack {
            // Backdrop dim - clicking outside closes folder
            Color.black.opacity(isDraggedOutsideCard ? 0.20 : 0.44)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    commitTitleIfNeeded()
                    viewModel.closeFolder()
                }
                .animation(.easeOut(duration: 0.16), value: isDraggedOutsideCard)

            // Centered glass folder container
            VStack(spacing: 18) {
                titleHeader
                    .padding(.top, 24)
                    .padding(.horizontal, 28)

                ScrollViewReader { scrollProxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        let cols = Array(
                            repeating: SwiftUI.GridItem(.flexible(minimum: 100), spacing: 16, alignment: .top),
                            count: 4
                        )
                        LazyVGrid(columns: cols, alignment: .center, spacing: 22) {
                            ForEach(Array(folderApps.enumerated()), id: \.element.id) { idx, app in
                                folderAppTile(app: app, index: idx)
                                    .id(app.id)
                            }
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 12)
                    }
                    .frame(maxHeight: cardMaxHeight - 108)
                    .onChange(of: viewModel.folderSelectedIndex) { _, newIdx in
                        guard let newIdx, folderApps.indices.contains(newIdx) else { return }
                        withAnimation(.easeOut(duration: 0.14)) {
                            scrollProxy.scrollTo(folderApps[newIdx].id, anchor: .center)
                        }
                    }
                }

                Text("方向键选择 / 回车启动 · 拖动图标到框外可移出文件夹")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.bottom, 16)
            }
            .frame(width: cardWidth)
            .frame(minHeight: 280, maxHeight: cardMaxHeight)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(Color.black.opacity(0.28))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(
                                isDraggedOutsideCard ? Color.white.opacity(0.18) : Color.white.opacity(0.28),
                                lineWidth: 1
                            )
                    )
            )
            .shadow(color: .black.opacity(0.42), radius: 32, x: 0, y: 18)
            .opacity(isDraggedOutsideCard ? 0.55 : 1.0)
            .scaleEffect(isDraggedOutsideCard ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.16), value: isDraggedOutsideCard)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: FolderCardFrameKey.self,
                        value: proxy.frame(in: .named("launchgrid.folder.canvas"))
                    )
                }
            )

            // Isolated floating drag preview so pointer moves do not invalidate the grid
            if let key = draggingAppKey, let app = viewModel.appsByKey[key] {
                FolderDragPreviewOverlay(
                    app: app,
                    iconCache: viewModel.iconCache,
                    iconSize: min(viewModel.dimensions.iconSize, 82),
                    revision: viewModel.iconWarmupRevision,
                    isDraggedOutsideCard: isDraggedOutsideCard,
                    cursorState: dragCursor
                )
            }
        }
        .coordinateSpace(name: "launchgrid.folder.canvas")
        .onPreferenceChange(FolderCardFrameKey.self) { cardFrame = $0 }
        .onPreferenceChange(FolderItemFramesKey.self) { itemFrames = $0 }
        .onAppear {
            draftName = folder.name
        }
        .onChange(of: folder.name) { _, newValue in
            if !isEditingTitle {
                draftName = newValue
            }
        }
        .onChange(of: titleFieldFocused) { _, focused in
            if !focused && isEditingTitle {
                commitTitleIfNeeded()
            }
        }
    }

    // MARK: - Title Header

    @ViewBuilder
    private var titleHeader: some View {
        if isEditingTitle {
            HStack(spacing: 8) {
                TextField("文件夹名称", text: $draftName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .focused($titleFieldFocused)
                    .onSubmit {
                        commitTitleIfNeeded()
                    }
                    .onExitCommand {
                        draftName = folder.name
                        isEditingTitle = false
                        viewModel.isEditingFolderName = false
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(maxWidth: 320)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(.white.opacity(0.16))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(.white.opacity(0.36), lineWidth: 1)
                            )
                    )
            }
        } else {
            Button {
                draftName = folder.name
                isEditingTitle = true
                viewModel.isEditingFolderName = true
                DispatchQueue.main.async {
                    titleFieldFocused = true
                }
            } label: {
                HStack(spacing: 8) {
                    Text(folder.name)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                    Image(systemName: "pencil")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击重命名文件夹")
        }
    }

    private func commitTitleIfNeeded() {
        guard isEditingTitle else { return }
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != folder.name {
            viewModel.renameFolder(id: folder.id, newName: trimmed)
        } else {
            draftName = folder.name
        }
        isEditingTitle = false
        viewModel.isEditingFolderName = false
    }

    // MARK: - Folder App Tile

    private func folderAppTile(app: AppItem, index: Int) -> some View {
        let isDragging = draggingAppKey == app.id
        let isInsertTarget = hoverInsertKey == app.id && !isDragging && !isDraggedOutsideCard
        let isKeyboardSelected = viewModel.folderSelectedIndex == index && !isDragging
        let iconSize = min(viewModel.dimensions.iconSize, 82)

        return VStack(spacing: 8) {
            AsyncAppIconView(
                app: app,
                iconCache: viewModel.iconCache,
                size: iconSize,
                revision: viewModel.iconWarmupRevision
            )
            .shadow(color: .black.opacity(0.32), radius: 6, x: 0, y: 3)

            Text(app.displayName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .shadow(color: .black.opacity(0.5), radius: 2, x: 0, y: 1)
                .frame(maxWidth: iconSize + 30)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    isKeyboardSelected
                        ? Color.white.opacity(0.22)
                        : (isInsertTarget ? Color.white.opacity(0.14) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isKeyboardSelected
                                ? Color.white.opacity(0.55)
                                : (isInsertTarget ? Color.white.opacity(0.45) : Color.clear),
                            lineWidth: 1.5
                        )
                )
        )
        .opacity(isDragging ? 0.22 : 1.0)
        .scaleEffect(isDragging ? 0.92 : 1.0)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: FolderItemFramesKey.self,
                    value: [app.id: proxy.frame(in: .named("launchgrid.folder.canvas"))]
                )
            }
        )
        .onTapGesture {
            commitTitleIfNeeded()
            viewModel.launchApp(app)
        }
        .contextMenu {
            AppContextMenuContent(
                app: app,
                onRevealInFinder: {
                    commitTitleIfNeeded()
                    viewModel.revealInFinder(app)
                },
                onHide: {
                    commitTitleIfNeeded()
                    viewModel.hideAppWithUndo(app)
                },
                onMoveToTrash: {
                    commitTitleIfNeeded()
                    viewModel.requestMoveToTrash(app)
                }
            )
        }
        .gesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named("launchgrid.folder.canvas"))
                .onChanged { value in
                    if draggingAppKey == nil {
                        commitTitleIfNeeded()
                        draggingAppKey = app.id
                    }
                    dragCursor.location = value.location
                    let outside = cardFrame != .zero && !cardFrame.contains(value.location)
                    if isDraggedOutsideCard != outside {
                        isDraggedOutsideCard = outside
                    }
                    let nextTarget = outside ? nil : resolveFolderTargetKey(at: value.location)
                    if hoverInsertKey != nextTarget {
                        hoverInsertKey = nextTarget
                    }
                }
                .onEnded { value in
                    let outside = cardFrame != .zero && !cardFrame.contains(value.location)
                    let draggedKey = app.id
                    let targetKey = resolveFolderTargetKey(at: value.location)

                    draggingAppKey = nil
                    isDraggedOutsideCard = false
                    hoverInsertKey = nil

                    if outside {
                        withAnimation(.interactiveSpring(response: 0.26, dampingFraction: 0.86)) {
                            viewModel.removeAppFromFolder(appKey: draggedKey, folderID: folder.id)
                        }
                    } else if let targetKey, targetKey != draggedKey {
                        withAnimation(.interactiveSpring(response: 0.24, dampingFraction: 0.86)) {
                            viewModel.reorderAppInFolder(
                                folderID: folder.id,
                                fromAppKey: draggedKey,
                                toAppKey: targetKey
                            )
                        }
                    }
                }
        )
    }

    private func resolveFolderTargetKey(at point: CGPoint) -> String? {
        for key in folder.appKeys {
            if let rect = itemFrames[key], rect.contains(point) {
                return key
            }
        }
        return nil
    }
}

private struct FolderDragPreviewOverlay: View {
    let app: AppItem
    let iconCache: IconCache
    let iconSize: Double
    let revision: Int
    let isDraggedOutsideCard: Bool
    let cursorState: FolderDragCursorState

    var body: some View {
        VStack(spacing: 6) {
            AsyncAppIconView(
                app: app,
                iconCache: iconCache,
                size: iconSize * 0.96,
                revision: revision
            )
            .shadow(color: .black.opacity(0.45), radius: 14, x: 0, y: 8)
            .scaleEffect(1.1)

            if isDraggedOutsideCard {
                Text("松开移出文件夹")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.accentColor.opacity(0.92)))
            } else {
                Text(app.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 3, x: 0, y: 1)
            }
        }
        .position(cursorState.location)
        .allowsHitTesting(false)
    }
}
