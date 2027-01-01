import SwiftUI
import AppKit
import UniformTypeIdentifiers
import BlixCore

struct ExportSheetView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var presetSelection: ExportResolutionOption = .webHD
    @State private var customLongEdge: Int = 1600
    @State private var colorSpace: OutputColorSpace = .sRGB
    @State private var quality: Double = 0.92
    @State private var preserveEXIF: Bool = true
    @State private var stripGPS: Bool = true
    @State private var oneOfOnePrint: Bool = false
    @State private var numberedPrint: Bool = false
    @State private var exportFolderPath: String = ""
    @State private var conflictPolicy: ExportConflictPolicy = .appendSuffix
    @State private var limitFileSize: Bool = false
    @State private var maxFileSizeMB: Double = 10.0
    @State private var enableCompanionExport: Bool = false
    @State private var companionResolution: ExportResolutionOption = .webHD
    @State private var companionLimitFileSize: Bool = true
    @State private var companionMaxFileSizeMB: Double = 5.0
    @State private var exportStatus: String?

    // Print Bench UI state (§3.6)
    @State private var isAdvancedExpanded: Bool = false
    @State private var isHoveringAdvanced: Bool = false
    @State private var previewImage: NSImage?
    @State private var isLoadingPreview: Bool = false

    // Unified Print Bench -> Darkroom Developing Tray transition state
    private enum PrintBenchPhase: Equatable {
        case bench
        case morphingToTray
        case tray
    }

    private final class ExportCancellationBox {
        var isAborted: Bool = false
    }

    private struct ReadyTrayPayload {
        let writtenURL: URL
        let recipe: BlindDevelopRecipe
        let media: PreparedTrayMedia?
        let fallbackImage: NSImage?
        let stagingDir: URL?
        let finalDestURL: URL
        let conflictPolicy: ExportConflictPolicy
        let rawURL: URL
    }

    @State private var phase: PrintBenchPhase = .bench
    @State private var isSubmitting: Bool = false
    @State private var lockedEditionStamp: String?
    @State private var benchMeasuredSize: CGSize = CGSize(width: 580, height: 472)
    @State private var benchContentOpacity: Double = 1.0
    @State private var benchContentScale: CGFloat = 1.0
    @State private var morphStartSize: CGSize = CGSize(width: 580, height: 472)
    @State private var morphTargetSize: CGSize = CGSize(width: 760, height: 634)
    @State private var morphStartDate: Date = Date()
    @State private var morphDuration: Double = 0.26
    @State private var trayContentOpacity: Double = 0.0
    @State private var trayContentScale: CGFloat = 0.992
    @State private var isTrayPreparing: Bool = false
    @State private var trayPrepStartDate: Date?
    @State private var trayReadyToImmerse: Bool = false
    @State private var pendingReadyPayload: ReadyTrayPayload?
    @State private var transitionTask: Task<Void, Never>?
    @State private var activeExportBox: ExportCancellationBox?

    // Developing Bath Reveal state
    @State private var revealedURL: URL?
    @State private var revealedMedia: PreparedTrayMedia?
    @State private var revealedImage: NSImage?
    @State private var revealedRecipe: BlindDevelopRecipe?
    @State private var revealedProcess: FilmProcess = .colorNegative
    @State private var trayStartDate: Date?
    @State private var isTrayDeveloping: Bool = false
    @State private var trayRevealCompleted: Bool = false
    @State private var stampSettled: Bool = false
    @State private var trayTimelineTask: Task<Void, Never>?
    @State private var pendingStagingDir: URL?
    @State private var pendingStagedMasterURL: URL?
    @State private var pendingFinalDestURL: URL?
    @State private var pendingConflictPolicy: ExportConflictPolicy = .appendSuffix
    @State private var pendingRawURL: URL?
    @State private var isHoveringAbort: Bool = false

    private func trayDuration(for process: FilmProcess) -> Double {
        switch process {
        case .bwNegative: return 38.0
        case .colorNegative: return 42.0
        case .cinemaNegative: return 45.0
        case .slide: return 44.0
        case .instant: return 38.0
        }
    }

    private var currentResolutionPreset: ResolutionPreset {
        presetSelection.toResolutionPreset(customLongEdge: customLongEdge)
    }

    private var previewDimensions: (width: Int, height: Int) {
        guard let meta = viewModel.metadata else { return (0, 0) }
        return RenderEngine.computeOutputDimensions(
            sourceWidth: meta.width,
            sourceHeight: meta.height,
            geometry: viewModel.params.geometry,
            targetMaxLongEdge: currentResolutionPreset.maxLongEdge
        )
    }

    private var previewStockName: String {
        if let stock = CuratedFilmCatalog.stock(for: viewModel.params.filmLUT.selectedPresetID) {
            return stock.name.uppercased()
        }
        if let lut = viewModel.activeLUT {
            return lut.title.uppercased()
        }
        return settings.t(.naturalRAW).uppercased()
    }

    private var compactOutputSummary: String {
        let folderPart: String
        if exportFolderPath.isEmpty {
            folderPart = settings.t(.printAskEveryTimeShort)
        } else {
            folderPart = URL(fileURLWithPath: exportFolderPath).lastPathComponent
        }

        let resPart: String
        switch presetSelection {
        case .original: resPart = settings.t(.printResOriginalShort)
        case .res4K: resPart = "4K"
        case .webHD: resPart = "2048px"
        case .compact: resPart = "1200px"
        case .custom: resPart = "\(max(128, customLongEdge))px"
        }

        return "\(folderPart) · \(resPart) · JPEG"
    }

    private var displayedEditionStamp: String {
        lockedEditionStamp ?? viewModel.nextPrintEditionPreviewStamp
    }

    private var targetTrayAspect: CGFloat {
        if let media = revealedMedia, media.pixelSize.height > 0 {
            return media.pixelSize.width / media.pixelSize.height
        }
        if let img = revealedImage, img.size.height > 0 {
            return img.size.width / img.size.height
        }
        let dims = previewDimensions
        if dims.height > 0 {
            return CGFloat(dims.width) / CGFloat(dims.height)
        }
        return 1.5
    }

    private var revealWindowWidth: CGFloat {
        let aspect = targetTrayAspect
        if aspect < 0.88 { return 560 }
        if aspect <= 1.12 { return 620 }
        return 760
    }

    private var revealTrayHeight: CGFloat {
        let aspect = targetTrayAspect
        if aspect < 0.88 { return 580 }
        if aspect <= 1.12 { return 540 }
        return 490
    }

    // Exact height of revealCardView while preparing/developing:
    // 24 (top pad) + 44 (header) + 16 (gap) + revealTrayHeight + 12 (gap) + 24 (abort bar) + 24 (bottom pad)
    private var revealDevelopingWindowHeight: CGFloat {
        revealTrayHeight + 144
    }

    private var revealCompletedWindowHeight: CGFloat {
        revealTrayHeight + 230
    }

    private func morphProgress(at date: Date) -> Double {
        let raw = max(0.0, min(1.0, date.timeIntervalSince(morphStartDate) / max(0.01, morphDuration)))
        return raw < 0.5
            ? 4.0 * raw * raw * raw
            : 1.0 - pow(-2.0 * raw + 2.0, 3.0) / 2.0
    }

    private func interpolatedMorphSize(progress: Double) -> CGSize {
        let w = (morphStartSize.width + (morphTargetSize.width - morphStartSize.width) * progress).rounded()
        let h = (morphStartSize.height + (morphTargetSize.height - morphStartSize.height) * progress).rounded()
        return CGSize(width: max(320, w), height: max(240, h))
    }

    private func processAmbientGlowColor(for process: FilmProcess) -> Color {
        switch process {
        case .bwNegative:
            return BlixTheme.safelightCrimson
        case .colorNegative:
            return Color(red: 0.84, green: 0.44, blue: 0.14)
        case .cinemaNegative:
            return Color(red: 0.42, green: 0.68, blue: 0.74)
        case .slide:
            return BlixTheme.safelightAmber
        case .instant:
            return Color(white: 0.48)
        }
    }

    var body: some View {
        Group {
            switch phase {
            case .bench:
                printBenchFormView
                    .opacity(benchContentOpacity)
                    .scaleEffect(benchContentScale)
                    .frame(width: 580)
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear {
                                    if geo.size.width > 100, geo.size.height > 100 {
                                        benchMeasuredSize = geo.size
                                    }
                                }
                                .onChange(of: geo.size) { _, newSize in
                                    if phase == .bench, newSize.width > 100, newSize.height > 100 {
                                        benchMeasuredSize = newSize
                                    }
                                }
                        }
                    )

            case .morphingToTray:
                TimelineView(.animation(paused: false)) { context in
                    let p = morphProgress(at: context.date)
                    let sz = interpolatedMorphSize(progress: p)
                    morphingDarkroomBridgeView(progress: p)
                        .frame(width: sz.width, height: sz.height)
                }

            case .tray:
                revealCardView
                    .padding(24)
                    .opacity(trayContentOpacity)
                    .scaleEffect(trayContentScale)
                    .frame(width: revealWindowWidth)
            }
        }
        .background(BlixTheme.panelBg)
        .preferredColorScheme(.dark)
        .onAppear {
            presetSelection = settings.defaultResolutionPreset
            customLongEdge = settings.defaultCustomLongEdge
            colorSpace = settings.defaultExportColorSpace
            quality = settings.defaultJPEGQuality
            preserveEXIF = settings.defaultPreserveEXIF
            stripGPS = settings.defaultStripGPS
            oneOfOnePrint = settings.defaultOneOfOnePrint
            numberedPrint = settings.defaultOneOfOnePrint
            exportFolderPath = settings.defaultExportFolderPath
            conflictPolicy = settings.defaultConflictPolicy
            limitFileSize = settings.defaultLimitFileSize
            maxFileSizeMB = settings.defaultMaxFileSizeMB
            enableCompanionExport = settings.defaultEnableCompanionExport
            companionResolution = settings.defaultCompanionResolution
            companionLimitFileSize = settings.defaultCompanionLimitFileSize
            companionMaxFileSizeMB = settings.defaultCompanionMaxFileSizeMB
            DevelopingTrayMetalView.prewarmPipeline()
        }
        .task {
            await loadPrintBenchPreview()
        }
        .onDisappear {
            transitionTask?.cancel()
            transitionTask = nil
            trayTimelineTask?.cancel()
            trayTimelineTask = nil
            if !trayRevealCompleted {
                activeExportBox?.isAborted = true
                cleanupPendingStaging(rollbackEdition: true)
            }
        }
        .interactiveDismissDisabled(phase == .morphingToTray || isTrayPreparing || isTrayDeveloping || isSubmitting)
    }

    private func loadPrintBenchPreview() async {
        guard phase == .bench else { return }
        if previewImage == nil, let url = viewModel.selectedItemURL {
            previewImage = viewModel.displayThumbnail(for: url)
        }
        isLoadingPreview = true
        let rendered = await viewModel.renderCurrentDarkroomPreviewImage(maxLongEdge: 640)
        isLoadingPreview = false
        if let rendered {
            previewImage = rendered
        }
    }

    // MARK: - Smooth Darkroom Bridge View (During Centered Sheet Size Morph)

    private func morphingDarkroomBridgeView(progress: Double) -> some View {
        let glowColor = processAmbientGlowColor(for: revealedProcess)
        return ZStack {
            BlixTheme.panelBg
            RadialGradient(
                colors: [
                    glowColor.opacity(0.11 * progress),
                    Color.clear
                ],
                center: .center,
                startRadius: 20,
                endRadius: 340
            )
        }
    }

    // MARK: - Print Bench Form (§3.6 + P0-4 Above-the-Fold Ritual Toggles)

    private var printBenchFormView: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top Plate Header
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.t(.printBenchTitle))
                        .font(BlixType.title)
                        .foregroundStyle(BlixTheme.paperIvory)

                    if let meta = viewModel.metadata {
                        Text(meta.fileURL.lastPathComponent)
                            .blixEngraving(size: 10, tracking: 0.35)
                            .foregroundStyle(BlixTheme.warmStone)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 10)

                // Read-only next edition number preview (locked once Print is pressed so it never jumps mid-export)
                Text(displayedEditionStamp)
                    .blixEngraving(size: 12, tracking: 0.8)
                    .foregroundStyle(numberedPrint ? BlixTheme.paperIvory : BlixTheme.mutedStone)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                            .stroke(numberedPrint ? BlixTheme.strongBorder : BlixTheme.hairline, lineWidth: 0.75)
                    )
                    .animation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion), value: numberedPrint)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .blixTopPlate()

            BlixHairline()

            // Main Two-Column Upper Print Bench Area (100% visible above the fold without scrolling)
            HStack(alignment: .top, spacing: 16) {
                printPaperPreviewColumn
                    .frame(width: 280)

                ritualTogglesColumn
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)

            BlixHairline()
                .padding(.horizontal, 20)

            // Collapsible Advanced Technical Settings Disclosure
            advancedDisclosureSection
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .disabled(isSubmitting)

            if let status = exportStatus, !isSubmitting {
                Text(status)
                    .font(BlixType.bodySmall)
                    .foregroundStyle(BlixTheme.silverInk)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }

            BlixHairline()

            // Bottom Top-Plate Action Bar (Sole Vermilion ShutterButton; switches smoothly in-place while exporting)
            HStack(alignment: .center, spacing: 8) {
                if viewModel.metadata != nil {
                    Text("\(previewDimensions.width) × \(previewDimensions.height) px")
                        .blixEngraving(size: 10, tracking: 0.4)
                        .foregroundStyle(BlixTheme.warmStone)
                        .fixedSize()
                }

                Spacer()

                if isSubmitting {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(BlixTheme.paperIvory)
                        let progressText = settings.t(.exportingProgress)
                        Group {
                            if progressText.containsCJK {
                                Text(progressText)
                                    .font(BlixType.bodySmall.weight(.medium))
                            } else {
                                Text(progressText)
                                    .blixEngraving(size: 10, tracking: 0.4)
                            }
                        }
                        .foregroundStyle(BlixTheme.silverInk)
                    }
                    .frame(height: 30)
                    .transition(.opacity)
                } else {
                    BlixPillButton(
                        settings.t(.cancel),
                        style: .ghost,
                        isDisabled: isSubmitting
                    ) {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)

                    ShutterButton(
                        title: settings.t(.printAction),
                        icon: .printFiber,
                        sound: .none,
                        isDisabled: viewModel.isExporting || isSubmitting || viewModel.metadata == nil
                    ) {
                        triggerPrint()
                    }
                }
            }
            .animation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion), value: isSubmitting)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .blixTopPlate()
        }
    }

    // MARK: - Left Column (~52%): Visual-Only Archival Print Paper Mat Preview

    private var printPaperPreviewColumn: some View {
        let warmPaperMat = Color(red: 0.918, green: 0.906, blue: 0.878) // #EAE7E0 preview mat ONLY

        return VStack(spacing: 10) {
            ZStack {
                Color(white: 0.10)

                    if let img = previewImage {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                    } else if isLoadingPreview {
                        ProgressView()
                            .controlSize(.small)
                            .tint(BlixTheme.paperIvory)
                    } else {
                        BlixIconView(icon: .photoPlaceholder, size: 18)
                            .foregroundStyle(BlixTheme.mutedStone)
                    }

                    // HANDBOOK §4 Product Restraint: NEVER simulate fake light leaks/dust on preview.
                    // Show only a calm minimal badge when Analog Lab Print is enabled.
                    if oneOfOnePrint {
                        VStack {
                            Spacer()
                            HStack(spacing: 5) {
                                BlixIconView(icon: .analogTray, size: 12, isActive: true)
                                Text(settings.t(.printDevelopsInTrayHint))
                                    .font(BlixType.caption.weight(.medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(BlixTheme.paperIvory)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(BlixTheme.obsidianBg.opacity(0.84), in: Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(BlixTheme.strongBorder, lineWidth: 0.75)
                            )
                            .padding(.bottom, 8)
                        }
                        .transition(.opacity)
                    }
                }
                .frame(height: 176)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(
                    Rectangle()
                        .stroke(Color.black.opacity(0.14), lineWidth: 0.5)
                )

                // Gallery paper margin caption: stock name on left, read-only edition stamp on right when numbered
                HStack(alignment: .center, spacing: 8) {
                    Group {
                        if previewStockName.containsCJK {
                            Text(previewStockName)
                                .font(BlixType.caption.weight(.semibold))
                                .tracking(0.4)
                        } else {
                            Text(previewStockName)
                                .blixEngraving(size: 10, tracking: 0.6)
                        }
                    }
                    .foregroundStyle(Color(white: 0.22))
                    .lineLimit(1)
                    .truncationMode(.tail)

                    Spacer(minLength: 4)

                    Text(displayedEditionStamp)
                        .blixEngraving(size: 10, tracking: 0.6)
                        .foregroundStyle(Color(white: 0.28))
                        .fixedSize()
                        .opacity(numberedPrint ? 1.0 : 0.0)
                        .animation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion), value: numberedPrint)
                }
                .frame(minHeight: 16)
        }
        .padding(.top, 12)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .background(warmPaperMat, in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                .stroke(Color.black.opacity(0.28), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.36), radius: 8, y: 3)
        .accessibilityLabel(settings.t(.printPreviewLabel))
    }

    // MARK: - Right Column (~48%): Ritual Toggles & Compact Summary

    private var ritualTogglesColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 1. Analog Lab Print (Default OFF, strictly above the fold)
            PrintBenchRitualCard(
                title: settings.t(.oneOfOneToggle),
                subtitle: settings.t(.oneOfOneSubtitle),
                icon: .analogTray,
                isOn: $oneOfOnePrint
            )

            // 2. Numbered Print (Strictly above the fold)
            PrintBenchRitualCard(
                title: settings.t(.numberedPrintToggle),
                subtitle: settings.t(.numberedPrintSubtitle),
                icon: .editionStamp,
                isOn: $numberedPrint
            )

            Spacer(minLength: 4)

            // 3. Compact Read-Only Output Summary + [Change...]
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(compactOutputSummary)
                        .font(BlixType.bodySmall.weight(.medium))
                        .foregroundStyle(BlixTheme.paperIvory)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("\(colorSpace.rawValue) · \(Int((quality * 100).rounded()))%")
                        .blixEngraving(size: 10, tracking: 0.35)
                        .foregroundStyle(BlixTheme.warmStone)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                BlixPillButton(
                    settings.t(.printChangeBtn),
                    style: .subtle,
                    compact: true
                ) {
                    withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                        isAdvancedExpanded = true
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
            )
        }
        .disabled(isSubmitting)
    }

    // MARK: - Collapsible Advanced Technical Settings

    private var advancedDisclosureSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                    isAdvancedExpanded.toggle()
                }
                BlixFeedback.shared.dialDetent()
            } label: {
                HStack(spacing: 6) {
                    BlixIconView(icon: .chevronRight, size: 10, weight: .semibold)
                        .foregroundStyle(
                            isAdvancedExpanded || isHoveringAdvanced
                                ? BlixTheme.paperIvory
                                : BlixTheme.silverInk
                        )
                        .rotationEffect(.degrees(isAdvancedExpanded ? 90 : 0))
                        .animation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion), value: isAdvancedExpanded)

                    Text(settings.t(.printAdvancedSection))
                        .font(BlixType.body.weight(.semibold))
                        .foregroundStyle(
                            isAdvancedExpanded || isHoveringAdvanced
                                ? BlixTheme.paperIvory
                                : BlixTheme.paperIvory.opacity(0.92)
                        )

                    Spacer()
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .blixCursor(.pointingHand)
            .onHover { hovering in
                isHoveringAdvanced = hovering
            }

            if isAdvancedExpanded {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 12) {
                    // 1. Destination & Naming
                    ExportTicketPlate(title: settings.t(.settingsDestSection)) {
                        ExportTicketRow(title: settings.t(.exportFolderLabel)) {
                            HStack(spacing: 6) {
                                HStack(spacing: 5) {
                                    BlixIconView(
                                        icon: exportFolderPath.isEmpty ? .folder : .folderFilled,
                                        size: 12
                                    )
                                    .foregroundStyle(
                                        exportFolderPath.isEmpty
                                            ? BlixTheme.warmStone
                                            : BlixTheme.paperIvory
                                    )
                                    Text(
                                        exportFolderPath.isEmpty
                                            ? settings.t(.askEveryTime)
                                            : URL(fileURLWithPath: exportFolderPath).lastPathComponent
                                    )
                                    .font(BlixType.bodySmall.weight(.medium))
                                    .foregroundStyle(
                                        exportFolderPath.isEmpty
                                            ? BlixTheme.warmStone
                                            : BlixTheme.paperIvory.opacity(0.92)
                                    )
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: 140, alignment: .leading)

                                    if !exportFolderPath.isEmpty {
                                        Button {
                                            exportFolderPath = ""
                                        } label: {
                                            BlixIconView(icon: .clearInput, size: 12)
                                                .foregroundStyle(BlixTheme.warmStone.opacity(0.8))
                                        }
                                        .buttonStyle(.plain)
                                        .blixCursor(.pointingHand)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4.5)
                                .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                                .overlay(
                                    RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                                        .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
                                )

                                BlixPillButton(
                                    settings.t(.chooseFolderBtn),
                                    style: .subtle,
                                    compact: true
                                ) {
                                    let panel = NSOpenPanel()
                                    panel.canChooseDirectories = true
                                    panel.canChooseFiles = false
                                    panel.canCreateDirectories = true
                                    if panel.runModal() == .OK, let url = panel.url {
                                        exportFolderPath = url.path
                                    }
                                }
                            }
                        }

                        ExportTicketDivider()

                        ExportTicketRow(title: settings.t(.conflictPolicyLabel)) {
                            BlixSegmentedControl(
                                selection: $conflictPolicy,
                                options: [
                                    BlixSegmentOption(value: ExportConflictPolicy.appendSuffix, title: settings.t(.conflictAppendSuffix)),
                                    BlixSegmentOption(value: ExportConflictPolicy.overwrite, title: settings.t(.conflictOverwrite))
                                ],
                                accentColor: BlixTheme.paperIvory,
                                compact: true
                            )
                            .frame(width: 224)
                        }
                    }

                    // 2. Format & Resolution
                    ExportTicketPlate(title: settings.t(.settingsFormatSection)) {
                        ExportTicketRow(title: settings.t(.resolution)) {
                            Menu {
                                ForEach(ExportResolutionOption.allCases) { opt in
                                    Button {
                                        presetSelection = opt
                                    } label: {
                                        if presetSelection == opt {
                                            Label(settings.t(opt.l10nKey), systemImage: "checkmark")
                                        } else {
                                            Text(settings.t(opt.l10nKey))
                                        }
                                    }
                                }
                            } label: {
                                BlixMenuLabel(
                                    title: settings.t(presetSelection.l10nKey),
                                    isActive: presetSelection != .webHD
                                )
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }

                        if presetSelection == .custom {
                            ExportTicketDivider()

                            ExportTicketRow(title: settings.t(.customLongEdgeLabel)) {
                                ExportIntField(value: $customLongEdge, unit: "px")
                            }
                        }

                        ExportTicketDivider()

                        ExportTicketRow(title: settings.t(.colorSpace)) {
                            Menu {
                                ForEach(OutputColorSpace.allCases) { cs in
                                    Button {
                                        colorSpace = cs
                                    } label: {
                                        if colorSpace == cs {
                                            Label(cs.rawValue, systemImage: "checkmark")
                                        } else {
                                            Text(cs.rawValue)
                                        }
                                    }
                                }
                            } label: {
                                BlixMenuLabel(
                                    title: colorSpace.rawValue,
                                    isActive: colorSpace != .sRGB
                                )
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }

                        ExportTicketDivider()

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(settings.t(.jpegQuality))
                                    .font(BlixType.body)
                                    .foregroundStyle(BlixTheme.paperIvory.opacity(0.94))
                                Spacer()
                                Text("\(Int((quality * 100).rounded()))%")
                                    .blixEngraving(size: 11, tracking: 0.4)
                                    .contentTransition(.numericText(value: quality))
                                    .foregroundStyle(BlixTheme.paperIvory)
                            }

                            BlixMiniSlider(
                                value: Binding(
                                    get: { CGFloat(quality) },
                                    set: { quality = Double($0) }
                                ),
                                range: 0.5...1.0
                            )
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)

                        ExportTicketDivider()

                        ExportTicketToggleRow(
                            title: settings.t(.limitFileSizeLabel),
                            isOn: $limitFileSize
                        )

                        if limitFileSize {
                            ExportTicketDivider()

                            ExportTicketRow(title: settings.t(.maxFileSizeMBLabel)) {
                                ExportDoubleField(value: $maxFileSizeMB, unit: "MB")
                            }
                        }
                    }

                    // 3. Companion Export
                    ExportTicketPlate(title: settings.t(.settingsCompanionSection)) {
                        ExportTicketToggleRow(
                            title: settings.t(.companionExportToggle),
                            isOn: $enableCompanionExport
                        )

                        if enableCompanionExport {
                            ExportTicketDivider()

                            ExportTicketRow(title: settings.t(.companionResolutionLabel)) {
                                let companionOptions = ExportResolutionOption.allCases.filter { $0 != .custom && $0 != .original }
                                Menu {
                                    ForEach(companionOptions) { opt in
                                        Button {
                                            companionResolution = opt
                                        } label: {
                                            if companionResolution == opt {
                                                Label(settings.t(opt.l10nKey), systemImage: "checkmark")
                                            } else {
                                                Text(settings.t(opt.l10nKey))
                                            }
                                        }
                                    }
                                } label: {
                                    BlixMenuLabel(
                                        title: settings.t(companionResolution.l10nKey),
                                        isActive: true
                                    )
                                }
                                .menuStyle(.button)
                                .buttonStyle(.plain)
                                .menuIndicator(.hidden)
                                .fixedSize()
                            }

                            ExportTicketDivider()

                            ExportTicketToggleRow(
                                title: settings.t(.companionLimitSizeLabel),
                                isOn: $companionLimitFileSize
                            )

                            if companionLimitFileSize {
                                ExportTicketDivider()

                                ExportTicketRow(title: settings.t(.maxFileSizeMBLabel)) {
                                    ExportDoubleField(value: $companionMaxFileSizeMB, unit: "MB")
                                }
                            }
                        }
                    }

                    // 4. Metadata & Privacy
                    ExportTicketPlate(title: settings.t(.settingsMetadataSection)) {
                        ExportTicketToggleRow(
                            title: settings.t(.preserveEXIF),
                            isOn: $preserveEXIF
                        )

                        if preserveEXIF {
                            ExportTicketDivider()

                            ExportTicketToggleRow(
                                title: settings.t(.stripGPS),
                                isOn: $stripGPS
                            )
                        }
                    }
                }
                .padding(.top, 10)
                .padding(.bottom, 4)
                }
                .frame(maxHeight: 268)
                .transition(.opacity)
            }
        }
    }

    // MARK: - One-of-One Print Reveal Card (5-Process Physical Metal Developing Tray)

    private struct TrayStageMeta {
        let stageIndex: Int
        let stageTitle: String
        let processBadge: String
        let indicatorColor: Color
        let slipOpacity: Double
    }

    private func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        guard edge1 > edge0 else { return x >= edge1 ? 1.0 : 0.0 }
        let t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    private func formatDarkroomTimer(_ seconds: Double) -> String {
        let clamped = max(0.0, seconds)
        let whole = Int(clamped)
        let tenths = Int((clamped - Double(whole)) * 10.0)
        let mins = whole / 60
        let secs = whole % 60
        return String(format: "%02d:%02d.%d", mins, secs, tenths)
    }

    private func processBadgeText(for process: FilmProcess) -> String {
        switch process {
        case .bwNegative: return settings.t(.processBadgeBW)
        case .colorNegative: return settings.t(.processBadgeC41)
        case .cinemaNegative: return settings.t(.processBadgeECN2)
        case .slide: return settings.t(.processBadgeE6)
        case .instant: return settings.t(.processBadgeInstant)
        }
    }

    private func computeStageMeta(process: FilmProcess, elapsed: Double, preparing: Bool, completed: Bool) -> TrayStageMeta {
        let badge = processBadgeText(for: process)
        let dur = trayDuration(for: process)
        if completed {
            return TrayStageMeta(
                stageIndex: 3,
                stageTitle: settings.t(.bathReady),
                processBadge: badge,
                indicatorColor: BlixTheme.safelightAmber,
                slipOpacity: 1.0
            )
        }
        if preparing {
            let prepTitle = (process == .instant)
                ? settings.t(.trayPreparingInstant)
                : settings.t(.trayPreparingBath)
            let indicator: Color
            switch process {
            case .bwNegative: indicator = BlixTheme.safelightCrimson
            case .colorNegative: indicator = Color(red: 0.84, green: 0.44, blue: 0.14)
            case .cinemaNegative: indicator = Color(red: 0.42, green: 0.68, blue: 0.74)
            case .slide, .instant: indicator = BlixTheme.safelightAmber
            }
            return TrayStageMeta(
                stageIndex: -1,
                stageTitle: prepTitle,
                processBadge: badge,
                indicatorColor: indicator,
                slipOpacity: 0.0
            )
        }

        let slipOpacity = smoothstep(dur - 4.0, dur - 0.8, elapsed)

        switch process {
        case .bwNegative:
            let stage: Int
            let title: String
            if elapsed >= 30.0 { stage = 3; title = settings.t(.bwPhase4) }
            else if elapsed >= 22.0 { stage = 2; title = settings.t(.bwPhase3) }
            else if elapsed >= 4.0 { stage = 1; title = settings.t(.bwPhase2) }
            else { stage = 0; title = settings.t(.bwPhase1) }
            return TrayStageMeta(
                stageIndex: stage,
                stageTitle: title,
                processBadge: badge,
                indicatorColor: elapsed >= 30.0 ? BlixTheme.safelightAmber : BlixTheme.safelightCrimson,
                slipOpacity: slipOpacity
            )

        case .colorNegative:
            let stage: Int
            let title: String
            if elapsed >= 34.0 { stage = 3; title = settings.t(.c41Phase4) }
            else if elapsed >= 21.5 { stage = 2; title = settings.t(.c41Phase3) }
            else if elapsed >= 4.0 { stage = 1; title = settings.t(.c41Phase2) }
            else { stage = 0; title = settings.t(.c41Phase1) }
            return TrayStageMeta(
                stageIndex: stage,
                stageTitle: title,
                processBadge: badge,
                indicatorColor: elapsed >= 34.0 ? BlixTheme.safelightAmber : Color(red: 0.84, green: 0.44, blue: 0.14),
                slipOpacity: slipOpacity
            )

        case .cinemaNegative:
            let stage: Int
            let title: String
            let indicator: Color
            if elapsed >= 37.0 {
                stage = 3
                title = settings.t(.ecn2Phase4)
                indicator = BlixTheme.safelightAmber
            } else if elapsed >= 24.5 {
                stage = 2
                title = settings.t(.ecn2Phase3)
                indicator = Color(red: 0.86, green: 0.48, blue: 0.18)
            } else if elapsed >= 11.0 {
                stage = 1
                title = settings.t(.ecn2Phase2)
                indicator = Color(red: 0.82, green: 0.44, blue: 0.16)
            } else {
                stage = 0
                title = settings.t(.ecn2Phase1)
                indicator = Color(red: 0.42, green: 0.68, blue: 0.74)
            }
            return TrayStageMeta(
                stageIndex: stage,
                stageTitle: title,
                processBadge: badge,
                indicatorColor: indicator,
                slipOpacity: slipOpacity
            )

        case .slide:
            let stage: Int
            let title: String
            if elapsed >= 34.0 { stage = 3; title = settings.t(.e6Phase4) }
            else if elapsed >= 15.5 { stage = 2; title = settings.t(.e6Phase3) }
            else if elapsed >= 11.4 { stage = 1; title = settings.t(.e6Phase2) }
            else { stage = 0; title = settings.t(.e6Phase1) }
            return TrayStageMeta(
                stageIndex: stage,
                stageTitle: title,
                processBadge: badge,
                indicatorColor: elapsed >= 34.0 ? Color(red: 0.96, green: 0.93, blue: 0.86) : BlixTheme.safelightAmber,
                slipOpacity: slipOpacity
            )

        case .instant:
            let stage: Int
            let title: String
            if elapsed >= 34.0 { stage = 3; title = settings.t(.instantPhase4) }
            else if elapsed >= 22.0 { stage = 2; title = settings.t(.instantPhase3) }
            else if elapsed >= 3.5 { stage = 1; title = settings.t(.instantPhase2) }
            else { stage = 0; title = settings.t(.instantPhase1) }
            return TrayStageMeta(
                stageIndex: stage,
                stageTitle: title,
                processBadge: badge,
                indicatorColor: BlixTheme.safelightAmber,
                slipOpacity: slipOpacity
            )
        }
    }

    private func startTrayReveal() {
        trayTimelineTask?.cancel()
        if !settings.enableDevelopingTrayAnimation || reduceMotion {
            trayStartDate = nil
            isTrayDeveloping = false
            trayRevealCompleted = true
            stampSettled = true
            if (revealedRecipe?.editionNumber ?? 0) > 0 {
                BlixFeedback.shared.play(.editionStamp)
            } else {
                BlixFeedback.shared.play(.loupeClick)
            }
            return
        }

        let process = revealedProcess
        trayStartDate = Date()
        isTrayDeveloping = true
        trayRevealCompleted = false
        stampSettled = false

        switch process {
        case .bwNegative:
            BlixFeedback.shared.play(.trayDip)
            trayTimelineTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 11_000_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.trayAgitate)

                try? await Task.sleep(nanoseconds: 11_000_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.trayDip)

                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.lightSwitch)

                try? await Task.sleep(nanoseconds: 6_500_000_000)
                guard !Task.isCancelled else { return }
                finishTrayReveal()
            }

        case .colorNegative:
            BlixFeedback.shared.play(.trayDip)
            trayTimelineTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.trayAgitate)

                try? await Task.sleep(nanoseconds: 9_500_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.trayDip)

                try? await Task.sleep(nanoseconds: 12_500_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.lightSwitch)

                try? await Task.sleep(nanoseconds: 6_500_000_000)
                guard !Task.isCancelled else { return }
                finishTrayReveal()
            }

        case .cinemaNegative:
            BlixFeedback.shared.play(.trayDip)
            trayTimelineTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 5_500_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.trayAgitate)

                try? await Task.sleep(nanoseconds: 5_500_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.trayDip)

                try? await Task.sleep(nanoseconds: 13_500_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.trayDip)

                try? await Task.sleep(nanoseconds: 12_500_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.lightSwitch)

                try? await Task.sleep(nanoseconds: 6_500_000_000)
                guard !Task.isCancelled else { return }
                finishTrayReveal()
            }

        case .slide:
            BlixFeedback.shared.play(.trayDip)
            trayTimelineTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 11_400_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.loupeClick)

                try? await Task.sleep(nanoseconds: 4_100_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.trayAgitate)

                try? await Task.sleep(nanoseconds: 18_500_000_000)
                guard !Task.isCancelled else { return }
                BlixFeedback.shared.play(.lightSwitch)

                try? await Task.sleep(nanoseconds: 8_500_000_000)
                guard !Task.isCancelled else { return }
                finishTrayReveal()
            }

        case .instant:
            BlixFeedback.shared.play(.filmAdvance)
            trayTimelineTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 36_500_000_000)
                guard !Task.isCancelled else { return }
                finishTrayReveal()
            }
        }
    }

    private func cleanupPendingStaging(rollbackEdition: Bool) {
        if let dir = pendingStagingDir {
            try? FileManager.default.removeItem(at: dir)
            pendingStagingDir = nil
        }
        pendingStagedMasterURL = nil
        pendingFinalDestURL = nil
        pendingRawURL = nil
        if rollbackEdition, let recipe = revealedRecipe, recipe.editionNumber > 0 {
            settings.rollbackPrintEditionNumber(ifCurrentEquals: recipe.editionNumber)
        }
    }

    private func commitStagedPrintIfNeeded() {
        guard let stagingDir = pendingStagingDir,
              let stagedMaster = pendingStagedMasterURL,
              let finalDest = pendingFinalDestURL else {
            return
        }

        let fm = FileManager.default
        let destDir = finalDest.deletingLastPathComponent()
        let finalMasterURL = JPEGExporter.resolveDestinationURL(finalDest, policy: pendingConflictPolicy)

        do {
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

            if fm.fileExists(atPath: finalMasterURL.path) {
                try fm.removeItem(at: finalMasterURL)
            }
            try fm.moveItem(at: stagedMaster, to: finalMasterURL)

            if let remaining = try? fm.contentsOfDirectory(at: stagingDir, includingPropertiesForKeys: nil) {
                let stagedStem = stagedMaster.deletingPathExtension().lastPathComponent
                let finalStem = finalMasterURL.deletingPathExtension().lastPathComponent
                for item in remaining where item.lastPathComponent != stagedMaster.lastPathComponent {
                    let origName = item.lastPathComponent
                    let targetName: String
                    if origName.hasPrefix(stagedStem) {
                        targetName = finalStem + String(origName.dropFirst(stagedStem.count))
                    } else {
                        targetName = origName
                    }
                    let compTarget = JPEGExporter.resolveDestinationURL(
                        destDir.appendingPathComponent(targetName),
                        policy: pendingConflictPolicy
                    )
                    if fm.fileExists(atPath: compTarget.path) {
                        try? fm.removeItem(at: compTarget)
                    }
                    try? fm.moveItem(at: item, to: compTarget)
                }
            }

            try? fm.removeItem(at: stagingDir)
            self.revealedURL = finalMasterURL
            if let rawURL = pendingRawURL {
                viewModel.markPhotoPrinted(rawURL)
            }
        } catch {
            exportStatus = error.localizedDescription
        }

        pendingStagingDir = nil
        pendingStagedMasterURL = nil
        pendingFinalDestURL = nil
        pendingRawURL = nil
    }

    private func abortTrayDevelop() {
        activeExportBox?.isAborted = true
        transitionTask?.cancel()
        transitionTask = nil
        trayTimelineTask?.cancel()
        trayTimelineTask = nil
        pendingReadyPayload = nil
        isTrayPreparing = false
        isTrayDeveloping = false
        isSubmitting = false
        cleanupPendingStaging(rollbackEdition: true)
        dismiss()
    }

    private func finishTrayReveal() {
        guard !trayRevealCompleted else { return }
        trayTimelineTask?.cancel()
        trayTimelineTask = nil
        commitStagedPrintIfNeeded()
        isTrayDeveloping = false
        if (revealedRecipe?.editionNumber ?? 0) > 0 {
            BlixFeedback.shared.play(.editionStamp)
        } else {
            BlixFeedback.shared.play(.loupeClick)
        }
        withAnimation(BlixMotion.resolve(.spring(response: 0.42, dampingFraction: 0.78), reduceMotion: reduceMotion)) {
            trayRevealCompleted = true
            stampSettled = true
        }
    }

    private var revealCardView: some View {
        let process = revealedProcess
        let totalDur = trayDuration(for: process)

        return TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !(isTrayPreparing || isTrayDeveloping))) { context in
            let elapsed: Double = {
                if trayRevealCompleted { return totalDur }
                if isTrayPreparing {
                    guard let prepStart = trayPrepStartDate else { return 0 }
                    return max(0, context.date.timeIntervalSince(prepStart))
                }
                guard let start = trayStartDate else { return 0 }
                return max(0, min(totalDur, context.date.timeIntervalSince(start)))
            }()

            let displayTimerSeconds: Double = isTrayPreparing ? 0.0 : elapsed
            let meta = computeStageMeta(
                process: process,
                elapsed: displayTimerSeconds,
                preparing: isTrayPreparing,
                completed: trayRevealCompleted
            )
            let pulse = 0.62 + 0.38 * sin(elapsed * 2.4)

            VStack(alignment: .leading, spacing: 0) {
                // Darkroom Enlarger Timer Header (locked 44pt height for 0.0pt morph handover)
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(BlixTheme.obsidianBg)
                            .frame(width: 16, height: 16)
                            .overlay(Circle().stroke(BlixTheme.hairline, lineWidth: 1))
                        Circle()
                            .fill(meta.indicatorColor)
                            .frame(width: 7.5, height: 7.5)
                            .opacity(trayRevealCompleted ? 1.0 : pulse)
                            .shadow(color: meta.indicatorColor.opacity(0.9), radius: trayRevealCompleted ? 3 : 6)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(meta.stageTitle)
                            .font(BlixType.title)
                            .foregroundStyle(BlixTheme.paperIvory)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .contentTransition(.opacity)
                            .animation(BlixMotion.resolve(.easeInOut(duration: 0.28), reduceMotion: reduceMotion), value: meta.stageTitle)

                        HStack(alignment: .center, spacing: 8) {
                            Group {
                                if meta.processBadge.containsCJK {
                                    Text(meta.processBadge)
                                        .font(BlixType.caption.weight(.semibold))
                                        .tracking(0.4)
                                } else {
                                    Text(meta.processBadge)
                                        .blixEngraving(size: 10, tracking: 0.6)
                                }
                            }
                            .foregroundStyle(BlixTheme.warmStone.opacity(0.85))

                            HStack(alignment: .center, spacing: 4) {
                                ForEach(0..<4, id: \.self) { idx in
                                    let isActiveDot = (idx == meta.stageIndex && !trayRevealCompleted)
                                    let isPrepFirstDot = (isTrayPreparing && idx == 0)
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(
                                            idx < meta.stageIndex || trayRevealCompleted
                                                ? BlixTheme.paperIvory.opacity(0.85)
                                                : (isActiveDot
                                                   ? meta.indicatorColor
                                                   : (isPrepFirstDot
                                                      ? meta.indicatorColor.opacity(0.45 + 0.35 * pulse)
                                                      : BlixTheme.mutedStone.opacity(0.45)))
                                        )
                                        .frame(width: isActiveDot ? 12 : 5, height: 3.5)
                                        .animation(BlixMotion.resolve(.easeInOut(duration: 0.35), reduceMotion: reduceMotion), value: meta.stageIndex)
                                }
                            }
                        }
                    }

                    Spacer()

                    if stampSettled, let recipe = revealedRecipe {
                        if recipe.editionNumber > 0 {
                            let stampLabel = settings.t(.editionStamp)
                            HStack(alignment: .center, spacing: 5) {
                                BlixIconView(icon: .editionStamp, size: 12, isActive: true)
                                    .foregroundStyle(BlixTheme.rebateInk)
                                Group {
                                    if stampLabel.containsCJK {
                                        Text(stampLabel)
                                            .font(BlixType.caption.weight(.semibold))
                                    } else {
                                        Text(stampLabel)
                                            .blixEngraving(size: 10, tracking: 0.5)
                                    }
                                }
                                .foregroundStyle(BlixTheme.silverInk)
                                .fixedSize()
                                Text(recipe.formattedEdition)
                                    .blixEngraving(size: 11, tracking: 0.5)
                                    .foregroundStyle(BlixTheme.paperIvory)
                                    .fixedSize()
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                            .overlay(
                                RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                    .stroke(BlixTheme.rebateInk.opacity(0.55), lineWidth: 1)
                            )
                            .transition(reduceMotion ? .opacity : .scale(scale: 1.12).combined(with: .opacity))
                        }
                    } else {
                        Text(formatDarkroomTimer(displayTimerSeconds))
                            .blixEngraving(size: 14, tracking: 0.8)
                            .foregroundStyle(meta.indicatorColor)
                            .opacity(isTrayPreparing ? 0.72 : 1.0)
                            .shadow(color: meta.indicatorColor.opacity(0.55), radius: 5)
                            .padding(.horizontal, 12)
                            .frame(height: 26)
                            .background(
                                RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                                    .fill(Color(red: 0.045, green: 0.042, blue: 0.042))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                                            .stroke(Color.white.opacity(0.08), lineWidth: 1)
                                    )
                            )
                    }
                }
                .frame(height: 44)

                Spacer().frame(height: 16)

                // Real-time Metal Physical Optical-Density Developing Tray
                ZStack {
                    DevelopingTrayMetalView(
                        image: revealedImage,
                        preparedMedia: revealedMedia,
                        process: process,
                        elapsed: elapsed,
                        duration: totalDur,
                        seed: revealedRecipe?.seed ?? 1,
                        isPreparing: isTrayPreparing || (revealedMedia == nil && revealedImage == nil),
                        isCompleted: trayRevealCompleted
                    )
                }
                .frame(height: revealTrayHeight)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(trayRevealCompleted ? 0.14 : 0.09),
                                    Color.black.opacity(0.55)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.2
                        )
                )
                .shadow(color: Color.black.opacity(0.45), radius: 14, y: 6)

                if trayRevealCompleted, let recipe = revealedRecipe, let url = revealedURL {
                    Spacer().frame(height: 16)

                    // Darkroom Provenance Slip (only revealed once print is fixed and committed)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            recipe.editionNumber > 0
                                ? "EDITION \(recipe.formattedEdition)  ·  SEED \(recipe.formattedSeed)"
                                : "SEED \(recipe.formattedSeed)"
                        )
                        .blixEngraving(size: 11, tracking: 0.4)
                        .foregroundStyle(BlixTheme.paperIvory)

                        Text(recipe.summary(isChinese: settings.language == .zhHans))
                            .font(BlixType.bodySmall)
                            .foregroundStyle(BlixTheme.silverInk)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BlixTheme.recessBg)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(BlixTheme.rebateInk)
                            .frame(width: 2)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                            .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
                    )
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))

                    Spacer().frame(height: 16)

                    HStack {
                        BlixPillButton(
                            settings.t(.showInFinder),
                            icon: .folder,
                            style: .subtle
                        ) {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }

                        Spacer()

                        BlixPillButton(
                            settings.t(.done),
                            style: .prominent
                        ) {
                            dismiss()
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                    .transition(.opacity)
                } else {
                    Spacer().frame(height: 12)

                    HStack {
                        Spacer()
                        Button {
                            abortTrayDevelop()
                        } label: {
                            Text(settings.t(.abortPrint))
                                .font(BlixType.bodySmall.weight(.medium))
                                .foregroundStyle(
                                    BlixTheme.warmStone.opacity(isHoveringAbort ? 0.85 : 0.38)
                                )
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .blixCursor(.pointingHand)
                        .onHover { hovering in
                            isHoveringAbort = hovering
                        }
                        .keyboardShortcut(.cancelAction)
                    }
                    .frame(height: 24)
                }
            }
        }
    }

    // MARK: - Actions (Preserved 100% Atomic Staging, Abort, & Rollback Pipeline)

    private func buildExportSpec() -> JPEGExportSpec {
        let compSuffix: String
        switch companionResolution {
        case .res4K: compSuffix = "_4k"
        case .webHD: compSuffix = "_2048px"
        case .compact: compSuffix = "_1200px"
        default: compSuffix = "_copy"
        }
        let comp: CompanionExportSpec? = enableCompanionExport
            ? CompanionExportSpec(
                resolutionPreset: companionResolution.toResolutionPreset(customLongEdge: 2048),
                maxFileSizeMB: companionLimitFileSize ? max(0.1, companionMaxFileSizeMB) : nil,
                suffix: compSuffix
            )
            : nil
        return JPEGExportSpec(
            resolutionPreset: currentResolutionPreset,
            colorSpace: colorSpace,
            quality: quality,
            preserveEXIF: preserveEXIF,
            stripGPS: stripGPS,
            oneOfOnePrint: oneOfOnePrint,
            numberedPrint: numberedPrint,
            conflictPolicy: conflictPolicy,
            maxFileSizeMB: limitFileSize ? max(0.1, maxFileSizeMB) : nil,
            companion: comp
        )
    }

    private func resolveExportDestinationURL(for meta: RAWMetadata) -> URL? {
        let baseName = meta.fileURL.deletingPathExtension().lastPathComponent

        var isDir: ObjCBool = false
        if !exportFolderPath.isEmpty,
           FileManager.default.fileExists(atPath: exportFolderPath, isDirectory: &isDir),
           isDir.boolValue {
            return URL(fileURLWithPath: exportFolderPath).appendingPathComponent("\(baseName)_blix.jpg")
        }

        let panel = NSSavePanel()
        panel.title = settings.t(.printBenchTitle)
        panel.allowedContentTypes = [.jpeg]
        panel.nameFieldStringValue = "\(baseName)_blix.jpg"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }

    private func triggerPrint() {
        guard let meta = viewModel.metadata, phase == .bench, !isSubmitting else { return }
        guard let destURL = resolveExportDestinationURL(for: meta) else { return }

        exportStatus = nil
        isSubmitting = true
        lockedEditionStamp = viewModel.nextPrintEditionPreviewStamp
        BlixFeedback.shared.shutterRelease()

        let spec = buildExportSpec()
        let selectedProcess = CuratedFilmCatalog.stock(for: viewModel.params.filmLUT.selectedPresetID)?.process ?? .colorNegative
        revealedProcess = selectedProcess

        if oneOfOnePrint {
            let useStagingForTray = settings.enableDevelopingTrayAnimation && !reduceMotion
            let cancelBox = ExportCancellationBox()
            activeExportBox = cancelBox

            let exportTargetURL: URL
            var createdStagingDir: URL? = nil
            if useStagingForTray {
                let stageDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("blix-tray-\(UUID().uuidString)", isDirectory: true)
                try? FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
                createdStagingDir = stageDir
                exportTargetURL = stageDir.appendingPathComponent(destURL.lastPathComponent)

                // Immediately begin smooth Print Bench -> Obsidian Developing Tray transition
                // in parallel with background GPU rendering (zero fake progress box, zero teleport).
                startSmoothTransitionIntoTray(cancelBox: cancelBox)
            } else {
                exportTargetURL = destURL
            }

            viewModel.exportJPEG(spec: spec, to: exportTargetURL, deferMarkPrinted: useStagingForTray) { result in
                Task { @MainActor in
                    switch result {
                    case .success(let (writtenURL, recipe)):
                        if cancelBox.isAborted {
                            if let dir = createdStagingDir {
                                try? FileManager.default.removeItem(at: dir)
                            }
                            if let ed = recipe?.editionNumber, ed > 0 {
                                settings.rollbackPrintEditionNumber(ifCurrentEquals: ed)
                            }
                            return
                        }

                        guard let recipe else {
                            if let dir = createdStagingDir {
                                try? FileManager.default.removeItem(at: dir)
                            }
                            dismiss()
                            return
                        }

                        // Subsample, color-normalize & pre-upload Metal texture off the main thread
                        let prepared = await Task.detached(priority: .userInitiated) {
                            DevelopingTrayMetalView.prepareTrayMedia(from: writtenURL)
                        }.value

                        if cancelBox.isAborted {
                            if let dir = createdStagingDir {
                                try? FileManager.default.removeItem(at: dir)
                            }
                            if recipe.editionNumber > 0 {
                                settings.rollbackPrintEditionNumber(ifCurrentEquals: recipe.editionNumber)
                            }
                            return
                        }

                        let fallbackImg: NSImage? = prepared == nil ? NSImage(contentsOf: writtenURL) : nil
                        let payload = ReadyTrayPayload(
                            writtenURL: writtenURL,
                            recipe: recipe,
                            media: prepared,
                            fallbackImage: fallbackImg,
                            stagingDir: createdStagingDir,
                            finalDestURL: destURL,
                            conflictPolicy: spec.conflictPolicy,
                            rawURL: meta.fileURL
                        )

                        if useStagingForTray {
                            handleReadyTrayPayload(payload)
                        } else {
                            transitionBenchToCompletedReveal(with: payload)
                        }

                    case .failure(let err):
                        if let dir = createdStagingDir {
                            try? FileManager.default.removeItem(at: dir)
                        }
                        guard !cancelBox.isAborted else { return }
                        restoreBenchAfterExportError(err.localizedDescription)
                    }
                }
            }
        } else {
            viewModel.exportJPEG(spec: spec, to: destURL) { result in
                Task { @MainActor in
                    switch result {
                    case .success:
                        dismiss()
                    case .failure(let err):
                        isSubmitting = false
                        lockedEditionStamp = nil
                        exportStatus = err.localizedDescription
                    }
                }
            }
        }
    }

    private func startSmoothTransitionIntoTray(cancelBox: ExportCancellationBox) {
        transitionTask?.cancel()
        transitionTask = Task { @MainActor in
            // Beat 1 (0..135ms): Quietly dim & dissolve Print Bench content into darkroom obsidian
            withAnimation(.easeIn(duration: 0.13)) {
                benchContentOpacity = 0.0
                benchContentScale = 0.985
            }
            try? await Task.sleep(nanoseconds: 135_000_000)
            guard !Task.isCancelled, !cancelBox.isAborted else { return }

            // Beat 2 (135..405ms): VSync-locked ease-in-out cubic sheet morph to exact Developing Tray dimensions
            morphStartSize = CGSize(
                width: benchMeasuredSize.width > 100 ? benchMeasuredSize.width : 580,
                height: benchMeasuredSize.height > 100 ? benchMeasuredSize.height : 472
            )
            morphTargetSize = CGSize(width: revealWindowWidth, height: revealDevelopingWindowHeight)
            morphDuration = 0.26
            morphStartDate = Date()
            phase = .morphingToTray

            try? await Task.sleep(nanoseconds: 270_000_000)
            guard !Task.isCancelled, !cancelBox.isAborted else { return }

            // Beat 3 (405..600ms): Mount Developing Tray at exact final size (0.0pt jump) and fade in softly
            isTrayPreparing = true
            trayPrepStartDate = Date()
            trayReadyToImmerse = false
            trayContentOpacity = 0.0
            trayContentScale = 0.992
            phase = .tray

            withAnimation(.easeOut(duration: 0.21)) {
                trayContentOpacity = 1.0
                trayContentScale = 1.0
            }
            try? await Task.sleep(nanoseconds: 195_000_000)
            guard !Task.isCancelled, !cancelBox.isAborted else { return }

            trayReadyToImmerse = true
            if let ready = pendingReadyPayload {
                pendingReadyPayload = nil
                beginChemicalImmersion(with: ready)
            }
        }
    }

    private func handleReadyTrayPayload(_ payload: ReadyTrayPayload) {
        if phase == .tray && trayReadyToImmerse {
            beginChemicalImmersion(with: payload)
        } else {
            pendingReadyPayload = payload
        }
    }

    private func beginChemicalImmersion(with payload: ReadyTrayPayload) {
        if let stageDir = payload.stagingDir {
            pendingStagingDir = stageDir
            pendingStagedMasterURL = payload.writtenURL
            pendingFinalDestURL = payload.finalDestURL
            pendingConflictPolicy = payload.conflictPolicy
            pendingRawURL = payload.rawURL
        }
        revealedURL = payload.writtenURL
        revealedMedia = payload.media
        revealedImage = payload.fallbackImage
        revealedRecipe = payload.recipe
        trayRevealCompleted = false
        stampSettled = false
        isTrayPreparing = false
        isSubmitting = false
        startTrayReveal()
    }

    private func transitionBenchToCompletedReveal(with payload: ReadyTrayPayload) {
        revealedURL = payload.writtenURL
        revealedMedia = payload.media
        revealedImage = payload.fallbackImage
        revealedRecipe = payload.recipe
        isTrayPreparing = false
        isTrayDeveloping = false
        trayRevealCompleted = true
        stampSettled = true
        isSubmitting = false

        if reduceMotion {
            trayContentOpacity = 1.0
            trayContentScale = 1.0
            withAnimation(BlixMotion.reduced) {
                phase = .tray
            }
            if payload.recipe.editionNumber > 0 {
                BlixFeedback.shared.play(.editionStamp)
            } else {
                BlixFeedback.shared.play(.loupeClick)
            }
            return
        }

        transitionTask?.cancel()
        transitionTask = Task { @MainActor in
            withAnimation(.easeIn(duration: 0.12)) {
                benchContentOpacity = 0.0
                benchContentScale = 0.985
            }
            try? await Task.sleep(nanoseconds: 125_000_000)
            guard !Task.isCancelled else { return }

            morphStartSize = CGSize(
                width: benchMeasuredSize.width > 100 ? benchMeasuredSize.width : 580,
                height: benchMeasuredSize.height > 100 ? benchMeasuredSize.height : 472
            )
            morphTargetSize = CGSize(width: revealWindowWidth, height: revealCompletedWindowHeight)
            morphDuration = 0.24
            morphStartDate = Date()
            phase = .morphingToTray

            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }

            trayContentOpacity = 0.0
            trayContentScale = 0.992
            phase = .tray

            if payload.recipe.editionNumber > 0 {
                BlixFeedback.shared.play(.editionStamp)
            } else {
                BlixFeedback.shared.play(.loupeClick)
            }

            withAnimation(.easeOut(duration: 0.20)) {
                trayContentOpacity = 1.0
                trayContentScale = 1.0
            }
        }
    }

    private func restoreBenchAfterExportError(_ message: String) {
        transitionTask?.cancel()
        transitionTask = nil
        pendingReadyPayload = nil
        isTrayPreparing = false
        isTrayDeveloping = false
        isSubmitting = false
        lockedEditionStamp = nil
        benchContentOpacity = 1.0
        benchContentScale = 1.0
        phase = .bench
        exportStatus = message
    }
}

// MARK: - Print Bench Ritual Card & Neutral Mechanical Toggle (Zero Vermilion)

private struct PrintBenchRitualCard: View {
    let title: String
    let subtitle: String
    let icon: BlixIcon
    @Binding var isOn: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    BlixIconView(icon: icon, size: 15, isActive: isOn)
                        .foregroundStyle(isOn ? BlixTheme.paperIvory : BlixTheme.warmStone)
                    Text(title)
                        .font(BlixType.body.weight(.semibold))
                        .foregroundStyle(BlixTheme.paperIvory)
                }

                Text(subtitle)
                    .font(BlixType.caption)
                    .foregroundStyle(BlixTheme.warmStone)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            PrintBenchToggle(isOn: $isOn, accessibilityLabel: title)
                .padding(.top, 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isOn ? BlixTheme.elevatedBg : BlixTheme.cardBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusPanel))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                .stroke(isOn ? BlixTheme.strongBorder : BlixTheme.hairline, lineWidth: 0.75)
        )
        .animation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion), value: isOn)
    }
}

private struct PrintBenchToggle: View {
    @Binding var isOn: Bool
    let accessibilityLabel: String

    var body: some View {
        Toggle(accessibilityLabel, isOn: $isOn)
            .labelsHidden()
            .toggleStyle(BlixMechanicalToggleStyle())
            .accessibilityLabel(accessibilityLabel)
    }
}

// MARK: - Export Ticket Primitives

private struct ExportTicketPlate<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if title.containsCJK {
                    Text(title)
                        .font(BlixType.caption.weight(.semibold))
                        .tracking(0.5)
                } else {
                    Text(title)
                        .blixEngraving(size: 10, tracking: 0.6, uppercase: true)
                }
            }
            .foregroundStyle(BlixTheme.warmStone)
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content()
            }
            .background(BlixTheme.cardBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusPanel))
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                    .stroke(BlixTheme.hairline, lineWidth: 0.75)
            )
        }
    }
}

private struct ExportTicketRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(BlixType.body)
                    .foregroundStyle(BlixTheme.paperIvory.opacity(0.94))

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(BlixType.caption)
                        .foregroundStyle(BlixTheme.warmStone)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 10)

            control()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

private struct ExportTicketToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        ExportTicketRow(title: title, subtitle: subtitle) {
            PrintBenchToggle(isOn: $isOn, accessibilityLabel: title)
        }
    }
}

private struct ExportTicketDivider: View {
    var body: some View {
        BlixHairline()
            .padding(.horizontal, 12)
    }
}

private struct ExportIntField: View {
    @Binding var value: Int
    let unit: String

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            TextField("", value: $value, format: .number.grouping(.never))
                .textFieldStyle(.plain)
                .labelsHidden()
                .blixEngraving(size: 11, tracking: 0.3)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(BlixTheme.paperIvory)
                .frame(width: 68)

            Text(unit)
                .blixEngraving(size: 10, tracking: 0.3)
                .foregroundStyle(BlixTheme.warmStone)
        }
        .padding(.horizontal, 8)
        .frame(height: BlixTheme.controlHeightCompact)
        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
        )
    }
}

private struct ExportDoubleField: View {
    @Binding var value: Double
    let unit: String

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            TextField("", value: $value, format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.plain)
                .labelsHidden()
                .blixEngraving(size: 11, tracking: 0.3)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(BlixTheme.paperIvory)
                .frame(width: 60)

            Text(unit)
                .blixEngraving(size: 10, tracking: 0.3)
                .foregroundStyle(BlixTheme.warmStone)
        }
        .padding(.horizontal, 8)
        .frame(height: BlixTheme.controlHeightCompact)
        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
        )
    }
}
