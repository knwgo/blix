import SwiftUI
import BlixCore

private struct FilmstripCellFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isEmpty {
            value = next
        }
    }
}

struct FilmstripView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings
    var workspaceMode: WorkspaceMode? = nil
    var enableTweezersPickup: Bool = false
    var coordinateSpaceName: String = "blix-light-table-stage"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var deferredScrollTask: Task<Void, Never>?

    init(
        viewModel: EditorViewModel,
        settings: AppSettings,
        workspaceMode: WorkspaceMode? = nil,
        enableTweezersPickup: Bool = false,
        coordinateSpaceName: String = "blix-light-table-stage"
    ) {
        self.viewModel = viewModel
        self.settings = settings
        self.workspaceMode = workspaceMode
        self.enableTweezersPickup = enableTweezersPickup
        self.coordinateSpaceName = coordinateSpaceName
    }

    private var effectiveWorkspaceMode: WorkspaceMode {
        workspaceMode ?? viewModel.workspaceMode
    }

    private var displayedItems: [FilmFrame] {
        effectiveWorkspaceMode == .darkroom ? viewModel.darkroomItems : viewModel.filteredItems
    }

    var body: some View {
        ZStack {
            // Backing revealed through genuinely punched transparent sprocket cutouts
            BlixTheme.obsidianBg

            VStack(spacing: 0) {
                FilmstripPunchedSprocketBar(holeWidth: 6.5, holeHeight: 3.0, spacing: 10)

                Rectangle()
                    .fill(Color.white.opacity(0.05))
                    .frame(height: 0.5)

                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 7) {
                            ForEach(displayedItems) { item in
                                FilmstripFrameCell(
                                    item: item,
                                    isSelected: viewModel.selectedItemURL == item.url,
                                    thumbnail: viewModel.displayThumbnail(for: item.url),
                                    coordinateSpaceName: coordinateSpaceName
                                ) { sourceFrame, thumb in
                                    handleCellTap(item: item, sourceFrame: sourceFrame, thumbnail: thumb)
                                }
                                .id(item.url)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 1.5)
                        .animation(
                            BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion),
                            value: displayedItems.map(\.url)
                        )
                    }
                    .onAppear {
                        scrollToSelected(using: proxy, animated: false)
                    }
                    .task(id: viewModel.activeRollID) {
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        scrollToSelected(using: proxy, animated: false)
                        try? await Task.sleep(nanoseconds: 30_000_000)
                        guard !Task.isCancelled else { return }
                        scrollToSelected(using: proxy, animated: false)
                    }
                    .onChange(of: viewModel.selectedItemURL) { _, newURL in
                        deferredScrollTask?.cancel()
                        deferredScrollTask = nil
                        if case .tweezers = viewModel.lastFrameSwitch?.kind, !reduceMotion {
                            // Defer centering scroll until after tweezers landing (420ms)
                            let deferNs = UInt64((BlixMotion.tweezersDuration + 0.02) * 1_000_000_000)
                            deferredScrollTask = Task { @MainActor in
                                try? await Task.sleep(nanoseconds: deferNs)
                                guard !Task.isCancelled else { return }
                                scrollTo(url: newURL, using: proxy, animated: true)
                                deferredScrollTask = nil
                            }
                        } else {
                            scrollTo(url: newURL, using: proxy, animated: !reduceMotion)
                        }
                    }
                    .onChange(of: displayedItems.map(\.url)) { _, _ in
                        deferredScrollTask?.cancel()
                        deferredScrollTask = nil
                        scrollToSelected(using: proxy, animated: false)
                    }
                    .onDisappear {
                        deferredScrollTask?.cancel()
                        deferredScrollTask = nil
                    }
                }
                .background(BlixTheme.recessBg)

                Rectangle()
                    .fill(Color.white.opacity(0.05))
                    .frame(height: 0.5)

                FilmstripPunchedSprocketBar(holeWidth: 6.5, holeHeight: 3.0, spacing: 10)
            }
        }
        .frame(height: 78)
    }

    private func handleCellTap(item: FilmFrame, sourceFrame: CGRect, thumbnail: NSImage?) {
        if enableTweezersPickup && effectiveWorkspaceMode == .contactSheet {
            // Clicking the already-selected thumbnail does NOTHING (spec §3.2 ③ Tier 3)
            guard item.url != viewModel.selectedItemURL else { return }
            viewModel.selectPhotoWithTweezers(item.url, sourceFrame: sourceFrame, thumbnail: thumbnail)
            return
        }

        if viewModel.selectedItemURL != item.url {
            BlixFeedback.shared.play(.filmAdvance)
        }
        if effectiveWorkspaceMode == .darkroom {
            viewModel.openInDarkroom(item.url)
        } else {
            viewModel.selectItem(item.url)
        }
    }

    private func scrollToSelected(using proxy: ScrollViewProxy, animated: Bool) {
        scrollTo(url: viewModel.selectedItemURL, using: proxy, animated: animated)
    }

    private func scrollTo(url: URL?, using proxy: ScrollViewProxy, animated: Bool) {
        guard let url, displayedItems.contains(where: { $0.url == url }) else { return }
        if animated {
            let anim = viewModel.isInRapidBrowse
                ? BlixMotion.resolve(.easeOut(duration: 0.12), reduceMotion: reduceMotion)
                : BlixMotion.resolve(BlixMotion.transport, reduceMotion: reduceMotion)
            withAnimation(anim) {
                proxy.scrollTo(url, anchor: .center)
            }
        } else {
            proxy.scrollTo(url, anchor: .center)
        }
    }
}

private struct FilmstripFrameCell: View {
    let item: FilmFrame
    let isSelected: Bool
    let thumbnail: NSImage?
    let coordinateSpaceName: String
    let onTap: (CGRect, NSImage?) -> Void

    @State private var isHovered = false
    @State private var measuredFrame: CGRect = .zero

    private var frameSize: CGSize {
        let thumbHeight: CGFloat = 46
        let minWidth: CGFloat = 28
        let maxWidth: CGFloat = 92

        let aspect: CGFloat = {
            if let img = thumbnail, img.size.width > 0, img.size.height > 0 {
                return img.size.width / img.size.height
            }
            if let meta = item.metadata, meta.width > 0, meta.height > 0 {
                return CGFloat(meta.width) / CGFloat(meta.height)
            }
            return 1.5
        }()

        let rawWidth = thumbHeight * aspect
        return CGSize(width: min(maxWidth, max(minWidth, rawWidth)), height: thumbHeight)
    }

    var body: some View {
        let size = frameSize

        VStack(spacing: 2.5) {
            ZStack(alignment: .topTrailing) {
                Rectangle()
                    .fill(BlixTheme.obsidianBg)
                    .frame(width: size.width, height: size.height)
                    .overlay {
                        if let img = thumbnail {
                            Image(nsImage: img)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: size.width, height: size.height)
                                .opacity(item.flag == .rejected ? 0.35 : 1.0)
                        } else {
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }

                if item.isPrinted || item.hasEdits || item.flag != .unflagged {
                    HStack(spacing: 3) {
                        if item.isPrinted {
                            Circle()
                                .fill(BlixTheme.pickEmerald)
                                .frame(width: 4.5, height: 4.5)
                        } else if item.hasEdits {
                            Circle()
                                .fill(BlixTheme.rebateInk)
                                .frame(width: 4.5, height: 4.5)
                        }
                        if item.flag == .picked {
                            BlixIconView(icon: .pickFilled, size: 11, isActive: true)
                                .foregroundStyle(BlixTheme.pickEmerald)
                        } else if item.flag == .rejected {
                            BlixIconView(icon: .rejectFilled, size: 11, isActive: true)
                                .foregroundStyle(BlixTheme.safelightCrimson)
                        }
                    }
                    .padding(.horizontal, 3.5)
                    .padding(.vertical, 1.5)
                    .background(BlixTheme.obsidianBg.opacity(0.76), in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                    .padding(2.5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                    .stroke(
                        isSelected
                            ? BlixTheme.paperIvory
                            : (isHovered ? BlixTheme.strongBorder : Color.white.opacity(0.10)),
                        lineWidth: isSelected ? 1.5 : 0.75
                    )
            )
            .background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: FilmstripCellFramePreferenceKey.self,
                        value: geo.frame(in: .named(coordinateSpaceName))
                    )
                }
            )
            .onPreferenceChange(FilmstripCellFramePreferenceKey.self) { rect in
                if !rect.isEmpty {
                    measuredFrame = rect
                }
            }

            HStack(alignment: .center, spacing: 4) {
                Text(item.frameCode)
                    .blixRebate(
                        size: 9,
                        tracking: 0.4,
                        color: isSelected ? BlixTheme.rebateInk : BlixTheme.warmStone
                    )

                if item.rating > 0 {
                    HStack(alignment: .center, spacing: 1.5) {
                        Text("\(item.rating)")
                            .blixEngraving(size: 10, tracking: 0.2)
                        BlixIconView(icon: .starFilled, size: 10, isActive: true)
                    }
                    .foregroundStyle(BlixTheme.rebateInk)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .contentShape(Rectangle())
        .blixCursor(.pointingHand)
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture {
            onTap(measuredFrame, thumbnail)
        }
    }
}

/// Transparent punched 35mm sprocket perforation row for the bottom filmstrip.
/// Punches real holes through the film-base bar via `.compositingGroup()` + `.blendMode(.destinationOut)`
/// so `obsidianBg` shows cleanly through, accented with a 1pt top inner shadow inside each hole.
private struct FilmstripPunchedSprocketBar: View {
    var holeWidth: CGFloat = 6.5
    var holeHeight: CGFloat = 3.0
    var spacing: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let step = holeWidth + spacing
            let count = max(1, Int((geo.size.width - 20) / step) + 1)

            ZStack {
                // Dark acetate film-base bar with transparent punched cutouts
                ZStack {
                    BlixTheme.recessBg
                    HStack(spacing: spacing) {
                        ForEach(0..<count, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 1)
                                .fill(Color.black)
                                .frame(width: holeWidth, height: holeHeight)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                    .clipped()
                    .blendMode(.destinationOut)
                }
                .compositingGroup()

                // 1pt top inner shadow + hairline rim conveying physical film-base thickness
                HStack(spacing: spacing) {
                    ForEach(0..<count, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color.clear)
                            .frame(width: holeWidth, height: holeHeight)
                            .overlay(alignment: .top) {
                                Rectangle()
                                    .fill(Color.black.opacity(0.60))
                                    .frame(height: 1)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 1))
                            .overlay(
                                RoundedRectangle(cornerRadius: 1)
                                    .stroke(Color.white.opacity(0.06), lineWidth: 0.5)
                            )
                    }
                }
                .padding(.horizontal, 10)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                .clipped()
            }
        }
        .frame(height: holeHeight + 3.5)
    }
}
