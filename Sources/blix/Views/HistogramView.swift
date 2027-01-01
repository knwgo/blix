import SwiftUI
import BlixCore

struct HistogramView: View {
    let data: HistogramData?
    @ObservedObject var settings: AppSettings
    var isShadowOverlayOn: Bool = false
    var isHighlightOverlayOn: Bool = false
    var onToggleShadowOverlay: (() -> Void)? = nil
    var onToggleHighlightOverlay: (() -> Void)? = nil
    var onHoverShadow: ((Bool) -> Void)? = nil
    var onHoverHighlight: ((Bool) -> Void)? = nil

    @State private var isHoveringShadow = false
    @State private var isHoveringHighlight = false

    private static let curveRed = Color(red: 0.94, green: 0.38, blue: 0.36)
    private static let curveGreen = Color(red: 0.34, green: 0.84, blue: 0.52)
    private static let curveBlue = Color(red: 0.40, green: 0.66, blue: 0.98)
    private static let traceRed = Color(red: 0.80, green: 0.37, blue: 0.35)
    private static let traceGreen = Color(red: 0.35, green: 0.70, blue: 0.49)
    private static let traceBlue = Color(red: 0.39, green: 0.58, blue: 0.83)
    private static let channelYellow = Color(red: 0.95, green: 0.80, blue: 0.30)
    private static let channelMagenta = Color(red: 0.88, green: 0.42, blue: 0.82)
    private static let channelCyan = Color(red: 0.30, green: 0.82, blue: 0.88)

    var body: some View {
        let hist = data ?? .empty
        let monochrome = isMonochrome(hist)

        ZStack(alignment: .top) {
            // Recessed matte metering window well (zero gradients)
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .fill(BlixTheme.recessBg)

            Canvas { ctx, size in
                let insetX: CGFloat = 2.5
                let topHeadroom: CGFloat = 14.0
                let plotRect = CGRect(
                    x: insetX,
                    y: topHeadroom,
                    width: max(1, size.width - insetX * 2),
                    height: max(1, size.height - topHeadroom)
                )

                // Zone-System vertical guides (Zones II.5 / V / VII.5) + subtle mid-height guide
                var minorGrid = Path()
                for i in [1, 3] {
                    let x = plotRect.minX + plotRect.width * CGFloat(i) / 4.0
                    minorGrid.move(to: CGPoint(x: x, y: 0))
                    minorGrid.addLine(to: CGPoint(x: x, y: size.height))
                }
                let midY = plotRect.minY + plotRect.height * 0.5
                minorGrid.move(to: CGPoint(x: 0, y: midY))
                minorGrid.addLine(to: CGPoint(x: size.width, y: midY))
                ctx.stroke(minorGrid, with: .color(.white.opacity(0.045)), lineWidth: 0.75)

                // Center Zone V reference rule
                var centerRule = Path()
                let midX = plotRect.minX + plotRect.width * 0.5
                centerRule.move(to: CGPoint(x: midX, y: 0))
                centerRule.addLine(to: CGPoint(x: midX, y: size.height))
                ctx.stroke(centerRule, with: .color(.white.opacity(0.075)), lineWidth: 0.75)

                // Fine Zone-System registration ticks along densitometer baseline
                var zoneTicks = Path()
                for i in 1...7 {
                    let x = plotRect.minX + plotRect.width * CGFloat(i) / 8.0
                    let tickH: CGFloat = (i % 2 == 0) ? 4.0 : 2.5
                    zoneTicks.move(to: CGPoint(x: x, y: size.height))
                    zoneTicks.addLine(to: CGPoint(x: x, y: size.height - tickH))
                }
                ctx.stroke(zoneTicks, with: .color(.white.opacity(0.09)), lineWidth: 0.75)

                if monochrome {
                    drawChannel(
                        hist.luma,
                        color: BlixTheme.paperIvory.opacity(0.16),
                        strokeColor: BlixTheme.paperIvory.opacity(0.76),
                        lineWidth: 1.0,
                        in: ctx,
                        plotRect: plotRect
                    )
                } else {
                    drawChannel(
                        hist.luma,
                        color: BlixTheme.paperIvory.opacity(0.09),
                        strokeColor: BlixTheme.paperIvory.opacity(0.38),
                        lineWidth: 0.8,
                        in: ctx,
                        plotRect: plotRect
                    )
                    drawChannel(
                        hist.blue,
                        color: Self.traceBlue.opacity(0.16),
                        strokeColor: Self.traceBlue.opacity(0.74),
                        lineWidth: 0.95,
                        in: ctx,
                        plotRect: plotRect
                    )
                    drawChannel(
                        hist.green,
                        color: Self.traceGreen.opacity(0.14),
                        strokeColor: Self.traceGreen.opacity(0.72),
                        lineWidth: 0.95,
                        in: ctx,
                        plotRect: plotRect
                    )
                    drawChannel(
                        hist.red,
                        color: Self.traceRed.opacity(0.16),
                        strokeColor: Self.traceRed.opacity(0.76),
                        lineWidth: 0.95,
                        in: ctx,
                        plotRect: plotRect
                    )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(settings.t(.histogram))

            // Top-left & top-right recessed Optical Meter Clipping LEDs (§2.7)
            HStack {
                MeterLED(
                    isLit: hist.shadowClipped,
                    color: BlixTheme.shadowCobalt,
                    isLocked: isShadowOverlayOn,
                    tooltip: shadowTooltip(hist),
                    accessibilityLabel: "\(settings.t(.meterLedShadowLabel)) · \(shadowTooltip(hist))",
                    onHoverChanged: { hovering in
                        isHoveringShadow = hovering
                        onHoverShadow?(hovering)
                    },
                    onTap: {
                        onToggleShadowOverlay?()
                    }
                )

                Spacer()

                MeterLED(
                    isLit: hist.highlightClipped,
                    color: highlightIndicatorColor(hist),
                    isLocked: isHighlightOverlayOn,
                    tooltip: highlightTooltip(hist),
                    accessibilityLabel: "\(settings.t(.meterLedHighlightLabel)) · \(highlightTooltip(hist))",
                    onHoverChanged: { hovering in
                        isHoveringHighlight = hovering
                        onHoverHighlight?(hovering)
                    },
                    onTap: {
                        onToggleHighlightOverlay?()
                    }
                )
            }
            .padding(.horizontal, 2)
            .padding(.top, 1)
        }
        .frame(height: 64)
        // Crisp 1px top glass highlight inside the recessed metering window
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.horizontal, 1)
                .allowsHitTesting(false)
        }
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.hairline, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .onDisappear {
            if isHoveringShadow {
                isHoveringShadow = false
                onHoverShadow?(false)
            }
            if isHoveringHighlight {
                isHoveringHighlight = false
                onHoverHighlight?(false)
            }
        }
    }

    // MARK: - Channel Colors & Copy (Additive R/G/B/Y/C/M/White Preservation)

    private func highlightIndicatorColor(_ hist: HistogramData) -> Color {
        guard hist.highlightClipped else {
            return BlixTheme.safelightCrimson
        }
        if hist.highlightAllChannelsClipped {
            return BlixTheme.paperIvory
        }
        let ch = hist.highlightClippedChannels
        switch (ch.contains(.red), ch.contains(.green), ch.contains(.blue)) {
        case (true, true, true):
            return BlixTheme.paperIvory
        case (true, true, false):
            return Self.channelYellow
        case (true, false, true):
            return Self.channelMagenta
        case (false, true, true):
            return Self.channelCyan
        case (true, false, false):
            return Self.curveRed
        case (false, true, false):
            return Self.curveGreen
        case (false, false, true):
            return Self.curveBlue
        case (false, false, false):
            return BlixTheme.paperIvory
        }
    }

    private func formatFraction(_ fraction: Float) -> String {
        let pct = Double(max(0, fraction)) * 100.0
        if pct < 0.1 {
            return String(format: "%.2f%%", pct)
        }
        return String(format: "%.1f%%", pct)
    }

    private func formatChannels(_ channels: ClippingChannels, allChannels: Bool) -> String? {
        let effective = allChannels ? ClippingChannels.all : channels
        var names: [String] = []
        if effective.contains(.red) { names.append("R") }
        if effective.contains(.green) { names.append("G") }
        if effective.contains(.blue) { names.append("B") }
        guard !names.isEmpty else { return nil }
        let joined = names.joined(separator: " / ")
        return settings.language == .zhHans ? "（\(joined)）" : " (\(joined))"
    }

    private func shadowTooltip(_ hist: HistogramData) -> String {
        let hint = isShadowOverlayOn ? settings.t(.clippingActiveHint) : settings.t(.clippingToggleHint)
        let sep = settings.language == .zhHans ? "，" : ". "
        if hist.shadowClipped {
            return "\(settings.t(.shadowClippingTitle)) \(formatFraction(hist.shadowClippedFraction))\(sep)\(hint)"
        }
        return "\(settings.t(.shadowClippingNone))\(sep)\(hint)"
    }

    private func highlightTooltip(_ hist: HistogramData) -> String {
        let hint = isHighlightOverlayOn ? settings.t(.clippingActiveHint) : settings.t(.clippingToggleHint)
        let sep = settings.language == .zhHans ? "，" : ". "
        if hist.highlightClipped {
            let title = hist.highlightAllChannelsClipped
                ? settings.t(.highlightClippingTitle)
                : settings.t(.highlightChannelOverflowTitle)
            let channelSuffix = formatChannels(
                hist.highlightClippedChannels,
                allChannels: hist.highlightAllChannelsClipped
            ) ?? ""
            return "\(title) \(formatFraction(hist.highlightClippedFraction))\(channelSuffix)\(sep)\(hint)"
        }
        return "\(settings.t(.highlightClippingNone))\(sep)\(hint)"
    }

    // MARK: - Curve Rendering

    private func isMonochrome(_ hist: HistogramData) -> Bool {
        let count = hist.red.count
        guard count == hist.green.count, count == hist.blue.count else { return false }
        for i in 0..<count {
            if abs(hist.red[i] - hist.green[i]) > 1e-4 || abs(hist.green[i] - hist.blue[i]) > 1e-4 {
                return false
            }
        }
        return true
    }

    private func smoothInterior(_ values: [Float]) -> [Float] {
        let n = values.count
        guard n >= 4 else { return values }
        var out = values
        for i in 1..<(n - 1) {
            out[i] = values[i - 1] * 0.18 + values[i] * 0.64 + values[i + 1] * 0.18
        }
        return out
    }

    private func drawChannel(
        _ values: [Float],
        color: Color,
        strokeColor: Color? = nil,
        lineWidth: CGFloat = 1.0,
        in ctx: GraphicsContext,
        plotRect: CGRect
    ) {
        guard values.count >= 2 else { return }
        let smoothed = smoothInterior(values)
        let step = plotRect.width / CGFloat(smoothed.count - 1)
        let baseY = plotRect.maxY
        let usableH = plotRect.height

        var area = Path()
        area.move(to: CGPoint(x: plotRect.minX, y: baseY))
        for (i, v) in smoothed.enumerated() {
            let x = plotRect.minX + CGFloat(i) * step
            let y = baseY - CGFloat(max(0, min(1, v))) * usableH
            area.addLine(to: CGPoint(x: x, y: y))
        }
        area.addLine(to: CGPoint(x: plotRect.maxX, y: baseY))
        area.closeSubpath()
        ctx.fill(area, with: .color(color))

        if let strokeColor = strokeColor {
            var line = Path()
            for (i, v) in smoothed.enumerated() {
                let x = plotRect.minX + CGFloat(i) * step
                let y = baseY - CGFloat(max(0, min(1, v))) * usableH
                if i == 0 {
                    line.move(to: CGPoint(x: x, y: y))
                } else {
                    line.addLine(to: CGPoint(x: x, y: y))
                }
            }
            ctx.stroke(line, with: .color(strokeColor), lineWidth: lineWidth)
        }
    }
}
