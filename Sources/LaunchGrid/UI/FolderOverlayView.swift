import AppKit
import LaunchGridCore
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
    @State private var dragLocation: CGPoint = .zero
    @State private var isDraggedOutsideCard: Bool = false
    @State private var hoverInsertIndex: Int? = nil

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

                ScrollView(.vertical, showsIndicators: false) {
                    let cols = Array(
                        repeating: SwiftUI.GridItem(.flexible(minimum: 100), spacing: 16, alignment: .top),
                        count: 4
                    )
                    LazyVGrid(columns: cols, alignment: .center, spacing: 22) {
                        ForEach(Array(folderApps.enumerated()), id: \.element.id) { idx, app in
                            folderAppTile(app: app, index: idx)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                }
                .frame(maxHeight: cardMaxHeight - 108)

                Text("拖动图标到框外可移出文件夹；清空后自动解散")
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

            // Floating drag preview
            if let key = draggingAppKey, let app = viewModel.appsByKey[key] {
                VStack(spacing: 6) {
                    Image(nsImage: viewModel.iconCache.icon(for: app))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: viewModel.dimensions.iconSize * 0.96, height: viewModel.dimensions.iconSize * 0.96)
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
                .position(dragLocation)
                .allowsHitTesting(false)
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
        let isInsertTarget = hoverInsertIndex == index && !isDragging && !isDraggedOutsideCard
        let iconSize = min(viewModel.dimensions.iconSize, 82)

        return VStack(spacing: 8) {
            Image(nsImage: viewModel.iconCache.icon(for: app))
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .frame(width: iconSize, height: iconSize)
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
                .fill(isInsertTarget ? Color.white.opacity(0.14) : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isInsertTarget ? Color.white.opacity(0.45) : Color.clear, lineWidth: 1.5)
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
                    dragLocation = value.location
                    let outside = cardFrame != .zero && !cardFrame.contains(value.location)
                    isDraggedOutsideCard = outside
                    if outside {
                        hoverInsertIndex = nil
                    } else {
                        hoverInsertIndex = resolveFolderTargetIndex(at: value.location)
                    }
                }
                .onEnded { value in
                    let outside = cardFrame != .zero && !cardFrame.contains(value.location)
                    let draggedKey = app.id
                    let targetIndex = resolveFolderTargetIndex(at: value.location)

                    draggingAppKey = nil
                    isDraggedOutsideCard = false
                    hoverInsertIndex = nil

                    if outside {
                        withAnimation(.interactiveSpring(response: 0.26, dampingFraction: 0.86)) {
                            viewModel.removeAppFromFolder(appKey: draggedKey, folderID: folder.id)
                        }
                    } else if let targetIndex, targetIndex != index {
                        withAnimation(.interactiveSpring(response: 0.24, dampingFraction: 0.86)) {
                            viewModel.reorderAppInFolder(
                                folderID: folder.id,
                                fromIndex: index,
                                toIndex: targetIndex
                            )
                        }
                    }
                }
        )
    }

    private func resolveFolderTargetIndex(at point: CGPoint) -> Int? {
        for (idx, key) in folder.appKeys.enumerated() {
            if let rect = itemFrames[key], rect.contains(point) {
                return idx
            }
        }
        return nil
    }
}
