import SwiftUI
import AppKit
import CoreGraphics
import BlixCore

private struct MeasuredPhotoFrame: Equatable {
    let url: URL?
    let rect: CGRect

    static let empty = MeasuredPhotoFrame(url: nil, rect: .zero)
}

private struct LightTablePhotoFramePreferenceKey: PreferenceKey {
    static let defaultValue: MeasuredPhotoFrame = .empty
    static func reduce(value: inout MeasuredPhotoFrame, nextValue: () -> MeasuredPhotoFrame) {
        let next = nextValue()
        if !next.rect.isEmpty {
            value = next
        }
    }
}

private struct LightTableStageBoundsPreferenceKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isEmpty {
            value = next
        }
    }
}

private struct OutgoingSlideDescriptor {
    let image: NSImage
    let item: FilmFrame?
    let filmStock: CuratedFilmStock?
    let captureDate: String?
    let captureISO: Int?
}

/// Leak-proof window-scoped local `NSEvent` monitor for ContactSheetView:
/// 1. `.keyUp` for `←` (`123`) and `→` (`124`) so holding an arrow key in Tier 2 rapid browse triggers
///    the closing `cueDrop` landing + `slideDrop` immediately upon release.
/// 2. `.keyDown` for `⌫` (`51`) in Quick Culling / Compare Mode so pressing Delete reliably undoes the
///    previous culling action even when SwiftUI focus was momentarily cleared by clicking a toolbar button.
@MainActor
private final class ContactSheetKeyMonitor: ObservableObject {
    private var keyUpMonitor: Any?
    private var keyDownMonitor: Any?
    /// Value-type window identity (`NSWindow.windowNumber`) avoids `objc_storeWeak` crashes
    /// when SwiftUI's `FirstResponderObserver` fires during `-[NSWindow dealloc]`.
    var hostWindowNumber: Int?

    func install(
        onArrowKeyUp: @escaping @MainActor () -> Void,
        onQuickCullDeleteKeyDown: @escaping @MainActor (_ isRepeat: Bool) -> Bool
    ) {
        if keyUpMonitor == nil {
            keyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { event in
                if event.keyCode == 123 || event.keyCode == 124 {
                    MainActor.assumeIsolated {
                        onArrowKeyUp()
                    }
                }
                return event
            }
        }
        if keyDownMonitor == nil {
            keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 51 else { return event }
                let isRepeat = event.isARepeat
                let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
                guard mods.isEmpty else { return event }
                let consumed: Bool = MainActor.assumeIsolated {
                    guard let self,
                          let win = event.window,
                          (self.hostWindowNumber == nil || win.windowNumber == self.hostWindowNumber),
                          win.isKeyWindow,
                          win.attachedSheet == nil,
                          win.sheetParent == nil,
                          NSApp.modalWindow == nil,
                          !(win.firstResponder is NSText) else {
                        return false
                    }
                    let id = win.identifier?.rawValue ?? ""
                    if id.hasPrefix(BlixWindowID.settings) || id.hasPrefix(BlixWindowID.about) {
                        return false
                    }
                    return onQuickCullDeleteKeyDown(isRepeat)
                }
                return consumed ? nil : event
            }
        }
    }

    func teardown() {
        if let keyUpMonitor {
            NSEvent.removeMonitor(keyUpMonitor)
            self.keyUpMonitor = nil
        }
        if let keyDownMonitor {
            NSEvent.removeMonitor(keyDownMonitor)
            self.keyDownMonitor = nil
        }
    }

    deinit {
        if let keyUpMonitor {
            NSEvent.removeMonitor(keyUpMonitor)
        }
        if let keyDownMonitor {
            NSEvent.removeMonitor(keyDownMonitor)
        }
    }
}

private struct ContactSheetWindowAnchor: NSViewRepresentable {
    let onWindowNumberResolved: (Int?) -> Void

    final class AnchorView: NSView {
        var onWindowNumberResolved: ((Int?) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowNumberResolved?(window?.windowNumber)
        }
    }

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.onWindowNumberResolved = onWindowNumberResolved
        return view
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {
        nsView.onWindowNumberResolved = onWindowNumberResolved
    }
}

private struct TweezersFlightState: Identifiable {
    let id: UUID
    let targetURL: URL
    let fallbackImage: NSImage
    let sourceFrame: CGRect
    let fallbackDestFrame: CGRect
    let isLit: Bool
}

struct ContactSheetView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings: AppSettings

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var gridLightboxNamespace
    @FocusState private var isFocused: Bool
    @FocusState private var isSearchFieldFocused: Bool
    @StateObject private var keyMonitor = ContactSheetKeyMonitor()

    @State private var hoveredItemURL: URL?
    @State private var hoveredFilter: FlagFilter?
    @State private var lastGridTap: (url: URL, time: Date)?
    @State private var syncedCompareLoupeUV: CGPoint?
    @State private var diffuserBrightness: Double
    @State private var ignitionTask: Task<Void, Never>?

    // §3.2 ③ Tier 3 Tweezers flight coordination (backlight stays 100% constant during frame switches)
    @State private var measuredPhotoFrame: MeasuredPhotoFrame = .empty
    @State private var lightTableStageBounds: CGRect = .zero
    @State private var activeTweezersFlight: TweezersFlightState?
    @State private var tweezersProgress: CGFloat = 0
    @State private var tweezersTask: Task<Void, Never>?
    @State private var lastHandledSwitchID: UUID?
    @State private var lastHandledRapidSettledToken: UUID?

    init(
        viewModel: EditorViewModel,
        settings: AppSettings
    ) {
        self.viewModel = viewModel
        self.settings = settings
        self._diffuserBrightness = State(initialValue: viewModel.isLightTableLit ? 1.0 : 0.0)
        self._lastHandledSwitchID = State(initialValue: viewModel.lastFrameSwitch?.id)
        self._lastHandledRapidSettledToken = State(initialValue: viewModel.rapidBrowseSettledToken)
    }

    private static let unlitStagePadding: CGFloat = 12

    private var isTextEditingActive: Bool {
        isSearchFieldFocused || (NSApp.keyWindow?.firstResponder is NSTextView)
    }

    private var isSearchBarVisible: Bool {
        viewModel.canUseLightTableSearch && (viewModel.isLightTableSearchPresented || !viewModel.filter.searchText.isEmpty)
    }

    private var isPersistentShortcutDockVisible: Bool {
        let isRollOffline = viewModel.activeRoll.map { !$0.isAvailable } ?? false
        guard !isRollOffline else { return false }
        if viewModel.isCompareMode { return true }
        return viewModel.isFocusCullingMode && !viewModel.isCullingSummaryVisible
    }

    private func openAndFocusSearch() {
        withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
            viewModel.openLightTableSearch()
        }
        DispatchQueue.main.async {
            isSearchFieldFocused = true
        }
    }

    private func dismissLightTableSearch(clearQuery: Bool = true) {
        isSearchFieldFocused = false
        withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
            viewModel.closeLightTableSearch(clearQuery: clearQuery)
        }
        DispatchQueue.main.async {
            isFocused = true
        }
    }

    private var loupeModeBinding: Binding<Bool> {
        Binding(
            get: { viewModel.isLoupeMode },
            set: { newVal in
                guard viewModel.isLoupeMode != newVal else { return }
                withAnimation(BlixMotion.resolve(BlixMotion.lever, reduceMotion: reduceMotion)) {
                    viewModel.isLoupeMode = newVal
                }
                if newVal, let url = viewModel.selectedItemURL {
                    viewModel.loadLoupePreview(for: url)
                }
            }
        )
    }

    var body: some View {
        applyKeyHandlers(
            applyStateObservers(
                rootLayout
                    .focusable()
                    .focusEffectDisabled()
                    .focused($isFocused)
            )
        )
    }

    private var rootLayout: some View {
        HStack(spacing: 0) {
            if !viewModel.isFocusCullingMode && viewModel.showRollsSidebar && !viewModel.rolls.isEmpty {
                RollsSidebarView(viewModel: viewModel, settings: settings)
                BlixHairline(axis: .vertical)
            }

            VStack(spacing: 0) {
                if viewModel.isFocusCullingMode {
                    focusCullingTopBar
                } else {
                    cullingToolbar
                }

                if isSearchBarVisible {
                    lightTableSearchBar
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                stageContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if isPersistentShortcutDockVisible {
                    BlixHairline()
                    persistentShortcutDock
                }
            }
            .background(BlixTheme.obsidianBg)
            .animation(
                BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion),
                value: isSearchBarVisible
            )
        }
    }

    private var stageContent: some View {
        ZStack {
            if let roll = viewModel.activeRoll, !roll.isAvailable {
                offlineRollState(roll)
            } else if viewModel.isCullingSummaryVisible {
                cullingSummaryView
            } else if viewModel.isCompareMode {
                compareLightTableView
            } else if viewModel.filteredItems.isEmpty {
                emptyFilterState
            } else if viewModel.isLoupeMode || viewModel.isFocusCullingMode {
                loupeLightTable
            } else {
                contactSheetGrid
            }
        }
    }

    private func acquireContactSheetFocus() {
        let applyFocus = {
            guard viewModel.workspaceMode == .contactSheet,
                  !isSearchFieldFocused,
                  !viewModel.showShortcutsPopover,
                  !viewModel.showRejectReviewSheet,
                  !viewModel.showExportSheet,
                  !(NSApp.keyWindow?.firstResponder is NSText),
                  NSApp.keyWindow?.attachedSheet == nil,
                  NSApp.keyWindow?.sheetParent == nil else {
                return
            }
            isFocused = true
        }
        applyFocus()
        DispatchQueue.main.async {
            applyFocus()
        }
    }

    private func flagShortLabel(_ flag: PickFlag) -> String {
        switch flag {
        case .picked: return settings.t(.filterPicked)
        case .rejected: return settings.t(.filterRejected)
        case .unflagged: return settings.t(.filterUnflagged)
        }
    }

    private func ratingShortLabel(_ rating: Int) -> String {
        rating > 0
            ? String(format: settings.t(.cullRatingLabelFmt), rating)
            : settings.t(.cullNoRatingLabel)
    }

    private var undoCullHelpText: String {
        guard let entry = viewModel.nextUndoableCullEntry else {
            return settings.t(.undoCullTooltip)
        }
        let codePrefix = viewModel.libraryItems.first(where: { $0.url == entry.url }).map { "\($0.frameCode) " } ?? ""
        let transition: String
        switch entry.operation {
        case .flag(let previous, let current):
            transition = "\(codePrefix)\(flagShortLabel(current)) → \(flagShortLabel(previous))"
        case .rating(let previous, let current):
            transition = "\(codePrefix)\(ratingShortLabel(current)) → \(ratingShortLabel(previous))"
        }
        return String(format: settings.t(.undoCullTooltipDetailFmt), transition)
    }

    private func undoFeedbackMessage(for feedback: FocusCullingUndoFeedback) -> (text: String, accent: Color) {
        let prefix = settings.t(feedback.isRedo ? .cullRedoPrefix : .cullUndoPrefix)
        let codePart = feedback.frameCode.map { " \($0)" } ?? ""

        switch feedback.operation {
        case .flag(let previous, let current):
            let effective = feedback.isRedo ? current : previous
            let detail: String
            let accent: Color
            switch effective {
            case .picked:
                detail = feedback.isRedo ? settings.t(.filterPicked) : settings.t(.cullRestorePicked)
                accent = BlixTheme.pickEmerald
            case .rejected:
                detail = feedback.isRedo ? settings.t(.filterRejected) : settings.t(.cullRestoreRejected)
                accent = BlixTheme.safelightCrimson
            case .unflagged:
                detail = feedback.isRedo ? settings.t(.filterUnflagged) : settings.t(.cullRestoreUnflagged)
                accent = BlixTheme.paperIvory
            }
            return ("\(prefix)\(codePart) · \(detail)", accent)

        case .rating(let previous, let current):
            let effective = feedback.isRedo ? current : previous
            let detail: String
            if effective > 0 {
                detail = feedback.isRedo
                    ? String(format: settings.t(.cullRatingLabelFmt), effective)
                    : String(format: settings.t(.cullRestoreRatingFmt), effective)
            } else {
                detail = settings.t(.cullRestoreRatingCleared)
            }
            return ("\(prefix)\(codePart) · \(detail)", BlixTheme.rebateInk)
        }
    }

    @ViewBuilder
    private var cullUndoFeedbackOverlay: some View {
        if let feedback = viewModel.focusCullingUndoFeedback {
            let resolved = undoFeedbackMessage(for: feedback)
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    HStack(spacing: 6) {
                        BlixIconView(
                            icon: feedback.isRedo ? .redo : .undo,
                            size: 12,
                            isActive: true,
                            weight: .semibold
                        )
                        Text(resolved.text)
                            .font(BlixType.bodySmall.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(resolved.accent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        BlixTheme.obsidianBg.opacity(0.92),
                        in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                            .stroke(resolved.accent.opacity(0.45), lineWidth: 0.9)
                    )
                    .shadow(color: .black.opacity(0.40), radius: 10, y: 4)
                    .padding(20)
                }
            }
            .transition(.opacity)
            .allowsHitTesting(false)
        }
    }

    private func applyStateObservers<V: View>(_ content: V) -> some View {
        content
            .background(
                ContactSheetWindowAnchor { winNum in
                    keyMonitor.hostWindowNumber = winNum
                }
                .allowsHitTesting(false)
            )
            .onAppear {
                acquireContactSheetFocus()
                diffuserBrightness = viewModel.isLightTableLit ? 1.0 : 0.0
                lastHandledSwitchID = viewModel.lastFrameSwitch?.id
                lastHandledRapidSettledToken = viewModel.rapidBrowseSettledToken
                keyMonitor.install(
                    onArrowKeyUp: { [weak viewModel] in
                        viewModel?.endRapidBrowseIfNeeded()
                    },
                    onQuickCullDeleteKeyDown: { [weak viewModel] isRepeat in
                        guard let vm = viewModel,
                              vm.workspaceMode == .contactSheet,
                              (vm.isFocusCullingMode || vm.isCompareMode),
                              !vm.showShortcutsPopover,
                              !vm.showExportSheet,
                              !vm.showRejectReviewSheet,
                              !vm.isSearchInputFocused else {
                            return false
                        }
                        if !isRepeat && vm.canUndoCull {
                            vm.undoLastCull()
                        }
                        return true
                    }
                )
            }
            .onDisappear {
                keyMonitor.teardown()
                ignitionTask?.cancel()
                ignitionTask = nil
                cancelStageSwitchTasks()
                viewModel.isSearchInputFocused = false
                if viewModel.workspaceMode != .contactSheet {
                    viewModel.cleanupAfterLeavingLightTableView()
                }
            }
            .onChange(of: isSearchFieldFocused) { _, focused in
                viewModel.isSearchInputFocused = focused
            }
            .onChange(of: viewModel.lightTableSearchFocusToken) { _, _ in
                guard isSearchBarVisible else { return }
                DispatchQueue.main.async {
                    isSearchFieldFocused = true
                }
            }
            .onChange(of: isSearchBarVisible) { _, _ in
                cancelStageSwitchTasks()
            }
            .onChange(of: viewModel.showShortcutsPopover) { _, showing in
                if showing && isSearchFieldFocused {
                    isSearchFieldFocused = false
                } else if !showing {
                    acquireContactSheetFocus()
                }
            }
            .onChange(of: viewModel.showRejectReviewSheet) { _, showing in
                if !showing {
                    acquireContactSheetFocus()
                }
            }
            .onChange(of: viewModel.isFocusCullingMode) { _, _ in
                acquireContactSheetFocus()
            }
            .onChange(of: viewModel.isCullingSummaryVisible) { _, _ in
                acquireContactSheetFocus()
            }
            .onChange(of: viewModel.isLightTableLit) { _, isLit in
                cancelStageSwitchTasks()
                runBacklightTransition(to: isLit)
            }
            .onChange(of: viewModel.isLoupeMode) { _, _ in
                cancelStageSwitchTasks()
            }
            .onChange(of: viewModel.isCompareMode) { _, _ in
                cancelStageSwitchTasks()
                acquireContactSheetFocus()
            }
            .onChange(of: settings.showLightTableFilmstrip) { _, _ in
                cancelStageSwitchTasks()
            }
            .onChange(of: viewModel.lastFrameSwitch?.id) { _, newID in
                guard let event = viewModel.lastFrameSwitch,
                      newID == event.id,
                      newID != lastHandledSwitchID else { return }
                lastHandledSwitchID = newID
                handleLightTableStageSwitch(event)
            }
            .onChange(of: viewModel.rapidBrowseSettledToken) { _, newToken in
                guard let newToken, newToken != lastHandledRapidSettledToken else { return }
                lastHandledRapidSettledToken = newToken
                handleRapidBrowseSettled()
            }
    }

    private func applyKeyHandlers<V: View>(_ content: V) -> some View {
        content
            .onKeyPress(.escape) { handleEscapeKey() }
            .onKeyPress(.leftArrow) { handleArrowStep(direction: -1) }
            .onKeyPress(.rightArrow) { handleArrowStep(direction: 1) }
            .onKeyPress(.upArrow) { handleVerticalArrow(isUp: true) }
            .onKeyPress(.downArrow) { handleVerticalArrow(isUp: false) }
            .onKeyPress(.delete) { handleDeleteKey() }
            .onKeyPress(.return) { handleReturnKey() }
            .onKeyPress(characters: CharacterSet(charactersIn: "pPxXuUzZfFcCtT?+=012345")) { press in
                handleCharacterKeyPress(press)
            }
    }

    private func handleEscapeKey() -> KeyPress.Result {
        if viewModel.showShortcutsPopover {
            withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                viewModel.showShortcutsPopover = false
            }
            return .handled
        }
        if isSearchFieldFocused {
            dismissLightTableSearch(clearQuery: true)
            return .handled
        }
        if isTextEditingActive { return .ignored }
        if viewModel.isCompareMode {
            viewModel.exitCompareMode()
            return .handled
        } else if viewModel.isCullingSummaryVisible {
            viewModel.isCullingSummaryVisible = false
            return .handled
        } else if !viewModel.isLightTableLit && viewModel.lightTableZoomScale > 1.01 {
            viewModel.resetLightTableZoom()
            return .handled
        } else if viewModel.isFocusCullingMode {
            viewModel.exitFocusCulling()
            return .handled
        } else if isSearchBarVisible {
            dismissLightTableSearch(clearQuery: true)
            return .handled
        }
        return .ignored
    }

    private func handleArrowStep(direction: Int) -> KeyPress.Result {
        if isTextEditingActive { return .ignored }
        if viewModel.isCompareMode {
            let nextIdx = max(0, min(max(0, viewModel.compareURLs.count - 1), viewModel.compareFocusIndex + direction))
            viewModel.compareFocusIndex = nextIdx
            if viewModel.compareURLs.indices.contains(nextIdx) {
                viewModel.selectedItemURL = viewModel.compareURLs[nextIdx]
            }
            return .handled
        }
        viewModel.isCullingSummaryVisible = false
        let isRepeat = (NSApp.currentEvent?.type == .keyDown && NSApp.currentEvent?.isARepeat == true)
        viewModel.stepFrame(direction: direction, isKeyRepeat: isRepeat)
        return .handled
    }

    private func handleVerticalArrow(isUp: Bool) -> KeyPress.Result {
        if isTextEditingActive { return .ignored }
        if viewModel.isCompareMode {
            if isUp {
                viewModel.pickInCompare(at: viewModel.compareFocusIndex)
            } else {
                viewModel.eliminateFromCompare(at: viewModel.compareFocusIndex)
            }
            return .handled
        } else if viewModel.isFocusCullingMode {
            viewModel.setCullFlagAndAdvance(isUp ? .picked : .rejected)
            return .handled
        }
        return .ignored
    }

    private func handleDeleteKey() -> KeyPress.Result {
        if isTextEditingActive || viewModel.showShortcutsPopover { return .ignored }
        if viewModel.isFocusCullingMode || viewModel.isCompareMode {
            if viewModel.canUndoCull {
                viewModel.undoLastCull()
            }
            return .handled
        }
        return .ignored
    }

    private func handleReturnKey() -> KeyPress.Result {
        if isTextEditingActive { return .ignored }
        if viewModel.isCompareMode {
            if viewModel.compareFocusIndex < viewModel.compareURLs.count {
                let target = viewModel.compareURLs[viewModel.compareFocusIndex]
                guard !viewModel.isRejected(target) else { return .handled }
                viewModel.openInDarkroom(target, exitLightTableSubmodes: true)
                return .handled
            }
        } else if let url = viewModel.selectedItemURL {
            guard !viewModel.isRejected(url) else { return .handled }
            viewModel.openInDarkroom(url, exitLightTableSubmodes: viewModel.isFocusCullingMode)
            return .handled
        }
        return .ignored
    }

    private func handleCharacterKeyPress(_ press: KeyPress) -> KeyPress.Result {
        if isTextEditingActive { return .ignored }
        let ch = press.characters.lowercased()
        switch ch {
        case "?":
            withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                viewModel.showShortcutsPopover.toggle()
            }
            return .handled
        case "t":
            if !viewModel.isFocusCullingMode && !viewModel.isCompareMode && viewModel.isLoupeMode {
                withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                    settings.showLightTableFilmstrip.toggle()
                }
                BlixFeedback.shared.play(.loupeClick)
                return .handled
            }
        case "f":
            if viewModel.isFocusCullingMode {
                viewModel.exitFocusCulling()
            } else {
                viewModel.enterFocusCulling()
            }
            return .handled
        case "c":
            if viewModel.filteredItems.count >= 2 || viewModel.isCompareMode {
                viewModel.toggleCompareMode()
                return .handled
            }
        case "+", "=":
            if viewModel.isCompareMode {
                viewModel.addNextToCompare()
                return .handled
            }
        case "p":
            if viewModel.isCompareMode {
                viewModel.pickInCompare(at: viewModel.compareFocusIndex)
            } else if viewModel.isFocusCullingMode {
                viewModel.setCullFlagAndAdvance(.picked)
            } else {
                viewModel.setFlag(.picked)
            }
            return .handled
        case "x":
            if viewModel.isCompareMode {
                viewModel.eliminateFromCompare(at: viewModel.compareFocusIndex)
            } else if viewModel.isFocusCullingMode {
                viewModel.setCullFlagAndAdvance(.rejected)
            } else {
                viewModel.setFlag(.rejected)
            }
            return .handled
        case "u":
            if !viewModel.isCompareMode && !viewModel.isCullingSummaryVisible {
                viewModel.handleUnflagShortcut()
                return .handled
            }
        case "z":
            if viewModel.isLoupeMode || viewModel.isFocusCullingMode || viewModel.isCompareMode {
                viewModel.toggleOpticalLoupe()
                return .handled
            }
        case "0", "1", "2", "3", "4", "5":
            if let val = Int(ch) {
                if viewModel.isCompareMode && val >= 1 && val <= viewModel.compareURLs.count {
                    viewModel.compareFocusIndex = val - 1
                    viewModel.selectedItemURL = viewModel.compareURLs[val - 1]
                    BlixFeedback.shared.play(.loupeClick)
                    return .handled
                } else if !viewModel.isCompareMode && !viewModel.isCullingSummaryVisible {
                    if viewModel.isFocusCullingMode {
                        viewModel.setRatingInFocusCulling(val)
                    } else {
                        viewModel.setRating(val)
                    }
                    return .handled
                }
            }
        default:
            break
        }
        return .ignored
    }

    // MARK: - Fluorescent Lightbox Starter Ignition (§3.2)

    private func runBacklightTransition(to isLit: Bool) {
        ignitionTask?.cancel()
        ignitionTask = nil

        if reduceMotion {
            withAnimation(BlixMotion.reduced) {
                diffuserBrightness = isLit ? 1.0 : 0.0
            }
            return
        }

        guard isLit else {
            withAnimation(.easeOut(duration: 0.14)) {
                diffuserBrightness = 0.0
            }
            return
        }

        // Signature fluorescent starter flicker: 0 -> two 40ms flickers -> 250ms ramp to full 5000K glow
        diffuserBrightness = 0.0
        ignitionTask = Task { @MainActor in
            withAnimation(.linear(duration: 0.02)) {
                diffuserBrightness = 0.62
            }
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard !Task.isCancelled else { return }

            withAnimation(.linear(duration: 0.02)) {
                diffuserBrightness = 0.14
            }
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard !Task.isCancelled else { return }

            withAnimation(.linear(duration: 0.02)) {
                diffuserBrightness = 0.80
            }
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard !Task.isCancelled else { return }

            withAnimation(.linear(duration: 0.02)) {
                diffuserBrightness = 0.30
            }
            try? await Task.sleep(nanoseconds: 35_000_000)
            guard !Task.isCancelled else { return }

            withAnimation(.easeOut(duration: 0.25)) {
                diffuserBrightness = 1.0
            }
            ignitionTask = nil
        }
    }

    // MARK: - Responsive Top Culling Toolbar (P0-1, P0-2, §2.3, §2.5, §2.6)

    private var cullingToolbar: some View {
        let counts = viewModel.flagCounts
        let list = viewModel.filteredItems
        let currentIndex = list.firstIndex(where: { $0.url == viewModel.selectedItemURL }).map { $0 + 1 } ?? 0
        let isGridMode = !viewModel.isLoupeMode && !viewModel.isCompareMode

        return GeometryReader { geo in
            let availableWidth = geo.size.width
            // Mode-independent breakpoints guarantee 0.0pt X-shift on ModeDial, Quick Cull,
            // and Clean Rejected across Grid <-> Loupe switches while keeping 1440x900 expanded
            // even with sidebar open + rejected > 0, keeping Quick Cull labeled at 1080x720 (847pt)
            // when rejected == 0, and guaranteeing zero overflow in CN & EN.
            let isCompact = availableWidth < (counts.rejected > 0 ? 1192 : 1050)
            let isUltraCompact = availableWidth < 960
            let showQuickCullLabel = (counts.rejected == 0 && availableWidth >= 780) || availableWidth >= 920
            let showCleanRejectedLabel = availableWidth >= 975
            let outerSpacing: CGFloat = isUltraCompact ? 5 : (isCompact ? 7 : 8)
            let sliderSlotWidth: CGFloat = isUltraCompact ? 50 : (isCompact ? 54 : 64)

            HStack(spacing: outerSpacing) {
                // Group 1: Sidebar toggle + mechanical FrameCounter
                HStack(spacing: isUltraCompact ? 6 : 8) {
                    if !viewModel.rolls.isEmpty {
                        BlixPillButton(
                            nil,
                            icon: .sidebarLeft,
                            style: .ghost,
                            isActive: viewModel.showRollsSidebar,
                            compact: true,
                            showActiveDot: false
                        ) {
                            withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                                viewModel.showRollsSidebar.toggle()
                            }
                        }
                        .help(settings.t(.toggleSidebar))
                        .accessibilityLabel(settings.t(.toggleSidebar))
                    }

                    // Mechanical rolling frame counter window (§2.3)
                    FrameCounter(current: currentIndex, total: list.count, compact: true)
                        .accessibilityLabel(
                            String(format: settings.t(.frameCounterAccessibility), currentIndex, list.count)
                        )
                }

                BlixHairline(axis: .vertical)
                    .frame(height: 14)

                // Group 2: 4 Filter Tabs | Rating Filter + Search Trigger
                HStack(spacing: isUltraCompact ? 6 : 8) {
                    HStack(spacing: isUltraCompact ? 6 : (isCompact ? 8 : 9)) {
                        filterTab(
                            title: settings.t(.filterAll),
                            count: counts.all,
                            filter: .all,
                            indicator: BlixTheme.paperIvory.opacity(0.85),
                            dotColor: nil
                        )
                        filterTab(
                            title: settings.t(.filterPicked),
                            count: counts.picked,
                            filter: .picked,
                            indicator: BlixTheme.pickEmerald,
                            dotColor: BlixTheme.pickEmerald
                        )
                        filterTab(
                            title: settings.t(.filterUnflagged),
                            count: counts.unflagged,
                            filter: .unflagged,
                            indicator: BlixTheme.paperIvory.opacity(0.85),
                            dotColor: nil
                        )
                        filterTab(
                            title: settings.t(.filterRejected),
                            count: counts.rejected,
                            filter: .rejected,
                            indicator: BlixTheme.safelightCrimson,
                            dotColor: BlixTheme.safelightCrimson
                        )
                    }
                    .frame(maxHeight: .infinity)

                    BlixHairline(axis: .vertical)
                        .frame(height: 14)

                    HStack(spacing: isUltraCompact ? 4 : 6) {
                        ratingFilterControl(compact: isCompact)
                        searchControl(compact: isCompact)
                    }
                }

                Spacer(minLength: 4)

                // Group 3: Grid-only BlixMiniSlider (LEFT of ModeDial so Loupe/Compare has zero ghost gap
                // while ModeDial, Quick Cull, and Clean Rejected stay at 0.0pt X-shift) + ModeDial
                HStack(spacing: isUltraCompact ? 6 : 8) {
                    if isGridMode {
                        BlixMiniSlider(value: $viewModel.gridColumnSize, range: 150...340)
                            .frame(width: sliderSlotWidth)
                            .accessibilityLabel(settings.t(.toolbarGridSizeLabel))
                    }

                    ModeDial(
                        selection: loupeModeBinding,
                        items: [
                            ModeDialItem(id: true, title: settings.t(.loupeView), icon: .singleFrame),
                            ModeDialItem(id: false, title: settings.t(.gridView), icon: .contactGrid)
                        ],
                        compactIconOnly: isCompact,
                        style: .topBar
                    )
                    .accessibilityLabel(settings.t(.toolbarViewModeToggle))
                }

                if !viewModel.libraryItems.isEmpty || counts.rejected > 0 {
                    BlixHairline(axis: .vertical)
                        .frame(height: 14)
                }

                // Group 4: Quick Cull + Clean Rejected
                HStack(spacing: isUltraCompact ? 4 : 6) {
                    if !viewModel.libraryItems.isEmpty {
                        BlixPillButton(
                            showQuickCullLabel ? settings.t(.quickCullBtn) : nil,
                            icon: .quickCull,
                            style: .subtle,
                            compact: true
                        ) {
                            viewModel.enterFocusCulling()
                        }
                        .help(settings.t(.quickCullBtn))
                        .accessibilityLabel(settings.t(.quickCullBtn))
                    }

                    if counts.rejected > 0 {
                        BlixPillButton(
                            showCleanRejectedLabel
                                ? "\(settings.t(.cleanRejectedBtn)) (\(counts.rejected))"
                                : "\(counts.rejected)",
                            icon: .trash,
                            style: .destructive,
                            compact: true
                        ) {
                            viewModel.showRejectReviewSheet = true
                        }
                        .help("\(settings.t(.cleanRejectedBtn)) (\(counts.rejected))")
                        .accessibilityLabel("\(settings.t(.cleanRejectedBtn)) (\(counts.rejected))")
                    }
                }
            }
            .padding(.horizontal, isUltraCompact ? 10 : 12)
            .frame(width: geo.size.width, height: BlixTheme.subToolbarHeight)
        }
        .frame(height: BlixTheme.subToolbarHeight)
        .blixTopPlate()
    }

    private func ratingFilterControl(compact: Bool) -> some View {
        let active = viewModel.filter.minRating > 0
        return Menu {
            Button(settings.t(.minRatingAll)) { viewModel.filter.minRating = 0 }
            ForEach(1...5, id: \.self) { star in
                Button("≥ \(String(repeating: "★", count: star))") {
                    viewModel.filter.minRating = star
                }
            }
        } label: {
            if compact {
                CompactRatingMenuLabel(
                    minRating: viewModel.filter.minRating,
                    isActive: active
                )
            } else {
                BlixMenuLabel(
                    title: active ? "≥ \(viewModel.filter.minRating)" : settings.t(.minRatingAll),
                    icon: active ? .starFilled : .star,
                    isActive: active,
                    iconTint: active ? BlixTheme.rebateInk : BlixTheme.warmStone
                )
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(settings.t(.toolbarRatingFilter))
        .accessibilityLabel(settings.t(.toolbarRatingFilter))
    }

    @ViewBuilder
    private func searchControl(compact: Bool) -> some View {
        let hasQuery = !viewModel.filter.searchText.isEmpty
        let isOpen = isSearchBarVisible
        let canSearch = viewModel.canUseLightTableSearch

        if compact {
            BlixPillButton(
                nil,
                icon: .search,
                style: .subtle,
                isActive: isOpen,
                isDisabled: !canSearch,
                compact: true,
                activeIndicator: hasQuery ? BlixTheme.pickEmerald : nil,
                showActiveDot: hasQuery
            ) {
                toggleSearchBarFromToolbar()
            }
            .help("\(settings.t(.toolbarSearchToggle)) (⌘F)")
            .accessibilityLabel(settings.t(.toolbarSearchToggle))
        } else {
            LightTableSearchTriggerButton(
                title: settings.t(.searchShortLabel),
                isOpen: isOpen,
                hasQuery: hasQuery,
                isDisabled: !canSearch
            ) {
                toggleSearchBarFromToolbar()
            }
            .help("\(settings.t(.toolbarSearchToggle)) (⌘F)")
            .accessibilityLabel(settings.t(.toolbarSearchToggle))
        }
    }

    private func toggleSearchBarFromToolbar() {
        guard viewModel.canUseLightTableSearch else { return }
        if !isSearchBarVisible {
            openAndFocusSearch()
            BlixFeedback.shared.play(.loupeClick)
        } else if viewModel.filter.searchText.isEmpty {
            dismissLightTableSearch(clearQuery: false)
            BlixFeedback.shared.play(.loupeClick)
        } else {
            isSearchFieldFocused = true
        }
    }

    // MARK: - Integrated Docked Light Table Search Bar (Zero Popover)

    private var lightTableSearchBar: some View {
        let trimmedQuery = viewModel.filter.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasQuery = !trimmedQuery.isEmpty
        let matchCount = viewModel.filteredItems.count
        let scopeTotal = viewModel.currentScopeTotalBeforeSearch
        let hasExtraFilter = (viewModel.filter.flagFilter != .all || viewModel.filter.minRating > 0)
        let allFramesMatchCount = (hasQuery && hasExtraFilter) ? viewModel.searchMatchesAcrossAllFramesCount : matchCount

        return GeometryReader { geo in
            let showKeyHints = geo.size.width >= 900
            let inputMaxW: CGFloat = geo.size.width >= 1120 ? 320 : 250

            HStack(alignment: .center, spacing: 10) {
                // Machined recessed search input well
                HStack(spacing: 7) {
                    BlixIconView(
                        icon: .search,
                        size: 12,
                        isActive: isSearchFieldFocused || hasQuery
                    )
                    .foregroundStyle(
                        isSearchFieldFocused || hasQuery
                            ? BlixTheme.paperIvory
                            : BlixTheme.warmStone
                    )

                    TextField(settings.t(.searchPlaceholder), text: $viewModel.filter.searchText)
                        .textFieldStyle(.plain)
                        .font(hasQuery ? .system(size: 12, weight: .regular, design: .monospaced) : BlixType.bodySmall)
                        .foregroundStyle(BlixTheme.paperIvory)
                        .focused($isSearchFieldFocused)
                        .onSubmit {
                            isSearchFieldFocused = false
                            isFocused = true
                        }
                        .onExitCommand {
                            dismissLightTableSearch(clearQuery: true)
                        }

                    if !viewModel.filter.searchText.isEmpty {
                        Button {
                            viewModel.filter.searchText = ""
                            isSearchFieldFocused = true
                        } label: {
                            BlixIconView(icon: .clearInput, size: 12)
                                .foregroundStyle(BlixTheme.warmStone)
                        }
                        .buttonStyle(.plain)
                        .blixCursor(.pointingHand)
                        .help(settings.t(.clearSearchBtn))
                        .accessibilityLabel(settings.t(.clearSearchBtn))
                    }
                }
                .padding(.horizontal, 9)
                .frame(height: 28)
                .frame(minWidth: 200, maxWidth: inputMaxW)
                .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.black.opacity(0.40))
                        .frame(height: 1)
                        .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                        .allowsHitTesting(false)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                        .stroke(
                            isSearchFieldFocused
                                ? BlixTheme.paperIvory.opacity(0.48)
                                : (hasQuery ? BlixTheme.strongBorder : BlixTheme.subtleBorder),
                            lineWidth: isSearchFieldFocused ? 1.0 : 0.75
                        )
                )

                BlixHairline(axis: .vertical)
                    .frame(height: 14)

                // Live engraved match readout & scope recovery
                if hasQuery {
                    HStack(alignment: .center, spacing: 8) {
                        HStack(alignment: .center, spacing: 5) {
                            Circle()
                                .fill(matchCount > 0 ? BlixTheme.pickEmerald : BlixTheme.safelightCrimson)
                                .frame(width: 5, height: 5)

                            Text("\(matchCount) / \(scopeTotal)")
                                .blixEngraving(size: 10.5, tracking: 0.3)
                                .contentTransition(.numericText(value: Double(matchCount)))
                                .foregroundStyle(matchCount > 0 ? BlixTheme.paperIvory : BlixTheme.safelightCrimson)
                        }
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                        .overlay(
                            RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                .stroke(
                                    matchCount > 0 ? BlixTheme.subtleBorder : BlixTheme.safelightCrimson.opacity(0.42),
                                    lineWidth: 0.75
                                )
                        )

                        Text(
                            matchCount > 0
                                ? String(format: settings.t(.searchMatchCountFmt), matchCount)
                                : settings.t(.searchNoMatches)
                        )
                        .font(BlixType.bodySmall)
                        .foregroundStyle(matchCount > 0 ? BlixTheme.silverInk : BlixTheme.safelightCrimson.opacity(0.92))
                        .lineLimit(1)

                        if hasExtraFilter && (allFramesMatchCount > matchCount || matchCount == 0) {
                            BlixPillButton(
                                allFramesMatchCount > 0
                                    ? String(format: settings.t(.searchInAllWithCountFmt), allFramesMatchCount)
                                    : settings.t(.searchInAllAction),
                                icon: .filterReset,
                                style: .subtle,
                                isActive: allFramesMatchCount > 0,
                                compact: true,
                                showActiveDot: false
                            ) {
                                withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                                    viewModel.filter.flagFilter = .all
                                    viewModel.filter.minRating = 0
                                }
                                BlixFeedback.shared.dialDetent()
                            }
                        }
                    }
                } else {
                    Text(
                        hasExtraFilter
                            ? String(format: settings.t(.searchScopeFilteredFmt), scopeTotal)
                            : String(format: settings.t(.searchScopeAllFmt), scopeTotal)
                    )
                    .font(BlixType.caption)
                    .foregroundStyle(BlixTheme.warmStone)
                    .lineLimit(1)
                }

                Spacer(minLength: 8)

                if showKeyHints {
                    HStack(alignment: .center, spacing: 10) {
                        if isSearchFieldFocused && hasQuery && matchCount > 0 {
                            HStack(spacing: 4) {
                                BlixKeycap(label: "↩", compact: true)
                                Text(settings.t(.searchBrowseHint))
                                    .font(BlixType.caption)
                                    .foregroundStyle(BlixTheme.warmStone)
                            }
                        }

                        HStack(spacing: 4) {
                            BlixKeycap(label: "Esc", compact: true)
                            Text(settings.t(.searchCloseHint))
                                .font(BlixType.caption)
                                .foregroundStyle(BlixTheme.warmStone)
                        }
                    }
                }

                BlixPillButton(
                    nil,
                    icon: .close,
                    style: .ghost,
                    compact: true
                ) {
                    dismissLightTableSearch(clearQuery: true)
                }
                .help("\(settings.t(.searchCloseHint)) (Esc)")
                .accessibilityLabel(settings.t(.searchCloseHint))
            }
            .padding(.horizontal, 12)
            .frame(width: geo.size.width, height: 40)
        }
        .frame(height: 40)
        .background(BlixTheme.panelBg)
        .overlay(alignment: .bottom) {
            BlixHairline()
        }
    }

    // MARK: - Focus Culling Minimal Top Bar (§2.3, §3.4)

    private var focusCullingTopBar: some View {
        let list = viewModel.filteredItems
        let counts = viewModel.flagCounts
        let currentIndex = list.firstIndex(where: { $0.url == viewModel.selectedItemURL }).map { $0 + 1 } ?? 0

        return GeometryReader { geo in
            let isCompact = geo.size.width < 980

            HStack(spacing: isCompact ? 8 : 10) {
                // Rolling FrameCounter + clearly labeled Picked / Rejected counters
                HStack(spacing: 10) {
                    FrameCounter(current: currentIndex, total: list.count, compact: true)
                        .accessibilityLabel(
                            String(format: settings.t(.frameCounterAccessibility), currentIndex, list.count)
                        )

                    BlixHairline(axis: .vertical)
                        .frame(height: 14)

                    HStack(spacing: 12) {
                        cullingStatusCounter(
                            icon: .pickFilled,
                            label: settings.t(.cullPickedLabel),
                            count: counts.picked,
                            color: BlixTheme.pickEmerald
                        )
                        cullingStatusCounter(
                            icon: .rejectFilled,
                            label: settings.t(.cullRejectedLabel),
                            count: counts.rejected,
                            color: BlixTheme.safelightCrimson
                        )
                    }
                }

                Spacer(minLength: 8)

                BlixPillButton(
                    isCompact ? nil : settings.t(.autoAdvanceLabel),
                    icon: .autoAdvance,
                    style: .subtle,
                    isActive: viewModel.autoAdvanceOnFlag,
                    compact: true,
                    activeIndicator: BlixTheme.paperIvory
                ) {
                    viewModel.autoAdvanceOnFlag.toggle()
                    BlixFeedback.shared.play(.loupeClick)
                }
                .help(settings.t(.autoAdvanceLabel))
                .accessibilityLabel(settings.t(.autoAdvanceLabel))

                BlixPillButton(
                    isCompact ? nil : settings.t(.undoCullBtn),
                    icon: .undo,
                    style: .subtle,
                    isDisabled: !viewModel.canUndoCull,
                    compact: true
                ) {
                    viewModel.undoLastCull()
                    acquireContactSheetFocus()
                }
                .help(undoCullHelpText)
                .accessibilityLabel(settings.t(.undoCullBtn))

                BlixHairline(axis: .vertical)
                    .frame(height: 14)

                if viewModel.isCompareMode {
                    BlixPillButton(
                        isCompact ? nil : settings.t(.addToCompareBtn),
                        icon: .plus,
                        style: .subtle,
                        isDisabled: viewModel.compareURLs.count >= 4,
                        compact: true
                    ) {
                        viewModel.addNextToCompare()
                    }
                    .help(settings.t(.addToCompareBtn))
                    .accessibilityLabel(settings.t(.addToCompareBtn))

                    // Restrained ivory active toggle (Red Dot rule: NO vermilion on active toggle!)
                    BlixPillButton(
                        settings.t(.exitCompareBtn),
                        icon: .compareStrip,
                        style: .subtle,
                        isActive: true,
                        compact: true,
                        activeIndicator: BlixTheme.paperIvory
                    ) {
                        viewModel.exitCompareMode()
                    }
                } else if list.count >= 2 {
                    BlixPillButton(
                        settings.t(.compareBtn),
                        icon: .compareStrip,
                        style: .subtle,
                        compact: true
                    ) {
                        viewModel.toggleCompareMode()
                    }
                }

                BlixLoupeToggleButton(
                    magnification: viewModel.loupeMagnification,
                    isActive: viewModel.isOpticalLoupeActive,
                    helpText: settings.t(.opticalLoupeHint),
                    onToggle: {
                        viewModel.toggleOpticalLoupe()
                    },
                    onSelectMagnification: { mag in
                        viewModel.loupeMagnification = mag
                        viewModel.isOpticalLoupeActive = true
                        if let url = viewModel.selectedItemURL, !viewModel.isCompareMode {
                            viewModel.scheduleLightTableFullResUpgrade(for: url, immediate: true)
                        }
                        BlixFeedback.shared.play(.loupeClick)
                    }
                )

                if !viewModel.isCompareMode && !viewModel.isLightTableLit && viewModel.lightTableZoomScale > 1.01 {
                    Button {
                        viewModel.resetLightTableZoom()
                    } label: {
                        BlixMicroBadge(
                            text: "\(Int((viewModel.lightTableZoomScale * 100).rounded()))%",
                            foreground: BlixTheme.paperIvory,
                            background: BlixTheme.elevatedBg,
                            border: BlixTheme.strongBorder
                        )
                    }
                    .buttonStyle(.plain)
                    .blixCursor(.pointingHand)
                    .help(settings.t(.zoomReset))
                }

                if !viewModel.isCompareMode, let item = viewModel.selectedLibraryItem {
                    if viewModel.isUpgradingLightTableHQ {
                        ProgressView()
                            .controlSize(.mini)
                    } else if viewModel.isLightTableHQReady(for: item) {
                        BlixMicroBadge(
                            text: "HQ",
                            foreground: BlixTheme.pickEmerald,
                            background: BlixTheme.pickEmerald.opacity(0.12),
                            border: BlixTheme.pickEmerald.opacity(0.35)
                        )
                    }
                }

                BlixHairline(axis: .vertical)
                    .frame(height: 14)

                BlixPillButton(
                    settings.t(.exitQuickCullBtn),
                    icon: .close,
                    style: .ghost,
                    compact: true
                ) {
                    viewModel.exitFocusCulling()
                }
            }
            .padding(.horizontal, 14)
            .frame(width: geo.size.width, height: BlixTheme.subToolbarHeight)
        }
        .frame(height: BlixTheme.subToolbarHeight)
        .blixTopPlate()
    }

    private func cullingStatusCounter(icon: BlixIcon, label: String, count: Int, color: Color) -> some View {
        HStack(alignment: .center, spacing: 5) {
            BlixIconView(icon: icon, size: 11, isActive: count > 0)
                .foregroundStyle(color)
            Text(label)
                .font(BlixType.bodySmall)
                .foregroundStyle(BlixTheme.silverInk)
            Text("\(count)")
                .blixEngraving(size: 11, tracking: 0.3)
                .contentTransition(.numericText(value: Double(count)))
                .foregroundStyle(count > 0 ? color : BlixTheme.warmStone)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - Continuous 35mm Film Strip Compare View (§3.4)

    private var compareLightTableView: some View {
        let urls = viewModel.compareURLs

        return ZStack {
            lightTableSurface

            LoupeZoomGestureOverlay(isActive: viewModel.isOpticalLoupeActive) { up in
                viewModel.stepLoupeMagnification(up: up)
            }

            GeometryReader { geo in
                let slotCount = max(1, urls.count)
                let outerPadH: CGFloat = 20
                let outerPadV: CGFloat = 11
                let stripEndPad: CGFloat = 10
                let septumW: CGFloat = 10
                let topRebateH: CGFloat = 36
                let bottomRebateH: CGFloat = 44

                let availTotalW = max(240, geo.size.width - outerPadH * 2 - stripEndPad * 2 - CGFloat(slotCount - 1) * septumW)
                let maxSlotW = availTotalW / CGFloat(slotCount)
                let maxPhotoH = max(140, geo.size.height - outerPadV * 2 - topRebateH - bottomRebateH)

                let slotAspects: [CGFloat] = urls.map { url in
                    let img = viewModel.compareImages[url] ?? viewModel.thumbnails[url]
                    if let img, img.size.width > 0, img.size.height > 0 {
                        return img.size.width / img.size.height
                    }
                    return 1.5
                }

                let fittedSizes: [CGSize] = slotAspects.map { aspect in
                    let clampedAspect = max(0.45, min(2.4, aspect))
                    let scale = min(maxSlotW / clampedAspect, maxPhotoH)
                    return CGSize(width: scale * clampedAspect, height: scale)
                }

                let stripPhotoH = max(136, fittedSizes.map(\.height).max() ?? 200)
                let contentSlotsW = fittedSizes.reduce(CGFloat(0)) { $0 + $1.width } + CGFloat(max(0, slotCount - 1)) * septumW
                let stripTotalW = contentSlotsW + stripEndPad * 2
                let stripTotalH = stripPhotoH + topRebateH + bottomRebateH
                let sprocketCount = max(8, min(22, Int((stripTotalW / 64.0).rounded())))

                let leadItem = urls.first.flatMap { u in viewModel.libraryItems.first(where: { $0.url == u }) }
                let leadStock = urls.first.flatMap { u in viewModel.isLightTableShowDeveloped ? viewModel.appliedFilmStock(for: u) : nil }
                let stripEdge = FilmEdgeStyle.resolve(
                    stock: leadStock,
                    item: leadItem,
                    captureISO: urls.first.flatMap { viewModel.captureISOs[$0] }
                )

                ZStack {
                    // Punched continuous 35mm acetate strip base
                    PunchedHorizontalFilmBase(
                        width: stripTotalW,
                        height: stripTotalH,
                        topSprocketY: 17,
                        bottomSprocketY: stripTotalH - 39,
                        holeCount: sprocketCount,
                        holeWidth: 10,
                        holeHeight: 14,
                        cornerRadius: 3,
                        horizontalInset: 12,
                        lightSpillIntensity: diffuserBrightness
                    )

                    VStack(spacing: 0) {
                        // Top shared rebate printing + sprocket clearance
                        HStack {
                            Text(stripEdge.primary)
                                .blixRebate(size: 8.5, tracking: 0.85, color: stripEdge.ink)
                                .lineLimit(1)
                            Spacer()
                            Text(stripEdge.secondary)
                                .blixRebate(size: 8.5, tracking: 0.75, color: stripEdge.ink)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 2.5)
                        .frame(height: 14, alignment: .center)

                        Color.clear
                            .frame(height: topRebateH - 14)

                        // Adjacent frames on one continuous 35mm strip
                        HStack(spacing: septumW) {
                            ForEach(Array(urls.enumerated()), id: \.element) { idx, url in
                                let frameItem = viewModel.libraryItems.first(where: { $0.url == url })
                                let isFocusedSlot = (idx == viewModel.compareFocusIndex)
                                let img = viewModel.compareImages[url] ?? viewModel.thumbnails[url]
                                let slotSize = fittedSizes[idx]
                                let adaptiveLoupeDiameter = min(220, max(128, min(slotSize.width, slotSize.height) * 0.78))

                                ZStack {
                                    Color.black

                                    if let img {
                                        LightTableLoupeView(
                                            displayImage: img,
                                            isRejected: frameItem?.flag == .rejected,
                                            isLoupeActive: viewModel.isOpticalLoupeActive,
                                            magnification: viewModel.loupeMagnification,
                                            castsLightboxShadow: viewModel.isLightTableLit,
                                            loupeDiameter: adaptiveLoupeDiameter,
                                            syncedNormalizedPoint: $syncedCompareLoupeUV
                                        )
                                    } else {
                                        ProgressView()
                                    }

                                    // Subtle top-right picked emblem inside aperture corner when picked
                                    if frameItem?.flag == .picked {
                                        VStack {
                                            HStack {
                                                Spacer()
                                                BlixIconView(icon: .pickFilled, size: 11, isActive: true)
                                                    .foregroundStyle(BlixTheme.pickEmerald)
                                                    .frame(width: 22, height: 22)
                                                    .background(
                                                        BlixTheme.obsidianBg.opacity(0.84),
                                                        in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                                    )
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                                            .stroke(BlixTheme.pickEmerald.opacity(0.45), lineWidth: 0.75)
                                                    )
                                            }
                                            Spacer()
                                        }
                                        .padding(6)
                                        .allowsHitTesting(false)
                                    }
                                }
                                .frame(width: slotSize.width, height: stripPhotoH)
                                .overlay(
                                    Rectangle()
                                        .stroke(
                                            isFocusedSlot ? BlixTheme.paperIvory : Color.white.opacity(0.08),
                                            lineWidth: isFocusedSlot ? 1.5 : 0.75
                                        )
                                )
                                .contentShape(Rectangle())
                                .blixCursor(viewModel.isOpticalLoupeActive ? .crosshair : .pointingHand)
                                .onTapGesture {
                                    viewModel.compareFocusIndex = idx
                                    viewModel.selectedItemURL = url
                                }
                            }
                        }
                        .padding(.horizontal, stripEndPad)

                        // Bottom sprocket clearance
                        Color.clear
                            .frame(height: 21)

                        // Bottom rebate per-frame index, rebate code, & knockout controls
                        HStack(spacing: septumW) {
                            ForEach(Array(urls.enumerated()), id: \.element) { idx, url in
                                let frameItem = viewModel.libraryItems.first(where: { $0.url == url })
                                let isFocusedSlot = (idx == viewModel.compareFocusIndex)
                                let slotSize = fittedSizes[idx]

                                HStack(spacing: 6) {
                                    Text("\(idx + 1)")
                                        .blixEngraving(size: 10, tracking: 0.2)
                                        .foregroundStyle(isFocusedSlot ? BlixTheme.obsidianBg : BlixTheme.paperIvory)
                                        .padding(.horizontal, 6)
                                        .frame(height: 18)
                                        .background(
                                            isFocusedSlot ? BlixTheme.paperIvory : BlixTheme.recessBg,
                                            in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                                .stroke(isFocusedSlot ? Color.clear : BlixTheme.strongBorder, lineWidth: 0.75)
                                        )

                                    if let code = frameItem?.frameCode {
                                        let rebateColor = isFocusedSlot ? stripEdge.ink : stripEdge.ink.opacity(0.72)
                                        HStack(alignment: .center, spacing: 4) {
                                            RebateTriangle()
                                                .fill(rebateColor)
                                                .frame(width: 5, height: 5.5)
                                            Text(code)
                                                .blixRebate(
                                                    size: 9,
                                                    tracking: 0.4,
                                                    color: rebateColor
                                                )
                                        }
                                    }

                                    Spacer(minLength: 4)

                                    HStack(spacing: 4) {
                                        CompareSlotActionButton(
                                            idleIcon: .reject,
                                            activeIcon: .rejectFilled,
                                            isActive: frameItem?.flag == .rejected,
                                            accentColor: BlixTheme.safelightCrimson,
                                            helpText: settings.t(.rejectAction),
                                            accessibilityLabel: settings.t(.rejectAction)
                                        ) {
                                            viewModel.eliminateFromCompare(at: idx)
                                        }

                                        CompareSlotActionButton(
                                            idleIcon: .pick,
                                            activeIcon: .pickFilled,
                                            isActive: frameItem?.flag == .picked,
                                            accentColor: BlixTheme.pickEmerald,
                                            helpText: settings.t(.pickAction),
                                            accessibilityLabel: settings.t(.pickAction)
                                        ) {
                                            viewModel.pickInCompare(at: idx)
                                        }
                                    }
                                }
                                .frame(width: slotSize.width, height: bottomRebateH - 21)
                            }
                        }
                        .padding(.horizontal, stripEndPad)
                    }
                    .frame(width: stripTotalW, height: stripTotalH)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }

            cullUndoFeedbackOverlay
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Focus Culling Completion Summary

    private var cullingSummaryView: some View {
        let counts = viewModel.flagCounts
        return ZStack {
            lightTableSurface

            VStack(spacing: 18) {
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .fill(BlixTheme.recessBg)
                    .frame(width: 44, height: 44)
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                            .stroke(BlixTheme.strongBorder, lineWidth: 0.75)
                    )
                    .overlay(
                        BlixIconView(icon: .checkmark, size: 18, weight: .semibold)
                            .foregroundStyle(BlixTheme.pickEmerald)
                    )

                VStack(spacing: 6) {
                    Text(settings.t(.cullingDoneTitle))
                        .font(BlixType.display)
                        .foregroundStyle(BlixTheme.paperIvory)
                    Text(settings.t(.cullingDoneSubtitle))
                        .font(BlixType.body)
                        .foregroundStyle(BlixTheme.warmStone)
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 22) {
                    summaryCounter(value: counts.picked, label: settings.t(.filterPicked), color: BlixTheme.pickEmerald)
                    BlixHairline(axis: .vertical)
                        .frame(height: 28)
                    summaryCounter(value: counts.unflagged, label: settings.t(.filterUnflagged), color: BlixTheme.silverInk)
                    BlixHairline(axis: .vertical)
                        .frame(height: 28)
                    summaryCounter(value: counts.rejected, label: settings.t(.filterRejected), color: BlixTheme.safelightCrimson)
                }
                .padding(.vertical, 6)

                HStack(spacing: 10) {
                    if counts.rejected > 0 {
                        BlixPillButton(
                            "\(settings.t(.cleanRejectedBtn)) (\(counts.rejected))",
                            icon: .trash,
                            style: .destructive
                        ) {
                            viewModel.showRejectReviewSheet = true
                        }
                    }

                    if counts.picked > 0 {
                        ShutterButton(
                            title: settings.t(.openPickedInDarkroom),
                            icon: .darkroom,
                            sound: .leverWind
                        ) {
                            viewModel.filter.flagFilter = .picked
                            if let firstPick = viewModel.filteredItems.first?.url {
                                viewModel.openInDarkroom(firstPick, exitLightTableSubmodes: true)
                            } else {
                                viewModel.exitFocusCulling()
                            }
                        }
                    }

                    BlixPillButton(
                        settings.t(.backToLightTable),
                        style: .subtle
                    ) {
                        viewModel.exitFocusCulling()
                    }
                }

                if viewModel.canUndoCull {
                    BlixPillButton(
                        settings.t(.undoLastCullSummaryBtn),
                        icon: .undo,
                        style: .ghost,
                        compact: true
                    ) {
                        viewModel.undoLastCull()
                        acquireContactSheetFocus()
                    }
                    .help(undoCullHelpText)
                    .accessibilityLabel(settings.t(.undoCullBtn))
                }
            }
            .padding(28)
            .frame(maxWidth: 460)
            .background(BlixTheme.panelBg.opacity(0.96), in: RoundedRectangle(cornerRadius: BlixTheme.radiusPanel))
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                    .stroke(BlixTheme.strongBorder, lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func summaryCounter(value: Int, label: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Text("\(value)")
                .blixEngraving(size: 22, tracking: 0.4)
                .contentTransition(.numericText(value: Double(value)))
                .foregroundStyle(color)
            Text(label)
                .font(BlixType.bodySmall)
                .foregroundStyle(BlixTheme.warmStone)
        }
    }

    private func filterTab(
        title: String,
        count: Int,
        filter: FlagFilter,
        indicator: Color,
        dotColor: Color?
    ) -> some View {
        let active = viewModel.filter.flagFilter == filter
        let hovered = hoveredFilter == filter
        return Button {
            withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                viewModel.filter.flagFilter = filter
            }
        } label: {
            HStack(alignment: .center, spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor.opacity(active ? 1.0 : 0.72))
                        .frame(width: 4, height: 4)
                }
                Text(title)
                    .font(BlixType.bodySmall.weight(active ? .semibold : .medium))
                    .foregroundStyle(
                        active
                            ? BlixTheme.paperIvory
                            : (hovered ? BlixTheme.silverInk : BlixTheme.warmStone)
                    )
                    .lineLimit(1)
                Text("\(count)")
                    .blixEngraving(size: 10, tracking: 0.2)
                    .contentTransition(.numericText(value: Double(count)))
                    .foregroundStyle(
                        active
                            ? BlixTheme.silverInk
                            : (hovered ? BlixTheme.warmStone : BlixTheme.mutedStone)
                    )
                    .lineLimit(1)
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(active ? indicator : Color.clear)
                    .frame(height: 1.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .blixCursor(.pointingHand)
        .onHover { hovering in
            hoveredFilter = hovering ? filter : (hoveredFilter == filter ? nil : hoveredFilter)
        }
    }

    // MARK: - §3.2 ③ Tier 3 Tweezers Orchestration (Constant Light — Zero Backlight Dimming)

    private func cancelStageSwitchTasks() {
        tweezersTask?.cancel()
        tweezersTask = nil
        activeTweezersFlight = nil
        tweezersProgress = 0
    }

    private func handleLightTableStageSwitch(_ event: FrameSwitchEvent) {
        cancelStageSwitchTasks()

        guard viewModel.workspaceMode == .contactSheet,
              (viewModel.isLoupeMode || viewModel.isFocusCullingMode),
              !viewModel.isCompareMode else {
            return
        }

        switch event.kind {
        case .rapid, .instant:
            break

        case .step, .cullPick, .cullReject:
            break

        case .tweezers(let sourceFrame):
            let flyingImage = viewModel.lastFrameSwitchTweezersImage ?? viewModel.displayThumbnail(for: event.targetURL)
            let isLitNow = viewModel.isLightTableLit
            let targetItem = viewModel.libraryItems.first(where: { $0.url == event.targetURL })
            let resolvedDest = computeTweezersDestFrame(
                for: event.targetURL,
                image: flyingImage,
                item: targetItem,
                isLit: isLitNow
            )

            if reduceMotion || sourceFrame.isEmpty || resolvedDest.isEmpty {
                BlixFeedback.shared.slideDrop()
                return
            }

            if let flyingImage {
                let flightID = event.id
                let totalDuration = BlixMotion.tweezersDuration
                let touchdownDelay = BlixMotion.tweezersTouchdownDelay

                var snapTx = Transaction()
                snapTx.disablesAnimations = true
                withTransaction(snapTx) {
                    tweezersProgress = 0
                    activeTweezersFlight = TweezersFlightState(
                        id: flightID,
                        targetURL: event.targetURL,
                        fallbackImage: flyingImage,
                        sourceFrame: sourceFrame,
                        fallbackDestFrame: resolvedDest,
                        isLit: isLitNow
                    )
                }

                // Linear progress over BlixMotion.tweezersDuration (0.40s): 60ms lift + 220ms carry + 120ms place
                withAnimation(.linear(duration: totalDuration)) {
                    tweezersProgress = 1.0
                }

                tweezersTask = Task { @MainActor in
                    let touchdownNs = UInt64(max(0.05, touchdownDelay) * 1_000_000_000)
                    let totalNs = UInt64(max(touchdownDelay + 0.01, totalDuration) * 1_000_000_000)

                    try? await Task.sleep(nanoseconds: touchdownNs)
                    guard !Task.isCancelled, activeTweezersFlight?.id == flightID else { return }
                    // Touchdown (370ms): tactile placement click + alignment haptic
                    BlixFeedback.shared.slideDrop()

                    if totalNs > touchdownNs {
                        try? await Task.sleep(nanoseconds: totalNs - touchdownNs)
                    }
                    guard !Task.isCancelled, activeTweezersFlight?.id == flightID else { return }

                    var finishTx = Transaction()
                    finishTx.disablesAnimations = true
                    withTransaction(finishTx) {
                        activeTweezersFlight = nil
                        tweezersProgress = 0
                    }
                    tweezersTask = nil
                }
            } else {
                BlixFeedback.shared.slideDrop()
            }
        }
    }

    /// Computes the exact canonical destination carrier rect in `"blix-light-table-stage"` coordinates for
    /// `targetURL`, preferring the live measured frame when it matches `targetURL` and otherwise deriving the
    /// pixel-identical geometry from `lightTableStageBounds` + `SlideCarrierMetrics` on frame 0.
    private func computeTweezersDestFrame(
        for targetURL: URL,
        image: NSImage?,
        item: FilmFrame?,
        isLit: Bool
    ) -> CGRect {
        if measuredPhotoFrame.url == targetURL && !measuredPhotoFrame.rect.isEmpty {
            return measuredPhotoFrame.rect
        }
        if !lightTableStageBounds.isEmpty {
            if isLit {
                let aspect = SlideCarrierMetrics.resolvePhotoAspect(image: image, item: item)
                let metrics = SlideCarrierMetrics.compute(containerSize: lightTableStageBounds.size, aspect: aspect)
                return CGRect(
                    x: lightTableStageBounds.midX - metrics.frameTotalW * 0.5,
                    y: lightTableStageBounds.midY - metrics.frameTotalH * 0.5,
                    width: metrics.frameTotalW,
                    height: metrics.frameTotalH
                )
            } else {
                let aspect = SlideCarrierMetrics.resolvePhotoAspect(image: image, item: item)
                let imgSize = image?.size ?? CGSize(width: aspect * 1000, height: 1000)
                let fitted = fittedSizeForUnlitStage(imgSize: imgSize, container: lightTableStageBounds.size, padding: Self.unlitStagePadding)
                return CGRect(
                    x: lightTableStageBounds.midX - fitted.width * 0.5,
                    y: lightTableStageBounds.midY - fitted.height * 0.5,
                    width: fitted.width,
                    height: fitted.height
                )
            }
        }
        return measuredPhotoFrame.rect
    }

    private func handleRapidBrowseSettled() {
        guard viewModel.workspaceMode == .contactSheet,
              (viewModel.isLoupeMode || viewModel.isFocusCullingMode),
              !viewModel.isCompareMode,
              viewModel.isLightTableLit else {
            return
        }
    }

    // MARK: - 5000K Milky Acrylic Diffuser Surface (§3.2)

    private var lightTableSurface: some View {
        LightTableDiffuserSurface(brightness: diffuserBrightness, scrimOpacity: 0)
    }

    // MARK: - Contact Sheet Grid = 35mm Plastic Slide Mounts (§3.3)

    private var contactSheetGrid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: viewModel.gridColumnSize, maximum: viewModel.gridColumnSize + 60), spacing: 18)],
                    spacing: 18
                ) {
                    ForEach(viewModel.filteredItems) { item in
                        slideMountCard(item)
                            .id(item.url)
                    }
                }
                .padding(20)
            }
            .background(BlixTheme.obsidianBg)
            .onAppear {
                scrollGridToSelected(using: proxy, animated: false)
            }
            .task(id: viewModel.activeRollID) {
                await Task.yield()
                guard !Task.isCancelled else { return }
                scrollGridToSelected(using: proxy, animated: false)
                try? await Task.sleep(nanoseconds: 30_000_000)
                guard !Task.isCancelled else { return }
                scrollGridToSelected(using: proxy, animated: false)
            }
            .onChange(of: viewModel.selectedItemURL) { _, newURL in
                scrollGridTo(url: newURL, using: proxy, animated: !reduceMotion)
            }
            .onChange(of: viewModel.filteredItems.map(\.url)) { _, _ in
                scrollGridToSelected(using: proxy, animated: false)
            }
        }
    }

    private func scrollGridToSelected(using proxy: ScrollViewProxy, animated: Bool) {
        scrollGridTo(url: viewModel.selectedItemURL, using: proxy, animated: animated)
    }

    private func scrollGridTo(url: URL?, using proxy: ScrollViewProxy, animated: Bool) {
        guard let url, viewModel.filteredItems.contains(where: { $0.url == url }) else { return }
        if animated {
            withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                proxy.scrollTo(url, anchor: .center)
            }
        } else {
            proxy.scrollTo(url, anchor: .center)
        }
    }

    /// Flat 50×50mm 35mm archival plastic slide mount (`#D8D5CE`) with real 72% (36/50) aperture cutout,
    /// engraved top frame code, hover-only filename, and physical lift on selection (no white outline stroke).
    private func slideMountCard(_ item: FilmFrame) -> some View {
        let isSelected = viewModel.selectedItemURL == item.url
        let isHovered = hoveredItemURL == item.url
        let thumb = viewModel.displayThumbnail(for: item.url)

        let mountInkPrimary = Color(red: 0.16, green: 0.155, blue: 0.148)
        let mountInkSecondary = Color(red: 0.36, green: 0.35, blue: 0.33)
        let mountStampAmber = Color(red: 0.48, green: 0.31, blue: 0.08)
        let mountStampEmerald = Color(red: 0.11, green: 0.44, blue: 0.25)
        let mountStampCrimson = Color(red: 0.64, green: 0.16, blue: 0.14)

        let photoAspect: CGFloat = {
            if let img = thumb, img.size.width > 0, img.size.height > 0 {
                return img.size.width / img.size.height
            }
            if let meta = item.metadata, meta.width > 0, meta.height > 0 {
                return CGFloat(meta.width) / CGFloat(meta.height)
            }
            return 1.5
        }()
        let isPortrait = photoAspect < 0.96
        let isSquare = photoAspect >= 0.96 && photoAspect <= 1.04

        return GeometryReader { geo in
            let mountW = geo.size.width
            let apertureSize: CGSize = {
                if isSquare {
                    let s = mountW * 0.68
                    return CGSize(width: s, height: s)
                } else if isPortrait {
                    let h = mountW * 0.72
                    let w = min(mountW * 0.64, max(mountW * 0.44, h * photoAspect))
                    return CGSize(width: w, height: h)
                } else {
                    let w = mountW * 0.72
                    let h = min(mountW * 0.64, max(mountW * 0.44, w / photoAspect))
                    return CGSize(width: w, height: h)
                }
            }()

            ZStack {
                // Entire card IS the flat matte 50×50mm 35mm plastic slide mount
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .fill(BlixTheme.slideMountIvory)
                    .shadow(
                        color: Color.black.opacity(isSelected ? 0.78 : (isHovered ? 0.52 : 0.34)),
                        radius: isSelected ? 18 : (isHovered ? 10 : 6),
                        y: isSelected ? 10 : (isHovered ? 4 : 2)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                            .stroke(
                                isSelected && reduceMotion
                                    ? mountInkPrimary.opacity(0.65)
                                    : Color.black.opacity(0.22),
                                lineWidth: isSelected && reduceMotion ? 1.25 : 0.75
                            )
                    )
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Color.white.opacity(0.35))
                            .frame(height: 0.75)
                            .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                    }

                // Centered recessed 36×24mm (72%) aperture window
                ZStack {
                    BlixTheme.obsidianBg

                    if let img = thumb {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .opacity(item.flag == .rejected ? 0.35 : 1.0)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }

                    if item.flag == .rejected {
                        BlixIconView(icon: .close, size: 22, weight: .semibold)
                            .foregroundStyle(BlixTheme.safelightCrimson.opacity(0.85))
                    }
                }
                .frame(width: apertureSize.width, height: apertureSize.height)
                .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                // 1pt recessed inner shadow around the plastic mount aperture cutout
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.black.opacity(0.55))
                        .frame(height: 1.25)
                }
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.black.opacity(0.35))
                        .frame(width: 1.0)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                        .stroke(Color.black.opacity(0.45), lineWidth: 1.0)
                )
                .modifier(
                    OptionalMatchedGeometry(
                        id: "blix-grid-lightbox-\(item.url.path)",
                        namespace: gridLightboxNamespace,
                        isSource: true,
                        enabled: !reduceMotion
                    )
                )

                // Top & bottom mount engravings (overlaid cleanly in mount margins)
                VStack(spacing: 0) {
                    // Top mount edge: frame code engraving + flag + corner stamp
                    HStack(alignment: .center, spacing: 4) {
                        Text(item.frameCode)
                            .blixRebate(
                                size: 9,
                                tracking: 0.5,
                                color: isSelected ? mountInkPrimary : mountInkSecondary
                            )

                        Spacer(minLength: 4)

                        if item.flag == .picked {
                            BlixIconView(icon: .pickFilled, size: 10, isActive: true)
                                .foregroundStyle(mountStampEmerald)
                                .frame(width: 14, height: 14, alignment: .center)
                        } else if item.flag == .rejected {
                            BlixIconView(icon: .rejectFilled, size: 10, isActive: true)
                                .foregroundStyle(mountStampCrimson)
                                .frame(width: 14, height: 14, alignment: .center)
                        }

                        if item.isPrinted {
                            Text(settings.t(.printedBadge))
                                .font(BlixType.caption.weight(.semibold))
                                .foregroundStyle(mountStampEmerald)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .overlay(
                                    RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                        .stroke(mountStampEmerald.opacity(0.65), lineWidth: 0.75)
                                )
                        } else if item.hasEdits {
                            Text(settings.t(.editedBadge))
                                .font(BlixType.caption.weight(.semibold))
                                .foregroundStyle(mountStampAmber)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .overlay(
                                    RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                        .stroke(mountStampAmber.opacity(0.60), lineWidth: 0.75)
                                )
                        }
                    }
                    .frame(minHeight: 14)
                    .padding(.horizontal, 8)
                    .padding(.top, 5)

                    Spacer(minLength: 0)

                    // Bottom mount edge: filename ONLY on hover + star rating
                    HStack(alignment: .center, spacing: 4) {
                        if isHovered {
                            Text(item.fileName)
                                .blixEngraving(size: 10, tracking: 0.2)
                                .foregroundStyle(mountInkPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .transition(.opacity)
                        }

                        Spacer(minLength: 2)

                        if item.rating > 0 || isHovered {
                            LightTableStarRatingControl(
                                rating: item.rating,
                                starWidth: 16,
                                starHeight: 20,
                                iconSize: 10,
                                activeColor: mountStampAmber,
                                previewColor: mountStampAmber.opacity(0.62),
                                inactiveColor: mountInkSecondary.opacity(0.45)
                            ) { newRating in
                                viewModel.setRating(newRating, for: item.url)
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 2)
                }
            }
            .frame(width: mountW, height: mountW)
        }
        .aspectRatio(1.0, contentMode: .fit)
        .scaleEffect(isSelected && !reduceMotion ? 1.02 : 1.0)
        .offset(y: isSelected && !reduceMotion ? -2 : 0)
        .zIndex(isSelected ? 2 : (isHovered ? 1 : 0))
        .animation(BlixMotion.resolve(BlixMotion.lever, reduceMotion: reduceMotion), value: isSelected)
        .animation(BlixMotion.resolve(.easeOut(duration: 0.12), reduceMotion: reduceMotion), value: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .blixCursor(.pointingHand)
        .accessibilityLabel("\(settings.t(.slideMountLabel)) \(item.frameCode), \(item.fileName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            hoveredItemURL = hovering ? item.url : (hoveredItemURL == item.url ? nil : hoveredItemURL)
        }
        .onTapGesture {
            let now = Date()
            if let last = lastGridTap,
               last.url == item.url,
               now.timeIntervalSince(last.time) < 0.32 {
                lastGridTap = nil
                withAnimation(BlixMotion.resolve(BlixMotion.lever, reduceMotion: reduceMotion)) {
                    viewModel.openInLightTable(item.url)
                }
            } else {
                lastGridTap = (item.url, now)
                viewModel.selectItem(item.url)
            }
        }
        .contextMenu {
            if item.flag != .rejected {
                Button(settings.t(.openInDarkroom)) { viewModel.openInDarkroom(item.url) }
            }
            Divider()
            Button(settings.t(.pickAction)) { viewModel.setFlag(.picked, for: item.url) }
            Button(settings.t(.rejectAction)) { viewModel.setFlag(.rejected, for: item.url) }
            Button(settings.t(.unflagAction)) { viewModel.setFlag(.unflagged, for: item.url) }
        }
    }

    // MARK: - Loupe Light Table Mode (§3.2, P0-2)

    private var loupeLightTable: some View {
        ZStack {
            VStack(spacing: 0) {
                ZStack {
                    lightTableSurface

                    // Only intercept gestures here when the 5000K Light Table box is ON; when unlit,
                    // `LightTableMetalCanvasView` handles both Optical Loupe and manual pinch/pan natively on GPU.
                    LoupeZoomGestureOverlay(isActive: viewModel.isOpticalLoupeActive && viewModel.isLightTableLit) { up in
                        viewModel.stepLoupeMagnification(up: up)
                    }

                    if let item = viewModel.selectedLibraryItem {
                        let fullDevImg = (viewModel.isLightTableShowDeveloped && viewModel.developedFullResLoupeURL == item.url)
                            ? viewModel.developedFullResLoupeImage
                            : nil
                        let devImg = (viewModel.isLightTableShowDeveloped && viewModel.developedLoupeImageURL == item.url)
                            ? viewModel.developedLoupeImage
                            : nil
                        let fullHiImg = (viewModel.fullResLoupeImageURL == item.url) ? viewModel.fullResLoupeImage : nil
                        let hiImg = (viewModel.loupeImageURL == item.url) ? viewModel.loupeImage : nil
                        let devFallback = viewModel.isLightTableShowDeveloped ? viewModel.developedThumbnails[item.url] : nil

                        let fastDisplayImg: NSImage? = {
                            if viewModel.isLightTableShowDeveloped && item.hasEdits {
                                return devImg ?? devFallback ?? hiImg ?? viewModel.thumbnails[item.url]
                            }
                            return hiImg ?? viewModel.thumbnails[item.url]
                        }()

                        let hqDisplayImg: NSImage? = {
                            if viewModel.isLightTableShowDeveloped && item.hasEdits {
                                return fullDevImg
                            }
                            return fullHiImg
                        }()

                        let metalDisplayImg: NSImage? = hqDisplayImg ?? fastDisplayImg

                        if viewModel.isLightTableLit {
                            let appliedStock = viewModel.isLightTableShowDeveloped ? viewModel.appliedFilmStock(for: item.url) : nil
                            let outgoingSlide: OutgoingSlideDescriptor? = {
                                guard let img = viewModel.lastFrameSwitchOutgoingImage else { return nil }
                                let outURL = viewModel.lastFrameSwitch?.outgoingURL
                                let outItem = outURL.flatMap { u in viewModel.libraryItems.first(where: { $0.url == u }) }
                                let outStock = outURL.flatMap { u in
                                    viewModel.isLightTableShowDeveloped ? viewModel.appliedFilmStock(for: u) : nil
                                }
                                return OutgoingSlideDescriptor(
                                    image: img,
                                    item: outItem,
                                    filmStock: outStock,
                                    captureDate: outURL.flatMap { viewModel.captureDates[$0] },
                                    captureISO: outURL.flatMap { viewModel.captureISOs[$0] }
                                )
                            }()
                            let isStageHiddenForTweezers = (activeTweezersFlight != nil && activeTweezersFlight?.isLit == true)

                            SingleSlideLightTableView(
                                item: item,
                                fastImage: fastDisplayImg,
                                hqImage: hqDisplayImg,
                                outgoingSlide: outgoingSlide,
                                frameSwitchEvent: viewModel.lastFrameSwitch,
                                rapidBrowseSettledToken: viewModel.rapidBrowseSettledToken,
                                isHiddenForTweezersFlight: isStageHiddenForTweezers,
                                hasValidTweezersDest: (!lightTableStageBounds.isEmpty || !measuredPhotoFrame.rect.isEmpty)
                                    && (viewModel.lastFrameSwitchTweezersImage != nil || viewModel.displayThumbnail(for: item.url) != nil),
                                filmStock: appliedStock,
                                captureDate: viewModel.captureDates[item.url],
                                captureISO: viewModel.captureISOs[item.url],
                                isLoupeActive: viewModel.isOpticalLoupeActive,
                                magnification: viewModel.loupeMagnification,
                                lightSpillIntensity: diffuserBrightness,
                                stageCoordinateSpaceName: "blix-light-table-stage",
                                gridLightboxNamespace: gridLightboxNamespace
                            )
                        } else if let img = metalDisplayImg {
                            LightTableMetalCanvasView(
                                photoURL: item.url,
                                image: img,
                                renderEngine: viewModel.renderEngine,
                                contentPadding: Self.unlitStagePadding,
                                isLoupeActive: viewModel.isOpticalLoupeActive,
                                loupeMagnification: viewModel.loupeMagnification,
                                isManualZoomEnabled: viewModel.canManuallyZoomLightTable,
                                externalZoomScale: viewModel.lightTableZoomScale,
                                zoomCommandToken: viewModel.lightTableZoomCommandToken,
                                frameSwitchEvent: viewModel.lastFrameSwitch,
                                rapidBrowseSettledToken: viewModel.rapidBrowseSettledToken,
                                onZoomSync: { scale, justStarted in
                                    viewModel.syncLightTableZoomFromGesture(scale, justStartedZooming: justStarted)
                                },
                                onLoupeMagnificationStep: { up in
                                    viewModel.stepLoupeMagnification(up: up)
                                }
                            )
                            .opacity(item.flag == .rejected ? 0.45 : 1.0)
                            .background(
                                GeometryReader { geo in
                                    let frameInStage = geo.frame(in: .named("blix-light-table-stage"))
                                    let fitted = fittedSizeForUnlitStage(imgSize: img.size, container: frameInStage.size, padding: Self.unlitStagePadding)
                                    let photoRect = CGRect(
                                        x: frameInStage.midX - fitted.width * 0.5,
                                        y: frameInStage.midY - fitted.height * 0.5,
                                        width: fitted.width,
                                        height: fitted.height
                                    )
                                    Color.clear.preference(
                                        key: LightTablePhotoFramePreferenceKey.self,
                                        value: MeasuredPhotoFrame(url: item.url, rect: photoRect)
                                    )
                                }
                            )
                            .modifier(
                                OptionalMatchedGeometry(
                                    id: "blix-grid-lightbox-\(item.url.path)",
                                    namespace: gridLightboxNamespace,
                                    isSource: true,
                                    enabled: !reduceMotion
                                )
                            )
                        } else {
                            ProgressView()
                        }

                        // Brief tactile flag stamp overlay during Focus Culling auto-advance
                        if let feedbackFlag = viewModel.focusCullingFeedbackFlag, feedbackFlag != .unflagged {
                            VStack {
                                Spacer()
                                HStack {
                                    Spacer()
                                    HStack(spacing: 6) {
                                        BlixIconView(
                                            icon: feedbackFlag == .picked ? .pickFilled : .rejectFilled,
                                            size: 13,
                                            isActive: true,
                                            weight: .bold
                                        )
                                        Text(feedbackFlag == .picked ? settings.t(.filterPicked) : settings.t(.filterRejected))
                                            .font(BlixType.body.weight(.semibold))
                                    }
                                    .foregroundStyle(feedbackFlag == .picked ? BlixTheme.pickEmerald : BlixTheme.safelightCrimson)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        BlixTheme.obsidianBg.opacity(0.90),
                                        in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: BlixTheme.radiusControl).stroke(
                                            (feedbackFlag == .picked ? BlixTheme.pickEmerald : BlixTheme.safelightCrimson).opacity(0.5),
                                            lineWidth: 1
                                        )
                                    )
                                    .padding(20)
                                }
                            }
                            .transition(.opacity)
                            .allowsHitTesting(false)
                        }

                        cullUndoFeedbackOverlay
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    GeometryReader { stageGeo in
                        Color.clear.preference(
                            key: LightTableStageBoundsPreferenceKey.self,
                            value: stageGeo.frame(in: .named("blix-light-table-stage"))
                        )
                    }
                )
                .clipped()

                if !viewModel.isFocusCullingMode {
                    if let item = viewModel.selectedLibraryItem {
                        lightTableActionBar(item: item)
                    }

                    if settings.showLightTableFilmstrip {
                        BlixHairline()

                        FilmstripView(
                            viewModel: viewModel,
                            settings: settings,
                            workspaceMode: .contactSheet,
                            enableTweezersPickup: true,
                            coordinateSpaceName: "blix-light-table-stage"
                        )
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }

            // Tier 3 Tweezers Pickup 3-phase perforated 35mm carrier flight overlay (400ms)
            // Uses live fast/developed preview as it loads during flight (NEVER animates 45MP through SwiftUI)
            if let flight = activeTweezersFlight, !reduceMotion {
                let targetItem = viewModel.selectedLibraryItem?.url == flight.targetURL
                    ? viewModel.selectedLibraryItem
                    : viewModel.libraryItems.first(where: { $0.url == flight.targetURL })
                let liveFlightImage: NSImage = {
                    if viewModel.selectedItemURL == flight.targetURL {
                        if viewModel.isLightTableShowDeveloped, targetItem?.hasEdits == true {
                            return (viewModel.developedLoupeImageURL == flight.targetURL ? viewModel.developedLoupeImage : nil)
                                ?? viewModel.developedThumbnails[flight.targetURL]
                                ?? (viewModel.loupeImageURL == flight.targetURL ? viewModel.loupeImage : nil)
                                ?? flight.fallbackImage
                        }
                        return (viewModel.loupeImageURL == flight.targetURL ? viewModel.loupeImage : nil)
                            ?? flight.fallbackImage
                    }
                    return flight.fallbackImage
                }()
                let appliedStock = (flight.isLit && viewModel.isLightTableShowDeveloped)
                    ? viewModel.appliedFilmStock(for: flight.targetURL)
                    : nil
                let resolvedDestFrame: CGRect = {
                    let computed = computeTweezersDestFrame(
                        for: flight.targetURL,
                        image: liveFlightImage,
                        item: targetItem,
                        isLit: flight.isLit
                    )
                    return computed.isEmpty ? flight.fallbackDestFrame : computed
                }()

                TweezersFlightOverlay(
                    progress: tweezersProgress,
                    image: liveFlightImage,
                    sourceFrame: flight.sourceFrame,
                    destFrame: resolvedDestFrame,
                    isLightTableLit: flight.isLit,
                    isRejected: targetItem?.flag == .rejected,
                    item: targetItem,
                    filmStock: appliedStock,
                    captureDate: viewModel.captureDates[flight.targetURL],
                    captureISO: viewModel.captureISOs[flight.targetURL],
                    lightSpillIntensity: diffuserBrightness
                )
                .allowsHitTesting(false)
            }
        }
        .clipped()
        .coordinateSpace(name: "blix-light-table-stage")
        .onPreferenceChange(LightTablePhotoFramePreferenceKey.self) { frame in
            if !frame.rect.isEmpty {
                measuredPhotoFrame = frame
            }
        }
        .onPreferenceChange(LightTableStageBoundsPreferenceKey.self) { bounds in
            if !bounds.isEmpty {
                lightTableStageBounds = bounds
            }
        }
    }

    private func fittedSizeForUnlitStage(imgSize: CGSize, container: CGSize, padding: CGFloat) -> CGSize {
        let availW = max(1, container.width - padding * 2)
        let availH = max(1, container.height - padding * 2)
        guard imgSize.width > 0, imgSize.height > 0 else {
            return CGSize(width: availW, height: availH)
        }
        let scale = min(availW / imgSize.width, availH / imgSize.height)
        return CGSize(width: imgSize.width * scale, height: imgSize.height * scale)
    }

    // MARK: - Bottom Action Bar (Fixed Slots, P0-2, TopPlate, Single Vermilion ShutterButton)

    private func lightTableActionBar(item: FilmFrame) -> some View {
        let showingDeveloped = item.hasEdits && viewModel.isLightTableShowDeveloped
        let showingOriginal = item.hasEdits && !viewModel.isLightTableShowDeveloped

        return GeometryReader { geo in
            let isTight = geo.size.width < 1044

            HStack(alignment: .center, spacing: isTight ? 6 : 10) {
                HStack(alignment: .center, spacing: 6) {
                    Text(item.frameCode)
                        .blixRebate(size: 10, tracking: 0.4, color: BlixTheme.rebateInk)
                    Circle()
                        .fill(BlixTheme.mutedStone.opacity(0.75))
                        .frame(width: 2.5, height: 2.5)
                    Text(item.fileName)
                        .blixEngraving(size: 11, tracking: 0.3)
                        .foregroundStyle(BlixTheme.paperIvory)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                LightTableStarRatingControl(
                    rating: item.rating,
                    starWidth: 18,
                    starHeight: 24,
                    iconSize: 11,
                    activeColor: BlixTheme.rebateInk,
                    previewColor: BlixTheme.rebateInk.opacity(0.65),
                    inactiveColor: BlixTheme.warmStone.opacity(0.85)
                ) { newRating in
                    viewModel.setRating(newRating, for: item.url)
                }

                Spacer(minLength: 6)

                // Transient status readouts sit LEFT of the pinned action buttons so buttons never shift (P0-2)
                HStack(spacing: 6) {
                    if viewModel.isRenderingLoupeDeveloped || viewModel.isUpgradingLightTableHQ {
                        ProgressView()
                            .controlSize(.mini)
                    } else if viewModel.isLightTableHQReady(for: item) {
                        BlixMicroBadge(
                            text: "HQ",
                            foreground: BlixTheme.pickEmerald,
                            background: BlixTheme.pickEmerald.opacity(0.12),
                            border: BlixTheme.pickEmerald.opacity(0.35)
                        )
                    }

                    if !viewModel.isLightTableLit && viewModel.lightTableZoomScale > 1.01 {
                        Button {
                            viewModel.resetLightTableZoom()
                        } label: {
                            BlixMicroBadge(
                                text: "\(Int((viewModel.lightTableZoomScale * 100).rounded()))%",
                                foreground: BlixTheme.paperIvory,
                                background: BlixTheme.elevatedBg,
                                border: BlixTheme.strongBorder
                            )
                        }
                        .buttonStyle(.plain)
                        .blixCursor(.pointingHand)
                        .help(settings.t(.zoomReset))
                    }
                }

                // Recessed Viewing Bay — groups Before/After, 5000K Backlight, Optical Loupe, and Filmstrip Tray
                BlixRecessedBay {
                    BlixBayButton(
                        showingDeveloped
                            ? settings.t(.lightTableShowDeveloped)
                            : settings.t(.lightTableShowOriginal),
                        icon: .beforeAfter,
                        isActive: showingOriginal,
                        isDisabled: !item.hasEdits,
                        iconIsActive: showingOriginal
                    ) {
                        viewModel.isLightTableShowDeveloped.toggle()
                        BlixFeedback.shared.play(.loupeClick)
                    }
                    .help("\(settings.t(.lightTableShowOriginal)) / \(settings.t(.lightTableShowDeveloped))")

                    BlixBayButton(
                        icon: .backlight,
                        isActive: viewModel.isLightTableLit,
                        activeIndicator: BlixTheme.rebateInk,
                        showActiveLED: true,
                        iconTint: viewModel.isLightTableLit ? BlixTheme.rebateInk : nil
                    ) {
                        viewModel.isLightTableLit.toggle()
                        BlixFeedback.shared.play(.lightSwitch)
                    }
                    .help(settings.t(.lightTableBacklightHint))
                    .accessibilityLabel(settings.t(.lightTableBacklightHint))

                    BlixLoupeToggleButton(
                        magnification: viewModel.loupeMagnification,
                        isActive: viewModel.isOpticalLoupeActive,
                        compactBay: true,
                        helpText: settings.t(.opticalLoupeHint),
                        onToggle: {
                            viewModel.toggleOpticalLoupe()
                        },
                        onSelectMagnification: { mag in
                            viewModel.loupeMagnification = mag
                            viewModel.isOpticalLoupeActive = true
                            viewModel.scheduleLightTableFullResUpgrade(for: item.url, immediate: true)
                            BlixFeedback.shared.play(.loupeClick)
                        }
                    )

                    BlixBayButton(
                        icon: .filmstripTray,
                        isActive: settings.showLightTableFilmstrip,
                        showActiveLED: false
                    ) {
                        withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                            settings.showLightTableFilmstrip.toggle()
                        }
                        BlixFeedback.shared.play(.loupeClick)
                    }
                    .help(settings.t(.toggleLightTableFilmstrip))
                    .accessibilityLabel(settings.t(.toggleLightTableFilmstrip))
                }

                BlixHairline(axis: .vertical)
                    .frame(height: 14)

                // Fixed Culling & Develop Actions Group
                HStack(spacing: 6) {
                    BlixPillButton(
                        isTight ? nil : settings.t(.filterPicked),
                        icon: item.flag == .picked ? .pickFilled : .pick,
                        style: .subtle,
                        isActive: item.flag == .picked,
                        compact: true,
                        activeIndicator: BlixTheme.pickEmerald
                    ) {
                        viewModel.setFlag(item.flag == .picked ? .unflagged : .picked, for: item.url)
                    }
                    .help(settings.t(.pickAction))
                    .accessibilityLabel(settings.t(.pickAction))

                    BlixPillButton(
                        isTight ? nil : settings.t(.filterRejected),
                        icon: item.flag == .rejected ? .rejectFilled : .reject,
                        style: item.flag == .rejected ? .destructive : .subtle,
                        isActive: item.flag == .rejected,
                        compact: true
                    ) {
                        viewModel.setFlag(item.flag == .rejected ? .unflagged : .rejected, for: item.url)
                    }
                    .help(settings.t(.rejectAction))
                    .accessibilityLabel(settings.t(.rejectAction))

                    // Sole vermilion Red Dot element in Light Table
                    ShutterButton(
                        title: settings.t(.openInDarkroom),
                        icon: .darkroom,
                        sound: .leverWind,
                        isDisabled: item.flag == .rejected,
                        compact: true
                    ) {
                        viewModel.openInDarkroom(item.url)
                    }
                }
            }
            .padding(.horizontal, isTight ? 12 : 16)
            .frame(width: geo.size.width, height: 36)
        }
        .frame(height: 36)
        .blixTopPlate()
    }

    // MARK: - Offline / Empty / Hint Bars

    private func offlineRollState(_ roll: FilmRoll) -> some View {
        VStack(spacing: 14) {
            BlixIconView(icon: .offlineDrive, size: 24)
                .foregroundStyle(BlixTheme.safelightCrimson.opacity(0.85))
            Text(settings.t(.rollOffline))
                .font(BlixType.title)
                .foregroundStyle(BlixTheme.paperIvory)
            Text(settings.t(.rollOfflineHint))
                .font(BlixType.bodySmall)
                .foregroundStyle(BlixTheme.warmStone)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            BlixPillButton(
                settings.t(.finishRoll),
                style: .destructive
            ) {
                viewModel.closeRoll(roll.id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BlixTheme.obsidianBg)
    }

    private var emptyFilterState: some View {
        let trimmedQuery = viewModel.filter.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasQuery = !trimmedQuery.isEmpty
        let hasOtherFilters = (viewModel.filter.flagFilter != .all || viewModel.filter.minRating > 0)

        return VStack(spacing: 12) {
            BlixIconView(icon: hasQuery ? .search : .stageFilm, size: 24)
                .foregroundStyle(BlixTheme.warmStone)
            Text(
                hasQuery
                    ? String(format: settings.t(.noMatchingSearchFmt), trimmedQuery)
                    : settings.t(.noMatchingFrames)
            )
            .font(BlixType.body)
            .foregroundStyle(BlixTheme.silverInk)

            if hasQuery || hasOtherFilters {
                HStack(spacing: 8) {
                    if hasQuery {
                        BlixPillButton(
                            settings.t(.clearSearchBtn),
                            icon: .close,
                            style: .subtle,
                            compact: true
                        ) {
                            viewModel.filter.searchText = ""
                            if isSearchBarVisible {
                                isSearchFieldFocused = true
                            }
                        }
                    }

                    if hasOtherFilters {
                        BlixPillButton(
                            settings.t(.resetFiltersBtn),
                            icon: .reset,
                            style: .ghost,
                            compact: true
                        ) {
                            withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                                viewModel.filter.flagFilter = .all
                                viewModel.filter.minRating = 0
                                viewModel.filter.searchText = ""
                            }
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BlixTheme.obsidianBg)
    }

    // MARK: - Persistent Sculpted Shortcut Dock (Quick Cull & Compare Modes)

    private var persistentShortcutDock: some View {
        GeometryReader { geo in
            let isTight = geo.size.width < 1140
            let groupSpacing: CGFloat = isTight ? 6 : 10

            HStack(alignment: .center, spacing: groupSpacing) {
                Spacer(minLength: 0)

                if viewModel.isCompareMode {
                    compareShortcutDockItems(spacing: groupSpacing)
                } else {
                    quickCullShortcutDockItems(spacing: groupSpacing)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(width: geo.size.width, height: 38)
        }
        .frame(height: 38)
        .blixTopPlate()
    }

    @ViewBuilder
    private func quickCullShortcutDockItems(spacing: CGFloat) -> some View {
        let selectedURL = viewModel.selectedItemURL
        let canOpenDarkroom = selectedURL.map { !viewModel.isRejected($0) } ?? false
        let canCompare = viewModel.filteredItems.count >= 2

        HStack(alignment: .center, spacing: spacing) {
            ShortcutDockButton(
                sequence: .alternatives([.single("P"), .single("↑")]),
                label: settings.t(.dockPick),
                tint: BlixTheme.pickEmerald,
                isDisabled: selectedURL == nil,
                helpText: settings.t(.shortcutFocusPickAdvance)
            ) {
                viewModel.setCullFlagAndAdvance(.picked)
                acquireContactSheetFocus()
            }

            ShortcutDockButton(
                sequence: .alternatives([.single("X"), .single("↓")]),
                label: settings.t(.dockReject),
                tint: BlixTheme.safelightCrimson,
                isDisabled: selectedURL == nil,
                helpText: settings.t(.shortcutFocusRejectAdvance)
            ) {
                viewModel.setCullFlagAndAdvance(.rejected)
                acquireContactSheetFocus()
            }

            ShortcutDockButton(
                sequence: .pair("←", "→"),
                label: settings.t(.dockSkip),
                isDisabled: viewModel.filteredItems.count < 2,
                helpText: settings.t(.shortcutFocusSkipNav)
            ) {
                viewModel.stepFrame(direction: 1, isKeyRepeat: false)
                acquireContactSheetFocus()
            }

            ShortcutDockButton(
                sequence: .alternatives([.chord(["⌘", "Z"]), .single("⌫")]),
                label: settings.t(.dockUndo),
                isDisabled: !viewModel.canUndoCull,
                helpText: undoCullHelpText
            ) {
                viewModel.undoLastCull()
                acquireContactSheetFocus()
            }

            BlixHairline(axis: .vertical)
                .frame(height: 14)

            ShortcutDockButton(
                sequence: .single("C"),
                label: settings.t(.dockCompare),
                isDisabled: !canCompare,
                helpText: settings.t(.shortcutFocusCompareBurst)
            ) {
                viewModel.toggleCompareMode()
            }

            ShortcutDockButton(
                sequence: .single("Z"),
                label: settings.t(.dockLoupe),
                isActive: viewModel.isOpticalLoupeActive,
                helpText: settings.t(.opticalLoupeHint)
            ) {
                viewModel.toggleOpticalLoupe()
            }

            ShortcutDockButton(
                sequence: .single("↩"),
                label: settings.t(.dockDarkroom),
                isDisabled: !canOpenDarkroom,
                helpText: settings.t(.shortcutOpenDarkroom)
            ) {
                if let url = selectedURL, !viewModel.isRejected(url) {
                    viewModel.openInDarkroom(url, exitLightTableSubmodes: true)
                }
            }

            BlixHairline(axis: .vertical)
                .frame(height: 14)

            ShortcutDockButton(
                sequence: .single("Esc"),
                label: settings.t(.dockExit),
                helpText: settings.t(.shortcutFocusExit)
            ) {
                viewModel.exitFocusCulling()
            }
        }
    }

    @ViewBuilder
    private func compareShortcutDockItems(spacing: CGFloat) -> some View {
        let hasFocusedSlot = viewModel.compareURLs.indices.contains(viewModel.compareFocusIndex)
        let focusedURL = hasFocusedSlot ? viewModel.compareURLs[viewModel.compareFocusIndex] : nil
        let canOpenDarkroom = focusedURL.map { !viewModel.isRejected($0) } ?? false
        let canAddNext = viewModel.compareURLs.count < 4

        HStack(alignment: .center, spacing: spacing) {
            ShortcutDockButton(
                sequence: .range("1", "\(max(2, viewModel.compareURLs.count))"),
                label: settings.t(.dockSelectSlot),
                isDisabled: viewModel.compareURLs.count < 2,
                helpText: settings.t(.shortcutCompareSelect)
            ) {
                guard !viewModel.compareURLs.isEmpty else { return }
                let nextIdx = (viewModel.compareFocusIndex + 1) % viewModel.compareURLs.count
                viewModel.compareFocusIndex = nextIdx
                viewModel.selectedItemURL = viewModel.compareURLs[nextIdx]
                BlixFeedback.shared.play(.loupeClick)
            }

            ShortcutDockButton(
                sequence: .alternatives([.single("P"), .single("↑")]),
                label: settings.t(.dockPick),
                tint: BlixTheme.pickEmerald,
                isDisabled: !hasFocusedSlot,
                helpText: settings.t(.shortcutComparePick)
            ) {
                viewModel.pickInCompare(at: viewModel.compareFocusIndex)
            }

            ShortcutDockButton(
                sequence: .alternatives([.single("X"), .single("↓")]),
                label: settings.t(.dockEliminate),
                tint: BlixTheme.safelightCrimson,
                isDisabled: !hasFocusedSlot,
                helpText: settings.t(.shortcutCompareEliminate)
            ) {
                viewModel.eliminateFromCompare(at: viewModel.compareFocusIndex)
                acquireContactSheetFocus()
            }

            ShortcutDockButton(
                sequence: .alternatives([.chord(["⌘", "Z"]), .single("⌫")]),
                label: settings.t(.dockUndo),
                isDisabled: !viewModel.canUndoCull,
                helpText: undoCullHelpText
            ) {
                viewModel.undoLastCull()
                acquireContactSheetFocus()
            }

            BlixHairline(axis: .vertical)
                .frame(height: 14)

            ShortcutDockButton(
                sequence: .single("Z"),
                label: settings.t(.dockSyncedLoupe),
                isActive: viewModel.isOpticalLoupeActive,
                helpText: settings.t(.opticalLoupeHint)
            ) {
                viewModel.toggleOpticalLoupe()
            }

            ShortcutDockButton(
                sequence: .single("+"),
                label: settings.t(.dockAddNext),
                isDisabled: !canAddNext,
                helpText: settings.t(.shortcutCompareAddNext)
            ) {
                viewModel.addNextToCompare()
            }

            ShortcutDockButton(
                sequence: .single("↩"),
                label: settings.t(.dockDarkroom),
                isDisabled: !canOpenDarkroom,
                helpText: settings.t(.shortcutOpenDarkroom)
            ) {
                if let url = focusedURL, !viewModel.isRejected(url) {
                    viewModel.openInDarkroom(url, exitLightTableSubmodes: true)
                }
            }

            BlixHairline(axis: .vertical)
                .frame(height: 14)

            ShortcutDockButton(
                sequence: .single("Esc"),
                label: settings.t(.dockBack),
                helpText: settings.t(.shortcutCompareExit)
            ) {
                viewModel.exitCompareMode()
            }
        }
    }
}

// MARK: - Machined Toolbar Search Trigger, Rating Dropdown, Compare Actions & Star Bar

private struct CompactRatingMenuLabel: View {
    let minRating: Int
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 3) {
            BlixIconView(
                icon: isActive ? .starFilled : .star,
                size: 12,
                isActive: isActive,
                weight: .medium
            )
            .foregroundStyle(
                isActive
                    ? BlixTheme.rebateInk
                    : (isHovering ? BlixTheme.paperIvory : BlixTheme.warmStone)
            )
            if isActive {
                Text("\(minRating)")
                    .blixEngraving(size: 10, tracking: 0.2)
                    .foregroundStyle(BlixTheme.paperIvory)
            }
            BlixIconView(
                icon: .chevronUpDown,
                size: 9,
                isActive: false,
                weight: .semibold
            )
            .foregroundStyle(BlixTheme.warmStone.opacity(0.85))
        }
        .padding(.horizontal, 7)
        .frame(height: BlixTheme.controlHeightCompact)
        .background(
            (isActive || isHovering) ? BlixTheme.elevatedBg : BlixTheme.recessBg,
            in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
        )
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(
                    (isActive || isHovering) ? BlixTheme.strongBorder : BlixTheme.subtleBorder,
                    lineWidth: 0.75
                )
        )
        .blixCursor(.pointingHand)
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isHovering = hovering
            }
        }
    }
}

private struct CompareSlotActionButton: View {
    let idleIcon: BlixIcon
    let activeIcon: BlixIcon
    let isActive: Bool
    let accentColor: Color
    let helpText: String
    let accessibilityLabel: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BlixTheme.radiusTight)

        Button(action: action) {
            BlixIconView(
                icon: isActive ? activeIcon : idleIcon,
                size: 12,
                isActive: isActive,
                weight: .semibold
            )
            .foregroundStyle(
                isActive
                    ? BlixTheme.obsidianBg
                    : (isHovered ? BlixTheme.paperBright : accentColor)
            )
            .frame(width: 24, height: 22)
            .background(
                isActive
                    ? accentColor
                    : (isHovered ? accentColor.opacity(0.24) : BlixTheme.obsidianBg.opacity(0.88)),
                in: shape
            )
            .overlay(
                shape.stroke(
                    accentColor.opacity(isActive || isHovered ? 0.85 : 0.48),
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

private struct LightTableStarRatingControl: View {
    let rating: Int
    let starWidth: CGFloat
    let starHeight: CGFloat
    let iconSize: CGFloat
    let activeColor: Color
    let previewColor: Color
    let inactiveColor: Color
    let onSelect: (Int) -> Void

    @State private var hoveredStar: Int?

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                let isRated = star <= rating
                let isPreviewed = hoveredStar.map { star <= $0 } ?? false
                let isFilled = isRated || isPreviewed
                let color = isRated ? activeColor : (isPreviewed ? previewColor : inactiveColor)

                Button {
                    onSelect(rating == star ? 0 : star)
                } label: {
                    BlixIconView(
                        icon: isFilled ? .starFilled : .star,
                        size: iconSize,
                        isActive: isRated,
                        weight: .medium
                    )
                    .foregroundStyle(color)
                    .frame(width: starWidth, height: starHeight)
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

private struct LightTableSearchTriggerButton: View {
    let title: String
    let isOpen: Bool
    let hasQuery: Bool
    let isDisabled: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 6) {
                if hasQuery {
                    Circle()
                        .fill(BlixTheme.pickEmerald)
                        .frame(width: 4.5, height: 4.5)
                }

                BlixIconView(
                    icon: .search,
                    size: 12,
                    isActive: isOpen && !isDisabled
                )
                .foregroundStyle(
                    isDisabled
                        ? BlixTheme.mutedStone
                        : (isOpen || isHovered ? BlixTheme.paperIvory : BlixTheme.warmStone)
                )

                Text(title)
                    .font(BlixType.bodySmall.weight(.medium))
                    .foregroundStyle(
                        isDisabled
                            ? BlixTheme.mutedStone
                            : (isOpen || isHovered ? BlixTheme.paperIvory : BlixTheme.silverInk)
                    )
                    .lineLimit(1)

                Text("⌘F")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(
                        isDisabled
                            ? BlixTheme.mutedStone.opacity(0.6)
                            : (isOpen ? BlixTheme.silverInk : BlixTheme.mutedStone)
                    )
                    .padding(.horizontal, 4)
                    .frame(height: 16)
                    .background(
                        isOpen ? BlixTheme.cardBg : BlixTheme.obsidianBg.opacity(0.55),
                        in: RoundedRectangle(cornerRadius: 2.5)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 2.5)
                            .stroke(BlixTheme.hairline, lineWidth: 0.5)
                    )
            }
            .padding(.horizontal, 8)
            .frame(height: BlixTheme.controlHeightCompact)
            .background(
                isOpen
                    ? (isHovered ? BlixTheme.controlHoverBg : BlixTheme.elevatedBg)
                    : (isHovered && !isDisabled ? BlixTheme.elevatedBg : BlixTheme.recessBg),
                in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
            )
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .stroke(
                        isOpen || (isHovered && !isDisabled)
                            ? BlixTheme.strongBorder
                            : BlixTheme.subtleBorder,
                        lineWidth: 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .fixedSize()
        .blixCursor(.pointingHand, isEnabled: !isDisabled)
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

private struct ShortcutDockButton: View {
    let sequence: BlixKeySequence
    let label: String
    var tint: Color? = nil
    var isActive: Bool = false
    var isDisabled: Bool = false
    var helpText: String? = nil
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var labelColor: Color {
        if isDisabled {
            return BlixTheme.warmStone.opacity(0.62)
        }
        if isActive || isHovered {
            return BlixTheme.paperIvory
        }
        return BlixTheme.silverInk
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 6) {
                BlixKeySequenceView(
                    sequence: sequence,
                    compact: true,
                    tint: tint,
                    dimmed: isDisabled
                )

                Text(label)
                    .font(BlixType.bodySmall.weight(isActive ? .semibold : .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .frame(height: 26)
            .background(
                isActive && !isDisabled
                    ? BlixTheme.elevatedBg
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
        .fixedSize()
        .blixCursor(.pointingHand, isEnabled: !isDisabled)
        .modifier(ShortcutDockOptionalHelp(text: helpText))
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

private struct ShortcutDockOptionalHelp: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text, !text.isEmpty {
            content.help(text)
        } else {
            content
        }
    }
}

// MARK: - Optional Matched Geometry Helper (Reduce Motion & Nil-Namespace Safe)

private struct OptionalMatchedGeometry: ViewModifier {
    let id: String
    let namespace: Namespace.ID?
    let isSource: Bool
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled, let namespace {
            content.matchedGeometryEffect(id: id, in: namespace, isSource: isSource)
        } else {
            content
        }
    }
}

// MARK: - Cached Static Acrylic Diffuser Grain & Size-Aware 5000K Diffuser (§3.2)

private enum AcrylicGrainCache {
    /// Generates a deterministic 256×256 tileable fine acrylic frost noise `CGImage` ONCE per process.
    static let cgImage: CGImage? = {
        let size = 256
        let count = size * size
        var bytes = [UInt8](repeating: 128, count: count)
        var rng: UInt64 = 0x5B17_C9A3_D41E_28F1
        for i in 0..<count {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let n1 = Int((rng >> 33) & 0xFF)
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let n2 = Int((rng >> 33) & 0xFF)
            // Triangular-distributed fine frost micro-texture centered at 128
            let centered = 128 + ((n1 + n2 - 255) / 2)
            bytes[i] = UInt8(max(0, min(255, centered)))
        }
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: size,
            height: size,
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            bytesPerRow: size,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }()
}

private struct LightTableDiffuserSurface: View {
    let brightness: Double
    var scrimOpacity: Double = 0.0

    var body: some View {
        ZStack {
            BlixTheme.obsidianBg

            if brightness > 0.001 {
                GeometryReader { geo in
                    let endRadius = max(geo.size.width, geo.size.height) * 0.75
                    ZStack {
                        // Size-aware 5000K milky acrylic radial gradient (~12% center-to-edge falloff)
                        RadialGradient(
                            colors: [
                                Color(red: 0.835, green: 0.816, blue: 0.778),
                                Color(red: 0.735, green: 0.718, blue: 0.682)
                            ],
                            center: .center,
                            startRadius: 24,
                            endRadius: max(120, endRadius)
                        )

                        // Cached static fine acrylic grain overlay (~2.5% opacity, zero per-frame generation)
                        if let grain = AcrylicGrainCache.cgImage {
                            Image(decorative: grain, scale: 1.0)
                                .resizable(resizingMode: .tile)
                                .blendMode(.overlay)
                                .opacity(0.026)
                        }

                        // Subtle recessed housing vignette around lightbox perimeter
                        Rectangle()
                            .stroke(Color.black.opacity(0.24), lineWidth: 14)
                            .blur(radius: 10)
                    }
                    .opacity(brightness)
                }
                .allowsHitTesting(false)
            }

            // Ultra-lightweight pure-GPU dark scrim pulse for slide-gate eclipse (zero gradient re-render)
            if scrimOpacity > 0.001 {
                Color.black
                    .opacity(scrimOpacity)
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Film Rebate Edge Typography Helper

private struct FilmEdgeStyle {
    let primary: String
    let secondary: String
    let ink: Color

    static func resolve(stock: CuratedFilmStock?, item: FilmFrame?, captureISO: Int?) -> FilmEdgeStyle {
        guard let stock else {
            return FilmEdgeStyle(
                primary: "BLIX SAFETY FILM",
                secondary: item?.rawRebateStamp(iso: captureISO) ?? "RAW",
                ink: Color(red: 0.90, green: 0.62, blue: 0.22).opacity(0.92)
            )
        }

        let cleanModel = stripBrandPrefix(stock.name, brand: stock.brand).uppercased()
        let isBW = stock.category == .blackAndWhite
        let silverInk = Color(red: 0.84, green: 0.83, blue: 0.79).opacity(0.90)

        switch stock.brand.lowercased() {
        case "blix":
            return FilmEdgeStyle(
                primary: "BLIX  \(cleanModel)",
                secondary: "STANDARD  \(stock.code)",
                ink: Color(red: 0.90, green: 0.62, blue: 0.22).opacity(0.92)
            )
        case "kodak":
            return FilmEdgeStyle(
                primary: "KODAK \(cleanModel)",
                secondary: "SAFETY FILM  \(stock.code)",
                ink: isBW ? silverInk : Color(red: 0.93, green: 0.67, blue: 0.22).opacity(0.94)
            )
        case "fuji":
            return FilmEdgeStyle(
                primary: "FUJIFILM  \(cleanModel)",
                secondary: stock.code,
                ink: isBW ? silverInk : Color(red: 0.90, green: 0.72, blue: 0.28).opacity(0.92)
            )
        case "ilford":
            return FilmEdgeStyle(
                primary: "ILFORD  \(cleanModel)",
                secondary: "PAN  \(stock.code)",
                ink: silverInk
            )
        case "agfa":
            return FilmEdgeStyle(
                primary: "AGFAPHOTO  \(cleanModel)",
                secondary: stock.code,
                ink: isBW ? silverInk : Color(red: 0.88, green: 0.50, blue: 0.28).opacity(0.92)
            )
        case "polaroid":
            return FilmEdgeStyle(
                primary: "POLAROID  \(cleanModel)",
                secondary: stock.code,
                ink: Color(red: 0.85, green: 0.84, blue: 0.81).opacity(0.88)
            )
        case "rollei":
            return FilmEdgeStyle(
                primary: "ROLLEI  \(cleanModel)",
                secondary: stock.code,
                ink: silverInk
            )
        case "lomography":
            return FilmEdgeStyle(
                primary: "LOMOGRAPHY  \(cleanModel)",
                secondary: stock.code,
                ink: isBW ? silverInk : Color(red: 0.91, green: 0.60, blue: 0.26).opacity(0.92)
            )
        default:
            return FilmEdgeStyle(
                primary: cleanModel,
                secondary: stock.code,
                ink: Color(red: 0.90, green: 0.62, blue: 0.22).opacity(0.92)
            )
        }
    }

    private static func stripBrandPrefix(_ name: String, brand: String) -> String {
        let lowerName = name.lowercased()
        let lowerBrand = brand.lowercased()
        if lowerName.hasPrefix(lowerBrand + " ") {
            return String(name.dropFirst(brand.count + 1))
        }
        return name
    }
}

// MARK: - Transparent Punched 35mm Film Base & Sprocket Rows (§3.2)

/// Renders a dark cellulose-acetate 35mm film strip base with genuinely transparent punched sprocket holes
/// (`.compositingGroup()` + `.blendMode(.destinationOut)` revealing the live diffuser or `obsidianBg` behind),
/// subtle 1pt top inner shadow inside each hole for film thickness, and a crisp 1px warm light-spill edge when lit.
private struct PunchedHorizontalFilmBase: View {
    let width: CGFloat
    let height: CGFloat
    let topSprocketY: CGFloat
    let bottomSprocketY: CGFloat
    let holeCount: Int
    let holeWidth: CGFloat
    let holeHeight: CGFloat
    let cornerRadius: CGFloat
    let horizontalInset: CGFloat
    let lightSpillIntensity: Double
    var shadowRadius: CGFloat = 18
    var shadowOpacity: Double = 0.45
    var shadowY: CGFloat = 7

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Layer 1: Dark acetate film base punched with real transparent sprocket holes
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                    .fill(Color(red: 0.055, green: 0.055, blue: 0.062))
                    .frame(width: width, height: height)

                SingleFrameSprocketRow(
                    count: holeCount,
                    holeWidth: holeWidth,
                    holeHeight: holeHeight,
                    cornerRadius: cornerRadius,
                    mode: .cutout
                )
                .frame(width: max(1, width - horizontalInset * 2), height: holeHeight)
                .offset(x: horizontalInset, y: topSprocketY)
                .blendMode(.destinationOut)

                SingleFrameSprocketRow(
                    count: holeCount,
                    holeWidth: holeWidth,
                    holeHeight: holeHeight,
                    cornerRadius: cornerRadius,
                    mode: .cutout
                )
                .frame(width: max(1, width - horizontalInset * 2), height: holeHeight)
                .offset(x: horizontalInset, y: bottomSprocketY)
                .blendMode(.destinationOut)
            }
            .compositingGroup()
            .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, y: shadowY)

            // Layer 2: Transparent inner bevel & 1pt top inner shadow inside every punched hole
            SingleFrameSprocketRow(
                count: holeCount,
                holeWidth: holeWidth,
                holeHeight: holeHeight,
                cornerRadius: cornerRadius,
                mode: .bevelOverlay
            )
            .frame(width: max(1, width - horizontalInset * 2), height: holeHeight)
            .offset(x: horizontalInset, y: topSprocketY)

            SingleFrameSprocketRow(
                count: holeCount,
                holeWidth: holeWidth,
                holeHeight: holeHeight,
                cornerRadius: cornerRadius,
                mode: .bevelOverlay
            )
            .frame(width: max(1, width - horizontalInset * 2), height: holeHeight)
            .offset(x: horizontalInset, y: bottomSprocketY)

            // Layer 3: Crisp 1px warm light-spill edge around the film strip when backlit
            if lightSpillIntensity > 0.01 {
                RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                    .stroke(
                        Color(red: 1.0, green: 0.94, blue: 0.82).opacity(0.44 * lightSpillIntensity),
                        lineWidth: 1.0
                    )
                    .frame(width: width + 1, height: height + 1)
                    .offset(x: -0.5, y: -0.5)
                    .shadow(
                        color: Color(red: 1.0, green: 0.92, blue: 0.78).opacity(0.28 * lightSpillIntensity),
                        radius: 2.5
                    )
            }
        }
        .frame(width: width, height: height)
        .allowsHitTesting(false)
    }
}

private struct SingleFrameSprocketRow: View {
    enum Mode {
        /// Opaque mask fill consumed inside `.compositingGroup()` + `.blendMode(.destinationOut)`
        case cutout
        /// Transparent interior with 1pt top inner shadow + hairline rim conveying film-base thickness
        case bevelOverlay
    }

    let count: Int
    let holeWidth: CGFloat
    let holeHeight: CGFloat
    let cornerRadius: CGFloat
    let mode: Mode

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                holeView
                if i < count - 1 {
                    Spacer(minLength: 4)
                }
            }
        }
    }

    @ViewBuilder
    private var holeView: some View {
        switch mode {
        case .cutout:
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(Color.black)
                .frame(width: holeWidth, height: holeHeight)
        case .bevelOverlay:
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(Color.clear)
                .frame(width: holeWidth, height: holeHeight)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.black.opacity(0.58))
                        .frame(height: 1.25)
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .stroke(Color.black.opacity(0.45), lineWidth: 0.75)
                )
        }
    }
}

// MARK: - Canonical 35mm Perforated Slide Carrier (Shared 1:1 by Active, Outgoing Ghost & Tweezers Flight)

private struct SlideCarrierMetrics: Equatable {
    static let padV: CGFloat = 11
    static let padH: CGFloat = 20
    static let topRebateH: CGFloat = 36
    static let bottomRebateH: CGFloat = 36
    static let sideBorder: CGFloat = 10
    static let topSprocketY: CGFloat = 17
    static let bottomSprocketOffsetFromBottom: CGFloat = 31
    static let holeWidth: CGFloat = 10
    static let holeHeight: CGFloat = 14
    static let holeCornerRadius: CGFloat = 3
    static let horizontalInset: CGFloat = 12
    static let restingShadowRadius: CGFloat = 10
    static let restingShadowOpacity: Double = 0.35
    static let restingShadowY: CGFloat = 4

    let frameTotalW: CGFloat
    let frameTotalH: CGFloat
    let photoW: CGFloat
    let photoH: CGFloat
    let holeCount: Int

    static func resolvePhotoAspect(image: NSImage?, item: FilmFrame?) -> CGFloat {
        if let img = image, img.size.width > 0, img.size.height > 0 {
            return img.size.width / img.size.height
        }
        if let meta = item?.metadata, meta.width > 0, meta.height > 0 {
            return CGFloat(meta.width) / CGFloat(meta.height)
        }
        return 1.5
    }

    static func compute(containerSize: CGSize, aspect: CGFloat) -> SlideCarrierMetrics {
        let clampedAspect = max(0.3, min(3.5, aspect))
        let maxPhotoW = max(160, containerSize.width - padH * 2 - sideBorder * 2)
        let maxPhotoH = max(140, containerSize.height - padV * 2 - topRebateH - bottomRebateH)
        let fitScale = min(maxPhotoW / clampedAspect, maxPhotoH)
        let photoW = fitScale * clampedAspect
        let photoH = fitScale
        let frameTotalW = photoW + sideBorder * 2
        let frameTotalH = photoH + topRebateH + bottomRebateH
        let holeCount = max(6, min(11, Int((frameTotalW / 76.0).rounded())))
        return SlideCarrierMetrics(
            frameTotalW: frameTotalW,
            frameTotalH: frameTotalH,
            photoW: photoW,
            photoH: photoH,
            holeCount: holeCount
        )
    }

    static func fromCarrierSize(_ size: CGSize) -> SlideCarrierMetrics {
        let frameTotalW = max(sideBorder * 2 + 1, size.width)
        let frameTotalH = max(topRebateH + bottomRebateH + 1, size.height)
        let photoW = max(1, frameTotalW - sideBorder * 2)
        let photoH = max(1, frameTotalH - topRebateH - bottomRebateH)
        let holeCount = max(6, min(11, Int((frameTotalW / 76.0).rounded())))
        return SlideCarrierMetrics(
            frameTotalW: frameTotalW,
            frameTotalH: frameTotalH,
            photoW: photoW,
            photoH: photoH,
            holeCount: holeCount
        )
    }
}

/// Shared matte-black 35mm perforated film carrier used identically by `SingleSlideLightTableView`'s active
/// resting slide, outgoing lift/fade ghost, and `TweezersFlightOverlay` so geometry, sprockets, rebate
/// typography, and resting contact shadow match 100% pixel-for-pixel across every transition.
private struct Perforated35mmSlideCarrier<PhotoContent: View>: View {
    let metrics: SlideCarrierMetrics
    let edgeStyle: FilmEdgeStyle
    let frameNumber: Int
    let frameCode: String?
    let captureDate: String?
    let lightSpillIntensity: Double
    let shadowRadius: CGFloat
    let shadowOpacity: Double
    let shadowY: CGFloat
    var rebateOpacity: Double = 1.0
    @ViewBuilder let photoContent: () -> PhotoContent

    private var frameNumText: String {
        String(format: "%02d", frameNumber)
    }

    var body: some View {
        ZStack {
            PunchedHorizontalFilmBase(
                width: metrics.frameTotalW,
                height: metrics.frameTotalH,
                topSprocketY: SlideCarrierMetrics.topSprocketY,
                bottomSprocketY: metrics.frameTotalH - SlideCarrierMetrics.bottomSprocketOffsetFromBottom,
                holeCount: metrics.holeCount,
                holeWidth: SlideCarrierMetrics.holeWidth,
                holeHeight: SlideCarrierMetrics.holeHeight,
                cornerRadius: SlideCarrierMetrics.holeCornerRadius,
                horizontalInset: SlideCarrierMetrics.horizontalInset,
                lightSpillIntensity: lightSpillIntensity,
                shadowRadius: shadowRadius,
                shadowOpacity: shadowOpacity,
                shadowY: shadowY
            )

            VStack(spacing: 0) {
                // Top film rebate lettering
                HStack {
                    Text(edgeStyle.primary)
                        .blixRebate(size: 8.5, tracking: 0.85, color: edgeStyle.ink)
                        .lineLimit(1)
                    Spacer()
                    Text(edgeStyle.secondary)
                        .blixRebate(size: 8.5, tracking: 0.75, color: edgeStyle.ink)
                        .lineLimit(1)
                }
                .padding(.horizontal, SlideCarrierMetrics.horizontalInset)
                .padding(.top, 2.5)
                .frame(height: 14)
                .opacity(rebateOpacity)

                Color.clear
                    .frame(height: SlideCarrierMetrics.topRebateH - 14)

                // Single photo aperture window
                photoContent()
                    .frame(width: metrics.photoW, height: metrics.photoH)
                    .padding(.horizontal, SlideCarrierMetrics.sideBorder)

                Color.clear
                    .frame(height: SlideCarrierMetrics.bottomRebateH - 14)

                // Bottom film rebate frame markers + quartz date back
                HStack(spacing: 12) {
                    rebateMarker(frameNumText)
                    if let frameCode {
                        rebateMarker(frameCode)
                    }
                    Spacer(minLength: 4)
                    if let date = captureDate {
                        QuartzDateStampView(dateString: date)
                    }
                }
                .padding(.horizontal, SlideCarrierMetrics.horizontalInset)
                .padding(.bottom, 2.5)
                .frame(height: 14)
                .opacity(rebateOpacity)
            }
            .frame(width: metrics.frameTotalW, height: metrics.frameTotalH)
        }
        .frame(width: metrics.frameTotalW, height: metrics.frameTotalH)
    }

    private func rebateMarker(_ label: String) -> some View {
        HStack(alignment: .center, spacing: 3.5) {
            RebateTriangle()
                .fill(edgeStyle.ink)
                .frame(width: 4.5, height: 5)
            Text(label)
                .blixRebate(size: 8.5, tracking: 0.45, color: edgeStyle.ink)
            RoundedRectangle(cornerRadius: 1)
                .fill(edgeStyle.ink)
                .frame(width: 5, height: 5)
        }
    }
}

// MARK: - Single-Photo 35mm Light Table Stage — Constant Light, Carrier Crossfade & 1pt Seat (§3.2 ③)

private struct SingleSlideLightTableView: View {
    let item: FilmFrame
    let fastImage: NSImage?
    let hqImage: NSImage?
    let outgoingSlide: OutgoingSlideDescriptor?
    let frameSwitchEvent: FrameSwitchEvent?
    let rapidBrowseSettledToken: UUID?
    let isHiddenForTweezersFlight: Bool
    let hasValidTweezersDest: Bool
    let filmStock: CuratedFilmStock?
    let captureDate: String?
    let captureISO: Int?
    let isLoupeActive: Bool
    let magnification: LoupeMagnification
    let lightSpillIntensity: Double
    let stageCoordinateSpaceName: String
    let gridLightboxNamespace: Namespace.ID

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var transitionGen: Int = 0
    @State private var transitionTask: Task<Void, Never>?
    @State private var isTransitionSettled: Bool = true
    @State private var lastHandledSwitchID: UUID?
    @State private var lastHandledRapidToken: UUID?

    // Outgoing complete 35mm carrier ghost:
    // - `ghostAboveCarrier == true` (step / cull): fades & drifts ON TOP of incoming carrier under constant light
    // - `ghostAboveCarrier == false` (tweezers): stays 100% solid UNDERNEATH during flight, then fades edges on landing
    @State private var outgoingGhost: OutgoingSlideDescriptor?
    @State private var outgoingOpacity: Double = 0.0
    @State private var outgoingOffset: CGSize = .zero
    @State private var ghostAboveCarrier: Bool = true

    // 1pt tactile seat into the film holder after crossfade / rapid settle
    @State private var carrierSeatOffset: CGFloat = 0

    // Film Slide Projector 4-phase full-carrier transition state (←/→ single step & rapid-browse focus lock)
    @State private var outgoingSlideFactor: CGFloat = 0.0
    @State private var outgoingBlurRadius: CGFloat = 0.0
    @State private var incomingSlideFactor: CGFloat = 0.0
    @State private var incomingCarrierOpacity: Double = 1.0
    @State private var incomingBlurRadius: CGFloat = 0.0
    @State private var incomingFocusScale: CGFloat = 1.0
    @State private var incomingWarmBloom: Double = 0.0

    // Fast Culling frame-edge flash (pickEmerald / safelightCrimson)
    @State private var cullFlashColor: Color?
    @State private var cullFlashOpacity: Double = 0.0

    private var edgeStyle: FilmEdgeStyle {
        FilmEdgeStyle.resolve(stock: filmStock, item: item, captureISO: captureISO)
    }

    /// Base aperture image ALWAYS prefers lightweight `fastImage` (~2560px, <1ms upload) so browsing NEVER
    /// uploads a 182 MB 45MP bitmap on the main thread; 45MP `hqImage` feeds ONLY the Optical Loupe crop!
    private var baseDisplayImage: NSImage? {
        fastImage ?? hqImage
    }

    /// High-resolution 1:1 sensor source strictly for `InertialLoupeOverlay`'s zero-copy `CGImage.cropping(to:)`.
    private var loupeSourceImage: NSImage? {
        if isTransitionSettled && !isHiddenForTweezersFlight, let hqImage {
            return hqImage
        }
        return fastImage ?? hqImage
    }

    var body: some View {
        GeometryReader { geo in
            let refImage = fastImage ?? hqImage
            let imgAspect = SlideCarrierMetrics.resolvePhotoAspect(image: refImage, item: item)
            let metrics = SlideCarrierMetrics.compute(containerSize: geo.size, aspect: imgAspect)

            ZStack {
                if !ghostAboveCarrier {
                    ghostLayer(geo: geo)
                }

                // Active single-photo 35mm slide frame: always renders current `item` under constant light
                Perforated35mmSlideCarrier(
                    metrics: metrics,
                    edgeStyle: edgeStyle,
                    frameNumber: item.frameNumber,
                    frameCode: item.frameCode,
                    captureDate: captureDate,
                    lightSpillIntensity: lightSpillIntensity,
                    shadowRadius: SlideCarrierMetrics.restingShadowRadius,
                    shadowOpacity: SlideCarrierMetrics.restingShadowOpacity,
                    shadowY: SlideCarrierMetrics.restingShadowY
                ) {
                    centerPhotoWindow(width: metrics.photoW, height: metrics.photoH)
                }
                .background(
                    GeometryReader { carrierGeo in
                        Color.clear.preference(
                            key: LightTablePhotoFramePreferenceKey.self,
                            value: MeasuredPhotoFrame(
                                url: item.url,
                                rect: carrierGeo.frame(in: .named(stageCoordinateSpaceName))
                            )
                        )
                    }
                )
                .offset(
                    x: incomingSlideFactor * (max(metrics.frameTotalW * 0.96, geo.size.width * 0.56) + 56),
                    y: carrierSeatOffset
                )
                .opacity(isHiddenForTweezersFlight ? 0.0 : incomingCarrierOpacity)

                if ghostAboveCarrier {
                    ghostLayer(geo: geo)
                }

                // Emerald / crimson edge flash on Fast Culling P / X
                if let flashColor = cullFlashColor, cullFlashOpacity > 0.001 {
                    RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                        .stroke(flashColor.opacity(cullFlashOpacity), lineWidth: 2.5)
                        .frame(width: metrics.frameTotalW, height: metrics.frameTotalH)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear {
            lastHandledSwitchID = frameSwitchEvent?.id
            lastHandledRapidToken = rapidBrowseSettledToken
        }
        .onChange(of: frameSwitchEvent?.id) { _, newID in
            guard let event = frameSwitchEvent,
                  newID == event.id,
                  newID != lastHandledSwitchID else { return }
            lastHandledSwitchID = newID
            runSwitchAnimation(for: event)
        }
        .onChange(of: rapidBrowseSettledToken) { _, newToken in
            guard let newToken, newToken != lastHandledRapidToken else { return }
            lastHandledRapidToken = newToken
            runRapidSettleCueDrop()
        }
        .onChange(of: isHiddenForTweezersFlight) { _, hidden in
            // Guard `!ghostAboveCarrier` so an interrupting `.step`/`.rapid` mid-flight is never clobbered
            guard !hidden, !ghostAboveCarrier else { return }
            transitionGen &+= 1
            let gen = transitionGen
            transitionTask?.cancel()
            isTransitionSettled = true
            withAnimation(.easeOut(duration: 0.10)) {
                outgoingOpacity = 0.0
            }
            transitionTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 110_000_000)
                guard !Task.isCancelled, transitionGen == gen else { return }
                var clearTx = Transaction()
                clearTx.disablesAnimations = true
                withTransaction(clearTx) {
                    outgoingGhost = nil
                    outgoingOffset = .zero
                    ghostAboveCarrier = true
                }
                transitionTask = nil
            }
        }
        .onDisappear {
            transitionTask?.cancel()
            transitionTask = nil
        }
    }

    @ViewBuilder
    private func ghostLayer(geo: GeometryProxy) -> some View {
        if let ghost = outgoingGhost, outgoingOpacity > 0.001 {
            let ghostAspect = SlideCarrierMetrics.resolvePhotoAspect(image: ghost.image, item: ghost.item)
            let ghostMetrics = SlideCarrierMetrics.compute(containerSize: geo.size, aspect: ghostAspect)
            let ghostEdgeStyle = FilmEdgeStyle.resolve(
                stock: ghost.filmStock,
                item: ghost.item,
                captureISO: ghost.captureISO
            )
            let exitDistance = max(ghostMetrics.frameTotalW * 0.96, geo.size.width * 0.56) + 56

            Perforated35mmSlideCarrier(
                metrics: ghostMetrics,
                edgeStyle: ghostEdgeStyle,
                frameNumber: ghost.item?.frameNumber ?? item.frameNumber,
                frameCode: ghost.item?.frameCode,
                captureDate: ghost.captureDate,
                lightSpillIntensity: lightSpillIntensity,
                shadowRadius: SlideCarrierMetrics.restingShadowRadius,
                shadowOpacity: SlideCarrierMetrics.restingShadowOpacity,
                shadowY: SlideCarrierMetrics.restingShadowY
            ) {
                ZStack {
                    Color.black
                    Image(nsImage: ghost.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .opacity(ghost.item?.flag == .rejected ? 0.45 : 1.0)
                        .blur(radius: outgoingBlurRadius)
                }
                .clipped()
            }
            .offset(
                x: outgoingOffset.width + outgoingSlideFactor * exitDistance,
                y: outgoingOffset.height
            )
            .opacity(outgoingOpacity)
            .allowsHitTesting(false)
        }
    }

    // MARK: - Interruptible Slide Projector / Crossfade State Machine

    private func snapAllToNeutral(settled: Bool) {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            outgoingGhost = nil
            outgoingOpacity = 0.0
            outgoingOffset = .zero
            ghostAboveCarrier = true
            outgoingSlideFactor = 0.0
            outgoingBlurRadius = 0.0
            incomingSlideFactor = 0.0
            incomingCarrierOpacity = 1.0
            incomingBlurRadius = 0.0
            incomingFocusScale = 1.0
            incomingWarmBloom = 0.0
            carrierSeatOffset = 0
            cullFlashColor = nil
            cullFlashOpacity = 0.0
            isTransitionSettled = settled
        }
    }

    private func runSwitchAnimation(for event: FrameSwitchEvent) {
        transitionGen &+= 1
        let gen = transitionGen
        transitionTask?.cancel()
        transitionTask = nil

        switch event.kind {
        case .instant, .rapid:
            snapAllToNeutral(settled: event.kind == .instant)

        case .step(let dir):
            if reduceMotion {
                runCarrierCrossfade(gen: gen, drift: .zero, flashColor: nil)
            } else {
                runProjectorStep(gen: gen, direction: dir)
            }

        case .cullPick:
            runCarrierCrossfade(
                gen: gen,
                drift: reduceMotion ? .zero : CGSize(width: 0, height: -BlixMotion.cullExitPt),
                flashColor: BlixTheme.pickEmerald
            )

        case .cullReject:
            runCarrierCrossfade(
                gen: gen,
                drift: reduceMotion ? .zero : CGSize(width: 0, height: BlixMotion.cullExitPt),
                flashColor: BlixTheme.safelightCrimson
            )

        case .tweezers(let sourceFrame):
            if reduceMotion || sourceFrame.isEmpty || !hasValidTweezersDest {
                runCarrierCrossfade(gen: gen, drift: .zero, flashColor: nil)
            } else {
                runTweezersReceiveSequence(gen: gen)
            }
        }
    }

    /// 4-phase Film Slide Projector full-carrier transition on the 5000K lightbox:
    /// Phase 1 (0–145ms): entire outgoing 35mm slide carrier (frame, rebates, sprockets & photo) glides out LEFT (->) / RIGHT (<-).
    /// Phase 2 (145–205ms): crisp 60ms mechanical swap beat over the glowing 5000K glass.
    /// Phase 3 (205–360ms): entire incoming 35mm slide carrier (with its own rebate & aspect ratio) glides in from RIGHT (->) / LEFT (<-) softly out of focus.
    /// Phase 4 (360–590ms): brief soft-focus recognition beat + smooth monotonic autofocus pull & focus-breathing lock inside one stable view tree (zero flash).
    private func runProjectorStep(gen: Int, direction: Int) {
        let hasOutgoing = (outgoingSlide != nil)
        let peakBlur = BlixMotion.projectorPeakDefocusPt * 0.88

        var snapTx = Transaction()
        snapTx.disablesAnimations = true
        withTransaction(snapTx) {
            ghostAboveCarrier = true
            outgoingGhost = outgoingSlide
            outgoingOpacity = hasOutgoing ? 1.0 : 0.0
            outgoingOffset = .zero
            outgoingSlideFactor = 0.0
            outgoingBlurRadius = 0.0
            incomingSlideFactor = CGFloat(direction)
            incomingCarrierOpacity = 0.0
            incomingBlurRadius = peakBlur * 1.06
            incomingFocusScale = 1.0 + BlixMotion.projectorFocusBreathScale
            incomingWarmBloom = 0.85
            carrierSeatOffset = 0
            cullFlashColor = nil
            cullFlashOpacity = 0.0
            isTransitionSettled = false
        }

        if hasOutgoing {
            let closeDur = BlixMotion.projectorCloseDuration
            withAnimation(.timingCurve(0.45, 0.0, 0.86, 0.44, duration: closeDur)) {
                outgoingSlideFactor = -CGFloat(direction)
                outgoingBlurRadius = 4.8
            }
            withAnimation(.easeIn(duration: closeDur * 0.45).delay(closeDur * 0.55)) {
                outgoingOpacity = 0.0
            }
        }

        transitionTask = Task { @MainActor in
            if hasOutgoing {
                let closeNs = UInt64(BlixMotion.projectorCloseDuration * 1_000_000_000)
                try? await Task.sleep(nanoseconds: closeNs)
                guard !Task.isCancelled, transitionGen == gen else { return }

                var clearOutTx = Transaction()
                clearOutTx.disablesAnimations = true
                withTransaction(clearOutTx) {
                    outgoingGhost = nil
                    outgoingOpacity = 0.0
                    outgoingSlideFactor = 0.0
                    outgoingBlurRadius = 0.0
                }
            }

            let darkNs = UInt64(BlixMotion.projectorDarkHoldDuration * 1_000_000_000)
            try? await Task.sleep(nanoseconds: darkNs)
            guard !Task.isCancelled, transitionGen == gen else { return }

            // Phase 3: entire incoming 35mm carrier glides in from RIGHT (->) / LEFT (<-) to center stop defocused
            let openDur = BlixMotion.projectorOpenDuration
            withAnimation(.timingCurve(0.14, 0.86, 0.24, 1.0, duration: openDur)) {
                incomingSlideFactor = 0.0
                incomingBlurRadius = peakBlur
            }
            withAnimation(.easeOut(duration: 0.055)) {
                incomingCarrierOpacity = 1.0
            }

            let openNs = UInt64(openDur * 1_000_000_000)
            try? await Task.sleep(nanoseconds: openNs)
            guard !Task.isCancelled, transitionGen == gen else { return }

            // Phase 4a: brief soft-focus recognition beat
            let beatNs = UInt64(BlixMotion.projectorFocusBeatDuration * 1_000_000_000)
            try? await Task.sleep(nanoseconds: beatNs)
            guard !Task.isCancelled, transitionGen == gen else { return }

            // Phase 4b: smooth projection lens autofocus pull & 1.2% focus-breathing lock (same view tree, zero dark flash)
            withAnimation(.easeInOut(duration: BlixMotion.projectorFocusPullDuration)) {
                incomingBlurRadius = 0.0
                incomingFocusScale = 1.0
                incomingWarmBloom = 0.0
            }

            let pullNs = UInt64(BlixMotion.projectorFocusPullDuration * 1_000_000_000)
            try? await Task.sleep(nanoseconds: pullNs)
            guard !Task.isCancelled, transitionGen == gen else { return }

            isTransitionSettled = true
            if transitionGen == gen {
                transitionTask = nil
            }
        }
    }

    private func runCarrierCrossfade(gen: Int, drift: CGSize, flashColor: Color?) {
        let duration = reduceMotion ? BlixMotion.reducedCrossfadeDuration : BlixMotion.slideCrossfadeDuration

        var snapTx = Transaction()
        snapTx.disablesAnimations = true
        withTransaction(snapTx) {
            ghostAboveCarrier = true
            outgoingGhost = outgoingSlide
            outgoingOpacity = outgoingSlide != nil ? 1.0 : 0.0
            outgoingOffset = .zero
            outgoingSlideFactor = 0.0
            outgoingBlurRadius = 0.0
            incomingSlideFactor = 0.0
            incomingCarrierOpacity = 1.0
            incomingBlurRadius = 0.0
            incomingFocusScale = 1.0
            incomingWarmBloom = 0.0
            carrierSeatOffset = 0
            cullFlashColor = flashColor
            cullFlashOpacity = flashColor != nil ? 0.92 : 0.0
            isTransitionSettled = false
        }

        withAnimation(.easeOut(duration: duration)) {
            outgoingOpacity = 0.0
            outgoingOffset = drift
        }
        if flashColor != nil {
            withAnimation(.easeOut(duration: 0.10).delay(0.04)) {
                cullFlashOpacity = 0.0
            }
        }

        transitionTask = Task { @MainActor in
            let sleepNs = UInt64(duration * 1_000_000_000)
            try? await Task.sleep(nanoseconds: sleepNs)
            guard !Task.isCancelled, transitionGen == gen else { return }

            var clearTx = Transaction()
            clearTx.disablesAnimations = true
            withTransaction(clearTx) {
                outgoingGhost = nil
                outgoingOffset = .zero
                cullFlashColor = nil
                cullFlashOpacity = 0.0
                isTransitionSettled = true
            }

            if !reduceMotion {
                await runSeat(gen: gen)
            }
            if transitionGen == gen {
                transitionTask = nil
            }
        }
    }

    @MainActor
    private func runSeat(gen: Int) async {
        guard !Task.isCancelled, transitionGen == gen else { return }
        withAnimation(BlixMotion.slideSeatDown) {
            carrierSeatOffset = BlixMotion.slideSeatDepthPt
        }
        try? await Task.sleep(nanoseconds: 40_000_000)
        guard !Task.isCancelled, transitionGen == gen else { return }
        withAnimation(BlixMotion.cueDrop) {
            carrierSeatOffset = 0
        }
    }

    /// Tier 3 Tweezers reception: keeps outgoing 35mm carrier 100% solid underneath during flight;
    /// incoming reveal and 100ms edge cleanup happen atomically in `.onChange(of: isHiddenForTweezersFlight)`.
    private func runTweezersReceiveSequence(gen: Int) {
        var snapTx = Transaction()
        snapTx.disablesAnimations = true
        withTransaction(snapTx) {
            isTransitionSettled = false
            ghostAboveCarrier = false
            outgoingGhost = outgoingSlide
            outgoingOpacity = outgoingSlide != nil ? 1.0 : 0.0
            outgoingOffset = .zero
            outgoingSlideFactor = 0.0
            outgoingBlurRadius = 0.0
            incomingSlideFactor = 0.0
            incomingCarrierOpacity = 1.0
            incomingBlurRadius = 0.0
            incomingFocusScale = 1.0
            incomingWarmBloom = 0.0
            carrierSeatOffset = 0
            cullFlashColor = nil
            cullFlashOpacity = 0.0
        }
    }

    /// Tier 2 Rapid Browse closing landing: crisp autofocus lock + 1pt tactile seat (zero blackout).
    private func runRapidSettleCueDrop() {
        transitionGen &+= 1
        let gen = transitionGen
        transitionTask?.cancel()
        transitionTask = nil

        if reduceMotion {
            snapAllToNeutral(settled: true)
            return
        }

        var snapTx = Transaction()
        snapTx.disablesAnimations = true
        withTransaction(snapTx) {
            outgoingGhost = nil
            outgoingOpacity = 0.0
            outgoingOffset = .zero
            ghostAboveCarrier = true
            outgoingSlideFactor = 0.0
            outgoingBlurRadius = 0.0
            incomingSlideFactor = 0.0
            incomingCarrierOpacity = 1.0
            incomingBlurRadius = BlixMotion.projectorRapidSettleDefocusPt * 0.85
            incomingFocusScale = 1.006
            incomingWarmBloom = 0.30
            carrierSeatOffset = 0
            cullFlashColor = nil
            cullFlashOpacity = 0.0
            isTransitionSettled = false
        }

        withAnimation(.easeOut(duration: BlixMotion.projectorRapidSettleDuration)) {
            incomingBlurRadius = 0.0
            incomingFocusScale = 1.0
            incomingWarmBloom = 0.0
        }

        transitionTask = Task { @MainActor in
            await runSeat(gen: gen)
            let remain = max(0.0, BlixMotion.projectorRapidSettleDuration - 0.04)
            if remain > 0.005 {
                try? await Task.sleep(nanoseconds: UInt64(remain * 1_000_000_000))
            }
            guard !Task.isCancelled, transitionGen == gen else { return }
            isTransitionSettled = true
            if transitionGen == gen {
                transitionTask = nil
            }
        }
    }

    private func centerPhotoWindow(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Color.black
            if let displayImg = baseDisplayImage {
                LightTableLoupeView(
                    displayImage: displayImg,
                    loupeSourceImage: loupeSourceImage,
                    isTransitionSettled: isTransitionSettled,
                    isRejected: item.flag == .rejected,
                    isLoupeActive: isLoupeActive,
                    magnification: magnification,
                    castsLightboxShadow: true,
                    defocusBlurRadius: incomingBlurRadius,
                    focusBreathScale: incomingFocusScale,
                    warmLampBloom: incomingWarmBloom
                )
            } else {
                ProgressView()
            }
        }
        .frame(width: width, height: height)
        .modifier(
            OptionalMatchedGeometry(
                id: "blix-grid-lightbox-\(item.url.path)",
                namespace: gridLightboxNamespace,
                isSource: true,
                enabled: !reduceMotion
            )
        )
    }
}

/// Crisp vector right-pointing 35mm film rebate index triangle (replaces misaligned Unicode `▸`).
private struct RebateTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Tier 3 Filmstrip Tweezers 3-Phase Placement Overlay (§3.2 ③, 400ms)

/// Crisp 400ms 3-phase physical placement from the clicked filmstrip thumbnail onto the lightbox glass
/// under constant illumination (scale strictly `<= 1.0`, tilt `<= 1.0°`, rebate visible from frame 0,
/// zero blur, zero tweezers tips):
/// - Phase 1 (`0.00–0.15`, 60ms): Lift `-6pt`, tilt `0 → 1.0°`, shadow separation.
/// - Phase 2 (`0.15–0.70`, 220ms): Quad Bezier carry `lift → ctrl → end`, scale `startScale → 1.0`, tilt `1.0° → 0°`.
/// - Phase 3 (`0.70–1.00`, 120ms): Straight glass placement at `end`, `scale = 1.0`, `tilt = 0°`, shadow `24/14/0.52 → 10/4/0.35`.
private struct TweezersFlightOverlay: View, Animatable {
    var progress: CGFloat
    let image: NSImage
    let sourceFrame: CGRect
    let destFrame: CGRect
    let isLightTableLit: Bool
    let isRejected: Bool
    let item: FilmFrame?
    let filmStock: CuratedFilmStock?
    let captureDate: String?
    let captureISO: Int?
    let lightSpillIntensity: Double

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private static func easeOut(_ u: CGFloat) -> CGFloat {
        let x = max(0, min(1, u))
        let inv = 1 - x
        return 1 - inv * inv
    }

    private static func easeInOut(_ u: CGFloat) -> CGFloat {
        let x = max(0, min(1, u))
        return 0.5 - 0.5 * cos(x * .pi)
    }

    private struct Kinematics {
        let cx: CGFloat
        let cy: CGFloat
        let carrierScale: CGFloat
        let tiltDeg: Double
        let shadowRadius: CGFloat
        let shadowY: CGFloat
        let shadowOpacity: Double
    }

    private func computeKinematics(t: CGFloat, destMetrics: SlideCarrierMetrics) -> Kinematics {
        let refWidth = isLightTableLit ? destMetrics.photoW : destFrame.width
        let startScale = max(0.06, min(0.6, sourceFrame.width / max(1, refWidth)))
        let maxTilt = BlixMotion.tweezersMaxTiltDeg

        let src = CGPoint(x: sourceFrame.midX, y: sourceFrame.midY)
        let lift = CGPoint(x: src.x, y: src.y - 6)
        let end = CGPoint(x: destFrame.midX, y: destFrame.midY)
        let ctrl = CGPoint(x: lift.x * 0.4 + end.x * 0.6, y: min(lift.y, end.y) - 24)

        let cx: CGFloat
        let cy: CGFloat
        let carrierScale: CGFloat
        let tiltDeg: Double
        let shadowRadius: CGFloat
        let shadowY: CGFloat
        let shadowOpacity: Double

        if t < 0.15 {
            // Phase 1 (0–60ms): Lift off filmstrip
            let e = Self.easeOut(t / 0.15)
            cx = src.x
            cy = src.y - 6 * e
            carrierScale = startScale
            tiltDeg = maxTilt * Double(e)
            shadowRadius = 4 + 8 * e
            shadowY = 2 + 6 * e
            shadowOpacity = 0.30 + 0.12 * Double(e)
        } else if t < 0.70 {
            // Phase 2 (60–280ms): Quad Bezier carry arc lift -> ctrl -> end, scale strictly <= 1.0, tilt -> 0
            let e = Self.easeInOut((t - 0.15) / 0.55)
            let inv = 1 - e
            cx = inv * inv * lift.x + 2 * inv * e * ctrl.x + e * e * end.x
            cy = inv * inv * lift.y + 2 * inv * e * ctrl.y + e * e * end.y
            carrierScale = startScale + (1.0 - startScale) * e
            tiltDeg = maxTilt * Double(1 - e)
            shadowRadius = 12 + 12 * e
            shadowY = 8 + 6 * e
            shadowOpacity = 0.42 + 0.10 * Double(e)
        } else {
            // Phase 3 (280–400ms): Straight glass placement at exact resting geometry & shadow
            let e = Self.easeOut((t - 0.70) / 0.30)
            cx = end.x
            cy = end.y
            carrierScale = 1.0
            tiltDeg = 0
            shadowRadius = 24 - 14 * e
            shadowY = 14 - 10 * e
            shadowOpacity = 0.52 - 0.17 * Double(e)
        }

        return Kinematics(
            cx: cx,
            cy: cy,
            carrierScale: carrierScale,
            tiltDeg: tiltDeg,
            shadowRadius: shadowRadius,
            shadowY: shadowY,
            shadowOpacity: shadowOpacity
        )
    }

    var body: some View {
        let t = max(0, min(1, progress))
        let destMetrics = SlideCarrierMetrics.fromCarrierSize(destFrame.size)
        let k = computeKinematics(t: t, destMetrics: destMetrics)
        let edgeStyle = FilmEdgeStyle.resolve(stock: filmStock, item: item, captureISO: captureISO)
        let spillFrac = t >= 0.70 ? Double(Self.easeOut((t - 0.70) / 0.30)) : 0.0
        let shadowScaleComp = max(0.45, k.carrierScale)

        Group {
            if isLightTableLit {
                Perforated35mmSlideCarrier(
                    metrics: destMetrics,
                    edgeStyle: edgeStyle,
                    frameNumber: item?.frameNumber ?? 1,
                    frameCode: item?.frameCode,
                    captureDate: captureDate,
                    lightSpillIntensity: lightSpillIntensity * spillFrac,
                    shadowRadius: k.shadowRadius / shadowScaleComp,
                    shadowOpacity: k.shadowOpacity,
                    shadowY: k.shadowY / shadowScaleComp,
                    rebateOpacity: 1.0
                ) {
                    ZStack {
                        Color.black
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .opacity(isRejected ? 0.45 : 1.0)
                    }
                }
            } else {
                ZStack {
                    BlixTheme.obsidianBg
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .opacity(isRejected ? 0.45 : 1.0)
                }
                .frame(width: max(1, destFrame.width), height: max(1, destFrame.height))
                .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                .overlay(
                    RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                        .stroke(
                            Color.white.opacity(0.08 * (1.0 - spillFrac)),
                            lineWidth: 0.75
                        )
                )
                .shadow(
                    color: .black.opacity(k.shadowOpacity),
                    radius: k.shadowRadius / shadowScaleComp,
                    y: k.shadowY / shadowScaleComp
                )
            }
        }
        .scaleEffect(k.carrierScale)
        .rotationEffect(.degrees(k.tiltDeg))
        .position(x: k.cx, y: k.cy)
        .allowsHitTesting(false)
    }
}

// MARK: - Machined Optical Loupe with Inertial Follow & Rotating Bezel (§3.4)

private struct LightTableLoupeView: View {
    let displayImage: NSImage
    var loupeSourceImage: NSImage? = nil
    var isTransitionSettled: Bool = true
    let isRejected: Bool
    let isLoupeActive: Bool
    let magnification: LoupeMagnification
    let castsLightboxShadow: Bool
    var loupeDiameter: CGFloat = 236
    var syncedNormalizedPoint: Binding<CGPoint?>? = nil
    var defocusBlurRadius: CGFloat = 0
    var focusBreathScale: CGFloat = 1.0
    var warmLampBloom: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoverPoint: CGPoint?
    @State private var hasPreviousPoint = false

    var body: some View {
        GeometryReader { geo in
            let containerSize = geo.size
            let fittedSize = fittedImageSize(for: displayImage.size, in: containerSize)
            let imageOrigin = CGPoint(
                x: (containerSize.width - fittedSize.width) * 0.5,
                y: (containerSize.height - fittedSize.height) * 0.5
            )
            let imageRect = CGRect(origin: imageOrigin, size: fittedSize)
            let activePoint: CGPoint? = {
                if let synced = syncedNormalizedPoint?.wrappedValue {
                    return CGPoint(
                        x: imageOrigin.x + synced.x * fittedSize.width,
                        y: imageOrigin.y + synced.y * fittedSize.height
                    )
                }
                return hoverPoint
            }()

            ZStack {
                // Base aperture ALWAYS renders the fast screen-res preview inside one stable view tree
                // so optical focus-pull & breathing animate continuously without view teardown/dark flash,
                // while sibling `InertialLoupeOverlay` stays 100% unclipped at photo borders.
                Image(nsImage: displayImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: fittedSize.width, height: fittedSize.height)
                    .scaleEffect(focusBreathScale)
                    .blur(radius: defocusBlurRadius)
                    .overlay {
                        Color(red: 1.0, green: 0.94, blue: 0.84)
                            .opacity(0.10 * warmLampBloom)
                            .blendMode(.plusLighter)
                            .allowsHitTesting(false)
                    }
                    .frame(width: fittedSize.width, height: fittedSize.height)
                    .clipped()
                    .opacity(isRejected ? 0.45 : 1.0)

                // Optical Loupe crops 1:1 sensor pixels strictly from `loupeSourceImage` (45MP HQ when available)
                if isLoupeActive,
                   isTransitionSettled,
                   let pt = activePoint,
                   imageRect.insetBy(dx: -1, dy: -1).contains(pt) {
                    InertialLoupeOverlay(
                        point: pt,
                        image: loupeSourceImage ?? displayImage,
                        imageOrigin: imageOrigin,
                        fittedSize: fittedSize,
                        isRejected: isRejected,
                        magnification: magnification,
                        castsLightboxShadow: castsLightboxShadow,
                        loupeDiameter: loupeDiameter,
                        reduceMotion: reduceMotion
                    )
                    .animation(
                        (!reduceMotion && hasPreviousPoint)
                            ? .interactiveSpring(response: 0.055, dampingFraction: 0.95)
                            : nil,
                        value: pt
                    )
                    .onAppear {
                        hasPreviousPoint = true
                    }
                    .onDisappear {
                        hasPreviousPoint = false
                    }
                }
            }
            .frame(width: containerSize.width, height: containerSize.height)
            .contentShape(Rectangle())
            .blixCursor(.crosshair, isEnabled: isLoupeActive)
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hoverPoint = location
                    if let binding = syncedNormalizedPoint {
                        if imageRect.contains(location) && fittedSize.width > 1 && fittedSize.height > 1 {
                            binding.wrappedValue = CGPoint(
                                x: (location.x - imageOrigin.x) / fittedSize.width,
                                y: (location.y - imageOrigin.y) / fittedSize.height
                            )
                        } else {
                            binding.wrappedValue = nil
                        }
                    }
                case .ended:
                    hoverPoint = nil
                    hasPreviousPoint = false
                    syncedNormalizedPoint?.wrappedValue = nil
                }
            }
        }
    }

    private func fittedImageSize(for imgSize: CGSize, in container: CGSize) -> CGSize {
        guard imgSize.width > 0, imgSize.height > 0, container.width > 0, container.height > 0 else {
            return container
        }
        let scale = min(container.width / imgSize.width, container.height / imgSize.height)
        return CGSize(width: imgSize.width * scale, height: imgSize.height * scale)
    }
}

/// Animatable optical loupe lens + machined anodized metal barrel keeping pointer inertial follow lag
/// (1–2 frames) 100% locked between the barrel position and the zero-copy `CGImage.cropping(to:)` glass interior.
private struct InertialLoupeOverlay: View, Animatable {
    var point: CGPoint
    let image: NSImage
    let imageOrigin: CGPoint
    let fittedSize: CGSize
    let isRejected: Bool
    let magnification: LoupeMagnification
    let castsLightboxShadow: Bool
    let loupeDiameter: CGFloat
    let reduceMotion: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(point.x, point.y) }
        set { point = CGPoint(x: newValue.first, y: newValue.second) }
    }

    private var bezelRotationDegrees: Double {
        switch magnification {
        case .x2: return -34.0
        case .x4: return 0.0
        case .x8: return 34.0
        }
    }

    private func markingAngleDegrees(for mag: LoupeMagnification) -> Double {
        switch mag {
        case .x2: return -34.0
        case .x4: return 0.0
        case .x8: return 34.0
        }
    }

    var body: some View {
        let mag = magnification.factor
        let relX = max(0, min(fittedSize.width, point.x - imageOrigin.x))
        let relY = max(0, min(fittedSize.height, point.y - imageOrigin.y))
        let barrelWidth: CGFloat = max(13, min(16, loupeDiameter * 0.068))
        let lensSize = max(64, loupeDiameter - barrelWidth * 2)
        let textRadius = (loupeDiameter - barrelWidth) * 0.5

        ZStack {
            // Offset soft barrel shadow cast onto the illuminated film plane when backlight is ON
            if castsLightboxShadow {
                Circle()
                    .fill(Color.black.opacity(0.36))
                    .frame(width: loupeDiameter + 4, height: loupeDiameter + 4)
                    .blur(radius: 14)
                    .offset(x: 9, y: 13)
            }

            // Zoomed optical glass interior via zero-copy CGImage sub-rect crop
            ZStack {
                (castsLightboxShadow ? Color(white: 0.075) : BlixTheme.obsidianBg)

                loupeLensContent(
                    fittedSize: fittedSize,
                    relX: relX,
                    relY: relY,
                    mag: mag,
                    lensSize: lensSize
                )
                .opacity(isRejected ? 0.45 : 1.0)

                // Delicate optical rim chromatic aberration hint along inner glass edge
                Circle()
                    .stroke(Color(red: 1.0, green: 0.35, blue: 0.25).opacity(0.22), lineWidth: 0.85)
                    .frame(width: lensSize - 1, height: lensSize - 1)
                    .offset(x: 0.6, y: -0.4)

                Circle()
                    .stroke(Color(red: 0.28, green: 0.72, blue: 1.0).opacity(0.22), lineWidth: 0.85)
                    .frame(width: lensSize - 1, height: lensSize - 1)
                    .offset(x: -0.6, y: 0.4)

                // Subtle inner barrel wall shadow
                Circle()
                    .stroke(
                        RadialGradient(
                            colors: [.clear, .black.opacity(0.32)],
                            center: .center,
                            startRadius: lensSize * 0.36,
                            endRadius: lensSize * 0.50
                        ),
                        lineWidth: 16
                    )
            }
            .frame(width: lensSize, height: lensSize)
            .clipShape(Circle())

            // Machined anodized matte metal barrel (#1A1A1A)
            Circle()
                .stroke(Color(white: 0.102), lineWidth: barrelWidth)
                .frame(width: loupeDiameter - barrelWidth, height: loupeDiameter - barrelWidth)
                // Crisp outer hairline bevel
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(0.11), lineWidth: 0.75)
                        .frame(width: loupeDiameter, height: loupeDiameter)
                )
                // Crisp 1px inner rim highlight along glass/barrel junction
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(0.22), lineWidth: 1.0)
                        .frame(width: lensSize, height: lensSize)
                )

            // Rotating machined bezel markings (2× / 4× / 8×) + subtle radial knurl ticks
            ZStack {
                Canvas { ctx, size in
                    let cx = size.width * 0.5
                    let cy = size.height * 0.5
                    let outerR = loupeDiameter * 0.5 - 1.2
                    let innerR = outerR - 3.0
                    var p = Path()
                    for deg in stride(from: 0, to: 360, by: 15) {
                        let rad = CGFloat(deg) * .pi / 180.0
                        p.move(to: CGPoint(x: cx + cos(rad) * innerR, y: cy + sin(rad) * innerR))
                        p.addLine(to: CGPoint(x: cx + cos(rad) * outerR, y: cy + sin(rad) * outerR))
                    }
                    ctx.stroke(p, with: .color(Color.white.opacity(0.09)), lineWidth: 0.75)
                }
                .frame(width: loupeDiameter, height: loupeDiameter)

                ForEach(LoupeMagnification.allCases) { magStop in
                    let angleDeg = markingAngleDegrees(for: magStop)
                    let rad = angleDeg * .pi / 180.0
                    let isSelected = (magStop == magnification)
                    Text(magStop.label)
                        .blixEngraving(size: 10, tracking: 0.3)
                        .foregroundStyle(isSelected ? BlixTheme.paperIvory : BlixTheme.warmStone.opacity(0.65))
                        .rotationEffect(.degrees(-angleDeg))
                        .offset(
                            x: CGFloat(sin(rad)) * textRadius,
                            y: CGFloat(cos(rad)) * textRadius
                        )
                }
            }
            .rotationEffect(.degrees(bezelRotationDegrees))
            .animation(
                BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion),
                value: magnification
            )

            // Fixed 6-o'clock engraved index pip marking the active magnification stop
            Rectangle()
                .fill(BlixTheme.paperIvory.opacity(0.92))
                .frame(width: 1.5, height: 4)
                .offset(y: loupeDiameter * 0.5 - 2)
        }
        .shadow(
            color: .black.opacity(castsLightboxShadow ? 0.42 : 0.65),
            radius: castsLightboxShadow ? 6 : 14,
            x: castsLightboxShadow ? 2 : 0,
            y: castsLightboxShadow ? 4 : 5
        )
        .position(point)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func loupeLensContent(
        fittedSize: CGSize,
        relX: CGFloat,
        relY: CGFloat,
        mag: CGFloat,
        lensSize: CGFloat
    ) -> some View {
        let zoomedW = fittedSize.width * mag
        let zoomedH = fittedSize.height * mag
        if fittedSize.width > 1,
           fittedSize.height > 1,
           let cgImg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
           cgImg.width > 0,
           cgImg.height > 0 {
            let pxW = CGFloat(cgImg.width)
            let pxH = CGFloat(cgImg.height)
            let centerPxX = (relX / fittedSize.width) * pxW
            let centerPxY = (relY / fittedSize.height) * pxH
            let spanPxW = (lensSize / zoomedW) * pxW
            let spanPxH = (lensSize / zoomedH) * pxH

            let ix0 = max(0, Int(floor(centerPxX - spanPxW * 0.5)))
            let iy0 = max(0, Int(floor(centerPxY - spanPxH * 0.5)))
            let ix1 = min(cgImg.width, Int(ceil(centerPxX + spanPxW * 0.5)))
            let iy1 = min(cgImg.height, Int(ceil(centerPxY + spanPxH * 0.5)))

            if ix1 > ix0, iy1 > iy0,
               let cropped = cgImg.cropping(to: CGRect(x: ix0, y: iy0, width: ix1 - ix0, height: iy1 - iy0)) {
                let ptPerPxX = zoomedW / pxW
                let ptPerPxY = zoomedH / pxH
                let drawW = CGFloat(ix1 - ix0) * ptPerPxX
                let drawH = CGFloat(iy1 - iy0) * ptPerPxY
                let cropCenterX = (CGFloat(ix0) + CGFloat(ix1)) * 0.5
                let cropCenterY = (CGFloat(iy0) + CGFloat(iy1)) * 0.5
                let offsetX = (cropCenterX - centerPxX) * ptPerPxX
                let offsetY = (cropCenterY - centerPxY) * ptPerPxY

                Image(decorative: cropped, scale: 1.0)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: drawW, height: drawH)
                    .offset(x: offsetX, y: offsetY)
            }
        } else {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: zoomedW, height: zoomedH)
                .offset(
                    x: zoomedW * 0.5 - relX * mag,
                    y: zoomedH * 0.5 - relY * mag
                )
        }
    }
}

// MARK: - Loupe Scroll/Pinch Gesture Overlay

/// Transparent pass-through overlay that captures trackpad pinch (`magnify`) and mouse wheel / vertical
/// trackpad scroll events over the Light Table canvas to step Optical Loupe magnification without
/// blocking SwiftUI hover tracking, clicks, or bottom filmstrip scrolling.
private struct LoupeZoomGestureOverlay: NSViewRepresentable {
    let isActive: Bool
    let onStep: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isActive: isActive, onStep: onStep)
    }

    func makeNSView(context: Context) -> PassThroughNSView {
        let view = PassThroughNSView()
        context.coordinator.hostView = view
        context.coordinator.update(isActive: isActive, onStep: onStep)
        return view
    }

    func updateNSView(_ nsView: PassThroughNSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.update(isActive: isActive, onStep: onStep)
    }

    static func dismantleNSView(_ nsView: PassThroughNSView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class PassThroughNSView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor
    final class Coordinator {
        weak var hostView: NSView?
        var isActive: Bool
        var onStep: (Bool) -> Void
        private var monitor: Any?
        private var magnifyAccum: CGFloat = 0
        private var scrollAccum: CGFloat = 0

        init(isActive: Bool, onStep: @escaping (Bool) -> Void) {
            self.isActive = isActive
            self.onStep = onStep
        }

        func update(isActive: Bool, onStep: @escaping (Bool) -> Void) {
            self.isActive = isActive
            self.onStep = onStep
            if isActive {
                installIfNeeded()
            } else {
                teardown()
            }
        }

        private func installIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .scrollWheel]) { [weak self] event in
                guard let self, self.isActive,
                      let view = self.hostView,
                      let win = view.window,
                      event.window === win else {
                    return event
                }
                let pt = view.convert(event.locationInWindow, from: nil)
                guard view.bounds.contains(pt) else { return event }

                switch event.type {
                case .magnify:
                    if event.phase == .began {
                        self.magnifyAccum = 0
                    }
                    self.magnifyAccum += event.magnification
                    let threshold: CGFloat = 0.14
                    if self.magnifyAccum >= threshold {
                        self.magnifyAccum = 0
                        self.onStep(true)
                    } else if self.magnifyAccum <= -threshold {
                        self.magnifyAccum = 0
                        self.onStep(false)
                    }
                    if event.phase == .ended || event.phase == .cancelled {
                        self.magnifyAccum = 0
                    }
                    return nil

                case .scrollWheel:
                    if !event.hasPreciseScrollingDeltas {
                        let delta = event.scrollingDeltaY
                        if delta > 0.1 {
                            self.onStep(true)
                            return nil
                        } else if delta < -0.1 {
                            self.onStep(false)
                            return nil
                        }
                    } else {
                        guard event.momentumPhase.isEmpty else { return nil }
                        if event.phase == .began || event.phase == .ended || event.phase == .cancelled {
                            self.scrollAccum = 0
                        }
                        if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) {
                            self.scrollAccum += event.scrollingDeltaY
                            let threshold: CGFloat = 18.0
                            if self.scrollAccum >= threshold {
                                self.scrollAccum = 0
                                self.onStep(true)
                            } else if self.scrollAccum <= -threshold {
                                self.scrollAccum = 0
                                self.onStep(false)
                            }
                            return nil
                        }
                    }
                    return event

                default:
                    return event
                }
            }
        }

        func teardown() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            magnifyAccum = 0
            scrollAccum = 0
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}

// MARK: - 90s Quartz Date Back 7-Segment LED Stamp

private struct QuartzDateStampView: View {
    let dateString: String // "YYYY.MM.DD"

    private var formattedStamp: String {
        let parts = dateString.split(separator: ".")
        guard parts.count == 3,
              let yy = parts[0].suffix(2) as Substring?,
              let m = Int(parts[1]),
              let d = Int(parts[2]) else {
            return dateString
        }
        return String(format: "'%@ %2d %2d", String(yy), m, d)
    }

    private var characters: [Character] {
        Array(formattedStamp)
    }

    private let digitW: CGFloat = 5.4
    private let digitH: CGFloat = 9.0
    private let charStep: CGFloat = 6.8

    var body: some View {
        let chars = characters
        let totalW = max(1, CGFloat(chars.count) * charStep)

        Canvas { ctx, _ in
            let coreColor = Color(red: 1.0, green: 0.60, blue: 0.22).opacity(0.95)
            let thickness: CGFloat = 1.15
            let slant: CGFloat = 0.65

            for (idx, ch) in chars.enumerated() {
                let ox = CGFloat(idx) * charStep + 1.0
                if ch == " " { continue }
                if ch == "'" {
                    var tick = Path()
                    tick.addRoundedRect(
                        in: CGRect(x: ox + digitW * 0.68, y: 1.0, width: thickness, height: 2.3),
                        cornerSize: CGSize(width: 0.5, height: 0.5)
                    )
                    ctx.fill(tick, with: .color(coreColor))
                    continue
                }
                guard let d = ch.wholeNumberValue else { continue }
                let mask = segmentMask(for: d)
                drawDigit(mask: mask, at: CGPoint(x: ox, y: 1.4), w: digitW, h: digitH - 1.2, t: thickness, slant: slant, in: &ctx, color: coreColor)
            }
        }
        .frame(width: totalW + 2.0, height: digitH + 2.0)
        .shadow(color: Color(red: 1.0, green: 0.36, blue: 0.08).opacity(0.75), radius: 2.2)
    }

    // Segments bitmask: 0=top, 1=topRight, 2=botRight, 3=bot, 4=botLeft, 5=topLeft, 6=mid
    private func segmentMask(for digit: Int) -> Int {
        switch digit {
        case 0: return 0b0111111
        case 1: return 0b0000110
        case 2: return 0b1011011
        case 3: return 0b1001111
        case 4: return 0b1100110
        case 5: return 0b1101101
        case 6: return 0b1111101
        case 7: return 0b0000111
        case 8: return 0b1111111
        case 9: return 0b1101111
        default: return 0
        }
    }

    private func drawDigit(
        mask: Int,
        at origin: CGPoint,
        w: CGFloat,
        h: CGFloat,
        t: CGFloat,
        slant: CGFloat,
        in ctx: inout GraphicsContext,
        color: Color
    ) {
        let halfH = h * 0.5
        let gap: CGFloat = 0.65

        func strokeSeg(_ p1: CGPoint, _ p2: CGPoint) {
            var p = Path()
            p.move(to: p1)
            p.addLine(to: p2)
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: t, lineCap: .round))
        }

        let topY = origin.y
        let midY = origin.y + halfH
        let botY = origin.y + h

        let xT0 = origin.x + slant
        let xT1 = origin.x + w + slant
        let xM0 = origin.x + slant * 0.5
        let xM1 = origin.x + w + slant * 0.5
        let xB0 = origin.x
        let xB1 = origin.x + w

        if (mask & (1 << 0)) != 0 { strokeSeg(CGPoint(x: xT0 + gap, y: topY), CGPoint(x: xT1 - gap, y: topY)) }
        if (mask & (1 << 1)) != 0 { strokeSeg(CGPoint(x: xT1, y: topY + gap), CGPoint(x: xM1, y: midY - gap)) }
        if (mask & (1 << 2)) != 0 { strokeSeg(CGPoint(x: xM1, y: midY + gap), CGPoint(x: xB1, y: botY - gap)) }
        if (mask & (1 << 3)) != 0 { strokeSeg(CGPoint(x: xB0 + gap, y: botY), CGPoint(x: xB1 - gap, y: botY)) }
        if (mask & (1 << 4)) != 0 { strokeSeg(CGPoint(x: xM0, y: midY + gap), CGPoint(x: xB0, y: botY - gap)) }
        if (mask & (1 << 5)) != 0 { strokeSeg(CGPoint(x: xT0, y: topY + gap), CGPoint(x: xM0, y: midY - gap)) }
        if (mask & (1 << 6)) != 0 { strokeSeg(CGPoint(x: xM0 + gap, y: midY), CGPoint(x: xM1 - gap, y: midY)) }
    }
}
