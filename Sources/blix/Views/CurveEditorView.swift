import SwiftUI
import BlixCore

enum CurveChannel: String, CaseIterable, Identifiable {
    case master = "RGB"
    case red = "R"
    case green = "G"
    case blue = "B"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .master: return BlixTheme.paperIvory
        case .red: return Color(red: 0.84, green: 0.35, blue: 0.33)
        case .green: return Color(red: 0.35, green: 0.74, blue: 0.49)
        case .blue: return Color(red: 0.38, green: 0.60, blue: 0.87)
        }
    }
}

struct CurveEditorView: View {
    @Binding var curves: ToneCurves
    @ObservedObject var settings: AppSettings
    var onEditingChanged: ((Bool) -> Void)? = nil
    var onDiscreteEdit: (() -> Void)? = nil

    @State private var selectedChannel: CurveChannel = .master
    @State private var activePointID: UUID?
    @State private var isDraggingCurve = false

    private static let linearPoints: [CurvePoint] = [
        CurvePoint(x: 0, y: 0),
        CurvePoint(x: 1, y: 1)
    ]

    private var currentPoints: [CurvePoint] {
        switch selectedChannel {
        case .master: return curves.master
        case .red: return curves.red
        case .green: return curves.green
        case .blue: return curves.blue
        }
    }

    private var isCurrentChannelModified: Bool {
        currentPoints != Self.linearPoints
    }

    private func setPoints(_ newPoints: [CurvePoint]) {
        let sorted = newPoints.sorted { $0.x < $1.x }
        switch selectedChannel {
        case .master: curves.master = sorted
        case .red: curves.red = sorted
        case .green: curves.green = sorted
        case .blue: curves.blue = sorted
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                BlixSegmentedControl(
                    selection: $selectedChannel,
                    options: CurveChannel.allCases.map {
                        BlixSegmentOption(value: $0, title: $0.rawValue)
                    },
                    accentColor: selectedChannel.color,
                    compact: true
                )

                BlixPillButton(
                    settings.t(.reset),
                    style: .ghost,
                    isDisabled: !isCurrentChannelModified,
                    compact: true
                ) {
                    guard isCurrentChannelModified else { return }
                    onDiscreteEdit?()
                    setPoints([CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)])
                    BlixFeedback.shared.dialDetent()
                }
            }

            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    GeometryReader { geo in
                        let side = max(1, min(geo.size.width, geo.size.height))

                        ZStack {
                            // Flat recessed matte curve grid well (zero gradients)
                            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                                .fill(BlixTheme.recessBg)
                                .overlay(alignment: .top) {
                                    Rectangle()
                                        .fill(Color.black.opacity(0.45))
                                        .frame(height: 1)
                                        .padding(.horizontal, 1)
                                        .allowsHitTesting(false)
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                                        .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
                                )

                            Canvas { ctx, canvasSize in
                                let w = canvasSize.width
                                let h = canvasSize.height

                                // Zone-System 4x4 grid (subtle quarter rules + crisper Zone V crosshair)
                                var outerGrid = Path()
                                for i in [1, 3] {
                                    let f = CGFloat(i) / 4.0
                                    outerGrid.move(to: CGPoint(x: w * f, y: 0))
                                    outerGrid.addLine(to: CGPoint(x: w * f, y: h))
                                    outerGrid.move(to: CGPoint(x: 0, y: h * f))
                                    outerGrid.addLine(to: CGPoint(x: w, y: h * f))
                                }
                                ctx.stroke(outerGrid, with: .color(.white.opacity(0.05)), lineWidth: 0.75)

                                var centerGrid = Path()
                                centerGrid.move(to: CGPoint(x: w * 0.5, y: 0))
                                centerGrid.addLine(to: CGPoint(x: w * 0.5, y: h))
                                centerGrid.move(to: CGPoint(x: 0, y: h * 0.5))
                                centerGrid.addLine(to: CGPoint(x: w, y: h * 0.5))
                                ctx.stroke(centerGrid, with: .color(.white.opacity(0.085)), lineWidth: 0.75)

                                // Engraved edge registration ticks along bottom & left axes
                                var edgeTicks = Path()
                                for i in 1...7 {
                                    let f = CGFloat(i) / 8.0
                                    let len: CGFloat = (i % 2 == 0) ? 4.0 : 2.0
                                    edgeTicks.move(to: CGPoint(x: w * f, y: h))
                                    edgeTicks.addLine(to: CGPoint(x: w * f, y: h - len))
                                    edgeTicks.move(to: CGPoint(x: 0, y: h * f))
                                    edgeTicks.addLine(to: CGPoint(x: len, y: h * f))
                                }
                                ctx.stroke(edgeTicks, with: .color(.white.opacity(0.10)), lineWidth: 0.75)

                                // Clean diagonal identity reference line
                                var diag = Path()
                                diag.move(to: CGPoint(x: 0, y: h))
                                diag.addLine(to: CGPoint(x: w, y: 0))
                                ctx.stroke(diag, with: .color(.white.opacity(0.14)), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))

                                // Spline curve
                                let pts = currentPoints
                                var curvePath = Path()
                                let samples = 80
                                for i in 0...samples {
                                    let x = Float(i) / Float(samples)
                                    let y = SplineCurve.evaluate(points: pts, at: x)
                                    let pt = CGPoint(x: CGFloat(x) * w, y: (1.0 - CGFloat(y)) * h)
                                    if i == 0 {
                                        curvePath.move(to: pt)
                                    } else {
                                        curvePath.addLine(to: pt)
                                    }
                                }
                                ctx.stroke(curvePath, with: .color(selectedChannel.color), lineWidth: 1.5)

                                // Precision ringed control points (6.5pt crisp ring, obsidian core, zero halo blob)
                                for p in pts {
                                    let cx = CGFloat(p.x) * w
                                    let cy = (1.0 - CGFloat(p.y)) * h
                                    let diameter: CGFloat = (activePointID == p.id) ? 7.5 : 6.5
                                    let radius = diameter * 0.5
                                    let rect = CGRect(x: cx - radius, y: cy - radius, width: diameter, height: diameter)
                                    ctx.fill(Path(ellipseIn: rect), with: .color(BlixTheme.obsidianBg))
                                    ctx.stroke(Path(ellipseIn: rect), with: .color(selectedChannel.color), lineWidth: 1.5)
                                }
                            }
                            .contentShape(Rectangle())
                            .blixCursor(.crosshair)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        if !isDraggingCurve {
                                            isDraggingCurve = true
                                            onEditingChanged?(true)
                                        }

                                        let nx = Float(max(0, min(1, value.location.x / side)))
                                        let ny = Float(max(0, min(1, 1.0 - value.location.y / side)))
                                        var pts = currentPoints

                                        if activePointID == nil {
                                            if let nearest = pts.min(by: {
                                                hypot($0.x - nx, $0.y - ny) < hypot($1.x - nx, $1.y - ny)
                                            }), hypot(nearest.x - nx, nearest.y - ny) < 0.06 {
                                                activePointID = nearest.id
                                            } else {
                                                let newPt = CurvePoint(x: nx, y: ny)
                                                pts.append(newPt)
                                                activePointID = newPt.id
                                            }
                                        }

                                        if let id = activePointID, let idx = pts.firstIndex(where: { $0.id == id }) {
                                            let sorted = pts.sorted { $0.x < $1.x }
                                            let isFirst = sorted.first?.id == id
                                            let isLast = sorted.last?.id == id
                                            if isFirst {
                                                pts[idx].x = min(0.95, nx)
                                            } else if isLast {
                                                pts[idx].x = max(0.05, nx)
                                            } else {
                                                pts[idx].x = nx
                                            }
                                            pts[idx].y = ny
                                            setPoints(pts)
                                        }
                                    }
                                    .onEnded { _ in
                                        activePointID = nil
                                        if isDraggingCurve {
                                            isDraggingCurve = false
                                            onEditingChanged?(false)
                                        }
                                    }
                            )
                            .onTapGesture(count: 2) { location in
                                let nx = Float(location.x / side)
                                let ny = Float(1.0 - location.y / side)
                                var pts = currentPoints.sorted { $0.x < $1.x }
                                guard pts.count > 2 else { return }
                                if let idx = pts.enumerated().dropFirst().dropLast().min(by: {
                                    hypot($0.element.x - nx, $0.element.y - ny) < hypot($1.element.x - nx, $1.element.y - ny)
                                })?.offset, hypot(pts[idx].x - nx, pts[idx].y - ny) < 0.08 {
                                    onDiscreteEdit?()
                                    pts.remove(at: idx)
                                    setPoints(pts)
                                    BlixFeedback.shared.dialDetent()
                                }
                            }
                        }
                        .frame(width: side, height: side)
                    }
                }

            Text(settings.t(.curveHint))
                .font(BlixType.caption)
                .foregroundStyle(BlixTheme.warmStone.opacity(0.85))
        }
        .onDisappear {
            activePointID = nil
            if isDraggingCurve {
                isDraggingCurve = false
                onEditingChanged?(false)
            }
        }
    }
}
