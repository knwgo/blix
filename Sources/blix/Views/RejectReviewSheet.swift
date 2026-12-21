import SwiftUI
import BlixCore

struct RejectReviewSheet: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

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
        GridItem(.adaptive(minimum: 135, maximum: 170), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "trash.circle.fill")
                    .font(.title2)
                    .foregroundStyle(BlixTheme.safelightCrimson)

                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.t(.rejectReviewTitle))
                        .font(.title3.bold())
                        .foregroundStyle(BlixTheme.paperIvory)
                    Text("\(rejected.count) RAW · \(formattedSize)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(BlixTheme.safelightAmber)
                }
                Spacer()
            }

            // Reassurance banner
            HStack(spacing: 8) {
                Image(systemName: "shield.checkered")
                    .foregroundStyle(BlixTheme.pickEmerald)
                Text(settings.t(.rejectReviewNotice))
                    .font(.system(size: 11))
                    .foregroundStyle(BlixTheme.warmStone)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BlixTheme.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(BlixTheme.hairline, lineWidth: 1))

            // Grid of rejected frames
            if rejected.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 32))
                        .foregroundStyle(BlixTheme.pickEmerald)
                    Text(settings.t(.allRejectedRescued))
                        .font(.subheadline)
                        .foregroundStyle(BlixTheme.warmStone)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(rejected) { item in
                            rejectCard(item)
                        }
                    }
                    .padding(4)
                }
            }

            Divider().overlay(BlixTheme.hairline)

            // Footer buttons
            HStack {
                Button(settings.t(.cancel)) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(role: .destructive) {
                    showFinalConfirm = true
                } label: {
                    Label("\(settings.t(.moveToTrashAction)) (\(rejected.count))", systemImage: "trash")
                }
                .buttonStyle(.borderedProminent)
                .tint(BlixTheme.safelightCrimson)
                .disabled(rejected.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 640, height: 500)
        .background(BlixTheme.panelBg)
        .alert(settings.t(.confirmTrashTitle), isPresented: $showFinalConfirm) {
            Button(settings.t(.cancel), role: .cancel) {}
            Button("\(settings.t(.confirmTrashBtn)) (\(rejected.count))", role: .destructive) {
                viewModel.trashRejectedOriginals()
                dismiss()
            }
        } message: {
            Text("\(rejected.count) RAW (\(formattedSize))\n\(settings.t(.rejectReviewNotice))")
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
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .padding(3)
                    } else {
                        Image(systemName: "photo")
                            .foregroundStyle(BlixTheme.warmStone.opacity(0.4))
                    }
                }
                .frame(height: 112)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 5))

                Button {
                    viewModel.rescueFromRejected(item.url)
                } label: {
                    Text(settings.t(.rescuePhoto))
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(BlixTheme.pickEmerald.opacity(0.92), in: Capsule())
                        .foregroundStyle(BlixTheme.obsidianBg)
                }
                .buttonStyle(.plain)
                .padding(5)
            }

            Text(item.fileName)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(BlixTheme.warmStone)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(6)
        .background(BlixTheme.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(BlixTheme.safelightCrimson.opacity(0.35), lineWidth: 1))
    }
}
