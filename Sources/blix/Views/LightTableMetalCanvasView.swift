import SwiftUI
import MetalKit
import CoreImage
import AppKit
import QuartzCore
import BlixCore

/// Hardware-accelerated 120fps Metal canvas for the unlit Light Table view (`!isLightTableLit`).
/// Uploads each preview `CGImage` once (color-converted to sRGB with full mipmap chains off the main thread)
/// and executes all pinch-zoom, two-finger/drag panning, double-click zoom, and Optical Loupe rendering
/// purely on the GPU with zero per-frame SwiftUI re-renders or CPU cropping.
final class InteractiveLightTableMTKView: MTKView {
    var onMagnify: ((CGFloat, CGPoint, NSEvent.Phase) -> Void)?
    var onScrollZoom: ((CGFloat, CGPoint) -> Void)?
    var onPanDelta: ((CGSize) -> Void)?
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
        } else if isZoomedCheck?() == true {
            lastDragPoint = pt
        } else {
            lastDragPoint = nil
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
        lastDragPoint = nil
    }
}

struct LightTableMetalCanvasView: NSViewRepresentable {
    let photoURL: URL
    let image: NSImage
    let renderEngine: RenderEngine?
    let contentPadding: CGFloat
    let isLoupeActive: Bool
    let loupeMagnification: LoupeMagnification
    let isManualZoomEnabled: Bool
    let externalZoomScale: CGFloat
    let zoomCommandToken: Int
    let onZoomSync: (CGFloat, Bool) -> Void
    let onLoupeMagnificationStep: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(renderEngine: renderEngine, contentPadding: contentPadding)
    }

    func makeNSView(context: Context) -> InteractiveLightTableMTKView {
        let mtkView = InteractiveLightTableMTKView()
        mtkView.device = renderEngine?.device
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        mtkView.framebufferOnly = false
        mtkView.enableSetNeedsDisplay = true
        mtkView.isPaused = true
        mtkView.clearColor = MTLClearColor(red: 0.043, green: 0.043, blue: 0.047, alpha: 1.0)
        mtkView.wantsLayer = true
        mtkView.delegate = context.coordinator

        let coord = context.coordinator
        coord.hostView = mtkView
        coord.attachBadgeLayer(to: mtkView)

        mtkView.isZoomedCheck = { [weak coord] in
            (coord?.zoomScale ?? 1.0) > 1.01
        }

        mtkView.onLoupeMove = { [weak coord, weak mtkView] pt in
            guard let coord, let view = mtkView else { return }
            coord.loupePointInView = pt
            coord.updateBadgeLayer(in: view)
            view.setNeedsDisplay(view.bounds)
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
        coord.onZoomSync = onZoomSync
        coord.onLoupeMagnificationStep = onLoupeMagnificationStep

        let effectiveManualZoom = isManualZoomEnabled && !isLoupeActive
        nsView.isManualZoomEnabled = effectiveManualZoom
        nsView.isLoupeActive = isLoupeActive

        var needsRedraw = false

        if coord.isLoupeActive != isLoupeActive {
            coord.isLoupeActive = isLoupeActive
            if !isLoupeActive {
                coord.loupePointInView = nil
            } else if let win = nsView.window {
                let winPt = win.mouseLocationOutsideOfEventStream
                let viewPt = nsView.convert(winPt, from: nil)
                if nsView.bounds.contains(viewPt) {
                    coord.loupePointInView = viewPt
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

        coord.updateImageIfNeeded(photoURL: photoURL, image: image, view: nsView)

        if needsRedraw {
            coord.updateBadgeLayer(in: nsView)
            nsView.setNeedsDisplay(nsView.bounds)
        }
    }

    static func dismantleNSView(_ nsView: InteractiveLightTableMTKView, coordinator: Coordinator) {
        coordinator.cancelUpload()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        let renderEngine: RenderEngine?
        weak var hostView: InteractiveLightTableMTKView?
        var contentPadding: CGFloat

        var texture: MTLTexture?
        var zoomScale: CGFloat = 1.0
        var panOffset: CGSize = .zero
        var isLoupeActive: Bool = false
        var loupeMagnification: LoupeMagnification = .x4
        var loupePointInView: CGPoint?
        var lastZoomCommandToken: Int = -1
        var onZoomSync: ((CGFloat, Bool) -> Void)?
        var onLoupeMagnificationStep: ((Bool) -> Void)?

        private let uploadQueue: MTLCommandQueue?
        private let uploadCIContext: CIContext?
        private var currentPhotoURL: URL?
        private var uploadedImageID: ObjectIdentifier?
        private var uploadTask: Task<Void, Never>?
        private var lastZoomSyncTime: CFAbsoluteTime = 0
        private var lastSyncedWasZoomed: Bool = false

        private let loupeRadiusPt: CGFloat = 118.0
        private var badgeLayer: CATextLayer?

        init(renderEngine: RenderEngine?, contentPadding: CGFloat) {
            self.renderEngine = renderEngine
            self.contentPadding = contentPadding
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

        func attachBadgeLayer(to view: NSView) {
            let textLayer = CATextLayer()
            textLayer.alignmentMode = .center
            textLayer.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
            textLayer.fontSize = 10
            textLayer.foregroundColor = NSColor(red: 0.878, green: 0.588, blue: 0.259, alpha: 0.95).cgColor
            textLayer.backgroundColor = NSColor(red: 0.078, green: 0.078, blue: 0.090, alpha: 0.92).cgColor
            textLayer.cornerRadius = 7
            textLayer.borderWidth = 0.75
            textLayer.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
            textLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
            textLayer.isHidden = true
            view.layer?.addSublayer(textLayer)
            self.badgeLayer = textLayer
        }

        func updateBadgeLayer(in view: NSView) {
            guard let badge = badgeLayer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }

            guard isLoupeActive, let pt = loupePointInView else {
                badge.isHidden = true
                return
            }

            let scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
            badge.contentsScale = scale
            badge.string = loupeMagnification.label
            let w: CGFloat = 30
            let h: CGFloat = 15
            badge.frame = CGRect(
                x: pt.x - w * 0.5,
                y: pt.y - loupeRadiusPt - h * 0.35,
                width: w,
                height: h
            )
            badge.isHidden = false
        }

        // MARK: - Asynchronous GPU Texture Upload (sRGB + Hardware Mipmaps)

        func updateImageIfNeeded(photoURL: URL, image: NSImage, view: MTKView) {
            let imgID = ObjectIdentifier(image)
            let photoChanged = (currentPhotoURL != photoURL)
            if !photoChanged && uploadedImageID == imgID {
                return
            }

            currentPhotoURL = photoURL
            uploadedImageID = imgID
            uploadTask?.cancel()

            if photoChanged {
                zoomScale = 1.0
                panOffset = .zero
                lastSyncedWasZoomed = false
                texture = nil
                view.setNeedsDisplay(view.bounds)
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
                    if let v = self.hostView {
                        self.clampPan(in: v)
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

            // Flip Y so Metal texture row 0 matches top of photo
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

        private func fittedPhotoSize(in view: NSView) -> CGSize {
            let boundsW = max(1.0, view.bounds.width)
            let boundsH = max(1.0, view.bounds.height)
            guard let tex = texture, tex.width > 0, tex.height > 0 else {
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
            let fitted = fittedPhotoSize(in: view)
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
            view.setNeedsDisplay(view.bounds)
            syncZoomToViewModelIfNeeded(force: true)
        }

        // MARK: - MTKViewDelegate

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            clampPan(in: view)
            view.setNeedsDisplay(view.bounds)
        }

        func draw(in view: MTKView) {
            guard let engine = renderEngine,
                  let drawable = view.currentDrawable,
                  let passDesc = view.currentRenderPassDescriptor,
                  let cmdBuf = engine.commandQueue.makeCommandBuffer(),
                  let encoder = cmdBuf.makeRenderCommandEncoder(descriptor: passDesc) else {
                return
            }

            if let tex = texture {
                let boundsW = max(1.0, Float(view.bounds.width))
                let boundsH = max(1.0, Float(view.bounds.height))
                let viewW = max(1.0, Float(view.drawableSize.width))
                let viewH = max(1.0, Float(view.drawableSize.height))

                let fitted = fittedPhotoSize(in: view)
                let zoomedW = Float(fitted.width * zoomScale)
                let zoomedH = Float(fitted.height * zoomScale)

                let scaleX = zoomedW / boundsW
                let scaleY = zoomedH / boundsH

                let maxOffX = max(0.0, scaleX - 1.0)
                let maxOffY = max(0.0, scaleY - 1.0)
                let rawNdcX = Float(panOffset.width * 2.0) / boundsW
                let rawNdcY = Float(-panOffset.height * 2.0) / boundsH
                let clampedNdcX = max(-maxOffX, min(maxOffX, rawNdcX))
                let clampedNdcY = max(-maxOffY, min(maxOffY, rawNdcY))

                let vt = SIMD4<Float>(scaleX, scaleY, clampedNdcX, clampedNdcY)
                var dispUniforms = DisplayUniforms(viewTransform: vt)

                let backingX = viewW / boundsW
                let backingY = viewH / boundsH
                let loupeActiveNow = isLoupeActive && loupePointInView != nil && zoomScale <= 1.01
                let pt = loupePointInView ?? .zero
                let centerPxX = Float(pt.x) * backingX
                let centerPxY = (boundsH - Float(pt.y)) * backingY
                let radiusPx = Float(loupeRadiusPt) * backingX

                var fragUniforms = DisplayFragmentUniforms(
                    flags: SIMD4<Float>(0.0, 0, 0, 0),
                    viewTransform: vt,
                    loupe0: SIMD4<Float>(centerPxX, centerPxY, radiusPx, Float(loupeMagnification.factor)),
                    loupe1: SIMD4<Float>(loupeActiveNow ? 1.0 : 0.0, viewW, viewH, 0.0)
                )

                encoder.setRenderPipelineState(engine.displayPipeline)
                encoder.setVertexBytes(&dispUniforms, length: MemoryLayout<DisplayUniforms>.stride, index: 0)
                encoder.setFragmentBytes(&fragUniforms, length: MemoryLayout<DisplayFragmentUniforms>.stride, index: 0)
                encoder.setFragmentTexture(tex, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }

            encoder.endEncoding()
            cmdBuf.present(drawable)
            cmdBuf.commit()
        }
    }
}
