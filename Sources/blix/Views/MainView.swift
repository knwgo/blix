import SwiftUI
import AppKit
import UniformTypeIdentifiers
import BlixCore

struct MainView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isDarkroomFocused: Bool

    @State private var isDropTargeted = false
    @State private var welcomeEntered = false
    @State private var isWindowFullScreen = false
    @State private var windowWidth: CGFloat = 1440
    @State private var showDarkroomFilterPopover = false

    // Crisp darkroom shutter transition state (dip to #0A0A0A obsidian -> atomic swap -> reveal)
    @State private var displayedWorkspaceMode: WorkspaceMode = .contactSheet
    @State private var shutterVeilOpacity: Double = 0.0
    @State private var workspaceSwitchTask: Task<Void, Never>?
    @State private var darkroomKeyUpMonitor: Any?

    private var isTightSpacingWidth: Bool {
        windowWidth < 1200
    }

    private var isCompactIconOnlyWidth: Bool {
        windowWidth < 960
    }

    private var isCurrentEventKeyRepeat: Bool {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
        return event.isARepeat
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                topBar

                BlixHairline()

                ZStack {
                    if viewModel.rolls.isEmpty && viewModel.libraryItems.isEmpty && viewModel.metadata == nil {
                        emptyStateView
                    } else if displayedWorkspaceMode == .contactSheet {
                        ContactSheetView(
                            viewModel: viewModel,
                            settings: settings
                        )
                    } else {
                        darkroomWorkspace
                    }

                    // Always-mounted obsidian shutter veil: zero view-insertion hitch & zero crossfade ghosting
                    BlixTheme.obsidianBg
                        .opacity(shutterVeilOpacity)
                        .allowsHitTesting(false)
                }
            }

            if viewModel.showShortcutsPopover {
                BlixShortcutsOverlay(
                    viewModel: viewModel,
                    settings: settings,
                    onDismiss: {
                        withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                            viewModel.showShortcutsPopover = false
                        }
                    }
                )
                .transition(.opacity)
                .zIndex(50)
            }
        }
        .animation(
            BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion),
            value: viewModel.showShortcutsPopover
        )
        .background(BlixTheme.obsidianBg)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        if abs(windowWidth - geo.size.width) > 0.5 {
                            windowWidth = geo.size.width
                        }
                    }
                    .onChange(of: geo.size.width) { _, newWidth in
                        if abs(windowWidth - newWidth) > 0.5 {
                            windowWidth = newWidth
                        }
                    }
            }
        )
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            if displayedWorkspaceMode != viewModel.workspaceMode {
                displayedWorkspaceMode = viewModel.workspaceMode
            }
        }
        .onDisappear {
            workspaceSwitchTask?.cancel()
            workspaceSwitchTask = nil
        }
        .onChange(of: viewModel.workspaceMode) { oldMode, newMode in
            viewModel.showShortcutsPopover = false
            if newMode != .darkroom {
                showDarkroomFilterPopover = false
            }
            handleWorkspaceModeTransition(from: oldMode, to: newMode)
        }
        .onChange(of: viewModel.activeRollID) { _, _ in
            showDarkroomFilterPopover = false
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            let group = DispatchGroup()
            var urls: [URL] = []
            let lock = NSLock()

            for provider in providers {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url = url {
                        lock.lock()
                        urls.append(url)
                        lock.unlock()
                    }
                    group.leave()
                }
            }

            group.notify(queue: .main) {
                viewModel.handleDroppedURLs(urls)
            }
            return true
        }
        .sheet(isPresented: $viewModel.showExportSheet) {
            ExportSheetView(viewModel: viewModel, settings: settings)
        }
        .sheet(isPresented: $viewModel.showRejectReviewSheet) {
            RejectReviewSheet(viewModel: viewModel, settings: settings)
        }
        .alert(settings.t(.notice), isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button(settings.t(.ok), role: .cancel) {
                viewModel.errorMessage = nil
            }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .frame(minWidth: 1080, minHeight: 720)
    }

    private static let appIconImage: NSImage? = AppResources.appIconImage()

    private func handleWorkspaceModeTransition(from oldMode: WorkspaceMode, to newMode: WorkspaceMode) {
        workspaceSwitchTask?.cancel()
        workspaceSwitchTask = nil

        let isEmptyWorkspace = viewModel.rolls.isEmpty && viewModel.libraryItems.isEmpty && viewModel.metadata == nil

        // Reduce Motion or empty library: instant zero-ghosting cut
        if reduceMotion || isEmptyWorkspace {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                displayedWorkspaceMode = newMode
                shutterVeilOpacity = 0.0
            }
            performPostSwapCleanup(for: newMode)
            return
        }

        // User reversed direction before the shutter finished closing: simply lift the shutter back up
        if displayedWorkspaceMode == newMode {
            withAnimation(BlixMotion.shutterOpen) {
                shutterVeilOpacity = 0.0
            }
            return
        }

        // Phase 1: Crisp 60ms darkroom shutter close to pure #0A0A0A obsidian
        withAnimation(BlixMotion.shutterClose) {
            shutterVeilOpacity = 1.0
        }

        workspaceSwitchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard !Task.isCancelled else { return }

            // Atomic view swap behind opaque obsidian shutter (zero crossfade, zero double-exposure ghosting)
            var swapTx = Transaction()
            swapTx.disablesAnimations = true
            withTransaction(swapTx) {
                displayedWorkspaceMode = newMode
            }
            performPostSwapCleanup(for: newMode)

            // Brief single-beat settle (~24ms) so MetalCanvasView / Inspector / Filmstrip commit their first frame
            try? await Task.sleep(nanoseconds: 24_000_000)
            guard !Task.isCancelled else { return }

            // Phase 2: Crisp 90ms ease-out shutter reveal
            withAnimation(BlixMotion.shutterOpen) {
                shutterVeilOpacity = 0.0
            }
            workspaceSwitchTask = nil
        }
    }

    private func performPostSwapCleanup(for activeMode: WorkspaceMode) {
        if activeMode == .darkroom {
            viewModel.cleanupAfterLeavingLightTableView()
        } else {
            viewModel.cleanupAfterLeavingDarkroomView()
        }
    }

    // MARK: - Unified Titlebar & Darkroom Chrome (§3.1)

    private var workspaceModeBinding: Binding<WorkspaceMode> {
        Binding(
            get: { viewModel.workspaceMode },
            set: { newMode in
                if newMode == .darkroom {
                    viewModel.enterDarkroom()
                } else {
                    viewModel.workspaceMode = newMode
                }
            }
        )
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: isTightSpacingWidth ? 8 : 12) {
            // Top-Plate Nameplate: preserved canister mark + engraved uppercase BLIX
            HStack(alignment: .center, spacing: 7) {
                if let icon = Self.appIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 18, height: 18)
                } else {
                    BlixIconView(icon: .stageFilm, size: 15)
                        .foregroundStyle(BlixTheme.silverInk)
                }
                Text("BLIX")
                    .blixEngraving(size: 12, tracking: 2.5, uppercase: true)
                    .foregroundStyle(BlixTheme.silverInk)
            }

            if !viewModel.libraryItems.isEmpty {
                BlixHairline(axis: .vertical)
                    .frame(height: 14)

                ModeDial(
                    selection: workspaceModeBinding,
                    items: [
                        ModeDialItem(
                            id: WorkspaceMode.contactSheet,
                            title: settings.t(.contactSheet),
                            icon: .lightTable
                        ),
                        ModeDialItem(
                            id: WorkspaceMode.darkroom,
                            title: settings.t(.darkroom),
                            icon: .darkroom
                        )
                    ],
                    compactIconOnly: isCompactIconOnlyWidth,
                    style: .topBar
                )
                .accessibilityLabel(settings.t(.modeDialWorkspaceLabel))

                // Darkroom-only Roll Progress & Filter Hub (completely removed in Light Table to avoid duplication)
                if viewModel.workspaceMode == .darkroom {
                    let activeRoll = viewModel.activeRoll
                    let rollTitle = activeRoll?.title ?? settings.t(.darkroom)
                    let isOffline = activeRoll.map { !$0.isAvailable } ?? false
                    let breakdown = viewModel.darkroomRollBreakdown
                    let matchedCount = viewModel.darkroomMatchedItems.count
                    let rollSummary = activeRoll.flatMap { viewModel.rollSummary(for: $0.id) }
                    let tooltip = activeRoll.map { viewModel.rollProgressTooltip(for: $0, summary: rollSummary) }
                        ?? settings.t(.darkroomFilterTooltip)

                    DarkroomRollFilterCapsule(
                        title: rollTitle,
                        isOffline: isOffline,
                        availableCount: breakdown.available,
                        matchedCount: matchedCount,
                        printedCount: breakdown.printed,
                        editedPendingCount: breakdown.editedPending,
                        filter: viewModel.darkroomFilter,
                        isPopoverPresented: showDarkroomFilterPopover,
                        isTightWidth: isTightSpacingWidth,
                        isUltraCompactWidth: isCompactIconOnlyWidth,
                        tooltip: tooltip,
                        settings: settings,
                        onTogglePopover: {
                            showDarkroomFilterPopover.toggle()
                        },
                        onClearFilter: {
                            viewModel.resetDarkroomFilter()
                        }
                    )
                    .popover(isPresented: $showDarkroomFilterPopover, arrowEdge: .bottom) {
                        DarkroomFilterPopover(
                            viewModel: viewModel,
                            settings: settings,
                            rollTitle: rollTitle,
                            isOffline: isOffline
                        )
                    }
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: isTightSpacingWidth ? 6 : 8) {
                if viewModel.workspaceMode == .darkroom && viewModel.metadata != nil {
                    HStack(spacing: 4) {
                        BlixPillButton(
                            nil,
                            icon: .undo,
                            style: .ghost,
                            isDisabled: !viewModel.canUndoDarkroomEdit,
                            compact: true
                        ) {
                            viewModel.undoDarkroomEdit()
                        }
                        .help(settings.t(.undoDarkroomTooltip))
                        .accessibilityLabel(settings.t(.undoAction))

                        BlixPillButton(
                            nil,
                            icon: .redo,
                            style: .ghost,
                            isDisabled: !viewModel.canRedoDarkroomEdit,
                            compact: true
                        ) {
                            viewModel.redoDarkroomEdit()
                        }
                        .help(settings.t(.redoDarkroomTooltip))
                        .accessibilityLabel(settings.t(.redoAction))
                    }

                    BlixHairline(axis: .vertical)
                        .frame(height: 14)

                    BlixPillButton(
                        isCompactIconOnlyWidth ? nil : (viewModel.showBefore ? settings.t(.before) : settings.t(.after)),
                        icon: .beforeAfter,
                        style: .subtle,
                        isActive: viewModel.showBefore,
                        compact: true
                    ) {
                        viewModel.showBefore.toggle()
                    }
                    .help("\(settings.t(.before)) / \(settings.t(.after)) (\\)")

                    BlixPillButton(
                        isCompactIconOnlyWidth ? nil : settings.t(.reset),
                        icon: .reset,
                        style: .ghost,
                        compact: true
                    ) {
                        viewModel.resetAll()
                    }
                    .help(settings.t(.reset))

                    BlixHairline(axis: .vertical)
                        .frame(height: 14)
                }

                if !viewModel.libraryItems.isEmpty {
                    BlixPillButton(
                        nil,
                        icon: .shortcuts,
                        style: .ghost,
                        isActive: viewModel.showShortcutsPopover,
                        compact: true,
                        showActiveDot: false
                    ) {
                        withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                            viewModel.showShortcutsPopover.toggle()
                        }
                    }
                    .help(settings.t(.shortcutsHelpTooltip))
                    .accessibilityLabel(settings.t(.shortcutsOverlayTitle))
                }

                BlixPillButton(
                    nil,
                    icon: .settings,
                    style: .ghost,
                    compact: true
                ) {
                    viewModel.openSettingsWindow()
                }
                .help(settings.t(.settings))
                .accessibilityLabel(settings.t(.settings))
            }
        }
        .padding(.leading, isWindowFullScreen ? 16 : 78)
        .padding(.trailing, 14)
        .frame(height: BlixTheme.topBarHeight)
        .background(
            WindowTitlebarInteractionView(onFullScreenChange: { isFS in
                if isWindowFullScreen != isFS {
                    isWindowFullScreen = isFS
                }
            })
        )
        .blixTopPlate()
    }

    // MARK: - Darkroom Workspace (P0-2 Zero Layout Shift + EaselFrame + Stage 4 Handoff)

    private var darkroomWorkspace: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ZStack {
                        BlixTheme.obsidianBg

                        EaselFrame(isCropping: viewModel.isCropping) {
                            ZStack {
                                MetalCanvasView(
                                    texture: viewModel.displayTexture,
                                    renderEngine: viewModel.renderEngine,
                                    isLinearSource: viewModel.isDisplayingLinearFallback,
                                    useWideGamutP3: settings.darkroomCanvasGamut == .displayP3,
                                    showShadowClipping: viewModel.effectiveShowShadowClipping,
                                    showHighlightClipping: viewModel.effectiveShowHighlightClipping,
                                    clippingThresholds: viewModel.activeClippingThresholds,
                                    zoomScale: $viewModel.zoomScale,
                                    panOffset: $viewModel.panOffset,
                                    isInteractive: !viewModel.isCropping,
                                    isLoupeActive: viewModel.isOpticalLoupeActive,
                                    loupeMagnification: viewModel.loupeMagnification,
                                    onLoupeMagnificationStep: { up in
                                        viewModel.stepLoupeMagnification(up: up)
                                    },
                                    onNavigatePhoto: { next in
                                        viewModel.stepFrame(direction: next ? 1 : -1, isKeyRepeat: isCurrentEventKeyRepeat)
                                    },
                                    onNavigateStock: { next in
                                        if next {
                                            viewModel.selectNextStock()
                                        } else {
                                            viewModel.selectPreviousStock()
                                        }
                                    },
                                    renderVersion: viewModel.renderVersion,
                                    frameSwitchEvent: viewModel.lastFrameSwitch,
                                    onStepFrame: { dir, isRepeat in
                                        viewModel.stepFrame(direction: dir, isKeyRepeat: isRepeat)
                                    },
                                    onEndRapidBrowse: {
                                        viewModel.endRapidBrowseIfNeeded()
                                    },
                                    isScrubPreviewActive: viewModel.darkroomScrubPreviewImage != nil
                                )

                                // Instant fast scrub preview while rapid browsing or cold linear RAW decode is in flight
                                if !viewModel.isCropping, let scrubImage = viewModel.darkroomScrubPreviewImage {
                                    ZStack {
                                        BlixTheme.obsidianBg
                                        Image(nsImage: scrubImage)
                                            .resizable()
                                            .interpolation(.high)
                                            .aspectRatio(contentMode: .fit)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    }
                                    .allowsHitTesting(false)
                                }

                                if viewModel.isCropping, let proxy = viewModel.proxyTexture {
                                    CropOverlayView(
                                        cropRect: $viewModel.draftCrop,
                                        aspectRatio: viewModel.params.geometry.aspectRatio,
                                        rotationSteps90: viewModel.params.geometry.rotationSteps90,
                                        sourceWidth: proxy.width,
                                        sourceHeight: proxy.height,
                                        isStraightening: viewModel.isStraightening,
                                        straightenDegrees: viewModel.params.geometry.straightenDegrees,
                                        onCommit: { viewModel.commitCrop() },
                                        onCancel: { viewModel.cancelCrop() }
                                    )
                                } else if viewModel.isStraightening, let tex = viewModel.displayTexture {
                                    StraightenGridOverlay(
                                        textureWidth: tex.width,
                                        textureHeight: tex.height,
                                        degrees: viewModel.params.geometry.straightenDegrees
                                    )
                                }
                            }
                        }
                        .padding(12)

                        if viewModel.isLoading {
                            loadingOverlay
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if viewModel.darkroomFilter.isActive && viewModel.darkroomMatchedItems.isEmpty {
                        BlixHairline()
                        darkroomEmptyFilterStrip
                    } else if settings.showFilmstrip && (viewModel.darkroomItems.count > 1 || (viewModel.darkroomFilter.isActive && !viewModel.darkroomItems.isEmpty)) {
                        BlixHairline()
                        FilmstripView(viewModel: viewModel, settings: settings, workspaceMode: .darkroom)
                    }
                }

                BlixHairline(axis: .vertical)

                InspectorView(viewModel: viewModel, settings: settings)
            }

            BlixHairline()

            darkroomBottomStatusBar
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isDarkroomFocused)
        .onKeyPress(.leftArrow) {
            guard !viewModel.isCropping else { return .ignored }
            viewModel.stepFrame(direction: -1, isKeyRepeat: isCurrentEventKeyRepeat)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            guard !viewModel.isCropping else { return .ignored }
            viewModel.stepFrame(direction: 1, isKeyRepeat: isCurrentEventKeyRepeat)
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard !viewModel.isCropping else { return .ignored }
            viewModel.selectPreviousStock()
            return .handled
        }
        .onKeyPress(.downArrow) {
            guard !viewModel.isCropping else { return .ignored }
            viewModel.selectNextStock()
            return .handled
        }
        .onKeyPress(.escape) {
            if showDarkroomFilterPopover {
                showDarkroomFilterPopover = false
                return .handled
            }
            if viewModel.showShortcutsPopover {
                viewModel.showShortcutsPopover = false
                return .handled
            }
            return .ignored
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "?")) { _ in
            guard !(NSApp.keyWindow?.firstResponder is NSTextView) else { return .ignored }
            withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                viewModel.showShortcutsPopover.toggle()
            }
            return .handled
        }
        .onAppear {
            installDarkroomKeyUpMonitor()
            acquireDarkroomInitialFocus()
        }
        .onDisappear {
            isDarkroomFocused = false
            removeDarkroomKeyUpMonitor()
            if viewModel.workspaceMode != .darkroom {
                viewModel.cleanupAfterLeavingDarkroomView()
            }
        }
    }

    private func acquireDarkroomInitialFocus() {
        let applyFocus = {
            guard viewModel.workspaceMode == .darkroom,
                  !viewModel.isCropping,
                  !viewModel.showExportSheet,
                  !viewModel.showRejectReviewSheet,
                  !(NSApp.keyWindow?.firstResponder is NSTextView) else {
                return
            }
            isDarkroomFocused = true
        }
        applyFocus()
        DispatchQueue.main.async {
            applyFocus()
        }
    }

    private func installDarkroomKeyUpMonitor() {
        guard darkroomKeyUpMonitor == nil else { return }
        let vm = viewModel
        darkroomKeyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { event in
            if event.keyCode == 123 || event.keyCode == 124 {
                MainActor.assumeIsolated {
                    if vm.workspaceMode == .darkroom {
                        vm.endRapidBrowseIfNeeded()
                    }
                }
            }
            return event
        }
    }

    private func removeDarkroomKeyUpMonitor() {
        if let monitor = darkroomKeyUpMonitor {
            NSEvent.removeMonitor(monitor)
            darkroomKeyUpMonitor = nil
        }
        viewModel.endRapidBrowseIfNeeded()
    }

    // MARK: - Darkroom Empty Filter Strip

    private var darkroomEmptyFilterStrip: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(BlixTheme.safelightCrimson)
                .frame(width: 5.5, height: 5.5)

            Text(settings.t(.darkroomFilterEmpty))
                .font(BlixType.bodySmall)
                .foregroundStyle(BlixTheme.silverInk)
                .lineLimit(1)

            Spacer(minLength: 8)

            BlixPillButton(
                settings.t(.resetFiltersBtn),
                icon: .reset,
                style: .subtle,
                compact: true
            ) {
                viewModel.resetDarkroomFilter()
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(BlixTheme.panelBg)
    }

    // MARK: - Darkroom Bottom Status Bar (Fixed Height, Lens-Barrel Engraving, Sole Vermilion ShutterButton)

    private func formattedDarkroomEXIF(_ meta: RAWMetadata, barWidth: CGFloat) -> String {
        guard barWidth < 1200 else {
            return meta.summaryLine
        }
        var parts: [String] = []
        if let model = meta.cameraModel { parts.append(model) }
        if let fl = meta.focalLength { parts.append("\(Int(fl.rounded()))mm") }
        if let ap = meta.aperture { parts.append(String(format: "f/%.1f", ap)) }
        if let ss = meta.formattedShutterSpeed { parts.append(ss) }
        if let iso = meta.iso { parts.append("ISO \(iso)") }
        if barWidth >= 1120 || parts.isEmpty {
            parts.append("\(meta.width)×\(meta.height)")
        }
        return parts.joined(separator: " · ")
    }

    private var darkroomBottomStatusBar: some View {
        GeometryReader { geo in
            let barWidth = geo.size.width
            let isTightBottomBar = barWidth < 1200
            let clusterSpacing: CGFloat = isTightBottomBar ? 6 : 10

            HStack(alignment: .center, spacing: clusterSpacing) {
                if let meta = viewModel.activeDarkroomMetadata {
                    HStack(alignment: .center, spacing: 6) {
                        BlixIconView(icon: .cameraBody, size: 12)
                            .foregroundStyle(BlixTheme.mutedStone)
                        Text(formattedDarkroomEXIF(meta, barWidth: barWidth))
                            .blixEngraving(size: 10, tracking: 0.35)
                            .foregroundStyle(BlixTheme.warmStone)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .layoutPriority(0)
                }

                Spacer(minLength: 8)

                HStack(alignment: .center, spacing: clusterSpacing) {
                    if let item = viewModel.selectedLibraryItem {
                        if viewModel.activeDarkroomMetadata != nil {
                            BlixHairline(axis: .vertical)
                                .frame(height: 14)
                        }

                        HStack(alignment: .center, spacing: isTightBottomBar ? 4 : 6) {
                            HStack(alignment: .center, spacing: 3) {
                                DarkroomFlagIconButton(
                                    idleIcon: .pick,
                                    activeIcon: .pickFilled,
                                    isActive: item.flag == .picked,
                                    activeColor: BlixTheme.pickEmerald,
                                    helpText: settings.t(.pickAction),
                                    accessibilityLabel: settings.t(.pickAction)
                                ) {
                                    viewModel.setFlag(item.flag == .picked ? .unflagged : .picked)
                                }

                                DarkroomFlagIconButton(
                                    idleIcon: .reject,
                                    activeIcon: .rejectFilled,
                                    isActive: item.flag == .rejected,
                                    activeColor: BlixTheme.safelightCrimson,
                                    helpText: settings.t(.rejectAction),
                                    accessibilityLabel: settings.t(.rejectAction)
                                ) {
                                    viewModel.setFlag(item.flag == .rejected ? .unflagged : .rejected)
                                }
                            }

                            DarkroomStarRatingControl(
                                rating: item.rating,
                                starWidth: isTightBottomBar ? 16 : 18
                            ) { newRating in
                                viewModel.setRating(newRating)
                            }
                        }
                    }

                    if let lut = viewModel.activeLUT {
                        if viewModel.selectedLibraryItem != nil {
                            BlixHairline(axis: .vertical)
                                .frame(height: 14)
                        }

                        MaxWidthHuggingLayout(maxWidth: isTightBottomBar ? 136 : 188) {
                            HStack(alignment: .center, spacing: 5) {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(BlixTheme.silverInk.opacity(0.75))
                                    .frame(width: 4, height: 4)
                                Group {
                                    if lut.title.containsCJK {
                                        Text(lut.title)
                                            .font(BlixType.caption.weight(.semibold))
                                    } else {
                                        Text(lut.title)
                                            .blixEngraving(size: 10, tracking: 0.4)
                                    }
                                }
                                .foregroundStyle(BlixTheme.paperIvory)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            }
                            .frame(minHeight: 16, alignment: .leading)
                        }
                    }

                    if viewModel.activeDarkroomMetadata != nil || viewModel.metadata != nil {
                        BlixHairline(axis: .vertical)
                            .frame(height: 14)

                        inlineZoomControls

                        BlixHairline(axis: .vertical)
                            .frame(height: 14)

                        // Sole vermilion element in Darkroom
                        ShutterButton(
                            title: settings.t(.printAction),
                            icon: .printFiber,
                            sound: .shutterRelease,
                            isDisabled: viewModel.metadata == nil,
                            compact: true
                        ) {
                            viewModel.showExportSheet = true
                        }
                        .help(settings.t(.shutterPrintTooltip))
                    }
                }
                .layoutPriority(1)
            }
            .padding(.horizontal, 14)
            .frame(width: barWidth, height: 36)
        }
        .frame(height: 36)
        .blixTopPlate()
    }

    // MARK: - Empty State (§3.9 Open Empty 35mm Film Camera Back)

    private var emptyStateView: some View {
        ZStack {
            BlixTheme.obsidianBg

            focusingScreenPerimeter
                .padding(32)
                .allowsHitTesting(false)

            if isDropTargeted {
                RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                    .stroke(BlixTheme.paperIvory.opacity(0.45), lineWidth: 1)
                    .padding(20)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 0) {
                Spacer(minLength: 32)

                VStack(spacing: 20) {
                    VStack(spacing: 12) {
                        EmptyCameraBackDiagram(isDropTargeted: isDropTargeted)
                            .frame(width: 268, height: 136)

                        let chamberBadge = settings.t(.emptyCameraBackBadge)
                        Group {
                            if chamberBadge.containsCJK {
                                Text(chamberBadge)
                                    .font(BlixType.caption.weight(.semibold))
                                    .tracking(0.8)
                            } else {
                                Text(chamberBadge)
                                    .blixEngraving(size: 10, tracking: 0.9)
                            }
                        }
                        .foregroundStyle(isDropTargeted ? BlixTheme.paperBright : BlixTheme.warmStone)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                        .overlay(
                            RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                .stroke(isDropTargeted ? BlixTheme.strongBorder : BlixTheme.subtleBorder, lineWidth: 0.75)
                        )
                    }

                    VStack(spacing: 8) {
                        Text(isDropTargeted ? settings.t(.emptyDropActiveTitle) : settings.t(.emptyTitle))
                            .font(BlixType.display)
                            .foregroundStyle(isDropTargeted ? BlixTheme.paperBright : BlixTheme.paperIvory)
                            .multilineTextAlignment(.center)
                            .contentTransition(.opacity)

                        Text(settings.t(.emptyCameraBackSubtitle))
                            .font(BlixType.body)
                            .foregroundStyle(BlixTheme.warmStone)
                            .multilineTextAlignment(.center)
                            .lineSpacing(4)
                            .frame(maxWidth: 460)
                    }

                    HStack(spacing: 12) {
                        ShutterButton(
                            title: settings.t(.emptyLoadFirstRollBtn),
                            icon: .folderAdd,
                            shortcutHint: "⇧⌘O",
                            sound: .leverWind
                        ) {
                            viewModel.openFolderDialog()
                        }

                        BlixPillButton(
                            settings.t(.openSingleRAWBtn),
                            icon: .photoPlaceholder,
                            style: .subtle
                        ) {
                            BlixFeedback.shared.play(.loupeClick)
                            viewModel.openRAWFilesDialog()
                        }
                    }
                    .padding(.top, 4)
                }
                .opacity(welcomeEntered ? 1.0 : 0.0)
                .offset(y: welcomeEntered ? 0 : (reduceMotion ? 0 : 8))
                .animation(BlixMotion.resolve(.easeOut(duration: 0.36), reduceMotion: reduceMotion), value: welcomeEntered)

                Spacer(minLength: 32)

                HStack(spacing: 10) {
                    Rectangle()
                        .fill(BlixTheme.mutedStone.opacity(0.55))
                        .frame(width: 24, height: 0.75)
                    Text("BLIX LAB")
                        .blixEngraving(size: 10, tracking: 2.2)
                        .foregroundStyle(BlixTheme.mutedStone)
                    Rectangle()
                        .fill(BlixTheme.mutedStone.opacity(0.55))
                        .frame(width: 24, height: 0.75)
                }
                .padding(.bottom, 22)
            }
            .padding(.horizontal, 40)
        }
        .animation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion), value: isDropTargeted)
        .onAppear {
            welcomeEntered = true
        }
    }

    private var focusingScreenPerimeter: some View {
        let bracketLen: CGFloat = 20
        let tickLen: CGFloat = 10
        let bracketColor = isDropTargeted
            ? BlixTheme.paperIvory.opacity(0.45)
            : Color.white.opacity(0.12)
        let edgeTickColor = isDropTargeted
            ? BlixTheme.paperIvory.opacity(0.32)
            : Color.white.opacity(0.08)

        return GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let midX = w * 0.5
            let midY = h * 0.5

            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: bracketLen))
                    p.addLine(to: CGPoint(x: 0, y: 0))
                    p.addLine(to: CGPoint(x: bracketLen, y: 0))

                    p.move(to: CGPoint(x: w - bracketLen, y: 0))
                    p.addLine(to: CGPoint(x: w, y: 0))
                    p.addLine(to: CGPoint(x: w, y: bracketLen))

                    p.move(to: CGPoint(x: 0, y: h - bracketLen))
                    p.addLine(to: CGPoint(x: 0, y: h))
                    p.addLine(to: CGPoint(x: bracketLen, y: h))

                    p.move(to: CGPoint(x: w - bracketLen, y: h))
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.addLine(to: CGPoint(x: w, y: h - bracketLen))
                }
                .stroke(bracketColor, style: StrokeStyle(lineWidth: 1, lineCap: .square, lineJoin: .miter))

                Path { p in
                    p.move(to: CGPoint(x: midX, y: 0))
                    p.addLine(to: CGPoint(x: midX, y: tickLen))

                    p.move(to: CGPoint(x: midX, y: h - tickLen))
                    p.addLine(to: CGPoint(x: midX, y: h))

                    p.move(to: CGPoint(x: 0, y: midY))
                    p.addLine(to: CGPoint(x: tickLen, y: midY))

                    p.move(to: CGPoint(x: w - tickLen, y: midY))
                    p.addLine(to: CGPoint(x: w, y: midY))
                }
                .stroke(edgeTickColor, lineWidth: 0.75)
            }
        }
    }

    // Fixed-slot telemetry cluster guaranteeing 0.0pt horizontal/vertical layout shift across Crop toggle (P0-2)
    private var inlineZoomControls: some View {
        let isZoomed = viewModel.zoomScale > 1.01 && !viewModel.isCropping
        let isHQAvailable = viewModel.isFullResReady && viewModel.fullResOutputTexture != nil

        return HStack(alignment: .center, spacing: 6) {
            BlixLoupeToggleButton(
                magnification: viewModel.loupeMagnification,
                isActive: viewModel.isOpticalLoupeActive && !viewModel.isCropping,
                isDisabled: viewModel.isCropping,
                helpText: settings.t(.opticalLoupeHint),
                onToggle: {
                    viewModel.toggleOpticalLoupe()
                },
                onSelectMagnification: { mag in
                    viewModel.loupeMagnification = mag
                    if !viewModel.isCropping {
                        viewModel.isOpticalLoupeActive = true
                    }
                }
            )

            // Fixed-width zoom indicator slot (sized for "1200%" in Courier-Bold)
            Button {
                if isZoomed {
                    viewModel.resetZoom()
                }
            } label: {
                BlixMicroBadge(
                    text: "\(Int((viewModel.zoomScale * 100).rounded()))%",
                    foreground: isZoomed ? BlixTheme.paperIvory : BlixTheme.warmStone.opacity(viewModel.isCropping ? 0.35 : 0.75),
                    background: isZoomed ? BlixTheme.elevatedBg : BlixTheme.recessBg,
                    border: isZoomed ? BlixTheme.strongBorder : BlixTheme.hairline
                )
                .fixedSize()
            }
            .buttonStyle(.plain)
            .disabled(!isZoomed)
            .blixCursor(.pointingHand, isEnabled: isZoomed)
            .frame(width: 50, height: 24, alignment: .center)
            .help(settings.t(.zoomReset))

            // Fixed-size HQ badge / upgrading spinner slot (dimmed rather than removed during Crop)
            ZStack {
                if viewModel.isUpgradingFullRes {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    BlixMicroBadge(
                        text: "HQ",
                        foreground: BlixTheme.pickEmerald,
                        background: BlixTheme.pickEmerald.opacity(0.12),
                        border: BlixTheme.pickEmerald.opacity(0.32)
                    )
                    .fixedSize()
                    .opacity(isHQAvailable ? (viewModel.isCropping ? 0.35 : 1.0) : 0.0)
                }
            }
            .frame(width: 32, height: 24, alignment: .center)
        }
    }

    private var loadingOverlay: some View {
        ZStack {
            BlixTheme.obsidianBg.opacity(0.68)
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.regular)
                    .tint(BlixTheme.paperIvory)
                Text(settings.t(.decodingRAW))
                    .font(BlixType.body)
                    .foregroundStyle(BlixTheme.paperIvory)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .background(BlixTheme.panelBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusPanel))
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                    .stroke(BlixTheme.strongBorder, lineWidth: 0.75)
            )
        }
    }
}

// MARK: - Native macOS Titlebar Drag & Double-Click Zoom/Minimize (CRITICAL FULLSCREEN INVARIANT)

private struct WindowTitlebarInteractionView: NSViewRepresentable {
    var onFullScreenChange: (Bool) -> Void

    func makeNSView(context: Context) -> TitlebarHitView {
        let view = TitlebarHitView()
        view.onFullScreenChange = onFullScreenChange
        return view
    }

    func updateNSView(_ nsView: TitlebarHitView, context: Context) {
        nsView.onFullScreenChange = onFullScreenChange
    }

    final class TitlebarHitView: NSView {
        private static let toolbarIdentifier = NSToolbar.Identifier("blix.unifiedCompactToolbar")

        var onFullScreenChange: ((Bool) -> Void)?
        private weak var observedWindow: NSWindow?
        private var windowObservers: [NSObjectProtocol] = []
        private var currentFullScreenState = false

        override var mouseDownCanMoveWindow: Bool {
            !(self.window?.styleMask.contains(.fullScreen) ?? false)
        }

        deinit {
            removeWindowObservers()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()

            if observedWindow !== self.window {
                removeWindowObservers()
                if let window = self.window {
                    installWindowObservers(for: window)
                }
            }

            if let window = self.window {
                syncWindowChrome(for: window, asyncStateNotification: true)
            }
        }

        private func installWindowObservers(for window: NSWindow) {
            observedWindow = window
            let center = NotificationCenter.default

            windowObservers = [
                center.addObserver(
                    forName: NSWindow.willEnterFullScreenNotification,
                    object: window,
                    queue: nil
                ) { [weak self, weak window] _ in
                    let work = {
                        guard let self, let window else { return }
                        self.syncWindowChrome(for: window, forceFullScreen: true)
                    }
                    if Thread.isMainThread {
                        work()
                    } else {
                        DispatchQueue.main.async(execute: work)
                    }
                },
                center.addObserver(
                    forName: NSWindow.didEnterFullScreenNotification,
                    object: window,
                    queue: nil
                ) { [weak self, weak window] _ in
                    let work = {
                        guard let self, let window else { return }
                        self.syncWindowChrome(for: window, forceFullScreen: true)
                    }
                    if Thread.isMainThread {
                        work()
                    } else {
                        DispatchQueue.main.async(execute: work)
                    }
                },
                center.addObserver(
                    forName: NSWindow.willExitFullScreenNotification,
                    object: window,
                    queue: nil
                ) { [weak self, weak window] _ in
                    let work = {
                        guard let self, let window else { return }
                        window.titleVisibility = .hidden
                        window.titlebarAppearsTransparent = true
                        self.notifyFullScreenChange(false)
                    }
                    if Thread.isMainThread {
                        work()
                    } else {
                        DispatchQueue.main.async(execute: work)
                    }
                },
                center.addObserver(
                    forName: NSWindow.didExitFullScreenNotification,
                    object: window,
                    queue: nil
                ) { [weak self, weak window] _ in
                    let work = {
                        guard let self, let window else { return }
                        self.syncWindowChrome(for: window, forceFullScreen: false)
                    }
                    if Thread.isMainThread {
                        work()
                    } else {
                        DispatchQueue.main.async(execute: work)
                    }
                }
            ]
        }

        private func removeWindowObservers() {
            let center = NotificationCenter.default
            for observer in windowObservers {
                center.removeObserver(observer)
            }
            windowObservers.removeAll()
            observedWindow = nil
        }

        private func syncWindowChrome(
            for window: NSWindow,
            forceFullScreen: Bool? = nil,
            asyncStateNotification: Bool = false
        ) {
            let isFullScreen = forceFullScreen ?? window.styleMask.contains(.fullScreen)

            if isFullScreen {
                if window.toolbar != nil {
                    window.toolbar = nil
                }
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                notifyFullScreenChange(true, asyncOnMain: asyncStateNotification)
            } else {
                if window.toolbar == nil {
                    let toolbar = NSToolbar(identifier: Self.toolbarIdentifier)
                    toolbar.showsBaselineSeparator = false
                    window.toolbar = toolbar
                }
                window.toolbar?.showsBaselineSeparator = false
                window.toolbarStyle = .unifiedCompact
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                notifyFullScreenChange(false, asyncOnMain: asyncStateNotification)
            }
        }

        private func notifyFullScreenChange(_ isFullScreen: Bool, asyncOnMain: Bool = false) {
            currentFullScreenState = isFullScreen
            if asyncOnMain || !Thread.isMainThread {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.onFullScreenChange?(self.currentFullScreenState)
                }
            } else {
                onFullScreenChange?(currentFullScreenState)
            }
        }

        override func mouseDown(with event: NSEvent) {
            guard let window = self.window else {
                super.mouseDown(with: event)
                return
            }
            if window.styleMask.contains(.fullScreen) {
                super.mouseDown(with: event)
                return
            }
            if event.clickCount == 2 {
                let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
                switch action {
                case "Minimize":
                    window.performMiniaturize(nil)
                case "None":
                    break
                default:
                    window.performZoom(nil)
                }
            } else {
                window.performDrag(with: event)
            }
        }
    }
}

// MARK: - Top-Bar Content-Hugging Film Reminder Chip (§3.1)

/// Caps child width at `maxWidth` without stretching narrow content to fill `maxWidth`.
private struct MaxWidthHuggingLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let cappedWidth = proposal.width.map { min($0, maxWidth) } ?? maxWidth
        return subview.sizeThatFits(ProposedViewSize(width: cappedWidth, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

// MARK: - Darkroom Roll Progress & Filter Hub (Top Bar Capsule + Filter Popover)

private struct DarkroomRollProgressBar: View {
    let availableCount: Int
    let printedCount: Int
    let editedPendingCount: Int
    let isOffline: Bool
    var height: CGFloat = 4

    var body: some View {
        let total = max(1, availableCount)
        let printedFrac = availableCount > 0 ? min(1.0, max(0.0, CGFloat(printedCount) / CGFloat(total))) : 0
        let pendingFrac = availableCount > 0
            ? min(max(0.0, 1.0 - printedFrac), max(0.0, CGFloat(editedPendingCount) / CGFloat(total)))
            : 0

        GeometryReader { geo in
            let w = geo.size.width
            let printedW: CGFloat = printedCount > 0 ? min(w, max(2.5, w * printedFrac)) : 0
            let remW = max(0, w - printedW)
            let pendingW: CGFloat = (editedPendingCount > 0 && remW > 0) ? min(remW, max(2.5, w * pendingFrac)) : 0

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.10))

                if isOffline {
                    Capsule()
                        .fill(BlixTheme.safelightCrimson.opacity(0.85))
                        .frame(width: w)
                } else if printedW > 0 || pendingW > 0 {
                    HStack(spacing: 0) {
                        if printedW > 0 {
                            Rectangle()
                                .fill(BlixTheme.pickEmerald)
                                .frame(width: printedW)
                        }
                        if pendingW > 0 {
                            Rectangle()
                                .fill(BlixTheme.rebateInk)
                                .frame(width: pendingW)
                        }
                    }
                    .clipShape(Capsule())
                }
            }
        }
        .frame(height: height)
    }
}

private struct DarkroomRollFilterCapsule: View {
    let title: String
    let isOffline: Bool
    let availableCount: Int
    let matchedCount: Int
    let printedCount: Int
    let editedPendingCount: Int
    let filter: DarkroomFilter
    let isPopoverPresented: Bool
    let isTightWidth: Bool
    let isUltraCompactWidth: Bool
    let tooltip: String
    @ObservedObject var settings: AppSettings
    let onTogglePopover: () -> Void
    let onClearFilter: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isMainHovered = false
    @State private var isClearHovered = false

    private var activeAccentColor: Color {
        if matchedCount == 0 {
            return BlixTheme.safelightCrimson
        }
        switch filter.processFilter {
        case .printed:
            return BlixTheme.pickEmerald
        case .editedPendingPrint:
            return BlixTheme.rebateInk
        case .unedited:
            return BlixTheme.paperIvory
        case .all:
            if filter.flagFilter == .picked { return BlixTheme.pickEmerald }
            if filter.minRating > 0 { return BlixTheme.rebateInk }
            return BlixTheme.paperIvory
        }
    }

    private var activeFilterSummary: String? {
        guard filter.isActive else { return nil }
        var parts: [String] = []
        switch filter.processFilter {
        case .all: break
        case .unedited: parts.append(settings.t(.darkroomFilterUnedited))
        case .editedPendingPrint: parts.append(settings.t(.editedBadge))
        case .printed: parts.append(settings.t(.printedBadge))
        }
        switch filter.flagFilter {
        case .all: break
        case .picked: parts.append(settings.t(.filterPicked))
        case .unflagged: parts.append(settings.t(.filterUnflagged))
        }
        if filter.minRating > 0 {
            parts.append("≥\(filter.minRating)★")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
        let isHighlighted = isPopoverPresented || filter.isActive || isMainHovered
        let borderColor: Color = {
            if filter.isActive && matchedCount == 0 {
                return BlixTheme.safelightCrimson.opacity(0.55)
            }
            return isHighlighted ? BlixTheme.strongBorder : BlixTheme.subtleBorder
        }()

        HStack(spacing: 0) {
            Button(action: onTogglePopover) {
                HStack(alignment: .center, spacing: 6) {
                    if filter.isActive {
                        Circle()
                            .fill(activeAccentColor)
                            .frame(width: 5, height: 5)
                    } else {
                        BlixIconView(
                            icon: .filmCanister,
                            size: 12.5,
                            isActive: isPopoverPresented || isMainHovered,
                            weight: .medium
                        )
                        .foregroundStyle(
                            isOffline
                                ? BlixTheme.safelightCrimson
                                : ((isPopoverPresented || isMainHovered) ? BlixTheme.paperIvory : BlixTheme.silverInk)
                        )
                    }

                    MaxWidthHuggingLayout(maxWidth: isTightWidth ? 76 : 116) {
                        Text(title)
                            .font(BlixType.bodySmall.weight(.medium))
                            .foregroundStyle(
                                isOffline
                                    ? BlixTheme.safelightCrimson
                                    : (isHighlighted ? BlixTheme.paperIvory : BlixTheme.silverInk)
                            )
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    if filter.isActive {
                        Text("\(matchedCount)/\(availableCount)")
                            .blixEngraving(size: 10, tracking: 0.25)
                            .contentTransition(.numericText(value: Double(matchedCount)))
                            .foregroundStyle(matchedCount == 0 ? BlixTheme.safelightCrimson : BlixTheme.paperIvory)
                            .fixedSize()

                        if !isTightWidth, let summary = activeFilterSummary {
                            MaxWidthHuggingLayout(maxWidth: 118) {
                                Text("· \(summary)")
                                    .font(BlixType.caption.weight(.medium))
                                    .foregroundStyle(BlixTheme.silverInk)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                    } else {
                        Text("\(availableCount)")
                            .blixEngraving(size: 10, tracking: 0.25)
                            .foregroundStyle(BlixTheme.warmStone)
                            .fixedSize()

                        if !isUltraCompactWidth {
                            DarkroomRollProgressBar(
                                availableCount: availableCount,
                                printedCount: printedCount,
                                editedPendingCount: editedPendingCount,
                                isOffline: isOffline,
                                height: 3.5
                            )
                            .frame(width: isTightWidth ? 28 : 40)
                        }
                    }

                    BlixIconView(
                        icon: .chevronUpDown,
                        size: 8.5,
                        isActive: false,
                        weight: .semibold
                    )
                    .foregroundStyle(BlixTheme.warmStone.opacity(0.88))
                }
                .padding(.leading, 8)
                .padding(.trailing, filter.isActive ? 6 : 8)
                .frame(height: BlixTheme.controlHeightCompact)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .blixCursor(.pointingHand)
            .help(tooltip)
            .onHover { hovering in
                withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                    isMainHovered = hovering
                }
            }

            if filter.isActive {
                Rectangle()
                    .fill(BlixTheme.hairline)
                    .frame(width: 0.75, height: 14)

                Button(action: onClearFilter) {
                    BlixIconView(icon: .close, size: 9, weight: .semibold)
                        .foregroundStyle(isClearHovered ? BlixTheme.paperIvory : BlixTheme.warmStone)
                        .frame(width: 22, height: BlixTheme.controlHeightCompact)
                        .background(isClearHovered ? BlixTheme.hoverFill : Color.clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .blixCursor(.pointingHand)
                .help(settings.t(.darkroomFilterClearOneClick))
                .accessibilityLabel(settings.t(.darkroomFilterClearOneClick))
                .onHover { hovering in
                    withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                        isClearHovered = hovering
                    }
                }
            }
        }
        .background(
            (isPopoverPresented || filter.isActive || isMainHovered)
                ? BlixTheme.elevatedBg
                : BlixTheme.recessBg,
            in: shape
        )
        .clipShape(shape)
        .overlay(
            shape.stroke(borderColor, lineWidth: 0.75)
        )
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct DarkroomFilterPopover: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings
    let rollTitle: String
    let isOffline: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredStar: Int?

    var body: some View {
        let breakdown = viewModel.darkroomRollBreakdown
        let matchedCount = viewModel.darkroomMatchedItems.count
        let filter = viewModel.darkroomFilter

        VStack(alignment: .leading, spacing: 12) {
            // Header: Roll title, available frame count, enlarged dual-segment progress bar & explicit legend
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    BlixIconView(icon: .filmCanister, size: 13, isActive: true, weight: .medium)
                        .foregroundStyle(isOffline ? BlixTheme.safelightCrimson : BlixTheme.paperIvory)
                    Text(rollTitle)
                        .font(BlixType.titleSmall.weight(.semibold))
                        .foregroundStyle(BlixTheme.paperIvory)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    Text(String(format: settings.t(.darkroomFilterAvailableFmt), breakdown.available))
                        .blixEngraving(size: 10.5, tracking: 0.25)
                        .foregroundStyle(BlixTheme.warmStone)
                        .fixedSize()
                }

                DarkroomRollProgressBar(
                    availableCount: breakdown.available,
                    printedCount: breakdown.printed,
                    editedPendingCount: breakdown.editedPending,
                    isOffline: isOffline,
                    height: 5
                )

                HStack(spacing: 12) {
                    legendItem(
                        color: BlixTheme.pickEmerald,
                        label: settings.t(.printedBadge),
                        count: breakdown.printed
                    )
                    legendItem(
                        color: BlixTheme.rebateInk,
                        label: settings.t(.editedBadge),
                        count: breakdown.editedPending
                    )
                    legendItem(
                        color: BlixTheme.mutedStone,
                        label: settings.t(.darkroomFilterUnedited),
                        count: breakdown.unedited
                    )
                }
            }

            BlixHairline()

            // Section 1: Darkroom Status (2x2 mutually exclusive stages matching progress bar 1:1)
            VStack(alignment: .leading, spacing: 6) {
                sectionHeading(settings.t(.darkroomFilterStatusTitle))

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 6),
                        GridItem(.flexible(), spacing: 6)
                    ],
                    spacing: 6
                ) {
                    statusOptionCell(
                        title: settings.t(.filterAll),
                        count: viewModel.darkroomProcessOptionCount(.all),
                        dotColor: nil,
                        isSelected: filter.processFilter == .all
                    ) {
                        viewModel.setDarkroomProcessFilter(.all)
                    }

                    statusOptionCell(
                        title: settings.t(.darkroomFilterUnedited),
                        count: viewModel.darkroomProcessOptionCount(.unedited),
                        dotColor: BlixTheme.mutedStone,
                        isSelected: filter.processFilter == .unedited
                    ) {
                        viewModel.setDarkroomProcessFilter(.unedited)
                    }

                    statusOptionCell(
                        title: settings.t(.editedBadge),
                        count: viewModel.darkroomProcessOptionCount(.editedPendingPrint),
                        dotColor: BlixTheme.rebateInk,
                        isSelected: filter.processFilter == .editedPendingPrint
                    ) {
                        viewModel.setDarkroomProcessFilter(.editedPendingPrint)
                    }

                    statusOptionCell(
                        title: settings.t(.printedBadge),
                        count: viewModel.darkroomProcessOptionCount(.printed),
                        dotColor: BlixTheme.pickEmerald,
                        isSelected: filter.processFilter == .printed
                    ) {
                        viewModel.setDarkroomProcessFilter(.printed)
                    }
                }
            }

            // Section 2: Pick Flag (All / Picked / Unflagged — rejected frames are always excluded in Darkroom)
            VStack(alignment: .leading, spacing: 6) {
                sectionHeading(settings.t(.darkroomFilterFlagTitle))

                HStack(spacing: 6) {
                    flagOptionCell(
                        title: settings.t(.filterAll),
                        count: viewModel.darkroomFlagOptionCount(.all),
                        dotColor: nil,
                        isSelected: filter.flagFilter == .all
                    ) {
                        viewModel.setDarkroomFlagFilter(.all)
                    }

                    flagOptionCell(
                        title: settings.t(.filterPicked),
                        count: viewModel.darkroomFlagOptionCount(.picked),
                        dotColor: BlixTheme.pickEmerald,
                        isSelected: filter.flagFilter == .picked
                    ) {
                        viewModel.setDarkroomFlagFilter(.picked)
                    }

                    flagOptionCell(
                        title: settings.t(.filterUnflagged),
                        count: viewModel.darkroomFlagOptionCount(.unflagged),
                        dotColor: nil,
                        isSelected: filter.flagFilter == .unflagged
                    ) {
                        viewModel.setDarkroomFlagFilter(.unflagged)
                    }
                }
            }

            // Section 3: Minimum Star Rating
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    sectionHeading(settings.t(.darkroomFilterRatingTitle))
                    Spacer()
                    Text(filter.minRating > 0 ? "≥ \(filter.minRating)★" : settings.t(.minRatingAll))
                        .blixEngraving(size: 10, tracking: 0.25)
                        .foregroundStyle(filter.minRating > 0 ? BlixTheme.rebateInk : BlixTheme.warmStone)
                }

                HStack(spacing: 5) {
                    Button {
                        viewModel.setDarkroomMinRating(0)
                    } label: {
                        Text(settings.t(.filterAll))
                            .font(BlixType.caption.weight(filter.minRating == 0 ? .semibold : .medium))
                            .foregroundStyle(filter.minRating == 0 ? BlixTheme.paperIvory : BlixTheme.warmStone)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(
                                filter.minRating == 0 ? BlixTheme.elevatedBg : BlixTheme.recessBg,
                                in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                                    .stroke(
                                        filter.minRating == 0 ? BlixTheme.strongBorder : BlixTheme.subtleBorder,
                                        lineWidth: 0.75
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .blixCursor(.pointingHand)

                    HStack(spacing: 2) {
                        ForEach(1...5, id: \.self) { star in
                            let isSelected = star <= filter.minRating
                            let isPreview = hoveredStar.map { star <= $0 } ?? false
                            let isLit = isSelected || isPreview
                            Button {
                                viewModel.setDarkroomMinRating(filter.minRating == star ? 0 : star)
                            } label: {
                                BlixIconView(
                                    icon: isLit ? .starFilled : .star,
                                    size: 12,
                                    isActive: isSelected,
                                    weight: .medium
                                )
                                .foregroundStyle(
                                    isSelected
                                        ? BlixTheme.rebateInk
                                        : (isPreview ? BlixTheme.rebateInk.opacity(0.65) : BlixTheme.warmStone.opacity(0.8))
                                )
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .blixCursor(.pointingHand)
                            .onHover { hovering in
                                if hovering {
                                    hoveredStar = star
                                } else if hoveredStar == star {
                                    hoveredStar = nil
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                            .stroke(
                                filter.minRating > 0 ? BlixTheme.strongBorder : BlixTheme.subtleBorder,
                                lineWidth: 0.75
                            )
                    )
                }
            }

            BlixHairline()

            // Footer: Live matched readout + one-click reset
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(matchedCount > 0 ? BlixTheme.pickEmerald : BlixTheme.safelightCrimson)
                        .frame(width: 5, height: 5)

                    Text(
                        matchedCount > 0
                            ? String(format: settings.t(.darkroomFilterMatchedFmt), matchedCount, breakdown.available)
                            : settings.t(.darkroomFilterNoMatchShort)
                    )
                    .font(BlixType.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(matchedCount > 0 ? BlixTheme.silverInk : BlixTheme.safelightCrimson)
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                BlixPillButton(
                    settings.t(.resetFiltersBtn),
                    icon: .reset,
                    style: .subtle,
                    isDisabled: !filter.isActive,
                    compact: true
                ) {
                    viewModel.resetDarkroomFilter()
                }
            }
        }
        .padding(14)
        .frame(width: 304)
        .background(BlixTheme.panelBg)
        .onDisappear {
            hoveredStar = nil
        }
    }

    private func sectionHeading(_ title: String) -> some View {
        Group {
            if title.containsCJK {
                Text(title)
                    .font(BlixType.caption.weight(.semibold))
                    .tracking(0.4)
            } else {
                Text(title)
                    .blixEngraving(size: 10, tracking: 0.5, uppercase: true)
            }
        }
        .foregroundStyle(BlixTheme.warmStone)
    }

    private func legendItem(color: Color, label: String, count: Int) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(label)
                .font(BlixType.caption)
                .foregroundStyle(BlixTheme.warmStone)
                .lineLimit(1)
            Text("\(count)")
                .blixEngraving(size: 10, tracking: 0.2)
                .foregroundStyle(count > 0 ? BlixTheme.silverInk : BlixTheme.mutedStone)
        }
    }

    private func statusOptionCell(
        title: String,
        count: Int,
        dotColor: Color?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
        return Button(action: action) {
            HStack(alignment: .center, spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor.opacity(isSelected ? 1.0 : 0.72))
                        .frame(width: 5, height: 5)
                }
                Text(title)
                    .font(BlixType.bodySmall.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? BlixTheme.paperIvory : BlixTheme.silverInk)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)")
                    .blixEngraving(size: 10, tracking: 0.2)
                    .foregroundStyle(isSelected ? BlixTheme.paperIvory : (count > 0 ? BlixTheme.warmStone : BlixTheme.mutedStone))
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(isSelected ? BlixTheme.elevatedBg : BlixTheme.recessBg, in: shape)
            .overlay(
                shape.stroke(isSelected ? BlixTheme.strongBorder : BlixTheme.subtleBorder, lineWidth: isSelected ? 1.0 : 0.75)
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .blixCursor(.pointingHand)
    }

    private func flagOptionCell(
        title: String,
        count: Int,
        dotColor: Color?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
        return Button(action: action) {
            HStack(alignment: .center, spacing: 4) {
                if let dotColor {
                    Circle()
                        .fill(dotColor.opacity(isSelected ? 1.0 : 0.72))
                        .frame(width: 4.5, height: 4.5)
                }
                Text(title)
                    .font(BlixType.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? BlixTheme.paperIvory : BlixTheme.silverInk)
                    .lineLimit(1)
                Text("\(count)")
                    .blixEngraving(size: 9.5, tracking: 0.15)
                    .foregroundStyle(isSelected ? BlixTheme.silverInk : BlixTheme.mutedStone)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .padding(.horizontal, 6)
            .background(isSelected ? BlixTheme.elevatedBg : BlixTheme.recessBg, in: shape)
            .overlay(
                shape.stroke(isSelected ? BlixTheme.strongBorder : BlixTheme.subtleBorder, lineWidth: isSelected ? 1.0 : 0.75)
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .blixCursor(.pointingHand)
    }
}

// MARK: - Darkroom Bottom Bar Flag & Star Controls

private struct DarkroomFlagIconButton: View {
    let idleIcon: BlixIcon
    let activeIcon: BlixIcon
    let isActive: Bool
    let activeColor: Color
    let helpText: String
    let accessibilityLabel: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BlixTheme.radiusControl)

        Button(action: action) {
            BlixIconView(
                icon: isActive ? activeIcon : idleIcon,
                size: 13,
                isActive: isActive,
                weight: isActive ? .semibold : .medium
            )
            .foregroundStyle(
                isActive
                    ? activeColor
                    : (isHovered ? BlixTheme.paperIvory : BlixTheme.warmStone)
            )
            .frame(width: 24, height: 24)
            .background(
                isActive
                    ? activeColor.opacity(isHovered ? 0.18 : 0.12)
                    : (isHovered ? BlixTheme.hoverFill : Color.clear),
                in: shape
            )
            .overlay(
                shape.stroke(
                    isActive ? activeColor.opacity(0.36) : Color.clear,
                    lineWidth: 0.75
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .blixCursor(.pointingHand)
        .help(helpText)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

private struct DarkroomStarRatingControl: View {
    let rating: Int
    var starWidth: CGFloat = 18
    let onSelect: (Int) -> Void

    @State private var hoveredStar: Int?

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                let isRated = star <= rating
                let isPreviewed = hoveredStar.map { star <= $0 } ?? false
                let isFilled = isRated || isPreviewed
                let color: Color = isRated
                    ? BlixTheme.rebateInk
                    : (isPreviewed ? BlixTheme.rebateInk.opacity(0.65) : BlixTheme.warmStone.opacity(0.85))

                Button {
                    onSelect(rating == star ? 0 : star)
                } label: {
                    BlixIconView(
                        icon: isFilled ? .starFilled : .star,
                        size: 11,
                        isActive: isRated,
                        weight: .medium
                    )
                    .foregroundStyle(color)
                    .frame(width: starWidth, height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .blixCursor(.pointingHand)
                .onHover { hovering in
                    if hovering {
                        hoveredStar = star
                    } else if hoveredStar == star {
                        hoveredStar = nil
                    }
                }
            }
        }
        .onDisappear {
            hoveredStar = nil
        }
    }
}

// MARK: - Flat Minimalist Vector Line-Art: Open Empty 35mm Film Camera Back (§3.9)

private struct EmptyCameraBackDiagram: View {
    let isDropTargeted: Bool

    var body: some View {
        Canvas { ctx, size in
            let primaryStroke = isDropTargeted
                ? BlixTheme.paperBright.opacity(0.82)
                : BlixTheme.silverInk.opacity(0.55)
            let secondaryStroke = isDropTargeted
                ? BlixTheme.silverInk.opacity(0.45)
                : BlixTheme.warmStone.opacity(0.32)
            let hairlineStroke = Color.white.opacity(0.10)
            let accentStroke = isDropTargeted
                ? BlixTheme.paperBright.opacity(0.85)
                : BlixTheme.warmStone.opacity(0.45)

            // Main open camera body rectangle (flat precision geometry)
            let bodyRect = CGRect(x: 12, y: 18, width: 188, height: 100)
            let bodyPath = Path(roundedRect: bodyRect, cornerRadius: 5)
            ctx.fill(bodyPath, with: .color(BlixTheme.recessBg))
            ctx.stroke(bodyPath, with: .color(primaryStroke), lineWidth: 1.0)

            // Subtle top-plate step silhouette (viewfinder / rewind crown)
            var topStep = Path()
            topStep.move(to: CGPoint(x: 24, y: 18))
            topStep.addLine(to: CGPoint(x: 24, y: 12))
            topStep.addLine(to: CGPoint(x: 52, y: 12))
            topStep.addLine(to: CGPoint(x: 52, y: 18))
            topStep.move(to: CGPoint(x: 146, y: 18))
            topStep.addLine(to: CGPoint(x: 146, y: 12))
            topStep.addLine(to: CGPoint(x: 184, y: 12))
            topStep.addLine(to: CGPoint(x: 184, y: 18))
            ctx.stroke(topStep, with: .color(secondaryStroke), lineWidth: 0.9)

            // Inner film-channel light-trap border
            let innerRect = bodyRect.insetBy(dx: 6, dy: 6)
            ctx.stroke(Path(roundedRect: innerRect, cornerRadius: 3), with: .color(hairlineStroke), lineWidth: 0.75)

            // Left: Empty 35mm supply cassette chamber
            let chamberRect = CGRect(x: 22, y: 28, width: 34, height: 80)
            let chamberPath = Path(roundedRect: chamberRect, cornerRadius: 4)
            ctx.fill(chamberPath, with: .color(BlixTheme.obsidianBg))
            ctx.stroke(
                chamberPath,
                with: .color(accentStroke),
                style: StrokeStyle(lineWidth: 0.9, dash: isDropTargeted ? [] : [3, 2.5])
            )

            // Rewind fork prongs inside empty chamber
            let forkCenter = CGPoint(x: chamberRect.midX, y: chamberRect.minY + 14)
            ctx.stroke(
                Path(ellipseIn: CGRect(x: forkCenter.x - 5.5, y: forkCenter.y - 5.5, width: 11, height: 11)),
                with: .color(secondaryStroke),
                lineWidth: 0.85
            )
            var forkSlot = Path()
            forkSlot.move(to: CGPoint(x: forkCenter.x - 3.5, y: forkCenter.y))
            forkSlot.addLine(to: CGPoint(x: forkCenter.x + 3.5, y: forkCenter.y))
            ctx.stroke(forkSlot, with: .color(primaryStroke), lineWidth: 1.0)

            // Film guide rails (upper & lower machined tracks)
            var rails = Path()
            rails.move(to: CGPoint(x: 58, y: 34))
            rails.addLine(to: CGPoint(x: 158, y: 34))
            rails.move(to: CGPoint(x: 58, y: 102))
            rails.addLine(to: CGPoint(x: 158, y: 102))
            ctx.stroke(rails, with: .color(secondaryStroke), lineWidth: 0.85)

            // Center: 24x36mm focal-plane shutter gate (exact 3:2 frame ratio: 75 x 50pt)
            let gateRect = CGRect(x: 65, y: 43, width: 75, height: 50)
            let gatePath = Path(roundedRect: gateRect, cornerRadius: 1.5)
            ctx.fill(gatePath, with: .color(BlixTheme.obsidianBg))
            ctx.stroke(gatePath, with: .color(primaryStroke), lineWidth: 1.0)

            // Flat vertical focal-plane shutter curtain blades inside gate
            var shutterSeams = Path()
            for i in 1...4 {
                let x = gateRect.minX + gateRect.width * CGFloat(i) / 5.0
                shutterSeams.move(to: CGPoint(x: x, y: gateRect.minY + 2))
                shutterSeams.addLine(to: CGPoint(x: x, y: gateRect.maxY - 2))
            }
            ctx.stroke(shutterSeams, with: .color(hairlineStroke), lineWidth: 0.75)

            // Center registration crosshairs on shutter gate
            let cx = gateRect.midX
            let cy = gateRect.midY
            var cross = Path()
            cross.move(to: CGPoint(x: cx - 5, y: cy))
            cross.addLine(to: CGPoint(x: cx + 5, y: cy))
            cross.move(to: CGPoint(x: cx, y: cy - 5))
            cross.addLine(to: CGPoint(x: cx, y: cy + 5))
            ctx.stroke(cross, with: .color(accentStroke), lineWidth: 0.85)

            // Sprocket drive roller teeth between gate and take-up spool
            for rowY in [36.5, 96.5] as [CGFloat] {
                let toothRect = CGRect(x: 147, y: rowY, width: 6, height: 3.5)
                ctx.stroke(Path(roundedRect: toothRect, cornerRadius: 0.75), with: .color(primaryStroke), lineWidth: 0.85)
            }
            var sprocketShaft = Path()
            sprocketShaft.move(to: CGPoint(x: 150, y: 41))
            sprocketShaft.addLine(to: CGPoint(x: 150, y: 95))
            ctx.stroke(sprocketShaft, with: .color(hairlineStroke), lineWidth: 0.75)

            // Right: Slotted take-up spool drum
            let spoolRect = CGRect(x: 162, y: 31, width: 26, height: 74)
            let spoolPath = Path(roundedRect: spoolRect, cornerRadius: 3)
            ctx.fill(spoolPath, with: .color(BlixTheme.cardBg))
            ctx.stroke(spoolPath, with: .color(secondaryStroke), lineWidth: 0.9)

            var spoolSlots = Path()
            for dx in [7.0, 13.0, 19.0] as [CGFloat] {
                spoolSlots.move(to: CGPoint(x: spoolRect.minX + dx, y: spoolRect.minY + 8))
                spoolSlots.addLine(to: CGPoint(x: spoolRect.minX + dx, y: spoolRect.maxY - 8))
            }
            ctx.stroke(spoolSlots, with: .color(hairlineStroke), lineWidth: 0.85)

            // Far right: Hinge + open hinged camera back door silhouette & pressure plate
            var hinge = Path()
            hinge.move(to: CGPoint(x: 204, y: 28))
            hinge.addLine(to: CGPoint(x: 204, y: 108))
            ctx.stroke(hinge, with: .color(primaryStroke), lineWidth: 1.2)

            let doorRect = CGRect(x: 208, y: 20, width: 48, height: 96)
            let doorPath = Path(roundedRect: doorRect, cornerRadius: 4)
            ctx.stroke(
                doorPath,
                with: .color(secondaryStroke.opacity(0.75)),
                style: StrokeStyle(lineWidth: 0.85, dash: [4, 3])
            )

            // Pressure plate outline on open door
            let plateRect = CGRect(x: 217, y: 40, width: 30, height: 56)
            ctx.stroke(Path(roundedRect: plateRect, cornerRadius: 2), with: .color(hairlineStroke), lineWidth: 0.75)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Mature Categorized Keyboard Shortcuts Overlay (? / ⌘/)

@MainActor
private final class ShortcutsOverlayKeyMonitor: ObservableObject {
    private var monitor: Any?

    func install(onDismiss: @escaping @MainActor () -> Void) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Always allow command-modified chords (e.g. ⌘/, ⌘,, ⌘Q) to pass to menus.
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods.contains(.command) || mods.contains(.control) {
                return event
            }
            // Esc (53) or '?' dismisses the shortcuts reference cleanly.
            if event.keyCode == 53 || event.characters == "?" {
                MainActor.assumeIsolated {
                    onDismiss()
                }
                return nil
            }
            // Swallow bare keys while overlay is visible so background culling/edits never misfire.
            return nil
        }
    }

    func teardown() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}

private struct BlixShortcutsOverlay: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var keyMonitor = ShortcutsOverlayKeyMonitor()
    @State private var selectedTab: ShortcutsTab = .lightTable

    private enum ShortcutsTab: String, CaseIterable, Identifiable {
        case lightTable
        case quickCull
        case compare
        case darkroom

        var id: String { rawValue }
    }

    private struct ShortcutItem: Identifiable {
        let id: String
        let title: String
        let sequence: BlixKeySequence
        var tint: Color? = nil
    }

    private struct ShortcutGroup: Identifiable {
        let id: String
        let title: String
        let items: [ShortcutItem]
    }

    private var currentContextTab: ShortcutsTab {
        if viewModel.workspaceMode == .darkroom {
            return .darkroom
        } else if viewModel.isCompareMode {
            return .compare
        } else if viewModel.isFocusCullingMode {
            return .quickCull
        } else {
            return .lightTable
        }
    }

    private func tabTitle(_ tab: ShortcutsTab) -> String {
        switch tab {
        case .lightTable: return settings.t(.contactSheet)
        case .quickCull: return settings.t(.modeQuickCullBadge)
        case .compare: return settings.t(.modeCompareBadge)
        case .darkroom: return settings.t(.darkroom)
        }
    }

    private var columns: (left: [ShortcutGroup], right: [ShortcutGroup]) {
        switch selectedTab {
        case .lightTable:
            return (
                left: [
                    ShortcutGroup(
                        id: "lt-cull",
                        title: settings.t(.shortcutGroupCulling),
                        items: [
                            ShortcutItem(id: "lt-p", title: settings.t(.shortcutPickFrame), sequence: .single("P"), tint: BlixTheme.pickEmerald),
                            ShortcutItem(id: "lt-x", title: settings.t(.shortcutRejectFrame), sequence: .single("X"), tint: BlixTheme.safelightCrimson),
                            ShortcutItem(id: "lt-u", title: settings.t(.shortcutClearFlag), sequence: .single("U")),
                            ShortcutItem(id: "lt-15", title: settings.t(.shortcutSetRating), sequence: .range("1", "5")),
                            ShortcutItem(id: "lt-0", title: settings.t(.shortcutClearRating), sequence: .single("0"))
                        ]
                    ),
                    ShortcutGroup(
                        id: "lt-ws",
                        title: settings.t(.shortcutGroupWorkspace),
                        items: [
                            ShortcutItem(id: "lt-ret", title: settings.t(.shortcutOpenDarkroom), sequence: .single("↩")),
                            ShortcutItem(id: "lt-open", title: settings.t(.shortcutOpenFolder), sequence: .chord(["⇧", "⌘", "O"]))
                        ]
                    )
                ],
                right: [
                    ShortcutGroup(
                        id: "lt-browse",
                        title: settings.t(.shortcutGroupBrowse),
                        items: [
                            ShortcutItem(id: "lt-nav", title: settings.t(.shortcutNavigateFrames), sequence: .pair("←", "→")),
                            ShortcutItem(id: "lt-search", title: settings.t(.shortcutSearchFilename), sequence: .chord(["⌘", "F"])),
                            ShortcutItem(id: "lt-loupe", title: settings.t(.shortcutOpticalLoupe), sequence: .single("Z")),
                            ShortcutItem(id: "lt-strip", title: settings.t(.shortcutToggleFilmstrip), sequence: .single("T"))
                        ]
                    ),
                    ShortcutGroup(
                        id: "lt-modes",
                        title: settings.t(.shortcutGroupModes),
                        items: [
                            ShortcutItem(id: "lt-qc", title: settings.t(.shortcutEnterQuickCull), sequence: .single("F")),
                            ShortcutItem(id: "lt-cmp", title: settings.t(.shortcutCompareFrames), sequence: .single("C")),
                            ShortcutItem(id: "lt-dr", title: settings.t(.shortcutSwitchToDarkroom), sequence: .chord(["⌘", "2"]))
                        ]
                    )
                ]
            )

        case .quickCull:
            return (
                left: [
                    ShortcutGroup(
                        id: "qc-cull",
                        title: settings.t(.shortcutGroupQuickCull),
                        items: [
                            ShortcutItem(id: "qc-p", title: settings.t(.shortcutFocusPickAdvance), sequence: .alternatives([.single("P"), .single("↑")]), tint: BlixTheme.pickEmerald),
                            ShortcutItem(id: "qc-x", title: settings.t(.shortcutFocusRejectAdvance), sequence: .alternatives([.single("X"), .single("↓")]), tint: BlixTheme.safelightCrimson),
                            ShortcutItem(id: "qc-u", title: settings.t(.shortcutClearFlag), sequence: .single("U")),
                            ShortcutItem(id: "qc-undo", title: settings.t(.shortcutFocusUndoLast), sequence: .alternatives([.chord(["⌘", "Z"]), .single("⌫")])),
                            ShortcutItem(id: "qc-redo", title: settings.t(.shortcutFocusRedoLast), sequence: .chord(["⇧", "⌘", "Z"])),
                            ShortcutItem(id: "qc-rate", title: settings.t(.shortcutSetRating), sequence: .range("1", "5"))
                        ]
                    )
                ],
                right: [
                    ShortcutGroup(
                        id: "qc-nav",
                        title: settings.t(.shortcutGroupQuickNav),
                        items: [
                            ShortcutItem(id: "qc-skip", title: settings.t(.shortcutFocusSkipNav), sequence: .pair("←", "→")),
                            ShortcutItem(id: "qc-cmp", title: settings.t(.shortcutFocusCompareBurst), sequence: .single("C")),
                            ShortcutItem(id: "qc-loupe", title: settings.t(.shortcutOpticalLoupe), sequence: .single("Z")),
                            ShortcutItem(id: "qc-dr", title: settings.t(.shortcutOpenDarkroom), sequence: .single("↩")),
                            ShortcutItem(id: "qc-esc", title: settings.t(.shortcutFocusExit), sequence: .single("Esc"))
                        ]
                    )
                ]
            )

        case .compare:
            return (
                left: [
                    ShortcutGroup(
                        id: "cmp-sel",
                        title: settings.t(.shortcutGroupCompareSelect),
                        items: [
                            ShortcutItem(id: "cmp-14", title: settings.t(.shortcutCompareSelect), sequence: .range("1", "4")),
                            ShortcutItem(id: "cmp-lr", title: settings.t(.shortcutCompareFocusNav), sequence: .pair("←", "→")),
                            ShortcutItem(id: "cmp-p", title: settings.t(.shortcutComparePick), sequence: .alternatives([.single("P"), .single("↑")]), tint: BlixTheme.pickEmerald),
                            ShortcutItem(id: "cmp-x", title: settings.t(.shortcutCompareEliminate), sequence: .alternatives([.single("X"), .single("↓")]), tint: BlixTheme.safelightCrimson),
                            ShortcutItem(id: "cmp-undo", title: settings.t(.shortcutFocusUndoLast), sequence: .alternatives([.chord(["⌘", "Z"]), .single("⌫")]))
                        ]
                    )
                ],
                right: [
                    ShortcutGroup(
                        id: "cmp-tools",
                        title: settings.t(.shortcutGroupCompareTools),
                        items: [
                            ShortcutItem(id: "cmp-z", title: settings.t(.shortcutCompareSyncedLoupe), sequence: .single("Z")),
                            ShortcutItem(id: "cmp-add", title: settings.t(.shortcutCompareAddNext), sequence: .single("+")),
                            ShortcutItem(id: "cmp-ret", title: settings.t(.shortcutOpenDarkroom), sequence: .single("↩")),
                            ShortcutItem(id: "cmp-esc", title: settings.t(.shortcutCompareExit), sequence: .alternatives([.single("C"), .single("Esc")]))
                        ]
                    )
                ]
            )

        case .darkroom:
            return (
                left: [
                    ShortcutGroup(
                        id: "dr-browse",
                        title: settings.t(.shortcutGroupDarkroomBrowse),
                        items: [
                            ShortcutItem(id: "dr-lr", title: settings.t(.shortcutDarkroomSwitchFrame), sequence: .pair("←", "→")),
                            ShortcutItem(id: "dr-ud", title: settings.t(.shortcutDarkroomSwitchFilm), sequence: .pair("↑", "↓")),
                            ShortcutItem(id: "dr-ba", title: settings.t(.shortcutDarkroomBeforeAfter), sequence: .single("\\")),
                            ShortcutItem(id: "dr-z", title: settings.t(.shortcutOpticalLoupe), sequence: .single("Z")),
                            ShortcutItem(id: "dr-j", title: settings.t(.shortcutDarkroomClipping), sequence: .single("J"))
                        ]
                    ),
                    ShortcutGroup(
                        id: "dr-zoom",
                        title: settings.t(.shortcutGroupDarkroomZoom),
                        items: [
                            ShortcutItem(id: "dr-zin", title: settings.t(.shortcutDarkroomZoomIn), sequence: .chord(["⌘", "+"])),
                            ShortcutItem(id: "dr-zout", title: settings.t(.shortcutDarkroomZoomOut), sequence: .chord(["⌘", "-"])),
                            ShortcutItem(id: "dr-z0", title: settings.t(.shortcutDarkroomZoomReset), sequence: .chord(["⌘", "0"]))
                        ]
                    )
                ],
                right: [
                    ShortcutGroup(
                        id: "dr-edit",
                        title: settings.t(.shortcutGroupDarkroomEdit),
                        items: [
                            ShortcutItem(id: "dr-undo", title: settings.t(.shortcutDarkroomUndo), sequence: .chord(["⌘", "Z"])),
                            ShortcutItem(id: "dr-redo", title: settings.t(.shortcutDarkroomRedo), sequence: .chord(["⇧", "⌘", "Z"])),
                            ShortcutItem(id: "dr-reset", title: settings.t(.shortcutDarkroomResetAll), sequence: .chord(["⌘", "R"])),
                            ShortcutItem(id: "dr-print", title: settings.t(.shortcutDarkroomPrint), sequence: .chord(["⇧", "⌘", "E"]))
                        ]
                    ),
                    ShortcutGroup(
                        id: "dr-flag",
                        title: settings.t(.shortcutGroupDarkroomFlag),
                        items: [
                            ShortcutItem(id: "dr-p", title: settings.t(.shortcutPickFrame), sequence: .single("P"), tint: BlixTheme.pickEmerald),
                            ShortcutItem(id: "dr-x", title: settings.t(.shortcutRejectFrame), sequence: .single("X"), tint: BlixTheme.safelightCrimson),
                            ShortcutItem(id: "dr-lt", title: settings.t(.shortcutBackToLightTable), sequence: .chord(["⌘", "1"])),
                            ShortcutItem(id: "dr-set", title: settings.t(.shortcutOpenSettings), sequence: .chord(["⌘", ","]))
                        ]
                    )
                ]
            )
        }
    }

    var body: some View {
        ZStack {
            BlixTheme.obsidianBg.opacity(0.62)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    onDismiss()
                }

            VStack(spacing: 0) {
                headerBar

                BlixHairline()

                HStack(alignment: .top, spacing: 0) {
                    columnView(groups: columns.left)
                        .frame(maxWidth: .infinity, alignment: .topLeading)

                    BlixHairline(axis: .vertical)
                        .padding(.vertical, 14)

                    columnView(groups: columns.right)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 6)
                .background(BlixTheme.panelBg)

                BlixHairline()

                footerBar
            }
            .frame(width: 648)
            .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusPanel))
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                    .stroke(BlixTheme.strongBorder, lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(0.68), radius: 32, y: 14)
        }
        .onAppear {
            selectedTab = currentContextTab
            keyMonitor.install(onDismiss: onDismiss)
        }
        .onDisappear {
            keyMonitor.teardown()
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                BlixIconView(icon: .shortcuts, size: 14)
                    .foregroundStyle(BlixTheme.silverInk)
                Text(settings.t(.shortcutsOverlayTitle))
                    .font(BlixType.titleSmall)
                    .foregroundStyle(BlixTheme.paperIvory)
            }

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                ForEach(ShortcutsTab.allCases) { tab in
                    let isSelected = (selectedTab == tab)
                    let isCurrentContext = (currentContextTab == tab)
                    Button {
                        withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                            selectedTab = tab
                        }
                        BlixFeedback.shared.dialDetent()
                    } label: {
                        HStack(spacing: 5) {
                            if isCurrentContext {
                                Circle()
                                    .fill(BlixTheme.pickEmerald)
                                    .frame(width: 4.5, height: 4.5)
                            }
                            Text(tabTitle(tab))
                                .font(BlixType.bodySmall.weight(isSelected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? BlixTheme.paperIvory : BlixTheme.warmStone)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(
                            isSelected ? BlixTheme.elevatedBg : Color.clear,
                            in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl - 1)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: BlixTheme.radiusControl - 1)
                                .stroke(isSelected ? BlixTheme.strongBorder : Color.clear, lineWidth: 0.75)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl - 1))
                    }
                    .buttonStyle(.plain)
                    .blixCursor(.pointingHand)
                }
            }
            .padding(2)
            .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
            )

            BlixPillButton(
                nil,
                icon: .close,
                style: .ghost,
                compact: true
            ) {
                onDismiss()
            }
            .help(settings.t(.shortcutFooterCloseHint))
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
        .blixTopPlate()
    }

    private func columnView(groups: [ShortcutGroup]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        Group {
                            if group.title.containsCJK {
                                Text(group.title)
                                    .font(BlixType.caption.weight(.semibold))
                                    .tracking(0.4)
                            } else {
                                Text(group.title)
                                    .blixEngraving(size: 10, tracking: 0.65, uppercase: true)
                            }
                        }
                        .foregroundStyle(BlixTheme.warmStone)
                        .fixedSize()

                        BlixHairline(color: BlixTheme.hairline.opacity(0.7))
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 2)

                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(group.items) { item in
                            ShortcutOverlayRowView(
                                title: item.title,
                                sequence: item.sequence,
                                tint: item.tint
                            )
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var footerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 6) {
                BlixIconView(icon: .opticalLoupe, size: 12)
                    .foregroundStyle(BlixTheme.mutedStone)
                Text(settings.t(.shortcutFooterLoupeTip))
                    .font(BlixType.caption)
                    .foregroundStyle(BlixTheme.warmStone)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 5) {
                    BlixKeycap(label: "?", compact: true)
                    Text(settings.t(.shortcutFooterToggleHint))
                        .font(BlixType.caption)
                        .foregroundStyle(BlixTheme.warmStone)
                }

                HStack(spacing: 5) {
                    BlixKeycap(label: "Esc", compact: true)
                    Text(settings.t(.shortcutFooterCloseHint))
                        .font(BlixType.caption)
                        .foregroundStyle(BlixTheme.warmStone)
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(BlixTheme.recessBg)
    }
}

private struct ShortcutOverlayRowView: View {
    let title: String
    let sequence: BlixKeySequence
    var tint: Color? = nil

    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(BlixType.bodySmall)
                .foregroundStyle(isHovered ? BlixTheme.paperIvory : BlixTheme.silverInk)
                .lineLimit(1)

            Spacer(minLength: 8)

            BlixKeySequenceView(sequence: sequence, compact: false, tint: tint)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(
            isHovered ? BlixTheme.hoverFill : Color.clear,
            in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
        )
        .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
