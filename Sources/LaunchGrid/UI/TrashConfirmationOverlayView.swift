import AppKit
import LaunchGridCore
import SwiftUI

/// Modal "move to Trash" confirmation drawn inside the launcher itself.
///
/// It replaces the old `NSAlert`: a separate alert window ended up underneath the launcher
/// panel (which sits above the status-window level) and could not be clicked. Being part of
/// the launcher's own view tree, this overlay is always on top of the grid on every Space
/// and display.
struct TrashConfirmationOverlayView: View {
    let viewModel: LauncherViewModel
    let confirmation: TrashConfirmationState
    let canvasSize: CGSize

    var body: some View {
        let cardWidth = min(460, max(360, canvasSize.width * 0.34))

        ZStack {
            // Backdrop: blocks every click to the grid below. Clicking it cancels the
            // confirmation (or closes the error) but never hides the launcher.
            Color.black.opacity(0.50)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    switch confirmation.phase {
                    case .confirming:
                        viewModel.cancelTrashConfirmation()
                    case .failed:
                        viewModel.dismissTrashError()
                    case .trashing:
                        break
                    }
                }

            VStack(spacing: 16) {
                switch confirmation.phase {
                case .confirming:
                    confirmingContent
                case .trashing:
                    trashingContent
                case .failed:
                    failedContent
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 26)
            .frame(width: cardWidth)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(Color.black.opacity(0.32))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                    )
            )
            .shadow(color: .black.opacity(0.45), radius: 32, x: 0, y: 18)
            // Clicks on the card itself must not fall through to the cancelling backdrop.
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .onTapGesture {}
        }
        .animation(.easeOut(duration: 0.16), value: confirmation.phase)
    }

    // MARK: - Phases

    @ViewBuilder
    private var confirmingContent: some View {
        appIcon

        Text("确定要将「\(confirmation.app.displayName)」移到废纸篓吗？")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

        pathLabel

        Text("移到废纸篓后，可随时在访达的废纸篓中放回原处。")
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.62))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

        HStack(spacing: 12) {
            overlayButton(title: "取消", isDestructive: false) {
                viewModel.cancelTrashConfirmation()
            }
            overlayButton(title: "移到废纸篓", isDestructive: true) {
                viewModel.confirmMoveToTrash()
            }
        }
        .padding(.top, 4)

        Text("Esc 取消 · ⌘⌫ 确认")
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.42))
    }

    @ViewBuilder
    private var trashingContent: some View {
        appIcon

        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .tint(.white)
            Text("正在将「\(confirmation.app.displayName)」移到废纸篓…")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var failedContent: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: 34))
            .foregroundStyle(.yellow)

        Text("无法将「\(confirmation.app.displayName)」移到废纸篓")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

        if let message = confirmation.errorMessage, !message.isEmpty {
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }

        pathLabel

        overlayButton(title: "好", isDestructive: false) {
            viewModel.dismissTrashError()
        }
        .frame(maxWidth: 160)
        .padding(.top, 4)
    }

    // MARK: - Pieces

    private var appIcon: some View {
        AsyncAppIconView(
            app: confirmation.app,
            iconCache: viewModel.iconCache,
            size: 72,
            revision: viewModel.iconWarmupRevision
        )
        .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 4)
    }

    private var pathLabel: some View {
        Text(confirmation.app.url.path)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.white.opacity(0.55))
            .lineLimit(2)
            .truncationMode(.middle)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.08))
            )
    }

    private func overlayButton(
        title: String,
        isDestructive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isDestructive ? Color.red.opacity(0.82) : Color.white.opacity(0.16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(isDestructive ? 0.30 : 0.24), lineWidth: 1)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
