import SwiftUI

// MARK: - Unified Blix Icon Token Catalog

/// Exhaustive icon token enum unifying Blix's 21 bespoke monoline darkroom vector glyphs
/// with normalized Apple macOS SF Symbols so every surface shares one optical weight & baseline.
enum BlixIcon: Hashable, Sendable {
    // MARK: Bespoke Darkroom Geometric Glyphs (21)
    case lightTable
    case darkroom
    case singleFrame
    case contactGrid
    case backlight
    case opticalLoupe
    case filmstripTray
    case beforeAfter
    case quickCull
    case compareStrip
    case autoAdvance
    case filmCanister
    case stageFilm
    case stageTone
    case stageColor
    case stageOptics
    case stageEasel
    case printFiber
    case analogTray
    case editionStamp
    case cameraBody

    // MARK: Normalized System SF Symbols (35)
    case sidebarLeft
    case search
    case undo
    case redo
    case reset
    case shortcuts
    case settings
    case trash
    case folder
    case folderFilled
    case folderAdd
    case exportShare
    case generalSliders
    case rotateLeft
    case rotateRight
    case crop
    case plus
    case close
    case checkmark
    case checkmarkCircle
    case checkmarkCircleFilled
    case chevronRight
    case chevronUpDown
    case photoPlaceholder
    case warningTriangle
    case offlineDrive
    case recoverableTrash
    case clearInput
    case filterReset
    case pick
    case pickFilled
    case reject
    case rejectFilled
    case star
    case starFilled

    // MARK: Escape Hatch for Legacy / One-Off SF Symbols
    case sf(String)

    /// Returns the underlying SF Symbol name when backed by a system symbol, or `nil` for bespoke glyphs.
    var sfSymbolName: String? {
        switch self {
        case .lightTable, .darkroom, .singleFrame, .contactGrid, .backlight,
             .opticalLoupe, .filmstripTray, .beforeAfter, .quickCull, .compareStrip,
             .autoAdvance, .filmCanister, .stageFilm, .stageTone, .stageColor,
             .stageOptics, .stageEasel, .printFiber, .analogTray, .editionStamp,
             .cameraBody:
            return nil

        case .sidebarLeft: return "sidebar.left"
        case .search: return "magnifyingglass"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .reset: return "arrow.counterclockwise"
        case .shortcuts: return "keyboard"
        case .settings: return "gearshape"
        case .trash: return "trash"
        case .folder: return "folder"
        case .folderFilled: return "folder.fill"
        case .folderAdd: return "folder.badge.plus"
        case .exportShare: return "square.and.arrow.up"
        case .generalSliders: return "slider.horizontal.3"
        case .rotateLeft: return "rotate.left"
        case .rotateRight: return "rotate.right"
        case .crop: return "crop"
        case .plus: return "plus"
        case .close: return "xmark"
        case .checkmark: return "checkmark"
        case .checkmarkCircle: return "checkmark.circle"
        case .checkmarkCircleFilled: return "checkmark.circle.fill"
        case .chevronRight: return "chevron.right"
        case .chevronUpDown: return "chevron.up.chevron.down"
        case .photoPlaceholder: return "photo"
        case .warningTriangle: return "exclamationmark.triangle.fill"
        case .offlineDrive: return "externaldrive.badge.xmark"
        case .recoverableTrash: return "arrow.uturn.backward.circle"
        case .clearInput: return "xmark.circle.fill"
        case .filterReset: return "line.3.horizontal.decrease.circle"
        case .pick: return "flag"
        case .pickFilled: return "flag.fill"
        case .reject: return "xmark.circle"
        case .rejectFilled: return "xmark.circle.fill"
        case .star: return "star"
        case .starFilled: return "star.fill"
        case .sf(let name): return name
        }
    }
}

// MARK: - Unified Icon Renderer (16×16 Coordinate-Scaled Vector Grammar + Normalized SF Symbols)

/// Renders any `BlixIcon` strictly as a monochrome template inheriting `.foregroundStyle(...)`.
/// Bespoke glyphs map normalized `0...16` coordinates inside `Shape.path(in:)` and stroke after
/// scaling with optical tier stroke widths for crisp Retina `@2x` rendering.
struct BlixIconView: View {
    let icon: BlixIcon
    var size: CGFloat = 14
    var isActive: Bool = false
    var weight: Font.Weight = .medium

    private var strokeWidth: CGFloat {
        let boosted = isActive || weight == .semibold || weight == .bold
        if size <= 12.5 {
            return boosted ? 1.25 : 1.15
        } else if size <= 14.5 {
            return boosted ? 1.40 : 1.25
        } else if size <= 17.0 {
            return boosted ? 1.50 : 1.35
        } else {
            return 1.50
        }
    }

    private var secondaryStrokeWidth: CGFloat {
        let factor: CGFloat
        switch icon {
        case .opticalLoupe, .compareStrip, .stageFilm, .stageOptics:
            factor = 0.80
        case .filmCanister, .stageTone, .stageColor, .editionStamp:
            factor = 0.85
        case .singleFrame, .filmstripTray, .printFiber:
            factor = 0.88
        default:
            factor = 0.90
        }
        return max(0.95, strokeWidth * factor)
    }

    private var secondaryStrokeOpacity: Double {
        switch icon {
        case .stageTone:
            return isActive ? 0.65 : 0.45
        case .backlight:
            return isActive ? 1.0 : 0.55
        case .opticalLoupe:
            return isActive ? 0.78 : 0.55
        case .stageFilm:
            return isActive ? 0.78 : 0.60
        case .compareStrip:
            return isActive ? 0.95 : 0.78
        case .quickCull, .filmCanister, .stageColor:
            return isActive ? 1.0 : 0.85
        default:
            return isActive ? 1.0 : 0.90
        }
    }

    private var tintFillOpacity: Double {
        switch icon {
        case .lightTable:
            return isActive ? 0.58 : 0.34
        case .analogTray:
            return isActive ? 0.36 : 0.22
        case .beforeAfter:
            return isActive ? 0.35 : 0.32
        case .filmstripTray, .quickCull, .autoAdvance:
            return isActive ? 0.28 : 0.0
        case .singleFrame, .filmCanister, .stageColor:
            return isActive ? 0.24 : 0.0
        case .contactGrid, .compareStrip, .stageFilm,
             .stageOptics, .stageEasel, .printFiber, .editionStamp, .cameraBody:
            return isActive ? 0.22 : 0.0
        case .darkroom, .opticalLoupe, .stageTone:
            return isActive ? 0.18 : 0.0
        default:
            return 0.0
        }
    }

    private var accentFillOpacity: Double {
        switch icon {
        case .darkroom:
            return isActive ? 0.50 : 0.0
        case .backlight:
            return isActive ? 0.48 : 0.0
        default:
            return 0.0
        }
    }

    private var effectiveSFWeight: Font.Weight {
        guard isActive else { return weight }
        switch weight {
        case .ultraLight, .thin, .light, .regular, .medium:
            return .semibold
        default:
            return weight
        }
    }

    var body: some View {
        Group {
            if let symbolName = icon.sfSymbolName {
                Image(systemName: symbolName)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: size * 0.88, weight: effectiveSFWeight))
            } else {
                bespokeBody
            }
        }
        .frame(width: size, height: size, alignment: .center)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var bespokeBody: some View {
        let primaryStyle = StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
        let secondaryStyle = StrokeStyle(lineWidth: secondaryStrokeWidth, lineCap: .round, lineJoin: .round)

        ZStack {
            if tintFillOpacity > 0 {
                BlixBespokeShape(icon: icon, isActive: isActive, layer: .tintFill)
                    .fill(.foreground)
                    .opacity(tintFillOpacity)
            }

            if accentFillOpacity > 0 {
                BlixBespokeShape(icon: icon, isActive: isActive, layer: .accentFill)
                    .fill(.foreground)
                    .opacity(accentFillOpacity)
            }

            if hasSecondaryStroke {
                BlixBespokeShape(icon: icon, isActive: isActive, layer: .secondaryStroke)
                    .stroke(.foreground, style: secondaryStyle)
                    .opacity(secondaryStrokeOpacity)
            }

            BlixBespokeShape(icon: icon, isActive: isActive, layer: .primaryStroke)
                .stroke(.foreground, style: primaryStyle)
        }
    }

    private var hasSecondaryStroke: Bool {
        switch icon {
        case .singleFrame, .backlight, .opticalLoupe, .filmstripTray,
             .quickCull, .compareStrip, .filmCanister, .stageFilm, .stageTone,
             .stageColor, .stageOptics, .printFiber, .editionStamp, .cameraBody:
            return true
        default:
            return false
        }
    }
}

// MARK: - 16×16 Coordinate-Scaled Vector Geometry Engine

private struct BlixGridTransform {
    let scale: CGFloat
    let offsetX: CGFloat
    let offsetY: CGFloat

    init(in rect: CGRect) {
        let side = min(rect.width, rect.height)
        self.scale = side / 16.0
        self.offsetX = rect.minX + (rect.width - side) * 0.5
        self.offsetY = rect.minY + (rect.height - side) * 0.5
    }

    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: offsetX + x * scale, y: offsetY + y * scale)
    }

    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: offsetX + x * scale, y: offsetY + y * scale, width: w * scale, height: h * scale)
    }

    func len(_ v: CGFloat) -> CGFloat {
        v * scale
    }
}

private enum BlixBespokeLayer {
    case primaryStroke
    case secondaryStroke
    case tintFill
    case accentFill
}

private struct BlixBespokeShape: Shape {
    let icon: BlixIcon
    let isActive: Bool
    let layer: BlixBespokeLayer

    func path(in rect: CGRect) -> Path {
        let g = BlixGridTransform(in: rect)
        var p = Path()

        switch icon {
        case .lightTable:
            buildLightTable(&p, g: g)
        case .darkroom:
            buildDarkroom(&p, g: g)
        case .singleFrame:
            buildSingleFrame(&p, g: g)
        case .contactGrid:
            buildContactGrid(&p, g: g)
        case .backlight:
            buildBacklight(&p, g: g)
        case .opticalLoupe:
            buildOpticalLoupe(&p, g: g)
        case .filmstripTray:
            buildFilmstripTray(&p, g: g)
        case .beforeAfter:
            buildBeforeAfter(&p, g: g)
        case .quickCull:
            buildQuickCull(&p, g: g)
        case .compareStrip:
            buildCompareStrip(&p, g: g)
        case .autoAdvance:
            buildAutoAdvance(&p, g: g)
        case .filmCanister:
            buildFilmCanister(&p, g: g)
        case .stageFilm:
            buildStageFilm(&p, g: g)
        case .stageTone:
            buildStageTone(&p, g: g)
        case .stageColor:
            buildStageColor(&p, g: g)
        case .stageOptics:
            buildStageOptics(&p, g: g)
        case .stageEasel:
            buildStageEasel(&p, g: g)
        case .printFiber:
            buildPrintFiber(&p, g: g)
        case .analogTray:
            buildAnalogTray(&p, g: g)
        case .editionStamp:
            buildEditionStamp(&p, g: g)
        case .cameraBody:
            buildCameraBody(&p, g: g)
        default:
            break
        }

        return p
    }

    // MARK: Geometry Helpers

    private func addRoundedRect(
        _ p: inout Path,
        g: BlixGridTransform,
        x: CGFloat,
        y: CGFloat,
        w: CGFloat,
        h: CGFloat,
        r: CGFloat
    ) {
        p.addRoundedRect(in: g.rect(x, y, w, h), cornerSize: CGSize(width: g.len(r), height: g.len(r)))
    }

    private func addSelectiveRoundedRect(
        _ p: inout Path,
        g: BlixGridTransform,
        x: CGFloat,
        y: CGFloat,
        w: CGFloat,
        h: CGFloat,
        r: CGFloat,
        topLeft: Bool,
        topRight: Bool,
        bottomRight: Bool,
        bottomLeft: Bool
    ) {
        let radius = g.len(r)
        p.move(to: g.pt(x + w * 0.5, y))
        if topRight {
            p.addArc(tangent1End: g.pt(x + w, y), tangent2End: g.pt(x + w, y + h), radius: radius)
        } else {
            p.addLine(to: g.pt(x + w, y))
        }
        if bottomRight {
            p.addArc(tangent1End: g.pt(x + w, y + h), tangent2End: g.pt(x, y + h), radius: radius)
        } else {
            p.addLine(to: g.pt(x + w, y + h))
        }
        if bottomLeft {
            p.addArc(tangent1End: g.pt(x, y + h), tangent2End: g.pt(x, y), radius: radius)
        } else {
            p.addLine(to: g.pt(x, y + h))
        }
        if topLeft {
            p.addArc(tangent1End: g.pt(x, y), tangent2End: g.pt(x + w, y), radius: radius)
        } else {
            p.addLine(to: g.pt(x, y))
        }
        p.closeSubpath()
    }

    private func addCircle(_ p: inout Path, g: BlixGridTransform, cx: CGFloat, cy: CGFloat, r: CGFloat) {
        p.addEllipse(in: g.rect(cx - r, cy - r, r * 2, r * 2))
    }

    private func addLine(_ p: inout Path, g: BlixGridTransform, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
        p.move(to: g.pt(x1, y1))
        p.addLine(to: g.pt(x2, y2))
    }

    // MARK: 1. Light Table Viewing Desk

    private func buildLightTable(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            addRoundedRect(&p, g: g, x: 1.0, y: 1.75, w: 14.0, h: 9.5, r: 1.25)
            addLine(&p, g: g, 3.0, 14.0, 13.0, 14.0)
        case .tintFill:
            // Unstroked soft-filled twin slide panes (zero cassette-eye stroke crowding)
            addRoundedRect(&p, g: g, x: 3.25, y: 3.875, w: 3.75, h: 5.25, r: 0.75)
            addRoundedRect(&p, g: g, x: 9.0, y: 3.875, w: 3.75, h: 5.25, r: 0.75)
        case .secondaryStroke, .accentFill:
            break
        }
    }

    // MARK: 2. Darkroom Enlarger

    private func buildDarkroom(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            // Distinct wide lamp head -> narrow lens neck -> flared light cone -> easel base
            addRoundedRect(&p, g: g, x: 4.5, y: 1.5, w: 7.0, h: 3.0, r: 1.0)
            p.move(to: g.pt(6.5, 4.5))
            p.addLine(to: g.pt(6.5, 6.0))
            p.addLine(to: g.pt(9.5, 6.0))
            p.addLine(to: g.pt(9.5, 4.5))
            addLine(&p, g: g, 6.5, 6.0, 2.5, 13.5)
            addLine(&p, g: g, 9.5, 6.0, 13.5, 13.5)
            addLine(&p, g: g, 1.5, 14.0, 14.5, 14.0)
        case .accentFill:
            addRoundedRect(&p, g: g, x: 4.5, y: 1.5, w: 7.0, h: 3.0, r: 1.0)
        case .tintFill:
            p.move(to: g.pt(6.5, 6.0))
            p.addLine(to: g.pt(9.5, 6.0))
            p.addLine(to: g.pt(13.5, 13.5))
            p.addLine(to: g.pt(2.5, 13.5))
            p.closeSubpath()
        case .secondaryStroke:
            break
        }
    }

    // MARK: 3. Single 35mm Slide Mount

    private func buildSingleFrame(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            addRoundedRect(&p, g: g, x: 1.0, y: 2.5, w: 14.0, h: 11.0, r: 1.25)
        case .secondaryStroke, .tintFill:
            addRoundedRect(&p, g: g, x: 3.5, y: 5.0, w: 9.0, h: 6.0, r: 0.6)
        case .accentFill:
            break
        }
    }

    // MARK: 4. 2×2 Contact Slide-Mount Grid

    private func buildContactGrid(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke, .tintFill:
            addRoundedRect(&p, g: g, x: 1.5, y: 1.5, w: 5.5, h: 5.5, r: 1.0)
            addRoundedRect(&p, g: g, x: 9.0, y: 1.5, w: 5.5, h: 5.5, r: 1.0)
            addRoundedRect(&p, g: g, x: 1.5, y: 9.0, w: 5.5, h: 5.5, r: 1.0)
            addRoundedRect(&p, g: g, x: 9.0, y: 9.0, w: 5.5, h: 5.5, r: 1.0)
        case .secondaryStroke, .accentFill:
            break
        }
    }

    // MARK: 5. 5000K Backlight Diffuser Lamp

    private func buildBacklight(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            addRoundedRect(&p, g: g, x: 2.0, y: 7.25, w: 12.0, h: 4.5, r: 1.25)
            if isActive {
                addLine(&p, g: g, 8.0, 5.0, 8.0, 2.0)
                addLine(&p, g: g, 4.5, 5.25, 3.0, 2.5)
                addLine(&p, g: g, 11.5, 5.25, 13.0, 2.5)
            }
        case .secondaryStroke:
            if !isActive {
                addLine(&p, g: g, 8.0, 5.0, 8.0, 2.0)
                addLine(&p, g: g, 4.5, 5.25, 3.0, 2.5)
                addLine(&p, g: g, 11.5, 5.25, 13.0, 2.5)
            }
        case .accentFill:
            addRoundedRect(&p, g: g, x: 2.0, y: 7.25, w: 12.0, h: 4.5, r: 1.25)
        case .tintFill:
            break
        }
    }

    // MARK: 6. Concentric Double-Ring Anodized Optical Loupe

    private func buildOpticalLoupe(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            addCircle(&p, g: g, cx: 8.0, cy: 8.0, r: 6.25)
        case .secondaryStroke:
            addCircle(&p, g: g, cx: 8.0, cy: 8.0, r: 3.75)
            // 4 internal reticle ticks strictly inside the outer barrel (zero protruding GPS spikes)
            addLine(&p, g: g, 8.0, 1.75, 8.0, 2.75)
            addLine(&p, g: g, 8.0, 14.25, 8.0, 13.25)
            addLine(&p, g: g, 1.75, 8.0, 2.75, 8.0)
            addLine(&p, g: g, 14.25, 8.0, 13.25, 8.0)
        case .tintFill:
            addCircle(&p, g: g, cx: 8.0, cy: 8.0, r: 3.75)
        case .accentFill:
            break
        }
    }

    // MARK: 7. Viewport + Bottom Filmstrip Tray Dock

    private func buildFilmstripTray(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            addRoundedRect(&p, g: g, x: 1.0, y: 2.0, w: 14.0, h: 12.0, r: 1.25)
            addLine(&p, g: g, 1.0, 9.5, 15.0, 9.5)
        case .secondaryStroke:
            addLine(&p, g: g, 5.5, 9.5, 5.5, 14.0)
            addLine(&p, g: g, 10.5, 9.5, 10.5, 14.0)
        case .tintFill:
            addSelectiveRoundedRect(
                &p, g: g,
                x: 1.0, y: 9.5, w: 14.0, h: 4.5, r: 1.25,
                topLeft: false, topRight: false, bottomRight: true, bottomLeft: true
            )
        case .accentFill:
            break
        }
    }

    // MARK: 8. Split-Frame Before/After Comparator

    private func buildBeforeAfter(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            addRoundedRect(&p, g: g, x: 1.5, y: 3.0, w: 13.0, h: 10.0, r: 1.25)
            addLine(&p, g: g, 8.0, 1.5, 8.0, 14.5)
        case .tintFill:
            if isActive {
                // Original / Before: left half highlighted
                addSelectiveRoundedRect(
                    &p, g: g,
                    x: 1.5, y: 3.0, w: 6.5, h: 10.0, r: 1.25,
                    topLeft: true, topRight: false, bottomRight: false, bottomLeft: true
                )
            } else {
                // Developed / After: right half tinted
                addSelectiveRoundedRect(
                    &p, g: g,
                    x: 8.0, y: 3.0, w: 6.5, h: 10.0, r: 1.25,
                    topLeft: false, topRight: true, bottomRight: true, bottomLeft: false
                )
            }
        case .secondaryStroke, .accentFill:
            break
        }
    }

    // MARK: 9. Rangefinder Brightlines (Quick Cull)

    private func buildQuickCull(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            // Top-left bracket
            p.move(to: g.pt(1.5, 6.0))
            p.addLine(to: g.pt(1.5, 2.5))
            p.addLine(to: g.pt(5.0, 2.5))
            // Top-right bracket
            p.move(to: g.pt(11.0, 2.5))
            p.addLine(to: g.pt(14.5, 2.5))
            p.addLine(to: g.pt(14.5, 6.0))
            // Bottom-left bracket
            p.move(to: g.pt(1.5, 10.0))
            p.addLine(to: g.pt(1.5, 13.5))
            p.addLine(to: g.pt(5.0, 13.5))
            // Bottom-right bracket
            p.move(to: g.pt(11.0, 13.5))
            p.addLine(to: g.pt(14.5, 13.5))
            p.addLine(to: g.pt(14.5, 10.0))
        case .secondaryStroke, .tintFill:
            addRoundedRect(&p, g: g, x: 6.0, y: 6.0, w: 4.0, h: 4.0, r: 0.6)
        case .accentFill:
            break
        }
    }

    // MARK: 10. Dual-Frame 35mm Compare Strip

    private func buildCompareStrip(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            addRoundedRect(&p, g: g, x: 1.0, y: 2.5, w: 14.0, h: 11.0, r: 1.25)
            addLine(&p, g: g, 8.0, 2.5, 8.0, 13.5)
        case .secondaryStroke:
            addLine(&p, g: g, 1.0, 4.5, 15.0, 4.5)
            addLine(&p, g: g, 1.0, 11.5, 15.0, 11.5)
        case .tintFill:
            p.addRect(g.rect(1.5, 4.5, 6.0, 7.0))
            p.addRect(g.rect(8.5, 4.5, 6.0, 7.0))
        case .accentFill:
            break
        }
    }

    // MARK: 11. Film Frame Auto-Advance Step

    private func buildAutoAdvance(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            addRoundedRect(&p, g: g, x: 1.0, y: 4.25, w: 5.0, h: 7.5, r: 1.0)
            addLine(&p, g: g, 7.75, 8.0, 12.0, 8.0)
            p.move(to: g.pt(10.0, 6.0))
            p.addLine(to: g.pt(12.0, 8.0))
            p.addLine(to: g.pt(10.0, 10.0))
            addLine(&p, g: g, 14.5, 4.25, 14.5, 11.75)
        case .tintFill:
            addRoundedRect(&p, g: g, x: 1.0, y: 4.25, w: 5.0, h: 7.5, r: 1.0)
        case .secondaryStroke, .accentFill:
            break
        }
    }

    // MARK: 12. Monoline 35mm Film Canister Cassette

    private func buildFilmCanister(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            addRoundedRect(&p, g: g, x: 2.5, y: 3.5, w: 8.0, h: 11.0, r: 1.25)
            // Top spool nub
            p.move(to: g.pt(5.0, 3.5))
            p.addArc(tangent1End: g.pt(5.0, 1.5), tangent2End: g.pt(8.0, 1.5), radius: g.len(0.6))
            p.addArc(tangent1End: g.pt(8.0, 1.5), tangent2End: g.pt(8.0, 3.5), radius: g.len(0.6))
            p.addLine(to: g.pt(8.0, 3.5))
            // Tapered 35mm film leader tongue stub
            p.move(to: g.pt(10.5, 6.0))
            p.addLine(to: g.pt(14.0, 6.0))
            p.addLine(to: g.pt(14.0, 9.0))
            p.addLine(to: g.pt(12.5, 11.0))
            p.addLine(to: g.pt(10.5, 11.0))
        case .secondaryStroke:
            addLine(&p, g: g, 2.5, 6.5, 10.5, 6.5)
            addLine(&p, g: g, 2.5, 11.5, 10.5, 11.5)
        case .tintFill:
            p.addRect(g.rect(2.5, 6.5, 8.0, 5.0))
        case .accentFill:
            break
        }
    }

    // MARK: 13. 35mm Film Strip Segment (Stage 1: Film)

    private func buildStageFilm(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            addRoundedRect(&p, g: g, x: 2.5, y: 1.5, w: 11.0, h: 13.0, r: 1.25)
        case .secondaryStroke:
            addLine(&p, g: g, 4.5, 1.5, 4.5, 14.5)
            addLine(&p, g: g, 11.5, 1.5, 11.5, 14.5)
            addLine(&p, g: g, 2.5, 4.5, 13.5, 4.5)
            addLine(&p, g: g, 2.5, 11.5, 13.5, 11.5)
            addLine(&p, g: g, 2.5, 8.0, 4.5, 8.0)
            addLine(&p, g: g, 11.5, 8.0, 13.5, 8.0)
        case .tintFill:
            p.addRect(g.rect(4.5, 4.5, 7.0, 7.0))
        case .accentFill:
            break
        }
    }

    // MARK: 14. Sensitometric H&D S-Curve (Stage 2: Tone)

    private func buildStageTone(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            p.move(to: g.pt(3.25, 12.25))
            p.addCurve(to: g.pt(12.75, 3.75), control1: g.pt(9.0, 12.25), control2: g.pt(7.0, 3.75))
        case .secondaryStroke:
            addRoundedRect(&p, g: g, x: 2.0, y: 2.0, w: 12.0, h: 12.0, r: 1.5)
        case .tintFill:
            p.move(to: g.pt(3.25, 12.25))
            p.addCurve(to: g.pt(12.75, 3.75), control1: g.pt(9.0, 12.25), control2: g.pt(7.0, 3.75))
            p.addLine(to: g.pt(12.75, 12.25))
            p.closeSubpath()
        case .accentFill:
            break
        }
    }

    // MARK: 15. Dichroic 3-Sector Optical Filter Ring (Stage 3: Color)

    private func buildStageColor(_ p: inout Path, g: BlixGridTransform) {
        let cx: CGFloat = 8.0
        let cy: CGFloat = 8.0
        let outerR: CGFloat = 6.5
        let hubR: CGFloat = 1.6

        switch layer {
        case .primaryStroke:
            addCircle(&p, g: g, cx: cx, cy: cy, r: outerR)
        case .secondaryStroke:
            addCircle(&p, g: g, cx: cx, cy: cy, r: hubR)
            let angles: [CGFloat] = [-.pi / 2.0, .pi / 6.0, 5.0 * .pi / 6.0]
            for a in angles {
                addLine(
                    &p, g: g,
                    cx + hubR * cos(a), cy + hubR * sin(a),
                    cx + outerR * cos(a), cy + outerR * sin(a)
                )
            }
        case .tintFill:
            let center = g.pt(cx, cy)
            p.addArc(
                center: center,
                radius: g.len(outerR),
                startAngle: .degrees(-90),
                endAngle: .degrees(30),
                clockwise: false
            )
            p.addArc(
                center: center,
                radius: g.len(hubR),
                startAngle: .degrees(30),
                endAngle: .degrees(-90),
                clockwise: true
            )
            p.closeSubpath()
        case .accentFill:
            break
        }
    }

    // MARK: 16. 6-Blade Precision Optical Iris (Stage 4: Optics — Exclusive Iris Owner)

    private func buildStageOptics(_ p: inout Path, g: BlixGridTransform) {
        let cx: CGFloat = 8.0
        let cy: CGFloat = 8.0
        let outerR: CGFloat = 6.75
        let innerR: CGFloat = 2.5

        switch layer {
        case .primaryStroke:
            addCircle(&p, g: g, cx: cx, cy: cy, r: outerR)
        case .secondaryStroke:
            // Tangential chord from inner hexagon vertex V_k along edge V_k -> V_{k+1} to outer circle R.
            let apothem = innerR * cos(.pi / 6.0)
            let halfChord = sqrt(outerR * outerR - apothem * apothem)
            let rayLength = innerR * sin(.pi / 6.0) + halfChord

            for k in 0..<6 {
                let a0 = CGFloat(k) * (.pi / 3.0)
                let a1 = CGFloat(k + 1) * (.pi / 3.0)
                let vx = cx + innerR * cos(a0)
                let vy = cy + innerR * sin(a0)
                let nx = cx + innerR * cos(a1)
                let ny = cy + innerR * sin(a1)
                let dx = nx - vx
                let dy = ny - vy
                let dist = hypot(dx, dy)
                let ex = vx + (dx / dist) * rayLength
                let ey = vy + (dy / dist) * rayLength
                addLine(&p, g: g, vx, vy, ex, ey)
            }
        case .tintFill:
            for k in 0..<6 {
                let angle = CGFloat(k) * (.pi / 3.0)
                let pt = g.pt(cx + innerR * cos(angle), cy + innerR * sin(angle))
                if k == 0 {
                    p.move(to: pt)
                } else {
                    p.addLine(to: pt)
                }
            }
            p.closeSubpath()
        case .accentFill:
            break
        }
    }

    // MARK: 17. 4-Blade Darkroom Masking Easel (Stage 5: Composition)

    private func buildStageEasel(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            // Left + bottom masking blade
            p.move(to: g.pt(4.0, 1.5))
            p.addLine(to: g.pt(4.0, 12.0))
            p.addLine(to: g.pt(14.5, 12.0))
            // Top + right masking blade
            p.move(to: g.pt(1.5, 4.0))
            p.addLine(to: g.pt(12.0, 4.0))
            p.addLine(to: g.pt(12.0, 14.5))
        case .tintFill:
            p.addRect(g.rect(4.0, 4.0, 8.0, 8.0))
        case .secondaryStroke, .accentFill:
            break
        }
    }

    // MARK: 18. Archival Baryta Fiber Print

    private func buildPrintFiber(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke:
            addRoundedRect(&p, g: g, x: 1.5, y: 2.0, w: 13.0, h: 12.0, r: 1.25)
        case .secondaryStroke:
            addRoundedRect(&p, g: g, x: 3.5, y: 3.75, w: 9.0, h: 5.75, r: 0.5)
            addLine(&p, g: g, 5.5, 11.75, 10.5, 11.75)
        case .tintFill:
            addRoundedRect(&p, g: g, x: 3.5, y: 3.75, w: 9.0, h: 5.75, r: 0.5)
        case .accentFill:
            break
        }
    }

    // MARK: 19. Darkroom Developing Bath Tray

    private func buildAnalogTray(_ p: inout Path, g: BlixGridTransform) {
        let cornerR = g.len(1.5)
        switch layer {
        case .primaryStroke:
            // Clean vertically centered rectangular developing basin (9pt height, zero flared ears)
            addRoundedRect(&p, g: g, x: 1.5, y: 3.5, w: 13.0, h: 9.0, r: 1.5)
            // Single smooth C¹ horizontal developer wave across y = 7.75 ± 0.97
            p.move(to: g.pt(1.5, 7.75))
            p.addCurve(to: g.pt(8.0, 7.75), control1: g.pt(3.75, 6.45), control2: g.pt(5.75, 6.45))
            p.addCurve(to: g.pt(14.5, 7.75), control1: g.pt(10.25, 9.05), control2: g.pt(12.25, 9.05))
        case .tintFill:
            p.move(to: g.pt(1.5, 7.75))
            p.addCurve(to: g.pt(8.0, 7.75), control1: g.pt(3.75, 6.45), control2: g.pt(5.75, 6.45))
            p.addCurve(to: g.pt(14.5, 7.75), control1: g.pt(10.25, 9.05), control2: g.pt(12.25, 9.05))
            p.addArc(tangent1End: g.pt(14.5, 12.5), tangent2End: g.pt(1.5, 12.5), radius: cornerR)
            p.addArc(tangent1End: g.pt(1.5, 12.5), tangent2End: g.pt(1.5, 3.5), radius: cornerR)
            p.closeSubpath()
        case .secondaryStroke, .accentFill:
            break
        }
    }

    // MARK: 20. Archival Edition Back-Stamp

    private func buildEditionStamp(_ p: inout Path, g: BlixGridTransform) {
        switch layer {
        case .primaryStroke, .tintFill:
            addRoundedRect(&p, g: g, x: 1.25, y: 2.75, w: 13.5, h: 10.5, r: 1.5)
        case .secondaryStroke:
            addLine(&p, g: g, 6.25, 5.0, 6.25, 11.0)
            addLine(&p, g: g, 9.75, 5.0, 9.75, 11.0)
            addLine(&p, g: g, 4.5, 6.5, 11.5, 6.5)
            addLine(&p, g: g, 4.5, 9.5, 11.5, 9.5)
        case .accentFill:
            break
        }
    }

    // MARK: 21. 35mm Mechanical Camera Body

    private func buildCameraBody(_ p: inout Path, g: BlixGridTransform) {
        let cornerR = g.len(1.25)
        switch layer {
        case .primaryStroke:
            p.move(to: g.pt(5.25, 4.5))
            p.addLine(to: g.pt(6.25, 2.5))
            p.addLine(to: g.pt(9.75, 2.5))
            p.addLine(to: g.pt(10.75, 4.5))
            p.addArc(tangent1End: g.pt(14.5, 4.5), tangent2End: g.pt(14.5, 13.0), radius: cornerR)
            p.addArc(tangent1End: g.pt(14.5, 13.0), tangent2End: g.pt(1.5, 13.0), radius: cornerR)
            p.addArc(tangent1End: g.pt(1.5, 13.0), tangent2End: g.pt(1.5, 4.5), radius: cornerR)
            p.addArc(tangent1End: g.pt(1.5, 4.5), tangent2End: g.pt(5.25, 4.5), radius: cornerR)
            p.closeSubpath()
        case .secondaryStroke, .tintFill:
            addCircle(&p, g: g, cx: 8.0, cy: 8.75, r: 2.25)
        case .accentFill:
            break
        }
    }
}

// MARK: - Shared Optical Loupe Toggle Button (Unified Across Light Table, Focus Culling & Darkroom)

/// Unified optical loupe toggle displaying the bespoke `.opticalLoupe` glyph, `Courier-Bold`
/// magnification engraving (`2× / 4× / 8×`), and a right-click magnification selector menu.
/// Supports standalone `24pt` height (`compactBay: false`) or `22pt` recessed bay segments (`compactBay: true`).
struct BlixLoupeToggleButton: View {
    let magnification: LoupeMagnification
    let isActive: Bool
    var isDisabled: Bool = false
    var compactBay: Bool = false
    var style: BlixButtonStyle = .subtle
    let helpText: String
    var accessibilityLabel: String? = nil
    let onToggle: () -> Void
    let onSelectMagnification: (LoupeMagnification) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var buttonHeight: CGFloat {
        compactBay ? (BlixTheme.controlHeightCompact - 2) : BlixTheme.controlHeightCompact
    }

    private var cornerRadius: CGFloat {
        compactBay ? (BlixTheme.radiusControl - 1) : BlixTheme.radiusControl
    }

    private var foregroundColor: Color {
        if isDisabled {
            return BlixTheme.mutedStone.opacity(0.85)
        }
        if isActive {
            return BlixTheme.paperIvory
        }
        if isHovered {
            return BlixTheme.paperIvory
        }
        return compactBay || style == .ghost ? BlixTheme.warmStone : BlixTheme.silverInk
    }

    private var backgroundColor: Color {
        if isDisabled {
            return Color.clear
        }
        if isActive {
            return isHovered ? BlixTheme.controlHoverBg : BlixTheme.elevatedBg
        }
        if compactBay || style == .ghost {
            return isHovered ? BlixTheme.hoverFill : Color.clear
        }
        return isHovered ? BlixTheme.elevatedBg : BlixTheme.cardBg
    }

    private var borderColor: Color {
        if isDisabled {
            return (!compactBay && style == .subtle) ? BlixTheme.hairline : Color.clear
        }
        if isActive {
            return compactBay ? BlixTheme.paperIvory.opacity(0.26) : BlixTheme.strongBorder
        }
        return (!compactBay && style == .subtle) ? BlixTheme.subtleBorder : Color.clear
    }

    var body: some View {
        Button {
            guard !isDisabled else { return }
            onToggle()
        } label: {
            HStack(alignment: .center, spacing: 4) {
                BlixIconView(
                    icon: .opticalLoupe,
                    size: 13,
                    isActive: isActive && !isDisabled,
                    weight: isActive ? .semibold : .medium
                )
                Text(magnification.label)
                    .blixEngraving(size: 10, tracking: 0.3)
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, compactBay ? 7 : 8)
            .frame(height: buttonHeight)
            .background(backgroundColor, in: RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(borderColor, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .fixedSize()
        .blixCursor(.pointingHand, isEnabled: !isDisabled)
        .help(helpText)
        .accessibilityLabel(accessibilityLabel ?? "\(helpText) (\(magnification.label))")
        .accessibilityAddTraits(isActive && !isDisabled ? .isSelected : [])
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .contextMenu {
            ForEach(LoupeMagnification.allCases) { mag in
                Button {
                    guard !isDisabled else { return }
                    onSelectMagnification(mag)
                } label: {
                    if mag == magnification {
                        Label(mag.label, systemImage: "checkmark")
                    } else {
                        Text(mag.label)
                    }
                }
                .disabled(isDisabled)
            }
        }
    }
}

// MARK: - Shared Mechanical Toggle Style (32×18pt Switch Used in Settings & Print Bench)

struct BlixMechanicalToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        ToggleBody(isOn: configuration.$isOn)
    }

    private struct ToggleBody: View {
        @Binding var isOn: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            Button {
                guard isEnabled else { return }
                withAnimation(BlixMotion.resolve(BlixMotion.lever, reduceMotion: reduceMotion)) {
                    isOn.toggle()
                }
                BlixFeedback.shared.dialDetent()
            } label: {
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(isOn ? BlixTheme.paperIvory.opacity(0.24) : BlixTheme.recessBg)
                        .overlay(
                            Capsule()
                                .stroke(
                                    isOn
                                        ? BlixTheme.paperIvory.opacity(0.55)
                                        : (isHovered && isEnabled ? BlixTheme.strongBorder : BlixTheme.subtleBorder),
                                    lineWidth: 0.75
                                )
                        )

                    Circle()
                        .fill(isOn ? BlixTheme.paperBright : BlixTheme.silverInk.opacity(0.72))
                        .frame(width: 12, height: 12)
                        .padding(3)
                }
                .frame(width: 32, height: 18)
                .opacity(isEnabled ? 1.0 : 0.45)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .blixCursor(.pointingHand, isEnabled: isEnabled)
            .onHover { hovering in
                isHovered = hovering
            }
        }
    }
}

// MARK: - Recessed Instrument Bay & Bay Segment Button (Light Table Viewing Bay)

/// Recessed `26pt`-tall instrument well (`recessBg` + `subtleBorder`, `2pt` inner padding, `radiusControl`
/// corners) matching `ModeDial(.topBar)` for grouping related `22pt` viewing tools.
struct BlixRecessedBay<Content: View>: View {
    var spacing: CGFloat = 2
    @ViewBuilder let content: () -> Content

    init(
        spacing: CGFloat = 2,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        HStack(alignment: .center, spacing: spacing) {
            content()
        }
        .padding(2)
        .frame(height: 26)
        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
        )
    }
}

/// `22pt`-tall internal segment control designed for `BlixRecessedBay`, providing crisp active
/// plate highlighting and an optional `12×1.5pt` bottom LED bar on engaged icon-only toggles.
struct BlixBayButton: View {
    let title: String?
    let icon: BlixIcon
    var isActive: Bool = false
    var isDisabled: Bool = false
    var iconIsActive: Bool? = nil
    var activeIndicator: Color? = nil
    var showActiveLED: Bool = true
    var iconTint: Color? = nil
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    init(
        _ title: String? = nil,
        icon: BlixIcon,
        isActive: Bool = false,
        isDisabled: Bool = false,
        iconIsActive: Bool? = nil,
        activeIndicator: Color? = nil,
        showActiveLED: Bool = true,
        iconTint: Color? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.isActive = isActive
        self.isDisabled = isDisabled
        self.iconIsActive = iconIsActive
        self.activeIndicator = activeIndicator
        self.showActiveLED = showActiveLED
        self.iconTint = iconTint
        self.action = action
    }

    private var isIconOnly: Bool {
        title == nil || title?.isEmpty == true
    }

    private var resolvedIconActive: Bool {
        if isDisabled {
            return false
        }
        return iconIsActive ?? isActive
    }

    private var textForeground: Color {
        if isDisabled {
            return BlixTheme.mutedStone.opacity(0.85)
        }
        if isActive {
            return BlixTheme.paperIvory
        }
        return isHovering ? BlixTheme.paperIvory : BlixTheme.warmStone
    }

    private var iconForeground: Color {
        if isDisabled {
            return BlixTheme.mutedStone.opacity(0.85)
        }
        if let iconTint {
            return iconTint
        }
        return textForeground
    }

    private var backgroundColor: Color {
        if isDisabled {
            return Color.clear
        }
        if isActive {
            return isHovering ? BlixTheme.controlHoverBg : BlixTheme.elevatedBg
        }
        return isHovering ? BlixTheme.hoverFill : Color.clear
    }

    private var borderColor: Color {
        (isActive && !isDisabled) ? BlixTheme.paperIvory.opacity(0.26) : Color.clear
    }

    var body: some View {
        let cornerRadius = BlixTheme.radiusControl - 1
        let showBottomLED = isActive && !isDisabled && isIconOnly && showActiveLED
        let ledColor = activeIndicator ?? BlixTheme.paperIvory.opacity(0.85)

        Button {
            guard !isDisabled else { return }
            action()
        } label: {
            HStack(alignment: .center, spacing: 5) {
                BlixIconView(
                    icon: icon,
                    size: 13,
                    isActive: resolvedIconActive,
                    weight: isActive ? .semibold : .medium
                )
                .foregroundStyle(iconForeground)
                .offset(y: showBottomLED ? -0.75 : 0)

                if let title, !title.isEmpty {
                    Text(title)
                        .font(BlixType.bodySmall.weight(isActive ? .semibold : .medium))
                        .foregroundStyle(textForeground)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, isIconOnly ? 6 : 8)
            .frame(minWidth: isIconOnly ? 26 : nil, minHeight: 22, maxHeight: 22)
            .background(backgroundColor, in: RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(alignment: .bottom) {
                if showBottomLED {
                    Rectangle()
                        .fill(ledColor)
                        .frame(width: 8, height: 1.5)
                        .padding(.bottom, 1.25)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(borderColor, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .fixedSize()
        .blixCursor(.pointingHand, isEnabled: !isDisabled)
        .accessibilityAddTraits(isActive && !isDisabled ? .isSelected : [])
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isHovering = hovering
            }
        }
    }
}
