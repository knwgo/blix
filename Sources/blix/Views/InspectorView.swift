import SwiftUI
import BlixCore

enum DarkroomStage: Int, CaseIterable, Identifiable {
    case emulsion
    case tone
    case color
    case optics
    case easel

    var id: Int { rawValue }

    var icon: String {
        switch self {
        case .emulsion: return "film"
        case .tone: return "dial.medium"
        case .color: return "paintpalette"
        case .optics: return "camera.aperture"
        case .easel: return "crop.rotate"
        }
    }

    @MainActor
    func title(settings: AppSettings) -> String {
        switch self {
        case .emulsion: return settings.t(.stageEmulsion)
        case .tone: return settings.t(.stageTone)
        case .color: return settings.t(.stageColor)
        case .optics: return settings.t(.stageOptics)
        case .easel: return settings.t(.stageEasel)
        }
    }
}

private enum GrainDialStop: Int, Hashable, CaseIterable {
    case off = 0
    case iso100 = 100
    case iso200 = 200
    case iso400 = 400
    case iso800 = 800
    case iso1600 = 1600

    init(profile: GrainProfile) {
        switch GrainISOTier(profile: profile) {
        case nil: self = .off
        case .iso100: self = .iso100
        case .iso200: self = .iso200
        case .iso400: self = .iso400
        case .iso800: self = .iso800
        case .iso1600: self = .iso1600
        }
    }

    var tier: GrainISOTier? {
        switch self {
        case .off: return nil
        case .iso100: return .iso100
        case .iso200: return .iso200
        case .iso400: return .iso400
        case .iso800: return .iso800
        case .iso1600: return .iso1600
        }
    }

    func label(isBWStock: Bool, offLabel: String) -> String {
        switch self {
        case .off: return offLabel
        case .iso100: return isBWStock ? "MONO 100" : "100"
        case .iso200: return "200"
        case .iso400: return isBWStock ? "MONO 400" : "400"
        case .iso800: return "800"
        case .iso1600: return isBWStock ? "MONO 1600" : "1600"
        }
    }

    @MainActor
    func accessibilityLabel(isBWStock: Bool, settings: AppSettings) -> String {
        switch self {
        case .off: return settings.t(.grainNone)
        case .iso100: return settings.t(isBWStock ? .grainMono100 : .grainFine100)
        case .iso200: return settings.t(.grainWarm200)
        case .iso400: return settings.t(isBWStock ? .grainMono400 : .grainClassic400)
        case .iso800: return settings.t(.grainCoarse800)
        case .iso1600: return settings.t(isBWStock ? .grainMono1600 : .grainNight1600)
        }
    }
}

struct InspectorView: View {
    private static let rawShelfID = "__RAW__"

    private struct ShelfSelectionSignature: Equatable {
        let itemURL: URL?
        let presetID: String?
    }

    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activeStage: DarkroomStage = .emulsion
    @State private var showAspectRatioPopover = false
    @State private var isGrainFineTuneExpanded = false
    @State private var isHoveringGrainFineTune = false
    @State private var isDirectShelfSelection = false
    @State private var revealLoadedStockToken = 0
    @State private var deferredShelfScrollTask: Task<Void, Never>?

    private var selectedStock: CuratedFilmStock? {
        CuratedFilmCatalog.stock(for: viewModel.params.filmLUT.selectedPresetID)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Machined Top Plate Header: Camera-Back Loaded Film Memo Window + Metering Histogram
            VStack(spacing: 8) {
                LoadedFilmWindow(
                    stock: selectedStock,
                    settings: settings,
                    reduceMotion: reduceMotion,
                    onTap: {
                        var didResetFilter = false
                        if let activeID = viewModel.params.filmLUT.selectedPresetID,
                           !isStockVisibleInCurrentFilter(activeID) {
                            viewModel.filmShelfFilter = .all
                            didResetFilter = true
                        }
                        if activeStage != .emulsion {
                            withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                                activeStage = .emulsion
                            }
                            BlixFeedback.shared.dialDetent()
                        } else {
                            if !didResetFilter {
                                revealLoadedStockToken &+= 1
                            }
                            BlixFeedback.shared.dialDetent()
                        }
                    }
                )

                HistogramView(
                    data: viewModel.histogram,
                    settings: settings,
                    isShadowOverlayOn: viewModel.showShadowClipping,
                    isHighlightOverlayOn: viewModel.showHighlightClipping,
                    onToggleShadowOverlay: { viewModel.toggleShadowClipping() },
                    onToggleHighlightOverlay: { viewModel.toggleHighlightClipping() },
                    onHoverShadow: { viewModel.peekShadowClipping = $0 },
                    onHoverHighlight: { viewModel.peekHighlightClipping = $0 }
                )
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .blixTopPlate()

            // 5-Stage Mechanical Mode Dial (§2.6)
            ModeDial(
                selection: $activeStage,
                items: DarkroomStage.allCases.map { stage in
                    ModeDialItem(
                        id: stage,
                        title: stage.title(settings: settings),
                        systemImage: stage.icon
                    )
                },
                style: .inspector
            )
            .accessibilityLabel(settings.t(.modeDialInspectorLabel))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(BlixTheme.panelBg)
            .overlay(alignment: .bottom) {
                BlixHairline()
            }

            if activeStage == .emulsion {
                emulsionStage
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        switch activeStage {
                        case .emulsion:
                            EmptyView()
                        case .tone:
                            toneStage
                        case .color:
                            colorStage
                        case .optics:
                            opticsStage
                        case .easel:
                            easelStage
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
        }
        .frame(width: 308)
        .background(BlixTheme.panelBg)
    }

    // MARK: - Stage 1: Film Canister Shelf

    private var groupedStocks: [(brand: String, stocks: [CuratedFilmStock])] {
        viewModel.groupedVisibleFilmStocks
    }

    private func isStockVisibleInCurrentFilter(_ stockID: String) -> Bool {
        groupedStocks.contains { group in
            group.stocks.contains { $0.id == stockID }
        }
    }

    private func selectStockFromShelf(_ stock: CuratedFilmStock?) {
        if stock?.id != viewModel.params.filmLUT.selectedPresetID {
            isDirectShelfSelection = true
        }
        viewModel.selectStock(stock)
    }

    private func scrollShelfToActiveStock(
        using scrollProxy: ScrollViewProxy,
        anchor: UnitPoint?,
        animated: Bool,
        fallbackToTop: Bool
    ) {
        let activeID = viewModel.params.filmLUT.selectedPresetID
        let targetID: String
        let resolvedAnchor: UnitPoint?

        if let activeID {
            if isStockVisibleInCurrentFilter(activeID) {
                targetID = activeID
                resolvedAnchor = anchor
            } else if fallbackToTop {
                targetID = Self.rawShelfID
                resolvedAnchor = .top
            } else {
                return
            }
        } else {
            targetID = Self.rawShelfID
            resolvedAnchor = .top
        }

        if animated {
            withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                scrollProxy.scrollTo(targetID, anchor: resolvedAnchor)
            }
        } else {
            scrollProxy.scrollTo(targetID, anchor: resolvedAnchor)
        }
    }

    private var emulsionStage: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Secondary Shelf Filter (quiet ivory underline — zero vermilion)
            BlixUnderlineTabs(
                selection: $viewModel.filmShelfFilter,
                options: [
                    BlixSegmentOption(value: FilmShelfFilter.all, title: settings.t(.haldCategoryAll)),
                    BlixSegmentOption(value: FilmShelfFilter.favorites, title: "★ \(settings.t(.favoritesFilter))"),
                    BlixSegmentOption(value: FilmShelfFilter.color, title: settings.t(.haldCategoryColor)),
                    BlixSegmentOption(value: FilmShelfFilter.bw, title: settings.t(.haldCategoryBW))
                ],
                indicatorColor: BlixTheme.paperIvory.opacity(0.80),
                expandToFill: true,
                compact: true
            )
            .padding(.horizontal, 12)
            .padding(.top, 2)
            .background(alignment: .bottom) {
                BlixHairline()
            }

            // Single Full-Height Film Canister Index List (zero per-stock prose below list per HANDBOOK §4)
            // Use eager VStack (70 lightweight text rows) instead of LazyVStack over uneven brand VStacks
            // (39pt..972pt) so NSScrollView has exact constant content height, linear 1:1 scrollbar tracking,
            // and deterministic ScrollViewReader.scrollTo across all brands.
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 6) {
                            FilmBoxCard(
                                code: "RAW",
                                title: settings.t(.naturalRAW),
                                accent: BlixTheme.silverInk,
                                isMonochrome: false,
                                isSelected: viewModel.params.filmLUT.selectedPresetID == nil,
                                isFavorite: nil,
                                onSelect: { selectStockFromShelf(nil) },
                                onToggleFavorite: nil
                            )
                            BlixHairline()
                        }
                        .padding(.top, 10)
                        .id(Self.rawShelfID)

                        ForEach(groupedStocks, id: \.brand) { group in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .center, spacing: 8) {
                                    Text(group.brand)
                                        .blixEngraving(size: 10, tracking: 0.5, uppercase: true)
                                        .foregroundStyle(BlixTheme.warmStone)
                                        .fixedSize()
                                    if group.brand == "Blix" {
                                        BlixMicroBadge(text: settings.t(.blixBuiltInBadge))
                                            .fixedSize()
                                    }
                                    BlixHairline()
                                }
                                .padding(.top, 2)
                                .padding(.bottom, 4)

                                ForEach(group.stocks) { stock in
                                    let isBW = stock.category == .blackAndWhite
                                    let cardAccent = isBW ? Color(white: 0.78) : BlixTheme.brandAccentColor(for: stock.brand)
                                    FilmBoxCard(
                                        code: stock.code,
                                        title: stock.name,
                                        accent: cardAccent,
                                        isMonochrome: isBW,
                                        tag: stockTag(for: stock),
                                        bwTag: settings.t(.stockTagBW),
                                        isSelected: viewModel.params.filmLUT.selectedPresetID == stock.id,
                                        isFavorite: settings.favoriteStockIDs.contains(stock.id),
                                        onSelect: { selectStockFromShelf(stock) },
                                        onToggleFavorite: { settings.toggleFavorite(stock.id) }
                                    )
                                    .id(stock.id)
                                }
                            }
                            .padding(.bottom, group.brand == "Blix" ? 4 : 0)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }
                .frame(maxHeight: .infinity)
                .onAppear {
                    scrollShelfToActiveStock(
                        using: scrollProxy,
                        anchor: .center,
                        animated: false,
                        fallbackToTop: true
                    )
                }
                .onDisappear {
                    deferredShelfScrollTask?.cancel()
                    deferredShelfScrollTask = nil
                    isDirectShelfSelection = false
                }
                .onChange(of: viewModel.filmShelfFilter) { _, _ in
                    deferredShelfScrollTask?.cancel()
                    deferredShelfScrollTask = nil
                    scrollShelfToActiveStock(
                        using: scrollProxy,
                        anchor: .center,
                        animated: false,
                        fallbackToTop: true
                    )
                }
                .onChange(of: revealLoadedStockToken) { _, _ in
                    deferredShelfScrollTask?.cancel()
                    deferredShelfScrollTask = nil
                    scrollShelfToActiveStock(
                        using: scrollProxy,
                        anchor: .center,
                        animated: true,
                        fallbackToTop: true
                    )
                }
                .onChange(
                    of: ShelfSelectionSignature(
                        itemURL: viewModel.selectedItemURL,
                        presetID: viewModel.params.filmLUT.selectedPresetID
                    )
                ) { oldSig, newSig in
                    guard oldSig.presetID != newSig.presetID else { return }
                    deferredShelfScrollTask?.cancel()
                    deferredShelfScrollTask = nil

                    if oldSig.itemURL != newSig.itemURL {
                        isDirectShelfSelection = false
                        scrollShelfToActiveStock(
                            using: scrollProxy,
                            anchor: .center,
                            animated: true,
                            fallbackToTop: false
                        )
                    } else if isDirectShelfSelection {
                        isDirectShelfSelection = false
                        // Do not yank the list on mouse click; only reveal minimally after layout
                        // if the pinned bottom strength bay just appeared over the clicked row.
                        deferredShelfScrollTask = Task { @MainActor in
                            await Task.yield()
                            guard !Task.isCancelled else { return }
                            scrollShelfToActiveStock(
                                using: scrollProxy,
                                anchor: nil,
                                animated: true,
                                fallbackToTop: false
                            )
                            deferredShelfScrollTask = nil
                        }
                    } else {
                        // Keyboard ↑/↓, undo/redo, or reset: smoothly keep selection visible without center-jump.
                        scrollShelfToActiveStock(
                            using: scrollProxy,
                            anchor: nil,
                            animated: true,
                            fallbackToTop: false
                        )
                    }
                }
            }

            // Pinned Bottom Emulsion Strength & Film Recipe Reset Bay
            if let stock = selectedStock {
                let showStrength = viewModel.activeLUT != nil && stock.category != .blackAndWhite
                let showReset = viewModel.hasModifiedStockRecipe
                if showStrength || showReset {
                    BlixHairline()

                    VStack(alignment: .leading, spacing: 10) {
                        if showStrength {
                            BlixSlider(
                                title: settings.t(.developerStrength),
                                value: $viewModel.params.filmLUT.intensity,
                                range: 0...1,
                                defaultValue: 1.0,
                                format: "%.0f%%",
                                multiplier: 100,
                                icon: "drop.halffull",
                                visual: .standard,
                                onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                            )
                        }

                        if showReset {
                            HStack {
                                Spacer()
                                BlixPillButton(
                                    settings.t(.resetStockRecipe),
                                    icon: "arrow.counterclockwise",
                                    style: .ghost,
                                    compact: true
                                ) {
                                    viewModel.resetToActiveStockRecipe()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .background(BlixTheme.panelBg)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - Stage 2: Tone (Exposure, Latitude, Fade & Tone Curve)

    private var isToneModified: Bool {
        abs(viewModel.params.exposure) > 0.001
            || abs(viewModel.params.contrast) > 0.001
            || abs(viewModel.params.highlights) > 0.001
            || abs(viewModel.params.shadows) > 0.001
            || abs(viewModel.params.scannerTone) > 0.001
            || abs(viewModel.params.fade) > 0.001
            || viewModel.params.curves != .default
    }

    private var toneStage: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlixBenchSection(title: settings.t(.exposureAndLatitudeSection), showTopHairline: false) {
                BlixPillButton(
                    settings.t(.reset),
                    style: .ghost,
                    isDisabled: !isToneModified,
                    compact: true
                ) {
                    viewModel.resetTone()
                }
            } content: {
                BlixSlider(
                    title: settings.t(.exposure),
                    value: $viewModel.params.exposure,
                    range: -4...4,
                    defaultValue: 0,
                    format: "%+.2f EV",
                    icon: "plusminus.circle",
                    visual: .exposureDial,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )
                BlixSlider(
                    title: settings.t(.contrast),
                    value: $viewModel.params.contrast,
                    range: -1...1,
                    defaultValue: 0,
                    format: "%+.2f",
                    icon: "circle.lefthalf.filled",
                    visual: .contrast,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )
                BlixSlider(
                    title: settings.t(.highlights),
                    value: $viewModel.params.highlights,
                    range: -1...1,
                    defaultValue: 0,
                    format: "%+.2f",
                    icon: "sun.max",
                    visual: .highlights,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )
                BlixSlider(
                    title: settings.t(.shadows),
                    value: $viewModel.params.shadows,
                    range: -1...1,
                    defaultValue: 0,
                    format: "%+.2f",
                    icon: "circle.bottomhalf.filled",
                    visual: .shadows,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )

                BlixHairline()
                    .padding(.vertical, 2)

                BlixSlider(
                    title: settings.t(.scannerTone),
                    value: $viewModel.params.scannerTone,
                    range: 0...1,
                    defaultValue: 0,
                    format: "%.0f%%",
                    multiplier: 100,
                    icon: "aqi.low",
                    visual: .shadowLift,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )
                BlixSlider(
                    title: settings.t(.filmFade),
                    value: $viewModel.params.fade,
                    range: 0...1,
                    defaultValue: 0,
                    format: "%.0f%%",
                    multiplier: 100,
                    icon: "smoke",
                    visual: .filmFade,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )
            }

            BlixBenchSection(title: settings.t(.toneCurves), showTopHairline: true) {
                CurveEditorView(
                    curves: $viewModel.params.curves,
                    settings: settings,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) },
                    onDiscreteEdit: { viewModel.recordDiscreteEditUndoCheckpoint() }
                )
            }
        }
    }

    // MARK: - Stage 3: Color (CMY / White Balance, Saturation & Split Toning)

    private var isColorModified: Bool {
        viewModel.params.colorBalanceMode != .cmy
            || abs(viewModel.params.filterC) > 0.001
            || abs(viewModel.params.filterM) > 0.001
            || abs(viewModel.params.filterY) > 0.001
            || abs(viewModel.params.temperature) > 0.001
            || abs(viewModel.params.tint) > 0.001
            || abs(viewModel.params.saturation) > 0.001
            || viewModel.params.splitToning != SplitToning()
    }

    private var colorBalanceModeBinding: Binding<ColorBalanceMode> {
        Binding(
            get: { viewModel.params.colorBalanceMode },
            set: { viewModel.setColorBalanceMode($0) }
        )
    }

    private var colorStage: some View {
        let defaultSplit = SplitToning()

        return VStack(alignment: .leading, spacing: 0) {
            BlixBenchSection(title: settings.t(.colorBalanceSection), showTopHairline: false) {
                BlixPillButton(
                    settings.t(.reset),
                    style: .ghost,
                    isDisabled: !isColorModified,
                    compact: true
                ) {
                    viewModel.resetColor()
                }
            } content: {
                BlixSegmentedControl(
                    selection: colorBalanceModeBinding,
                    options: [
                        BlixSegmentOption(value: ColorBalanceMode.cmy, title: settings.t(.colorBalanceModeCMY)),
                        BlixSegmentOption(value: ColorBalanceMode.tempTint, title: settings.t(.colorBalanceModeTempTint))
                    ],
                    accentColor: BlixTheme.paperIvory,
                    compact: true
                )

                if viewModel.params.colorBalanceMode == .cmy {
                    BlixSlider(
                        title: settings.t(.filterC),
                        value: $viewModel.params.filterC,
                        range: -1...1,
                        defaultValue: 0,
                        format: "%+.0f CC",
                        multiplier: 100,
                        accentColor: Color(red: 0.25, green: 0.78, blue: 0.88),
                        negativeAccentColor: Color(red: 0.92, green: 0.34, blue: 0.32),
                        onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                    )
                    BlixSlider(
                        title: settings.t(.filterM),
                        value: $viewModel.params.filterM,
                        range: -1...1,
                        defaultValue: 0,
                        format: "%+.0f CC",
                        multiplier: 100,
                        accentColor: Color(red: 0.88, green: 0.36, blue: 0.74),
                        negativeAccentColor: Color(red: 0.34, green: 0.82, blue: 0.48),
                        onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                    )
                    BlixSlider(
                        title: settings.t(.filterY),
                        value: $viewModel.params.filterY,
                        range: -1...1,
                        defaultValue: 0,
                        format: "%+.0f CC",
                        multiplier: 100,
                        accentColor: Color(red: 0.94, green: 0.80, blue: 0.24),
                        negativeAccentColor: Color(red: 0.34, green: 0.56, blue: 0.94),
                        onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                    )
                } else {
                    BlixSlider(
                        title: settings.t(.temperature),
                        value: $viewModel.params.temperature,
                        range: -1...1,
                        defaultValue: 0,
                        format: "%+.2f",
                        accentColor: Color(red: 0.95, green: 0.74, blue: 0.28),
                        negativeAccentColor: Color(red: 0.38, green: 0.64, blue: 0.96),
                        icon: "thermometer.medium",
                        onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                    )
                    BlixSlider(
                        title: settings.t(.tint),
                        value: $viewModel.params.tint,
                        range: -1...1,
                        defaultValue: 0,
                        format: "%+.2f",
                        accentColor: Color(red: 0.88, green: 0.36, blue: 0.74),
                        negativeAccentColor: Color(red: 0.34, green: 0.82, blue: 0.48),
                        icon: "drop",
                        onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                    )
                }

                BlixHairline()
                    .padding(.vertical, 2)

                BlixSlider(
                    title: settings.t(.saturation),
                    value: $viewModel.params.saturation,
                    range: -1...1,
                    defaultValue: 0,
                    format: "%+.2f",
                    icon: "dial.low",
                    visual: .saturation,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )
            }

            BlixBenchSection(title: settings.t(.splitToning), showTopHairline: true) {
                let shadowTintCol = Color(hue: Double(viewModel.params.splitToning.shadowHue), saturation: 0.74, brightness: 0.86)
                let highlightTintCol = Color(hue: Double(viewModel.params.splitToning.highlightHue), saturation: 0.74, brightness: 0.86)
                VStack(alignment: .leading, spacing: 10) {
                    subSectionHeader(settings.t(.shadowTint))
                    BlixHueSlider(
                        title: settings.t(.hue),
                        hue: $viewModel.params.splitToning.shadowHue,
                        defaultHue: defaultSplit.shadowHue,
                        onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                    )
                    BlixSlider(
                        title: settings.t(.saturation),
                        value: $viewModel.params.splitToning.shadowSaturation,
                        range: 0...1,
                        defaultValue: 0,
                        format: "%.0f%%",
                        multiplier: 100,
                        visual: .emulsion(shadowTintCol),
                        onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                    )

                    BlixHairline()
                        .padding(.vertical, 2)

                    subSectionHeader(settings.t(.highlightTint))
                    BlixHueSlider(
                        title: settings.t(.hue),
                        hue: $viewModel.params.splitToning.highlightHue,
                        defaultHue: defaultSplit.highlightHue,
                        onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                    )
                    BlixSlider(
                        title: settings.t(.saturation),
                        value: $viewModel.params.splitToning.highlightSaturation,
                        range: 0...1,
                        defaultValue: 0,
                        format: "%.0f%%",
                        multiplier: 100,
                        visual: .emulsion(highlightTintCol),
                        onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                    )

                    BlixSlider(
                        title: settings.t(.balance),
                        value: $viewModel.params.splitToning.balance,
                        range: -1...1,
                        defaultValue: 0,
                        format: "%+.2f",
                        visual: .microContrast,
                        onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                    )
                    .padding(.top, 4)
                }
            }
        }
    }

    // MARK: - Stage 4: Optics (Lens Aberration, Halation, Silver Diffusion & ASA Film Grain Dial)

    private var isOpticsModified: Bool {
        let recipe = viewModel.activeStockRecipe
        if abs(viewModel.params.lensCharacter - recipe.lensCharacter) > 0.001 { return true }
        if abs(viewModel.params.vignette - recipe.vignette) > 0.001 { return true }
        if abs(viewModel.params.silverDiffusion - recipe.silverDiffusion) > 0.001 { return true }
        if abs(viewModel.params.mist - recipe.mist) > 0.001 { return true }
        let halationBothOff = viewModel.params.halation.intensity < 1e-3 && recipe.halation.intensity < 1e-3
        if !halationBothOff && viewModel.params.halation != recipe.halation { return true }
        let grainBothOff = viewModel.params.grain.profile == .none && recipe.grain.profile == .none
        if !grainBothOff && viewModel.params.grain != recipe.grain { return true }
        return false
    }

    private var halationModeBinding: Binding<HalationMode> {
        Binding(
            get: { viewModel.params.halation.mode },
            set: { viewModel.setHalationMode($0) }
        )
    }

    private var grainDialStopBinding: Binding<GrainDialStop> {
        Binding(
            get: { GrainDialStop(profile: viewModel.params.grain.profile) },
            set: { newStop in
                viewModel.selectGrainTier(newStop.tier, recordUndo: false)
            }
        )
    }

    private var opticsStage: some View {
        let recipe = viewModel.activeStockRecipe
        let isBWStock = viewModel.isActiveStockBW
        let grainDefaults = viewModel.activeGrainDefaults
        let activeGrainTier = GrainISOTier(profile: viewModel.params.grain.profile)
        let isGrainCustomized = viewModel.isGrainTextureCustomized
        let isHalationCustomized =
            abs(viewModel.params.halation.threshold - recipe.halation.threshold) > 0.001
            || abs(viewModel.params.halation.radius - recipe.halation.radius) > 0.001
            || viewModel.params.halation.mode != recipe.halation.mode

        let grainDialOptions = GrainDialStop.allCases.map { stop in
            BlixDetentOption(
                value: stop,
                label: stop.label(isBWStock: isBWStock, offLabel: settings.t(.grainDialOff)),
                accessibilityLabel: stop.accessibilityLabel(isBWStock: isBWStock, settings: settings)
            )
        }

        return VStack(alignment: .leading, spacing: 0) {
            BlixBenchSection(title: settings.t(.lensAndGlowSection), showTopHairline: false) {
                BlixPillButton(
                    settings.t(.reset),
                    style: .ghost,
                    isDisabled: !isOpticsModified,
                    compact: true
                ) {
                    viewModel.resetOptics()
                }
            } content: {
                BlixSlider(
                    title: settings.t(.lensCharacter),
                    value: $viewModel.params.lensCharacter,
                    range: 0...1,
                    defaultValue: recipe.lensCharacter,
                    format: "%.0f%%",
                    multiplier: 100,
                    icon: "camera.aperture",
                    visual: .lensVignette,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )
                BlixSlider(
                    title: settings.t(.vignette),
                    value: $viewModel.params.vignette,
                    range: 0...1,
                    defaultValue: recipe.vignette,
                    format: "%.0f%%",
                    multiplier: 100,
                    icon: "circle.dashed",
                    visual: .lensVignette,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )

                BlixSlider(
                    title: settings.t(.halationAmount),
                    value: $viewModel.params.halation.intensity,
                    range: 0...1,
                    defaultValue: recipe.halation.intensity,
                    format: "%.0f%%",
                    multiplier: 100,
                    icon: "sparkle",
                    visual: .halation,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )
                if viewModel.params.halation.intensity > 0.001 {
                    VStack(alignment: .leading, spacing: 10) {
                        if !isBWStock {
                            BlixSegmentedControl(
                                selection: halationModeBinding,
                                options: [
                                    BlixSegmentOption(value: HalationMode.halation, title: settings.t(.halationModeClassic)),
                                    BlixSegmentOption(value: HalationMode.bloom, title: settings.t(.halationModeBloom))
                                ],
                                accentColor: BlixTheme.paperIvory,
                                compact: true
                            )
                        }
                        BlixSlider(
                            title: settings.t(.halationThreshold),
                            value: $viewModel.params.halation.threshold,
                            range: 0.5...0.98,
                            defaultValue: recipe.halation.threshold,
                            format: "%.0f%%",
                            multiplier: 100,
                            visual: .halation,
                            onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                        )
                        BlixSlider(
                            title: settings.t(.halationRadius),
                            value: $viewModel.params.halation.radius,
                            range: 0.5...3.0,
                            defaultValue: recipe.halation.radius,
                            format: "%.2fx",
                            visual: .halation,
                            onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                        )
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 10)
                    .padding(.vertical, 10)
                    .background(
                        BlixTheme.recessBg,
                        in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    )
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(isHalationCustomized ? BlixTheme.paperIvory.opacity(0.65) : BlixTheme.strongBorder)
                            .frame(width: 2)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                            .stroke(BlixTheme.hairline, lineWidth: 0.75)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                }

                BlixSlider(
                    title: settings.t(.blackMist),
                    value: $viewModel.params.mist,
                    range: 0...1,
                    defaultValue: recipe.mist,
                    format: "%.0f%%",
                    multiplier: 100,
                    icon: "sun.haze",
                    visual: .blackMist,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )

                BlixHairline()
                    .padding(.vertical, 2)

                BlixSlider(
                    title: settings.t(.silverDiffusion),
                    value: $viewModel.params.silverDiffusion,
                    range: 0...1,
                    defaultValue: recipe.silverDiffusion,
                    format: "%.0f%%",
                    multiplier: 100,
                    icon: "aqi.medium",
                    visual: .microContrast,
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )
            }

            // §2.2 ASA Grain Detent Dial Section
            BlixBenchSection(title: settings.t(.silverGrain), showTopHairline: true) {
                if isGrainCustomized {
                    Button {
                        viewModel.selectGrainTier(activeGrainTier)
                        BlixFeedback.shared.dialDetent()
                    } label: {
                        BlixMicroBadge(
                            text: settings.t(.grainCustom),
                            foreground: BlixTheme.paperIvory,
                            background: BlixTheme.elevatedBg,
                            border: BlixTheme.strongBorder
                        )
                    }
                    .buttonStyle(.plain)
                    .blixCursor(.pointingHand)
                    .help(settings.t(.reset))
                } else {
                    let grainLabel = grainSummaryLabel(tier: activeGrainTier, isBWStock: isBWStock)
                    Group {
                        if grainLabel.containsCJK {
                            Text(grainLabel)
                                .font(BlixType.caption.weight(.medium))
                                .monospacedDigit()
                        } else {
                            Text(grainLabel)
                                .blixEngraving(size: 10, tracking: 0.35)
                        }
                    }
                    .foregroundStyle(
                        viewModel.params.grain.profile == .none
                            ? BlixTheme.warmStone
                            : BlixTheme.silverInk
                    )
                }
            } content: {
                BlixDetentDial(
                    selection: grainDialStopBinding,
                    options: grainDialOptions,
                    isMonochrome: isBWStock,
                    accentColor: BlixTheme.paperIvory,
                    accessibilityTitle: settings.t(.grainDialAccessibility),
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )

                if viewModel.params.grain.profile != .none {
                    BlixSlider(
                        title: settings.t(.grainAmount),
                        value: $viewModel.params.grain.intensity,
                        range: 0...1,
                        defaultValue: grainDefaults.intensity,
                        format: "%.0f%%",
                        multiplier: 100,
                        icon: "circle.dotted",
                        visual: .silverGrain,
                        onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                    )

                    Button {
                        withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                            isGrainFineTuneExpanded.toggle()
                        }
                        BlixFeedback.shared.dialDetent()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(BlixType.caption.weight(.semibold))
                                .foregroundStyle(
                                    isHoveringGrainFineTune
                                        ? BlixTheme.paperIvory
                                        : BlixTheme.warmStone
                                )
                                .rotationEffect(.degrees(isGrainFineTuneExpanded ? 90 : 0))

                            Text(settings.t(.grainFineTune))
                                .font(BlixType.bodySmall.weight(.medium))
                                .foregroundStyle(
                                    isGrainFineTuneExpanded || isHoveringGrainFineTune
                                        ? BlixTheme.paperIvory
                                        : BlixTheme.warmStone
                                )

                            if !isGrainFineTuneExpanded && isGrainCustomized {
                                Circle()
                                    .fill(BlixTheme.paperIvory)
                                    .frame(width: 4, height: 4)
                            }

                            Spacer()
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .blixCursor(.pointingHand)
                    .onHover { hovering in
                        isHoveringGrainFineTune = hovering
                    }

                    if isGrainFineTuneExpanded {
                        VStack(alignment: .leading, spacing: 10) {
                            BlixSlider(
                                title: settings.t(.grainSize),
                                value: $viewModel.params.grain.size,
                                range: 0.5...3.0,
                                defaultValue: grainDefaults.size,
                                format: "%.2fx",
                                visual: .silverGrain,
                                onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                            )
                            BlixSlider(
                                title: settings.t(.grainRoughness),
                                value: $viewModel.params.grain.roughness,
                                range: 0...1,
                                defaultValue: grainDefaults.roughness,
                                format: "%.0f%%",
                                multiplier: 100,
                                visual: .silverGrain,
                                onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                            )
                            if !isBWStock && !viewModel.params.grain.profile.isMonochrome {
                                BlixSlider(
                                    title: settings.t(.grainChroma),
                                    value: $viewModel.params.grain.chromaAmount,
                                    range: 0...1,
                                    defaultValue: grainDefaults.chromaAmount,
                                    format: "%.0f%%",
                                    multiplier: 100,
                                    visual: .saturation,
                                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                                )
                            }
                        }
                        .padding(.leading, 12)
                        .padding(.trailing, 10)
                        .padding(.vertical, 10)
                        .background(
                            BlixTheme.recessBg,
                            in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                        )
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(isGrainCustomized ? BlixTheme.paperIvory.opacity(0.65) : BlixTheme.strongBorder)
                                .frame(width: 2)
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                                .stroke(BlixTheme.hairline, lineWidth: 0.75)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                        .transition(.opacity)
                    }
                }
            }
        }
    }

    // MARK: - Stage 5: Easel (Crop, Rotate & Aspect Ratio Detent Dial)

    private var isGeometryModified: Bool {
        viewModel.params.geometry != GeometrySettings() || viewModel.isCropping
    }

    private var aspectRatioDialBinding: Binding<CropAspectRatio> {
        Binding(
            get: { viewModel.params.geometry.aspectRatio },
            set: { newRatio in
                viewModel.applyAspectRatio(newRatio, recordUndo: false)
            }
        )
    }

    private var aspectRatioDialOptions: [BlixDetentOption<CropAspectRatio>] {
        var ratios: [CropAspectRatio] = [
            .original,
            .free,
            .ratio3x2,
            .ratio4x3,
            .ratio4x5,
            .ratio1x1,
            .ratio16x9
        ]
        if case .custom = viewModel.params.geometry.aspectRatio,
           !ratios.contains(viewModel.params.geometry.aspectRatio) {
            ratios.append(viewModel.params.geometry.aspectRatio)
        }
        return ratios.map { ratio in
            BlixDetentOption(
                value: ratio,
                label: shortAspectDialLabel(ratio),
                accessibilityLabel: formatLabel(ratio)
            )
        }
    }

    private var easelStage: some View {
        BlixBenchSection(title: settings.t(.stageEasel), showTopHairline: false) {
            HStack(spacing: 8) {
                BlixPillButton(
                    settings.t(.rotateCCW),
                    icon: "rotate.left",
                    style: .subtle,
                    compact: true
                ) {
                    viewModel.rotate90(clockwise: false)
                }
                .frame(maxWidth: .infinity)

                BlixPillButton(
                    settings.t(.rotateCW),
                    icon: "rotate.right",
                    style: .subtle,
                    compact: true
                ) {
                    viewModel.rotate90(clockwise: true)
                }
                .frame(maxWidth: .infinity)
            }

            BlixSlider(
                title: settings.t(.straighten),
                value: $viewModel.params.geometry.straightenDegrees,
                range: -45...45,
                defaultValue: 0,
                format: "%+.1f°",
                icon: "level",
                visual: .straightenDial,
                onEditingChanged: { editing in
                    viewModel.isStraightening = editing
                    viewModel.recordContinuousEditChanged(editing)
                }
            )

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(settings.t(.filmFormat))
                        .font(BlixType.body)
                        .foregroundStyle(BlixTheme.silverInk)
                    Spacer()
                    Button {
                        showAspectRatioPopover.toggle()
                    } label: {
                        BlixMenuLabel(
                            title: formatLabel(viewModel.params.geometry.aspectRatio),
                            isActive: viewModel.params.geometry.aspectRatio != .original
                        )
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showAspectRatioPopover, arrowEdge: .bottom) {
                        AspectRatioPopoverView(
                            viewModel: viewModel,
                            settings: settings,
                            formatLabel: formatLabel,
                            onDismiss: { showAspectRatioPopover = false }
                        )
                    }
                }

                // §2.2 Reused BlixDetentDial for built-in crop aspect ratios (neutral ivory needle for Red Dot restraint)
                BlixDetentDial(
                    selection: aspectRatioDialBinding,
                    options: aspectRatioDialOptions,
                    accentColor: BlixTheme.paperIvory,
                    indicatorColor: BlixTheme.paperIvory,
                    accessibilityTitle: settings.t(.filmFormat),
                    onEditingChanged: { viewModel.recordContinuousEditChanged($0) }
                )
            }

            HStack(spacing: 8) {
                // Restrained ivory active pill (never vermilion — sole Red Dot CTA stays ShutterButton)
                BlixPillButton(
                    viewModel.isCropping ? settings.t(.doneCrop) : settings.t(.cropFrame),
                    icon: "crop",
                    style: .subtle,
                    isActive: viewModel.isCropping,
                    compact: true
                ) {
                    if viewModel.isCropping {
                        viewModel.commitCrop()
                    } else {
                        viewModel.isCropping = true
                    }
                }
                .help(viewModel.isCropping ? settings.t(.doneCropHint) : settings.t(.cropFrame))

                Spacer()

                BlixPillButton(
                    settings.t(.reset),
                    style: .ghost,
                    isDisabled: !isGeometryModified,
                    compact: true
                ) {
                    viewModel.resetGeometry()
                }
            }
        }
    }

    // MARK: - Localized Labels

    @ViewBuilder
    private func subSectionHeader(_ title: String) -> some View {
        Group {
            if title.containsCJK {
                Text(title)
                    .font(BlixType.caption.weight(.semibold))
            } else {
                Text(title)
                    .blixEngraving(size: 10, tracking: 0.4, uppercase: true)
            }
        }
        .foregroundStyle(BlixTheme.warmStone)
    }

    private func grainSummaryLabel(tier: GrainISOTier?, isBWStock: Bool) -> String {
        guard let tier else { return settings.t(.grainNone) }
        switch tier {
        case .iso100: return settings.t(isBWStock ? .grainMono100 : .grainFine100)
        case .iso200: return settings.t(.grainWarm200)
        case .iso400: return settings.t(isBWStock ? .grainMono400 : .grainClassic400)
        case .iso800: return settings.t(.grainCoarse800)
        case .iso1600: return settings.t(isBWStock ? .grainMono1600 : .grainNight1600)
        }
    }

    private func stockTag(for stock: CuratedFilmStock) -> String? {
        switch stock.id {
        case "blixNeutral100": return settings.t(.stockTagNeutral)
        case "blixPrint200": return settings.t(.stockTagPrint)
        case "blixSlide50": return settings.t(.stockTagSlide)
        case "kodakFunSaver800": return settings.t(.stockTagDisposable)
        default:
            return stock.process == .cinemaNegative ? settings.t(.stockTagCinema) : nil
        }
    }

    private func shortAspectDialLabel(_ ratio: CropAspectRatio) -> String {
        switch ratio {
        case .original: return settings.t(.aspectOriginal)
        case .free: return settings.t(.aspectFree)
        case .ratio3x2: return "3:2"
        case .ratio4x3: return "4:3"
        case .ratio1x1: return "1:1"
        case .ratio4x5: return "4:5"
        case .ratio16x9: return "16:9"
        case .custom(let custom): return custom.displayLabel
        }
    }

    private func formatLabel(_ ratio: CropAspectRatio) -> String {
        switch ratio {
        case .original: return settings.t(.aspectOriginal)
        case .free: return settings.t(.aspectFree)
        case .ratio3x2: return settings.t(.aspect3x2)
        case .ratio4x3: return settings.t(.aspect4x3)
        case .ratio1x1: return settings.t(.aspect1x1)
        case .ratio4x5: return settings.t(.aspect4x5)
        case .ratio16x9: return settings.t(.aspect16x9)
        case .custom(let custom): return custom.displayLabel
        }
    }
}

// MARK: - Camera-Back Film Reminder Window (§3.5 LoadedFilmWindow)

private struct LoadedFilmWindow: View {
    let stock: CuratedFilmStock?
    @ObservedObject var settings: AppSettings
    let reduceMotion: Bool
    let onTap: () -> Void

    private var activeAccent: Color {
        guard let stock else { return BlixTheme.mutedStone.opacity(0.65) }
        return stock.category == .blackAndWhite
            ? Color(white: 0.78)
            : BlixTheme.brandAccentColor(for: stock.brand)
    }

    private var tabTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .move(edge: .bottom).combined(with: .opacity),
            removal: .move(edge: .top).combined(with: .opacity)
        )
    }

    var body: some View {
        Button(action: onTap) {
            ZStack {
                // Recessed camera-back memo slot frame
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .fill(BlixTheme.recessBg)

                // Film box end-cap tucked into the reminder window
                HStack(alignment: .center, spacing: 8) {
                    // 3pt left brand color stripe
                    Rectangle()
                        .fill(activeAccent)
                        .frame(width: 3)

                    if let stock {
                        Text(stock.code)
                            .blixEngraving(size: 10, tracking: 0.35, uppercase: true)
                            .foregroundStyle(BlixTheme.paperIvory)
                            .padding(.horizontal, 5)
                            .frame(height: 18, alignment: .center)
                            .background(BlixTheme.elevatedBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                            .overlay(
                                RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                    .stroke(BlixTheme.subtleBorder, lineWidth: 0.5)
                            )
                            .fixedSize()

                        Text(stock.name)
                            .font(BlixType.body.weight(.semibold))
                            .foregroundStyle(BlixTheme.paperIvory)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text(stock.brand)
                            .blixEngraving(size: 10, tracking: 0.4, uppercase: true)
                            .foregroundStyle(BlixTheme.warmStone)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.trailing, 8)
                    } else {
                        Text("RAW")
                            .blixEngraving(size: 10, tracking: 0.4, uppercase: true)
                            .foregroundStyle(BlixTheme.warmStone)
                            .padding(.horizontal, 5)
                            .frame(height: 18, alignment: .center)
                            .background(BlixTheme.cardBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                            .overlay(
                                RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                    .stroke(BlixTheme.hairline, lineWidth: 0.5)
                            )
                            .fixedSize()

                        Text(settings.t(.naturalRAW))
                            .font(BlixType.bodySmall.weight(.medium))
                            .foregroundStyle(BlixTheme.warmStone)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Image(systemName: "film")
                            .font(BlixType.caption)
                            .foregroundStyle(BlixTheme.mutedStone)
                            .padding(.trailing, 8)
                    }
                }
                .id(stock?.id ?? "__RAW__")
                .transition(tabTransition)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .frame(height: 32)
            .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.black.opacity(0.45))
                    .frame(height: 1)
                    .padding(.horizontal, 1)
                    .allowsHitTesting(false)
            }
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .stroke(stock != nil ? BlixTheme.strongBorder : BlixTheme.subtleBorder, lineWidth: 0.75)
                    .allowsHitTesting(false)
            )
            .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        }
        .buttonStyle(.plain)
        .blixCursor(.pointingHand)
        .animation(BlixMotion.resolve(BlixMotion.lever, reduceMotion: reduceMotion), value: stock?.id ?? "__RAW__")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(settings.t(.loadedFilmWindowLabel))
        .accessibilityValue(stock?.name ?? settings.t(.loadedFilmEmptyLabel))
    }
}

// MARK: - Aspect Ratio Popover (Built-in + Add/Delete Custom Ratios)

private struct AspectRatioPopoverView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings
    let formatLabel: (CropAspectRatio) -> String
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAddingCustom = false
    @State private var widthText = ""
    @State private var heightText = ""
    @State private var errorMessage: String?
    @State private var isHoveringAddRow = false
    @FocusState private var focusedField: AddField?

    private enum AddField: Hashable {
        case width
        case height
    }

    private let modeRatios: [CropAspectRatio] = [.original, .free]
    private let standardRatios: [CropAspectRatio] = [.ratio3x2, .ratio4x3, .ratio4x5, .ratio1x1, .ratio16x9]

    private var canAttemptSubmit: Bool {
        !widthText.trimmingCharacters(in: .whitespaces).isEmpty
            && !heightText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(modeRatios) { ratio in
                AspectRatioOptionRow(
                    title: formatLabel(ratio),
                    isSelected: viewModel.params.geometry.aspectRatio == ratio,
                    isMonospaced: false,
                    onSelect: {
                        viewModel.applyAspectRatio(ratio)
                        BlixFeedback.shared.dialDetent()
                        onDismiss()
                    }
                )
            }

            popoverDivider

            ForEach(standardRatios) { ratio in
                AspectRatioOptionRow(
                    title: formatLabel(ratio),
                    isSelected: viewModel.params.geometry.aspectRatio == ratio,
                    isMonospaced: false,
                    onSelect: {
                        viewModel.applyAspectRatio(ratio)
                        BlixFeedback.shared.dialDetent()
                        onDismiss()
                    }
                )
            }

            if !settings.customAspectRatios.isEmpty {
                popoverDivider

                let customHeader = settings.t(.customAspectSection)
                Group {
                    if customHeader.containsCJK {
                        Text(customHeader)
                            .font(BlixType.caption.weight(.semibold))
                    } else {
                        Text(customHeader)
                            .blixEngraving(size: 10, tracking: 0.4, uppercase: true)
                    }
                }
                .foregroundStyle(BlixTheme.warmStone)
                .padding(.horizontal, 8)
                .padding(.top, 2)
                .padding(.bottom, 2)

                if settings.customAspectRatios.count > 6 {
                    ScrollView {
                        customRatiosList
                    }
                    .frame(maxHeight: 168)
                } else {
                    customRatiosList
                }
            }

            popoverDivider

            if isAddingCustom {
                addCustomForm
            } else {
                Button {
                    withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                        isAddingCustom = true
                        errorMessage = nil
                    }
                    DispatchQueue.main.async {
                        focusedField = .width
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(BlixType.caption.weight(.semibold))
                            .foregroundStyle(BlixTheme.paperIvory)
                        Text(settings.t(.addCustomAspect))
                            .font(BlixType.bodySmall.weight(.medium))
                            .foregroundStyle(isHoveringAddRow ? BlixTheme.paperIvory : BlixTheme.silverInk)
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        isHoveringAddRow ? BlixTheme.hoverFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                }
                .buttonStyle(.plain)
                .blixCursor(.pointingHand)
                .onHover { hovering in
                    withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                        isHoveringAddRow = hovering
                    }
                }
            }
        }
        .padding(8)
        .frame(width: 232)
        .background(BlixTheme.cardBg)
        .preferredColorScheme(.dark)
    }

    private var customRatiosList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(settings.customAspectRatios) { custom in
                let ratio = CropAspectRatio.custom(custom)
                AspectRatioOptionRow(
                    title: custom.displayLabel,
                    isSelected: viewModel.params.geometry.aspectRatio == ratio,
                    isMonospaced: true,
                    deleteHelp: settings.t(.deleteCustomAspectHelp),
                    onSelect: {
                        viewModel.applyAspectRatio(ratio)
                        BlixFeedback.shared.dialDetent()
                        onDismiss()
                    },
                    onDelete: {
                        withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                            settings.removeCustomAspectRatio(custom)
                        }
                        BlixFeedback.shared.dialDetent()
                    }
                )
            }
        }
    }

    private var addCustomForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                ratioNumberField(
                    placeholder: settings.t(.aspectWidthPlaceholder),
                    text: $widthText,
                    field: .width
                )
                .onSubmit {
                    if heightText.trimmingCharacters(in: .whitespaces).isEmpty {
                        focusedField = .height
                    } else {
                        submitCustomRatio()
                    }
                }
                .onChange(of: widthText) { _, newValue in
                    errorMessage = nil
                    splitCombinedInputIfNeeded(newValue)
                }

                Text(":")
                    .blixEngraving(size: 12, tracking: 0)
                    .foregroundStyle(BlixTheme.warmStone)

                ratioNumberField(
                    placeholder: settings.t(.aspectHeightPlaceholder),
                    text: $heightText,
                    field: .height
                )
                .onSubmit {
                    submitCustomRatio()
                }
                .onChange(of: heightText) { _, _ in
                    errorMessage = nil
                }

                BlixPillButton(
                    settings.t(.addAction),
                    style: .subtle,
                    isActive: canAttemptSubmit,
                    isDisabled: !canAttemptSubmit,
                    compact: true
                ) {
                    submitCustomRatio()
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(BlixType.caption.weight(.medium))
                    .foregroundStyle(BlixTheme.safelightCrimson)
                    .padding(.horizontal, 2)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
    }

    private func ratioNumberField(placeholder: String, text: Binding<String>, field: AddField) -> some View {
        let isFocused = focusedField == field
        let hasText = !text.wrappedValue.isEmpty
        return TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(BlixType.engraving(size: 11))
            .offset(y: (hasText || !placeholder.containsCJK) ? BlixType.mechanicalOpticalOffset(for: 11.5) : 0)
            .multilineTextAlignment(.center)
            .foregroundStyle(BlixTheme.paperIvory)
            .padding(.horizontal, 6)
            .frame(height: 24)
            .frame(maxWidth: .infinity)
            .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .stroke(
                        isFocused ? BlixTheme.strongBorder : BlixTheme.subtleBorder,
                        lineWidth: isFocused ? 1.0 : 0.75
                    )
            )
            .focused($focusedField, equals: field)
    }

    private var popoverDivider: some View {
        BlixHairline()
            .padding(.vertical, 4)
    }

    private func parsePositiveNumber(_ raw: String) -> Double? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "。", with: ".")
            .replacingOccurrences(of: ",", with: ".")
        return Double(normalized)
    }

    private func splitCombinedInputIfNeeded(_ input: String) {
        let separators = CharacterSet(charactersIn: ":：/xX×")
        let parts = input.components(separatedBy: separators)
        guard parts.count == 2 else { return }
        let left = parts[0].trimmingCharacters(in: .whitespaces)
        let right = parts[1].trimmingCharacters(in: .whitespaces)
        guard !left.isEmpty else { return }
        widthText = left
        if !right.isEmpty {
            heightText = right
        }
        focusedField = .height
    }

    private func submitCustomRatio() {
        guard let w = parsePositiveNumber(widthText),
              let h = parsePositiveNumber(heightText) else {
            errorMessage = settings.t(.customAspectInvalid)
            return
        }
        switch settings.addCustomAspectRatio(width: w, height: h) {
        case .added(let custom):
            widthText = ""
            heightText = ""
            errorMessage = nil
            isAddingCustom = false
            viewModel.applyAspectRatio(.custom(custom))
            BlixFeedback.shared.dialDetent()
            onDismiss()
        case .invalidInput:
            errorMessage = settings.t(.customAspectInvalid)
        case .outOfRange:
            errorMessage = settings.t(.customAspectOutOfRange)
        case .alreadyExists:
            errorMessage = settings.t(.customAspectDuplicate)
        }
    }
}

private struct AspectRatioOptionRow: View {
    let title: String
    let isSelected: Bool
    let isMonospaced: Bool
    var deleteHelp: String = ""
    let onSelect: () -> Void
    var onDelete: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isRowHovered = false
    @State private var isDeleteHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            Button(action: onSelect) {
                HStack(alignment: .center, spacing: 6) {
                    Group {
                        if isMonospaced {
                            Text(title)
                                .blixEngraving(size: 11, tracking: 0.3)
                        } else {
                            Text(title)
                                .font(BlixType.bodySmall.weight(isSelected ? .semibold : .medium))
                        }
                    }
                    .foregroundStyle(isSelected || isRowHovered ? BlixTheme.paperIvory : BlixTheme.silverInk)
                    .lineLimit(1)

                    Spacer(minLength: 4)

                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(BlixType.caption.weight(.semibold))
                            .foregroundStyle(BlixTheme.paperIvory)
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, onDelete == nil ? 8 : 4)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .blixCursor(.pointingHand)

            if let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .font(BlixType.caption.weight(.semibold))
                        .foregroundStyle(
                            isDeleteHovered
                                ? BlixTheme.safelightCrimson
                                : BlixTheme.warmStone.opacity(isRowHovered ? 0.85 : 0.42)
                        )
                        .frame(width: 20, height: 20)
                        .background(
                            isDeleteHovered ? BlixTheme.safelightCrimson.opacity(0.16) : Color.clear,
                            in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .blixCursor(.pointingHand)
                .help(deleteHelp)
                .padding(.trailing, 4)
                .onHover { hovering in
                    withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                        isDeleteHovered = hovering
                    }
                }
            }
        }
        .background(
            isSelected
                ? BlixTheme.elevatedBg
                : (isRowHovered ? BlixTheme.hoverFill : Color.clear),
            in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
        )
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(isSelected ? BlixTheme.strongBorder : Color.clear, lineWidth: 0.75)
        )
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isRowHovered = hovering
            }
        }
    }
}

// MARK: - Film Canister End-Cap Shelf Row (§3.5)

private struct FilmBoxCard: View {
    let code: String
    let title: String
    let accent: Color
    let isMonochrome: Bool
    var tag: String? = nil
    var bwTag: String = ""
    let isSelected: Bool
    let isFavorite: Bool?
    let onSelect: () -> Void
    let onToggleFavorite: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private var badgeText: String? {
        if let tag, !tag.isEmpty {
            return tag
        }
        if isMonochrome, !bwTag.isEmpty {
            return bwTag
        }
        return nil
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Button(action: onSelect) {
                HStack(alignment: .center, spacing: 8) {
                    // Film Canister End-Cap: 3pt vertical brand stripe + optically centered Courier-Bold code
                    HStack(alignment: .center, spacing: 0) {
                        Rectangle()
                            .fill(accent.opacity(isSelected || isHovering ? 1.0 : 0.85))
                            .frame(width: 3)

                        Text(code)
                            .blixEngraving(size: 10, tracking: 0.35, uppercase: true)
                            .foregroundStyle(isSelected ? BlixTheme.paperIvory : BlixTheme.silverInk)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .padding(.horizontal, 4)
                            .frame(width: 55, height: 22, alignment: .center)
                            .background(isSelected ? BlixTheme.cardBg : BlixTheme.recessBg)
                    }
                    .frame(width: 58, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                            .stroke(
                                isSelected ? BlixTheme.strongBorder : BlixTheme.subtleBorder,
                                lineWidth: 0.75
                            )
                    )

                    Text(title)
                        .font(BlixType.body.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(
                            isSelected
                                ? BlixTheme.paperIvory
                                : (isHovering ? BlixTheme.paperIvory.opacity(0.92) : BlixTheme.silverInk)
                        )
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if let badgeText {
                        Group {
                            if badgeText.containsCJK {
                                Text(badgeText)
                                    .font(BlixType.caption.weight(.medium))
                            } else {
                                Text(badgeText)
                                    .blixEngraving(size: 10, tracking: 0.3)
                            }
                        }
                        .foregroundStyle(isSelected ? BlixTheme.paperIvory : BlixTheme.warmStone)
                        .padding(.horizontal, 5)
                        .frame(height: 18, alignment: .center)
                        .background(
                            isSelected ? BlixTheme.cardBg : BlixTheme.recessBg,
                            in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                .stroke(isSelected ? BlixTheme.subtleBorder : BlixTheme.hairline, lineWidth: 0.5)
                        )
                        .fixedSize()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .blixCursor(.pointingHand)

            if let fav = isFavorite, let toggleFav = onToggleFavorite {
                Button(action: toggleFav) {
                    Image(systemName: fav ? "star.fill" : "star")
                        .font(BlixType.caption)
                        .foregroundStyle(
                            fav
                                ? BlixTheme.rebateInk
                                : BlixTheme.mutedStone.opacity(isHovering ? 0.85 : 0.35)
                        )
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .blixCursor(.pointingHand)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .fill(
                    isSelected
                        ? BlixTheme.elevatedBg
                        : (isHovering ? BlixTheme.hoverFill : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(isSelected ? BlixTheme.strongBorder : Color.clear, lineWidth: 0.75)
        )
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isHovering = hovering
            }
        }
    }
}
