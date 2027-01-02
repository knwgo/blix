import SwiftUI
import AppKit
import BlixCore

struct RollsSidebarView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var renamingRoll: FilmRoll?
    @State private var renameText: String = ""
    @State private var hoveredRollID: UUID?
    @State private var isAddButtonHovering: Bool = false
    @State private var isFooterHovering: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            // Top Plate Header (44pt aligned pixel-for-pixel with ContactSheet sub-toolbar hairline)
            HStack(alignment: .center, spacing: 8) {
                let headerTitle = settings.t(.activeRollsTitle)
                Group {
                    if headerTitle.containsCJK {
                        Text(headerTitle)
                            .font(BlixType.caption.weight(.semibold))
                            .tracking(0.6)
                    } else {
                        Text(headerTitle)
                            .blixEngraving(size: 10, tracking: 0.6, uppercase: true)
                    }
                }
                .foregroundStyle(BlixTheme.warmStone)
                .lineLimit(1)

                Spacer()

                Menu {
                    Button(settings.t(.openFolder)) { viewModel.openFolderDialog() }
                    Button(settings.t(.openRAW)) { viewModel.openRAWFilesDialog() }
                } label: {
                    BlixIconView(icon: .plus, size: 12, weight: .semibold)
                        .foregroundStyle(BlixTheme.paperIvory)
                        .frame(width: BlixTheme.controlHeightCompact, height: BlixTheme.controlHeightCompact)
                        .background(
                            isAddButtonHovering ? BlixTheme.elevatedBg : BlixTheme.recessBg,
                            in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                                .stroke(
                                    isAddButtonHovering ? BlixTheme.strongBorder : BlixTheme.subtleBorder,
                                    lineWidth: 0.75
                                )
                        )
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .blixCursor(.pointingHand)
                .onHover { hovering in
                    withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                        isAddButtonHovering = hovering
                    }
                }
                .help(settings.t(.addRoll))
            }
            .padding(.horizontal, 12)
            .frame(height: BlixTheme.subToolbarHeight)
            .blixTopPlate()

            BlixHairline()

            // Vertical Film Canister Sidebar List (§3.8)
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 4) {
                    ForEach(viewModel.rolls) { roll in
                        let summary = viewModel.rollSummary(for: roll.id)
                        RollSidebarRow(
                            roll: roll,
                            summary: summary,
                            subtitle: viewModel.rollSubtitle(for: roll),
                            progressTooltip: viewModel.rollProgressTooltip(for: roll, summary: summary),
                            isActive: viewModel.activeRollID == roll.id,
                            isHovered: hoveredRollID == roll.id,
                            settings: settings,
                            onSelect: {
                                if viewModel.activeRollID != roll.id {
                                    BlixFeedback.shared.leverWind()
                                }
                                withAnimation(BlixMotion.resolve(BlixMotion.lever, reduceMotion: reduceMotion)) {
                                    viewModel.selectRoll(roll.id)
                                }
                            }
                        )
                        .onHover { hovering in
                            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.12), reduceMotion: reduceMotion)) {
                                hoveredRollID = hovering ? roll.id : (hoveredRollID == roll.id ? nil : hoveredRollID)
                            }
                        }
                        .contextMenu {
                            if roll.isAvailable {
                                Button(settings.t(.rescanRoll)) {
                                    viewModel.rescanRoll(roll.id)
                                }
                                Button(settings.t(.showInFinder)) {
                                    NSWorkspace.shared.activateFileViewerSelecting([roll.folderURL])
                                }
                            }
                            Button(settings.t(.renameRoll)) {
                                renameText = roll.title
                                renamingRoll = roll
                            }
                            Divider()
                            Button(settings.t(.finishRoll), role: .destructive) {
                                viewModel.closeRoll(roll.id)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }

            BlixHairline()

            // Clean matte footer import button
            Button {
                viewModel.openFolderDialog()
            } label: {
                HStack(spacing: 6) {
                    BlixIconView(icon: .folderAdd, size: 13, weight: .medium)
                    Text(settings.t(.addRoll))
                        .font(BlixType.bodySmall.weight(.medium))
                        .lineLimit(1)
                }
                .foregroundStyle(isFooterHovering ? BlixTheme.paperIvory : BlixTheme.silverInk)
                .frame(maxWidth: .infinity)
                .frame(height: BlixTheme.controlHeightRegular)
                .background(
                    isFooterHovering ? BlixTheme.elevatedBg : BlixTheme.cardBg,
                    in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                        .stroke(
                            isFooterHovering ? BlixTheme.strongBorder : BlixTheme.subtleBorder,
                            lineWidth: 0.75
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
            }
            .buttonStyle(.plain)
            .blixCursor(.pointingHand)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .onHover { hovering in
                withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                    isFooterHovering = hovering
                }
            }
        }
        .frame(width: 232)
        .background(BlixTheme.panelBg)
        .alert(settings.t(.renameRoll), isPresented: Binding(
            get: { renamingRoll != nil },
            set: { if !$0 { renamingRoll = nil } }
        )) {
            TextField("", text: $renameText)
            Button(settings.t(.cancel), role: .cancel) {
                renamingRoll = nil
            }
            Button(settings.t(.ok)) {
                if let roll = renamingRoll {
                    viewModel.renameRoll(roll.id, to: renameText)
                }
                renamingRoll = nil
            }
        } message: {
            Text(settings.t(.renameRollPrompt))
        }
    }
}

// MARK: - Vertical 35mm Film Canister Row (Neutral Ivory Active State, Zero Vermilion)

private struct RollSidebarRow: View {
    let roll: FilmRoll
    let summary: RollMetadataSummary?
    let subtitle: String
    let progressTooltip: String
    let isActive: Bool
    let isHovered: Bool
    @ObservedObject var settings: AppSettings
    let onSelect: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isAvailable: Bool { roll.isAvailable }
    private var printedProgress: Double { summary?.printedProgress ?? 0 }
    private var editedPendingProgress: Double { summary?.editedPendingProgress ?? 0 }
    private var processedProgress: Double { summary?.processedProgress ?? 0 }

    var body: some View {
        Button(action: onSelect) {
            ZStack(alignment: .leading) {
                // Restrained elevatedBg + paperIvory + subtle border (NO vermilion bar)
                RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                    .fill(
                        isActive
                            ? BlixTheme.elevatedBg
                            : (isHovered ? BlixTheme.hoverFill : Color.clear)
                    )

                HStack(spacing: 10) {
                    FilmCanisterGlyph(
                        isActive: isActive,
                        isHovered: isHovered,
                        isOffline: !isAvailable,
                        printedProgress: printedProgress,
                        editedPendingProgress: editedPendingProgress,
                        processedProgress: processedProgress,
                        progressLabel: settings.t(.rollCanisterProgressLabel)
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            if !isAvailable {
                                BlixIconView(icon: .warningTriangle, size: 11, isActive: true)
                                    .foregroundStyle(BlixTheme.safelightCrimson)
                            }
                            Text(roll.title)
                                .font(BlixType.titleSmall.weight(isActive ? .semibold : .medium))
                                .foregroundStyle(
                                    isActive
                                        ? BlixTheme.paperIvory
                                        : (isHovered ? BlixTheme.paperIvory.opacity(0.92) : BlixTheme.silverInk)
                                )
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 4)
                        }

                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(BlixType.caption)
                                .monospacedDigit()
                                .foregroundStyle(
                                    !isAvailable
                                        ? BlixTheme.safelightCrimson
                                        : (isActive ? BlixTheme.silverInk : BlixTheme.warmStone)
                                )
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, 10)
                .padding(.vertical, 8)
            }
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                    .stroke(
                        isActive ? BlixTheme.strongBorder : Color.clear,
                        lineWidth: 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusPanel))
        }
        .buttonStyle(.plain)
        .blixCursor(.pointingHand)
        .help(progressTooltip)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .animation(BlixMotion.resolve(BlixMotion.lever, reduceMotion: reduceMotion), value: isActive)
    }
}

// MARK: - Enlarged Upright 26pt 35mm Film Canister Glyph with Pulled-Out Leader Tongue & Dual-Segment Darkroom Progress (§3.8)

private struct FilmCanisterGlyph: View {
    let isActive: Bool
    let isHovered: Bool
    let isOffline: Bool
    let printedProgress: Double
    let editedPendingProgress: Double
    let processedProgress: Double
    let progressLabel: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clampedPrinted: CGFloat {
        CGFloat(max(0.0, min(1.0, printedProgress)))
    }

    private var clampedPending: CGFloat {
        CGFloat(max(0.0, min(1.0 - Double(clampedPrinted), editedPendingProgress)))
    }

    private var clampedProcessed: CGFloat {
        CGFloat(max(0.0, min(1.0, processedProgress)))
    }

    private var topBandColor: Color {
        if isOffline { return BlixTheme.safelightCrimson }
        if isActive { return BlixTheme.rebateInk }
        return isHovered ? BlixTheme.silverInk.opacity(0.55) : BlixTheme.warmStone.opacity(0.38)
    }

    private var capColor: Color {
        isActive ? Color(white: 0.44) : (isHovered ? Color(white: 0.30) : Color(white: 0.22))
    }

    private var leaderWidth: CGFloat {
        if isActive { return 11 }
        return isHovered ? 4.5 : 2
    }

    var body: some View {
        HStack(spacing: 0) {
            // Upright 35mm canister body (24x32pt)
            VStack(spacing: 0) {
                // Top rewind spool nub
                UnevenRoundedRectangle(
                    topLeadingRadius: 1.5,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 1.5
                )
                .fill(isActive ? Color(white: 0.56) : Color(white: 0.30))
                .frame(width: 9, height: 2.5)

                // Top anodized cap rim
                RoundedRectangle(cornerRadius: 1)
                    .fill(capColor)
                    .frame(width: 24, height: 2.5)

                // Matte canister cylinder body (22x25pt)
                VStack(spacing: 0) {
                    // Upper brass / neutral shoulder band (zero vermilion)
                    Rectangle()
                        .fill(topBandColor)
                        .frame(height: 4)

                    // Label plate window with engraved ticks
                    ZStack {
                        Rectangle()
                            .fill(
                                isActive
                                    ? BlixTheme.paperIvory.opacity(0.90)
                                    : (isHovered ? Color.white.opacity(0.24) : Color.white.opacity(0.12))
                            )

                        VStack(spacing: 2.5) {
                            Rectangle()
                                .fill(isActive ? Color(white: 0.14).opacity(0.70) : Color.black.opacity(0.40))
                                .frame(width: 12, height: 1.2)
                            Rectangle()
                                .fill(isActive ? Color(white: 0.14).opacity(0.38) : Color.black.opacity(0.24))
                                .frame(width: 8, height: 1)
                        }
                    }
                    .frame(height: 12)

                    // Lower matte canister skirt + dual-segment Darkroom progress band (emerald: printed, amber: ready to print)
                    ZStack(alignment: .bottom) {
                        Rectangle()
                            .fill(Color(white: isActive ? 0.12 : 0.08))

                        GeometryReader { geo in
                            let totalW = geo.size.width
                            let printedW: CGFloat = clampedPrinted > 0.0001
                                ? min(totalW, max(2, totalW * clampedPrinted))
                                : 0
                            let remainingW = max(0, totalW - printedW)
                            let pendingW: CGFloat = clampedPending > 0.0001 && remainingW > 0
                                ? min(remainingW, max(2, totalW * clampedPending))
                                : 0

                            ZStack(alignment: .leading) {
                                Rectangle()
                                    .fill(Color.white.opacity(0.08))

                                if isOffline {
                                    Rectangle()
                                        .fill(BlixTheme.safelightCrimson.opacity(0.85))
                                        .frame(width: totalW)
                                } else if printedW > 0 || pendingW > 0 {
                                    HStack(spacing: 0) {
                                        if printedW > 0 {
                                            Rectangle()
                                                .fill(BlixTheme.pickEmerald.opacity(isActive ? 0.96 : 0.74))
                                                .frame(width: printedW)
                                        }
                                        if pendingW > 0 {
                                            Rectangle()
                                                .fill(BlixTheme.rebateInk.opacity(isActive ? 0.94 : 0.72))
                                                .frame(width: pendingW)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(height: 2.5)
                        .padding(.horizontal, 2)
                        .padding(.bottom, 2)
                    }
                    .frame(height: 9)
                }
                .frame(width: 22)
                .overlay(
                    Rectangle()
                        .stroke(
                            Color.white.opacity(isActive ? 0.24 : 0.10),
                            lineWidth: 0.65
                        )
                )

                // Bottom cap rim
                RoundedRectangle(cornerRadius: 1)
                    .fill(capColor)
                    .frame(width: 24, height: 2.5)
            }

            // Pulled-out 35mm film leader tongue extending neatly when active
            FilmLeaderTongueShape(isExpanded: isActive)
                .fill(
                    isActive
                        ? Color(white: 0.16)
                        : (isHovered ? Color.white.opacity(0.12) : Color.white.opacity(0.06))
                )
                .overlay {
                    if isActive {
                        FilmLeaderTongueShape(isExpanded: true)
                            .stroke(BlixTheme.strongBorder, lineWidth: 0.65)
                    }
                }
                .overlay(alignment: .center) {
                    if isActive {
                        // Two miniature sprocket cut-out notches on the pulled-out tongue
                        VStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 0.5)
                                .fill(BlixTheme.obsidianBg)
                                .frame(width: 3, height: 2)
                            RoundedRectangle(cornerRadius: 0.5)
                                .fill(BlixTheme.obsidianBg)
                                .frame(width: 3, height: 2)
                        }
                        .offset(x: -1)
                    }
                }
                .frame(width: leaderWidth, height: 19)
                .offset(x: -0.5, y: 1)
                .animation(BlixMotion.resolve(BlixMotion.lever, reduceMotion: reduceMotion), value: isActive)
        }
        .frame(width: 35, height: 34, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progressLabel)
        .accessibilityValue("\(Int((clampedProcessed * 100).rounded()))%")
    }
}

private struct FilmLeaderTongueShape: Shape {
    let isExpanded: Bool

    func path(in rect: CGRect) -> Path {
        var p = Path()
        if !isExpanded {
            p.addRoundedRect(
                in: rect,
                cornerRadii: RectangleCornerRadii(
                    topLeading: 0,
                    bottomLeading: 0,
                    bottomTrailing: 1.5,
                    topTrailing: 1.5
                )
            )
            return p
        }
        // Classic tapered 35mm leader cut: upper edge runs full width, lower edge trims diagonally into tongue
        let w = rect.width
        let h = rect.height
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: w - 1.5, y: 0))
        p.addQuadCurve(to: CGPoint(x: w, y: 1.5), control: CGPoint(x: w, y: 0))
        p.addLine(to: CGPoint(x: w, y: h * 0.52))
        p.addQuadCurve(to: CGPoint(x: w - 3.5, y: h * 0.72), control: CGPoint(x: w, y: h * 0.68))
        p.addLine(to: CGPoint(x: w * 0.42, y: h * 0.80))
        p.addQuadCurve(to: CGPoint(x: w * 0.28, y: h), control: CGPoint(x: w * 0.34, y: h))
        p.addLine(to: CGPoint(x: 0, y: h))
        p.closeSubpath()
        return p
    }
}
