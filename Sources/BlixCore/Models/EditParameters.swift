import Foundation
import CoreGraphics

// MARK: - Tone Curves

public struct CurvePoint: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var x: Float
    public var y: Float

    public init(id: UUID = UUID(), x: Float, y: Float) {
        self.id = id
        self.x = max(0, min(1, x))
        self.y = max(0, min(1, y))
    }

    public static func == (lhs: CurvePoint, rhs: CurvePoint) -> Bool {
        lhs.x == rhs.x && lhs.y == rhs.y
    }
}

public struct ToneCurves: Codable, Equatable, Sendable {
    public var master: [CurvePoint]
    public var red: [CurvePoint]
    public var green: [CurvePoint]
    public var blue: [CurvePoint]

    public static var `default`: ToneCurves {
        let linear = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
        return ToneCurves(master: linear, red: linear, green: linear, blue: linear)
    }

    public init(
        master: [CurvePoint] = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)],
        red: [CurvePoint] = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)],
        green: [CurvePoint] = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)],
        blue: [CurvePoint] = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
    ) {
        self.master = master
        self.red = red
        self.green = green
        self.blue = blue
    }

    public init(from decoder: Decoder) throws {
        let linear = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.master = try c.decodeIfPresent([CurvePoint].self, forKey: .master) ?? linear
        self.red = try c.decodeIfPresent([CurvePoint].self, forKey: .red) ?? linear
        self.green = try c.decodeIfPresent([CurvePoint].self, forKey: .green) ?? linear
        self.blue = try c.decodeIfPresent([CurvePoint].self, forKey: .blue) ?? linear
    }
}

// MARK: - Split Toning

public struct SplitToning: Codable, Equatable, Sendable {
    public var shadowHue: Float          // 0...1
    public var shadowSaturation: Float   // 0...1
    public var highlightHue: Float       // 0...1
    public var highlightSaturation: Float // 0...1
    public var balance: Float            // -1...1

    public init(
        shadowHue: Float = 0.58,
        shadowSaturation: Float = 0.0,
        highlightHue: Float = 0.11,
        highlightSaturation: Float = 0.0,
        balance: Float = 0.0
    ) {
        self.shadowHue = shadowHue
        self.shadowSaturation = shadowSaturation
        self.highlightHue = highlightHue
        self.highlightSaturation = highlightSaturation
        self.balance = balance
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.shadowHue = try c.decodeIfPresent(Float.self, forKey: .shadowHue) ?? 0.58
        self.shadowSaturation = try c.decodeIfPresent(Float.self, forKey: .shadowSaturation) ?? 0.0
        self.highlightHue = try c.decodeIfPresent(Float.self, forKey: .highlightHue) ?? 0.11
        self.highlightSaturation = try c.decodeIfPresent(Float.self, forKey: .highlightSaturation) ?? 0.0
        self.balance = try c.decodeIfPresent(Float.self, forKey: .balance) ?? 0.0
    }
}

// MARK: - Film LUT

public enum LUTInputSpace: String, Codable, CaseIterable, Identifiable, Sendable {
    case sRGB = "sRGB"
    case rec709 = "Rec.709"
    case cineonLog = "Cineon Log"
    case linear = "Linear"

    public var id: String { rawValue }

    public var shaderCode: Int32 {
        switch self {
        case .sRGB: return 0
        case .rec709: return 1
        case .cineonLog: return 2
        case .linear: return 3
        }
    }
}

public struct FilmLUTSettings: Codable, Equatable, Sendable {
    public var selectedPresetID: String?
    public var customLUTPath: String?
    public var intensity: Float      // 0...1
    public var inputSpace: LUTInputSpace

    public init(
        selectedPresetID: String? = nil,
        customLUTPath: String? = nil,
        intensity: Float = 1.0,
        inputSpace: LUTInputSpace = .sRGB
    ) {
        self.selectedPresetID = selectedPresetID
        self.customLUTPath = customLUTPath
        self.intensity = intensity
        self.inputSpace = inputSpace
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.selectedPresetID = try c.decodeIfPresent(String.self, forKey: .selectedPresetID)
        self.customLUTPath = try c.decodeIfPresent(String.self, forKey: .customLUTPath)
        self.intensity = try c.decodeIfPresent(Float.self, forKey: .intensity) ?? 1.0
        self.inputSpace = try c.decodeIfPresent(LUTInputSpace.self, forKey: .inputSpace) ?? .sRGB
    }
}

// MARK: - Film Grain

public enum GrainProfile: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case none = "None"
    case fine100 = "Fine 100"
    case warm200 = "Everyday 200"
    case medium400 = "Medium 400"
    case coarse800 = "Coarse 800"
    case night1600 = "Night 1600"
    case monoFine100 = "Mono 100"
    case silverMono = "Silver Mono"
    case monoPush1600 = "Mono 1600"

    public var id: String { rawValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? ""
        self = GrainProfile(rawValue: raw) ?? .none
    }

    public var isMonochrome: Bool {
        switch self {
        case .monoFine100, .silverMono, .monoPush1600:
            return true
        case .none, .fine100, .warm200, .medium400, .coarse800, .night1600:
            return false
        }
    }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .fine100: return "Fine ISO 50–100"
        case .warm200: return "Everyday ISO 200"
        case .medium400: return "Classic ISO 400"
        case .coarse800: return "High ISO 800"
        case .night1600: return "Night ISO 1600"
        case .monoFine100: return "B&W ISO 50–100"
        case .silverMono: return "B&W ISO 400"
        case .monoPush1600: return "B&W ISO 1600–3200"
        }
    }

    public var defaultSettings: FilmGrainSettings {
        switch self {
        case .none:
            return FilmGrainSettings(profile: .none, intensity: 0.0, size: 1.0, roughness: 0.5, chromaAmount: 0.35)
        case .fine100:
            return FilmGrainSettings(profile: .fine100, intensity: 0.14, size: 0.84, roughness: 0.36, chromaAmount: 0.22)
        case .warm200:
            return FilmGrainSettings(profile: .warm200, intensity: 0.22, size: 0.98, roughness: 0.45, chromaAmount: 0.30)
        case .medium400:
            return FilmGrainSettings(profile: .medium400, intensity: 0.32, size: 1.12, roughness: 0.54, chromaAmount: 0.36)
        case .coarse800:
            return FilmGrainSettings(profile: .coarse800, intensity: 0.44, size: 1.28, roughness: 0.62, chromaAmount: 0.42)
        case .night1600:
            return FilmGrainSettings(profile: .night1600, intensity: 0.56, size: 1.44, roughness: 0.70, chromaAmount: 0.48)
        case .monoFine100:
            return FilmGrainSettings(profile: .monoFine100, intensity: 0.16, size: 0.88, roughness: 0.48, chromaAmount: 0.0)
        case .silverMono:
            return FilmGrainSettings(profile: .silverMono, intensity: 0.36, size: 1.16, roughness: 0.64, chromaAmount: 0.0)
        case .monoPush1600:
            return FilmGrainSettings(profile: .monoPush1600, intensity: 0.58, size: 1.42, roughness: 0.76, chromaAmount: 0.0)
        }
    }
}

public struct FilmGrainSettings: Codable, Hashable, Sendable {
    public static let none = FilmGrainSettings()

    public var profile: GrainProfile
    public var intensity: Float      // 0...1
    public var size: Float           // 0.5...3.0
    public var roughness: Float      // 0...1
    public var chromaAmount: Float   // 0...1

    public init(
        profile: GrainProfile = .none,
        intensity: Float = 0.0,
        size: Float = 1.0,
        roughness: Float = 0.5,
        chromaAmount: Float = 0.35
    ) {
        self.profile = profile
        self.intensity = intensity
        self.size = size
        self.roughness = roughness
        self.chromaAmount = chromaAmount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.profile = try c.decodeIfPresent(GrainProfile.self, forKey: .profile) ?? .none
        self.intensity = try c.decodeIfPresent(Float.self, forKey: .intensity) ?? 0.0
        self.size = try c.decodeIfPresent(Float.self, forKey: .size) ?? 1.0
        self.roughness = try c.decodeIfPresent(Float.self, forKey: .roughness) ?? 0.5
        self.chromaAmount = try c.decodeIfPresent(Float.self, forKey: .chromaAmount) ?? 0.35
    }
}

public struct GrainPhysicsOptions: Codable, Equatable, Sendable {
    public var enableMultiLayerNPS: Bool
    public var enableCrowdedEmulsions: Bool
    public var enableEmulsionMTF: Bool
    public var enableExposureCoupling: Bool

    public init(
        enableMultiLayerNPS: Bool = true,
        enableCrowdedEmulsions: Bool = true,
        enableEmulsionMTF: Bool = true,
        enableExposureCoupling: Bool = true
    ) {
        self.enableMultiLayerNPS = enableMultiLayerNPS
        self.enableCrowdedEmulsions = enableCrowdedEmulsions
        self.enableEmulsionMTF = enableEmulsionMTF
        self.enableExposureCoupling = enableExposureCoupling
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enableMultiLayerNPS = try c.decodeIfPresent(Bool.self, forKey: .enableMultiLayerNPS) ?? true
        self.enableCrowdedEmulsions = try c.decodeIfPresent(Bool.self, forKey: .enableCrowdedEmulsions) ?? true
        self.enableEmulsionMTF = try c.decodeIfPresent(Bool.self, forKey: .enableEmulsionMTF) ?? true
        self.enableExposureCoupling = try c.decodeIfPresent(Bool.self, forKey: .enableExposureCoupling) ?? true
    }
}

// MARK: - Geometry (Crop & Rotate)

public struct CustomAspectRatio: Codable, Hashable, Identifiable, Sendable {
    public var width: Double
    public var height: Double

    public static let minNumericRatio: Double = 0.1
    public static let maxNumericRatio: Double = 10.0

    public init(width: Double, height: Double) {
        self.width = Self.normalizeComponent(width)
        self.height = Self.normalizeComponent(height)
    }

    public var id: String { displayLabel }

    public var displayLabel: String {
        "\(Self.formatComponent(width)):\(Self.formatComponent(height))"
    }

    public var numericRatio: Double {
        max(Self.minNumericRatio, min(Self.maxNumericRatio, width / max(0.01, height)))
    }

    public static func isValid(width: Double, height: Double) -> Bool {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return false }
        let ratio = width / height
        return ratio >= minNumericRatio - 1e-6 && ratio <= maxNumericRatio + 1e-6
    }

    private static func normalizeComponent(_ value: Double) -> Double {
        let clamped = max(0.01, min(9999.0, value.isFinite ? value : 1.0))
        return (clamped * 100.0).rounded() / 100.0
    }

    public static func formatComponent(_ value: Double) -> String {
        let roundedInt = value.rounded()
        if abs(value - roundedInt) < 1e-4 {
            return String(Int(roundedInt))
        }
        var s = String(format: "%.2f", value)
        if s.contains(".") {
            while s.last == "0" { s.removeLast() }
            if s.last == "." { s.removeLast() }
        }
        return s
    }
}

public enum CropAspectRatio: Codable, Hashable, Identifiable, Sendable {
    case original
    case free
    case ratio3x2
    case ratio4x3
    case ratio1x1
    case ratio16x9
    case ratio4x5
    case custom(CustomAspectRatio)

    public static let builtInCases: [CropAspectRatio] = [
        .original,
        .free,
        .ratio3x2,
        .ratio4x3,
        .ratio1x1,
        .ratio16x9,
        .ratio4x5
    ]

    /// Standard fixed built-in ratio labels (used to detect duplicates against built-in presets).
    public static let builtInFixedLabels: Set<String> = ["3:2", "4:3", "1:1", "16:9", "4:5"]

    public var rawValue: String {
        switch self {
        case .original: return "Original"
        case .free: return "Free"
        case .ratio3x2: return "3:2"
        case .ratio4x3: return "4:3"
        case .ratio1x1: return "1:1"
        case .ratio16x9: return "16:9"
        case .ratio4x5: return "4:5"
        case .custom(let c): return "custom:\(c.id)"
        }
    }

    public var id: String { rawValue }

    /// Numeric width/height ratio, or nil for Free / Original (computed dynamically).
    public var fixedRatio: Double? {
        switch self {
        case .original, .free: return nil
        case .ratio3x2: return 3.0 / 2.0
        case .ratio4x3: return 4.0 / 3.0
        case .ratio1x1: return 1.0
        case .ratio16x9: return 16.0 / 9.0
        case .ratio4x5: return 4.0 / 5.0
        case .custom(let c): return c.numericRatio
        }
    }

    public var isSquare: Bool {
        guard let r = fixedRatio else { return false }
        return abs(r - 1.0) < 1e-4
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "Original": self = .original
        case "Free": self = .free
        case "3:2": self = .ratio3x2
        case "4:3": self = .ratio4x3
        case "1:1": self = .ratio1x1
        case "16:9": self = .ratio16x9
        case "4:5": self = .ratio4x5
        default:
            let payload = raw.hasPrefix("custom:") ? String(raw.dropFirst("custom:".count)) : raw
            let parts = payload.split(separator: ":")
            if parts.count == 2,
               let w = Double(parts[0]), let h = Double(parts[1]),
               CustomAspectRatio.isValid(width: w, height: h) {
                self = .custom(CustomAspectRatio(width: w, height: h))
            } else {
                self = .original
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public struct GeometrySettings: Codable, Equatable, Sendable {
    public var rotationSteps90: Int      // 0, 1, 2, 3 (clockwise 90-degree steps)
    public var straightenDegrees: Float // -45...45
    public var cropX: Float             // 0...1
    public var cropY: Float             // 0...1
    public var cropWidth: Float         // 0.05...1
    public var cropHeight: Float        // 0.05...1
    public var aspectRatio: CropAspectRatio

    public init(
        rotationSteps90: Int = 0,
        straightenDegrees: Float = 0,
        cropX: Float = 0,
        cropY: Float = 0,
        cropWidth: Float = 1,
        cropHeight: Float = 1,
        aspectRatio: CropAspectRatio = .original
    ) {
        self.rotationSteps90 = ((rotationSteps90 % 4) + 4) % 4
        self.straightenDegrees = straightenDegrees
        self.cropX = cropX
        self.cropY = cropY
        self.cropWidth = cropWidth
        self.cropHeight = cropHeight
        self.aspectRatio = aspectRatio
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawRot = try c.decodeIfPresent(Int.self, forKey: .rotationSteps90) ?? 0
        self.rotationSteps90 = ((rawRot % 4) + 4) % 4
        self.straightenDegrees = try c.decodeIfPresent(Float.self, forKey: .straightenDegrees) ?? 0
        self.cropX = try c.decodeIfPresent(Float.self, forKey: .cropX) ?? 0
        self.cropY = try c.decodeIfPresent(Float.self, forKey: .cropY) ?? 0
        self.cropWidth = try c.decodeIfPresent(Float.self, forKey: .cropWidth) ?? 1
        self.cropHeight = try c.decodeIfPresent(Float.self, forKey: .cropHeight) ?? 1
        self.aspectRatio = try c.decodeIfPresent(CropAspectRatio.self, forKey: .aspectRatio) ?? .original
    }

    public mutating func resetCrop() {
        cropX = 0
        cropY = 0
        cropWidth = 1
        cropHeight = 1
        aspectRatio = .original
    }

    /// Rotates the frame 90° CW or CCW while transforming any active crop box so the framed region stays locked.
    public mutating func rotate90(clockwise: Bool) {
        let delta = clockwise ? 1 : 3
        rotationSteps90 = (rotationSteps90 + delta) % 4

        let hasActiveCrop = cropX > 0.0005 || cropY > 0.0005 || cropWidth < 0.9995 || cropHeight < 0.9995
        if hasActiveCrop {
            let oldX = cropX, oldY = cropY, oldW = cropWidth, oldH = cropHeight
            if clockwise {
                cropX = max(0, min(1, 1.0 - oldY - oldH))
                cropY = max(0, min(1, oldX))
            } else {
                cropX = max(0, min(1, oldY))
                cropY = max(0, min(1, 1.0 - oldX - oldW))
            }
            cropWidth = oldH
            cropHeight = oldW
            if aspectRatio != .original && aspectRatio != .free && !aspectRatio.isSquare {
                aspectRatio = .free
            }
        }
    }
}

// MARK: - Film Halation

public enum HalationMode: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case halation
    case bloom

    public var id: String { rawValue }
}

public struct HalationSettings: Codable, Hashable, Sendable {
    public var mode: HalationMode
    public var intensity: Float   // 0...1
    public var threshold: Float   // 0.5...0.98
    public var radius: Float      // 0.5...3.0

    public init(
        mode: HalationMode = .halation,
        intensity: Float = 0.0,
        threshold: Float = 0.80,
        radius: Float = 1.5
    ) {
        self.mode = mode
        self.intensity = intensity
        self.threshold = threshold
        self.radius = radius
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.mode = try c.decodeIfPresent(HalationMode.self, forKey: .mode) ?? .halation
        self.intensity = try c.decodeIfPresent(Float.self, forKey: .intensity) ?? 0.0
        self.threshold = try c.decodeIfPresent(Float.self, forKey: .threshold) ?? 0.80
        self.radius = try c.decodeIfPresent(Float.self, forKey: .radius) ?? 1.5
    }
}

// MARK: - Color Balance Mode

public enum ColorBalanceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case cmy
    case tempTint

    public var id: String { rawValue }
}

// MARK: - EditParameters

public struct EditParameters: Codable, Equatable, Sendable {
    // Basic
    public var exposure: Float       // -4...4 EV
    public var contrast: Float       // -1...1
    public var highlights: Float     // -1...1
    public var shadows: Float        // -1...1
    public var saturation: Float     // -1...1
    public var colorBalanceMode: ColorBalanceMode
    public var filterC: Float        // -1...1 (Red <-> Cyan)
    public var filterM: Float        // -1...1 (Green <-> Magenta)
    public var filterY: Float        // -1...1 (Blue <-> Yellow)
    public var temperature: Float    // -1...1 (warm/cool)
    public var tint: Float           // -1...1 (green/magenta)

    // Optics & Film Texture
    public var scannerTone: Float      // 0...1 (Frontier/Noritsu low-frequency shadow latitude support)
    public var lensCharacter: Float    // 0...1 (vintage glass / disposable meniscus edge softness & dispersion)
    public var fade: Float             // 0...1
    public var vignette: Float         // 0...1
    public var mist: Float             // 0...1
    public var silverDiffusion: Float  // 0...1 (3-stage darkroom emulsion MTF, grain-edge coalescence & Yule-Nielsen paper diffusion)

    // Curves & Color
    public var curves: ToneCurves
    public var splitToning: SplitToning

    // Film LUT, Halation & Grain
    public var filmLUT: FilmLUTSettings
    public var halation: HalationSettings
    public var grain: FilmGrainSettings

    // Geometry
    public var geometry: GeometrySettings

    public init(
        exposure: Float = 0,
        contrast: Float = 0,
        highlights: Float = 0,
        shadows: Float = 0,
        saturation: Float = 0,
        colorBalanceMode: ColorBalanceMode = .cmy,
        filterC: Float = 0,
        filterM: Float = 0,
        filterY: Float = 0,
        temperature: Float = 0,
        tint: Float = 0,
        scannerTone: Float = 0,
        lensCharacter: Float = 0,
        fade: Float = 0,
        vignette: Float = 0,
        mist: Float = 0,
        silverDiffusion: Float = 0,
        curves: ToneCurves = .default,
        splitToning: SplitToning = SplitToning(),
        filmLUT: FilmLUTSettings = FilmLUTSettings(),
        halation: HalationSettings = HalationSettings(),
        grain: FilmGrainSettings = FilmGrainSettings(),
        geometry: GeometrySettings = GeometrySettings()
    ) {
        self.exposure = exposure
        self.contrast = contrast
        self.highlights = highlights
        self.shadows = shadows
        self.saturation = saturation
        self.colorBalanceMode = colorBalanceMode
        self.filterC = filterC
        self.filterM = filterM
        self.filterY = filterY
        self.temperature = temperature
        self.tint = tint
        self.scannerTone = scannerTone
        self.lensCharacter = lensCharacter
        self.fade = fade
        self.vignette = vignette
        self.mist = mist
        self.silverDiffusion = max(0, min(1, silverDiffusion))
        self.curves = curves
        self.splitToning = splitToning
        self.filmLUT = filmLUT
        self.halation = halation
        self.grain = grain
        self.geometry = geometry
    }

    private enum LegacyOpticsKeys: String, CodingKey {
        case clarity
        case sharpness
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.exposure = try c.decodeIfPresent(Float.self, forKey: .exposure) ?? 0
        self.contrast = try c.decodeIfPresent(Float.self, forKey: .contrast) ?? 0
        self.highlights = try c.decodeIfPresent(Float.self, forKey: .highlights) ?? 0
        self.shadows = try c.decodeIfPresent(Float.self, forKey: .shadows) ?? 0
        self.saturation = try c.decodeIfPresent(Float.self, forKey: .saturation) ?? 0
        self.colorBalanceMode = try c.decodeIfPresent(ColorBalanceMode.self, forKey: .colorBalanceMode) ?? .cmy
        self.filterC = try c.decodeIfPresent(Float.self, forKey: .filterC) ?? 0
        self.filterM = try c.decodeIfPresent(Float.self, forKey: .filterM) ?? 0
        self.filterY = try c.decodeIfPresent(Float.self, forKey: .filterY) ?? 0
        self.temperature = try c.decodeIfPresent(Float.self, forKey: .temperature) ?? 0
        self.tint = try c.decodeIfPresent(Float.self, forKey: .tint) ?? 0
        self.scannerTone = try c.decodeIfPresent(Float.self, forKey: .scannerTone) ?? 0
        self.lensCharacter = try c.decodeIfPresent(Float.self, forKey: .lensCharacter) ?? 0
        self.fade = try c.decodeIfPresent(Float.self, forKey: .fade) ?? 0
        self.vignette = try c.decodeIfPresent(Float.self, forKey: .vignette) ?? 0
        self.mist = try c.decodeIfPresent(Float.self, forKey: .mist) ?? 0
        if let explicitDiffusion = try c.decodeIfPresent(Float.self, forKey: .silverDiffusion) {
            self.silverDiffusion = max(0, min(1, explicitDiffusion))
        } else if let legacy = try? decoder.container(keyedBy: LegacyOpticsKeys.self) {
            let oldClarity = (try? legacy.decodeIfPresent(Float.self, forKey: .clarity)) ?? 0
            let oldSharpness = (try? legacy.decodeIfPresent(Float.self, forKey: .sharpness)) ?? 0
            let migrated = max(0, -oldSharpness) * 0.65 + max(0, -oldClarity) * 0.45
            self.silverDiffusion = max(0, min(1, migrated))
        } else {
            self.silverDiffusion = 0
        }
        self.curves = try c.decodeIfPresent(ToneCurves.self, forKey: .curves) ?? .default
        self.splitToning = try c.decodeIfPresent(SplitToning.self, forKey: .splitToning) ?? SplitToning()
        self.filmLUT = try c.decodeIfPresent(FilmLUTSettings.self, forKey: .filmLUT) ?? FilmLUTSettings()
        self.halation = try c.decodeIfPresent(HalationSettings.self, forKey: .halation) ?? HalationSettings()
        self.grain = try c.decodeIfPresent(FilmGrainSettings.self, forKey: .grain) ?? FilmGrainSettings()
        self.geometry = try c.decodeIfPresent(GeometrySettings.self, forKey: .geometry) ?? GeometrySettings()
    }
}

// MARK: - RAW Metadata

public struct RAWMetadata: @unchecked Sendable {
    public let fileName: String
    public let fileURL: URL
    public let width: Int
    public let height: Int
    public let cameraMake: String?
    public let cameraModel: String?
    public let lensModel: String?
    public let focalLength: Double?
    public let aperture: Double?
    public let shutterSpeed: Double?
    public let iso: Int?
    public let rawProperties: [CFString: Any]

    public init(
        fileName: String,
        fileURL: URL,
        width: Int,
        height: Int,
        cameraMake: String? = nil,
        cameraModel: String? = nil,
        lensModel: String? = nil,
        focalLength: Double? = nil,
        aperture: Double? = nil,
        shutterSpeed: Double? = nil,
        iso: Int? = nil,
        rawProperties: [CFString: Any] = [:]
    ) {
        self.fileName = fileName
        self.fileURL = fileURL
        self.width = width
        self.height = height
        self.cameraMake = cameraMake
        self.cameraModel = cameraModel
        self.lensModel = lensModel
        self.focalLength = focalLength
        self.aperture = aperture
        self.shutterSpeed = shutterSpeed
        self.iso = iso
        self.rawProperties = rawProperties
    }

    public var formattedShutterSpeed: String? {
        guard let t = shutterSpeed, t > 0 else { return nil }
        if t >= 1.0 {
            return String(format: "%.1fs", t)
        }
        let denom = Int((1.0 / t).rounded())
        return "1/\(denom)s"
    }

    public var summaryLine: String {
        var parts: [String] = []
        if let model = cameraModel { parts.append(model) }
        if let lens = lensModel { parts.append(lens) }
        if let fl = focalLength { parts.append("\(Int(fl.rounded()))mm") }
        if let ap = aperture { parts.append(String(format: "f/%.1f", ap)) }
        if let ss = formattedShutterSpeed { parts.append(ss) }
        if let iso = iso { parts.append("ISO \(iso)") }
        parts.append("\(width)×\(height)")
        return parts.joined(separator: "  •  ")
    }
}

// MARK: - JPEG Export Spec

public enum ResolutionPreset: Hashable, Identifiable, Sendable {
    case original
    case res4K
    case resWebHD
    case resCompact
    case custom(Int)

    public var id: String {
        switch self {
        case .original: return "original"
        case .res4K: return "4k"
        case .resWebHD: return "webhd"
        case .resCompact: return "compact"
        case .custom(let px): return "custom_\(px)"
        }
    }

    public var displayName: String {
        switch self {
        case .original: return "Original Full Res"
        case .res4K: return "4K (3840px)"
        case .resWebHD: return "Web HD (2048px)"
        case .resCompact: return "Compact (1200px)"
        case .custom(let px): return "Custom (\(px)px)"
        }
    }

    public var maxLongEdge: Int? {
        switch self {
        case .original: return nil
        case .res4K: return 3840
        case .resWebHD: return 2048
        case .resCompact: return 1200
        case .custom(let px): return max(128, px)
        }
    }
}

public enum OutputColorSpace: String, CaseIterable, Identifiable, Sendable {
    case sRGB = "sRGB"
    case displayP3 = "Display P3"
    case adobeRGB = "Adobe RGB (1998)"

    public var id: String { rawValue }

    public var cgColorSpace: CGColorSpace {
        switch self {
        case .sRGB:
            return CGColorSpace(name: CGColorSpace.sRGB)!
        case .displayP3:
            return CGColorSpace(name: CGColorSpace.displayP3)!
        case .adobeRGB:
            return CGColorSpace(name: CGColorSpace.adobeRGB1998)!
        }
    }
}

public enum ExportConflictPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case appendSuffix
    case overwrite

    public var id: String { rawValue }
}

public struct CompanionExportSpec: Sendable {
    public var resolutionPreset: ResolutionPreset
    public var maxFileSizeMB: Double?
    public var suffix: String

    public init(
        resolutionPreset: ResolutionPreset = .resWebHD,
        maxFileSizeMB: Double? = 5.0,
        suffix: String = "_2048px"
    ) {
        self.resolutionPreset = resolutionPreset
        self.maxFileSizeMB = maxFileSizeMB
        self.suffix = suffix
    }
}

public struct JPEGExportSpec: Sendable {
    public var resolutionPreset: ResolutionPreset
    public var colorSpace: OutputColorSpace
    public var quality: Double      // 0.5...1.0
    public var preserveEXIF: Bool
    public var stripGPS: Bool
    public var oneOfOnePrint: Bool
    public var numberedPrint: Bool
    public var conflictPolicy: ExportConflictPolicy
    public var maxFileSizeMB: Double?
    public var companion: CompanionExportSpec?

    public init(
        resolutionPreset: ResolutionPreset = .resWebHD,
        colorSpace: OutputColorSpace = .sRGB,
        quality: Double = 0.92,
        preserveEXIF: Bool = true,
        stripGPS: Bool = true,
        oneOfOnePrint: Bool = false,
        numberedPrint: Bool = false,
        conflictPolicy: ExportConflictPolicy = .appendSuffix,
        maxFileSizeMB: Double? = nil,
        companion: CompanionExportSpec? = nil
    ) {
        self.resolutionPreset = resolutionPreset
        self.colorSpace = colorSpace
        self.quality = quality
        self.preserveEXIF = preserveEXIF
        self.stripGPS = stripGPS
        self.oneOfOnePrint = oneOfOnePrint
        self.numberedPrint = numberedPrint
        self.conflictPolicy = conflictPolicy
        self.maxFileSizeMB = maxFileSizeMB
        self.companion = companion
    }
}
