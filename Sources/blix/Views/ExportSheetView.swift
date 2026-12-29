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
    @State private var previewImage: NSImage?
    @State private var isLoadingPreview: Bool = false

    // Stage 4 Transition #3: Mechanical shutter blink overlay
    @State private var isShutterBlinking: Bool = false
    @State private var shutterBladeClosure: CGFloat = 0.0
    @State private var reducedBlinkOpacity: Double = 0.0

    // Developing Bath Reveal state (preserved 100%)
    @State private var bathStageIndex: Int = 0
    @State private var isBathAnimating: Bool = false
    @State private var revealedURL: URL?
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

    private var revealWindowWidth: CGFloat {
        guard let img = revealedImage, img.size.height > 0 else { return 760 }
        let aspect = img.size.width / img.size.height
        if aspect < 0.88 { return 560 }
        if aspect <= 1.12 { return 620 }
        return 760
    }

    private var revealTrayHeight: CGFloat {
        guard let img = revealedImage, img.size.height > 0 else { return 490 }
        let aspect = img.size.width / img.size.height
        if aspect < 0.88 { return 580 }
        if aspect <= 1.12 { return 540 }
        return 490
    }

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 0) {
                if let recipe = revealedRecipe, let url = revealedURL {
                    revealCardView(recipe: recipe, url: url)
                        .padding(24)
                } else {
                    printBenchFormView
                }
            }

            if isShutterBlinking {
                shutterBlinkOverlay
                    .allowsHitTesting(true)
            }
        }
        .frame(width: revealedRecipe != nil ? revealWindowWidth : 580)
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
        }
        .task {
            await loadPrintBenchPreview()
        }
        .onDisappear {
            trayTimelineTask?.cancel()
            trayTimelineTask = nil
            cleanupPendingStaging(rollbackEdition: !trayRevealCompleted)
        }
        .interactiveDismissDisabled(isTrayDeveloping || isShutterBlinking)
    }

    private func loadPrintBenchPreview() async {
        guard revealedRecipe == nil else { return }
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

    // MARK: - Stage 4 Transition #3: Mechanical Shutter Blade Blink Overlay

    private var shutterBlinkOverlay: some View {
        GeometryReader { geo in
            if reduceMotion {
                BlixTheme.obsidianBg
                    .opacity(reducedBlinkOpacity)
            } else {
                let bladeHeight = (geo.size.height * 0.5) * shutterBladeClosure
                ZStack {
                    VStack(spacing: 0) {
                        BlixTheme.obsidianBg
                            .frame(height: bladeHeight)
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(Color.white.opacity(shutterBladeClosure > 0.05 ? 0.14 : 0.0))
                                    .frame(height: 1)
                            }
                        Spacer(minLength: 0)
                        BlixTheme.obsidianBg
                            .frame(height: bladeHeight)
                            .overlay(alignment: .top) {
                                Rectangle()
                                    .fill(Color.white.opacity(shutterBladeClosure > 0.05 ? 0.14 : 0.0))
                                    .frame(height: 1)
                            }
                    }
                }
            }
        }
        .ignoresSafeArea()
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

                // Read-only next edition number preview (NEVER mutates printEditionCounter)
                Text(viewModel.nextPrintEditionPreviewStamp)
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

            if isBathAnimating || viewModel.isExporting || exportStatus != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if isBathAnimating {
                        developingBathProgressView
                    } else if viewModel.isExporting {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: viewModel.exportProgress)
                                .tint(BlixTheme.paperIvory)
                            let progressText = settings.t(.exportingProgress)
                            Group {
                                if progressText.containsCJK {
                                    Text(progressText)
                                        .font(BlixType.caption.weight(.medium))
                                } else {
                                    Text(progressText)
                                        .blixEngraving(size: 10, tracking: 0.4)
                                }
                            }
                            .foregroundStyle(BlixTheme.warmStone)
                        }
                    } else if let status = exportStatus {
                        Text(status)
                            .font(BlixType.bodySmall)
                            .foregroundStyle(BlixTheme.silverInk)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }

            BlixHairline()

            // Bottom Top-Plate Action Bar (Sole Vermilion ShutterButton)
            HStack(alignment: .center, spacing: 8) {
                if viewModel.metadata != nil {
                    Text("\(previewDimensions.width) × \(previewDimensions.height) px")
                        .blixEngraving(size: 10, tracking: 0.4)
                        .foregroundStyle(BlixTheme.warmStone)
                        .fixedSize()
                }

                Spacer()

                BlixPillButton(
                    settings.t(.cancel),
                    style: .ghost,
                    isDisabled: isBathAnimating || isShutterBlinking
                ) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                ShutterButton(
                    title: settings.t(.printAction),
                    systemImage: "photo.artframe",
                    sound: .none,
                    isDisabled: viewModel.isExporting || isBathAnimating || isShutterBlinking || viewModel.metadata == nil
                ) {
                    triggerPrintWithShutterBlink()
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .blixTopPlate()
        }
    }

    // MARK: - Left Column (~52%): Visual-Only Archival Print Paper Mat Preview

    private var printPaperPreviewColumn: some View {
        let warmPaperMat = Color(red: 0.918, green: 0.906, blue: 0.878) // #EAE7E0 preview mat ONLY

        return VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 10) {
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
                        Image(systemName: "photo")
                            .font(BlixType.title)
                            .foregroundStyle(BlixTheme.mutedStone)
                    }

                    // HANDBOOK §4 Product Restraint: NEVER simulate fake light leaks/dust on preview.
                    // Show only a calm minimal badge when Analog Lab Print is enabled.
                    if oneOfOnePrint {
                        VStack {
                            Spacer()
                            HStack(spacing: 5) {
                                Image(systemName: "drop.halffull")
                                    .font(BlixType.caption)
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

                    Text(viewModel.nextPrintEditionPreviewStamp)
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

            HStack(alignment: .center, spacing: 6) {
                let previewLabel = settings.t(.printPreviewLabel)
                Group {
                    if previewLabel.containsCJK {
                        Text(previewLabel)
                            .font(BlixType.caption.weight(.semibold))
                    } else {
                        Text(previewLabel)
                            .blixEngraving(size: 10, tracking: 0.5, uppercase: true)
                    }
                }
                .foregroundStyle(BlixTheme.warmStone)
                Circle()
                    .fill(BlixTheme.mutedStone.opacity(0.75))
                    .frame(width: 2.5, height: 2.5)
                Text(settings.t(.printPreviewMatNote))
                    .font(BlixType.caption)
                    .foregroundStyle(BlixTheme.mutedStone)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Right Column (~48%): Ritual Toggles & Compact Summary

    private var ritualTogglesColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 1. Analog Lab Print (Default OFF, strictly above the fold)
            PrintBenchRitualCard(
                title: settings.t(.oneOfOneToggle),
                subtitle: settings.t(.oneOfOneSubtitle),
                icon: "seal",
                isOn: $oneOfOnePrint
            )

            // 2. Numbered Print (Strictly above the fold)
            PrintBenchRitualCard(
                title: settings.t(.numberedPrintToggle),
                subtitle: settings.t(.numberedPrintSubtitle),
                icon: "number",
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
    }

    // MARK: - Collapsible Advanced Technical Settings

    private var advancedDisclosureSection: some View {
        DisclosureGroup(
            isExpanded: Binding(
                get: { isAdvancedExpanded },
                set: { newValue in
                    withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                        isAdvancedExpanded = newValue
                    }
                    BlixFeedback.shared.dialDetent()
                }
            )
        ) {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 12) {
                    // 1. Destination & Naming
                    ExportTicketPlate(title: settings.t(.settingsDestSection)) {
                        ExportTicketRow(title: settings.t(.exportFolderLabel)) {
                            HStack(spacing: 6) {
                                HStack(spacing: 5) {
                                    Image(systemName: exportFolderPath.isEmpty ? "folder" : "folder.fill")
                                        .font(BlixType.caption)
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
                                            Image(systemName: "xmark.circle.fill")
                                                .font(BlixType.caption)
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
        } label: {
            HStack(spacing: 8) {
                Text(settings.t(.printAdvancedSection))
                    .font(BlixType.body.weight(.semibold))
                    .foregroundStyle(BlixTheme.paperIvory)

                Text("\(settings.t(.colorSpace)) · \(settings.t(.resolution)) · \(settings.t(.jpegQuality)) · EXIF")
                    .font(BlixType.caption)
                    .foregroundStyle(BlixTheme.warmStone)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()
            }
            .contentShape(Rectangle())
            .blixCursor(.pointingHand)
        }
        .tint(BlixTheme.silverInk)
    }

    // MARK: - Developing Bath Progress

    private var developingBathProgressView: some View {
        let stages = [
            settings.t(.bathDeveloping),
            settings.t(.bathStop),
            settings.t(.bathFixing)
        ]
        let stageText = stages[min(bathStageIndex, stages.count - 1)]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Circle()
                    .fill(BlixTheme.vermilion)
                    .frame(width: 6.5, height: 6.5)
                    .shadow(color: BlixTheme.vermilion.opacity(0.75), radius: 3)
                Group {
                    if stageText.containsCJK {
                        Text(stageText)
                            .font(BlixType.bodySmall.weight(.semibold))
                    } else {
                        Text(stageText)
                            .blixEngraving(size: 11, tracking: 0.5)
                    }
                }
                .foregroundStyle(BlixTheme.paperIvory)
                Spacer()
            }
            ProgressView()
                .progressViewStyle(.linear)
                .tint(BlixTheme.paperIvory)
        }
        .padding(10)
        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
        )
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

    private func computeStageMeta(process: FilmProcess, elapsed: Double, completed: Bool) -> TrayStageMeta {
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
        trayTimelineTask?.cancel()
        trayTimelineTask = nil
        isTrayDeveloping = false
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

    private func revealCardView(recipe: BlindDevelopRecipe, url: URL) -> some View {
        let process = revealedProcess
        let totalDur = trayDuration(for: process)

        return TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isTrayDeveloping)) { context in
            let elapsed: Double = {
                if trayRevealCompleted { return totalDur }
                guard let start = trayStartDate else { return 0 }
                return max(0, min(totalDur, context.date.timeIntervalSince(start)))
            }()

            let meta = computeStageMeta(process: process, elapsed: elapsed, completed: trayRevealCompleted)
            let pulse = 0.62 + 0.38 * sin(elapsed * 2.4)

            VStack(alignment: .leading, spacing: 16) {
                // Darkroom Enlarger Timer Header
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
                            .contentTransition(.opacity)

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
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(
                                            idx < meta.stageIndex || trayRevealCompleted
                                                ? BlixTheme.paperIvory.opacity(0.85)
                                                : (idx == meta.stageIndex
                                                   ? meta.indicatorColor
                                                   : BlixTheme.mutedStone.opacity(0.45))
                                        )
                                        .frame(width: idx == meta.stageIndex && !trayRevealCompleted ? 12 : 5, height: 3.5)
                                        .animation(BlixMotion.resolve(.easeInOut(duration: 0.35), reduceMotion: reduceMotion), value: meta.stageIndex)
                                }
                            }
                        }
                    }

                    Spacer()

                    if stampSettled {
                        if recipe.editionNumber > 0 {
                            let stampLabel = settings.t(.editionStamp)
                            HStack(alignment: .center, spacing: 5) {
                                Image(systemName: "seal.fill")
                                    .font(BlixType.caption)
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
                        Text(formatDarkroomTimer(elapsed))
                            .blixEngraving(size: 14, tracking: 0.8)
                            .foregroundStyle(meta.indicatorColor)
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

                // Real-time Metal Physical Optical-Density Developing Tray
                ZStack {
                    if let img = revealedImage {
                        DevelopingTrayMetalView(
                            image: img,
                            process: process,
                            elapsed: elapsed,
                            duration: totalDur,
                            seed: recipe.seed,
                            isCompleted: trayRevealCompleted
                        )
                    } else {
                        BlixTheme.obsidianBg
                    }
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
                .onAppear {
                    startTrayReveal()
                }

                if trayRevealCompleted {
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

                    HStack {
                        BlixPillButton(
                            settings.t(.showInFinder),
                            icon: "folder",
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
                    .padding(.top, -4)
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

    private func triggerPrintWithShutterBlink() {
        guard let meta = viewModel.metadata, !isShutterBlinking else { return }
        guard let destURL = resolveExportDestinationURL(for: meta) else { return }

        BlixFeedback.shared.shutterRelease()

        Task { @MainActor in
            isShutterBlinking = true
            if reduceMotion {
                withAnimation(BlixMotion.reduced) {
                    reducedBlinkOpacity = 0.35
                }
                try? await Task.sleep(nanoseconds: 70_000_000)
                withAnimation(BlixMotion.reduced) {
                    reducedBlinkOpacity = 0.0
                }
                try? await Task.sleep(nanoseconds: 70_000_000)
            } else {
                shutterBladeClosure = 0.0
                withAnimation(BlixMotion.shutterClose) {
                    shutterBladeClosure = 1.0
                }
                try? await Task.sleep(nanoseconds: 65_000_000)
                withAnimation(BlixMotion.shutterOpen) {
                    shutterBladeClosure = 0.0
                }
                try? await Task.sleep(nanoseconds: 95_000_000)
            }
            isShutterBlinking = false
            startSingleExport(meta: meta, destURL: destURL)
        }
    }

    private func startSingleExport(meta: RAWMetadata, destURL: URL) {
        let spec = buildExportSpec()
        if oneOfOnePrint {
            let useStagingForTray = settings.enableDevelopingTrayAnimation && !reduceMotion
            let exportTargetURL: URL
            var createdStagingDir: URL? = nil

            if useStagingForTray {
                let stageDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("blix-tray-\(UUID().uuidString)", isDirectory: true)
                try? FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
                createdStagingDir = stageDir
                exportTargetURL = stageDir.appendingPathComponent(destURL.lastPathComponent)
            } else {
                exportTargetURL = destURL
            }

            isBathAnimating = true
            bathStageIndex = 0
            let startTime = Date()

            Task {
                try? await Task.sleep(nanoseconds: 280_000_000)
                bathStageIndex = 1
                try? await Task.sleep(nanoseconds: 280_000_000)
                bathStageIndex = 2
            }

            viewModel.exportJPEG(spec: spec, to: exportTargetURL, deferMarkPrinted: useStagingForTray) { result in
                Task { @MainActor in
                    let elapsed = Date().timeIntervalSince(startTime)
                    if elapsed < 0.35 {
                        try? await Task.sleep(nanoseconds: UInt64((0.35 - elapsed) * 1_000_000_000))
                    }
                    isBathAnimating = false
                    switch result {
                    case .success(let (writtenURL, recipe)):
                        if let recipe = recipe {
                            self.revealedProcess = CuratedFilmCatalog.stock(for: viewModel.params.filmLUT.selectedPresetID)?.process ?? .colorNegative
                            if useStagingForTray, let stageDir = createdStagingDir {
                                self.pendingStagingDir = stageDir
                                self.pendingStagedMasterURL = writtenURL
                                self.pendingFinalDestURL = destURL
                                self.pendingConflictPolicy = spec.conflictPolicy
                                self.pendingRawURL = meta.fileURL
                            }
                            self.revealedURL = writtenURL
                            self.revealedImage = NSImage(contentsOf: writtenURL)
                            self.trayRevealCompleted = false
                            self.stampSettled = false
                            self.revealedRecipe = recipe
                        } else {
                            if let stageDir = createdStagingDir {
                                try? FileManager.default.removeItem(at: stageDir)
                            }
                            dismiss()
                        }
                    case .failure(let err):
                        if let stageDir = createdStagingDir {
                            try? FileManager.default.removeItem(at: stageDir)
                        }
                        exportStatus = err.localizedDescription
                    }
                }
            }
        } else {
            exportStatus = settings.t(.exportingProgress)
            viewModel.exportJPEG(spec: spec, to: destURL) { result in
                switch result {
                case .success:
                    dismiss()
                case .failure(let err):
                    exportStatus = err.localizedDescription
                }
            }
        }
    }
}

// MARK: - Print Bench Ritual Card & Neutral Mechanical Toggle (Zero Vermilion)

private struct PrintBenchRitualCard: View {
    let title: String
    let subtitle: String
    let icon: String
    @Binding var isOn: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(BlixType.bodySmall.weight(.semibold))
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
            .toggleStyle(PrintBenchMechanicalToggleStyle())
            .accessibilityLabel(accessibilityLabel)
    }
}

private struct PrintBenchMechanicalToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        ToggleBody(isOn: configuration.$isOn)
    }

    private struct ToggleBody: View {
        @Binding var isOn: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false

        var body: some View {
            Button {
                withAnimation(BlixMotion.resolve(BlixMotion.lever, reduceMotion: reduceMotion)) {
                    isOn.toggle()
                }
                BlixFeedback.shared.dialDetent()
            } label: {
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(isOn ? BlixTheme.paperIvory.opacity(0.24) : BlixTheme.recessBg)
                        .overlay(
                            Capsule()
                                .stroke(
                                    isOn
                                        ? BlixTheme.paperIvory.opacity(0.55)
                                        : (isHovered ? BlixTheme.strongBorder : BlixTheme.subtleBorder),
                                    lineWidth: 0.75
                                )
                        )

                    Circle()
                        .fill(isOn ? BlixTheme.paperBright : BlixTheme.silverInk.opacity(0.72))
                        .frame(width: 12, height: 12)
                        .padding(3)
                }
                .frame(width: 32, height: 18)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .blixCursor(.pointingHand)
            .onHover { hovering in
                isHovered = hovering
            }
        }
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
