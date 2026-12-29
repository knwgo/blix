import SwiftUI
import BlixCore

struct RejectReviewSheet: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showFinalConfirm = false

    private var rejected: [FilmFrame] {
        viewModel.rejectedItems
    }

    private var formattedSize: String {
        let bytes = viewModel.rejectedTotalBytes()
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file
        return fmt.string(fromByteCount: bytes)
    }

    private let columns = [
        GridItem(.adaptive(minimum: 135, maximum: 170), spacing: 12)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top Plate Header
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "trash")
                    .font(BlixType.titleSmall)
                    .foregroundStyle(BlixTheme.safelightCrimson)
                    .frame(width: 28, height: 28)
                    .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                            .stroke(BlixTheme.safelightCrimson.opacity(0.32), lineWidth: 0.75)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.t(.rejectReviewTitle))
                        .font(BlixType.title)
                        .foregroundStyle(BlixTheme.paperIvory)
                    Text("\(settings.formatFrameCount(rejected.count)) · \(formattedSize)")
                        .blixEngraving(size: 11, tracking: 0.6)
                        .contentTransition(.numericText(value: Double(rejected.count)))
                        .foregroundStyle(BlixTheme.silverInk)
                }

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .blixTopPlate()

            VStack(alignment: .leading, spacing: 12) {
                // Reassurance banner (macOS Trash — non-destructive)
                HStack(spacing: 8) {
                    Image(systemName: "shield.checkered")
                        .font(BlixType.body)
                        .foregroundStyle(BlixTheme.pickEmerald)
                    Text(settings.t(.rejectReviewNotice))
                        .font(BlixType.bodySmall)
                        .foregroundStyle(BlixTheme.warmStone)
                        .lineSpacing(1.5)
                }
                .padding(.leading, 12)
                .padding(.trailing, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BlixTheme.recessBg)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(BlixTheme.pickEmerald.opacity(0.85))
                        .frame(width: 2)
                }
                .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                .overlay(
                    RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                        .stroke(BlixTheme.hairline, lineWidth: 0.75)
                )

                // Grid of rejected frames (portrait-aware .fit)
                if rejected.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle")
                            .font(BlixType.display)
                            .foregroundStyle(BlixTheme.pickEmerald)
                        Text(settings.t(.allRejectedRescued))
                            .font(BlixType.body)
                            .foregroundStyle(BlixTheme.warmStone)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusPanel))
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                            .stroke(BlixTheme.hairline, lineWidth: 0.75)
                    )
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(rejected) { item in
                                rejectCard(item)
                            }
                        }
                        .padding(12)
                        .animation(
                            BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion),
                            value: rejected.map(\.url)
                        )
                    }
                    .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusPanel))
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                            .stroke(BlixTheme.hairline, lineWidth: 0.75)
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Top Plate Footer Actions
            HStack {
                BlixPillButton(
                    settings.t(.cancel),
                    style: .ghost
                ) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                BlixPillButton(
                    "\(settings.t(.moveToTrashAction)) (\(rejected.count))",
                    icon: "trash",
                    style: .destructive,
                    isDisabled: rejected.isEmpty
                ) {
                    showFinalConfirm = true
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .blixTopPlate()
        }
        .frame(width: 640, height: 500)
        .background(BlixTheme.panelBg)
        .preferredColorScheme(.dark)
        .alert(settings.t(.confirmTrashTitle), isPresented: $showFinalConfirm) {
            Button(settings.t(.cancel), role: .cancel) {}
            Button("\(settings.t(.confirmTrashBtn)) (\(rejected.count))", role: .destructive) {
                viewModel.trashRejectedOriginals()
                dismiss()
            }
        } message: {
            Text("\(settings.formatFrameCount(rejected.count)) (\(formattedSize))\n\(settings.t(.rejectReviewNotice))")
        }
    }

    private func rejectCard(_ item: FilmFrame) -> some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    BlixTheme.obsidianBg

                    if let thumb = viewModel.displayThumbnail(for: item.url) {
                        Image(nsImage: thumb)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                            .padding(4)
                    } else {
                        Image(systemName: "photo")
                            .font(BlixType.title)
                            .foregroundStyle(BlixTheme.mutedStone)
                    }
                }
                .frame(height: 112)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusTight))

                RescueStampButton(title: settings.t(.rescuePhoto)) {
                    viewModel.rescueFromRejected(item.url)
                }
                .padding(4)
            }

            HStack(spacing: 4) {
                Text(item.frameCode)
                    .blixEngraving(size: 10, tracking: 0.6)
                    .foregroundStyle(BlixTheme.warmStone)
                Text(item.fileName)
                    .font(BlixType.caption)
                    .monospacedDigit()
                    .foregroundStyle(BlixTheme.silverInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(8)
        .background(BlixTheme.cardBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.safelightCrimson.opacity(0.28), lineWidth: 0.75)
        )
    }
}

private struct RescueStampButton: View {
    let title: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(BlixType.caption.weight(.semibold))
                .tracking(0.3)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .foregroundStyle(isHovering ? BlixTheme.obsidianBg : BlixTheme.pickEmerald)
                .background(
                    isHovering ? BlixTheme.pickEmerald : BlixTheme.obsidianBg.opacity(0.92),
                    in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                        .stroke(BlixTheme.pickEmerald.opacity(isHovering ? 1.0 : 0.72), lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
        .blixCursor(.pointingHand)
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isHovering = hovering
            }
        }
    }
}
