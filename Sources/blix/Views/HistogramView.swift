import SwiftUI
import BlixCore

private struct ClippingTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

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

    private static let shadowCobalt = Color(red: 0.24, green: 0.56, blue: 0.98)
    private static let curveRed = Color(red: 0.94, green: 0.38, blue: 0.36)
    private static let curveGreen = Color(red: 0.34, green: 0.84, blue: 0.52)
    private static let curveBlue = Color(red: 0.40, green: 0.66, blue: 0.98)
    private static let channelYellow = Color(red: 0.95, green: 0.80, blue: 0.30)
    private static let channelMagenta = Color(red: 0.88, green: 0.42, blue: 0.82)
    private static let channelCyan = Color(red: 0.30, green: 0.82, blue: 0.88)

    var body: some View {
        let hist = data ?? .empty
        let monochrome = isMonochrome(hist)

        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 8)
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

                // Quarter vertical guides + subtle mid-height horizontal guide
                var grid = Path()
                for i in 1...3 {
                    let x = plotRect.minX + plotRect.width * CGFloat(i) / 4.0
                    grid.move(to: CGPoint(x: x, y: 0))
                    grid.addLine(to: CGPoint(x: x, y: size.height))
                }
                let midY = plotRect.minY + plotRect.height * 0.5
                grid.move(to: CGPoint(x: 0, y: midY))
                grid.addLine(to: CGPoint(x: size.width, y: midY))
                ctx.stroke(grid, with: .color(.white.opacity(0.04)), lineWidth: 0.75)

                if monochrome {
                    drawChannel(
                        hist.luma,
                        color: BlixTheme.paperIvory.opacity(0.18),
                        strokeColor: BlixTheme.paperIvory.opacity(0.76),
                        lineWidth: 1.0,
                        in: ctx,
                        plotRect: plotRect
                    )
                } else {
                    drawChannel(
                        hist.luma,
                        color: BlixTheme.paperIvory.opacity(0.11),
                        strokeColor: BlixTheme.paperIvory.opacity(0.42),
                        lineWidth: 0.85,
                        in: ctx,
                        plotRect: plotRect
                    )
                    drawChannel(
                        hist.blue,
                        color: Color(red: 0.34, green: 0.60, blue: 0.95).opacity(0.18),
                        strokeColor: Self.curveBlue.opacity(0.76),
                        lineWidth: 1.0,
                        in: ctx,
                        plotRect: plotRect
                    )
                    drawChannel(
                        hist.green,
                        color: Color(red: 0.30, green: 0.80, blue: 0.48).opacity(0.16),
                        strokeColor: Self.curveGreen.opacity(0.74),
                        lineWidth: 1.0,
                        in: ctx,
                        plotRect: plotRect
                    )
                    drawChannel(
                        hist.red,
                        color: Color(red: 0.92, green: 0.34, blue: 0.32).opacity(0.18),
                        strokeColor: Self.curveRed.opacity(0.78),
                        lineWidth: 1.0,
                        in: ctx,
                        plotRect: plotRect
                    )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(settings.t(.histogram))

            // Interactive Shadow & Highlight Clipping Warning Triangles
            HStack {
                clippingIndicatorButton(
                    isClipped: hist.shadowClipped,
                    triangleColor: shadowIndicatorColor(hist),
                    glowColor: hist.shadowClipped ? BlixTheme.paperIvory.opacity(0.45) : .clear,
                    isOverlayLocked: isShadowOverlayOn,
                    overlayAccent: Self.shadowCobalt,
                    isHovering: isHoveringShadow,
                    badgeAlignment: .topLeading,
                    tooltip: shadowTooltip(hist),
                    accessibilityLabel: shadowTooltip(hist),
                    onTap: { onToggleShadowOverlay?() },
                    onHover: { hovering in
                        isHoveringShadow = hovering
                        onHoverShadow?(hovering)
                    }
                )

                Spacer()

                let hiColor = highlightIndicatorColor(hist)
                clippingIndicatorButton(
                    isClipped: hist.highlightClipped,
                    triangleColor: hiColor,
                    glowColor: hist.highlightClipped ? hiColor.opacity(0.50) : .clear,
                    isOverlayLocked: isHighlightOverlayOn,
                    overlayAccent: BlixTheme.safelightCrimson,
                    isHovering: isHoveringHighlight,
                    badgeAlignment: .topTrailing,
                    tooltip: highlightTooltip(hist),
                    accessibilityLabel: highlightTooltip(hist),
                    onTap: { onToggleHighlightOverlay?() },
                    onHover: { hovering in
                        isHoveringHighlight = hovering
                        onHoverHighlight?(hovering)
                    }
                )
            }
            .padding(.horizontal, 2)
        }
        .frame(height: 64)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.05), lineWidth: 0.75)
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

    // MARK: - Interactive Clipping Indicator

    @ViewBuilder
    private func clippingIndicatorButton(
        isClipped: Bool,
        triangleColor: Color,
        glowColor: Color,
        isOverlayLocked: Bool,
        overlayAccent: Color,
        isHovering: Bool,
        badgeAlignment: Alignment,
        tooltip: String,
        accessibilityLabel: String,
        onTap: @escaping () -> Void,
        onHover: @escaping (Bool) -> Void
    ) -> some View {
        Button(action: onTap) {
            ZStack(alignment: badgeAlignment) {
                Color.clear
                    .frame(width: 20, height: 20)

                ZStack {
                    RoundedRectangle(cornerRadius: 3.5)
                        .fill(
                            isOverlayLocked
                                ? overlayAccent.opacity(isHovering ? 0.28 : 0.20)
                                : (isHovering ? Color.white.opacity(0.07) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 3.5)
                                .stroke(
                                    isOverlayLocked
                                        ? overlayAccent.opacity(0.85)
                                        : (isHovering ? Color.white.opacity(0.14) : Color.clear),
                                    lineWidth: 0.75
                                )
                        )
                        .frame(width: 15, height: 12)

                    ClippingTriangle()
                        .fill(
                            isClipped
                                ? triangleColor
                                : (isOverlayLocked
                                    ? overlayAccent.opacity(0.85)
                                    : Color.white.opacity(isHovering ? 0.34 : 0.14))
                        )
                        .frame(width: 8.5, height: 7.0)
                        .shadow(color: glowColor, radius: 2.5)
                }
                .padding(.top, 2)
                .padding(.horizontal, 2)
            }
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover(perform: onHover)
        .help(tooltip)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isOverlayLocked ? .isSelected : [])
    }

    // MARK: - Channel Colors & Copy

    private func shadowIndicatorColor(_ hist: HistogramData) -> Color {
        hist.shadowClipped ? BlixTheme.paperIvory : Color.white.opacity(0.14)
    }

    private func highlightIndicatorColor(_ hist: HistogramData) -> Color {
        guard hist.highlightClipped else { return Color.white.opacity(0.14) }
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
        if hist.shadowClipped {
            return "\(settings.t(.shadowClippingTitle)) · \(formatFraction(hist.shadowClippedFraction)) · \(hint)"
        }
        return "\(settings.t(.shadowClippingNone)) · \(hint)"
    }

    private func highlightTooltip(_ hist: HistogramData) -> String {
        let hint = isHighlightOverlayOn ? settings.t(.clippingActiveHint) : settings.t(.clippingToggleHint)
        if hist.highlightClipped {
            let title = hist.highlightAllChannelsClipped
                ? settings.t(.highlightClippingTitle)
                : settings.t(.highlightChannelOverflowTitle)
            let channelSuffix = formatChannels(
                hist.highlightClippedChannels,
                allChannels: hist.highlightAllChannelsClipped
            ) ?? ""
            return "\(title) · \(formatFraction(hist.highlightClippedFraction))\(channelSuffix) · \(hint)"
        }
        return "\(settings.t(.highlightClippingNone)) · \(hint)"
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
