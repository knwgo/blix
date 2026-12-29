import SwiftUI
import AppKit
import BlixCore

// MARK: - Enlarger Masking Easel Frame (§3.5, P0-2 Zero Layout Shift)

/// 4-blade flat matte graphite enlarger masking easel wrapping the Darkroom canvas.
/// Maintains an IDENTICAL constant blade thickness (`12pt`) in both viewing and cropping modes
/// so entering/exiting Crop causes 0.0pt layout shift on the canvas, filmstrip, and bottom bar.
struct EaselFrame<Content: View>: View {
    let isCropping: Bool
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static var bladeThickness: CGFloat { 12 }

    init(isCropping: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.isCropping = isCropping
        self.content = content
    }

    var body: some View {
        let t = Self.bladeThickness

        ZStack {
            // Pure flat darkroom surround (#0A0A0A) visible when viewing (zero masking blades/ticks)
            BlixTheme.obsidianBg

            // Enlarger masking blades, corner miter joints & millimeter ruler ticks — shown ONLY in Crop mode
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                guard w > t * 2, h > t * 2 else { return }

                let innerRect = CGRect(x: t, y: t, width: w - t * 2, height: h - t * 2)

                // Flat matte graphite masking blades surround (#181818) with dark light-trap aperture
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(BlixTheme.cardBg))
                ctx.fill(Path(innerRect), with: .color(BlixTheme.obsidianBg))

                // Subtle 4-blade mechanical overlap joints at the 4 corners
                var joints = Path()
                // Top-left & top-right blade overlaps
                joints.move(to: CGPoint(x: t, y: 0))
                joints.addLine(to: CGPoint(x: t, y: t))
                joints.move(to: CGPoint(x: w - t, y: 0))
                joints.addLine(to: CGPoint(x: w - t, y: t))
                // Bottom-left & bottom-right blade overlaps
                joints.move(to: CGPoint(x: t, y: h - t))
                joints.addLine(to: CGPoint(x: t, y: h))
                joints.move(to: CGPoint(x: w - t, y: h - t))
                joints.addLine(to: CGPoint(x: w - t, y: h))
                // Horizontal blade seam lines
                joints.move(to: CGPoint(x: 0, y: t))
                joints.addLine(to: CGPoint(x: t, y: t))
                joints.move(to: CGPoint(x: w - t, y: t))
                joints.addLine(to: CGPoint(x: w, y: t))
                joints.move(to: CGPoint(x: 0, y: h - t))
                joints.addLine(to: CGPoint(x: t, y: h - t))
                joints.move(to: CGPoint(x: w - t, y: h - t))
                joints.addLine(to: CGPoint(x: w, y: h - t))
                ctx.stroke(joints, with: .color(BlixTheme.hairline), lineWidth: 0.75)

                // Engraved millimeter ticks facing the image along all 4 blades
                let stepPt: CGFloat = 6.0
                let minorColor = BlixTheme.warmStone.opacity(0.45)
                let majorColor = BlixTheme.silverInk.opacity(0.65)

                var minorTicks = Path()
                var majorTicks = Path()

                // Horizontal blades (top & bottom), centered from midpoint outward for symmetric registration
                let midX = innerRect.midX
                let halfCountX = Int(floor((innerRect.width * 0.5 - 4) / stepPt))
                if halfCountX >= 0 {
                    for k in -halfCountX...halfCountX {
                        let x = midX + CGFloat(k) * stepPt
                        let absK = abs(k)
                        let isCm = (absK % 10 == 0)
                        let isHalfCm = (absK % 5 == 0)
                        let tickLen: CGFloat = isCm ? 6.0 : (isHalfCm ? 4.25 : 2.5)
                        let targetIsMajor = isCm || isHalfCm

                        if targetIsMajor {
                            majorTicks.move(to: CGPoint(x: x, y: innerRect.minY))
                            majorTicks.addLine(to: CGPoint(x: x, y: innerRect.minY - tickLen))
                            majorTicks.move(to: CGPoint(x: x, y: innerRect.maxY))
                            majorTicks.addLine(to: CGPoint(x: x, y: innerRect.maxY + tickLen))
                        } else {
                            minorTicks.move(to: CGPoint(x: x, y: innerRect.minY))
                            minorTicks.addLine(to: CGPoint(x: x, y: innerRect.minY - tickLen))
                            minorTicks.move(to: CGPoint(x: x, y: innerRect.maxY))
                            minorTicks.addLine(to: CGPoint(x: x, y: innerRect.maxY + tickLen))
                        }
                    }
                }

                // Vertical blades (left & right), centered from midpoint outward
                let midY = innerRect.midY
                let halfCountY = Int(floor((innerRect.height * 0.5 - 4) / stepPt))
                if halfCountY >= 0 {
                    for k in -halfCountY...halfCountY {
                        let y = midY + CGFloat(k) * stepPt
                        let absK = abs(k)
                        let isCm = (absK % 10 == 0)
                        let isHalfCm = (absK % 5 == 0)
                        let tickLen: CGFloat = isCm ? 6.0 : (isHalfCm ? 4.25 : 2.5)
                        let targetIsMajor = isCm || isHalfCm

                        if targetIsMajor {
                            majorTicks.move(to: CGPoint(x: innerRect.minX, y: y))
                            majorTicks.addLine(to: CGPoint(x: innerRect.minX - tickLen, y: y))
                            majorTicks.move(to: CGPoint(x: innerRect.maxX, y: y))
                            majorTicks.addLine(to: CGPoint(x: innerRect.maxX + tickLen, y: y))
                        } else {
                            minorTicks.move(to: CGPoint(x: innerRect.minX, y: y))
                            minorTicks.addLine(to: CGPoint(x: innerRect.minX - tickLen, y: y))
                            minorTicks.move(to: CGPoint(x: innerRect.maxX, y: y))
                            minorTicks.addLine(to: CGPoint(x: innerRect.maxX + tickLen, y: y))
                        }
                    }
                }

                ctx.stroke(minorTicks, with: .color(minorColor), lineWidth: 0.7)
                ctx.stroke(majorTicks, with: .color(majorColor), lineWidth: 0.85)
            }
            .opacity(isCropping ? 1.0 : 0.0)
            .allowsHitTesting(false)

            // Constant-inset image aperture: identical 12pt geometry in both modes -> 0.0px layout shift (P0-2)
            content()
                .padding(t)

            // Inner blade rim highlight & outer easel hairline — shown ONLY in Crop mode (paperIvory, never vermilion)
            ZStack {
                Rectangle()
                    .inset(by: t - 0.5)
                    .stroke(BlixTheme.paperIvory.opacity(0.35), lineWidth: 1)

                Rectangle()
                    .stroke(BlixTheme.hairline, lineWidth: 1)
            }
            .opacity(isCropping ? 1.0 : 0.0)
            .allowsHitTesting(false)
        }
        .animation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion), value: isCropping)
    }
}

// MARK: - Interactive Enlarger Masking Blades & Viewfinder Brightline Crop Overlay

struct CropOverlayView: View {
    @Binding var cropRect: CGRect
    let aspectRatio: CropAspectRatio
    let rotationSteps90: Int
    let sourceWidth: Int
    let sourceHeight: Int
    let isStraightening: Bool
    let straightenDegrees: Float
    let onCommit: () -> Void
    let onCancel: () -> Void

    @AppStorage("blix.settings.language") private var languageRaw: String = ""
    @State private var dragStartCrop: CGRect?
    @State private var activeHandle: Handle?

    private enum Handle: Equatable {
        case move
        case topLeft, topRight, bottomLeft, bottomRight
        case top, bottom, left, right
    }

    private var currentLanguage: AppLanguage {
        if let parsed = AppLanguage(rawValue: languageRaw) {
            return parsed
        }
        let sys = Locale.preferredLanguages.first ?? "en"
        return sys.hasPrefix("zh") ? .zhHans : .en
    }

    private func t(_ key: L10n.Key) -> String {
        L10n.text(key, lang: currentLanguage)
    }

    private var rotatedSourceSize: (w: Int, h: Int) {
        let swapped = (rotationSteps90 % 2) != 0
        return swapped ? (max(1, sourceHeight), max(1, sourceWidth)) : (max(1, sourceWidth), max(1, sourceHeight))
    }

    private var rotatedAspect: CGFloat {
        let sz = rotatedSourceSize
        return max(0.01, CGFloat(sz.w) / CGFloat(sz.h))
    }

    private func imageRect(in container: CGSize) -> CGRect {
        let containerAspect = container.width / max(1, container.height)
        if rotatedAspect > containerAspect {
            let w = container.width
            let h = w / rotatedAspect
            return CGRect(x: 0, y: (container.height - h) / 2, width: w, height: h)
        } else {
            let h = container.height
            let w = h * rotatedAspect
            return CGRect(x: (container.width - w) / 2, y: 0, width: w, height: h)
        }
    }

    private var pixelDimensionsText: String {
        let sz = rotatedSourceSize
        let pw = max(1, Int((CGFloat(sz.w) * cropRect.width).rounded()))
        let ph = max(1, Int((CGFloat(sz.h) * cropRect.height).rounded()))
        return "\(pw) × \(ph) PX"
    }

    var body: some View {
        GeometryReader { geo in
            let imgRect = imageRect(in: geo.size)
            let box = CGRect(
                x: imgRect.minX + cropRect.origin.x * imgRect.width,
                y: imgRect.minY + cropRect.origin.y * imgRect.height,
                width: cropRect.width * imgRect.width,
                height: cropRect.height * imgRect.height
            )

            ZStack {
                // Matte enlarger masking blades closing over the masked outer area (flat, zero gradients)
                Path { path in
                    path.addRect(imgRect)
                    path.addRect(box)
                }
                .fill(BlixTheme.obsidianBg.opacity(0.74), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)

                // Viewfinder brightline aperture interior: drag-to-pan + brightline composition guides
                ZStack {
                    Color.clear
                        .contentShape(Rectangle())

                    // 6x6 fine alignment sub-grid while straightening
                    if isStraightening {
                        Path { p in
                            for i in 1...5 where i != 2 && i != 4 {
                                let fx = box.width * CGFloat(i) / 6.0
                                let fy = box.height * CGFloat(i) / 6.0
                                p.move(to: CGPoint(x: fx, y: 0))
                                p.addLine(to: CGPoint(x: fx, y: box.height))
                                p.move(to: CGPoint(x: 0, y: fy))
                                p.addLine(to: CGPoint(x: box.width, y: fy))
                            }
                        }
                        .stroke(BlixTheme.paperIvory.opacity(0.18), lineWidth: 0.5)
                    }

                    // 3x3 Rule-of-thirds viewfinder composition lines
                    Path { p in
                        for i in 1...2 {
                            let fx = box.width * CGFloat(i) / 3.0
                            let fy = box.height * CGFloat(i) / 3.0
                            p.move(to: CGPoint(x: fx, y: 0))
                            p.addLine(to: CGPoint(x: fx, y: box.height))
                            p.move(to: CGPoint(x: 0, y: fy))
                            p.addLine(to: CGPoint(x: box.width, y: fy))
                        }
                    }
                    .stroke(
                        BlixTheme.paperIvory.opacity(isStraightening ? 0.58 : (activeHandle != nil ? 0.44 : 0.30)),
                        lineWidth: isStraightening ? 1.0 : 0.75
                    )

                    // Rangefinder brightline center registration ticks (subtle crosshair gap)
                    if box.width > 64 && box.height > 64 {
                        Path { p in
                            let cx = box.width * 0.5
                            let cy = box.height * 0.5
                            let gap: CGFloat = 3.5
                            let arm: CGFloat = 7.0
                            p.move(to: CGPoint(x: cx - gap - arm, y: cy))
                            p.addLine(to: CGPoint(x: cx - gap, y: cy))
                            p.move(to: CGPoint(x: cx + gap, y: cy))
                            p.addLine(to: CGPoint(x: cx + gap + arm, y: cy))
                            p.move(to: CGPoint(x: cx, y: cy - gap - arm))
                            p.addLine(to: CGPoint(x: cx, y: cy - gap))
                            p.move(to: CGPoint(x: cx, y: cy + gap))
                            p.addLine(to: CGPoint(x: cx, y: cy + gap + arm))
                        }
                        .stroke(
                            BlixTheme.paperIvory.opacity(activeHandle != nil ? 0.52 : 0.28),
                            lineWidth: 0.85
                        )
                    }

                    // Outer dark shadow hairline + crisp viewfinder brightline frame border
                    Rectangle()
                        .stroke(Color.black.opacity(0.55), lineWidth: 2.25)
                    Rectangle()
                        .stroke(BlixTheme.paperIvory.opacity(0.92), lineWidth: 1.0)
                }
                .frame(width: max(1, box.width), height: max(1, box.height))
                .position(x: box.midX, y: box.midY)
                .blixCursor(activeHandle == .move ? .closedHand : .openHand)
                .accessibilityLabel(t(.easelCropRegionLabel))
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if dragStartCrop == nil {
                                dragStartCrop = cropRect
                                activeHandle = .move
                            }
                            guard let start = dragStartCrop else { return }
                            let dx = value.translation.width / max(1, imgRect.width)
                            let dy = value.translation.height / max(1, imgRect.height)
                            let nx = max(0, min(1 - start.width, start.origin.x + dx))
                            let ny = max(0, min(1 - start.height, start.origin.y + dy))
                            cropRect = CGRect(x: nx, y: ny, width: start.width, height: start.height)
                        }
                        .onEnded { _ in
                            dragStartCrop = nil
                            activeHandle = nil
                        }
                )

                // 4 Draggable Enlarger Masking Blade Edges (full-edge hit target + machined grip bar)
                edgeHandle(
                    at: CGPoint(x: box.midX, y: box.minY),
                    spanLength: max(28, box.width - 32),
                    horizontal: true,
                    handle: .top,
                    accessibilityLabel: t(.easelTopBladeLabel),
                    imgRect: imgRect
                )
                edgeHandle(
                    at: CGPoint(x: box.midX, y: box.maxY),
                    spanLength: max(28, box.width - 32),
                    horizontal: true,
                    handle: .bottom,
                    accessibilityLabel: t(.easelBottomBladeLabel),
                    imgRect: imgRect
                )
                edgeHandle(
                    at: CGPoint(x: box.minX, y: box.midY),
                    spanLength: max(28, box.height - 32),
                    horizontal: false,
                    handle: .left,
                    accessibilityLabel: t(.easelLeftBladeLabel),
                    imgRect: imgRect
                )
                edgeHandle(
                    at: CGPoint(x: box.maxX, y: box.midY),
                    spanLength: max(28, box.height - 32),
                    horizontal: false,
                    handle: .right,
                    accessibilityLabel: t(.easelRightBladeLabel),
                    imgRect: imgRect
                )

                // 4 Viewfinder Brightline Corner L-Bracket Handles
                cornerHandle(at: CGPoint(x: box.minX, y: box.minY), handle: .topLeft, imgRect: imgRect)
                cornerHandle(at: CGPoint(x: box.maxX, y: box.minY), handle: .topRight, imgRect: imgRect)
                cornerHandle(at: CGPoint(x: box.minX, y: box.maxY), handle: .bottomLeft, imgRect: imgRect)
                cornerHandle(at: CGPoint(x: box.maxX, y: box.maxY), handle: .bottomRight, imgRect: imgRect)

                // Live engraved pixel dimensions HUD badge while dragging
                if activeHandle != nil {
                    Text(pixelDimensionsText)
                        .blixEngraving(size: 11, tracking: 0.4)
                        .contentTransition(.numericText())
                        .foregroundStyle(BlixTheme.paperIvory)
                        .padding(.horizontal, 8)
                        .frame(height: 22, alignment: .center)
                        .background(
                            BlixTheme.obsidianBg.opacity(0.92),
                            in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                                .stroke(BlixTheme.strongBorder, lineWidth: 0.75)
                        )
                        .position(x: box.midX, y: min(imgRect.maxY - 18, box.maxY + 20))
                        .allowsHitTesting(false)
                }

                // Angle HUD badge if straightening inside crop mode
                if isStraightening {
                    StraightenAngleBadge(degrees: straightenDegrees)
                        .position(x: imgRect.midX, y: imgRect.minY + 24)
                        .allowsHitTesting(false)
                }
            }
            .background(
                CropKeyboardMonitorView(
                    onCommit: onCommit,
                    onCancel: onCancel
                )
            )
        }
    }

    // MARK: - Handles (Brightline Corner Brackets & Flat Blade Edge Grips)

    @ViewBuilder
    private func cornerHandle(at point: CGPoint, handle: Handle, imgRect: CGRect) -> some View {
        let arm: CGFloat = 15
        let isLeft = (handle == .topLeft || handle == .bottomLeft)
        let isTop = (handle == .topLeft || handle == .topRight)
        let sx: CGFloat = isLeft ? 1 : -1
        let sy: CGFloat = isTop ? 1 : -1
        let isActive = (activeHandle == handle)

        ZStack {
            // Crisp dark backing stroke for contrast on bright highlights
            Path { p in
                p.move(to: CGPoint(x: 14 + sx * arm, y: 14))
                p.addLine(to: CGPoint(x: 14, y: 14))
                p.addLine(to: CGPoint(x: 14, y: 14 + sy * arm))
            }
            .stroke(Color.black.opacity(0.75), style: StrokeStyle(lineWidth: 4.0, lineCap: .square, lineJoin: .miter))

            // Flat sharp brightline L-bracket
            Path { p in
                p.move(to: CGPoint(x: 14 + sx * arm, y: 14))
                p.addLine(to: CGPoint(x: 14, y: 14))
                p.addLine(to: CGPoint(x: 14, y: 14 + sy * arm))
            }
            .stroke(
                isActive ? BlixTheme.paperBright : BlixTheme.paperIvory,
                style: StrokeStyle(lineWidth: 2.25, lineCap: .square, lineJoin: .miter)
            )
        }
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
        .blixCursor(.crosshair)
        .position(point)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragStartCrop == nil {
                        dragStartCrop = cropRect
                        activeHandle = handle
                    }
                    guard let start = dragStartCrop else { return }
                    applyCornerDrag(handle: handle, start: start, translation: value.translation, imgRect: imgRect)
                }
                .onEnded { _ in
                    dragStartCrop = nil
                    activeHandle = nil
                }
        )
    }

    @ViewBuilder
    private func edgeHandle(
        at point: CGPoint,
        spanLength: CGFloat,
        horizontal: Bool,
        handle: Handle,
        accessibilityLabel: String,
        imgRect: CGRect
    ) -> some View {
        let isActive = (activeHandle == handle)
        let gripW: CGFloat = horizontal ? 24 : 3
        let gripH: CGFloat = horizontal ? 3 : 24
        let hitW: CGFloat = horizontal ? spanLength : 20
        let hitH: CGFloat = horizontal ? 20 : spanLength

        ZStack {
            // Flat machined blade grip bar (zero rounded capsule pill / glow)
            Rectangle()
                .fill(isActive ? BlixTheme.paperBright : BlixTheme.paperIvory)
                .frame(width: gripW, height: gripH)
                .overlay(
                    Rectangle()
                        .stroke(Color.black.opacity(0.70), lineWidth: 0.75)
                )
        }
        .frame(width: hitW, height: hitH)
        .contentShape(Rectangle())
        .blixCursor(horizontal ? .resizeUpDown : .resizeLeftRight)
        .accessibilityLabel(accessibilityLabel)
        .position(point)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragStartCrop == nil {
                        dragStartCrop = cropRect
                        activeHandle = handle
                    }
                    guard let start = dragStartCrop else { return }
                    applyEdgeDrag(handle: handle, start: start, translation: value.translation, imgRect: imgRect)
                }
                .onEnded { _ in
                    dragStartCrop = nil
                    activeHandle = nil
                }
        )
    }

    // MARK: - Resize Math (100% Preserved)

    private func targetAspectRatio() -> Double? {
        switch aspectRatio {
        case .free: return nil
        case .original: return Double(rotatedAspect)
        default: return aspectRatio.fixedRatio
        }
    }

    private func lockedMinWidth(normRatio: CGFloat, maxFitW: CGFloat, minSize: CGFloat) -> CGFloat {
        let desiredMinW: CGFloat
        if normRatio >= 1.0 {
            desiredMinW = max(minSize, min(0.5, minSize * normRatio))
        } else {
            desiredMinW = min(minSize, 0.5 * normRatio)
        }
        return min(maxFitW, max(0.01, desiredMinW))
    }

    private func applyCornerDrag(handle: Handle, start: CGRect, translation: CGSize, imgRect: CGRect) {
        let dx = translation.width / max(1, imgRect.width)
        let dy = translation.height / max(1, imgRect.height)
        let minSize: CGFloat = 0.08

        let isLeft = (handle == .topLeft || handle == .bottomLeft)
        let isTop = (handle == .topLeft || handle == .topRight)

        // Anchor is the opposite corner
        let anchorX = isLeft ? start.maxX : start.minX
        let anchorY = isTop ? start.maxY : start.minY
        let availW = isLeft ? anchorX : (1.0 - anchorX)
        let availH = isTop ? anchorY : (1.0 - anchorY)

        var w = isLeft ? (start.width - dx) : (start.width + dx)
        var h = isTop ? (start.height - dy) : (start.height + dy)

        if let ratio = targetAspectRatio() {
            let normRatio = CGFloat(ratio / Double(rotatedAspect))
            let maxFitW = min(availW, availH * normRatio)
            let effMinW = lockedMinWidth(normRatio: normRatio, maxFitW: maxFitW, minSize: minSize)

            // Drive size by whichever axis moved further proportionally
            if abs(dx) >= abs(dy) * normRatio {
                w = max(effMinW, min(maxFitW, w))
            } else {
                let targetH = max(effMinW / normRatio, min(maxFitW / normRatio, h))
                w = max(effMinW, min(maxFitW, targetH * normRatio))
            }
            h = w / normRatio
        } else {
            w = max(minSize, min(availW, w))
            h = max(minSize, min(availH, h))
        }

        let x = isLeft ? (anchorX - w) : anchorX
        let y = isTop ? (anchorY - h) : anchorY
        cropRect = CGRect(x: max(0, x), y: max(0, y), width: w, height: h)
    }

    private func applyEdgeDrag(handle: Handle, start: CGRect, translation: CGSize, imgRect: CGRect) {
        let dx = translation.width / max(1, imgRect.width)
        let dy = translation.height / max(1, imgRect.height)
        let minSize: CGFloat = 0.08

        if let ratio = targetAspectRatio() {
            let normRatio = CGFloat(ratio / Double(rotatedAspect))

            switch handle {
            case .left, .right:
                let isLeft = (handle == .left)
                let anchorX = isLeft ? start.maxX : start.minX
                let availW = isLeft ? anchorX : (1.0 - anchorX)
                let midY = start.midY
                let maxHalfH = min(midY, 1.0 - midY)
                let maxFitW = min(availW, maxHalfH * 2.0 * normRatio)
                let effMinW = lockedMinWidth(normRatio: normRatio, maxFitW: maxFitW, minSize: minSize)
                var w = isLeft ? (start.width - dx) : (start.width + dx)
                w = max(effMinW, min(maxFitW, w))
                let h = w / normRatio
                let x = isLeft ? (anchorX - w) : anchorX
                let y = midY - h * 0.5
                cropRect = CGRect(x: max(0, x), y: max(0, y), width: w, height: h)

            case .top, .bottom:
                let isTop = (handle == .top)
                let anchorY = isTop ? start.maxY : start.minY
                let availH = isTop ? anchorY : (1.0 - anchorY)
                let midX = start.midX
                let maxHalfW = min(midX, 1.0 - midX)
                let maxFitH = min(availH, (maxHalfW * 2.0) / normRatio)
                let maxFitW = maxFitH * normRatio
                let effMinH = lockedMinWidth(normRatio: normRatio, maxFitW: maxFitW, minSize: minSize) / normRatio
                var h = isTop ? (start.height - dy) : (start.height + dy)
                h = max(effMinH, min(maxFitH, h))
                let w = h * normRatio
                let x = midX - w * 0.5
                let y = isTop ? (anchorY - h) : anchorY
                cropRect = CGRect(x: max(0, x), y: max(0, y), width: w, height: h)

            default:
                break
            }
            return
        }

        var x = start.origin.x
        var y = start.origin.y
        var w = start.width
        var h = start.height

        switch handle {
        case .left:
            let newX = max(0, min(start.maxX - minSize, start.origin.x + dx))
            w = start.maxX - newX
            x = newX
        case .right:
            w = max(minSize, min(1.0 - start.origin.x, start.width + dx))
        case .top:
            let newY = max(0, min(start.maxY - minSize, start.origin.y + dy))
            h = start.maxY - newY
            y = newY
        case .bottom:
            h = max(minSize, min(1.0 - start.origin.y, start.height + dy))
        default:
            break
        }
        cropRect = CGRect(x: x, y: y, width: w, height: h)
    }
}

// MARK: - Straighten Calibration Grid Overlay (3×3 + 6×6)

struct StraightenGridOverlay: View {
    let textureWidth: Int
    let textureHeight: Int
    let degrees: Float

    private func imageRect(in container: CGSize) -> CGRect {
        let texAspect = max(0.01, CGFloat(textureWidth) / max(1, CGFloat(textureHeight)))
        let containerAspect = container.width / max(1, container.height)
        if texAspect > containerAspect {
            let w = container.width
            let h = w / texAspect
            return CGRect(x: 0, y: (container.height - h) / 2, width: w, height: h)
        } else {
            let h = container.height
            let w = h * texAspect
            return CGRect(x: (container.width - w) / 2, y: 0, width: w, height: h)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let rect = imageRect(in: geo.size)
            ZStack {
                // 6x6 subtle calibration sub-grid
                Path { p in
                    for i in 1...5 where i != 2 && i != 4 {
                        let fx = rect.minX + rect.width * CGFloat(i) / 6.0
                        let fy = rect.minY + rect.height * CGFloat(i) / 6.0
                        p.move(to: CGPoint(x: fx, y: rect.minY))
                        p.addLine(to: CGPoint(x: fx, y: rect.maxY))
                        p.move(to: CGPoint(x: rect.minX, y: fy))
                        p.addLine(to: CGPoint(x: rect.maxX, y: fy))
                    }
                }
                .stroke(BlixTheme.paperIvory.opacity(0.20), lineWidth: 0.5)

                // 3x3 primary nine-grid lines
                Path { p in
                    for i in 1...2 {
                        let fx = rect.minX + rect.width * CGFloat(i) / 3.0
                        let fy = rect.minY + rect.height * CGFloat(i) / 3.0
                        p.move(to: CGPoint(x: fx, y: rect.minY))
                        p.addLine(to: CGPoint(x: fx, y: rect.maxY))
                        p.move(to: CGPoint(x: rect.minX, y: fy))
                        p.addLine(to: CGPoint(x: rect.maxX, y: fy))
                    }
                }
                .stroke(BlixTheme.paperIvory.opacity(0.68), lineWidth: 1.0)
                .shadow(color: .black.opacity(0.65), radius: 1.5)

                // Center viewfinder reticle (neutral paperIvory — Red Dot reserved for dial needle)
                Path { p in
                    let cx = rect.midX
                    let cy = rect.midY
                    p.move(to: CGPoint(x: cx - 12, y: cy))
                    p.addLine(to: CGPoint(x: cx + 12, y: cy))
                    p.move(to: CGPoint(x: cx, y: cy - 12))
                    p.addLine(to: CGPoint(x: cx, y: cy + 12))
                }
                .stroke(BlixTheme.paperIvory.opacity(0.92), lineWidth: 1.2)
                .shadow(color: .black.opacity(0.6), radius: 1)

                // Angle HUD badge
                StraightenAngleBadge(degrees: degrees)
                    .position(x: rect.midX, y: rect.minY + 24)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct StraightenAngleBadge: View {
    let degrees: Float

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Rectangle()
                .fill(BlixTheme.paperIvory)
                .frame(width: 2, height: 8)
            Text(String(format: "%+.1f°", degrees))
                .blixEngraving(size: 11, tracking: 0.4)
                .contentTransition(.numericText(value: Double(degrees)))
                .foregroundStyle(BlixTheme.paperIvory)
        }
        .padding(.horizontal, 9)
        .frame(height: 22, alignment: .center)
        .background(
            BlixTheme.obsidianBg.opacity(0.92),
            in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
        )
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.strongBorder, lineWidth: 0.75)
        )
    }
}

// MARK: - Window-Scoped Return / Escape Keyboard Monitor for Active Crop Session

private struct CropKeyboardMonitorView: NSViewRepresentable {
    let onCommit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCommit: onCommit, onCancel: onCancel)
    }

    func makeNSView(context: Context) -> PassThroughNSView {
        let view = PassThroughNSView()
        context.coordinator.hostView = view
        context.coordinator.installIfNeeded()
        return view
    }

    func updateNSView(_ nsView: PassThroughNSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.onCommit = onCommit
        context.coordinator.onCancel = onCancel
        context.coordinator.installIfNeeded()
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
        var onCommit: () -> Void
        var onCancel: () -> Void
        private var monitor: Any?

        init(onCommit: @escaping () -> Void, onCancel: @escaping () -> Void) {
            self.onCommit = onCommit
            self.onCancel = onCancel
        }

        func installIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self,
                      let view = self.hostView,
                      let win = view.window,
                      event.window === win,
                      win.isKeyWindow,
                      win.attachedSheet == nil,
                      NSApp.modalWindow == nil else {
                    return event
                }
                if win.firstResponder is NSText {
                    return event
                }
                let modifiers = event.modifierFlags.intersection([.command, .control, .option])
                guard modifiers.isEmpty else { return event }

                switch event.keyCode {
                case 36, 76: // Return or Numpad Enter
                    self.onCommit()
                    return nil
                case 53: // Escape
                    self.onCancel()
                    return nil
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
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}
