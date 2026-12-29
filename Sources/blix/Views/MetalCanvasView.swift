import SwiftUI
import MetalKit
import AppKit
import QuartzCore
import BlixCore

final class InteractiveMTKView: MTKView {
    var onMagnify: ((CGFloat) -> Void)?
    var onScrollZoom: ((CGFloat) -> Void)?
    var onPanDelta: ((CGSize) -> Void)?
    var onPanningChanged: ((Bool) -> Void)?
    var onDoubleClick: (() -> Void)?
    var onLoupeMove: ((CGPoint?) -> Void)?
    var onLoupeMagnificationStep: ((Bool) -> Void)?
    var onNavigatePhoto: ((Bool) -> Void)?
    var onStepFrame: ((Int, Bool) -> Void)?
    var onEndRapidBrowse: (() -> Void)?
    var onNavigateStock: ((Bool) -> Void)?
    var isInteractive: Bool = true
    var currentZoomScale: CGFloat = 1.0
    var isLoupeActive: Bool = false

    private var lastDragPoint: NSPoint?
    private var trackingArea: NSTrackingArea?
    private var scrollAccum: CGFloat = 0
    private var magnifyAccum: CGFloat = 0

    private static let extendedSRGBColorSpace = CGColorSpace(name: CGColorSpace.extendedSRGB)

    override var acceptsFirstResponder: Bool { true }

    func configureWideGamutSDRLayer() {
        if colorPixelFormat != .rgba16Float {
            colorPixelFormat = .rgba16Float
        }
        if let cs = Self.extendedSRGBColorSpace {
            if colorspace != cs {
                colorspace = cs
            }
            if let metalLayer = layer as? CAMetalLayer {
                if metalLayer.colorspace != cs {
                    metalLayer.colorspace = cs
                }
                if metalLayer.wantsExtendedDynamicRangeContent {
                    metalLayer.wantsExtendedDynamicRangeContent = false
                }
            }
        } else if let metalLayer = layer as? CAMetalLayer, metalLayer.wantsExtendedDynamicRangeContent {
            metalLayer.wantsExtendedDynamicRangeContent = false
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureWideGamutSDRLayer()
    }

    override func keyDown(with event: NSEvent) {
        guard isInteractive else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 123: // Left arrow
            if let onStepFrame {
                onStepFrame(-1, event.isARepeat)
            } else {
                onNavigatePhoto?(false)
            }
        case 124: // Right arrow
            if let onStepFrame {
                onStepFrame(1, event.isARepeat)
            } else {
                onNavigatePhoto?(true)
            }
        case 125: // Down arrow
            onNavigateStock?(true)
        case 126: // Up arrow
            onNavigateStock?(false)
        default:
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if isInteractive && (event.keyCode == 123 || event.keyCode == 124) {
            onEndRapidBrowse?()
            return
        }
        super.keyUp(with: event)
    }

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
        guard isInteractive, isLoupeActive else { return }
        let pt = convert(event.locationInWindow, from: nil)
        onLoupeMove?(pt)
    }

    override func mouseMoved(with event: NSEvent) {
        guard isInteractive, isLoupeActive else { return }
        let pt = convert(event.locationInWindow, from: nil)
        onLoupeMove?(pt)
    }

    override func mouseExited(with event: NSEvent) {
        onLoupeMove?(nil)
    }

    override func magnify(with event: NSEvent) {
        guard isInteractive else { return }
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
        onMagnify?(1.0 + event.magnification)
    }

    override func scrollWheel(with event: NSEvent) {
        guard isInteractive else { return }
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
        let mods = event.modifierFlags
        if mods.contains(.command) || mods.contains(.option) {
            let delta = event.scrollingDeltaY
            if abs(delta) > 0.01 {
                let factor = 1.0 + (delta * 0.015)
                onScrollZoom?(max(0.5, min(1.5, factor)))
            }
        } else if currentZoomScale > 1.01 {
            onPanDelta?(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isInteractive else {
            super.mouseDown(with: event)
            return
        }
        if event.clickCount == 2 {
            onDoubleClick?()
            lastDragPoint = nil
            onPanningChanged?(false)
        } else if currentZoomScale > 1.01 {
            lastDragPoint = convert(event.locationInWindow, from: nil)
            if !isLoupeActive {
                onPanningChanged?(true)
            }
        } else {
            lastDragPoint = nil
            onPanningChanged?(false)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isInteractive else {
            super.mouseDragged(with: event)
            return
        }
        if isLoupeActive {
            let pt = convert(event.locationInWindow, from: nil)
            onLoupeMove?(pt)
        }
        guard currentZoomScale > 1.01, let prev = lastDragPoint else {
            if !isLoupeActive {
                super.mouseDragged(with: event)
            }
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
            onPanningChanged?(false)
        }
    }
}

struct MetalCanvasView: View {
    let texture: MTLTexture?
    let renderEngine: RenderEngine?
    let isLinearSource: Bool
    var useWideGamutP3: Bool = false
    var showShadowClipping: Bool = false
    var showHighlightClipping: Bool = false
    var clippingThresholds: ClippingThresholds = .standard
    @Binding var zoomScale: CGFloat
    @Binding var panOffset: CGSize
    let isInteractive: Bool
    let isLoupeActive: Bool
    let loupeMagnification: LoupeMagnification
    let onLoupeMagnificationStep: (Bool) -> Void
    var onNavigatePhoto: ((Bool) -> Void)? = nil
    var onNavigateStock: ((Bool) -> Void)? = nil
    let renderVersion: Int
    var frameSwitchEvent: FrameSwitchEvent? = nil
    var onStepFrame: ((Int, Bool) -> Void)? = nil
    var onEndRapidBrowse: (() -> Void)? = nil
    var isScrubPreviewActive: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPanning = false

    init(
        texture: MTLTexture?,
        renderEngine: RenderEngine?,
        isLinearSource: Bool,
        useWideGamutP3: Bool = false,
        showShadowClipping: Bool = false,
        showHighlightClipping: Bool = false,
        clippingThresholds: ClippingThresholds = .standard,
        zoomScale: Binding<CGFloat>,
        panOffset: Binding<CGSize>,
        isInteractive: Bool,
        isLoupeActive: Bool,
        loupeMagnification: LoupeMagnification,
        onLoupeMagnificationStep: @escaping (Bool) -> Void,
        onNavigatePhoto: ((Bool) -> Void)? = nil,
        onNavigateStock: ((Bool) -> Void)? = nil,
        renderVersion: Int,
        frameSwitchEvent: FrameSwitchEvent? = nil,
        onStepFrame: ((Int, Bool) -> Void)? = nil,
        onEndRapidBrowse: (() -> Void)? = nil,
        isScrubPreviewActive: Bool = false
    ) {
        self.texture = texture
        self.renderEngine = renderEngine
        self.isLinearSource = isLinearSource
        self.useWideGamutP3 = useWideGamutP3
        self.showShadowClipping = showShadowClipping
        self.showHighlightClipping = showHighlightClipping
        self.clippingThresholds = clippingThresholds
        self._zoomScale = zoomScale
        self._panOffset = panOffset
        self.isInteractive = isInteractive
        self.isLoupeActive = isLoupeActive
        self.loupeMagnification = loupeMagnification
        self.onLoupeMagnificationStep = onLoupeMagnificationStep
        self.onNavigatePhoto = onNavigatePhoto
        self.onNavigateStock = onNavigateStock
        self.renderVersion = renderVersion
        self.frameSwitchEvent = frameSwitchEvent
        self.onStepFrame = onStepFrame
        self.onEndRapidBrowse = onEndRapidBrowse
        self.isScrubPreviewActive = isScrubPreviewActive
    }

    private var shouldOverrideCursor: Bool {
        isInteractive && !isScrubPreviewActive && (isLoupeActive || zoomScale > 1.01)
    }

    private var contextualCursor: NSCursor {
        if isLoupeActive {
            return .crosshair
        }
        return isPanning ? .closedHand : .openHand
    }

    var body: some View {
        MetalCanvasRepresentable(
            texture: texture,
            renderEngine: renderEngine,
            isLinearSource: isLinearSource,
            useWideGamutP3: useWideGamutP3,
            showShadowClipping: showShadowClipping,
            showHighlightClipping: showHighlightClipping,
            clippingThresholds: clippingThresholds,
            zoomScale: $zoomScale,
            panOffset: $panOffset,
            isInteractive: isInteractive,
            isLoupeActive: isLoupeActive,
            loupeMagnification: loupeMagnification,
            onLoupeMagnificationStep: onLoupeMagnificationStep,
            onNavigatePhoto: onNavigatePhoto,
            onStepFrame: onStepFrame,
            onEndRapidBrowse: onEndRapidBrowse,
            onNavigateStock: onNavigateStock,
            onPanningChanged: { panning in
                if isPanning != panning {
                    isPanning = panning
                }
            },
            renderVersion: renderVersion,
            frameSwitchEvent: frameSwitchEvent,
            isScrubPreviewActive: isScrubPreviewActive,
            reduceMotion: reduceMotion
        )
        .blixCursor(contextualCursor, isEnabled: shouldOverrideCursor)
        .onChange(of: zoomScale) { _, newZoom in
            if newZoom <= 1.01 && isPanning {
                isPanning = false
            }
        }
        .onChange(of: isInteractive) { _, interactive in
            if !interactive && isPanning {
                isPanning = false
            }
        }
        .onChange(of: isLoupeActive) { _, loupe in
            if loupe && isPanning {
                isPanning = false
            }
        }
        .onChange(of: isScrubPreviewActive) { _, active in
            if active && isPanning {
                isPanning = false
            }
        }
    }
}

private struct MetalCanvasRepresentable: NSViewRepresentable {
    let texture: MTLTexture?
    let renderEngine: RenderEngine?
    let isLinearSource: Bool
    var useWideGamutP3: Bool = false
    var showShadowClipping: Bool = false
    var showHighlightClipping: Bool = false
    var clippingThresholds: ClippingThresholds = .standard
    @Binding var zoomScale: CGFloat
    @Binding var panOffset: CGSize
    let isInteractive: Bool
    let isLoupeActive: Bool
    let loupeMagnification: LoupeMagnification
    let onLoupeMagnificationStep: (Bool) -> Void
    var onNavigatePhoto: ((Bool) -> Void)? = nil
    var onStepFrame: ((Int, Bool) -> Void)? = nil
    var onEndRapidBrowse: (() -> Void)? = nil
    var onNavigateStock: ((Bool) -> Void)? = nil
    var onPanningChanged: ((Bool) -> Void)? = nil
    let renderVersion: Int
    let frameSwitchEvent: FrameSwitchEvent?
    let isScrubPreviewActive: Bool
    let reduceMotion: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(renderEngine: renderEngine)
    }

    func makeNSView(context: Context) -> InteractiveMTKView {
        let mtkView = InteractiveMTKView()
        mtkView.wantsLayer = true
        mtkView.device = renderEngine?.device
        mtkView.colorPixelFormat = .rgba16Float
        mtkView.colorspace = CGColorSpace(name: CGColorSpace.extendedSRGB)
        mtkView.framebufferOnly = false
        mtkView.enableSetNeedsDisplay = true
        mtkView.isPaused = true
        mtkView.preferredFramesPerSecond = 120
        mtkView.clearColor = MTLClearColor(red: 0.0392, green: 0.0392, blue: 0.0392, alpha: 1.0)
        (mtkView.layer as? CAMetalLayer)?.wantsExtendedDynamicRangeContent = false
        mtkView.configureWideGamutSDRLayer()
        mtkView.delegate = context.coordinator

        let coord = context.coordinator
        coord.attachBezelLayers(to: mtkView)

        mtkView.onLoupeMove = { [weak coord, weak mtkView] pt in
            guard let coord, let v = mtkView else { return }
            coord.setLoupeTargetPoint(pt, in: v)
        }

        mtkView.onLoupeMagnificationStep = { up in
            onLoupeMagnificationStep(up)
        }

        mtkView.onNavigatePhoto = { next in
            onNavigatePhoto?(next)
        }

        mtkView.onStepFrame = { direction, isRepeat in
            onStepFrame?(direction, isRepeat)
        }

        mtkView.onEndRapidBrowse = {
            onEndRapidBrowse?()
        }

        mtkView.onNavigateStock = { next in
            onNavigateStock?(next)
        }

        mtkView.onPanningChanged = { panning in
            onPanningChanged?(panning)
        }

        mtkView.onMagnify = { [weak mtkView] factor in
            guard mtkView != nil else { return }
            let next = max(1.0, min(12.0, zoomScale * factor))
            if next <= 1.01 {
                zoomScale = 1.0
                panOffset = .zero
            } else {
                zoomScale = next
            }
        }

        mtkView.onScrollZoom = { factor in
            let next = max(1.0, min(12.0, zoomScale * factor))
            if next <= 1.01 {
                zoomScale = 1.0
                panOffset = .zero
            } else {
                zoomScale = next
            }
        }

        mtkView.onPanDelta = { delta in
            panOffset = CGSize(
                width: panOffset.width + delta.width,
                height: panOffset.height + delta.height
            )
        }

        mtkView.onDoubleClick = {
            if zoomScale > 1.05 {
                zoomScale = 1.0
                panOffset = .zero
            } else {
                zoomScale = 3.0
                panOffset = .zero
            }
        }

        return mtkView
    }

    func updateNSView(_ nsView: InteractiveMTKView, context: Context) {
        nsView.configureWideGamutSDRLayer()
        let effectiveLoupeActive = isLoupeActive && isInteractive && !isScrubPreviewActive
        let coord = context.coordinator
        let textureID = texture.map(ObjectIdentifier.init)
        let scrubEnded = coord.lastIsScrubPreviewActive && !isScrubPreviewActive
        let displayChanged = coord.lastRenderVersion != renderVersion
            || coord.lastTextureID != textureID
            || coord.lastIsLinearSource != isLinearSource
            || coord.lastUseWideGamutP3 != useWideGamutP3
            || coord.lastShowShadowClipping != showShadowClipping
            || coord.lastShowHighlightClipping != showHighlightClipping
            || coord.lastClippingThresholds != clippingThresholds
            || coord.lastZoomScale != zoomScale
            || coord.lastPanOffset != panOffset
            || coord.lastIsLoupeActive != effectiveLoupeActive
            || coord.lastLoupeMagnification != loupeMagnification

        nsView.isInteractive = isInteractive
        nsView.currentZoomScale = zoomScale
        nsView.isLoupeActive = effectiveLoupeActive
        nsView.onNavigatePhoto = onNavigatePhoto
        nsView.onStepFrame = onStepFrame
        nsView.onEndRapidBrowse = onEndRapidBrowse
        nsView.onNavigateStock = onNavigateStock
        nsView.onPanningChanged = { panning in
            onPanningChanged?(panning)
        }

        let loupeActivationChanged = (coord.isLoupeActive != effectiveLoupeActive)
        let loupeMagChanged = (coord.loupeMagnification != loupeMagnification)

        coord.reduceMotion = reduceMotion
        coord.isScrubPreviewActive = isScrubPreviewActive
        coord.texture = texture
        coord.isLinearSource = isLinearSource
        coord.useWideGamutP3 = useWideGamutP3
        coord.showShadowClipping = showShadowClipping
        coord.showHighlightClipping = showHighlightClipping
        coord.clippingThresholds = clippingThresholds
        coord.zoomScale = zoomScale
        coord.panOffset = panOffset
        coord.isLoupeActive = effectiveLoupeActive
        coord.loupeMagnification = loupeMagnification

        if loupeActivationChanged {
            if !effectiveLoupeActive {
                coord.clearLoupeTracking(in: nsView)
            } else if let win = nsView.window {
                let winPt = win.mouseLocationOutsideOfEventStream
                let viewPt = nsView.convert(winPt, from: nil)
                if nsView.bounds.contains(viewPt) {
                    coord.snapLoupePoint(viewPt, in: nsView)
                }
            }
        } else if !effectiveLoupeActive && (coord.loupeTargetPointInView != nil || coord.loupeDisplayPointInView != nil) {
            coord.clearLoupeTracking(in: nsView)
        }

        if loupeMagChanged {
            coord.updateBezelRotation(animated: !reduceMotion)
        }

        let lampTriggeredRedraw = coord.handleFrameSwitch(
            frameSwitchEvent,
            reduceMotion: reduceMotion,
            in: nsView
        )

        coord.lastIsScrubPreviewActive = isScrubPreviewActive

        if displayChanged {
            coord.lastRenderVersion = renderVersion
            coord.lastTextureID = textureID
            coord.lastIsLinearSource = isLinearSource
            coord.lastUseWideGamutP3 = useWideGamutP3
            coord.lastShowShadowClipping = showShadowClipping
            coord.lastShowHighlightClipping = showHighlightClipping
            coord.lastClippingThresholds = clippingThresholds
            coord.lastZoomScale = zoomScale
            coord.lastPanOffset = panOffset
            coord.lastIsLoupeActive = effectiveLoupeActive
            coord.lastLoupeMagnification = loupeMagnification
            coord.updateBezelLayerPosition(in: nsView)
        }

        if !isScrubPreviewActive && (displayChanged || lampTriggeredRedraw || scrubEnded) {
            nsView.setNeedsDisplay(nsView.bounds)
        }
    }

    static func dismantleNSView(_ nsView: InteractiveMTKView, coordinator: Coordinator) {
        coordinator.cancelLampAnimation(in: nsView)
        coordinator.clearLoupeTracking(in: nsView)
        nsView.isPaused = true
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        private enum LampAnimationMode {
            case idle
            case fullEnlargerLamp  // Phase 1: 60ms ruby safelight dark-field; Phase 2: 150ms bulb warm-up
            case reducedFadeIn     // Reduce Motion: 100ms brightness fade-in (0.85 -> 1.0, zero red flash)
        }

        let renderEngine: RenderEngine?
        var reduceMotion: Bool = false
        var isScrubPreviewActive: Bool = false
        var texture: MTLTexture?
        var isLinearSource: Bool = false
        var useWideGamutP3: Bool = false
        var showShadowClipping: Bool = false
        var showHighlightClipping: Bool = false
        var clippingThresholds: ClippingThresholds = .standard
        var zoomScale: CGFloat = 1.0
        var panOffset: CGSize = .zero
        var isLoupeActive: Bool = false
        var loupeMagnification: LoupeMagnification = .x4
        var loupeTargetPointInView: CGPoint?
        var loupeDisplayPointInView: CGPoint?

        var lastRenderVersion: Int = -1
        var lastTextureID: ObjectIdentifier?
        var lastIsLinearSource: Bool = false
        var lastUseWideGamutP3: Bool = false
        var lastShowShadowClipping: Bool = false
        var lastShowHighlightClipping: Bool = false
        var lastClippingThresholds: ClippingThresholds = .standard
        var lastZoomScale: CGFloat = 1.0
        var lastPanOffset: CGSize = .zero
        var lastIsLoupeActive: Bool = false
        var lastLoupeMagnification: LoupeMagnification = .x4
        var lastIsScrubPreviewActive: Bool = false

        private var hasInitializedFrameSwitch: Bool = false
        private var lastProcessedFrameSwitchID: UUID? = nil
        private var lampMode: LampAnimationMode = .idle
        private var lampStartTime: CFTimeInterval = 0
        private var isLoupeAnimating: Bool = false

        private static let neutralTransition = SIMD4<Float>(1.0, 0.0, 0.0, 1.0)
        private static let safelightFadeDuration: CFTimeInterval = 0.05
        private static let reducedFadeDuration: CFTimeInterval = 0.10

        private let loupeRadiusPt: CGFloat = 118.0
        private let bezelWidthPt: CGFloat = 16.0
        private var bezelRootLayer: CALayer?
        private var bezelRotatingRingLayer: CALayer?
        private var magnificationTextLayers: [LoupeMagnification: CATextLayer] = [:]

        init(renderEngine: RenderEngine?) {
            self.renderEngine = renderEngine
        }

        private func updatePauseState(in view: MTKView) {
            let needsFrames = !isScrubPreviewActive && ((lampMode != .idle) || isLoupeAnimating)
            if view.isPaused == needsFrames {
                view.isPaused = !needsFrames
            }
        }

        /// Handles Darkroom Enlarger Lamp transitions (`enlargerLamp`, §3.5 ④).
        /// Returns `true` if a redraw should be scheduled immediately.
        func handleFrameSwitch(
            _ event: FrameSwitchEvent?,
            reduceMotion: Bool,
            in view: MTKView
        ) -> Bool {
            if !hasInitializedFrameSwitch {
                hasInitializedFrameSwitch = true
                lastProcessedFrameSwitchID = event?.id
                if isScrubPreviewActive {
                    cancelLampAnimation(in: view)
                }
                return false
            }

            if isScrubPreviewActive {
                if let event {
                    lastProcessedFrameSwitchID = event.id
                }
                cancelLampAnimation(in: view)
                return false
            }

            guard let event, event.id != lastProcessedFrameSwitchID else {
                return false
            }
            lastProcessedFrameSwitchID = event.id

            switch event.kind {
            case .rapid, .instant:
                let wasAnimating = (lampMode != .idle)
                cancelLampAnimation(in: view)
                return wasAnimating

            case .step, .tweezers, .cullPick, .cullReject:
                startLampAnimation(reduceMotion: reduceMotion, in: view)
                return true
            }
        }

        private func startLampAnimation(reduceMotion: Bool, in view: MTKView) {
            lampMode = reduceMotion ? .reducedFadeIn : .fullEnlargerLamp
            lampStartTime = CACurrentMediaTime()
            updatePauseState(in: view)
        }

        func cancelLampAnimation(in view: MTKView) {
            lampMode = .idle
            lampStartTime = 0
            updatePauseState(in: view)
        }

        /// Evaluates `DisplayFragmentUniforms.transition0` (`brightness, blurPx, safelightRed, photoOpacity`)
        /// for the current frame time.
        private func evaluateLampTransition(at now: CFTimeInterval) -> SIMD4<Float> {
            switch lampMode {
            case .idle:
                return Self.neutralTransition

            case .reducedFadeIn:
                let elapsed = max(0.0, now - lampStartTime)
                if elapsed >= Self.reducedFadeDuration {
                    lampMode = .idle
                    return Self.neutralTransition
                }
                let u = Float(elapsed / Self.reducedFadeDuration)
                let smooth = u * u * (3.0 - 2.0 * u)
                let brightness: Float = 0.85 + 0.15 * smooth
                return SIMD4<Float>(brightness, 0.0, 0.0, 1.0)

            case .fullEnlargerLamp:
                let darkDur = BlixMotion.enlargerLampDarkDuration   // 60ms
                let warmDur = BlixMotion.enlargerLampWarmDuration   // 150ms
                let totalDur = darkDur + warmDur                    // 210ms
                let elapsed = max(0.0, now - lampStartTime)

                if elapsed >= totalDur {
                    lampMode = .idle
                    return Self.neutralTransition
                }

                if elapsed < darkDur {
                    // Phase 1 (0–60ms): ruby safelight dark-field (brightness 1.0 -> 0.25, safelightRed 0.0 -> 0.68)
                    let u = Float(elapsed / max(0.001, darkDur))
                    let smooth = u * u * (3.0 - 2.0 * u)
                    let brightness: Float = 1.0 - 0.75 * smooth
                    let safelightRed: Float = 0.68 * smooth
                    return SIMD4<Float>(brightness, 0.0, safelightRed, 1.0)
                } else {
                    // Phase 2 (60–210ms): enlarger bulb warm-up (safelightRed 0.68 -> 0 over ~50ms, brightness 0.85 -> 1.0 ease-out)
                    let tWarm = elapsed - darkDur
                    let uWarm = Float(min(1.0, tWarm / max(0.001, warmDur)))
                    let invWarm = 1.0 - uWarm
                    let easeOutWarm = 1.0 - invWarm * invWarm * invWarm
                    let brightness: Float = 0.85 + 0.15 * easeOutWarm

                    let uRed = Float(min(1.0, tWarm / Self.safelightFadeDuration))
                    let invRed = 1.0 - uRed
                    let easeOutRed = 1.0 - invRed * invRed
                    let safelightRed: Float = 0.68 * (1.0 - easeOutRed)

                    return SIMD4<Float>(brightness, 0.0, safelightRed, 1.0)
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

        // MARK: - Machined Anodized Loupe Bezel & Rotating 2× / 4× / 8× Engraving (Matches Light Table)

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

            let innerRect = CGRect(
                x: bezelWidthPt + 0.5,
                y: bezelWidthPt + 0.5,
                width: lensDiameter - 1.0,
                height: lensDiameter - 1.0
            )

            // Subtle optical red/cyan chromatic aberration rim along the inner glass edge
            let redRim = CAShapeLayer()
            redRim.frame = root.bounds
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

            // Matte anodized metal barrel ring (#1A1A1A)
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

            // Crisp outer & inner metallic rim highlights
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

            // Rotating bezel ring: radial knurl ticks + Courier-Bold 2× / 4× / 8× engraving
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

            // Fixed registration tick mark pointing at the active magnification stop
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

            guard isLoupeActive, let pt = loupeDisplayPointInView else {
                root.isHidden = true
                return
            }

            let scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
            if abs(root.contentsScale - scale) > 0.01 {
                root.contentsScale = scale
                root.sublayers?.forEach { sub in
                    sub.contentsScale = scale
                    sub.sublayers?.forEach { $0.contentsScale = scale }
                }
            }
            root.position = pt
            root.isHidden = false
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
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

            let transition0 = evaluateLampTransition(at: now)

            guard let engine = renderEngine,
                  let drawable = view.currentDrawable,
                  let passDesc = view.currentRenderPassDescriptor,
                  let cmdBuf = engine.commandQueue.makeCommandBuffer(),
                  let encoder = cmdBuf.makeRenderCommandEncoder(descriptor: passDesc) else {
                updatePauseState(in: view)
                return
            }

            if let tex = texture {
                let viewW = max(1.0, Float(view.drawableSize.width))
                let viewH = max(1.0, Float(view.drawableSize.height))
                let texW = Float(tex.width)
                let texH = Float(tex.height)

                let viewAspect = viewW / viewH
                let texAspect = texW / texH

                var scaleX: Float = 1.0
                var scaleY: Float = 1.0
                if texAspect > viewAspect {
                    scaleY = viewAspect / texAspect
                } else {
                    scaleX = texAspect / viewAspect
                }
                scaleX *= Float(zoomScale)
                scaleY *= Float(zoomScale)

                let boundsW = max(1.0, Float(view.bounds.width))
                let boundsH = max(1.0, Float(view.bounds.height))
                let rawNdcX = Float(panOffset.width * 2.0) / boundsW
                let rawNdcY = Float(-panOffset.height * 2.0) / boundsH

                let maxOffX = max(0.0, scaleX - 1.0)
                let maxOffY = max(0.0, scaleY - 1.0)
                let clampedNdcX = max(-maxOffX, min(maxOffX, rawNdcX))
                let clampedNdcY = max(-maxOffY, min(maxOffY, rawNdcY))

                let vt = SIMD4<Float>(scaleX, scaleY, clampedNdcX, clampedNdcY)
                var dispUniforms = DisplayUniforms(viewTransform: vt)

                let backingX = viewW / boundsW
                let backingY = viewH / boundsH
                let loupeActiveNow = isLoupeActive && loupeDisplayPointInView != nil
                let pt = loupeDisplayPointInView ?? .zero
                // NSView y is bottom-up; Metal fragment in.position.y is top-down
                let centerPxX = Float(pt.x) * backingX
                let centerPxY = (boundsH - Float(pt.y)) * backingY
                let radiusPx = Float(loupeRadiusPt) * backingX

                let shT = clippingThresholds.shadow
                let hiT = clippingThresholds.highlight
                var fragUniforms = DisplayFragmentUniforms(
                    flags: SIMD4<Float>(
                        isLinearSource ? 1.0 : 0.0,
                        useWideGamutP3 ? 1.0 : 0.0,
                        showShadowClipping ? 1.0 : 0.0,
                        showHighlightClipping ? 1.0 : 0.0
                    ),
                    viewTransform: vt,
                    loupe0: SIMD4<Float>(centerPxX, centerPxY, radiusPx, Float(loupeMagnification.factor)),
                    loupe1: SIMD4<Float>(loupeActiveNow ? 1.0 : 0.0, viewW, viewH, 0),
                    shadowThresholds: SIMD4<Float>(shT.x, shT.y, shT.z, 0),
                    highlightThresholds: SIMD4<Float>(hiT.x, hiT.y, hiT.z, 0),
                    transition0: transition0
                )

                encoder.setRenderPipelineState(engine.wideGamutDisplayPipeline)
                encoder.setVertexBytes(&dispUniforms, length: MemoryLayout<DisplayUniforms>.stride, index: 0)
                encoder.setFragmentTexture(tex, index: 0)
                encoder.setFragmentBytes(&fragUniforms, length: MemoryLayout<DisplayFragmentUniforms>.stride, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }

            encoder.endEncoding()
            cmdBuf.present(drawable)
            cmdBuf.commit()

            updatePauseState(in: view)
        }
    }
}
