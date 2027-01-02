import AppKit
import SwiftUI

// MARK: - Design Tokens: Palette, Surface Scale & Hardware Metrics

enum BlixTheme {
    // MARK: - Optical-Neutral Matte Graphite Surface Scale (R == G == B, zero color cast)

    /// Deep light-trap canvas surround (#0A0A0A)
    static let obsidianBg = Color(white: 0.0392)
    /// Recessed instrument well / meter trough (#0E0E0E)
    static let recessBg = Color(white: 0.055)
    /// Matte anodized darkroom bench surface (#121212)
    static let panelBg = Color(white: 0.071)
    /// Raised instrument plate / Top Plate (#181818)
    static let cardBg = Color(white: 0.094)
    /// Machined active keycap / selected surface (#212121)
    static let elevatedBg = Color(white: 0.129)
    /// Tactile hover surface (#2A2A2A)
    static let controlHoverBg = Color(white: 0.165)

    // MARK: - Archival Paper & Graphite Ink Scale (Engraving Hierarchy)

    /// Archival baryta paper ivory — primary interactive & high-contrast ink (#ECEAE4)
    static let paperIvory = Color(red: 0.925, green: 0.918, blue: 0.894)
    /// Crisp hover ivory for primary keycaps (#F5F3EE)
    static let paperBright = Color(red: 0.961, green: 0.953, blue: 0.933)
    /// Secondary readable label ink (#B8B5B0)
    static let silverInk = Color(red: 0.722, green: 0.710, blue: 0.690)
    /// Quiet technical metadata / inactive captions (#868480)
    static let warmStone = Color(red: 0.525, green: 0.518, blue: 0.502)
    /// Whisper-quiet ticks, dividers, unlit LEDs (#5D5C59)
    static let mutedStone = Color(red: 0.365, green: 0.360, blue: 0.350)

    // MARK: - Signature Brand & Darkroom Semantic Accents (Strict "One Red Dot" Restraint)

    /// Blix Darkroom Vermilion — strictly reserved for primary CTA, dial needle, & safelight semantics (#C84B32)
    static let vermilion = Color(red: 0.784, green: 0.294, blue: 0.196)
    /// Matte darkroom enamel vermilion for ShutterButton primary CTA (#AD3E2A)
    static let vermilionFill = Color(red: 0.678, green: 0.243, blue: 0.165)
    /// Tactile hover lift for primary vermilion CTA (#C04831)
    static let vermilionHover = Color(red: 0.753, green: 0.282, blue: 0.192)
    /// Authentic 35mm film rebate ink & quartz LED / star rating warm brass (#D8A251)
    static let rebateInk = Color(red: 0.847, green: 0.635, blue: 0.318)
    /// Compatibility alias reserved strictly for film rebate / warm lab cues (not UI chrome)
    static let safelightAmber = rebateInk
    /// Destructive trash / rejected flag / highlight clip (#CE473E)
    static let safelightCrimson = Color(red: 0.808, green: 0.278, blue: 0.243)
    /// Muted darkroom emerald for Picked / Printed / HQ (#4AA970)
    static let pickEmerald = Color(red: 0.290, green: 0.663, blue: 0.439)
    /// Cobalt blue shadow-clipping meter LED & overlay cue (#3D8FFA)
    static let shadowCobalt = Color(red: 0.24, green: 0.56, blue: 0.98)
    /// 35mm plastic slide-mount archival matte ivory (#D8D5CE)
    static let slideMountIvory = Color(red: 0.847, green: 0.835, blue: 0.808)

    // MARK: - Architectural Hairlines & Catchlights

    static let hairline = Color.white.opacity(0.10)
    static let subtleBorder = Color.white.opacity(0.13)
    static let strongBorder = Color.white.opacity(0.22)
    static let catchlight = Color.white.opacity(0.13)
    static let hoverFill = Color.white.opacity(0.055)

    // MARK: - Precision Optical Hardware Radii & 4pt Grid Metrics

    static let radiusTight: CGFloat = 2
    static let radiusControl: CGFloat = 4
    static let radiusPanel: CGFloat = 6

    static let controlHeightCompact: CGFloat = 24
    static let controlHeightRegular: CGFloat = 28
    static let topBarHeight: CGFloat = 38
    static let subToolbarHeight: CGFloat = 36

    // MARK: - Emulsion & Film Carton Ink Colors

    static func filmAccentColor(for presetID: String?) -> Color {
        switch presetID {
        case "portra400":
            return Color(red: 0.84, green: 0.64, blue: 0.36)
        case "superia400":
            return Color(red: 0.28, green: 0.64, blue: 0.48)
        case "cinestill800t":
            return Color(red: 0.26, green: 0.62, blue: 0.74)
        case "gold200":
            return Color(red: 0.86, green: 0.67, blue: 0.24)
        case "ilfordHP5":
            return Color(red: 0.72, green: 0.72, blue: 0.70)
        default:
            return silverInk
        }
    }

    static func brandAccentColor(for brand: String) -> Color {
        switch brand.lowercased() {
        case "blix":
            return silverInk
        case "kodak":
            return Color(red: 0.85, green: 0.64, blue: 0.22)
        case "fuji":
            return Color(red: 0.24, green: 0.60, blue: 0.43)
        case "ilford":
            return Color(red: 0.72, green: 0.71, blue: 0.69)
        case "agfa":
            return Color(red: 0.77, green: 0.28, blue: 0.24)
        case "polaroid":
            return Color(red: 0.29, green: 0.60, blue: 0.69)
        case "rollei":
            return Color(red: 0.50, green: 0.55, blue: 0.60)
        case "lomography":
            return Color(red: 0.61, green: 0.42, blue: 0.72)
        default:
            return warmStone
        }
    }
}

// MARK: - Typography Scale (6 UI Steps + Top-Plate Engraving + Film Rebate)

enum BlixType {
    /// 10pt regular — secondary metadata, shortcut hints (UI text floor is 10pt)
    static let caption: Font = .system(size: 10, weight: .regular)
    /// 11pt regular — list subtitles, setting descriptions
    static let bodySmall: Font = .system(size: 11, weight: .regular)
    /// 12pt medium — slider labels, buttons, primary list text
    static let body: Font = .system(size: 12, weight: .medium)
    /// 13pt semibold — section headings, film stock names
    static let titleSmall: Font = .system(size: 13, weight: .semibold)
    /// 15pt semibold — panel titles
    static let title: Font = .system(size: 15, weight: .semibold)
    /// 20pt semibold — empty states, print bench titles
    static let display: Font = .system(size: 20, weight: .semibold)

    static let hasCourierBold: Bool = (NSFont(name: "Courier-Bold", size: 11) != nil)

    /// Retro mechanical camera font (`Courier-Bold` with bold monospaced system fallback).
    static func mechanicalFont(size: CGFloat) -> Font {
        if hasCourierBold {
            return .custom("Courier-Bold", size: size)
        }
        return .system(size: size, weight: .bold, design: .monospaced)
    }

    /// AppKit `NSFont` counterpart for `CALayer` / `CATextLayer` mechanical engravings.
    static func mechanicalNSFont(size: CGFloat) -> NSFont {
        if let font = NSFont(name: "Courier-Bold", size: size) {
            return font
        }
        return .monospacedSystemFont(ofSize: size, weight: .bold)
    }

    /// Downward optical Y compensation (in pt) for `Courier-Bold`'s asymmetric ascender/descender metrics
    /// so engraved numerals & Latin codes sit visually centered (`0.00pt`) alongside SF Pro & SF Symbols.
    static func mechanicalOpticalOffset(for pointSize: CGFloat) -> CGFloat {
        guard hasCourierBold else { return 0 }
        if pointSize <= 9.5 { return 0.5 }
        if pointSize <= 13.5 { return 1.0 }
        return 1.5
    }

    /// Resolved point size used by `engraving(size:)`, including `+0.5pt` optical compensation for `Courier-Bold`.
    static func resolvedEngravingPointSize(for size: CGFloat) -> CGFloat {
        let clamped = max(10, size)
        return hasCourierBold ? (clamped + 0.5) : clamped
    }

    /// Top-plate engraved numerals, EXIF readouts, canister codes & dial scales (`Courier-Bold`, >= 10pt floor).
    /// Applies +0.5pt optical sizing to balance Courier-Bold's smaller x-height on dark surfaces.
    static func engraving(size: CGFloat = 10) -> Font {
        mechanicalFont(size: resolvedEngravingPointSize(for: size))
    }

    /// 35mm film rebate edge printing (`Courier-Bold`; sole exception permitted below 10pt for authentic edge graphics).
    static func rebate(size: CGFloat = 9) -> Font {
        mechanicalFont(size: size)
    }
}

extension String {
    /// Returns `true` when the string contains CJK Unified Ideographs or CJK punctuation,
    /// allowing mixed-script controls to use balanced PingFang SC instead of CJK-in-Courier fallback.
    var containsCJK: Bool {
        unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3000...0x303F, 0x3400...0x4DBF, 0x4E00...0x9FFF:
                return true
            default:
                return false
            }
        }
    }
}

private struct BlixOptionalForegroundModifier: ViewModifier {
    let color: Color?

    func body(content: Content) -> some View {
        if let color {
            content.foregroundStyle(color)
        } else {
            content
        }
    }
}

extension View {
    /// Styles text as top-plate mechanical engraving (`Courier-Bold`) with tabular numerals,
    /// tuned fixed-pitch tracking, and optical vertical centering.
    func blixEngraving(size: CGFloat = 10, tracking: CGFloat = 0.4, uppercase: Bool = false) -> some View {
        let resolvedSize = BlixType.resolvedEngravingPointSize(for: size)
        return self
            .font(BlixType.engraving(size: size))
            .monospacedDigit()
            .tracking(tracking)
            .textCase(uppercase ? .uppercase : nil)
            .offset(y: BlixType.mechanicalOpticalOffset(for: resolvedSize))
    }

    /// Styles graphic text as 35mm film rebate edge printing (`Courier-Bold`) in warm brass ink
    /// with optical vertical centering.
    func blixRebate(size: CGFloat = 9, tracking: CGFloat = 0.5, color: Color? = BlixTheme.rebateInk) -> some View {
        self
            .font(BlixType.rebate(size: size))
            .monospacedDigit()
            .tracking(tracking)
            .offset(y: BlixType.mechanicalOpticalOffset(for: size))
            .modifier(BlixOptionalForegroundModifier(color: color))
    }
}

// MARK: - Mechanical Motion Tokens (Interruptible & Reduce Motion Aware)

enum BlixMotion {
    /// Dial / slider detent snap (~160ms crisp spring)
    static let detent: Animation = .spring(response: 0.16, dampingFraction: 0.9)
    /// Lever / shutter plunger rebound (~300ms spring)
    static let lever: Animation = .spring(response: 0.30, dampingFraction: 0.78)
    /// FrameCounter rolling drum & filmstrip auto-scroll (~2% mechanical overshoot)
    static let transport: Animation = .spring(response: 0.36, dampingFraction: 0.86)
    // Light Table frame switch — Film Slide Projector full-carrier slide-out / slide-in + optical autofocus (←/→)
    static let projectorCloseDuration: TimeInterval = 0.145        // Phase 1: outgoing slide + carrier visibly glides out LEFT (->) / RIGHT (<-)
    static let projectorDarkHoldDuration: TimeInterval = 0.060     // Phase 2: crisp mechanical swap / dark gate beat
    static let projectorOpenDuration: TimeInterval = 0.155         // Phase 3: incoming slide + carrier glides in from RIGHT (->) / LEFT (<-) defocused
    static let projectorFocusBeatDuration: TimeInterval = 0.040    // Phase 4a: brief soft-focus recognition beat
    static let projectorFocusPullDuration: TimeInterval = 0.190    // Phase 4b: projection lens autofocus lock
    static let projectorFocusDuration: TimeInterval = projectorFocusBeatDuration + projectorFocusPullDuration
    static let projectorTotalDuration: TimeInterval = projectorCloseDuration + projectorDarkHoldDuration + projectorOpenDuration + projectorFocusDuration
    static let projectorGateSeatDelay: TimeInterval = 0.305        // mechanical gate stop tactile/audio moment as incoming slide seats
    static let projectorPeakDefocusPt: CGFloat = 10.5              // peak circular optical CoC blur radius in logical points
    static let projectorFocusBreathScale: CGFloat = 0.012          // subtle 1.2% projection-lens helicoid focus breathing
    static let projectorGatePenumbraNDC: Float = 0.055             // soft optical penumbra width at stationary projector gate edge (NDC)
    static let projectorRapidSettleDuration: TimeInterval = 0.155  // crisp focus-lock settle when releasing rapid hold-arrow scrub
    static let projectorRapidSettleDefocusPt: CGFloat = 5.5        // gentle defocus lock radius after rapid browse

    // Fast Culling directional exit & reduced motion fallbacks
    static let slideCrossfadeDuration: TimeInterval = 0.12      // outgoing slide fades on top of incoming (P/X cull)
    static let slideCrossfade: Animation = .easeOut(duration: 0.12)
    static let slideParallaxPt: CGFloat = 4                     // subtle parallax drift
    static let cullExitPt: CGFloat = 10                         // P up / X down outgoing drift
    static let slideSeatDepthPt: CGFloat = 1                    // 1pt seat into the holder
    static let slideSeatDown: Animation = .easeOut(duration: 0.04)
    static let cueDrop: Animation = .spring(response: 0.16, dampingFraction: 0.9)   // seat return
    static let reducedCrossfadeDuration: TimeInterval = 0.10

    // Tweezers pickup (Tier 3)
    static let tweezersDuration: TimeInterval = 0.40            // lift 60ms + carry 220ms + place 120ms
    static let tweezersTouchdownDelay: TimeInterval = 0.37
    static let tweezersMaxTiltDeg: Double = 1.0
    /// Darkroom enlarger ruby-safelight dark-field hold (60ms)
    static let enlargerLampDarkDuration: TimeInterval = 0.06
    /// Darkroom enlarger bulb warm-up ramp duration (150ms)
    static let enlargerLampWarmDuration: TimeInterval = 0.15
    /// Darkroom enlarger bulb warm-up ease-out curve (150ms)
    static let enlargerLamp: Animation = .easeOut(duration: 0.15)
    /// Shutter blink close phase (60ms)
    static let shutterClose: Animation = .easeIn(duration: 0.06)
    /// Shutter blink open phase (90ms)
    static let shutterOpen: Animation = .easeOut(duration: 0.09)
    /// Quiet flat panel / list / popover transition
    static let panel: Animation = .easeOut(duration: 0.18)
    /// Accessibility Reduce Motion crossfade substitute (120ms)
    static let reduced: Animation = .easeInOut(duration: 0.12)
    /// Accessibility Reduce Motion fast frame-switch crossfade (100ms)
    static let reducedQuick: Animation = .easeInOut(duration: 0.10)

    static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}

// MARK: - Top Plate Surface Modifier (Flat Machined Plate, Zero Gradients/Blur)

struct TopPlateModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(BlixTheme.cardBg)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 1)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color.black.opacity(0.40))
                    .frame(height: 1)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    /// Applies the flat camera Top Plate chrome (`cardBg` + 1px top highlight + 1px bottom shadow).
    func blixTopPlate() -> some View {
        modifier(TopPlateModifier())
    }
}

// MARK: - Safe Contextual NSCursor Stack

@MainActor
private final class BlixCursorController {
    static let shared = BlixCursorController()

    private var entries: [(id: UUID, cursor: NSCursor)] = []
    private var hasPushedBase = false

    func enter(id: UUID, cursor: NSCursor) {
        if let idx = entries.firstIndex(where: { $0.id == id }) {
            entries[idx].cursor = cursor
        } else {
            entries.append((id: id, cursor: cursor))
        }
        applyTop()
    }

    func update(id: UUID, cursor: NSCursor) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].cursor = cursor
        applyTop()
    }

    func exit(id: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries.remove(at: idx)
        if entries.isEmpty {
            if hasPushedBase {
                NSCursor.pop()
                hasPushedBase = false
            }
        } else {
            applyTop()
        }
    }

    private func applyTop() {
        guard let top = entries.last?.cursor else { return }
        if !hasPushedBase {
            top.push()
            hasPushedBase = true
        } else {
            top.set()
        }
    }
}

private struct BlixCursorModifier: ViewModifier {
    let cursor: NSCursor
    let isEnabled: Bool

    @State private var token = UUID()
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                isHovering = hovering
                if hovering && isEnabled {
                    BlixCursorController.shared.enter(id: token, cursor: cursor)
                } else {
                    BlixCursorController.shared.exit(id: token)
                }
            }
            .onChange(of: cursor) { _, newCursor in
                if isHovering && isEnabled {
                    BlixCursorController.shared.update(id: token, cursor: newCursor)
                }
            }
            .onChange(of: isEnabled) { _, enabled in
                if isHovering && enabled {
                    BlixCursorController.shared.enter(id: token, cursor: cursor)
                } else {
                    BlixCursorController.shared.exit(id: token)
                }
            }
            .onDisappear {
                isHovering = false
                BlixCursorController.shared.exit(id: token)
            }
    }
}

extension View {
    /// Safely applies a contextual `NSCursor` while hovered, preventing cursor-stack leaks on exit/disappear.
    func blixCursor(_ cursor: NSCursor, isEnabled: Bool = true) -> some View {
        modifier(BlixCursorModifier(cursor: cursor, isEnabled: isEnabled))
    }
}

// MARK: - Non-Greedy Hover Scroll-Wheel Monitor (Preserves Vertical ScrollView Scrolling)

/// Intercepts scroll-wheel events ONLY while the target control is hovered AND either:
/// 1) horizontal scroll delta clearly dominates (`|dx| > |dy| * 1.15`), or
/// 2) the Option (`⌥`) modifier is held (allowing vertical scroll wheels to micro-adjust).
/// Normal vertical scrolling passes straight through to enclosing `ScrollView`s untouched.
private final class BlixHoverScrollMonitor: ObservableObject {
    struct ScrollPayload {
        let delta: CGFloat
        let isPrecise: Bool
        let isOption: Bool
        let isEnded: Bool
    }

    private var monitor: Any?
    var onScroll: ((ScrollPayload) -> Bool)?

    func setActive(_ active: Bool) {
        if active {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let handler = self.onScroll else { return event }
                let dx = event.scrollingDeltaX
                let dy = event.scrollingDeltaY
                let isOption = event.modifierFlags.contains(.option)
                let absX = abs(dx)
                let absY = abs(dy)
                let horizontalDominant = absX > absY * 1.15 && absX > 0.15
                let isEnded = event.phase == .ended
                    || event.phase == .cancelled
                    || event.momentumPhase == .ended

                guard horizontalDominant || isOption || isEnded else {
                    return event
                }

                let rawDelta: CGFloat
                if horizontalDominant {
                    rawDelta = event.isDirectionInvertedFromDevice ? dx : -dx
                } else if isOption {
                    let primary = absY >= absX ? dy : dx
                    rawDelta = event.isDirectionInvertedFromDevice ? -primary : primary
                } else {
                    rawDelta = 0
                }

                let payload = ScrollPayload(
                    delta: rawDelta,
                    isPrecise: event.hasPreciseScrollingDeltas,
                    isOption: isOption,
                    isEnded: isEnded
                )
                let consumed = MainActor.assumeIsolated {
                    handler(payload)
                }
                return consumed ? nil : event
            }
        } else {
            teardown()
        }
    }

    func teardown() {
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }

    deinit {
        if let m = monitor {
            NSEvent.removeMonitor(m)
        }
    }
}

// MARK: - Architectural Hairline

struct BlixHairline: View {
    enum Axis { case horizontal, vertical }
    var axis: Axis = .horizontal
    var color: Color = BlixTheme.hairline

    var body: some View {
        Rectangle()
            .fill(color)
            .frame(
                width: axis == .vertical ? 1 : nil,
                height: axis == .horizontal ? 1 : nil
            )
    }
}

// MARK: - Flush Darkroom Bench Section (4pt Grid, Zero Card-in-Card Nesting)

struct BlixBenchSection<Content: View>: View {
    let title: String?
    var trailing: AnyView? = nil
    var showTopHairline: Bool = false
    @ViewBuilder let content: () -> Content

    init(
        title: String? = nil,
        showTopHairline: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.trailing = nil
        self.showTopHairline = showTopHairline
        self.content = content
    }

    init<Trailing: View>(
        title: String,
        showTopHairline: Bool = false,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.trailing = AnyView(trailing())
        self.showTopHairline = showTopHairline
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showTopHairline {
                BlixHairline()
            }

            VStack(alignment: .leading, spacing: 12) {
                if let title = title {
                    HStack(alignment: .center, spacing: 8) {
                        Group {
                            if title.containsCJK {
                                Text(title)
                                    .font(BlixType.bodySmall.weight(.semibold))
                            } else {
                                Text(title)
                                    .blixEngraving(size: 10, tracking: 0.5, uppercase: true)
                            }
                        }
                        .foregroundStyle(BlixTheme.silverInk)
                        Spacer()
                        if let trailing = trailing {
                            trailing
                        }
                    }
                }

                content()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Technical Micro Badge (Neutral Default, 10pt Engraving Floor)

struct BlixMicroBadge: View {
    let text: String
    var foreground: Color = BlixTheme.silverInk
    var background: Color = BlixTheme.elevatedBg
    var border: Color = BlixTheme.subtleBorder

    var body: some View {
        Group {
            if text.containsCJK {
                Text(text)
                    .font(BlixType.caption.weight(.medium))
            } else {
                Text(text)
                    .blixEngraving(size: 10, tracking: 0.4)
            }
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(background, in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                .stroke(border, lineWidth: 0.75)
        )
    }
}

// MARK: - Flush Editorial Underline Tabs (Ivory Indicator Default)

struct BlixSegmentOption<Selection: Hashable>: Identifiable {
    let value: Selection
    let title: String
    var icon: BlixIcon? = nil
    var activeIcon: BlixIcon? = nil

    var id: Selection { value }

    init(
        value: Selection,
        title: String,
        icon: BlixIcon? = nil,
        activeIcon: BlixIcon? = nil
    ) {
        self.value = value
        self.title = title
        self.icon = icon
        self.activeIcon = activeIcon
    }

    init(value: Selection, title: String, systemImage: String) {
        self.value = value
        self.title = title
        self.icon = .sf(systemImage)
        self.activeIcon = nil
    }
}

struct BlixUnderlineTabs<Selection: Hashable>: View {
    @Binding var selection: Selection
    let options: [BlixSegmentOption<Selection>]
    var indicatorColor: Color = BlixTheme.paperIvory
    var expandToFill: Bool = false
    var compact: Bool = false
    var verticalLayout: Bool = false
    var fillHeight: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredValue: Selection?

    var body: some View {
        HStack(spacing: expandToFill ? 0 : (compact ? 12 : 16)) {
            ForEach(options) { option in
                let isSelected = selection == option.value
                let isHovered = hoveredValue == option.value
                let resolvedIcon = isSelected ? (option.activeIcon ?? option.icon) : option.icon
                Button {
                    guard selection != option.value else { return }
                    withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                        selection = option.value
                    }
                    BlixFeedback.shared.dialDetent()
                } label: {
                    Group {
                        if verticalLayout {
                            VStack(spacing: 4) {
                                if let resolvedIcon {
                                    BlixIconView(
                                        icon: resolvedIcon,
                                        size: 14,
                                        isActive: isSelected,
                                        weight: isSelected ? .semibold : .regular
                                    )
                                }
                                if !option.title.isEmpty {
                                    Text(option.title)
                                        .font(BlixType.caption.weight(isSelected ? .semibold : .medium))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                }
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 2)
                        } else {
                            HStack(spacing: 4) {
                                if let resolvedIcon {
                                    BlixIconView(
                                        icon: resolvedIcon,
                                        size: compact ? 12 : 13,
                                        isActive: isSelected,
                                        weight: isSelected ? .semibold : .medium
                                    )
                                }
                                if !option.title.isEmpty {
                                    Text(option.title)
                                        .font((compact ? BlixType.bodySmall : BlixType.body).weight(isSelected ? .semibold : .medium))
                                        .lineLimit(1)
                                }
                            }
                            .padding(.vertical, fillHeight ? 0 : (compact ? 6 : 8))
                        }
                    }
                    .frame(
                        maxWidth: expandToFill ? .infinity : nil,
                        maxHeight: fillHeight ? .infinity : nil
                    )
                    .foregroundStyle(
                        isSelected
                            ? BlixTheme.paperIvory
                            : (isHovered ? BlixTheme.silverInk : BlixTheme.warmStone)
                    )
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(isSelected ? indicatorColor : Color.clear)
                            .frame(height: 1.5)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .blixCursor(.pointingHand)
                .onHover { hovering in
                    hoveredValue = hovering ? option.value : (hoveredValue == option.value ? nil : hoveredValue)
                }
            }
        }
    }
}

// MARK: - Segmented Control (Flat Ivory + Elevated Plate Selection)

struct BlixSegmentedControl<Selection: Hashable>: View {
    @Binding var selection: Selection
    let options: [BlixSegmentOption<Selection>]
    var accentColor: Color = BlixTheme.paperIvory
    var activeFill: Color = BlixTheme.elevatedBg
    var compact: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredValue: Selection?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = selection == option.value
                let isHovered = hoveredValue == option.value
                let resolvedIcon = isSelected ? (option.activeIcon ?? option.icon) : option.icon
                Button {
                    guard selection != option.value else { return }
                    withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                        selection = option.value
                    }
                    BlixFeedback.shared.dialDetent()
                } label: {
                    HStack(spacing: 4) {
                        if let resolvedIcon {
                            BlixIconView(
                                icon: resolvedIcon,
                                size: compact ? 12 : 13,
                                isActive: isSelected,
                                weight: isSelected ? .semibold : .medium
                            )
                        }
                        if !option.title.isEmpty {
                            Text(option.title)
                                .font((compact ? BlixType.bodySmall : BlixType.body).weight(isSelected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(
                        isSelected
                            ? accentColor
                            : (isHovered ? BlixTheme.silverInk : BlixTheme.warmStone)
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, compact ? 8 : 10)
                    .padding(.vertical, compact ? 4 : 6)
                    .background(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusControl - 1)
                            .fill(
                                isSelected
                                    ? activeFill
                                    : (isHovered ? BlixTheme.hoverFill : Color.clear)
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusControl - 1)
                            .stroke(isSelected ? BlixTheme.strongBorder : Color.clear, lineWidth: 0.75)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl - 1))
                }
                .buttonStyle(.plain)
                .blixCursor(.pointingHand)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .onHover { hovering in
                    hoveredValue = hovering ? option.value : (hoveredValue == option.value ? nil : hoveredValue)
                }
            }
        }
        .padding(2)
        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
        )
    }
}

// MARK: - Unified Precision Keycap Button (Restrained Ivory Active State)

enum BlixButtonStyle {
    case ghost
    case subtle
    case prominent
    case destructive
}

struct BlixPillButton: View {
    let title: String?
    var icon: BlixIcon? = nil
    var style: BlixButtonStyle = .subtle
    var isActive: Bool = false
    var isDisabled: Bool = false
    var compact: Bool = false
    var expandWidth: Bool = false
    var activeIndicator: Color? = nil
    var showActiveDot: Bool = true
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    init(
        _ title: String? = nil,
        icon: BlixIcon? = nil,
        style: BlixButtonStyle = .subtle,
        isActive: Bool = false,
        isDisabled: Bool = false,
        compact: Bool = false,
        expandWidth: Bool = false,
        activeIndicator: Color? = nil,
        showActiveDot: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.style = style
        self.isActive = isActive
        self.isDisabled = isDisabled
        self.compact = compact
        self.expandWidth = expandWidth
        self.activeIndicator = activeIndicator
        self.showActiveDot = showActiveDot
        self.action = action
    }

    init(
        _ title: String? = nil,
        icon: String,
        style: BlixButtonStyle = .subtle,
        isActive: Bool = false,
        isDisabled: Bool = false,
        compact: Bool = false,
        expandWidth: Bool = false,
        activeIndicator: Color? = nil,
        showActiveDot: Bool = true,
        action: @escaping () -> Void
    ) {
        self.init(
            title,
            icon: .sf(icon),
            style: style,
            isActive: isActive,
            isDisabled: isDisabled,
            compact: compact,
            expandWidth: expandWidth,
            activeIndicator: activeIndicator,
            showActiveDot: showActiveDot,
            action: action
        )
    }

    private var isIconOnly: Bool {
        title == nil || title?.isEmpty == true
    }

    private var foregroundColor: Color {
        if isDisabled {
            return BlixTheme.mutedStone
        }
        switch style {
        case .prominent:
            return BlixTheme.paperBright
        case .destructive:
            return BlixTheme.safelightCrimson
        case .subtle:
            return isActive
                ? BlixTheme.paperIvory
                : (isHovering ? BlixTheme.paperIvory : BlixTheme.silverInk)
        case .ghost:
            return isActive
                ? BlixTheme.paperIvory
                : (isHovering ? BlixTheme.paperIvory : BlixTheme.warmStone)
        }
    }

    private var backgroundColor: Color {
        if isDisabled {
            return style == .prominent ? BlixTheme.elevatedBg.opacity(0.6) : Color.clear
        }
        switch style {
        case .prominent:
            return isHovering ? BlixTheme.vermilionHover : BlixTheme.vermilionFill
        case .destructive:
            return isHovering
                ? BlixTheme.safelightCrimson.opacity(0.20)
                : BlixTheme.safelightCrimson.opacity(0.11)
        case .subtle:
            if isActive {
                return isHovering ? BlixTheme.controlHoverBg : BlixTheme.elevatedBg
            }
            return isHovering ? BlixTheme.elevatedBg : BlixTheme.cardBg
        case .ghost:
            if isActive {
                return isHovering ? BlixTheme.controlHoverBg : BlixTheme.elevatedBg
            }
            return isHovering ? BlixTheme.hoverFill : Color.clear
        }
    }

    private var borderColor: Color {
        if isDisabled {
            return style == .subtle ? BlixTheme.hairline : Color.clear
        }
        switch style {
        case .prominent:
            return Color.white.opacity(isHovering ? 0.20 : 0.14)
        case .destructive:
            return BlixTheme.safelightCrimson.opacity(0.38)
        case .subtle:
            return isActive ? BlixTheme.strongBorder : BlixTheme.subtleBorder
        case .ghost:
            return isActive ? BlixTheme.strongBorder : Color.clear
        }
    }

    var body: some View {
        let canShowIndicator = isActive && showActiveDot && !isDisabled && (style == .subtle || style == .ghost)
        let showSideDot = canShowIndicator && !isIconOnly && activeIndicator != nil
        let showBottomLED = canShowIndicator && isIconOnly
        let bottomLEDColor = activeIndicator ?? BlixTheme.paperIvory.opacity(0.85)
        let iconSize: CGFloat = isIconOnly ? 14 : (compact ? 13 : 14)

        Button(action: action) {
            HStack(spacing: 5) {
                if showSideDot, let dotColor = activeIndicator {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 4, height: 4)
                }
                if let icon {
                    BlixIconView(
                        icon: icon,
                        size: iconSize,
                        isActive: isActive && !isDisabled,
                        weight: style == .prominent ? .semibold : .medium
                    )
                }
                if let title = title, !title.isEmpty {
                    Text(title)
                        .font((compact ? BlixType.bodySmall : BlixType.body).weight(style == .prominent ? .semibold : .medium))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, isIconOnly ? (compact ? 6 : 8) : (compact ? 10 : 12))
            .frame(maxWidth: expandWidth ? .infinity : nil)
            .frame(height: compact ? BlixTheme.controlHeightCompact : BlixTheme.controlHeightRegular)
            .background(backgroundColor, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
            .overlay(alignment: .bottom) {
                if showBottomLED {
                    Rectangle()
                        .fill(bottomLEDColor)
                        .frame(width: 12, height: 1.5)
                        .padding(.bottom, 1)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .stroke(borderColor, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .fixedSize(horizontal: !expandWidth, vertical: true)
        .blixCursor(.pointingHand, isEnabled: !isDisabled)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isHovering = hovering
            }
        }
    }
}

// MARK: - Section Card (Flat Plate for Modal Sheets)

struct BlixSectionCard<Content: View>: View {
    let title: String?
    var trailing: AnyView? = nil
    @ViewBuilder let content: () -> Content

    init(
        title: String? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.trailing = nil
        self.content = content
    }

    init<Trailing: View>(
        title: String,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.trailing = AnyView(trailing())
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title = title {
                HStack(alignment: .center, spacing: 8) {
                    Group {
                        if title.containsCJK {
                            Text(title)
                                .font(BlixType.bodySmall.weight(.semibold))
                        } else {
                            Text(title)
                                .blixEngraving(size: 10, tracking: 0.5, uppercase: true)
                        }
                    }
                    .foregroundStyle(BlixTheme.silverInk)
                    Spacer()
                    if let trailing = trailing {
                        trailing
                    }
                }
            }

            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BlixTheme.cardBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusPanel))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                .stroke(BlixTheme.hairline, lineWidth: 0.75)
        )
    }
}

// MARK: - Unified Mechanical Dial Rail & Legacy BlixSlider Bridge (§2.1)

/// Strictly three unified mechanical slider appearances across the entire Darkroom.
enum BlixDialAppearance: Equatable {
    /// Scrolling vernier ruler beneath a fixed central vermilion indicator needle (Exposure, Straighten).
    case hero
    /// Standard 2pt hairline rail + calibrated major/minor ticks + flat 6x14pt ivory pick thumb.
    case rail
    /// Identical to `.rail` with a 2pt semantic chroma strip directly beneath the hairline track.
    case chromaRail
}

/// Preserved visual token enum for call-site compatibility; maps internally to strictly 3 `BlixDialAppearance`s.
enum BlixSliderVisual {
    case standard
    case exposureDial
    case straightenDial
    case contrast
    case highlights
    case shadows
    case shadowLift
    case filmFade
    case saturation
    case lensVignette
    case halation
    case blackMist
    case microContrast
    case silverGrain
    case emulsion(Color)
}

/// Unified mechanical slider control implementing all 3 `BlixDialAppearance` variants with shared
/// detent magnetism, Option 0.1x precision, double-click reset, non-greedy hover scroll,
/// keyboard arrows, VoiceOver adjustable actions, and accurate `onEditingChanged` bracketing.
struct BlixDialRail: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let defaultValue: Float
    let format: String
    var multiplier: Float = 1.0
    var displayOffset: Float = 0.0
    var appearance: BlixDialAppearance = .rail
    var chromaColors: [Color]? = nil
    var isProtractor: Bool = false
    var icon: String? = nil
    var indicatorColor: Color = BlixTheme.vermilion
    var onEditingChanged: ((Bool) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @StateObject private var scrollMonitor = BlixHoverScrollMonitor()

    @State private var isDragging = false
    @State private var isHovering = false
    @State private var isScrollEditing = false
    @State private var scrollEndWorkItem: DispatchWorkItem?
    @State private var hasOpenEditTransaction = false
    @State private var pendingTapCommitWorkItem: DispatchWorkItem?
    @State private var isAwaitingDoubleTapRelease = false

    @State private var dragRawNormalized: CGFloat = 0
    @State private var lastDragX: CGFloat = 0
    @State private var lastDragTime: CFAbsoluteTime = 0
    @State private var lastSnapTarget: CGFloat? = nil
    @State private var lastHeroTickIndex: Int? = nil
    @State private var lastTapTime: CFAbsoluteTime = 0
    @State private var lastTapX: CGFloat = 0

    private var span: Float {
        max(0.0001, range.upperBound - range.lowerBound)
    }

    private var isBipolar: Bool {
        range.lowerBound < 0 && range.upperBound > 0
    }

    private var normalizedValue: CGFloat {
        CGFloat(max(0, min(1, (value - range.lowerBound) / span)))
    }

    private var normalizedDefault: CGFloat {
        CGFloat(max(0, min(1, (defaultValue - range.lowerBound) / span)))
    }

    private var normalizedZero: CGFloat {
        CGFloat(max(0, min(1, (0 - range.lowerBound) / span)))
    }

    private var isModified: Bool {
        abs(value - defaultValue) > 0.001
    }

    private var formattedValue: String {
        String(format: format, value * multiplier + displayOffset)
    }

    /// Major magnetic snap positions in normalized [0, 1] space: defaultValue + major 25% ticks
    /// (plus integer EV / 15° stops on `.hero`).
    private var snapTargets: [CGFloat] {
        var targets: [CGFloat] = [normalizedDefault, 0.0, 0.25, 0.5, 0.75, 1.0]
        if appearance == .hero {
            if isProtractor {
                for deg in stride(from: -45.0, through: 45.0, by: 15.0) {
                    let norm = CGFloat((Float(deg) - range.lowerBound) / span)
                    if norm >= 0 && norm <= 1 { targets.append(norm) }
                }
            } else {
                for ev in stride(from: -4.0, through: 4.0, by: 1.0) {
                    let norm = CGFloat((Float(ev) - range.lowerBound) / span)
                    if norm >= 0 && norm <= 1 { targets.append(norm) }
                }
            }
        }
        return targets
    }

    var body: some View {
        VStack(spacing: appearance == .hero ? 6 : 4) {
            headerRow

            Group {
                switch appearance {
                case .hero:
                    heroVernierBody
                case .rail, .chromaRail:
                    flatRailBody
                }
            }
            .focusable(true)
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                handleKeyStep(press)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(formattedValue)
            .accessibilityAdjustableAction { direction in
                let delta = span * 0.05 * (direction == .increment ? 1 : -1)
                commitDiscreteChange(to: clampValue(value + delta))
            }
        }
        .onDisappear {
            cleanupOnDisappear()
        }
    }

    // MARK: - Header Row (Flat Engraving Typography, Zero Red Dots)

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 6) {
            HStack(alignment: .center, spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(BlixType.caption.weight(.medium))
                        .foregroundStyle(
                            isDragging || isHovering || isFocused
                                ? BlixTheme.paperIvory
                                : (isModified ? BlixTheme.silverInk : BlixTheme.warmStone)
                        )
                        .frame(width: 12, alignment: .center)
                }
                Text(title)
                    .font(BlixType.body.weight(appearance == .hero ? .semibold : .medium))
                    .foregroundStyle(
                        isDragging || isHovering || isFocused || isModified || appearance == .hero
                            ? BlixTheme.paperIvory
                            : BlixTheme.silverInk
                    )
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                resetToDefault()
            }

            Spacer()

            Text(formattedValue)
                .blixEngraving(size: 10, tracking: 0.3)
                .contentTransition(.numericText(value: Double(value)))
                .foregroundStyle(
                    isDragging || isFocused
                        ? BlixTheme.paperBright
                        : (isModified ? BlixTheme.paperIvory : BlixTheme.warmStone)
                )
                .padding(.horizontal, isDragging || isFocused ? 5 : 0)
                .padding(.vertical, isDragging || isFocused ? 1 : 0)
                .background(
                    (isDragging || isFocused) ? BlixTheme.recessBg : Color.clear,
                    in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                        .stroke((isDragging || isFocused) ? BlixTheme.strongBorder : Color.clear, lineWidth: 0.6)
                )
                .animation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion), value: isDragging)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    resetToDefault()
                }
        }
    }

    // MARK: - Appearance 1: Hero Vernier Dial (Scrolling Ruler + Fixed Central Vermilion Needle)

    private var heroVernierBody: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = geo.size.height
            let centerX = w * 0.5
            // Visible span across dial width: +-2.5 EV (5 EV total) or +-22.5° (45° total)
            let visibleSpan: CGFloat = isProtractor ? 45.0 : 5.0
            let ptsPerUnit = w / visibleSpan

            ZStack {
                // Flat recessed matte dial bay (zero metallic gradients)
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .fill(BlixTheme.recessBg)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Color.black.opacity(0.45))
                            .frame(height: 1)
                            .allowsHitTesting(false)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                            .stroke(
                                isDragging || isFocused
                                    ? BlixTheme.strongBorder
                                    : (isHovering ? BlixTheme.subtleBorder.opacity(1.2) : BlixTheme.subtleBorder),
                                lineWidth: isFocused ? 1.0 : 0.75
                            )
                    )

                // Scrolling calibrated vernier ruler + zero displacement bar
                Canvas { ctx, size in
                    let midX = size.width * 0.5
                    let currentVal = CGFloat(value)
                    let minBound = CGFloat(range.lowerBound)
                    let maxBound = CGFloat(range.upperBound)

                    // Flat ivory displacement bar connecting 0 mark to central indicator needle
                    let zeroScreenX = midX + (0 - currentVal) * ptsPerUnit
                    let barLeft = max(2, min(midX, zeroScreenX))
                    let barRight = min(size.width - 2, max(midX, zeroScreenX))
                    if barRight - barLeft > 0.5 {
                        let barRect = CGRect(x: barLeft, y: size.height - 4, width: barRight - barLeft, height: 2)
                        ctx.fill(Path(barRect), with: .color(BlixTheme.paperIvory.opacity(isDragging ? 0.72 : 0.55)))
                    }

                    // Tick spacing: Exposure = 1/3 EV minor, 1 EV major; Protractor = 2.5° minor, 15° major
                    let stepUnit: CGFloat = isProtractor ? 2.5 : (1.0 / 3.0)
                    let majorEvery: Int = isProtractor ? 6 : 3
                    let minIdx = Int(ceil(minBound / stepUnit))
                    let maxIdx = Int(floor(maxBound / stepUnit))

                    for idx in minIdx...maxIdx {
                        let tickVal = CGFloat(idx) * stepUnit
                        let x = midX + (tickVal - currentVal) * ptsPerUnit
                        if x < 4 || x > size.width - 4 { continue }

                        let edgeNorm = abs(x - midX) / max(1, midX)
                        let fade = max(0.22, 1.0 - edgeNorm * edgeNorm * 0.65)
                        let isZero = (idx == 0)
                        let isMajor = (idx % majorEvery == 0)

                        let tickTop: CGFloat = isZero ? 16.0 : (isMajor ? 17.5 : 21.0)
                        let tickBot: CGFloat = size.height - 4.5

                        var path = Path()
                        path.move(to: CGPoint(x: x, y: tickTop))
                        path.addLine(to: CGPoint(x: x, y: tickBot))

                        if isZero {
                            ctx.stroke(path, with: .color(BlixTheme.paperIvory.opacity(0.90 * fade)), lineWidth: 1.25)
                        } else if isMajor {
                            ctx.stroke(path, with: .color(BlixTheme.paperIvory.opacity(0.55 * fade)), lineWidth: 1.0)
                        } else {
                            ctx.stroke(path, with: .color(Color.white.opacity(0.20 * fade)), lineWidth: 0.75)
                        }

                        if isMajor && x > 16 && x < size.width - 16 {
                            let labelStr: String
                            if isProtractor {
                                let deg = Int(round(tickVal))
                                labelStr = deg == 0 ? "0" : (deg > 0 ? "+\(deg)" : "\(deg)")
                            } else {
                                let ev = Int(round(tickVal))
                                labelStr = ev == 0 ? "0" : (ev > 0 ? "+\(ev)" : "\(ev)")
                            }
                            let labelText = Text(labelStr)
                                .font(BlixType.engraving(size: 10))
                                .foregroundStyle((isZero ? BlixTheme.paperIvory : BlixTheme.warmStone).opacity(fade))
                            ctx.draw(labelText, at: CGPoint(x: x, y: 8.0), anchor: .center)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                .allowsHitTesting(false)

                // Fixed central indicator pip + needle shaft strictly below numeric label row (never slices through "0")
                VStack(spacing: 0) {
                    Spacer()
                        .frame(height: 13.5)
                    VernierPip()
                        .fill(indicatorColor)
                        .frame(width: 5.5, height: 3.0)
                    Rectangle()
                        .fill(indicatorColor)
                        .frame(width: 1.5, height: max(1, h - 18.0))
                    Spacer(minLength: 0)
                }
                .frame(width: 8, height: h)
                .position(x: centerX, y: h * 0.5)
                .allowsHitTesting(false)
            }
            .frame(height: 32)
            .contentShape(Rectangle())
            .blixCursor(isDragging ? .closedHand : .openHand)
            .onHover { hovering in
                handleHover(hovering, width: w)
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        handleHeroDrag(drag, width: w, visibleSpan: visibleSpan)
                    }
                    .onEnded { drag in
                        handleDragEnded(drag)
                    }
            )
        }
        .frame(height: 32)
    }

    // MARK: - Appearances 2 & 3: Flat Hairline Rail & Chroma Rail

    private var flatRailBody: some View {
        let isChroma = (appearance == .chromaRail && (chromaColors?.isEmpty == false))
        let totalHeight: CGFloat = isChroma ? 22 : 20
        let trackY: CGFloat = 7
        let thumbW: CGFloat = 6
        let thumbH: CGFloat = 14

        return GeometryReader { geo in
            let w = max(1, geo.size.width)
            let insetX: CGFloat = thumbW * 0.5
            let usableW = max(1, w - thumbW)
            let thumbX = insetX + normalizedValue * usableW
            let zeroX = insetX + normalizedZero * usableW

            ZStack(alignment: .topLeading) {
                // Calibrated major (every 25%) & minor ticks engraved beneath the track
                Canvas { ctx, size in
                    let tickTop: CGFloat = isChroma ? 14.5 : 12.5
                    let subdivisions = 16
                    for i in 0...subdivisions {
                        let frac = CGFloat(i) / CGFloat(subdivisions)
                        let x = insetX + frac * usableW
                        let isMajor = (i % 4 == 0)
                        let isDefaultTick = abs(frac - normalizedDefault) < 0.01
                        let tickLen: CGFloat = isMajor ? 4.0 : 2.0

                        var p = Path()
                        p.move(to: CGPoint(x: x, y: tickTop))
                        p.addLine(to: CGPoint(x: x, y: tickTop + tickLen))

                        let color: Color = isDefaultTick
                            ? BlixTheme.paperIvory.opacity(0.55)
                            : (isMajor ? Color.white.opacity(0.28) : Color.white.opacity(0.12))
                        ctx.stroke(p, with: .color(color), lineWidth: isMajor ? 0.9 : 0.7)
                    }

                    // If defaultValue sits off a 6.25% tick (e.g., film recipe default), engrave a dedicated home tick
                    let nearestGrid = round(normalizedDefault * CGFloat(subdivisions)) / CGFloat(subdivisions)
                    if abs(nearestGrid - normalizedDefault) >= 0.01 {
                        let dx = insetX + normalizedDefault * usableW
                        var p = Path()
                        p.move(to: CGPoint(x: dx, y: tickTop))
                        p.addLine(to: CGPoint(x: dx, y: tickTop + 4.5))
                        ctx.stroke(p, with: .color(BlixTheme.paperIvory.opacity(0.55)), lineWidth: 1.0)
                    }
                }
                .allowsHitTesting(false)

                // 2pt flat hairline track
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.white.opacity(isFocused ? 0.22 : 0.14))
                    .frame(width: usableW, height: 2)
                    .offset(x: insetX, y: trackY - 1)

                // Active ivory fill (bipolar from center outward; unipolar from left)
                if isBipolar {
                    let fillLeft = min(zeroX, thumbX)
                    let fillW = abs(thumbX - zeroX)
                    if fillW > 0.5 {
                        Rectangle()
                            .fill(BlixTheme.paperIvory.opacity(isDragging ? 0.80 : 0.55))
                            .frame(width: fillW, height: 2)
                            .offset(x: fillLeft, y: trackY - 1)
                    }
                } else {
                    let fillW = max(0, thumbX - insetX)
                    if fillW > 0.5 {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(BlixTheme.paperIvory.opacity(isDragging ? 0.80 : 0.55))
                            .frame(width: fillW, height: 2)
                            .offset(x: insetX, y: trackY - 1)
                    }
                }

                // `.chromaRail` 2pt semantic color strip directly beneath the hairline track
                if isChroma, let colors = chromaColors {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(
                            LinearGradient(
                                colors: colors,
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .opacity(0.85)
                        .frame(width: usableW, height: 2)
                        .offset(x: insetX, y: trackY + 2.5)
                }

                // Flat 6x14pt ivory "pick" thumb with subtle 1pt shadow (zero metallic gradient)
                RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                    .fill(isDragging || isHovering ? BlixTheme.paperBright : BlixTheme.paperIvory)
                    .frame(width: thumbW, height: thumbH)
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                            .stroke(
                                isFocused ? BlixTheme.paperBright : BlixTheme.obsidianBg.opacity(0.85),
                                lineWidth: isFocused ? 1.0 : 0.75
                            )
                    )
                    .overlay(
                        Rectangle()
                            .fill(BlixTheme.obsidianBg.opacity(0.35))
                            .frame(width: 1, height: thumbH - 6)
                    )
                    .shadow(color: Color.black.opacity(0.45), radius: 1, y: 1)
                    .position(x: max(insetX, min(w - insetX, thumbX)), y: trackY)
            }
            .frame(height: totalHeight)
            .contentShape(Rectangle())
            .blixCursor(.resizeLeftRight)
            .onHover { hovering in
                handleHover(hovering, width: usableW)
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        handleRailDrag(drag, insetX: insetX, usableW: usableW)
                    }
                    .onEnded { drag in
                        handleDragEnded(drag)
                    }
            )
        }
        .frame(height: totalHeight)
    }

    // MARK: - Mechanical Drag, Magnetism & Option 0.1x Precision

    private func handleHeroDrag(_ drag: DragGesture.Value, width w: CGFloat, visibleSpan: CGFloat) {
        let now = CFAbsoluteTimeGetCurrent()
        let isOption = NSEvent.modifierFlags.contains(.option)

        if !isDragging {
            finishScrollEditingIfNeeded()
            flushPendingTapCommitIfNeeded()
            isDragging = true
            isAwaitingDoubleTapRelease = false
            dragRawNormalized = normalizedValue
            lastDragX = drag.location.x
            lastDragTime = now
            lastSnapTarget = nearestSnapTarget(for: dragRawNormalized)
            lastHeroTickIndex = heroMinorTickIndex(for: value)
            beginEditTransactionIfNeeded()
            return
        }

        let dx = drag.location.x - lastDragX
        let dt = max(0.008, now - lastDragTime)
        let velocity = abs(dx) / CGFloat(dt)
        lastDragX = drag.location.x
        lastDragTime = now

        let sensitivity: CGFloat = isOption ? 0.1 : 1.0
        // 1:1 physical coupling with the visible vernier scale; dragging right increases value
        let deltaVal = (dx / max(1, w)) * visibleSpan * sensitivity
        let deltaNorm = deltaVal / CGFloat(span)
        dragRawNormalized = max(0, min(1, dragRawNormalized + deltaNorm))

        applyNormalizedWithMagnetism(dragRawNormalized, isOption: isOption, velocity: velocity, emitHeroTicks: true)
    }

    private func handleRailDrag(_ drag: DragGesture.Value, insetX: CGFloat, usableW: CGFloat) {
        let now = CFAbsoluteTimeGetCurrent()
        let isOption = NSEvent.modifierFlags.contains(.option)

        if !isDragging {
            finishScrollEditingIfNeeded()
            let isSecondTapCandidate = (now - lastTapTime < 0.28)
                && abs(drag.location.x - lastTapX) < 10.0
                && hasOpenEditTransaction

            isDragging = true
            lastDragX = drag.location.x
            lastDragTime = now

            if isSecondTapCandidate {
                // Keep the original pre-tap-1 edit transaction open so double-clicking emits strictly 1 Undo step
                pendingTapCommitWorkItem?.cancel()
                pendingTapCommitWorkItem = nil
                isAwaitingDoubleTapRelease = true
                dragRawNormalized = normalizedValue
                lastSnapTarget = nearestSnapTarget(for: dragRawNormalized)
                return
            }

            flushPendingTapCommitIfNeeded()
            isAwaitingDoubleTapRelease = false
            beginEditTransactionIfNeeded()

            if isOption {
                // Holding Option before clicking enters pure relative 0.1x fine-tuning without jumping
                dragRawNormalized = normalizedValue
                lastSnapTarget = nearestSnapTarget(for: dragRawNormalized)
            } else {
                let clickedNorm = max(0, min(1, (drag.location.x - insetX) / max(1, usableW)))
                dragRawNormalized = clickedNorm
                lastSnapTarget = nil
                applyNormalizedWithMagnetism(clickedNorm, isOption: false, velocity: 0, emitHeroTicks: false)
            }
            return
        }

        if isAwaitingDoubleTapRelease {
            guard abs(drag.translation.width) >= 3.0 else { return }
            isAwaitingDoubleTapRelease = false
        }

        let dx = drag.location.x - lastDragX
        let dt = max(0.008, now - lastDragTime)
        let velocity = abs(dx) / CGFloat(dt)
        lastDragX = drag.location.x
        lastDragTime = now

        let sensitivity: CGFloat = isOption ? 0.1 : 1.0
        let deltaNorm = (dx / max(1, usableW)) * sensitivity
        dragRawNormalized = max(0, min(1, dragRawNormalized + deltaNorm))

        applyNormalizedWithMagnetism(dragRawNormalized, isOption: isOption, velocity: velocity, emitHeroTicks: false)
    }

    private func handleDragEnded(_ drag: DragGesture.Value) {
        let now = CFAbsoluteTimeGetCurrent()
        let wasTap = abs(drag.translation.width) < 3.0 && abs(drag.translation.height) < 3.0
        let isDoubleTap = wasTap && (
            isAwaitingDoubleTapRelease
            || ((now - lastTapTime < 0.28) && abs(drag.startLocation.x - lastTapX) < 10.0)
        )

        isDragging = false
        isAwaitingDoubleTapRelease = false

        if isDoubleTap {
            lastTapTime = 0
            pendingTapCommitWorkItem?.cancel()
            pendingTapCommitWorkItem = nil
            // Reset inside the single open pre-double-click transaction (1 Undo step restoring original value)
            beginEditTransactionIfNeeded()
            withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                value = defaultValue
            }
            BlixFeedback.shared.dialDetent()
            endEditTransactionIfNeeded()
            return
        }

        if wasTap {
            lastTapTime = now
            lastTapX = drag.startLocation.x
            if appearance == .hero {
                // Hero tap does not alter value; close immediately so straighten grid never lingers
                endEditTransactionIfNeeded()
            } else {
                // Hold the tap-1 transaction briefly across the double-click window to coalesce track double-clicks
                schedulePendingTapCommit()
            }
        } else {
            lastTapTime = 0
            endEditTransactionIfNeeded()
        }
    }

    private func beginEditTransactionIfNeeded() {
        guard !hasOpenEditTransaction else { return }
        hasOpenEditTransaction = true
        onEditingChanged?(true)
    }

    private func endEditTransactionIfNeeded() {
        pendingTapCommitWorkItem?.cancel()
        pendingTapCommitWorkItem = nil
        guard hasOpenEditTransaction else { return }
        hasOpenEditTransaction = false
        onEditingChanged?(false)
    }

    private func schedulePendingTapCommit() {
        pendingTapCommitWorkItem?.cancel()
        let item = DispatchWorkItem { [self] in
            endEditTransactionIfNeeded()
        }
        pendingTapCommitWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: item)
    }

    private func flushPendingTapCommitIfNeeded() {
        if pendingTapCommitWorkItem != nil {
            endEditTransactionIfNeeded()
        }
    }

    private func applyNormalizedWithMagnetism(
        _ rawNorm: CGFloat,
        isOption: Bool,
        velocity: CGFloat,
        emitHeroTicks: Bool
    ) {
        let clamped = max(0, min(1, rawNorm))
        var finalNorm = clamped

        if !isOption {
            if let snap = nearestSnapTarget(for: clamped) {
                finalNorm = snap
                if lastSnapTarget != snap {
                    lastSnapTarget = snap
                    BlixFeedback.shared.dialDetent(velocity: velocity)
                }
            } else {
                lastSnapTarget = nil
            }
        } else {
            lastSnapTarget = nil
        }

        let nextValue = range.lowerBound + Float(finalNorm) * span
        value = clampValue(nextValue)

        if emitHeroTicks {
            let tickIdx = heroMinorTickIndex(for: value)
            if tickIdx != lastHeroTickIndex {
                lastHeroTickIndex = tickIdx
                BlixFeedback.shared.dialDetent(velocity: velocity)
            }
        }
    }

    private func nearestSnapTarget(for norm: CGFloat) -> CGFloat? {
        let snapRadius: CGFloat = 0.015 // +-1.5% normalized magnetic zone
        var bestTarget: CGFloat? = nil
        var bestDist: CGFloat = snapRadius + 1
        for target in snapTargets {
            let dist = abs(norm - target)
            if dist <= snapRadius && dist < bestDist {
                bestDist = dist
                bestTarget = target
            }
        }
        return bestTarget
    }

    private func heroMinorTickIndex(for val: Float) -> Int {
        let step: Float = isProtractor ? 2.5 : (1.0 / 3.0)
        return Int(round(val / step))
    }

    // MARK: - Double-Click Reset, Keyboard, Hover Scroll & Cleanup

    private func resetToDefault() {
        finishScrollEditingIfNeeded()
        flushPendingTapCommitIfNeeded()
        guard abs(value - defaultValue) > 0.0001 else { return }
        beginEditTransactionIfNeeded()
        withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
            value = defaultValue
        }
        BlixFeedback.shared.dialDetent()
        endEditTransactionIfNeeded()
    }

    private func handleKeyStep(_ press: KeyPress) -> KeyPress.Result {
        let dir: Float = (press.key == .rightArrow) ? 1.0 : -1.0
        let step: Float
        if press.modifiers.contains(.shift) {
            step = appearance == .hero ? (isProtractor ? 5.0 : 0.5) : span * 0.10
        } else if press.modifiers.contains(.option) {
            step = appearance == .hero ? (isProtractor ? 0.1 : 0.02) : span * 0.002
        } else {
            step = appearance == .hero ? (isProtractor ? 0.5 : 0.1) : span * 0.01
        }
        commitDiscreteChange(to: clampValue(value + dir * step))
        return .handled
    }

    private func commitDiscreteChange(to next: Float) {
        finishScrollEditingIfNeeded()
        flushPendingTapCommitIfNeeded()
        guard abs(next - value) > 0.00001 else { return }
        beginEditTransactionIfNeeded()
        value = next
        BlixFeedback.shared.dialDetent()
        endEditTransactionIfNeeded()
    }

    private func handleHover(_ hovering: Bool, width: CGFloat) {
        withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
            isHovering = hovering
        }
        if hovering {
            scrollMonitor.onScroll = { payload in
                handleScroll(payload, width: width)
            }
            scrollMonitor.setActive(true)
        } else {
            scrollMonitor.setActive(false)
            finishScrollEditingIfNeeded()
        }
    }

    private func handleScroll(_ payload: BlixHoverScrollMonitor.ScrollPayload, width: CGFloat) -> Bool {
        if payload.isEnded {
            guard isScrollEditing else { return false }
            finishScrollEditingIfNeeded()
            return true
        }

        guard abs(payload.delta) > 0.001 else { return false }

        if !isScrollEditing {
            flushPendingTapCommitIfNeeded()
            isScrollEditing = true
            lastSnapTarget = nearestSnapTarget(for: normalizedValue)
            lastHeroTickIndex = heroMinorTickIndex(for: value)
            beginEditTransactionIfNeeded()
        }

        let normStep: CGFloat
        if payload.isPrecise {
            let scale: CGFloat = payload.isOption ? 0.25 : 1.0
            normStep = (payload.delta / max(180, width * 1.15)) * scale
        } else {
            let dir: CGFloat = payload.delta > 0 ? 1 : -1
            normStep = dir * (payload.isOption ? 0.004 : 0.02)
        }

        let nextNorm = max(0, min(1, normalizedValue + normStep))
        let velocity = abs(payload.delta) * 40.0
        applyNormalizedWithMagnetism(
            nextNorm,
            isOption: payload.isOption,
            velocity: velocity,
            emitHeroTicks: appearance == .hero
        )
        if appearance != .hero && !payload.isPrecise {
            BlixFeedback.shared.dialDetent(velocity: velocity)
        }

        scrollEndWorkItem?.cancel()
        let item = DispatchWorkItem { [self] in
            finishScrollEditingIfNeeded()
        }
        scrollEndWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: item)
        return true
    }

    private func finishScrollEditingIfNeeded() {
        scrollEndWorkItem?.cancel()
        scrollEndWorkItem = nil
        if isScrollEditing {
            isScrollEditing = false
            endEditTransactionIfNeeded()
        }
    }

    private func cleanupOnDisappear() {
        scrollMonitor.teardown()
        finishScrollEditingIfNeeded()
        isDragging = false
        isAwaitingDoubleTapRelease = false
        endEditTransactionIfNeeded()
    }

    private func clampValue(_ raw: Float) -> Float {
        max(range.lowerBound, min(range.upperBound, raw))
    }
}

private struct VernierPip: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Backward-compatible wrapper preserving all 15 `BlixSliderVisual` cases and exact parameter order,
/// routing internally to strictly 3 `BlixDialRail` appearances (`.hero`, `.rail`, `.chromaRail`).
struct BlixSlider: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let defaultValue: Float
    let format: String
    var multiplier: Float = 1.0
    var displayOffset: Float = 0.0
    var accentColor: Color = BlixTheme.paperIvory
    var negativeAccentColor: Color? = nil
    var icon: String? = nil
    var visual: BlixSliderVisual = .standard
    var indicatorColor: Color = BlixTheme.vermilion
    var onEditingChanged: ((Bool) -> Void)? = nil

    private var resolvedAppearance: BlixDialAppearance {
        switch visual {
        case .exposureDial, .straightenDial:
            return .hero
        case .emulsion:
            return .chromaRail
        default:
            return negativeAccentColor != nil ? .chromaRail : .rail
        }
    }

    private var resolvedChromaColors: [Color]? {
        if let neg = negativeAccentColor {
            return [neg, Color(white: 0.22), accentColor]
        }
        if case .emulsion(let stockOrTintColor) = visual {
            return [Color(white: 0.22), stockOrTintColor]
        }
        return nil
    }

    private var isProtractor: Bool {
        if case .straightenDial = visual { return true }
        return false
    }

    var body: some View {
        BlixDialRail(
            title: title,
            value: $value,
            range: range,
            defaultValue: defaultValue,
            format: format,
            multiplier: multiplier,
            displayOffset: displayOffset,
            appearance: resolvedAppearance,
            chromaColors: resolvedChromaColors,
            isProtractor: isProtractor,
            icon: icon,
            indicatorColor: indicatorColor,
            onEditingChanged: onEditingChanged
        )
    }
}

// MARK: - Split Toning Hue Slider (Flat Chroma Rail)

struct BlixHueSlider: View {
    let title: String
    @Binding var hue: Float
    var defaultHue: Float = 0.0
    var onEditingChanged: ((Bool) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @StateObject private var scrollMonitor = BlixHoverScrollMonitor()

    @State private var isDragging = false
    @State private var isHovering = false
    @State private var isScrollEditing = false
    @State private var scrollEndWorkItem: DispatchWorkItem?
    @State private var hasOpenEditTransaction = false
    @State private var pendingTapCommitWorkItem: DispatchWorkItem?
    @State private var isAwaitingDoubleTapRelease = false
    @State private var dragRawHue: CGFloat = 0
    @State private var lastDragX: CGFloat = 0
    @State private var lastDragTime: CFAbsoluteTime = 0
    @State private var lastSnapTarget: CGFloat? = nil
    @State private var lastTapTime: CFAbsoluteTime = 0
    @State private var lastTapX: CGFloat = 0

    private var currentColor: Color {
        Color(hue: Double(hue), saturation: 0.80, brightness: 0.90)
    }

    private var degreeString: String {
        "\(Int((hue * 360).rounded()))°"
    }

    private static let spectrumColors: [Color] = (0...6).map { i in
        Color(hue: Double(i) / 6.0, saturation: 0.78, brightness: 0.86)
    }

    var body: some View {
        let thumbW: CGFloat = 6
        let thumbH: CGFloat = 14
        let trackY: CGFloat = 7

        VStack(spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                Text(title)
                    .font(BlixType.body)
                    .foregroundStyle(isDragging || isHovering || isFocused ? BlixTheme.paperIvory : BlixTheme.silverInk)
                    .onTapGesture(count: 2) {
                        resetHue()
                    }
                Spacer()
                HStack(alignment: .center, spacing: 5) {
                    RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                        .fill(currentColor)
                        .frame(width: 8, height: 8)
                        .overlay(
                            RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                .stroke(Color.white.opacity(0.24), lineWidth: 0.5)
                        )
                    Text(degreeString)
                        .blixEngraving(size: 10, tracking: 0.3)
                        .contentTransition(.numericText(value: Double(hue)))
                        .foregroundStyle(isDragging || isFocused ? BlixTheme.paperBright : BlixTheme.silverInk)
                }
                .onTapGesture(count: 2) {
                    resetHue()
                }
            }

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let insetX = thumbW * 0.5
                let usableW = max(1, w - thumbW)
                let thumbX = insetX + CGFloat(max(0, min(1, hue))) * usableW

                ZStack(alignment: .topLeading) {
                    // Major & minor ticks beneath spectrum strip
                    Canvas { ctx, _ in
                        let tickTop: CGFloat = 14.5
                        for i in 0...12 {
                            let frac = CGFloat(i) / 12.0
                            let x = insetX + frac * usableW
                            let isMajor = (i % 3 == 0)
                            var p = Path()
                            p.move(to: CGPoint(x: x, y: tickTop))
                            p.addLine(to: CGPoint(x: x, y: tickTop + (isMajor ? 4.0 : 2.0)))
                            ctx.stroke(p, with: .color(Color.white.opacity(isMajor ? 0.28 : 0.12)), lineWidth: isMajor ? 0.9 : 0.7)
                        }
                    }
                    .allowsHitTesting(false)

                    // 2pt hairline rail
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.white.opacity(isFocused ? 0.22 : 0.14))
                        .frame(width: usableW, height: 2)
                        .offset(x: insetX, y: trackY - 1)

                    // 2pt full-spectrum chroma strip beneath rail
                    RoundedRectangle(cornerRadius: 1)
                        .fill(LinearGradient(colors: Self.spectrumColors, startPoint: .leading, endPoint: .trailing))
                        .opacity(0.88)
                        .frame(width: usableW, height: 2)
                        .offset(x: insetX, y: trackY + 2.5)

                    // Flat 6x14pt ivory pick thumb
                    RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                        .fill(isDragging || isHovering ? BlixTheme.paperBright : BlixTheme.paperIvory)
                        .frame(width: thumbW, height: thumbH)
                        .overlay(
                            RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                .stroke(isFocused ? BlixTheme.paperBright : BlixTheme.obsidianBg.opacity(0.85), lineWidth: isFocused ? 1.0 : 0.75)
                        )
                        .overlay(
                            Rectangle()
                                .fill(currentColor)
                                .frame(width: 2, height: thumbH - 6)
                        )
                        .shadow(color: Color.black.opacity(0.45), radius: 1, y: 1)
                        .position(x: max(insetX, min(w - insetX, thumbX)), y: trackY)
                }
                .frame(height: 22)
                .contentShape(Rectangle())
                .blixCursor(.resizeLeftRight)
                .onHover { hovering in
                    withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                        isHovering = hovering
                    }
                    if hovering {
                        scrollMonitor.onScroll = { payload in
                            handleScroll(payload, width: usableW)
                        }
                        scrollMonitor.setActive(true)
                    } else {
                        scrollMonitor.setActive(false)
                        finishScrollIfNeeded()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            handleDrag(drag, insetX: insetX, usableW: usableW)
                        }
                        .onEnded { drag in
                            handleDragEnd(drag)
                        }
                )
            }
            .frame(height: 22)
            .focusable(true)
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                let dir: Float = (press.key == .rightArrow) ? 1 : -1
                let step: Float = press.modifiers.contains(.shift) ? (15.0 / 360.0) : (press.modifiers.contains(.option) ? (1.0 / 360.0) : (3.0 / 360.0))
                let next = max(0, min(1, hue + dir * step))
                finishScrollIfNeeded()
                flushPendingTapCommitIfNeeded()
                beginEditTransactionIfNeeded()
                hue = next
                BlixFeedback.shared.dialDetent()
                endEditTransactionIfNeeded()
                return .handled
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(degreeString)
            .accessibilityAdjustableAction { direction in
                let step: Float = direction == .increment ? (15.0 / 360.0) : -(15.0 / 360.0)
                finishScrollIfNeeded()
                flushPendingTapCommitIfNeeded()
                beginEditTransactionIfNeeded()
                hue = max(0, min(1, hue + step))
                BlixFeedback.shared.dialDetent()
                endEditTransactionIfNeeded()
            }
        }
        .onDisappear {
            scrollMonitor.teardown()
            finishScrollIfNeeded()
            isDragging = false
            isAwaitingDoubleTapRelease = false
            endEditTransactionIfNeeded()
        }
    }

    private func handleDrag(_ drag: DragGesture.Value, insetX: CGFloat, usableW: CGFloat) {
        let now = CFAbsoluteTimeGetCurrent()
        let isOption = NSEvent.modifierFlags.contains(.option)
        if !isDragging {
            finishScrollIfNeeded()
            let isSecondTapCandidate = (now - lastTapTime < 0.28)
                && abs(drag.location.x - lastTapX) < 10.0
                && hasOpenEditTransaction

            isDragging = true
            lastDragX = drag.location.x
            lastDragTime = now

            if isSecondTapCandidate {
                pendingTapCommitWorkItem?.cancel()
                pendingTapCommitWorkItem = nil
                isAwaitingDoubleTapRelease = true
                dragRawHue = CGFloat(hue)
                return
            }

            flushPendingTapCommitIfNeeded()
            isAwaitingDoubleTapRelease = false
            beginEditTransactionIfNeeded()
            if isOption {
                dragRawHue = CGFloat(hue)
            } else {
                dragRawHue = max(0, min(1, (drag.location.x - insetX) / max(1, usableW)))
                applyHue(dragRawHue, isOption: false, velocity: 0)
            }
            return
        }
        if isAwaitingDoubleTapRelease {
            guard abs(drag.translation.width) >= 3.0 else { return }
            isAwaitingDoubleTapRelease = false
        }
        let dx = drag.location.x - lastDragX
        let dt = max(0.008, now - lastDragTime)
        let velocity = abs(dx) / CGFloat(dt)
        lastDragX = drag.location.x
        lastDragTime = now
        let scale: CGFloat = isOption ? 0.1 : 1.0
        dragRawHue = max(0, min(1, dragRawHue + (dx / max(1, usableW)) * scale))
        applyHue(dragRawHue, isOption: isOption, velocity: velocity)
    }

    private func handleDragEnd(_ drag: DragGesture.Value) {
        let now = CFAbsoluteTimeGetCurrent()
        let wasTap = abs(drag.translation.width) < 3.0 && abs(drag.translation.height) < 3.0
        let isDoubleTap = wasTap && (
            isAwaitingDoubleTapRelease
            || ((now - lastTapTime < 0.28) && abs(drag.startLocation.x - lastTapX) < 10.0)
        )

        isDragging = false
        isAwaitingDoubleTapRelease = false

        if isDoubleTap {
            lastTapTime = 0
            pendingTapCommitWorkItem?.cancel()
            pendingTapCommitWorkItem = nil
            beginEditTransactionIfNeeded()
            withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                hue = defaultHue
            }
            BlixFeedback.shared.dialDetent()
            endEditTransactionIfNeeded()
            return
        }

        if wasTap {
            lastTapTime = now
            lastTapX = drag.startLocation.x
            schedulePendingTapCommit()
        } else {
            lastTapTime = 0
            endEditTransactionIfNeeded()
        }
    }

    private func beginEditTransactionIfNeeded() {
        guard !hasOpenEditTransaction else { return }
        hasOpenEditTransaction = true
        onEditingChanged?(true)
    }

    private func endEditTransactionIfNeeded() {
        pendingTapCommitWorkItem?.cancel()
        pendingTapCommitWorkItem = nil
        guard hasOpenEditTransaction else { return }
        hasOpenEditTransaction = false
        onEditingChanged?(false)
    }

    private func schedulePendingTapCommit() {
        pendingTapCommitWorkItem?.cancel()
        let item = DispatchWorkItem { [self] in
            endEditTransactionIfNeeded()
        }
        pendingTapCommitWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: item)
    }

    private func flushPendingTapCommitIfNeeded() {
        if pendingTapCommitWorkItem != nil {
            endEditTransactionIfNeeded()
        }
    }

    private func applyHue(_ raw: CGFloat, isOption: Bool, velocity: CGFloat) {
        var final = max(0, min(1, raw))
        if !isOption {
            let majors: [CGFloat] = [0.0, 0.25, 0.5, 0.75, 1.0]
            if let snap = majors.first(where: { abs(final - $0) <= 0.015 }) {
                final = snap
                if lastSnapTarget != snap {
                    lastSnapTarget = snap
                    BlixFeedback.shared.dialDetent(velocity: velocity)
                }
            } else {
                lastSnapTarget = nil
            }
        } else {
            lastSnapTarget = nil
        }
        hue = Float(final)
    }

    private func resetHue() {
        finishScrollIfNeeded()
        flushPendingTapCommitIfNeeded()
        guard abs(hue - defaultHue) > 0.0001 else { return }
        beginEditTransactionIfNeeded()
        withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
            hue = defaultHue
        }
        BlixFeedback.shared.dialDetent()
        endEditTransactionIfNeeded()
    }

    private func handleScroll(_ payload: BlixHoverScrollMonitor.ScrollPayload, width: CGFloat) -> Bool {
        if payload.isEnded {
            guard isScrollEditing else { return false }
            finishScrollIfNeeded()
            return true
        }
        guard abs(payload.delta) > 0.001 else { return false }
        if !isScrollEditing {
            flushPendingTapCommitIfNeeded()
            isScrollEditing = true
            beginEditTransactionIfNeeded()
        }
        let step: CGFloat = payload.isPrecise
            ? (payload.delta / max(180, width * 1.2)) * (payload.isOption ? 0.25 : 1.0)
            : (payload.delta > 0 ? 1 : -1) * (payload.isOption ? 0.005 : 0.025)
        applyHue(CGFloat(hue) + step, isOption: payload.isOption, velocity: abs(payload.delta) * 40)
        if !payload.isPrecise {
            BlixFeedback.shared.dialDetent(velocity: abs(payload.delta) * 40)
        }
        scrollEndWorkItem?.cancel()
        let item = DispatchWorkItem { [self] in finishScrollIfNeeded() }
        scrollEndWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: item)
        return true
    }

    private func finishScrollIfNeeded() {
        scrollEndWorkItem?.cancel()
        scrollEndWorkItem = nil
        if isScrollEditing {
            isScrollEditing = false
            endEditTransactionIfNeeded()
        }
    }
}

// MARK: - Compact Mini Slider (Flat Mechanical Rail)

struct BlixMiniSlider: View {
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    var accentColor: Color = BlixTheme.paperIvory
    var onEditingChanged: ((Bool) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @StateObject private var scrollMonitor = BlixHoverScrollMonitor()

    @State private var isDragging = false
    @State private var isHovering = false
    @State private var isScrollEditing = false
    @State private var scrollEndWorkItem: DispatchWorkItem?
    @State private var dragRawNormalized: CGFloat = 0
    @State private var lastDragX: CGFloat = 0
    @State private var lastDragTime: CFAbsoluteTime = 0
    @State private var lastSnapTarget: CGFloat? = nil

    private var span: CGFloat {
        max(0.0001, range.upperBound - range.lowerBound)
    }

    private var normalizedValue: CGFloat {
        max(0, min(1, (value - range.lowerBound) / span))
    }

    var body: some View {
        let thumbW: CGFloat = 5
        let thumbH: CGFloat = 12
        let trackY: CGFloat = 7

        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let insetX = thumbW * 0.5
            let usableW = max(1, w - thumbW)
            let thumbX = insetX + normalizedValue * usableW

            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    let tickTop: CGFloat = 12
                    for i in 0...4 {
                        let x = insetX + (CGFloat(i) / 4.0) * usableW
                        var p = Path()
                        p.move(to: CGPoint(x: x, y: tickTop))
                        p.addLine(to: CGPoint(x: x, y: tickTop + 3.0))
                        ctx.stroke(p, with: .color(Color.white.opacity(0.22)), lineWidth: 0.75)
                    }
                }
                .allowsHitTesting(false)

                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.white.opacity(isFocused ? 0.22 : 0.14))
                    .frame(width: usableW, height: 2)
                    .offset(x: insetX, y: trackY - 1)

                RoundedRectangle(cornerRadius: 1)
                    .fill(accentColor.opacity(isDragging || isHovering ? 0.80 : 0.55))
                    .frame(width: max(0, thumbX - insetX), height: 2)
                    .offset(x: insetX, y: trackY - 1)

                RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                    .fill(isDragging || isHovering ? BlixTheme.paperBright : BlixTheme.paperIvory)
                    .frame(width: thumbW, height: thumbH)
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                            .stroke(isFocused ? BlixTheme.paperBright : BlixTheme.obsidianBg.opacity(0.85), lineWidth: 0.75)
                    )
                    .shadow(color: Color.black.opacity(0.45), radius: 1, y: 1)
                    .position(x: max(insetX, min(w - insetX, thumbX)), y: trackY)
            }
            .frame(height: 18)
            .contentShape(Rectangle())
            .blixCursor(.resizeLeftRight)
            .onHover { hovering in
                withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                    isHovering = hovering
                }
                if hovering {
                    scrollMonitor.onScroll = { payload in
                        handleScroll(payload, width: usableW)
                    }
                    scrollMonitor.setActive(true)
                } else {
                    scrollMonitor.setActive(false)
                    finishScrollIfNeeded()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let now = CFAbsoluteTimeGetCurrent()
                        let isOption = NSEvent.modifierFlags.contains(.option)
                        if !isDragging {
                            isDragging = true
                            lastDragX = drag.location.x
                            lastDragTime = now
                            onEditingChanged?(true)
                            if isOption {
                                dragRawNormalized = normalizedValue
                            } else {
                                dragRawNormalized = max(0, min(1, (drag.location.x - insetX) / max(1, usableW)))
                                applyNormalized(dragRawNormalized, isOption: false, velocity: 0)
                            }
                            return
                        }
                        let dx = drag.location.x - lastDragX
                        let dt = max(0.008, now - lastDragTime)
                        let velocity = abs(dx) / CGFloat(dt)
                        lastDragX = drag.location.x
                        lastDragTime = now
                        let scale: CGFloat = isOption ? 0.1 : 1.0
                        dragRawNormalized = max(0, min(1, dragRawNormalized + (dx / max(1, usableW)) * scale))
                        applyNormalized(dragRawNormalized, isOption: isOption, velocity: velocity)
                    }
                    .onEnded { _ in
                        if isDragging {
                            isDragging = false
                            onEditingChanged?(false)
                        }
                    }
            )
        }
        .frame(height: 18)
        .focusable(true)
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            let dir: CGFloat = (press.key == .rightArrow) ? 1 : -1
            let step = span * (press.modifiers.contains(.shift) ? 0.10 : 0.04)
            onEditingChanged?(true)
            value = max(range.lowerBound, min(range.upperBound, value + dir * step))
            BlixFeedback.shared.dialDetent()
            onEditingChanged?(false)
            return .handled
        }
        .accessibilityAdjustableAction { direction in
            let step = span * 0.08 * (direction == .increment ? 1 : -1)
            onEditingChanged?(true)
            value = max(range.lowerBound, min(range.upperBound, value + step))
            BlixFeedback.shared.dialDetent()
            onEditingChanged?(false)
        }
        .onDisappear {
            scrollMonitor.teardown()
            finishScrollIfNeeded()
            if isDragging {
                isDragging = false
                onEditingChanged?(false)
            }
        }
    }

    private func applyNormalized(_ raw: CGFloat, isOption: Bool, velocity: CGFloat) {
        var final = max(0, min(1, raw))
        if !isOption {
            let majors: [CGFloat] = [0.0, 0.25, 0.5, 0.75, 1.0]
            if let snap = majors.first(where: { abs(final - $0) <= 0.015 }) {
                final = snap
                if lastSnapTarget != snap {
                    lastSnapTarget = snap
                    BlixFeedback.shared.dialDetent(velocity: velocity)
                }
            } else {
                lastSnapTarget = nil
            }
        } else {
            lastSnapTarget = nil
        }
        value = range.lowerBound + final * span
    }

    private func handleScroll(_ payload: BlixHoverScrollMonitor.ScrollPayload, width: CGFloat) -> Bool {
        if payload.isEnded {
            guard isScrollEditing else { return false }
            finishScrollIfNeeded()
            return true
        }
        guard abs(payload.delta) > 0.001 else { return false }
        if !isScrollEditing {
            isScrollEditing = true
            onEditingChanged?(true)
        }
        let step: CGFloat = payload.isPrecise
            ? (payload.delta / max(120, width * 1.2)) * (payload.isOption ? 0.25 : 1.0)
            : (payload.delta > 0 ? 1 : -1) * (payload.isOption ? 0.01 : 0.05)
        applyNormalized(normalizedValue + step, isOption: payload.isOption, velocity: abs(payload.delta) * 40)
        scrollEndWorkItem?.cancel()
        let item = DispatchWorkItem { [self] in finishScrollIfNeeded() }
        scrollEndWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: item)
        return true
    }

    private func finishScrollIfNeeded() {
        scrollEndWorkItem?.cancel()
        scrollEndWorkItem = nil
        if isScrollEditing {
            isScrollEditing = false
            onEditingChanged?(false)
        }
    }
}

// MARK: - ASA-Style Horizontal Detent Dial (§2.2)

struct BlixDetentOption<Value: Hashable>: Identifiable {
    let value: Value
    let label: String
    var accessibilityLabel: String? = nil

    var id: Value { value }

    init(value: Value, label: String, accessibilityLabel: String? = nil) {
        self.value = value
        self.label = label
        self.accessibilityLabel = accessibilityLabel
    }
}

struct BlixDetentDial<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [BlixDetentOption<Value>]
    var isMonochrome: Bool = false
    var accentColor: Color = BlixTheme.paperIvory
    var indicatorColor: Color = BlixTheme.vermilion
    var accessibilityTitle: String = ""
    var onEditingChanged: ((Bool) -> Void)? = nil

    init(
        selection: Binding<Value>,
        options: [BlixDetentOption<Value>],
        isMonochrome: Bool = false,
        accentColor: Color = BlixTheme.paperIvory,
        indicatorColor: Color = BlixTheme.vermilion,
        accessibilityTitle: String = "",
        onEditingChanged: ((Bool) -> Void)? = nil
    ) {
        self._selection = selection
        self.options = options
        self.isMonochrome = isMonochrome
        self.accentColor = accentColor
        self.indicatorColor = indicatorColor
        self.accessibilityTitle = accessibilityTitle
        self.onEditingChanged = onEditingChanged
    }

    init(
        selection: Binding<Value>,
        options: [BlixDetentOption<Value>],
        isMonochrome: Bool = false,
        accentColor: Color = BlixTheme.paperIvory,
        accessibilityTitle: String,
        indicatorColor: Color,
        onEditingChanged: ((Bool) -> Void)? = nil
    ) {
        self._selection = selection
        self.options = options
        self.isMonochrome = isMonochrome
        self.accentColor = accentColor
        self.indicatorColor = indicatorColor
        self.accessibilityTitle = accessibilityTitle
        self.onEditingChanged = onEditingChanged
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @StateObject private var scrollMonitor = BlixHoverScrollMonitor()

    @State private var isDragging = false
    @State private var isHovering = false
    @State private var isScrollEditing = false
    @State private var scrollEndWorkItem: DispatchWorkItem?
    @State private var scrollAccumulator: CGFloat = 0

    @State private var dragStartIndex: Int = 0
    @State private var dragVisualResidual: CGFloat = 0
    @State private var lastDragX: CGFloat = 0
    @State private var lastDragTime: CFAbsoluteTime = 0

    private var selectedIndex: Int {
        options.firstIndex(where: { $0.value == selection }) ?? 0
    }

    private var currentOption: BlixDetentOption<Value>? {
        guard options.indices.contains(selectedIndex) else { return nil }
        return options[selectedIndex]
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = geo.size.height
            let visibleSlots = max(3, min(5, options.count))
            let maxLabelChars = options.map(\.label.count).max() ?? 4
            let minSlotWidth: CGFloat = maxLabelChars >= 8 ? 68 : (maxLabelChars >= 5 ? 58 : 50)
            let slotWidth = max(minSlotWidth, min(74, w / CGFloat(visibleSlots)))
            let stripOffset = (w * 0.5) - (CGFloat(selectedIndex) + 0.5) * slotWidth + dragVisualResidual

            ZStack(alignment: .leading) {
                // Recessed matte ASA dial window (zero gradients)
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .fill(BlixTheme.recessBg)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Color.black.opacity(0.45))
                            .frame(height: 1)
                            .allowsHitTesting(false)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                            .stroke(
                                isDragging || isFocused
                                    ? BlixTheme.strongBorder
                                    : (isHovering ? BlixTheme.subtleBorder.opacity(1.2) : BlixTheme.subtleBorder),
                                lineWidth: isFocused ? 1.0 : 0.75
                            )
                    )

                // Sliding detent scale strip
                HStack(spacing: 0) {
                    ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                        let dist = abs(index - selectedIndex)
                        let isSelected = (index == selectedIndex)
                        let opacity: Double = dist == 0 ? 1.0 : (dist == 1 ? 0.62 : 0.30)
                        let labelColor: Color = isSelected
                            ? (isMonochrome ? BlixTheme.paperIvory : accentColor)
                            : (isMonochrome ? BlixTheme.silverInk : BlixTheme.warmStone)

                        VStack(spacing: 3) {
                            Group {
                                if option.label.containsCJK {
                                    Text(option.label)
                                        .font(BlixType.caption.weight(.semibold))
                                } else {
                                    Text(option.label)
                                        .blixEngraving(size: 10, tracking: 0.3)
                                }
                            }
                            .frame(height: 13, alignment: .center)
                            .foregroundStyle(labelColor.opacity(opacity))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .padding(.horizontal, 3)

                            // Calibrated detent stop tick inside a fixed 5pt bay so selected & neighbor labels stay dead-level
                            Rectangle()
                                .fill((isSelected ? BlixTheme.paperIvory : Color.white.opacity(0.32)).opacity(opacity))
                                .frame(width: isSelected ? 1.25 : 0.75, height: isSelected ? 5 : 3.5)
                                .frame(height: 5, alignment: .bottom)
                        }
                        .frame(width: slotWidth, height: h - 4, alignment: .bottom)
                        .padding(.bottom, 3)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectIndex(index, velocity: 0)
                        }
                    }
                }
                .offset(x: stripOffset)
                .animation(
                    isDragging ? nil : BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion),
                    value: selectedIndex
                )
                .animation(
                    isDragging ? nil : BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion),
                    value: dragVisualResidual
                )
                .frame(width: w, height: h, alignment: .leading)
                .clipped()

                // Fixed central top indicator hairline needle + pip
                VStack(spacing: 0) {
                    VernierPip()
                        .fill(indicatorColor)
                        .frame(width: 6, height: 3.5)
                    Rectangle()
                        .fill(indicatorColor)
                        .frame(width: 1.5, height: 6)
                    Spacer(minLength: 0)
                }
                .frame(width: 8, height: h)
                .position(x: w * 0.5, y: h * 0.5 + 0.5)
                .allowsHitTesting(false)
            }
            .frame(height: 34)
            .contentShape(Rectangle())
            .blixCursor(isDragging ? .closedHand : .openHand)
            .onHover { hovering in
                withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                    isHovering = hovering
                }
                if hovering {
                    scrollMonitor.onScroll = { payload in
                        handleScroll(payload)
                    }
                    scrollMonitor.setActive(true)
                } else {
                    scrollMonitor.setActive(false)
                    finishScrollIfNeeded()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { drag in
                        handleDragChanged(drag, slotWidth: slotWidth)
                    }
                    .onEnded { _ in
                        handleDragEnded()
                    }
            )
        }
        .frame(height: 34)
        .focusable(true)
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            let delta = (press.key == .rightArrow) ? 1 : -1
            let nextIdx = max(0, min(options.count - 1, selectedIndex + delta))
            selectIndex(nextIdx, velocity: 0)
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(currentOption?.accessibilityLabel ?? currentOption?.label ?? "")
        .accessibilityAdjustableAction { direction in
            let delta = (direction == .increment) ? 1 : -1
            let nextIdx = max(0, min(options.count - 1, selectedIndex + delta))
            selectIndex(nextIdx, velocity: 0)
        }
        .onDisappear {
            scrollMonitor.teardown()
            finishScrollIfNeeded()
            if isDragging {
                isDragging = false
                dragVisualResidual = 0
                onEditingChanged?(false)
            }
        }
    }

    private func handleDragChanged(_ drag: DragGesture.Value, slotWidth: CGFloat) {
        guard !options.isEmpty else { return }
        let now = CFAbsoluteTimeGetCurrent()

        if !isDragging {
            finishScrollIfNeeded()
            isDragging = true
            dragStartIndex = selectedIndex
            lastDragX = drag.location.x
            lastDragTime = now
            onEditingChanged?(true)
        }

        let dx = drag.location.x - lastDragX
        let dt = max(0.008, now - lastDragTime)
        let velocity = abs(dx) / CGFloat(dt)
        lastDragX = drag.location.x
        lastDragTime = now

        // Direct physical strip manipulation: dragging left pulls higher-index stops under the fixed needle
        let floatIndex = CGFloat(dragStartIndex) - (drag.translation.width / max(1, slotWidth))
        let clampedFloat = max(0, min(CGFloat(options.count - 1), floatIndex))
        let targetIdx = Int(clampedFloat.rounded())

        if targetIdx != selectedIndex, options.indices.contains(targetIdx) {
            selection = options[targetIdx].value
            BlixFeedback.shared.dialDetent(velocity: velocity)
        }

        // Visual residual gives physical strip tracking between detents and subtle rubber-band at ends
        let settledIdx = options.firstIndex(where: { $0.value == selection }) ?? targetIdx
        let overscroll = floatIndex - clampedFloat
        let dampedOverscroll = overscroll * 0.25
        let effectiveFloat = clampedFloat + dampedOverscroll
        dragVisualResidual = (CGFloat(settledIdx) - effectiveFloat) * slotWidth
    }

    private func handleDragEnded() {
        if isDragging {
            withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                dragVisualResidual = 0
            }
            isDragging = false
            onEditingChanged?(false)
        }
    }

    private func selectIndex(_ index: Int, velocity: CGFloat) {
        guard options.indices.contains(index), index != selectedIndex else { return }
        finishScrollIfNeeded()
        onEditingChanged?(true)
        withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
            selection = options[index].value
            dragVisualResidual = 0
        }
        BlixFeedback.shared.dialDetent(velocity: velocity)
        onEditingChanged?(false)
    }

    private func handleScroll(_ payload: BlixHoverScrollMonitor.ScrollPayload) -> Bool {
        guard !options.isEmpty else { return false }
        if payload.isEnded {
            scrollAccumulator = 0
            guard isScrollEditing else { return false }
            finishScrollIfNeeded()
            return true
        }
        guard abs(payload.delta) > 0.001 else { return false }

        if !isScrollEditing {
            isScrollEditing = true
            onEditingChanged?(true)
        }

        scrollAccumulator += payload.delta
        let threshold: CGFloat = payload.isPrecise ? 18.0 : 0.45
        if abs(scrollAccumulator) >= threshold {
            let step = scrollAccumulator > 0 ? 1 : -1
            scrollAccumulator = 0
            let nextIdx = max(0, min(options.count - 1, selectedIndex + step))
            if nextIdx != selectedIndex {
                withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                    selection = options[nextIdx].value
                }
                BlixFeedback.shared.dialDetent(velocity: abs(payload.delta) * 35)
            }
        }

        scrollEndWorkItem?.cancel()
        let item = DispatchWorkItem { [self] in finishScrollIfNeeded() }
        scrollEndWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: item)
        return true
    }

    private func finishScrollIfNeeded() {
        scrollEndWorkItem?.cancel()
        scrollEndWorkItem = nil
        scrollAccumulator = 0
        if isScrollEditing {
            isScrollEditing = false
            onEditingChanged?(false)
        }
    }
}

// MARK: - Mechanical Nikon FM2 Exposure Counter Dial Window (§2.3)

struct FrameCounter: View {
    let current: Int
    var total: Int? = nil
    var compact: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayedCurrent: Int
    @State private var wheelOffset: CGFloat = 0
    @State private var rollGeneration: Int = 0

    init(current: Int, total: Int? = nil, compact: Bool = false) {
        self.current = current
        self.total = total
        self.compact = compact
        self._displayedCurrent = State(initialValue: current)
    }

    private static let chamberBg = Color(red: 0.028, green: 0.028, blue: 0.028)

    private var windowHeight: CGFloat { compact ? 26 : 28 }
    private var digitSize: CGFloat { compact ? 10 : 11 }

    private var maxRef: Int {
        max(abs(current), total ?? 0)
    }

    private var apertureWidth: CGFloat {
        if maxRef >= 1000 { return compact ? 96 : 110 }
        if maxRef >= 100 { return compact ? 84 : 96 }
        return compact ? 76 : 86
    }

    private var stepPitch: CGFloat {
        if maxRef >= 1000 { return compact ? 38 : 42 }
        if maxRef >= 100 { return compact ? 32 : 36 }
        return compact ? 28 : 32
    }

    private var maxValidFrame: Int {
        total ?? Int.max
    }

    private func formatFrame(_ n: Int) -> String {
        if n < 100 { return String(format: "%02d", n) }
        return "\(n)"
    }

    @ViewBuilder
    private func dialStopView(for num: Int, delta: Int) -> some View {
        let isCenter = (delta == 0)
        let absDelta = abs(delta)

        if num == 0 {
            // Iconic Nikon FM2 start mark ("S")
            Text("S")
                .blixEngraving(size: digitSize, tracking: 0.25)
                .foregroundStyle(BlixTheme.rebateInk.opacity(isCenter ? 0.95 : (absDelta == 1 ? 0.72 : 0.34)))
                .scaleEffect(isCenter ? 1.0 : (absDelta == 1 ? 0.90 : 0.84))
        } else if num == -1 {
            // Subtle lead-in dot before "S" (FM2 "· S" lead-in)
            Circle()
                .fill(BlixTheme.mutedStone.opacity(0.28))
                .frame(width: 2.0, height: 2.0)
        } else if num >= 1 && num <= maxValidFrame {
            // Engraved Courier-Bold frame numeral
            let color: Color = isCenter
                ? BlixTheme.paperBright
                : (absDelta == 1
                    ? BlixTheme.warmStone.opacity(0.62)
                    : BlixTheme.mutedStone.opacity(0.28))
            Text(formatFrame(num))
                .blixEngraving(size: digitSize, tracking: 0.25)
                .foregroundStyle(color)
                .scaleEffect(isCenter ? 1.0 : (absDelta == 1 ? 0.90 : 0.84))
        } else if let total, total > 0, num == total + 1 {
            // Mechanical end-of-roll stop bar past final frame (no fake total+1 numeral)
            RoundedRectangle(cornerRadius: 0.75)
                .fill(BlixTheme.rebateInk.opacity(absDelta == 1 ? 0.65 : 0.32))
                .frame(width: 1.5, height: 6.0)
        }
    }

    private var dialStripContent: some View {
        let pitch = stepPitch
        let activeOffset = reduceMotion ? 0 : wheelOffset

        return ZStack {
            // Exposure dial stop numerals, S mark, lead-in dot & end-of-roll bar
            ForEach(-2...2, id: \.self) { delta in
                let num = displayedCurrent + delta
                dialStopView(for: num, delta: delta)
                    .fixedSize()
                    .offset(x: CGFloat(delta) * pitch + activeOffset)
            }

            // Authentic Nikon FM2 circular dots (•) centered at midpoints between adjacent valid stops
            ForEach(-2...1, id: \.self) { delta in
                let leftNum = displayedCurrent + delta
                let rightNum = leftNum + 1
                if leftNum >= 0 && rightNum <= maxValidFrame {
                    let isInnerGap = (delta == -1 || delta == 0)
                    Circle()
                        .fill(BlixTheme.silverInk.opacity(isInnerGap ? 0.58 : 0.26))
                        .frame(width: 2.2, height: 2.2)
                        .offset(x: (CGFloat(delta) + 0.5) * pitch + activeOffset)
                }
            }
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BlixTheme.radiusControl)

        HStack(alignment: .center, spacing: 5) {
            // Recessed matte-black FM2 mechanical counter aperture
            ZStack {
                Self.chamberBg

                if reduceMotion {
                    dialStripContent
                        .id(displayedCurrent)
                        .transition(.opacity)
                } else {
                    dialStripContent
                }

                // Subtle cylindrical dial edge-curvature vignette on left & right outer 17pt
                HStack(spacing: 0) {
                    LinearGradient(
                        colors: [Self.chamberBg.opacity(0.92), Self.chamberBg.opacity(0.0)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 17)
                    Spacer(minLength: 0)
                    LinearGradient(
                        colors: [Self.chamberBg.opacity(0.0), Self.chamberBg.opacity(0.92)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 17)
                }
                .allowsHitTesting(false)

                // Top 2pt inner glass-recess shadow
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color.black.opacity(0.68), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 2.5)
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)

                // Bottom 0.5pt inner bevel highlight
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Rectangle()
                        .fill(Color.white.opacity(0.06))
                        .frame(height: 0.5)
                }
                .allowsHitTesting(false)

                // Fixed top-center amber index pointer & opposite bottom witness tick
                VStack(spacing: 0) {
                    VernierPip()
                        .fill(BlixTheme.rebateInk)
                        .frame(width: 5.5, height: 3.5)
                        .padding(.top, 0.75)
                    Spacer(minLength: 0)
                    Rectangle()
                        .fill(BlixTheme.rebateInk.opacity(0.55))
                        .frame(width: 1.0, height: 2.5)
                        .padding(.bottom, 0.75)
                }
                .allowsHitTesting(false)
            }
            .frame(width: apertureWidth, height: windowHeight)
            .clipShape(shape)
            // Precision double-lip machined bezel: inner dark recess + outer metallic hairline
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl - 0.5)
                    .inset(by: 0.75)
                    .stroke(Color.black.opacity(0.75), lineWidth: 0.75)
                    .allowsHitTesting(false)
            )
            .overlay(
                shape
                    .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
                    .allowsHitTesting(false)
            )

            // Unboxed top-plate total capacity engraving ("/291")
            if let total {
                HStack(alignment: .center, spacing: 1) {
                    Text("/")
                        .blixEngraving(size: 10, tracking: 0.25)
                        .foregroundStyle(BlixTheme.mutedStone.opacity(0.65))
                    Text("\(total)")
                        .blixEngraving(size: 10, tracking: 0.25)
                        .foregroundStyle(BlixTheme.warmStone)
                }
                .fixedSize()
            }
        }
        .frame(height: windowHeight)
        .onChange(of: current) { oldValue, newValue in
            guard oldValue != newValue else { return }
            if reduceMotion {
                wheelOffset = 0
                withAnimation(BlixMotion.reduced) {
                    displayedCurrent = newValue
                }
            } else {
                let direction: CGFloat = newValue > oldValue ? 1 : -1
                rollGeneration &+= 1
                let gen = rollGeneration
                var snapTx = Transaction()
                snapTx.disablesAnimations = true
                withTransaction(snapTx) {
                    displayedCurrent = newValue
                    wheelOffset = direction * stepPitch
                }
                DispatchQueue.main.async {
                    guard rollGeneration == gen else { return }
                    withAnimation(BlixMotion.transport) {
                        wheelOffset = 0
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(total != nil ? "\(current) / \(total!)" : "\(current)")
    }
}

// MARK: - Mechanical Shutter Release Primary CTA (§2.4)

enum ShutterSound {
    case shutterRelease
    case leverWind
    case none
}

private struct ShutterPlungerStyle: ButtonStyle {
    let isDisabled: Bool
    let isHovering: Bool
    let compact: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && !isDisabled
        let bgColor: Color = isDisabled
            ? BlixTheme.elevatedBg.opacity(0.6)
            : (pressed
                ? BlixTheme.vermilionFill
                : (isHovering ? BlixTheme.vermilionHover : BlixTheme.vermilionFill))

        configuration.label
            .foregroundStyle(isDisabled ? BlixTheme.mutedStone : BlixTheme.paperBright)
            .padding(.horizontal, compact ? 12 : 16)
            .frame(height: compact ? BlixTheme.controlHeightCompact : BlixTheme.controlHeightRegular)
            .background(bgColor, in: Capsule())
            .overlay {
                if pressed {
                    Capsule()
                        .fill(Color.black.opacity(0.10))
                }
            }
            .overlay(alignment: .top) {
                if pressed {
                    Capsule()
                        .stroke(Color.black.opacity(0.45), lineWidth: 1.5)
                        .offset(y: 0.5)
                        .clipShape(Capsule())
                }
            }
            .overlay(
                Capsule()
                    .stroke(
                        isDisabled
                            ? BlixTheme.hairline
                            : Color.white.opacity(isHovering ? 0.20 : 0.14),
                        lineWidth: 0.75
                    )
            )
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1.0)
            .animation(
                pressed
                    ? BlixMotion.resolve(BlixMotion.shutterClose, reduceMotion: reduceMotion)
                    : BlixMotion.resolve(BlixMotion.lever, reduceMotion: reduceMotion),
                value: pressed
            )
            .contentShape(Capsule())
    }
}

struct ShutterButton: View {
    let title: String
    var icon: BlixIcon? = nil
    var shortcutHint: String? = nil
    var sound: ShutterSound = .shutterRelease
    var isDisabled: Bool = false
    var compact: Bool = false
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    init(
        title: String,
        icon: BlixIcon? = nil,
        shortcutHint: String? = nil,
        sound: ShutterSound = .shutterRelease,
        isDisabled: Bool = false,
        compact: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.shortcutHint = shortcutHint
        self.sound = sound
        self.isDisabled = isDisabled
        self.compact = compact
        self.action = action
    }

    init(
        title: String,
        systemImage: String,
        shortcutHint: String? = nil,
        sound: ShutterSound = .shutterRelease,
        isDisabled: Bool = false,
        compact: Bool = false,
        action: @escaping () -> Void
    ) {
        self.init(
            title: title,
            icon: .sf(systemImage),
            shortcutHint: shortcutHint,
            sound: sound,
            isDisabled: isDisabled,
            compact: compact,
            action: action
        )
    }

    var body: some View {
        Button {
            guard !isDisabled else { return }
            switch sound {
            case .shutterRelease:
                BlixFeedback.shared.shutterRelease()
            case .leverWind:
                BlixFeedback.shared.leverWind()
            case .none:
                break
            }
            action()
        } label: {
            HStack(alignment: .center, spacing: 6) {
                if let icon {
                    BlixIconView(
                        icon: icon,
                        size: compact ? 13 : 14,
                        isActive: false,
                        weight: .semibold
                    )
                }
                Text(title)
                    .font((compact ? BlixType.bodySmall : BlixType.body).weight(.semibold))
                    .lineLimit(1)
                if let shortcutHint, !shortcutHint.isEmpty {
                    Text(shortcutHint)
                        .blixEngraving(size: 10, tracking: 0.4)
                        .foregroundStyle(isDisabled ? BlixTheme.mutedStone : BlixTheme.paperIvory.opacity(0.76))
                }
            }
        }
        .buttonStyle(
            ShutterPlungerStyle(
                isDisabled: isDisabled,
                isHovering: isHovering,
                compact: compact,
                reduceMotion: reduceMotion
            )
        )
        .disabled(isDisabled)
        .fixedSize()
        .blixCursor(.pointingHand, isEnabled: !isDisabled)
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isHovering = hovering
            }
        }
    }
}

// MARK: - Mechanical Mode Dial (Sliding Ivory/Elevated Plate via matchedGeometryEffect, §2.6)

private struct BlixOptionalHelpModifier: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text, !text.isEmpty {
            content.help(text)
        } else {
            content
        }
    }
}

enum ModeDialStyle {
    case topBar
    case inspector
}

struct ModeDialItem<Selection: Hashable>: Identifiable {
    let id: Selection
    let title: String
    var icon: BlixIcon? = nil

    init(id: Selection, title: String, icon: BlixIcon? = nil) {
        self.id = id
        self.title = title
        self.icon = icon
    }

    init(id: Selection, title: String, systemImage: String) {
        self.id = id
        self.title = title
        self.icon = .sf(systemImage)
    }
}

struct ModeDial<Selection: Hashable>: View {
    @Binding var selection: Selection
    let items: [ModeDialItem<Selection>]
    var compactIconOnly: Bool = false
    var style: ModeDialStyle = .topBar

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var plateNamespace
    @State private var hoveredID: Selection?

    var body: some View {
        HStack(spacing: style == .inspector ? 2 : 2) {
            ForEach(items) { item in
                let isSelected = (selection == item.id)
                let isHovered = (hoveredID == item.id)

                Button {
                    guard selection != item.id else { return }
                    withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                        selection = item.id
                    }
                    BlixFeedback.shared.dialDetent()
                } label: {
                    itemContent(item: item, isSelected: isSelected)
                        .foregroundStyle(
                            isSelected
                                ? BlixTheme.paperIvory
                                : (isHovered ? BlixTheme.silverInk : BlixTheme.warmStone)
                        )
                        .frame(maxWidth: style == .inspector ? .infinity : nil)
                        .background {
                            if isSelected {
                                if reduceMotion {
                                    activePlate
                                } else {
                                    activePlate
                                        .matchedGeometryEffect(id: "blixModeDialPlate", in: plateNamespace)
                                }
                            } else if isHovered {
                                RoundedRectangle(cornerRadius: BlixTheme.radiusControl - 1)
                                    .fill(BlixTheme.hoverFill)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl - 1))
                }
                .buttonStyle(.plain)
                .blixCursor(.pointingHand)
                .modifier(BlixOptionalHelpModifier(text: compactIconOnly ? item.title : nil))
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
                .onHover { hovering in
                    hoveredID = hovering ? item.id : (hoveredID == item.id ? nil : hoveredID)
                }
            }
        }
        .padding(2)
        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private func itemContent(item: ModeDialItem<Selection>, isSelected: Bool) -> some View {
        switch style {
        case .topBar:
            HStack(spacing: 5) {
                if let icon = item.icon {
                    BlixIconView(
                        icon: icon,
                        size: 14,
                        isActive: isSelected,
                        weight: isSelected ? .semibold : .medium
                    )
                }
                if !compactIconOnly && !item.title.isEmpty {
                    Text(item.title)
                        .font(BlixType.body.weight(isSelected ? .semibold : .medium))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, compactIconOnly ? 8 : 10)
            .frame(height: 22)

        case .inspector:
            VStack(spacing: 4) {
                if let icon = item.icon {
                    BlixIconView(
                        icon: icon,
                        size: 15,
                        isActive: isSelected,
                        weight: isSelected ? .semibold : .medium
                    )
                }
                if !compactIconOnly && !item.title.isEmpty {
                    Text(item.title)
                        .font(BlixType.caption.weight(isSelected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 4)
        }
    }

    private var activePlate: some View {
        RoundedRectangle(cornerRadius: BlixTheme.radiusControl - 1)
            .fill(BlixTheme.elevatedBg)
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl - 1)
                    .stroke(BlixTheme.strongBorder, lineWidth: 0.75)
            )
    }
}

// MARK: - Optical Meter Clipping LED (§2.7)

struct MeterLED: View {
    let isLit: Bool
    let color: Color
    var isLocked: Bool = false
    let tooltip: String
    let accessibilityLabel: String
    let onHoverChanged: (Bool) -> Void
    let onTap: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private var ledColor: Color {
        if isLit {
            return color
        }
        if isLocked {
            return color.opacity(0.82)
        }
        return isHovering ? BlixTheme.silverInk.opacity(0.65) : BlixTheme.mutedStone
    }

    var body: some View {
        Button(action: onTap) {
            ZStack {
                if isLocked {
                    Circle()
                        .fill(color.opacity(isHovering ? 0.22 : 0.14))
                        .frame(width: 11, height: 11)
                    Circle()
                        .stroke(color.opacity(0.85), lineWidth: 0.9)
                        .frame(width: 11, height: 11)
                } else if isHovering {
                    Circle()
                        .fill(BlixTheme.hoverFill)
                        .frame(width: 12, height: 12)
                }

                Circle()
                    .fill(ledColor)
                    .frame(width: 5, height: 5)
                    .shadow(color: isLit ? color.opacity(0.80) : .clear, radius: isLit ? 3 : 0)
            }
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .blixCursor(.pointingHand)
        .help(tooltip)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isLocked ? .isSelected : [])
        .animation(BlixMotion.resolve(.easeOut(duration: 0.12), reduceMotion: reduceMotion), value: isLit)
        .animation(BlixMotion.resolve(.easeOut(duration: 0.12), reduceMotion: reduceMotion), value: isLocked)
        .onHover { hovering in
            isHovering = hovering
            onHoverChanged(hovering)
        }
        .onDisappear {
            if isHovering {
                isHovering = false
                onHoverChanged(false)
            }
        }
    }
}

// MARK: - Menu Trigger Chip (Neutral Active Styling, 10pt Typography Floor)

struct BlixMenuLabel: View {
    let title: String
    var icon: BlixIcon? = nil
    var isActive: Bool = false
    var iconTint: Color? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    init(
        title: String,
        icon: BlixIcon? = nil,
        isActive: Bool = false,
        iconTint: Color? = nil
    ) {
        self.title = title
        self.icon = icon
        self.isActive = isActive
        self.iconTint = iconTint
    }

    init(
        title: String,
        icon: String,
        isActive: Bool = false,
        iconTint: Color? = nil
    ) {
        self.init(
            title: title,
            icon: .sf(icon),
            isActive: isActive,
            iconTint: iconTint
        )
    }

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                BlixIconView(
                    icon: icon,
                    size: 12,
                    isActive: isActive,
                    weight: .medium
                )
                .foregroundStyle(iconTint ?? (isActive || isHovering ? BlixTheme.paperIvory : BlixTheme.warmStone))
            }
            if !title.isEmpty {
                Text(title)
                    .font(BlixType.bodySmall.weight(.medium))
                    .foregroundStyle(isActive || isHovering ? BlixTheme.paperIvory : BlixTheme.silverInk)
                    .lineLimit(1)
            }
            BlixIconView(
                icon: .chevronUpDown,
                size: 10,
                isActive: false,
                weight: .semibold
            )
            .foregroundStyle(BlixTheme.warmStone.opacity(0.85))
        }
        .padding(.horizontal, 8)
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

// MARK: - Precision Machined Hardware Keycaps & Structured Shortcut Sequences

enum BlixKeySequence: Equatable {
    case single(String)
    case chord([String])
    case pair(String, String)
    case range(String, String)
    case alternatives([BlixKeySequence])
}

struct BlixKeycap: View {
    let label: String
    var compact: Bool = false
    var tint: Color? = nil
    var dimmed: Bool = false

    private static let symbolGlyphs: Set<String> = [
        "⌘", "⇧", "⌥", "⌃", "←", "→", "↑", "↓", "↩", "⌫", "⇥", "⎋"
    ]

    private var isSymbolGlyph: Bool {
        Self.symbolGlyphs.contains(label)
    }

    private var isSingleGlyph: Bool {
        label.count == 1
    }

    private var keyHeight: CGFloat {
        compact ? 18 : 21
    }

    private var minKeyWidth: CGFloat {
        compact ? 18 : 21
    }

    private var cornerRadius: CGFloat {
        compact ? 3.5 : BlixTheme.radiusControl
    }

    private var foregroundColor: Color {
        if dimmed {
            return BlixTheme.warmStone.opacity(0.62)
        }
        if let tint {
            return tint
        }
        return BlixTheme.paperIvory
    }

    private var fillColor: Color {
        if dimmed {
            return BlixTheme.recessBg
        }
        if let tint {
            return tint.opacity(0.11)
        }
        return BlixTheme.elevatedBg
    }

    private var borderColor: Color {
        if dimmed {
            return BlixTheme.subtleBorder.opacity(0.65)
        }
        if let tint {
            return tint.opacity(0.42)
        }
        return BlixTheme.strongBorder.opacity(0.85)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        Group {
            if isSymbolGlyph {
                Text(label)
                    .font(.system(size: compact ? 10 : 11, weight: .medium))
            } else {
                Text(label)
                    .blixEngraving(size: compact ? 10 : 10, tracking: isSingleGlyph ? 0.1 : 0.3)
            }
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, isSingleGlyph ? (compact ? 4 : 5) : (compact ? 5.5 : 6.5))
        .frame(minWidth: minKeyWidth, minHeight: keyHeight, maxHeight: keyHeight)
        .background(fillColor, in: shape)
        .overlay(alignment: .top) {
            if !dimmed {
                Rectangle()
                    .fill(Color.white.opacity(tint == nil ? 0.09 : 0.06))
                    .frame(height: 0.75)
                    .clipShape(shape)
            }
        }
        .overlay(
            shape.stroke(borderColor, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(dimmed ? 0.25 : 0.72), radius: 0, x: 0, y: 1)
        .fixedSize()
    }
}

struct BlixKeySequenceView: View {
    let sequence: BlixKeySequence
    var compact: Bool = false
    var tint: Color? = nil
    var dimmed: Bool = false

    var body: some View {
        render(sequence)
    }

    @ViewBuilder
    private func render(_ seq: BlixKeySequence) -> some View {
        switch seq {
        case .single(let key):
            BlixKeycap(label: key, compact: compact, tint: tint, dimmed: dimmed)

        case .chord(let keys):
            HStack(alignment: .center, spacing: compact ? 2.5 : 3) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    BlixKeycap(label: key, compact: compact, tint: tint, dimmed: dimmed)
                }
            }

        case .pair(let first, let second):
            HStack(alignment: .center, spacing: compact ? 2.5 : 3) {
                BlixKeycap(label: first, compact: compact, tint: tint, dimmed: dimmed)
                BlixKeycap(label: second, compact: compact, tint: tint, dimmed: dimmed)
            }

        case .range(let start, let end):
            HStack(alignment: .center, spacing: compact ? 3 : 4) {
                BlixKeycap(label: start, compact: compact, tint: tint, dimmed: dimmed)
                Text("–")
                    .font(.system(size: compact ? 10 : 11, weight: .medium))
                    .foregroundStyle(dimmed ? BlixTheme.mutedStone.opacity(0.6) : BlixTheme.warmStone)
                BlixKeycap(label: end, compact: compact, tint: tint, dimmed: dimmed)
            }

        case .alternatives(let options):
            HStack(alignment: .center, spacing: compact ? 3 : 4) {
                ForEach(Array(options.enumerated()), id: \.offset) { idx, option in
                    if idx > 0 {
                        Text("/")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(dimmed ? BlixTheme.mutedStone.opacity(0.55) : BlixTheme.mutedStone)
                    }
                    AnyView(render(option))
                }
            }
        }
    }
}
