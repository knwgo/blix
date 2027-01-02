import SwiftUI
import MetalKit
import CoreImage
import AppKit
import QuartzCore
import BlixCore

/// Hardware-accelerated 120fps Metal canvas for the unlit Light Table view (`!isLightTableLit`).
/// Uploads each preview `CGImage` once (color-converted to sRGB with full mipmap chains off the main thread)
/// and executes all pinch-zoom, two-finger/drag panning, double-click zoom, Optical Loupe rendering,
/// and GPU Slide Gate / Ratchet / Cue-Drop frame transitions purely on the GPU with zero per-frame SwiftUI diffs.
final class InteractiveLightTableMTKView: MTKView {
    var onMagnify: ((CGFloat, CGPoint, NSEvent.Phase) -> Void)?
    var onScrollZoom: ((CGFloat, CGPoint) -> Void)?
    var onPanDelta: ((CGSize) -> Void)?
    var onPanStateChanged: ((Bool) -> Void)?
    var onDoubleClick: ((CGPoint) -> Void)?
    var onLoupeMove: ((CGPoint?) -> Void)?
    var onLoupeMagnificationStep: ((Bool) -> Void)?
    var isZoomedCheck: (() -> Bool)?

    var isManualZoomEnabled: Bool = false
    var isLoupeActive: Bool = false

    private var lastDragPoint: NSPoint?
    private var trackingArea: NSTrackingArea?
    private var scrollAccum: CGFloat = 0
    private var magnifyAccum: CGFloat = 0

    /// Keep keyboard focus on `ContactSheetView` so culling shortcuts (←/→, P, X, U, Z, F, C, 1-5, Esc) stay active.
    override var acceptsFirstResponder: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard isLoupeActive else { return }
        onLoupeMove?(convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        guard isLoupeActive else { return }
        onLoupeMove?(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        onLoupeMove?(nil)
    }

    override func magnify(with event: NSEvent) {
        if isLoupeActive {
            if event.phase == .began {
                magnifyAccum = 0
            }
            magnifyAccum += event.magnification
            let threshold: CGFloat = 0.14
            if magnifyAccum >= threshold {
                magnifyAccum = 0
                onLoupeMagnificationStep?(true)
            } else if magnifyAccum <= -threshold {
                magnifyAccum = 0
                onLoupeMagnificationStep?(false)
            }
            if event.phase == .ended || event.phase == .cancelled {
                magnifyAccum = 0
            }
            return
        }

        guard isManualZoomEnabled else {
            super.magnify(with: event)
            return
        }

        let pt = convert(event.locationInWindow, from: nil)
        let factor = max(0.5, min(2.0, 1.0 + event.magnification))
        onMagnify?(factor, pt, event.phase)
    }

    override func scrollWheel(with event: NSEvent) {
        if isLoupeActive {
            if !event.hasPreciseScrollingDeltas {
                let delta = event.scrollingDeltaY
                if delta > 0.1 {
                    onLoupeMagnificationStep?(true)
                } else if delta < -0.1 {
                    onLoupeMagnificationStep?(false)
                }
            } else {
                guard event.momentumPhase.isEmpty else { return }
                if event.phase == .began || event.phase == .ended || event.phase == .cancelled {
                    scrollAccum = 0
                }
                if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) {
                    scrollAccum += event.scrollingDeltaY
                    let threshold: CGFloat = 18.0
                    if scrollAccum >= threshold {
                        scrollAccum = 0
                        onLoupeMagnificationStep?(true)
                    } else if scrollAccum <= -threshold {
                        scrollAccum = 0
                        onLoupeMagnificationStep?(false)
                    }
                }
            }
            return
        }

        guard isManualZoomEnabled else {
            super.scrollWheel(with: event)
            return
        }

        let mods = event.modifierFlags
        if mods.contains(.command) || mods.contains(.option) {
            let delta = event.scrollingDeltaY
            if abs(delta) > 0.01 {
                let pt = convert(event.locationInWindow, from: nil)
                let factor = max(0.5, min(1.5, 1.0 + delta * 0.015))
                onScrollZoom?(factor, pt)
            }
        } else if isZoomedCheck?() == true {
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 10.0
            let dx = event.scrollingDeltaX * scale
            let dy = event.scrollingDeltaY * scale
            if abs(dx) > 0.01 || abs(dy) > 0.01 {
                onPanDelta?(CGSize(width: dx, height: dy))
            }
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isManualZoomEnabled, !isLoupeActive else {
            super.mouseDown(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 {
            onDoubleClick?(pt)
            lastDragPoint = nil
            onPanStateChanged?(false)
        } else if isZoomedCheck?() == true {
            lastDragPoint = pt
            onPanStateChanged?(true)
        } else {
            lastDragPoint = nil
            onPanStateChanged?(false)
            super.mouseDown(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if isLoupeActive {
            onLoupeMove?(convert(event.locationInWindow, from: nil))
            return
        }
        guard isManualZoomEnabled, isZoomedCheck?() == true, let prev = lastDragPoint else {
            super.mouseDragged(with: event)
            return
        }
        let curr = convert(event.locationInWindow, from: nil)
        let dx = curr.x - prev.x
        let dy = prev.y - curr.y
        lastDragPoint = curr
        onPanDelta?(CGSize(width: dx, height: dy))
    }

    override func mouseUp(with event: NSEvent) {
        if lastDragPoint != nil {
            lastDragPoint = nil
            onPanStateChanged?(false)
        }
    }
}

struct LightTableMetalCanvasView: View {
    let photoURL: URL
    let image: NSImage
    let renderEngine: RenderEngine?
    let contentPadding: CGFloat
    let isLoupeActive: Bool
    let loupeMagnification: LoupeMagnification
    let isManualZoomEnabled: Bool
    let externalZoomScale: CGFloat
    let zoomCommandToken: Int
    var frameSwitchEvent: FrameSwitchEvent? = nil
    var rapidBrowseSettledToken: UUID? = nil
    let onZoomSync: (CGFloat, Bool) -> Void
    let onLoupeMagnificationStep: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPanning: Bool = false
    @State private var isZoomed: Bool = false
    @State private var cullFlashColor: Color?
    @State private var cullFlashOpacity: Double = 0
    @State private var cullFlashTask: Task<Void, Never>?

    private var activeCursor: NSCursor {
        if isLoupeActive {
            return .crosshair
        }
        if isPanning {
            return .closedHand
        }
        return .openHand
    }

    private var cursorEnabled: Bool {
        isLoupeActive || (isManualZoomEnabled && (isZoomed || externalZoomScale > 1.01))
    }

    var body: some View {
        ZStack {
            LightTableMetalCanvasRepresentable(
                photoURL: photoURL,
                image: image,
                renderEngine: renderEngine,
                contentPadding: contentPadding,
                isLoupeActive: isLoupeActive,
                loupeMagnification: loupeMagnification,
                isManualZoomEnabled: isManualZoomEnabled,
                externalZoomScale: externalZoomScale,
                zoomCommandToken: zoomCommandToken,
                frameSwitchEvent: frameSwitchEvent,
                rapidBrowseSettledToken: rapidBrowseSettledToken,
                reduceMotion: reduceMotion,
                onZoomSync: { scale, justStarted in
                    let zoomedNow = scale > 1.01
                    if isZoomed != zoomedNow {
                        isZoomed = zoomedNow
                    }
                    if !zoomedNow && isPanning {
                        isPanning = false
                    }
                    onZoomSync(scale, justStarted)
                },
                onPanStateChanged: { panning in
                    if isPanning != panning {
                        isPanning = panning
                    }
                },
                onLoupeMagnificationStep: onLoupeMagnificationStep
            )

            // 80ms emerald / crimson frame-edge flash for Fast Culling P / X directional exit
            if let flashColor = cullFlashColor, cullFlashOpacity > 0.001 {
                GeometryReader { geo in
                    let fitted = Self.fittedPhotoSize(for: image.size, in: geo.size, padding: contentPadding)
                    RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                        .stroke(flashColor.opacity(cullFlashOpacity), lineWidth: 2.5)
                        .frame(width: fitted.width, height: fitted.height)
                        .position(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
                }
                .allowsHitTesting(false)
            }
        }
        .blixCursor(activeCursor, isEnabled: cursorEnabled)
        .onChange(of: frameSwitchEvent?.id) { _, _ in
            guard let event = frameSwitchEvent else { return }
            switch event.kind {
            case .cullPick:
                triggerCullEdgeFlash(BlixTheme.pickEmerald)
            case .cullReject:
                triggerCullEdgeFlash(BlixTheme.safelightCrimson)
            default:
                cullFlashTask?.cancel()
                cullFlashOpacity = 0
                cullFlashColor = nil
            }
        }
        .onChange(of: externalZoomScale) { _, newScale in
            let zoomedNow = newScale > 1.01
            if isZoomed != zoomedNow {
                isZoomed = zoomedNow
            }
            if !zoomedNow && isPanning {
                isPanning = false
            }
        }
        .onChange(of: isLoupeActive) { _, active in
            if active && isPanning {
                isPanning = false
            }
        }
        .onDisappear {
            cullFlashTask?.cancel()
            cullFlashTask = nil
        }
    }

    private func triggerCullEdgeFlash(_ color: Color) {
        cullFlashTask?.cancel()
        cullFlashColor = color
        cullFlashOpacity = 0.92
        cullFlashTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 20_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.06)) {
                cullFlashOpacity = 0.0
            }
            try? await Task.sleep(nanoseconds: 70_000_000)
            guard !Task.isCancelled else { return }
            cullFlashColor = nil
        }
    }

    private static func fittedPhotoSize(for imgSize: CGSize, in container: CGSize, padding: CGFloat) -> CGSize {
        let availW = max(1, container.width - padding * 2)
        let availH = max(1, container.height - padding * 2)
        guard imgSize.width > 0, imgSize.height > 0 else {
            return CGSize(width: availW, height: availH)
        }
        let scale = min(availW / imgSize.width, availH / imgSize.height)
        return CGSize(width: imgSize.width * scale, height: imgSize.height * scale)
    }
}

private struct LightTableMetalCanvasRepresentable: NSViewRepresentable {
    let photoURL: URL
    let image: NSImage
    let renderEngine: RenderEngine?
    let contentPadding: CGFloat
    let isLoupeActive: Bool
    let loupeMagnification: LoupeMagnification
    let isManualZoomEnabled: Bool
    let externalZoomScale: CGFloat
    let zoomCommandToken: Int
    let frameSwitchEvent: FrameSwitchEvent?
    let rapidBrowseSettledToken: UUID?
    let reduceMotion: Bool
    let onZoomSync: (CGFloat, Bool) -> Void
    let onPanStateChanged: (Bool) -> Void
    let onLoupeMagnificationStep: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            renderEngine: renderEngine,
            contentPadding: contentPadding,
            initialSwitchID: frameSwitchEvent?.id,
            initialRapidSettledToken: rapidBrowseSettledToken
        )
    }

    func makeNSView(context: Context) -> InteractiveLightTableMTKView {
        let mtkView = InteractiveLightTableMTKView()
        mtkView.device = renderEngine?.device
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        mtkView.framebufferOnly = false
        mtkView.enableSetNeedsDisplay = true
        mtkView.isPaused = true
        mtkView.preferredFramesPerSecond = 120
        mtkView.clearColor = MTLClearColor(red: 0.0392, green: 0.0392, blue: 0.0392, alpha: 1.0)
        mtkView.wantsLayer = true
        mtkView.delegate = context.coordinator

        let coord = context.coordinator
        coord.hostView = mtkView
        coord.attachBezelLayers(to: mtkView)

        mtkView.isZoomedCheck = { [weak coord] in
            (coord?.zoomScale ?? 1.0) > 1.01
        }

        mtkView.onLoupeMove = { [weak coord, weak mtkView] pt in
            guard let coord, let view = mtkView else { return }
            coord.setLoupeTargetPoint(pt, in: view)
        }

        mtkView.onLoupeMagnificationStep = { [weak coord] up in
            coord?.onLoupeMagnificationStep?(up)
        }

        mtkView.onMagnify = { [weak coord, weak mtkView] factor, pt, phase in
            guard let coord, let view = mtkView else { return }
            let isEnded = (phase == .ended || phase == .cancelled)
            coord.applyZoom(factor: factor, atViewPoint: pt, in: view, forceSync: isEnded)
        }

        mtkView.onScrollZoom = { [weak coord, weak mtkView] factor, pt in
            guard let coord, let view = mtkView else { return }
            coord.applyZoom(factor: factor, atViewPoint: pt, in: view, forceSync: false)
        }

        mtkView.onPanDelta = { [weak coord, weak mtkView] delta in
            guard let coord, let view = mtkView else { return }
            coord.applyPan(delta: delta, in: view)
        }

        mtkView.onPanStateChanged = { [weak coord] panning in
            coord?.onPanStateChanged?(panning)
        }

        mtkView.onDoubleClick = { [weak coord, weak mtkView] pt in
            guard let coord, let view = mtkView else { return }
            coord.toggleDetailZoom(atViewPoint: pt, in: view)
        }

        return mtkView
    }

    func updateNSView(_ nsView: InteractiveLightTableMTKView, context: Context) {
        let coord = context.coordinator
        coord.hostView = nsView
        coord.contentPadding = contentPadding
        coord.reduceMotion = reduceMotion
        coord.onZoomSync = onZoomSync
        coord.onPanStateChanged = onPanStateChanged
        coord.onLoupeMagnificationStep = onLoupeMagnificationStep

        let effectiveManualZoom = isManualZoomEnabled && !isLoupeActive
        nsView.isManualZoomEnabled = effectiveManualZoom
        nsView.isLoupeActive = isLoupeActive

        var needsRedraw = false

        if coord.isLoupeActive != isLoupeActive {
            coord.isLoupeActive = isLoupeActive
            if !isLoupeActive {
                coord.clearLoupeTracking(in: nsView)
            } else if let win = nsView.window {
                let winPt = win.mouseLocationOutsideOfEventStream
                let viewPt = nsView.convert(winPt, from: nil)
                if nsView.bounds.contains(viewPt) {
                    coord.snapLoupePoint(viewPt, in: nsView)
                }
            }
            if isLoupeActive && coord.zoomScale > 1.01 {
                coord.zoomScale = 1.0
                coord.panOffset = .zero
            }
            needsRedraw = true
        }

        if coord.loupeMagnification != loupeMagnification {
            coord.loupeMagnification = loupeMagnification
            coord.updateBezelRotation(animated: !reduceMotion)
            needsRedraw = true
        }

        if !effectiveManualZoom && (coord.zoomScale > 1.01 || coord.panOffset != .zero) {
            coord.zoomScale = 1.0
            coord.panOffset = .zero
            needsRedraw = true
        }

        if coord.lastZoomCommandToken != zoomCommandToken {
            coord.lastZoomCommandToken = zoomCommandToken
            let target = effectiveManualZoom ? max(1.0, min(12.0, externalZoomScale)) : 1.0
            coord.zoomScale = target
            if target <= 1.01 {
                coord.panOffset = .zero
            } else {
                coord.clampPan(in: nsView)
            }
            needsRedraw = true
        }

        // Handle new frame switch intent BEFORE image upload so outgoing MTLTexture is preserved cleanly
        if let event = frameSwitchEvent, event.id != coord.lastHandledSwitchID {
            coord.lastHandledSwitchID = event.id
            coord.startFrameSwitchTransition(event, in: nsView)
            needsRedraw = true
        }

        if let settled = rapidBrowseSettledToken, settled != coord.lastHandledRapidSettledToken {
            coord.lastHandledRapidSettledToken = settled
            coord.startRapidSettleCueDrop(in: nsView)
            needsRedraw = true
        }

        coord.updateImageIfNeeded(photoURL: photoURL, image: image, view: nsView)

        if needsRedraw {
            coord.updateBezelLayerPosition(in: nsView)
            nsView.setNeedsDisplay(nsView.bounds)
        }
    }

    static func dismantleNSView(_ nsView: InteractiveLightTableMTKView, coordinator: Coordinator) {
        nsView.isPaused = true
        coordinator.cancelUpload()
    }

    // MARK: - Coordinator (Pure-GPU 120fps Slide Gate / Ratchet / Cue-Drop + Zoom/Pan/Loupe)

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        private struct ProjectorGateState {
            let direction: Int
            let startExitProgress: Double     // 0 = centered, 1 = already cleared gate into dark hold
            let closeDuration: CFTimeInterval
            let darkHoldDuration: CFTimeInterval
            var openStartTime: CFTimeInterval?
            var lastExitProgress: Double
            var lastEntryRemaining: Double    // 1 = at incoming gate edge, 0 = seated at center
            var lastEvaluatedPhaseIsOutgoing: Bool
        }

        private enum GPUTransitionMode {
            case projectorGate(ProjectorGateState)
            case cullDirectional(isPick: Bool)
            case tweezersLanding
            case cueDropOnly
            case reducedFade
        }

        private struct ActiveGPUTransition {
            var mode: GPUTransitionMode
            var startTime: CFTimeInterval
            let duration: CFTimeInterval
            var awaitingIncomingTexture: Bool = false
        }

        let renderEngine: RenderEngine?
        weak var hostView: InteractiveLightTableMTKView?
        var contentPadding: CGFloat
        var reduceMotion: Bool = false

        var texture: MTLTexture?
        var outgoingTexture: MTLTexture?
        var zoomScale: CGFloat = 1.0
        var panOffset: CGSize = .zero
        var isLoupeActive: Bool = false
        var loupeMagnification: LoupeMagnification = .x4
        var loupeTargetPointInView: CGPoint?
        var loupeDisplayPointInView: CGPoint?
        var lastZoomCommandToken: Int = -1
        var lastHandledSwitchID: UUID?
        var lastHandledRapidSettledToken: UUID?
        var onZoomSync: ((CGFloat, Bool) -> Void)?
        var onPanStateChanged: ((Bool) -> Void)?
        var onLoupeMagnificationStep: ((Bool) -> Void)?

        private var activeTransition: ActiveGPUTransition?
        private var isLoupeAnimating = false

        private let uploadQueue: MTLCommandQueue?
        private let uploadCIContext: CIContext?
        private var currentPhotoURL: URL?
        private var uploadedImageID: ObjectIdentifier?
        private var uploadTask: Task<Void, Never>?
        private var lastZoomSyncTime: CFAbsoluteTime = 0
        private var lastSyncedWasZoomed: Bool = false

        private let loupeRadiusPt: CGFloat = 118.0
        private let bezelWidthPt: CGFloat = 16.0
        private var bezelRootLayer: CALayer?
        private var bezelRotatingRingLayer: CALayer?
        private var magnificationTextLayers: [LoupeMagnification: CATextLayer] = [:]

        init(
            renderEngine: RenderEngine?,
            contentPadding: CGFloat,
            initialSwitchID: UUID?,
            initialRapidSettledToken: UUID?
        ) {
            self.renderEngine = renderEngine
            self.contentPadding = contentPadding
            self.lastHandledSwitchID = initialSwitchID
            self.lastHandledRapidSettledToken = initialRapidSettledToken
            if let device = renderEngine?.device, let q = device.makeCommandQueue() {
                self.uploadQueue = q
                self.uploadCIContext = CIContext(mtlCommandQueue: q, options: [.cacheIntermediates: false])
            } else {
                self.uploadQueue = nil
                self.uploadCIContext = nil
            }
        }

        func cancelUpload() {
            uploadTask?.cancel()
            uploadTask = nil
        }

        private func updatePauseState(in view: MTKView) {
            let needsFrames = (activeTransition != nil) || isLoupeAnimating
            if view.isPaused == needsFrames {
                view.isPaused = !needsFrames
            }
        }

        // MARK: - GPU Frame Switch Transitions (§3.2 ③)

        func startFrameSwitchTransition(_ event: FrameSwitchEvent, in view: MTKView) {
            let now = CACurrentMediaTime()

            switch event.kind {
            case .rapid, .instant:
                // Tier 2 Ratchet Degradation / Instant: zero crossfade, zero seat, zero queuing
                activeTransition = nil
                outgoingTexture = nil
                updatePauseState(in: view)
                view.setNeedsDisplay(view.bounds)

            case .step(let direction):
                if reduceMotion {
                    if let current = texture {
                        outgoingTexture = current
                    }
                    let needsUploadWait = (outgoingTexture != nil)
                    activeTransition = ActiveGPUTransition(
                        mode: .reducedFade,
                        startTime: now,
                        duration: BlixMotion.reducedCrossfadeDuration,
                        awaitingIncomingTexture: needsUploadWait
                    )
                } else {
                    // Preserve physical continuity if interrupting an in-flight projector slide cycle
                    var startExit = 0.0
                    if case .projectorGate(let prev) = activeTransition?.mode {
                        if prev.lastEvaluatedPhaseIsOutgoing {
                            // Still sliding the previous outgoing slide out — continue smoothly from its current progress
                            startExit = prev.lastExitProgress
                            if outgoingTexture == nil {
                                outgoingTexture = texture
                            }
                        } else if prev.openStartTime == nil {
                            // Already inside the dark gate — stay in dark gate without popping back
                            startExit = 1.0
                        } else if let current = texture {
                            // Incoming slide was already gliding in or focusing — eject it smoothly from near center
                            outgoingTexture = current
                            startExit = 0.0
                        }
                    } else if let current = texture {
                        outgoingTexture = current
                    }

                    let hasOutgoing = (outgoingTexture != nil)
                    let clampedStartExit = hasOutgoing ? max(0.0, min(1.0, startExit)) : 1.0
                    let closeDur = BlixMotion.projectorCloseDuration * (1.0 - clampedStartExit)
                    let darkDur = clampedStartExit >= 0.999
                        ? min(0.045, BlixMotion.projectorDarkHoldDuration)
                        : BlixMotion.projectorDarkHoldDuration
                    let gateState = ProjectorGateState(
                        direction: direction,
                        startExitProgress: clampedStartExit,
                        closeDuration: closeDur,
                        darkHoldDuration: darkDur,
                        openStartTime: nil,
                        lastExitProgress: clampedStartExit,
                        lastEntryRemaining: 1.0,
                        lastEvaluatedPhaseIsOutgoing: clampedStartExit < 0.999
                    )
                    // Phase 1 slides `outgoingTexture` out immediately (0ms input latency); incoming texture
                    // uploads invisibly during exit + dark gate before Phase 3 slides it in.
                    activeTransition = ActiveGPUTransition(
                        mode: .projectorGate(gateState),
                        startTime: now,
                        duration: closeDur + darkDur + BlixMotion.projectorOpenDuration + BlixMotion.projectorFocusDuration,
                        awaitingIncomingTexture: false
                    )
                }
                updatePauseState(in: view)

            case .cullPick:
                if let current = texture {
                    outgoingTexture = current
                }
                let needsUploadWait = (outgoingTexture != nil)
                if reduceMotion {
                    activeTransition = ActiveGPUTransition(
                        mode: .reducedFade,
                        startTime: now,
                        duration: BlixMotion.reducedCrossfadeDuration,
                        awaitingIncomingTexture: needsUploadWait
                    )
                } else {
                    activeTransition = ActiveGPUTransition(
                        mode: .cullDirectional(isPick: true),
                        startTime: now,
                        duration: 0.22,
                        awaitingIncomingTexture: needsUploadWait
                    )
                }
                updatePauseState(in: view)

            case .cullReject:
                if let current = texture {
                    outgoingTexture = current
                }
                let needsUploadWait = (outgoingTexture != nil)
                if reduceMotion {
                    activeTransition = ActiveGPUTransition(
                        mode: .reducedFade,
                        startTime: now,
                        duration: BlixMotion.reducedCrossfadeDuration,
                        awaitingIncomingTexture: needsUploadWait
                    )
                } else {
                    activeTransition = ActiveGPUTransition(
                        mode: .cullDirectional(isPick: false),
                        startTime: now,
                        duration: 0.22,
                        awaitingIncomingTexture: needsUploadWait
                    )
                }
                updatePauseState(in: view)

            case .tweezers(let sourceFrame):
                if let current = texture {
                    outgoingTexture = current
                }
                if reduceMotion || sourceFrame.isEmpty {
                    activeTransition = ActiveGPUTransition(
                        mode: .reducedFade,
                        startTime: now,
                        duration: BlixMotion.reducedCrossfadeDuration,
                        awaitingIncomingTexture: (outgoingTexture != nil)
                    )
                } else {
                    // 0..370ms keeps outgoingTexture 100% solid underneath flight; 370..470ms swaps & runs 1pt seat
                    activeTransition = ActiveGPUTransition(
                        mode: .tweezersLanding,
                        startTime: now,
                        duration: BlixMotion.tweezersTouchdownDelay + 0.10,
                        awaitingIncomingTexture: false
                    )
                }
                updatePauseState(in: view)
            }
        }

        func startRapidSettleCueDrop(in view: MTKView) {
            let now = CACurrentMediaTime()
            outgoingTexture = nil
            if reduceMotion {
                activeTransition = nil
                updatePauseState(in: view)
                view.setNeedsDisplay(view.bounds)
            } else {
                activeTransition = ActiveGPUTransition(
                    mode: .cueDropOnly,
                    startTime: now,
                    duration: BlixMotion.projectorRapidSettleDuration
                )
                updatePauseState(in: view)
            }
        }

        private struct EvaluatedGPUFrame {
            let texture: MTLTexture?
            let scaleMultiplier: CGFloat
            let offsetPt: CGSize
            let blurPt: CGFloat
            let shutter0: SIMD4<Float>
            let overlayTexture: MTLTexture?
            let overlayOpacity: Float
            let overlayOffsetPt: CGSize

            static let neutralShutter = SIMD4<Float>(2.0, 0.0, 0.0, 0.0)
        }

        private static func easeOut(_ u: Double) -> Double {
            let clamped = max(0.0, min(1.0, u))
            let inv = 1.0 - clamped
            return 1.0 - inv * inv
        }

        private static func smootherstep(_ u: Double) -> Double {
            let x = max(0.0, min(1.0, u))
            return x * x * x * (x * (x * 6.0 - 15.0) + 10.0)
        }

        private static func dampedCueProgress(_ u: Double) -> Double {
            let clamped = max(0.0, min(1.0, u))
            // Smooth critically-damped cue-lever curve (fast onset, gentle zero-bounce settle)
            let inv = 1.0 - clamped
            return 1.0 - inv * inv * inv
        }

        private static func seatCurve(_ u: Double) -> Double {
            let clamped = max(0.0, min(1.0, u))
            if clamped < 0.4 {
                return easeOut(clamped / 0.4)
            }
            return 1.0 - dampedCueProgress((clamped - 0.4) / 0.6)
        }

        private func evaluateTransition(now: CFTimeInterval, in view: MTKView) -> EvaluatedGPUFrame {
            guard var anim = activeTransition else {
                return EvaluatedGPUFrame(
                    texture: texture,
                    scaleMultiplier: 1.0,
                    offsetPt: .zero,
                    blurPt: 0.0,
                    shutter0: EvaluatedGPUFrame.neutralShutter,
                    overlayTexture: nil,
                    overlayOpacity: 0.0,
                    overlayOffsetPt: .zero
                )
            }

            let elapsed = max(0.0, now - anim.startTime)

            // Hold outgoingTexture 100% opaquely while the incoming MTLTexture uploads asynchronously (10–35ms)
            // for crossfade modes (cull / reducedFade) so displayBlendPipeline never blends over #0A0A0A.
            if anim.awaitingIncomingTexture {
                if elapsed < 1.0, let outTex = outgoingTexture {
                    return EvaluatedGPUFrame(
                        texture: outTex,
                        scaleMultiplier: 1.0,
                        offsetPt: .zero,
                        blurPt: 0.0,
                        shutter0: EvaluatedGPUFrame.neutralShutter,
                        overlayTexture: nil,
                        overlayOpacity: 0.0,
                        overlayOffsetPt: .zero
                    )
                }
                activeTransition = nil
                outgoingTexture = nil
                updatePauseState(in: view)
                return EvaluatedGPUFrame(
                    texture: texture,
                    scaleMultiplier: 1.0,
                    offsetPt: .zero,
                    blurPt: 0.0,
                    shutter0: EvaluatedGPUFrame.neutralShutter,
                    overlayTexture: nil,
                    overlayOpacity: 0.0,
                    overlayOffsetPt: .zero
                )
            }

            // Projector gate has its own dynamic Phase 2 dark-gate wait if incoming upload takes >205ms
            if case .projectorGate(var gate) = anim.mode {
                let boundsW = max(1.0, view.bounds.width)
                let pen = BlixMotion.projectorGatePenumbraNDC

                // Phase 1: Outgoing slide physically shoots LEFT (->) / RIGHT (<-) completely out of the stationary optical gate
                if gate.closeDuration > 0.001 && elapsed < gate.closeDuration, let outTex = outgoingTexture {
                    let u = max(0.0, min(1.0, elapsed / gate.closeDuration))
                    let e = gate.startExitProgress + (1.0 - gate.startExitProgress) * pow(u, 1.70)
                    gate.lastExitProgress = e
                    gate.lastEvaluatedPhaseIsOutgoing = true
                    anim.mode = .projectorGate(gate)
                    activeTransition = anim

                    let outFitted = fittedPhotoSize(for: outTex, in: view)
                    let outScaleX = Float(outFitted.width / boundsW)
                    let fullTravelPt = outFitted.width * 1.04 + CGFloat(pen) * boundsW * 0.52
                    let ejectX = -CGFloat(gate.direction) * fullTravelPt * CGFloat(e)
                    let gateHalf = outScaleX + pen * 0.35
                    let blurPt = CGFloat(8.5 * pow(e, 0.9))
                    let motionStretchX = Float(1.85 * e)
                    let warmBloom = Float(0.22 * e)
                    return EvaluatedGPUFrame(
                        texture: outTex,
                        scaleMultiplier: 1.0,
                        offsetPt: CGSize(width: ejectX, height: 0),
                        blurPt: blurPt,
                        shutter0: SIMD4<Float>(gateHalf, pen, warmBloom, motionStretchX),
                        overlayTexture: nil,
                        overlayOpacity: 0.0,
                        overlayOffsetPt: .zero
                    )
                }

                // Phase 2: Dark Gate eclipse (holds cleanly until both darkHold elapsed & incoming texture uploaded)
                let minGateOpenElapsed = gate.closeDuration + gate.darkHoldDuration
                if gate.openStartTime == nil {
                    if elapsed >= minGateOpenElapsed, texture != nil {
                        gate.openStartTime = (elapsed < minGateOpenElapsed + 0.025)
                            ? (anim.startTime + minGateOpenElapsed)
                            : now
                        gate.lastExitProgress = 1.0
                        gate.lastEntryRemaining = 1.0
                        gate.lastEvaluatedPhaseIsOutgoing = false
                        anim.mode = .projectorGate(gate)
                        activeTransition = anim
                    } else if elapsed >= 2.5 {
                        activeTransition = nil
                        outgoingTexture = nil
                        updatePauseState(in: view)
                        return EvaluatedGPUFrame(
                            texture: texture,
                            scaleMultiplier: 1.0,
                            offsetPt: .zero,
                            blurPt: 0.0,
                            shutter0: EvaluatedGPUFrame.neutralShutter,
                            overlayTexture: nil,
                            overlayOpacity: 0.0,
                            overlayOffsetPt: .zero
                        )
                    } else {
                        gate.lastExitProgress = 1.0
                        gate.lastEntryRemaining = 1.0
                        gate.lastEvaluatedPhaseIsOutgoing = false
                        anim.mode = .projectorGate(gate)
                        activeTransition = anim
                        return EvaluatedGPUFrame(
                            texture: texture ?? outgoingTexture,
                            scaleMultiplier: 1.0,
                            offsetPt: .zero,
                            blurPt: 0.0,
                            shutter0: SIMD4<Float>(0.0, pen, 0.0, 0.0),
                            overlayTexture: nil,
                            overlayOpacity: 0.0,
                            overlayOffsetPt: .zero
                        )
                    }
                }

                let openStart = gate.openStartTime ?? now
                let tOpen = max(0.0, now - openStart)
                let openDur = BlixMotion.projectorOpenDuration
                let focusDur = BlixMotion.projectorFocusDuration

                guard let inTex = texture else {
                    gate.lastExitProgress = 1.0
                    gate.lastEntryRemaining = 1.0
                    gate.lastEvaluatedPhaseIsOutgoing = false
                    anim.mode = .projectorGate(gate)
                    activeTransition = anim
                    return EvaluatedGPUFrame(
                        texture: outgoingTexture,
                        scaleMultiplier: 1.0,
                        offsetPt: .zero,
                        blurPt: 0.0,
                        shutter0: SIMD4<Float>(0.0, pen, 0.0, 0.0),
                        overlayTexture: nil,
                        overlayOpacity: 0.0,
                        overlayOffsetPt: .zero
                    )
                }

                // Phase 3: Incoming slide physically glides in from RIGHT (->) / LEFT (<-) across the optical gate (defocused)
                if tOpen < openDur {
                    let u = max(0.0, min(1.0, tOpen / max(0.001, openDur)))
                    let slideEase = 1.0 - pow(1.0 - u, 2.85)
                    let rem = 1.0 - slideEase
                    gate.lastExitProgress = 0.0
                    gate.lastEntryRemaining = rem
                    gate.lastEvaluatedPhaseIsOutgoing = false
                    anim.mode = .projectorGate(gate)
                    activeTransition = anim

                    let inFitted = fittedPhotoSize(for: inTex, in: view)
                    let inScaleX = Float(inFitted.width / boundsW)
                    let fullTravelPt = inFitted.width * 1.04 + CGFloat(pen) * boundsW * 0.52
                    let entryX = CGFloat(gate.direction) * fullTravelPt * CGFloat(rem)
                    let seatY: CGFloat = (u > 0.72)
                        ? CGFloat(Self.seatCurve((u - 0.72) / 0.28)) * 0.7
                        : 0.0
                    // Smoothly widen optical gate over the final 25% so handoff to Phase 4 (2.0) is seamless
                    let releaseFrac: Float = u > 0.75 ? Float((u - 0.75) / 0.25) : 0.0
                    let gateHalf = inScaleX + pen * 0.35 + releaseFrac * 0.35
                    let blurPt = BlixMotion.projectorPeakDefocusPt * CGFloat(1.08 - 0.08 * slideEase)
                    let motionStretchX = Float(1.45 * rem)
                    let warmBloom = Float(0.85 + 0.15 * rem)
                    let scale = 1.0 + BlixMotion.projectorFocusBreathScale

                    return EvaluatedGPUFrame(
                        texture: inTex,
                        scaleMultiplier: scale,
                        offsetPt: CGSize(width: entryX, height: seatY),
                        blurPt: blurPt,
                        shutter0: SIMD4<Float>(gateHalf, pen, warmBloom, motionStretchX),
                        overlayTexture: nil,
                        overlayOpacity: 0.0,
                        overlayOffsetPt: .zero
                    )
                }

                // Phase 4: Projection lens autofocus recognition beat + crisp focus pull & focus-breathing lock
                let tFocus = tOpen - openDur
                if tFocus < focusDur {
                    gate.lastExitProgress = 0.0
                    gate.lastEntryRemaining = 0.0
                    gate.lastEvaluatedPhaseIsOutgoing = false
                    anim.mode = .projectorGate(gate)
                    activeTransition = anim

                    let beatDur = BlixMotion.projectorFocusBeatDuration
                    let pullDur = BlixMotion.projectorFocusPullDuration
                    let defocusNorm: Double
                    if tFocus < beatDur {
                        let uBeat = max(0.0, min(1.0, tFocus / max(0.001, beatDur)))
                        defocusNorm = 1.0 - 0.07 * uBeat
                    } else {
                        let uPull = max(0.0, min(1.0, (tFocus - beatDur) / max(0.001, pullDur)))
                        defocusNorm = 0.93 * (1.0 - Self.smootherstep(uPull))
                    }

                    let blurPt = BlixMotion.projectorPeakDefocusPt * CGFloat(defocusNorm)
                    let scale = 1.0 + BlixMotion.projectorFocusBreathScale * CGFloat(defocusNorm)
                    let warmBloom = Float(0.85 * pow(max(0.0, defocusNorm), 1.15))

                    return EvaluatedGPUFrame(
                        texture: inTex,
                        scaleMultiplier: scale,
                        offsetPt: .zero,
                        blurPt: blurPt,
                        shutter0: SIMD4<Float>(2.0, 0.0, warmBloom, 0.0),
                        overlayTexture: nil,
                        overlayOpacity: 0.0,
                        overlayOffsetPt: .zero
                    )
                }

                // Completed: crisp optical focus lock — return exact neutral bypass
                activeTransition = nil
                outgoingTexture = nil
                updatePauseState(in: view)
                return EvaluatedGPUFrame(
                    texture: inTex,
                    scaleMultiplier: 1.0,
                    offsetPt: .zero,
                    blurPt: 0.0,
                    shutter0: EvaluatedGPUFrame.neutralShutter,
                    overlayTexture: nil,
                    overlayOpacity: 0.0,
                    overlayOffsetPt: .zero
                )
            }

            if elapsed >= anim.duration {
                activeTransition = nil
                outgoingTexture = nil
                updatePauseState(in: view)
                return EvaluatedGPUFrame(
                    texture: texture,
                    scaleMultiplier: 1.0,
                    offsetPt: .zero,
                    blurPt: 0.0,
                    shutter0: EvaluatedGPUFrame.neutralShutter,
                    overlayTexture: nil,
                    overlayOpacity: 0.0,
                    overlayOffsetPt: .zero
                )
            }

            switch anim.mode {
            case .projectorGate:
                // Handled above
                return EvaluatedGPUFrame(
                    texture: texture,
                    scaleMultiplier: 1.0,
                    offsetPt: .zero,
                    blurPt: 0.0,
                    shutter0: EvaluatedGPUFrame.neutralShutter,
                    overlayTexture: nil,
                    overlayOpacity: 0.0,
                    overlayOffsetPt: .zero
                )

            case .reducedFade:
                // Constant-light overlay crossfade only (zero drift, zero blackout, zero blur)
                guard let baseTex = texture else {
                    return EvaluatedGPUFrame(
                        texture: outgoingTexture,
                        scaleMultiplier: 1.0,
                        offsetPt: .zero,
                        blurPt: 0.0,
                        shutter0: EvaluatedGPUFrame.neutralShutter,
                        overlayTexture: nil,
                        overlayOpacity: 0.0,
                        overlayOffsetPt: .zero
                    )
                }
                let e = Self.easeOut(elapsed / max(0.001, anim.duration))
                return EvaluatedGPUFrame(
                    texture: baseTex,
                    scaleMultiplier: 1.0,
                    offsetPt: .zero,
                    blurPt: 0.0,
                    shutter0: EvaluatedGPUFrame.neutralShutter,
                    overlayTexture: outgoingTexture,
                    overlayOpacity: Float(1.0 - e),
                    overlayOffsetPt: .zero
                )

            case .cueDropOnly:
                // Crisp autofocus lock + 1pt tactile seat when releasing rapid arrow-key scrub (zero blackout)
                let u = max(0.0, min(1.0, elapsed / max(0.001, anim.duration)))
                let focusEase = 1.0 - pow(1.0 - u, 2.6)
                let defocusNorm = 1.0 - focusEase
                let seat = CGFloat(Self.seatCurve(u)) * BlixMotion.slideSeatDepthPt
                let blurPt = BlixMotion.projectorRapidSettleDefocusPt * CGFloat(defocusNorm)
                let scale = 1.0 + 0.006 * CGFloat(defocusNorm)
                let warmBloom = Float(0.32 * defocusNorm)
                return EvaluatedGPUFrame(
                    texture: texture,
                    scaleMultiplier: scale,
                    offsetPt: CGSize(width: 0, height: seat),
                    blurPt: blurPt,
                    shutter0: SIMD4<Float>(2.0, 0.0, warmBloom, 0.0),
                    overlayTexture: nil,
                    overlayOpacity: 0.0,
                    overlayOffsetPt: .zero
                )

            case .cullDirectional(let isPick):
                // 0..120ms: outgoing fades on top of incoming drifting UP -10pt (P) or DOWN +10pt (X); 120..220ms: 1pt seat
                guard let baseTex = texture else {
                    return EvaluatedGPUFrame(
                        texture: outgoingTexture,
                        scaleMultiplier: 1.0,
                        offsetPt: .zero,
                        blurPt: 0.0,
                        shutter0: EvaluatedGPUFrame.neutralShutter,
                        overlayTexture: nil,
                        overlayOpacity: 0.0,
                        overlayOffsetPt: .zero
                    )
                }
                let crossfadeDur = BlixMotion.slideCrossfadeDuration
                let p = elapsed / max(0.001, crossfadeDur)
                if p < 1.0 {
                    let e = Self.easeOut(p)
                    let dy = (isPick ? -BlixMotion.cullExitPt : BlixMotion.cullExitPt) * CGFloat(e)
                    return EvaluatedGPUFrame(
                        texture: baseTex,
                        scaleMultiplier: 1.0,
                        offsetPt: .zero,
                        blurPt: 0.0,
                        shutter0: EvaluatedGPUFrame.neutralShutter,
                        overlayTexture: outgoingTexture,
                        overlayOpacity: Float(1.0 - e),
                        overlayOffsetPt: CGSize(width: 0, height: dy)
                    )
                } else {
                    let seatU = (elapsed - crossfadeDur) / max(0.001, anim.duration - crossfadeDur)
                    let seat = CGFloat(Self.seatCurve(seatU)) * BlixMotion.slideSeatDepthPt
                    return EvaluatedGPUFrame(
                        texture: baseTex,
                        scaleMultiplier: 1.0,
                        offsetPt: CGSize(width: 0, height: seat),
                        blurPt: 0.0,
                        shutter0: EvaluatedGPUFrame.neutralShutter,
                        overlayTexture: nil,
                        overlayOpacity: 0.0,
                        overlayOffsetPt: .zero
                    )
                }

            case .tweezersLanding:
                // 0..370ms: outgoing stays 100% solid underneath flight; >= 370ms: swap to incoming (fallback outgoing if still uploading) + 1pt seat
                let swapAt = BlixMotion.tweezersTouchdownDelay
                if elapsed < swapAt, let outTex = outgoingTexture {
                    return EvaluatedGPUFrame(
                        texture: outTex,
                        scaleMultiplier: 1.0,
                        offsetPt: .zero,
                        blurPt: 0.0,
                        shutter0: EvaluatedGPUFrame.neutralShutter,
                        overlayTexture: nil,
                        overlayOpacity: 0.0,
                        overlayOffsetPt: .zero
                    )
                } else {
                    let seatU = (elapsed - swapAt) / max(0.001, anim.duration - swapAt)
                    let seat = CGFloat(Self.seatCurve(seatU)) * BlixMotion.slideSeatDepthPt
                    return EvaluatedGPUFrame(
                        texture: texture ?? outgoingTexture,
                        scaleMultiplier: 1.0,
                        offsetPt: CGSize(width: 0, height: seat),
                        blurPt: 0.0,
                        shutter0: EvaluatedGPUFrame.neutralShutter,
                        overlayTexture: nil,
                        overlayOpacity: 0.0,
                        overlayOffsetPt: .zero
                    )
                }
            }
        }

        // MARK: - Inertial Loupe Follow (1–2 Frame Mechanical Lag at 120fps)

        func snapLoupePoint(_ pt: CGPoint, in view: MTKView) {
            loupeTargetPointInView = pt
            loupeDisplayPointInView = pt
            isLoupeAnimating = false
            updatePauseState(in: view)
            updateBezelLayerPosition(in: view)
            view.setNeedsDisplay(view.bounds)
        }

        func setLoupeTargetPoint(_ pt: CGPoint?, in view: MTKView) {
            guard let pt else {
                clearLoupeTracking(in: view)
                return
            }
            loupeTargetPointInView = pt
            if reduceMotion || loupeDisplayPointInView == nil {
                loupeDisplayPointInView = pt
                isLoupeAnimating = false
                updatePauseState(in: view)
                updateBezelLayerPosition(in: view)
                view.setNeedsDisplay(view.bounds)
            } else {
                isLoupeAnimating = true
                updatePauseState(in: view)
            }
        }

        func clearLoupeTracking(in view: MTKView) {
            loupeTargetPointInView = nil
            loupeDisplayPointInView = nil
            isLoupeAnimating = false
            updatePauseState(in: view)
            updateBezelLayerPosition(in: view)
            view.setNeedsDisplay(view.bounds)
        }

        // MARK: - Machined Anodized Loupe Bezel & Rotating 2× / 4× / 8× Engraving

        private func bezelRotationAngle(for mag: LoupeMagnification) -> CGFloat {
            switch mag {
            case .x2: return 34.0 * .pi / 180.0
            case .x4: return 0.0
            case .x8: return -34.0 * .pi / 180.0
            }
        }

        private func markingOffsetAngle(for mag: LoupeMagnification) -> CGFloat {
            switch mag {
            case .x2: return -34.0 * .pi / 180.0
            case .x4: return 0.0
            case .x8: return 34.0 * .pi / 180.0
            }
        }

        func attachBezelLayers(to view: NSView) {
            let diameter = loupeRadiusPt * 2.0
            let lensDiameter = diameter - bezelWidthPt * 2.0
            let scale = NSScreen.main?.backingScaleFactor ?? 2.0

            let root = CALayer()
            root.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            root.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            root.isHidden = true
            root.contentsScale = scale

            let redRim = CAShapeLayer()
            redRim.frame = root.bounds
            let innerRect = CGRect(
                x: bezelWidthPt + 0.5,
                y: bezelWidthPt + 0.5,
                width: lensDiameter - 1.0,
                height: lensDiameter - 1.0
            )
            redRim.path = CGPath(ellipseIn: innerRect.offsetBy(dx: 0.6, dy: 0.4), transform: nil)
            redRim.fillColor = NSColor.clear.cgColor
            redRim.strokeColor = NSColor(red: 1.0, green: 0.35, blue: 0.25, alpha: 0.22).cgColor
            redRim.lineWidth = 0.85
            redRim.contentsScale = scale
            root.addSublayer(redRim)

            let cyanRim = CAShapeLayer()
            cyanRim.frame = root.bounds
            cyanRim.path = CGPath(ellipseIn: innerRect.offsetBy(dx: -0.6, dy: -0.4), transform: nil)
            cyanRim.fillColor = NSColor.clear.cgColor
            cyanRim.strokeColor = NSColor(red: 0.28, green: 0.72, blue: 1.0, alpha: 0.22).cgColor
            cyanRim.lineWidth = 0.85
            cyanRim.contentsScale = scale
            root.addSublayer(cyanRim)

            let barrelRing = CAShapeLayer()
            barrelRing.frame = root.bounds
            let ringRadius = loupeRadiusPt - bezelWidthPt * 0.5
            let ringRect = CGRect(
                x: loupeRadiusPt - ringRadius,
                y: loupeRadiusPt - ringRadius,
                width: ringRadius * 2.0,
                height: ringRadius * 2.0
            )
            barrelRing.path = CGPath(ellipseIn: ringRect, transform: nil)
            barrelRing.fillColor = NSColor.clear.cgColor
            barrelRing.strokeColor = NSColor(white: 0.102, alpha: 1.0).cgColor
            barrelRing.lineWidth = bezelWidthPt
            barrelRing.contentsScale = scale
            root.addSublayer(barrelRing)

            let outerRim = CAShapeLayer()
            outerRim.frame = root.bounds
            outerRim.path = CGPath(ellipseIn: root.bounds.insetBy(dx: 0.5, dy: 0.5), transform: nil)
            outerRim.fillColor = NSColor.clear.cgColor
            outerRim.strokeColor = NSColor.white.withAlphaComponent(0.11).cgColor
            outerRim.lineWidth = 0.75
            outerRim.contentsScale = scale
            root.addSublayer(outerRim)

            let innerRim = CAShapeLayer()
            innerRim.frame = root.bounds
            innerRim.path = CGPath(
                ellipseIn: CGRect(x: bezelWidthPt, y: bezelWidthPt, width: lensDiameter, height: lensDiameter),
                transform: nil
            )
            innerRim.fillColor = NSColor.clear.cgColor
            innerRim.strokeColor = NSColor.white.withAlphaComponent(0.22).cgColor
            innerRim.lineWidth = 1.0
            innerRim.contentsScale = scale
            root.addSublayer(innerRim)

            let rotatingRing = CALayer()
            rotatingRing.frame = root.bounds
            rotatingRing.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            rotatingRing.position = CGPoint(x: loupeRadiusPt, y: loupeRadiusPt)
            rotatingRing.contentsScale = scale

            let tickPath = CGMutablePath()
            let outerTickR = loupeRadiusPt - 1.5
            let innerTickR = loupeRadiusPt - 4.5
            for deg in stride(from: 0, to: 360, by: 15) {
                let rad = CGFloat(deg) * .pi / 180.0
                let cx = loupeRadiusPt
                let cy = loupeRadiusPt
                tickPath.move(to: CGPoint(x: cx + cos(rad) * innerTickR, y: cy + sin(rad) * innerTickR))
                tickPath.addLine(to: CGPoint(x: cx + cos(rad) * outerTickR, y: cy + sin(rad) * outerTickR))
            }
            let tickLayer = CAShapeLayer()
            tickLayer.frame = rotatingRing.bounds
            tickLayer.path = tickPath
            tickLayer.strokeColor = NSColor.white.withAlphaComponent(0.10).cgColor
            tickLayer.lineWidth = 0.75
            tickLayer.contentsScale = scale
            rotatingRing.addSublayer(tickLayer)

            let textRadius = loupeRadiusPt - bezelWidthPt * 0.5
            let font = BlixType.mechanicalNSFont(size: 10)
            let labelHeight: CGFloat = 12
            // CATextLayer draws from top of bounds downward; compensate for Courier-Bold's asymmetric cap center
            let visualCenterOffset = (labelHeight - font.ascender + font.capHeight * 0.5) - (labelHeight * 0.5)
            let opticalTextRadius = textRadius + visualCenterOffset
            magnificationTextLayers.removeAll()
            for mag in LoupeMagnification.allCases {
                let theta = markingOffsetAngle(for: mag)
                let labelLayer = CATextLayer()
                labelLayer.string = mag.label
                labelLayer.alignmentMode = .center
                labelLayer.font = font
                labelLayer.fontSize = 10
                labelLayer.contentsScale = scale
                let w: CGFloat = 26
                labelLayer.bounds = CGRect(x: 0, y: 0, width: w, height: labelHeight)
                let px = loupeRadiusPt + sin(theta) * opticalTextRadius
                let py = loupeRadiusPt - cos(theta) * opticalTextRadius
                labelLayer.position = CGPoint(x: px, y: py)
                labelLayer.transform = CATransform3DMakeRotation(theta, 0, 0, 1)
                rotatingRing.addSublayer(labelLayer)
                magnificationTextLayers[mag] = labelLayer
            }
            root.addSublayer(rotatingRing)

            let indexPip = CALayer()
            indexPip.backgroundColor = NSColor(red: 0.925, green: 0.918, blue: 0.894, alpha: 0.92).cgColor
            indexPip.bounds = CGRect(x: 0, y: 0, width: 2, height: 4)
            indexPip.cornerRadius = 0.5
            indexPip.position = CGPoint(x: loupeRadiusPt, y: 2.5)
            indexPip.contentsScale = scale
            root.addSublayer(indexPip)

            view.layer?.addSublayer(root)
            self.bezelRootLayer = root
            self.bezelRotatingRingLayer = rotatingRing
            updateBezelRotation(animated: false)
        }

        func updateBezelRotation(animated: Bool) {
            guard let ring = bezelRotatingRingLayer else { return }
            let targetAngle = bezelRotationAngle(for: loupeMagnification)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let activeColor = NSColor(red: 0.925, green: 0.918, blue: 0.894, alpha: 0.98).cgColor
            let inactiveColor = NSColor(red: 0.525, green: 0.518, blue: 0.502, alpha: 0.65).cgColor
            for (mag, layer) in magnificationTextLayers {
                layer.foregroundColor = (mag == loupeMagnification) ? activeColor : inactiveColor
            }
            CATransaction.commit()

            if animated {
                let anim = CASpringAnimation(keyPath: "transform.rotation.z")
                anim.damping = 18.0
                anim.stiffness = 380.0
                anim.mass = 0.7
                anim.duration = anim.settlingDuration
                if let current = ring.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat {
                    anim.fromValue = current
                }
                anim.toValue = targetAngle
                ring.add(anim, forKey: "blixBezelDetent")
            } else {
                ring.removeAnimation(forKey: "blixBezelDetent")
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ring.transform = CATransform3DMakeRotation(targetAngle, 0, 0, 1)
            CATransaction.commit()
        }

        func updateBezelLayerPosition(in view: NSView) {
            guard let root = bezelRootLayer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }

            guard isLoupeActive, let pt = loupeDisplayPointInView, zoomScale <= 1.01 else {
                root.isHidden = true
                return
            }

            let scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
            if abs(root.contentsScale - scale) > 0.01 {
                root.contentsScale = scale
                for (_, layer) in magnificationTextLayers {
                    layer.contentsScale = scale
                }
            }
            root.position = pt
            root.isHidden = false
        }

        // MARK: - Asynchronous GPU Texture Upload (sRGB + Hardware Mipmaps)

        func updateImageIfNeeded(photoURL: URL, image: NSImage, view: MTKView) {
            let imgID = ObjectIdentifier(image)
            let photoChanged = (currentPhotoURL != photoURL)
            if !photoChanged && uploadedImageID == imgID {
                if activeTransition?.awaitingIncomingTexture == true, texture != nil {
                    activeTransition?.awaitingIncomingTexture = false
                    activeTransition?.startTime = CACurrentMediaTime()
                    updatePauseState(in: view)
                    view.setNeedsDisplay(view.bounds)
                }
                return
            }

            currentPhotoURL = photoURL
            uploadedImageID = imgID
            uploadTask?.cancel()

            if photoChanged {
                zoomScale = 1.0
                panOffset = .zero
                lastSyncedWasZoomed = false
                if activeTransition != nil {
                    // Preserve outgoingTexture 100% opaquely while incoming texture uploads asynchronously
                    texture = nil
                } else {
                    // Keep previous texture displayed until the new texture finishes uploading (zero blank #0A0A0A flash on rapid browse)
                    outgoingTexture = nil
                }
            }

            guard let engine = renderEngine,
                  let queue = uploadQueue,
                  let ciContext = uploadCIContext,
                  let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return
            }

            let targetURL = photoURL
            let targetID = imgID
            let device = engine.device
            uploadTask = Task.detached(priority: .userInitiated) {
                guard let uploaded = Self.uploadCGImageToTexture(
                    cgImage: cgImage,
                    device: device,
                    commandQueue: queue,
                    ciContext: ciContext
                ) else {
                    return
                }
                if Task.isCancelled { return }
                await MainActor.run { [weak self] in
                    guard let self,
                          self.currentPhotoURL == targetURL,
                          self.uploadedImageID == targetID else {
                        return
                    }
                    self.texture = uploaded
                    if self.activeTransition?.awaitingIncomingTexture == true {
                        self.activeTransition?.awaitingIncomingTexture = false
                        self.activeTransition?.startTime = CACurrentMediaTime()
                    }
                    if let v = self.hostView {
                        self.clampPan(in: v)
                        self.updatePauseState(in: v)
                        v.setNeedsDisplay(v.bounds)
                    }
                }
            }
        }

        nonisolated private static func uploadCGImageToTexture(
            cgImage: CGImage,
            device: MTLDevice,
            commandQueue: MTLCommandQueue,
            ciContext: CIContext
        ) -> MTLTexture? {
            let maxDim = RenderEngine.maxTextureDimension(for: device)
            var ci = CIImage(cgImage: cgImage)
            var outW = cgImage.width
            var outH = cgImage.height
            guard outW > 0, outH > 0 else { return nil }

            if outW > maxDim || outH > maxDim {
                let scale = CGFloat(maxDim) / CGFloat(max(outW, outH))
                ci = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let ext = ci.extent
                ci = ci.transformed(by: CGAffineTransform(translationX: -ext.origin.x, y: -ext.origin.y))
                outW = min(maxDim, max(1, Int(floor(ext.width))))
                outH = min(maxDim, max(1, Int(floor(ext.height))))
            }

            ci = ci.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -CGFloat(outH)))

            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: outW,
                height: outH,
                mipmapped: true
            )
            desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
            desc.storageMode = .private

            guard let tex = device.makeTexture(descriptor: desc),
                  let srgb = CGColorSpace(name: CGColorSpace.sRGB),
                  let cmdBuf = commandQueue.makeCommandBuffer() else {
                return nil
            }

            ciContext.render(
                ci,
                to: tex,
                commandBuffer: cmdBuf,
                bounds: CGRect(x: 0, y: 0, width: outW, height: outH),
                colorSpace: srgb
            )
            if let blit = cmdBuf.makeBlitCommandEncoder() {
                blit.generateMipmaps(for: tex)
                blit.endEncoding()
            }
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
            return tex
        }

        // MARK: - 120fps Gesture Handling (Pure GPU, Zero SwiftUI Diffs)

        private func fittedPhotoSize(for tex: MTLTexture?, in view: NSView) -> CGSize {
            let boundsW = max(1.0, view.bounds.width)
            let boundsH = max(1.0, view.bounds.height)
            guard let tex, tex.width > 0, tex.height > 0 else {
                return CGSize(width: max(1, boundsW - contentPadding * 2), height: max(1, boundsH - contentPadding * 2))
            }
            let availW = max(1.0, boundsW - contentPadding * 2)
            let availH = max(1.0, boundsH - contentPadding * 2)
            let texW = CGFloat(tex.width)
            let texH = CGFloat(tex.height)
            let scale = min(availW / texW, availH / texH)
            return CGSize(width: texW * scale, height: texH * scale)
        }

        func clampPan(in view: NSView) {
            guard zoomScale > 1.01 else {
                panOffset = .zero
                return
            }
            let boundsW = max(1.0, view.bounds.width)
            let boundsH = max(1.0, view.bounds.height)
            let fitted = fittedPhotoSize(for: texture, in: view)
            let maxPanX = max(0.0, (fitted.width * zoomScale - boundsW) * 0.5)
            let maxPanY = max(0.0, (fitted.height * zoomScale - boundsH) * 0.5)
            panOffset = CGSize(
                width: max(-maxPanX, min(maxPanX, panOffset.width)),
                height: max(-maxPanY, min(maxPanY, panOffset.height))
            )
        }

        private func syncZoomToViewModelIfNeeded(force: Bool) {
            let isZoomedNow = zoomScale > 1.01
            let crossedThreshold = (isZoomedNow != lastSyncedWasZoomed)
            let now = CFAbsoluteTimeGetCurrent()
            guard force || crossedThreshold || (now - lastZoomSyncTime) >= 0.05 else {
                return
            }
            lastZoomSyncTime = now
            let justStartedZooming = (!lastSyncedWasZoomed && isZoomedNow)
            lastSyncedWasZoomed = isZoomedNow
            onZoomSync?(zoomScale, justStartedZooming)
        }

        func applyZoom(factor: CGFloat, atViewPoint pt: CGPoint, in view: MTKView, forceSync: Bool) {
            let current = max(1.0, zoomScale)
            let next = max(1.0, min(12.0, current * factor))

            if next <= 1.01 {
                zoomScale = 1.0
                panOffset = .zero
            } else {
                activeTransition = nil
                outgoingTexture = nil
                let anchorX = pt.x - view.bounds.width * 0.5
                let anchorY = view.bounds.height * 0.5 - pt.y
                let ratio = next / current
                zoomScale = next
                panOffset = CGSize(
                    width: anchorX - (anchorX - panOffset.width) * ratio,
                    height: anchorY - (anchorY - panOffset.height) * ratio
                )
                clampPan(in: view)
            }

            updatePauseState(in: view)
            view.setNeedsDisplay(view.bounds)
            syncZoomToViewModelIfNeeded(force: forceSync)
        }

        func applyPan(delta: CGSize, in view: MTKView) {
            guard zoomScale > 1.01 else { return }
            panOffset = CGSize(
                width: panOffset.width + delta.width,
                height: panOffset.height + delta.height
            )
            clampPan(in: view)
            view.setNeedsDisplay(view.bounds)
        }

        func toggleDetailZoom(atViewPoint pt: CGPoint, in view: MTKView) {
            if zoomScale > 1.05 {
                zoomScale = 1.0
                panOffset = .zero
            } else {
                activeTransition = nil
                outgoingTexture = nil
                let target: CGFloat = 3.0
                let anchorX = pt.x - view.bounds.width * 0.5
                let anchorY = view.bounds.height * 0.5 - pt.y
                zoomScale = target
                panOffset = CGSize(
                    width: anchorX - anchorX * target,
                    height: anchorY - anchorY * target
                )
                clampPan(in: view)
            }
            updatePauseState(in: view)
            view.setNeedsDisplay(view.bounds)
            syncZoomToViewModelIfNeeded(force: true)
        }

        // MARK: - MTKViewDelegate

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            clampPan(in: view)
            updateBezelLayerPosition(in: view)
            view.setNeedsDisplay(view.bounds)
        }

        func draw(in view: MTKView) {
            let now = CACurrentMediaTime()

            // Advance 1–2 frame inertial loupe follow smoothly; auto-pauses when settled.
            if isLoupeActive, let target = loupeTargetPointInView {
                if reduceMotion || loupeDisplayPointInView == nil {
                    loupeDisplayPointInView = target
                    isLoupeAnimating = false
                } else if let current = loupeDisplayPointInView {
                    let dx = target.x - current.x
                    let dy = target.y - current.y
                    if hypot(dx, dy) < 0.25 {
                        loupeDisplayPointInView = target
                        isLoupeAnimating = false
                    } else {
                        let alpha: CGFloat = 0.44
                        loupeDisplayPointInView = CGPoint(
                            x: current.x + dx * alpha,
                            y: current.y + dy * alpha
                        )
                    }
                }
                updateBezelLayerPosition(in: view)
            } else {
                isLoupeAnimating = false
            }

            let frameState = evaluateTransition(now: now, in: view)
            updatePauseState(in: view)

            guard let engine = renderEngine,
                  let drawable = view.currentDrawable,
                  let passDesc = view.currentRenderPassDescriptor,
                  let cmdBuf = engine.commandQueue.makeCommandBuffer(),
                  let encoder = cmdBuf.makeRenderCommandEncoder(descriptor: passDesc) else {
                return
            }

            if let baseTex = frameState.texture {
                encodePhoto(
                    encoder: encoder,
                    engine: engine,
                    view: view,
                    tex: baseTex,
                    scaleMultiplier: frameState.scaleMultiplier,
                    offsetPt: frameState.offsetPt,
                    blurPt: frameState.blurPt,
                    shutter0: frameState.shutter0,
                    blendAlpha: nil
                )

                // Strictly nested inside `baseTex` so displayBlendPipeline NEVER blends over empty #0A0A0A clearColor
                if let overlayTex = frameState.overlayTexture, frameState.overlayOpacity > 0.001 {
                    encodePhoto(
                        encoder: encoder,
                        engine: engine,
                        view: view,
                        tex: overlayTex,
                        scaleMultiplier: 1.0,
                        offsetPt: frameState.overlayOffsetPt,
                        blurPt: 0.0,
                        shutter0: EvaluatedGPUFrame.neutralShutter,
                        blendAlpha: frameState.overlayOpacity
                    )
                }
            }

            encoder.endEncoding()
            cmdBuf.present(drawable)
            cmdBuf.commit()
        }

        private func encodePhoto(
            encoder: MTLRenderCommandEncoder,
            engine: RenderEngine,
            view: MTKView,
            tex: MTLTexture,
            scaleMultiplier: CGFloat,
            offsetPt: CGSize,
            blurPt: CGFloat,
            shutter0: SIMD4<Float>,
            blendAlpha: Float?
        ) {
            let boundsW = max(1.0, Float(view.bounds.width))
            let boundsH = max(1.0, Float(view.bounds.height))
            let viewW = max(1.0, Float(view.drawableSize.width))
            let viewH = max(1.0, Float(view.drawableSize.height))

            let fitted = fittedPhotoSize(for: tex, in: view)
            let effectiveScale = zoomScale * scaleMultiplier
            let zoomedW = Float(fitted.width * effectiveScale)
            let zoomedH = Float(fitted.height * effectiveScale)

            let scaleX = zoomedW / boundsW
            let scaleY = zoomedH / boundsH

            let maxOffX = max(0.0, scaleX - 1.0)
            let maxOffY = max(0.0, scaleY - 1.0)
            let rawNdcX = Float(panOffset.width * 2.0) / boundsW
            let rawNdcY = Float(-panOffset.height * 2.0) / boundsH
            let clampedNdcX = max(-maxOffX, min(maxOffX, rawNdcX))
            let clampedNdcY = max(-maxOffY, min(maxOffY, rawNdcY))

            let animNdcX = Float(offsetPt.width * 2.0) / boundsW
            let animNdcY = Float(-offsetPt.height * 2.0) / boundsH

            let vt = SIMD4<Float>(scaleX, scaleY, clampedNdcX + animNdcX, clampedNdcY + animNdcY)
            var dispUniforms = DisplayUniforms(viewTransform: vt)

            let backingX = viewW / boundsW
            let backingY = viewH / boundsH
            let loupeActiveNow = (blendAlpha == nil)
                && isLoupeActive
                && loupeDisplayPointInView != nil
                && zoomScale <= 1.01
                && activeTransition == nil
            let pt = loupeDisplayPointInView ?? .zero
            let centerPxX = Float(pt.x) * backingX
            let centerPxY = (boundsH - Float(pt.y)) * backingY
            let radiusPx = Float(loupeRadiusPt) * backingX
            let blurPx = max(0.0, Float(blurPt) * backingX)

            var fragUniforms = DisplayFragmentUniforms(
                flags: SIMD4<Float>(0.0, 0, 0, 0),
                viewTransform: vt,
                loupe0: SIMD4<Float>(centerPxX, centerPxY, radiusPx, Float(loupeMagnification.factor)),
                loupe1: SIMD4<Float>(loupeActiveNow ? 1.0 : 0.0, viewW, viewH, 0.0),
                transition0: SIMD4<Float>(1.0, blurPx, 0.0, 1.0),
                shutter0: shutter0
            )

            if let alpha = blendAlpha {
                encoder.setRenderPipelineState(engine.displayBlendPipeline)
                encoder.setBlendColor(red: alpha, green: alpha, blue: alpha, alpha: alpha)
            } else {
                encoder.setRenderPipelineState(engine.displayPipeline)
            }
            encoder.setVertexBytes(&dispUniforms, length: MemoryLayout<DisplayUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&fragUniforms, length: MemoryLayout<DisplayFragmentUniforms>.stride, index: 0)
            encoder.setFragmentTexture(tex, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }
}
