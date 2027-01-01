import SwiftUI
import AppKit
import UniformTypeIdentifiers
import BlixCore

private struct MainWindowWidthPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 1440
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct MainView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var workspaceTransitionNS
    @FocusState private var isDarkroomFocused: Bool

    @State private var isDropTargeted = false
    @State private var welcomeEntered = false
    @State private var isWindowFullScreen = false
    @State private var windowWidth: CGFloat = 1440

    // Stage 4 Light Table -> Darkroom spatial handoff proxy state
    @State private var transitionSettledForDarkroom = false
    @State private var transitionProxyOpacity: Double = 1.0
    @State private var transitionFadeTask: Task<Void, Never>?
    @State private var darkroomKeyUpMonitor: Any?

    private var isCompactWidth: Bool {
        windowWidth < 1240
    }

    private var isCurrentEventKeyRepeat: Bool {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
        return event.isARepeat
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            BlixHairline()

            ZStack {
                if viewModel.rolls.isEmpty && viewModel.libraryItems.isEmpty && viewModel.metadata == nil {
                    emptyStateView
                } else if viewModel.workspaceMode == .contactSheet {
                    ContactSheetView(
                        viewModel: viewModel,
                        settings: settings,
                        workspaceTransitionNamespace: workspaceTransitionNS
                    )
                    .transition(.opacity)
                } else {
                    darkroomWorkspace
                        .transition(.opacity)
                }
            }
            .animation(
                BlixMotion.resolve(BlixMotion.transport, reduceMotion: reduceMotion),
                value: viewModel.workspaceMode
            )
        }
        .background(BlixTheme.obsidianBg)
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: MainWindowWidthPreferenceKey.self, value: geo.size.width)
            }
        )
        .onPreferenceChange(MainWindowWidthPreferenceKey.self) { width in
            if abs(windowWidth - width) > 0.5 {
                windowWidth = width
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: viewModel.workspaceMode) { oldMode, newMode in
            viewModel.showShortcutsPopover = false
            handleWorkspaceModeTransition(from: oldMode, to: newMode)
        }
        .onChange(of: viewModel.selectedItemURL) { _, _ in
            if viewModel.workspaceMode == .darkroom && !transitionSettledForDarkroom {
                transitionFadeTask?.cancel()
                transitionFadeTask = nil
                transitionSettledForDarkroom = true
                transitionProxyOpacity = 0.0
            }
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
        transitionFadeTask?.cancel()
        transitionFadeTask = nil

        if newMode == .contactSheet {
            transitionSettledForDarkroom = false
            transitionProxyOpacity = 1.0
            return
        }

        // Entering Darkroom from Light Table
        if reduceMotion {
            transitionSettledForDarkroom = true
            transitionProxyOpacity = 0.0
            return
        }

        transitionSettledForDarkroom = false
        transitionProxyOpacity = 1.0

        transitionFadeTask = Task { @MainActor in
            // Allow matchedGeometryEffect flight to settle into the Darkroom easel (~200ms)
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }

            // Briefly wait for Metal canvas texture if still finishing initial proxy upload (capped at 400ms)
            var extraWaited = 0
            while viewModel.displayTexture == nil && extraWaited < 400 {
                try? await Task.sleep(nanoseconds: 25_000_000)
                guard !Task.isCancelled else { return }
                extraWaited += 25
            }

            withAnimation(.easeOut(duration: 0.16)) {
                transitionProxyOpacity = 0.0
            }
            try? await Task.sleep(nanoseconds: 170_000_000)
            guard !Task.isCancelled else { return }
            transitionSettledForDarkroom = true
        }
    }

    // MARK: - Unified Titlebar & Darkroom Chrome (§3.1)

    private var workspaceModeBinding: Binding<WorkspaceMode> {
        Binding(
            get: { viewModel.workspaceMode },
            set: { newMode in
                if newMode == .darkroom {
                    withAnimation(BlixMotion.resolve(BlixMotion.transport, reduceMotion: reduceMotion)) {
                        viewModel.enterDarkroom()
                    }
                } else {
                    withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                        viewModel.workspaceMode = newMode
                    }
                }
            }
        )
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: isCompactWidth ? 8 : 12) {
            // Top-Plate Nameplate: preserved canister mark + engraved uppercase BLIX
            HStack(alignment: .center, spacing: 7) {
                if let icon = Self.appIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 18, height: 18)
                } else {
                    Image(systemName: "film.stack")
                        .font(BlixType.body)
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
                            systemImage: "light.panel"
                        ),
                        ModeDialItem(
                            id: WorkspaceMode.darkroom,
                            title: settings.t(.darkroom),
                            systemImage: "camera.filters"
                        )
                    ],
                    compactIconOnly: isCompactWidth,
                    style: .topBar
                )
                .accessibilityLabel(settings.t(.modeDialWorkspaceLabel))

                // Fixed-position compact film-reminder capsule visible in BOTH Light Table & Darkroom
                if let roll = viewModel.activeRoll {
                    TopBarFilmReminderCapsule(
                        title: roll.title,
                        isOffline: !roll.isAvailable,
                        maxWidth: isCompactWidth ? 116 : 168,
                        helpText: viewModel.workspaceMode == .darkroom
                            ? settings.t(.contactSheet)
                            : settings.t(.toggleSidebar)
                    ) {
                        if viewModel.workspaceMode == .darkroom {
                            withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                                viewModel.workspaceMode = .contactSheet
                            }
                        } else if !viewModel.isFocusCullingMode {
                            withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                                viewModel.showRollsSidebar.toggle()
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: isCompactWidth ? 6 : 8) {
                if viewModel.workspaceMode == .darkroom && viewModel.metadata != nil {
                    HStack(spacing: 4) {
                        BlixPillButton(
                            nil,
                            icon: "arrow.uturn.backward",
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
                            icon: "arrow.uturn.forward",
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
                        isCompactWidth ? nil : (viewModel.showBefore ? settings.t(.before) : settings.t(.after)),
                        icon: "eye",
                        style: .subtle,
                        isActive: viewModel.showBefore,
                        compact: true
                    ) {
                        viewModel.showBefore.toggle()
                    }
                    .help("\(settings.t(.before)) / \(settings.t(.after)) (\\)")

                    BlixPillButton(
                        isCompactWidth ? nil : settings.t(.reset),
                        icon: "arrow.counterclockwise",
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
                        icon: "keyboard",
                        style: .ghost,
                        isActive: viewModel.showShortcutsPopover,
                        compact: true,
                        showActiveDot: false
                    ) {
                        viewModel.showShortcutsPopover.toggle()
                    }
                    .help(settings.t(.shortcutsHelpTooltip))
                    .accessibilityLabel(settings.t(.shortcutsHelpTitle))
                    .popover(isPresented: $viewModel.showShortcutsPopover, arrowEdge: .bottom) {
                        BlixShortcutsPopover(viewModel: viewModel, settings: settings)
                    }
                }

                BlixPillButton(
                    nil,
                    icon: "gearshape",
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

                                // Stage 4 Transition #1 proxy: lightweight thumbnail flies into the easel and crossfades to live Metal
                                if !transitionSettledForDarkroom,
                                   !reduceMotion,
                                   let url = viewModel.selectedItemURL,
                                   let thumb = viewModel.displayThumbnail(for: url) {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .matchedGeometryEffect(
                                            id: "blix-active-frame-\(url.path)",
                                            in: workspaceTransitionNS,
                                            isSource: true
                                        )
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .opacity(transitionProxyOpacity)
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

                    if settings.showFilmstrip && viewModel.darkroomItems.count > 1 {
                        BlixHairline()
                        FilmstripView(viewModel: viewModel, settings: settings)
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
            if viewModel.showShortcutsPopover {
                viewModel.showShortcutsPopover = false
                return .handled
            }
            return .ignored
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "?")) { _ in
            guard !(NSApp.keyWindow?.firstResponder is NSTextView) else { return .ignored }
            viewModel.showShortcutsPopover.toggle()
            return .handled
        }
        .onAppear {
            installDarkroomKeyUpMonitor()
            acquireDarkroomInitialFocus()
        }
        .onDisappear {
            isDarkroomFocused = false
            removeDarkroomKeyUpMonitor()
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

    // MARK: - Darkroom Bottom Status Bar (Fixed Height, Lens-Barrel Engraving, Sole Vermilion ShutterButton)

    private var darkroomBottomStatusBar: some View {
        HStack(alignment: .center, spacing: 10) {
            if let meta = viewModel.activeDarkroomMetadata {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "camera.aperture")
                        .font(BlixType.caption)
                        .foregroundStyle(BlixTheme.mutedStone)
                        .frame(height: 16)
                    Text(meta.summaryLine)
                        .blixEngraving(size: 10, tracking: 0.35)
                        .foregroundStyle(BlixTheme.warmStone)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .layoutPriority(0)
            }

            Spacer(minLength: 8)

            HStack(alignment: .center, spacing: 10) {
                if let item = viewModel.selectedLibraryItem {
                    HStack(alignment: .center, spacing: 8) {
                        Button {
                            viewModel.setFlag(item.flag == .picked ? .unflagged : .picked)
                        } label: {
                            Image(systemName: "flag.fill")
                                .font(BlixType.caption)
                                .foregroundStyle(item.flag == .picked ? BlixTheme.pickEmerald : BlixTheme.mutedStone)
                                .frame(width: 14, height: 16)
                        }
                        .buttonStyle(.plain)
                        .blixCursor(.pointingHand)
                        .help(settings.t(.pickAction))

                        Button {
                            viewModel.setFlag(item.flag == .rejected ? .unflagged : .rejected)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(BlixType.caption)
                                .foregroundStyle(item.flag == .rejected ? BlixTheme.safelightCrimson : BlixTheme.mutedStone)
                                .frame(width: 14, height: 16)
                        }
                        .buttonStyle(.plain)
                        .blixCursor(.pointingHand)
                        .help(settings.t(.rejectAction))

                        HStack(alignment: .center, spacing: 2.5) {
                            ForEach(1...5, id: \.self) { star in
                                Image(systemName: star <= item.rating ? "star.fill" : "star")
                                    .font(BlixType.caption)
                                    .foregroundStyle(star <= item.rating ? BlixTheme.rebateInk : BlixTheme.mutedStone)
                                    .frame(height: 16)
                                    .onTapGesture {
                                        viewModel.setRating(item.rating == star ? 0 : star)
                                    }
                                    .blixCursor(.pointingHand)
                            }
                        }
                    }
                }

                if let lut = viewModel.activeLUT {
                    if viewModel.selectedLibraryItem != nil {
                        BlixHairline(axis: .vertical)
                            .frame(height: 12)
                    }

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
                    }
                    .frame(maxWidth: isCompactWidth ? 128 : 188, minHeight: 16, alignment: .leading)
                }

                if viewModel.activeDarkroomMetadata != nil || viewModel.metadata != nil {
                    BlixHairline(axis: .vertical)
                        .frame(height: 12)

                    inlineZoomControls

                    BlixHairline(axis: .vertical)
                        .frame(height: 12)

                    // Sole vermilion element in Darkroom
                    ShutterButton(
                        title: settings.t(.printAction),
                        systemImage: "photo.artframe",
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
                            systemImage: "folder.badge.plus",
                            shortcutHint: "⇧⌘O",
                            sound: .leverWind
                        ) {
                            viewModel.openFolderDialog()
                        }

                        BlixPillButton(
                            settings.t(.openSingleRAWBtn),
                            icon: "photo",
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
            TelemetryLoupeButton(
                label: viewModel.loupeMagnification.label,
                isActive: viewModel.isOpticalLoupeActive && !viewModel.isCropping,
                isDisabled: viewModel.isCropping,
                helpText: settings.t(.opticalLoupeHint)
            ) {
                viewModel.toggleOpticalLoupe()
            }
            .contextMenu {
                ForEach(LoupeMagnification.allCases) { mag in
                    Button(mag.label) {
                        viewModel.loupeMagnification = mag
                        if !viewModel.isCropping {
                            viewModel.isOpticalLoupeActive = true
                        }
                    }
                }
            }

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
            .frame(width: 50, height: 20, alignment: .center)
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
            .frame(width: 32, height: 20, alignment: .center)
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

// MARK: - Top-Bar Fixed Film Reminder Capsule (§3.1)

private struct TopBarFilmReminderCapsule: View {
    let title: String
    let isOffline: Bool
    let maxWidth: CGFloat
    let helpText: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                // Compact upright 35mm canister glyph (flat geometry, zero vermilion)
                TopBarMiniCanisterIcon(isHovered: isHovered, isOffline: isOffline)

                Text(title)
                    .font(BlixType.bodySmall.weight(.medium))
                    .foregroundStyle(
                        isOffline
                            ? BlixTheme.safelightCrimson
                            : (isHovered ? BlixTheme.paperIvory : BlixTheme.silverInk)
                    )
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 9)
            .frame(height: BlixTheme.controlHeightCompact)
            .frame(maxWidth: maxWidth, alignment: .leading)
            .background(
                isHovered ? BlixTheme.elevatedBg : BlixTheme.recessBg,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(
                        isHovered ? BlixTheme.strongBorder : BlixTheme.subtleBorder,
                        lineWidth: 0.75
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .blixCursor(.pointingHand)
        .help(helpText)
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.12), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

private struct TopBarMiniCanisterIcon: View {
    let isHovered: Bool
    let isOffline: Bool

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(isHovered ? BlixTheme.silverInk : BlixTheme.warmStone)
                .frame(width: 4, height: 1.5)
            RoundedRectangle(cornerRadius: 1)
                .fill(isOffline ? BlixTheme.safelightCrimson.opacity(0.8) : (isHovered ? BlixTheme.paperIvory.opacity(0.85) : BlixTheme.silverInk.opacity(0.65)))
                .frame(width: 8, height: 9.5)
                .overlay(
                    Rectangle()
                        .fill(BlixTheme.recessBg.opacity(0.75))
                        .frame(width: 5, height: 2)
                        .offset(y: -1.5)
                )
        }
        .frame(width: 9, height: 12)
    }
}

// MARK: - Telemetry Bar Optical Loupe Toggle (Neutral Active State, Zero Vermilion)

private struct TelemetryLoupeButton: View {
    let label: String
    let isActive: Bool
    let isDisabled: Bool
    let helpText: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(BlixType.caption.weight(isActive ? .semibold : .medium))
                Text(label)
                    .blixEngraving(size: 10, tracking: 0.3)
            }
            .foregroundStyle(
                isDisabled
                    ? BlixTheme.mutedStone
                    : (isActive
                        ? BlixTheme.paperIvory
                        : (isHovered ? BlixTheme.silverInk : BlixTheme.warmStone))
            )
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(
                isActive && !isDisabled
                    ? (isHovered ? BlixTheme.controlHoverBg : BlixTheme.elevatedBg)
                    : (isHovered && !isDisabled ? BlixTheme.hoverFill : Color.clear),
                in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
            )
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .stroke(isActive && !isDisabled ? BlixTheme.strongBorder : Color.clear, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.35 : 1.0)
        .blixCursor(.pointingHand, isEnabled: !isDisabled)
        .help(helpText)
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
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

// MARK: - Contextual Keyboard Shortcuts Popover (?)

private struct BlixShortcutsPopover: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings

    private struct ShortcutRow: Identifiable {
        let id = UUID()
        let keys: String
        let description: String
    }

    private var modeBadge: String {
        if viewModel.workspaceMode == .darkroom {
            return settings.t(.darkroom)
        } else if viewModel.isCompareMode {
            return settings.t(.modeCompareBadge)
        } else if viewModel.isFocusCullingMode {
            return settings.t(.modeQuickCullBadge)
        } else {
            return settings.t(.contactSheet)
        }
    }

    private var rows: [ShortcutRow] {
        if viewModel.workspaceMode == .darkroom {
            return [
                ShortcutRow(keys: "← / → · ↑ / ↓", description: settings.t(.shortcutDarkroomNav)),
                ShortcutRow(keys: "\\", description: settings.t(.shortcutDarkroomBeforeAfter)),
                ShortcutRow(keys: "Z · J", description: settings.t(.shortcutDarkroomLoupeClip)),
                ShortcutRow(keys: "⌘Z / ⇧⌘Z", description: settings.t(.shortcutDarkroomUndoRedo)),
                ShortcutRow(keys: "⌘+ / ⌘- / ⌘0", description: settings.t(.shortcutDarkroomZoom)),
                ShortcutRow(keys: "⇧⌘E", description: settings.t(.shortcutDarkroomPrint))
            ]
        } else if viewModel.isCompareMode {
            return [
                ShortcutRow(keys: "1 – 4", description: settings.t(.shortcutCompareSelect)),
                ShortcutRow(keys: "P · X", description: settings.t(.shortcutComparePickElim)),
                ShortcutRow(keys: "Z", description: settings.t(.shortcutCompareSyncedLoupe)),
                ShortcutRow(keys: "+", description: settings.t(.shortcutCompareAddNext)),
                ShortcutRow(keys: "C / Esc", description: settings.t(.shortcutExitMode))
            ]
        } else if viewModel.isFocusCullingMode {
            return [
                ShortcutRow(keys: "P / ↑", description: settings.t(.shortcutFocusPickAdvance)),
                ShortcutRow(keys: "X / ↓", description: settings.t(.shortcutFocusRejectAdvance)),
                ShortcutRow(keys: "→ · Delete", description: settings.t(.shortcutFocusSkipUndo)),
                ShortcutRow(keys: "C · Z", description: settings.t(.shortcutFocusCompareLoupe)),
                ShortcutRow(keys: "Esc", description: settings.t(.shortcutExitMode))
            ]
        } else {
            return [
                ShortcutRow(keys: "← / →", description: settings.t(.shortcutNavigateFrames)),
                ShortcutRow(keys: "P · X · U", description: settings.t(.shortcutPickRejectUnflag)),
                ShortcutRow(keys: "1 – 5", description: settings.t(.shortcutRateStars)),
                ShortcutRow(keys: "T", description: settings.t(.shortcutToggleFilmstrip)),
                ShortcutRow(keys: "Z", description: settings.t(.shortcutOpticalLoupe)),
                ShortcutRow(keys: "C · F", description: settings.t(.shortcutCompareAndQuickCull)),
                ShortcutRow(keys: "Return", description: settings.t(.shortcutOpenDarkroom))
            ]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(settings.t(.shortcutsHelpTitle))
                    .font(BlixType.titleSmall)
                    .foregroundStyle(BlixTheme.paperIvory)

                Spacer(minLength: 12)

                BlixMicroBadge(text: modeBadge)
            }

            BlixHairline()

            VStack(alignment: .leading, spacing: 7) {
                ForEach(rows) { row in
                    HStack(alignment: .center, spacing: 12) {
                        Text(row.keys)
                            .blixEngraving(size: 10, tracking: 0.3)
                            .foregroundStyle(BlixTheme.paperIvory)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 74, minHeight: 20)
                            .background(
                                BlixTheme.recessBg,
                                in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                    .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
                            )

                        Text(row.description)
                            .font(BlixType.bodySmall)
                            .foregroundStyle(BlixTheme.silverInk)
                            .lineLimit(1)

                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(14)
        .frame(minWidth: 276)
        .background(BlixTheme.panelBg)
        .preferredColorScheme(.dark)
    }
}
