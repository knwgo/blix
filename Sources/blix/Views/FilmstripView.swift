import SwiftUI
import BlixCore

struct FilmstripView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings

    private var displayedItems: [FilmFrame] {
        viewModel.workspaceMode == .darkroom ? viewModel.darkroomItems : viewModel.filteredItems
    }

    var body: some View {
        VStack(spacing: 0) {
            FilmSprocketStrip(holeWidth: 8, holeHeight: 4.5, spacing: 11)
                .padding(.horizontal, 10)
                .padding(.top, 4)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(displayedItems) { item in
                            filmFrame(item)
                                .id(item.url)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .animation(.easeInOut(duration: 0.2), value: displayedItems.map(\.url))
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
                    scrollTo(url: newURL, using: proxy, animated: true)
                }
                .onChange(of: displayedItems.map(\.url)) { _, _ in
                    scrollToSelected(using: proxy, animated: false)
                }
            }

            FilmSprocketStrip(holeWidth: 8, holeHeight: 4.5, spacing: 11)
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
        }
        .frame(height: 108)
        .background(BlixTheme.panelBg)
    }

    private func scrollToSelected(using proxy: ScrollViewProxy, animated: Bool) {
        scrollTo(url: viewModel.selectedItemURL, using: proxy, animated: animated)
    }

    private func scrollTo(url: URL?, using proxy: ScrollViewProxy, animated: Bool) {
        guard let url, displayedItems.contains(where: { $0.url == url }) else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.2)) {
                proxy.scrollTo(url, anchor: .center)
            }
        } else {
            proxy.scrollTo(url, anchor: .center)
        }
    }

    private func frameSize(for thumb: NSImage?, item: FilmFrame) -> CGSize {
        let thumbHeight: CGFloat = 60
        let minWidth: CGFloat = 36
        let maxWidth: CGFloat = 120

        let aspect: CGFloat = {
            if let img = thumb, img.size.width > 0, img.size.height > 0 {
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

    private func filmFrame(_ item: FilmFrame) -> some View {
        let isSelected = viewModel.selectedItemURL == item.url
        let thumb = viewModel.displayThumbnail(for: item.url)
        let size = frameSize(for: thumb, item: item)

        return VStack(spacing: 3) {
            ZStack(alignment: .topTrailing) {
                Rectangle()
                    .fill(Color.black)
                    .frame(width: size.width, height: size.height)
                    .overlay {
                        if let img = thumb {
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

                HStack(spacing: 2) {
                    if item.isPrinted {
                        Circle()
                            .fill(BlixTheme.pickEmerald)
                            .frame(width: 5, height: 5)
                    } else if item.hasEdits {
                        Circle()
                            .fill(BlixTheme.safelightAmber)
                            .frame(width: 5, height: 5)
                    }
                    if item.flag == .picked {
                        Image(systemName: "flag.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(BlixTheme.pickEmerald)
                    } else if item.flag == .rejected {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(BlixTheme.safelightCrimson)
                    }
                }
                .padding(3)
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(
                        isSelected ? BlixTheme.safelightAmber : Color.white.opacity(0.08),
                        lineWidth: isSelected ? 1.75 : 0.75
                    )
            )
            .shadow(color: isSelected ? BlixTheme.safelightAmber.opacity(0.22) : .clear, radius: 4)

            HStack(spacing: 4) {
                Text(item.frameCode)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(isSelected ? BlixTheme.safelightAmber : BlixTheme.warmStone)

                if item.rating > 0 {
                    Text("\(item.rating)★")
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(BlixTheme.safelightAmber)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if viewModel.workspaceMode == .darkroom {
                viewModel.openInDarkroom(item.url)
            } else {
                viewModel.selectItem(item.url)
            }
        }
    }
}
