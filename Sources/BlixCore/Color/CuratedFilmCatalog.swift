import Foundation
import simd

public enum FilmProcess: String, Codable, Hashable, Sendable {
    case colorNegative
    case bwNegative
    case slide
    case instant
    case cinemaNegative

    /// Numeric process code passed to Metal shaders (0 = no film stock / Original RAW).
    public var shaderCode: Float {
        switch self {
        case .colorNegative: return 1.0
        case .bwNegative: return 2.0
        case .slide: return 3.0
        case .instant: return 4.0
        case .cinemaNegative: return 5.0
        }
    }
}

public struct FilmCharacterRecipe: Hashable, Sendable {
    public var exposure: Float
    public var contrast: Float
    public var highlights: Float
    public var shadows: Float
    public var scannerTone: Float
    public var lensCharacter: Float
    public var vignette: Float
    public var silverDiffusion: Float
    public var mist: Float
    public var fade: Float
    public var halation: HalationSettings
    public var grain: FilmGrainSettings

    public static let rawDefault = FilmCharacterRecipe()

    public init(
        exposure: Float = 0.0,
        contrast: Float = 0.0,
        highlights: Float = 0.0,
        shadows: Float = 0.0,
        scannerTone: Float = 0.0,
        lensCharacter: Float = 0.0,
        vignette: Float = 0.0,
        silverDiffusion: Float = 0.0,
        mist: Float = 0.0,
        fade: Float = 0.0,
        halation: HalationSettings = HalationSettings(),
        grain: FilmGrainSettings = .none
    ) {
        self.exposure = exposure
        self.contrast = contrast
        self.highlights = highlights
        self.shadows = shadows
        self.scannerTone = scannerTone
        self.lensCharacter = lensCharacter
        self.vignette = vignette
        self.silverDiffusion = max(0.0, min(1.0, silverDiffusion))
        self.mist = mist
        self.fade = fade
        self.halation = halation
        self.grain = grain
    }
}

public struct CuratedFilmStock: Identifiable, Hashable, Sendable {
    public let id: String
    public let code: String
    public let name: String
    public let brand: String
    public let category: HaldCLUTCategory
    public let process: FilmProcess
    /// Optional middle-gray (18%) exposure offset in EV (`0.0` across all 70 sensitometrically
    /// calibrated 48^3 16-bit Display P3 HDR physical spectral film stocks).
    public let exposureBiasEV: Float
    public let subtitleZh: String
    public let subtitleEn: String
    public let haldRelativePath: String
    public let fallbackBuiltinID: String
    public let characterRecipe: FilmCharacterRecipe

    public init(
        id: String,
        code: String,
        name: String,
        brand: String,
        category: HaldCLUTCategory,
        process: FilmProcess,
        exposureBiasEV: Float = 0.0,
        subtitleZh: String,
        subtitleEn: String,
        haldRelativePath: String,
        fallbackBuiltinID: String,
        characterRecipe: FilmCharacterRecipe = .rawDefault
    ) {
        self.id = id
        self.code = code
        self.name = name
        self.brand = brand
        self.category = category
        self.process = process
        self.exposureBiasEV = exposureBiasEV
        self.subtitleZh = subtitleZh
        self.subtitleEn = subtitleEn
        self.haldRelativePath = haldRelativePath
        self.fallbackBuiltinID = fallbackBuiltinID
        self.characterRecipe = characterRecipe
    }
}

/// Curated 70-stock analog film catalog across 8 brands and 5 darkroom processes.
/// All 70 stocks (3 pure-math Blix neutral reference emulsions + 66 empirically calibrated 31-band spectral `.dlut` stocks + 1 Blix disposable stock)
/// use 48^3 16-bit Display P3 HDR (`flags = 1`, `[0, 8.0]` scene-linear P3) sensitometric & print/scanner models.
public final class CuratedFilmCatalog: @unchecked Sendable {
    // MARK: - Shared Grain & Halation Building Helpers

    private static func fineColorGrain(_ intensity: Float, size: Float = 0.84, roughness: Float = 0.36, chroma: Float = 0.22) -> FilmGrainSettings {
        FilmGrainSettings(profile: .fine100, intensity: intensity, size: size, roughness: roughness, chromaAmount: chroma)
    }

    private static func warm200Grain(_ intensity: Float, size: Float = 0.98, roughness: Float = 0.45, chroma: Float = 0.30) -> FilmGrainSettings {
        FilmGrainSettings(profile: .warm200, intensity: intensity, size: size, roughness: roughness, chromaAmount: chroma)
    }

    private static func mediumColorGrain(_ intensity: Float, size: Float = 1.12, roughness: Float = 0.54, chroma: Float = 0.36) -> FilmGrainSettings {
        FilmGrainSettings(profile: .medium400, intensity: intensity, size: size, roughness: roughness, chromaAmount: chroma)
    }

    private static func coarseColorGrain(_ intensity: Float, size: Float = 1.28, roughness: Float = 0.62, chroma: Float = 0.42) -> FilmGrainSettings {
        FilmGrainSettings(profile: .coarse800, intensity: intensity, size: size, roughness: roughness, chromaAmount: chroma)
    }

    private static func night1600Grain(_ intensity: Float, size: Float = 1.44, roughness: Float = 0.70, chroma: Float = 0.48) -> FilmGrainSettings {
        FilmGrainSettings(profile: .night1600, intensity: intensity, size: size, roughness: roughness, chromaAmount: chroma)
    }

    private static func monoFineGrain(_ intensity: Float, size: Float = 0.88, roughness: Float = 0.48) -> FilmGrainSettings {
        FilmGrainSettings(profile: .monoFine100, intensity: intensity, size: size, roughness: roughness, chromaAmount: 0.0)
    }

    private static func monoSilverGrain(_ intensity: Float, size: Float = 1.16, roughness: Float = 0.64) -> FilmGrainSettings {
        FilmGrainSettings(profile: .silverMono, intensity: intensity, size: size, roughness: roughness, chromaAmount: 0.0)
    }

    private static func monoPushGrain(_ intensity: Float, size: Float = 1.42, roughness: Float = 0.76) -> FilmGrainSettings {
        FilmGrainSettings(profile: .monoPush1600, intensity: intensity, size: size, roughness: roughness, chromaAmount: 0.0)
    }

    private static func bloomGlow(_ intensity: Float, threshold: Float = 0.78, radius: Float = 1.55) -> HalationSettings {
        HalationSettings(mode: .bloom, intensity: intensity, threshold: threshold, radius: radius)
    }

    private static func redHalation(_ intensity: Float, threshold: Float = 0.78, radius: Float = 1.55) -> HalationSettings {
        HalationSettings(mode: .halation, intensity: intensity, threshold: threshold, radius: radius)
    }

    public static let allStocks: [CuratedFilmStock] = [
        // MARK: - Blix (3) — Pure Optical Reference Standards
        CuratedFilmStock(
            id: "blixNeutral100",
            code: "BX100",
            name: "Blix Neutral 100",
            brand: "Blix",
            category: .color,
            process: .colorNegative,
            subtitleZh: "严格中性标准负片，柔和高光滚降与自然色彩厚度",
            subtitleEn: "Neutral color negative with smooth highlight roll-off",
            haldRelativePath: "",
            fallbackBuiltinID: "blixNeutral100",
            characterRecipe: FilmCharacterRecipe(
                grain: fineColorGrain(0.12, size: 0.84, roughness: 0.36, chroma: 0.22)
            )
        ),
        CuratedFilmStock(
            id: "blixPrint200",
            code: "BX200",
            name: "Blix Print 200",
            brand: "Blix",
            category: .color,
            process: .colorNegative,
            subtitleZh: "温润暗房相纸质感，柔和反差与空气感暗部",
            subtitleEn: "Soft matte print tone with gentle contrast & airy shadows",
            haldRelativePath: "",
            fallbackBuiltinID: "blixPrint200",
            characterRecipe: FilmCharacterRecipe(
                grain: warm200Grain(0.18, size: 0.96, roughness: 0.44, chroma: 0.28)
            )
        ),
        CuratedFilmStock(
            id: "blixSlide50",
            code: "BX50",
            name: "Blix Slide 50",
            brand: "Blix",
            category: .color,
            process: .slide,
            subtitleZh: "中性通透反转片，扎实暗部与深邃减色法色彩密度",
            subtitleEn: "Neutral positive slide with deep shadows & rich color density",
            haldRelativePath: "",
            fallbackBuiltinID: "blixSlide50",
            characterRecipe: FilmCharacterRecipe(
                grain: fineColorGrain(0.08, size: 0.78, roughness: 0.32, chroma: 0.18)
            )
        ),

        // MARK: - Kodak (28) — Tier 1: Color Negative & Slide (15) -> Tier 2: Cinema & Disposable (8) -> Tier 3: B&W (5)
        CuratedFilmStock(
            id: "kodakGold200",
            code: "G200",
            name: "Kodak Gold 200",
            brand: "Kodak",
            category: .color,
            process: .colorNegative,
            subtitleZh: "经典暖金日常负片，温润阳光感与明快红黄色彩",
            subtitleEn: "Classic golden everyday warmth & vivid reds",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.06,
                vignette: 0.10,
                silverDiffusion: 0.19,
                halation: HalationSettings(mode: .bloom, intensity: 0.06, threshold: 0.85, radius: 1.35),
                grain: warm200Grain(0.22, size: 1.00, roughness: 0.45, chroma: 0.32)
            )
        ),
        CuratedFilmStock(
            id: "kodakUltramax400",
            code: "UM400",
            name: "Kodak UltraMax 400",
            brand: "Kodak",
            category: .color,
            process: .colorNegative,
            subtitleZh: "鲜活街头日常卷，清澈蓝天与明快高饱和反差",
            subtitleEn: "Punchy everyday 400 with crisp blues & rich contrast",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.16,
                vignette: 0.18,
                silverDiffusion: 0.25,
                halation: HalationSettings(mode: .bloom, intensity: 0.10, threshold: 0.83, radius: 1.40),
                grain: mediumColorGrain(0.35, size: 1.14, roughness: 0.55, chroma: 0.40)
            )
        ),
        CuratedFilmStock(
            id: "portra400",
            code: "P400",
            name: "Kodak Portra 400",
            brand: "Kodak",
            category: .color,
            process: .colorNegative,
            subtitleZh: "经典人像暖调，柔和宽容高光",
            subtitleEn: "Warm skin tones & wide latitude",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.10,
                vignette: 0.10,
                silverDiffusion: 0.21,
                halation: bloomGlow(0.08, threshold: 0.82, radius: 1.45),
                grain: mediumColorGrain(0.28, size: 1.08, roughness: 0.50, chroma: 0.32)
            )
        ),
        CuratedFilmStock(
            id: "portra160",
            code: "P160",
            name: "Kodak Portra 160",
            brand: "Kodak",
            category: .color,
            process: .colorNegative,
            subtitleZh: "细腻清淡肤色，低反差柔美过渡",
            subtitleEn: "Fine-grain pastel portrait tones",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.06,
                vignette: 0.06,
                silverDiffusion: 0.15,
                halation: bloomGlow(0.06, threshold: 0.84, radius: 1.40),
                grain: fineColorGrain(0.15, size: 0.86, roughness: 0.36, chroma: 0.22)
            )
        ),
        CuratedFilmStock(
            id: "portra800",
            code: "P800",
            name: "Kodak Portra 800",
            brand: "Kodak",
            category: .color,
            process: .colorNegative,
            subtitleZh: "浓郁暗光暖调，饱满人像质感",
            subtitleEn: "Rich low-light warmth & saturated skin",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.16,
                vignette: 0.16,
                silverDiffusion: 0.28,
                halation: bloomGlow(0.11, threshold: 0.80, radius: 1.50),
                grain: coarseColorGrain(0.42, size: 1.25, roughness: 0.60, chroma: 0.40)
            )
        ),
        CuratedFilmStock(
            id: "portra400NC",
            code: "P400NC",
            name: "Kodak Portra 400 NC",
            brand: "Kodak",
            category: .color,
            process: .colorNegative,
            subtitleZh: "自然中性人像卷，清淡低反差",
            subtitleEn: "Natural neutral color & gentle skin",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.10,
                vignette: 0.08,
                silverDiffusion: 0.21,
                halation: bloomGlow(0.07, threshold: 0.83, radius: 1.45),
                grain: mediumColorGrain(0.26, size: 1.06, roughness: 0.48, chroma: 0.30)
            )
        ),
        CuratedFilmStock(
            id: "portra400VC",
            code: "P400VC",
            name: "Kodak Portra 400 VC",
            brand: "Kodak",
            category: .color,
            process: .colorNegative,
            subtitleZh: "鲜艳人像负片，浓郁暖黄与反差",
            subtitleEn: "Vivid portrait punch & warm contrast",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.10,
                vignette: 0.12,
                silverDiffusion: 0.20,
                halation: bloomGlow(0.08, threshold: 0.82, radius: 1.45),
                grain: mediumColorGrain(0.30, size: 1.10, roughness: 0.52, chroma: 0.36)
            )
        ),
        CuratedFilmStock(
            id: "ektar100",
            code: "EK100",
            name: "Kodak Ektar 100",
            brand: "Kodak",
            category: .color,
            process: .colorNegative,
            subtitleZh: "高饱和风光负片，明快红黄色彩",
            subtitleEn: "Vivid landscape saturation & punch",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.06,
                vignette: 0.10,
                silverDiffusion: 0.11,
                halation: bloomGlow(0.06, threshold: 0.84, radius: 1.35),
                grain: fineColorGrain(0.11, size: 0.80, roughness: 0.34, chroma: 0.22)
            )
        ),
        CuratedFilmStock(
            id: "kodakAerocolor125",
            code: "AERO",
            name: "Kodak Aerocolor IV 125",
            brand: "Kodak",
            category: .color,
            process: .colorNegative,
            subtitleZh: "无色罩航空负片，浓烈宝石红与深邃通透暗部",
            subtitleEn: "Clear-base aerial negative with jewel reds & deep blacks",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.10,
                silverDiffusion: 0.12,
                halation: redHalation(0.15, threshold: 0.80, radius: 1.50),
                grain: fineColorGrain(0.14, size: 0.85, roughness: 0.38, chroma: 0.24)
            )
        ),
        CuratedFilmStock(
            id: "kodakVericolor160",
            code: "VPS",
            name: "Kodak Vericolor III 160",
            brand: "Kodak",
            category: .color,
            process: .colorNegative,
            subtitleZh: "80 年代传奇人像卷，柔美暖棕阴影与奶油肤色",
            subtitleEn: "Vintage 1980s portrait classic with warm matte shadows",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.20,
                vignette: 0.16,
                silverDiffusion: 0.22,
                halation: bloomGlow(0.10, threshold: 0.80, radius: 1.50),
                grain: fineColorGrain(0.17, size: 0.90, roughness: 0.42, chroma: 0.28)
            )
        ),
        CuratedFilmStock(
            id: "kodakEktachromeE100",
            code: "E100D",
            name: "Kodak Ektachrome E100D",
            brand: "Kodak",
            category: .color,
            process: .slide,
            subtitleZh: "现代复刻专业正片，冰川蓝调、通透翠绿与纯净高光",
            subtitleEn: "Modern E100 daylight slide with crystalline blues & crisp whites",
            haldRelativePath: "",
            fallbackBuiltinID: "cinestill800t",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.12,
                silverDiffusion: 0.09,
                grain: fineColorGrain(0.12, size: 0.82, roughness: 0.35, chroma: 0.22)
            )
        ),
        CuratedFilmStock(
            id: "ektachrome100",
            code: "E100",
            name: "Kodak Ektachrome 100",
            brand: "Kodak",
            category: .color,
            process: .slide,
            subtitleZh: "清冷通透正片，干净蓝天与高反差",
            subtitleEn: "Cool, crisp daylight transparency",
            haldRelativePath: "",
            fallbackBuiltinID: "cinestill800t",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.12,
                silverDiffusion: 0.10,
                grain: fineColorGrain(0.14, size: 0.85, roughness: 0.37, chroma: 0.24)
            )
        ),
        CuratedFilmStock(
            id: "elitechrome200",
            code: "EC200",
            name: "Kodak Elite Chrome 200",
            brand: "Kodak",
            category: .color,
            process: .slide,
            subtitleZh: "复古旅行正片，明快暖调与扎实阴影",
            subtitleEn: "Vintage travel slide & rich warmth",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.12,
                silverDiffusion: 0.14,
                grain: warm200Grain(0.20, size: 0.96, roughness: 0.44, chroma: 0.28)
            )
        ),
        CuratedFilmStock(
            id: "kodachrome64",
            code: "K64",
            name: "Kodak Kodachrome 64",
            brand: "Kodak",
            category: .color,
            process: .slide,
            subtitleZh: "复古纪实正片，沉稳深红与暖金",
            subtitleEn: "Iconic archival slide warmth",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.12,
                silverDiffusion: 0.08,
                grain: fineColorGrain(0.11, size: 0.80, roughness: 0.34, chroma: 0.20)
            )
        ),
        CuratedFilmStock(
            id: "kodachrome25",
            code: "K25",
            name: "Kodak Kodachrome 25",
            brand: "Kodak",
            category: .color,
            process: .slide,
            subtitleZh: "传奇极低感正片，醇厚油画般色彩",
            subtitleEn: "Legendary archival slide richness",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.12,
                silverDiffusion: 0.06,
                grain: fineColorGrain(0.08, size: 0.76, roughness: 0.32, chroma: 0.18)
            )
        ),
        CuratedFilmStock(
            id: "kodakVision3_50D",
            code: "50D",
            name: "Kodak Vision3 50D",
            brand: "Kodak",
            category: .color,
            process: .cinemaNegative,
            subtitleZh: "极细日光电影卷（2393 印片），深沉银黑与纯净高光",
            subtitleEn: "Fine daylight cinema (2393 Premier) with deep blacks",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.10,
                vignette: 0.12,
                silverDiffusion: 0.14,
                halation: redHalation(0.16, threshold: 0.80, radius: 1.50),
                grain: fineColorGrain(0.09, size: 0.78, roughness: 0.34, chroma: 0.20)
            )
        ),
        CuratedFilmStock(
            id: "kodakVision3_250D",
            code: "250D",
            name: "Kodak Vision3 250D",
            brand: "Kodak",
            category: .color,
            process: .cinemaNegative,
            subtitleZh: "现代好莱坞日光电影主力（2383 印片），宽容奶油高光",
            subtitleEn: "Modern Hollywood daylight cinema (2383) & creamy highlights",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.12,
                vignette: 0.14,
                silverDiffusion: 0.20,
                halation: redHalation(0.18, threshold: 0.79, radius: 1.55),
                grain: warm200Grain(0.23, size: 1.00, roughness: 0.46, chroma: 0.30)
            )
        ),
        CuratedFilmStock(
            id: "kodakVision3_500T",
            code: "500T",
            name: "Kodak Vision3 500T",
            brand: "Kodak",
            category: .color,
            process: .cinemaNegative,
            subtitleZh: "经典灯光电影卷，清冷青蓝暗部与暖琥珀高光分离",
            subtitleEn: "Iconic tungsten cinema with cool teal shadows & amber highlights",
            haldRelativePath: "",
            fallbackBuiltinID: "cinestill800t",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.16,
                vignette: 0.16,
                silverDiffusion: 0.25,
                halation: redHalation(0.22, threshold: 0.78, radius: 1.55),
                grain: mediumColorGrain(0.36, size: 1.15, roughness: 0.56, chroma: 0.38)
            )
        ),
        CuratedFilmStock(
            id: "kodakVerita200D",
            code: "200D",
            name: "Kodak Verita 200D",
            brand: "Kodak",
            category: .color,
            process: .cinemaNegative,
            subtitleZh: "全新复古电影卷（5206），深邃青绿暗部与浓郁反差",
            subtitleEn: "Characterful 5206 cinema negative with deep emerald shadows",
            haldRelativePath: "",
            fallbackBuiltinID: "cinestill800t",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.13,
                vignette: 0.14,
                silverDiffusion: 0.20,
                halation: redHalation(0.18, threshold: 0.79, radius: 1.55),
                grain: warm200Grain(0.20, size: 0.96, roughness: 0.44, chroma: 0.28)
            )
        ),
        CuratedFilmStock(
            id: "kodakEastman5247",
            code: "5247",
            name: "Kodak Eastman 5247 II",
            brand: "Kodak",
            category: .color,
            process: .cinemaNegative,
            subtitleZh: "70/80 年代新好莱坞电影卷，醇厚酒红暗部与复古青天",
            subtitleEn: "1970s/80s New Hollywood cinema with warm mahogany shadows",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.18,
                vignette: 0.16,
                silverDiffusion: 0.28,
                halation: redHalation(0.20, threshold: 0.78, radius: 1.55),
                grain: warm200Grain(0.24, size: 1.02, roughness: 0.48, chroma: 0.32)
            )
        ),
        CuratedFilmStock(
            id: "kodakEXR200T",
            code: "EXR200",
            name: "Kodak EXR 200T",
            brand: "Kodak",
            category: .color,
            process: .cinemaNegative,
            subtitleZh: "90 年代经典电影负片（5293），温润暖金橄榄影调",
            subtitleEn: "1990s EXR cinema warmth with olive greens & gentle contrast",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.14,
                vignette: 0.14,
                silverDiffusion: 0.22,
                halation: redHalation(0.18, threshold: 0.79, radius: 1.55),
                grain: warm200Grain(0.20, size: 0.98, roughness: 0.45, chroma: 0.30)
            )
        ),
        CuratedFilmStock(
            id: "kodakVision320T",
            code: "320T",
            name: "Kodak Vision 320T",
            brand: "Kodak",
            category: .color,
            process: .cinemaNegative,
            subtitleZh: "经典低反差电影卷（5277），细腻粉彩中间调与柔和高光",
            subtitleEn: "Low-contrast 5277 cinema negative with pastel midtones",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.15,
                vignette: 0.14,
                silverDiffusion: 0.26,
                halation: redHalation(0.19, threshold: 0.79, radius: 1.55),
                grain: warm200Grain(0.26, size: 1.04, roughness: 0.48, chroma: 0.32)
            )
        ),
        CuratedFilmStock(
            id: "kodakFunSaver800",
            code: "FS800",
            name: "Kodak FunSaver 800",
            brand: "Kodak",
            category: .color,
            process: .colorNegative,
            subtitleZh: "柯达一次性相机晴天扫描，青透蓝天、暖金草木与奶油白云",
            subtitleEn: "Disposable 800 sunny Frontier scan with turquoise skies & creamy clouds",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.62,
                vignette: 0.48,
                silverDiffusion: 0.42,
                halation: HalationSettings(mode: .bloom, intensity: 0.20, threshold: 0.80, radius: 1.50),
                grain: coarseColorGrain(0.46, size: 1.28, roughness: 0.62, chroma: 0.44)
            )
        ),
        CuratedFilmStock(
            id: "kodakDoubleX5222",
            code: "5222",
            name: "Kodak Double-X 5222",
            brand: "Kodak",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "传奇黑白电影负片（2302 印片），丝滑银灰与克制高光",
            subtitleEn: "Legendary 35mm cinema B&W with silky midtones & smooth highlights",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.12,
                vignette: 0.14,
                silverDiffusion: 0.22,
                grain: monoSilverGrain(0.34, size: 1.15, roughness: 0.64)
            )
        ),
        CuratedFilmStock(
            id: "trix400",
            code: "TX400",
            name: "Kodak Tri-X 400",
            brand: "Kodak",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "硬朗纪实黑白，深沉黑位与高反差",
            subtitleEn: "Gritty, high-contrast photojournalism",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.12,
                vignette: 0.14,
                silverDiffusion: 0.21,
                grain: monoSilverGrain(0.38, size: 1.18, roughness: 0.68)
            )
        ),
        CuratedFilmStock(
            id: "tmax400",
            code: "TM400",
            name: "Kodak T-Max 400",
            brand: "Kodak",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "现代平板颗粒黑白，锐利中灰阶",
            subtitleEn: "Fine T-grain clarity & tonal range",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.10,
                silverDiffusion: 0.16,
                grain: monoSilverGrain(0.28, size: 1.06, roughness: 0.56)
            )
        ),
        CuratedFilmStock(
            id: "tmax100",
            code: "TM100",
            name: "Kodak T-Max 100",
            brand: "Kodak",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "极细颗粒黑白，清澈细腻灰阶",
            subtitleEn: "Ultra-fine T-grain & crisp tones",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.10,
                silverDiffusion: 0.09,
                grain: monoFineGrain(0.14, size: 0.88, roughness: 0.48)
            )
        ),
        CuratedFilmStock(
            id: "tmax3200",
            code: "TM3200",
            name: "Kodak T-Max 3200",
            brand: "Kodak",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "高感暗夜黑白，粗犷街拍质感",
            subtitleEn: "High-speed gritty night monochrome",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.16,
                vignette: 0.16,
                silverDiffusion: 0.31,
                grain: monoPushGrain(0.58, size: 1.42, roughness: 0.76)
            )
        ),

        // MARK: - Fuji (21) — Tier 1: Color Neg, Slide & Instant (16) -> Tier 2: Cinema (2) -> Tier 3: B&W (3)
        CuratedFilmStock(
            id: "fujiC200",
            code: "C200",
            name: "Fuji C200",
            brand: "Fuji",
            category: .color,
            process: .colorNegative,
            subtitleZh: "经典日系日常负片，通透暖绿草木与清澈青灰阴影",
            subtitleEn: "Everyday Japanese negative with warm greens & cool shadows",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.12,
                vignette: 0.12,
                silverDiffusion: 0.19,
                halation: bloomGlow(0.08, threshold: 0.84, radius: 1.38),
                grain: warm200Grain(0.22, size: 0.98, roughness: 0.45, chroma: 0.30)
            )
        ),
        CuratedFilmStock(
            id: "pro400h",
            code: "400H",
            name: "Fuji Pro 400H",
            brand: "Fuji",
            category: .color,
            process: .colorNegative,
            subtitleZh: "清新日系青绿暗部，通透空气感",
            subtitleEn: "Airy pastel greens & cool shadows",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.10,
                vignette: 0.10,
                silverDiffusion: 0.21,
                halation: bloomGlow(0.09, threshold: 0.82, radius: 1.45),
                grain: mediumColorGrain(0.28, size: 1.08, roughness: 0.50, chroma: 0.32)
            )
        ),
        CuratedFilmStock(
            id: "fuji160c",
            code: "160C",
            name: "Fuji Pro 160C",
            brand: "Fuji",
            category: .color,
            process: .colorNegative,
            subtitleZh: "通透人像负片，柔和高光与干净肤色",
            subtitleEn: "Clean portrait negative & crisp greens",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.06,
                vignette: 0.08,
                silverDiffusion: 0.15,
                halation: bloomGlow(0.06, threshold: 0.84, radius: 1.38),
                grain: fineColorGrain(0.15, size: 0.86, roughness: 0.37, chroma: 0.24)
            )
        ),
        CuratedFilmStock(
            id: "fujiPro160S",
            code: "160S",
            name: "Fuji Pro 160S",
            brand: "Fuji",
            category: .color,
            process: .colorNegative,
            subtitleZh: "柔美人像专业卷，清淡低反差粉彩与丝滑肤色",
            subtitleEn: "Soft pastel portrait negative with gentle low contrast",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.06,
                silverDiffusion: 0.17,
                halation: bloomGlow(0.08, threshold: 0.82, radius: 1.45),
                grain: fineColorGrain(0.15, size: 0.86, roughness: 0.36, chroma: 0.22)
            )
        ),
        CuratedFilmStock(
            id: "fuji800z",
            code: "800Z",
            name: "Fuji Pro 800Z",
            brand: "Fuji",
            category: .color,
            process: .colorNegative,
            subtitleZh: "暗光人像绝唱，柔润暖白与青绿暗部",
            subtitleEn: "Low-light portrait warmth & cool shadows",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.18,
                vignette: 0.16,
                silverDiffusion: 0.28,
                halation: bloomGlow(0.11, threshold: 0.80, radius: 1.50),
                grain: coarseColorGrain(0.42, size: 1.25, roughness: 0.60, chroma: 0.40)
            )
        ),
        CuratedFilmStock(
            id: "superiaReala100",
            code: "REALA",
            name: "Fuji Superia Reala 100",
            brand: "Fuji",
            category: .color,
            process: .colorNegative,
            subtitleZh: "四感色层经典卷，真实细腻自然色调",
            subtitleEn: "True-to-life color & subtle greens",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.06,
                vignette: 0.08,
                silverDiffusion: 0.11,
                halation: bloomGlow(0.06, threshold: 0.84, radius: 1.35),
                grain: fineColorGrain(0.14, size: 0.85, roughness: 0.38, chroma: 0.24)
            )
        ),
        CuratedFilmStock(
            id: "superia400",
            code: "S400",
            name: "Fuji Superia 400",
            brand: "Fuji",
            category: .color,
            process: .colorNegative,
            subtitleZh: "街头日常负片，翠绿阴影与明快反差",
            subtitleEn: "Crisp street look & emerald shadows",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.16,
                vignette: 0.18,
                silverDiffusion: 0.25,
                halation: bloomGlow(0.10, threshold: 0.83, radius: 1.42),
                grain: mediumColorGrain(0.35, size: 1.14, roughness: 0.55, chroma: 0.38)
            )
        ),
        CuratedFilmStock(
            id: "superia1600",
            code: "S1600",
            name: "Fuji Superia 1600",
            brand: "Fuji",
            category: .color,
            process: .colorNegative,
            subtitleZh: "高感夜景负片，浓郁绿青暗部氛围",
            subtitleEn: "High-speed night film atmosphere",
            haldRelativePath: "",
            fallbackBuiltinID: "cinestill800t",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.22,
                vignette: 0.22,
                silverDiffusion: 0.34,
                halation: bloomGlow(0.14, threshold: 0.81, radius: 1.50),
                grain: night1600Grain(0.56, size: 1.45, roughness: 0.70, chroma: 0.48)
            )
        ),
        CuratedFilmStock(
            id: "fujiNatura1600",
            code: "NT1600",
            name: "Fuji Natura 1600",
            brand: "Fuji",
            category: .color,
            process: .colorNegative,
            subtitleZh: "传奇高感日系负片，幽深蓝紫氛围与柔润高光",
            subtitleEn: "Cult Japanese high-speed negative with moody shadows & soft highlights",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.30,
                vignette: 0.26,
                silverDiffusion: 0.35,
                halation: bloomGlow(0.15, threshold: 0.80, radius: 1.55),
                grain: night1600Grain(0.52, size: 1.40, roughness: 0.68, chroma: 0.46)
            )
        ),
        CuratedFilmStock(
            id: "velvia50",
            code: "V50",
            name: "Fuji Velvia 50",
            brand: "Fuji",
            category: .color,
            process: .slide,
            subtitleZh: "极致浓郁反转片，深邃蓝绿与晚霞",
            subtitleEn: "Rich slide contrast for landscapes",
            haldRelativePath: "",
            fallbackBuiltinID: "cinestill800t",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.12,
                silverDiffusion: 0.08,
                grain: fineColorGrain(0.09, size: 0.78, roughness: 0.34, chroma: 0.20)
            )
        ),
        CuratedFilmStock(
            id: "provia100f",
            code: "PR100",
            name: "Fuji Provia 100F",
            brand: "Fuji",
            category: .color,
            process: .slide,
            subtitleZh: "中性准确反转片，清澈自然色彩",
            subtitleEn: "Neutral, crisp daylight slide",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.12,
                silverDiffusion: 0.09,
                grain: fineColorGrain(0.12, size: 0.82, roughness: 0.35, chroma: 0.22)
            )
        ),
        CuratedFilmStock(
            id: "provia400x",
            code: "PR400X",
            name: "Fuji Provia 400X",
            brand: "Fuji",
            category: .color,
            process: .slide,
            subtitleZh: "高速专业正片，明快反差与通透蓝色",
            subtitleEn: "High-speed crisp slide & vivid blues",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.12,
                silverDiffusion: 0.15,
                grain: mediumColorGrain(0.30, size: 1.10, roughness: 0.52, chroma: 0.34)
            )
        ),
        CuratedFilmStock(
            id: "astia100f",
            code: "AS100",
            name: "Fuji Astia 100F",
            brand: "Fuji",
            category: .color,
            process: .slide,
            subtitleZh: "柔和人像正片，温润肤色与平滑过渡",
            subtitleEn: "Soft portrait slide & smooth skin",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.12,
                silverDiffusion: 0.11,
                grain: fineColorGrain(0.12, size: 0.82, roughness: 0.35, chroma: 0.22)
            )
        ),
        CuratedFilmStock(
            id: "sensia100",
            code: "SEN100",
            name: "Fuji Sensia 100",
            brand: "Fuji",
            category: .color,
            process: .slide,
            subtitleZh: "清淡日常正片，自然温柔色彩",
            subtitleEn: "Natural everyday daylight slide",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.12,
                silverDiffusion: 0.11,
                grain: fineColorGrain(0.14, size: 0.85, roughness: 0.37, chroma: 0.24)
            )
        ),
        CuratedFilmStock(
            id: "fp100c",
            code: "FP100",
            name: "Fuji FP-100c",
            brand: "Fuji",
            category: .color,
            process: .instant,
            subtitleZh: "经典彩色撕拉片，怀旧浓郁氛围",
            subtitleEn: "Iconic instant peel-apart film look",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.26,
                vignette: 0.22,
                silverDiffusion: 0.33,
                halation: bloomGlow(0.14, threshold: 0.80, radius: 1.55),
                grain: fineColorGrain(0.13, size: 0.85, roughness: 0.38, chroma: 0.24)
            )
        ),
        CuratedFilmStock(
            id: "fujiInstaxColor",
            code: "INSTAX",
            name: "Fuji Instax Color",
            brand: "Fuji",
            category: .color,
            process: .instant,
            subtitleZh: "现代富士拍立得色彩，清冷粉彩高光与复古紫调暗部",
            subtitleEn: "Modern Fuji Instax instant film with pastel highlights & plum shadows",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.38,
                vignette: 0.24,
                silverDiffusion: 0.38,
                halation: bloomGlow(0.14, threshold: 0.80, radius: 1.55),
                grain: fineColorGrain(0.12, size: 0.84, roughness: 0.36, chroma: 0.22)
            )
        ),
        CuratedFilmStock(
            id: "fujiEterna500T",
            code: "ET500",
            name: "Fuji Eterna 500T",
            brand: "Fuji",
            category: .color,
            process: .cinemaNegative,
            subtitleZh: "经典富士电影卷（3513DI），柔和低反差与诗意青绿暗部",
            subtitleEn: "Iconic Fuji cinema negative with gentle contrast & serene teal shadows",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.14,
                vignette: 0.14,
                silverDiffusion: 0.27,
                halation: redHalation(0.20, threshold: 0.79, radius: 1.55),
                grain: mediumColorGrain(0.36, size: 1.15, roughness: 0.56, chroma: 0.38)
            )
        ),
        CuratedFilmStock(
            id: "fujiEternaVivid500T",
            code: "ETV500",
            name: "Fuji Eterna Vivid 500T",
            brand: "Fuji",
            category: .color,
            process: .cinemaNegative,
            subtitleZh: "浓郁富士电影卷（3523XD），饱满铜棕暗部与明快反差",
            subtitleEn: "Vivid Fuji cinema print with rich bronze depth & crisp contrast",
            haldRelativePath: "",
            fallbackBuiltinID: "superia400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.14,
                vignette: 0.14,
                silverDiffusion: 0.25,
                halation: redHalation(0.20, threshold: 0.79, radius: 1.55),
                grain: mediumColorGrain(0.36, size: 1.15, roughness: 0.56, chroma: 0.38)
            )
        ),
        CuratedFilmStock(
            id: "acros100",
            code: "ACROS",
            name: "Fuji Neopan Acros 100",
            brand: "Fuji",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "极细银盐黑白，丝滑高光与建筑质感",
            subtitleEn: "Ultra-fine grain & smooth highlights",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.10,
                silverDiffusion: 0.09,
                grain: monoFineGrain(0.14, size: 0.88, roughness: 0.48)
            )
        ),
        CuratedFilmStock(
            id: "neopan1600",
            code: "N1600",
            name: "Fuji Neopan 1600",
            brand: "Fuji",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "高感抓拍黑白，强烈明暗反差",
            subtitleEn: "High-speed street monochrome punch",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.16,
                vignette: 0.16,
                silverDiffusion: 0.29,
                grain: monoPushGrain(0.50, size: 1.38, roughness: 0.72)
            )
        ),
        CuratedFilmStock(
            id: "fp3000b",
            code: "FP3000",
            name: "Fuji FP-3000b",
            brand: "Fuji",
            category: .blackAndWhite,
            process: .instant,
            subtitleZh: "高速黑白撕拉片，硬朗街头质感",
            subtitleEn: "High-speed B&W instant peel-apart",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.28,
                vignette: 0.24,
                silverDiffusion: 0.38,
                halation: bloomGlow(0.14, threshold: 0.80, radius: 1.55),
                grain: monoPushGrain(0.52, size: 1.38, roughness: 0.72)
            )
        ),

        // MARK: - Ilford (6) — Tier 3: B&W (6)
        CuratedFilmStock(
            id: "ilfordHP5",
            code: "HP5",
            name: "Ilford HP5 Plus 400",
            brand: "Ilford",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "经典全色黑白，宽广灰阶层次",
            subtitleEn: "Classic panchromatic B&W latitude",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.12,
                vignette: 0.14,
                silverDiffusion: 0.21,
                grain: monoSilverGrain(0.36, size: 1.16, roughness: 0.64)
            )
        ),
        CuratedFilmStock(
            id: "ilfordFP4",
            code: "FP4",
            name: "Ilford FP4 Plus 125",
            brand: "Ilford",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "中速细腻黑白，丰富细节与影调",
            subtitleEn: "Medium-speed crisp B&W detail",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.10,
                vignette: 0.12,
                silverDiffusion: 0.13,
                grain: monoFineGrain(0.18, size: 0.92, roughness: 0.52)
            )
        ),
        CuratedFilmStock(
            id: "ilfordDelta400",
            code: "D400",
            name: "Ilford Delta 400",
            brand: "Ilford",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "现代高解析黑白，通透中间调",
            subtitleEn: "Modern high-acutance monochrome",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.12,
                silverDiffusion: 0.16,
                grain: monoSilverGrain(0.30, size: 1.08, roughness: 0.58)
            )
        ),
        CuratedFilmStock(
            id: "ilfordDelta100",
            code: "D100",
            name: "Ilford Delta 100",
            brand: "Ilford",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "极细颗粒黑白，静物风光建筑首选",
            subtitleEn: "Fine-grain high-resolution monochrome",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.10,
                silverDiffusion: 0.09,
                grain: monoFineGrain(0.14, size: 0.88, roughness: 0.48)
            )
        ),
        CuratedFilmStock(
            id: "ilfordDelta3200",
            code: "D3200",
            name: "Ilford Delta 3200",
            brand: "Ilford",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "暗夜高感黑白，浓烈氛围与粗颗粒",
            subtitleEn: "Low-light atmospheric B&W grain",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.16,
                vignette: 0.16,
                silverDiffusion: 0.32,
                grain: monoPushGrain(0.60, size: 1.44, roughness: 0.76)
            )
        ),
        CuratedFilmStock(
            id: "ilfordPanF50",
            code: "PANF",
            name: "Ilford Pan F Plus 50",
            brand: "Ilford",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "ISO 50 极细黑白，丝滑高反差影调",
            subtitleEn: "ISO 50 ultra-fine grain & rich contrast",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.06,
                vignette: 0.10,
                silverDiffusion: 0.08,
                grain: monoFineGrain(0.10, size: 0.84, roughness: 0.46)
            )
        ),

        // MARK: - Agfa (5) — Tier 1: Color Neg & Slide (4) -> Tier 3: B&W (1)
        CuratedFilmStock(
            id: "agfaVista100",
            code: "AV100",
            name: "Agfa Vista 100",
            brand: "Agfa",
            category: .color,
            process: .colorNegative,
            subtitleZh: "德系低感日常负片，炽热暖红表现与明朗通透反差",
            subtitleEn: "Crisp ISO 100 German everyday film with fiery reds & punch",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.10,
                vignette: 0.12,
                silverDiffusion: 0.14,
                halation: bloomGlow(0.08, threshold: 0.84, radius: 1.38),
                grain: fineColorGrain(0.15, size: 0.88, roughness: 0.40, chroma: 0.28)
            )
        ),
        CuratedFilmStock(
            id: "agfavista200",
            code: "AV200",
            name: "Agfa Vista 200",
            brand: "Agfa",
            category: .color,
            process: .colorNegative,
            subtitleZh: "浓烈欧系红调，温暖怀旧日常卷",
            subtitleEn: "Punchy reds & nostalgic warmth",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.16,
                vignette: 0.18,
                silverDiffusion: 0.19,
                halation: bloomGlow(0.11, threshold: 0.82, radius: 1.42),
                grain: warm200Grain(0.24, size: 1.00, roughness: 0.46, chroma: 0.34)
            )
        ),
        CuratedFilmStock(
            id: "agfaUltra100",
            code: "ULTRA",
            name: "Agfa Ultra Color 100",
            brand: "Agfa",
            category: .color,
            process: .colorNegative,
            subtitleZh: "极高饱和负片，浓艳红黄撞色",
            subtitleEn: "Ultra-vivid color saturation & punch",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.06,
                vignette: 0.10,
                silverDiffusion: 0.12,
                halation: bloomGlow(0.06, threshold: 0.84, radius: 1.35),
                grain: fineColorGrain(0.15, size: 0.86, roughness: 0.38, chroma: 0.26)
            )
        ),
        CuratedFilmStock(
            id: "agfaPrecisa100",
            code: "PREC",
            name: "Agfa Precisa 100",
            brand: "Agfa",
            category: .color,
            process: .slide,
            subtitleZh: "清冽德系正片，干净冷调与高亮",
            subtitleEn: "Crisp cool slide & clean highlights",
            haldRelativePath: "",
            fallbackBuiltinID: "cinestill800t",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.08,
                vignette: 0.12,
                silverDiffusion: 0.10,
                grain: fineColorGrain(0.14, size: 0.85, roughness: 0.38, chroma: 0.24)
            )
        ),
        CuratedFilmStock(
            id: "agfaAPX100",
            code: "APX",
            name: "Agfa APX 100",
            brand: "Agfa",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "德系经典黑白，扎实暗部密度",
            subtitleEn: "Classic German silver B&W depth",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.10,
                vignette: 0.12,
                silverDiffusion: 0.13,
                grain: monoFineGrain(0.16, size: 0.90, roughness: 0.52)
            )
        ),

        // MARK: - Polaroid (3) — Tier 1: Color Instant (3)
        CuratedFilmStock(
            id: "polaroid690",
            code: "P690",
            name: "Polaroid 690 Warm",
            brand: "Polaroid",
            category: .color,
            process: .instant,
            subtitleZh: "经典撕拉片暖调，独特青褐阴影",
            subtitleEn: "Instant peel-apart warmth & teal shadows",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.42,
                vignette: 0.24,
                silverDiffusion: 0.36,
                halation: bloomGlow(0.15, threshold: 0.80, radius: 1.55),
                grain: fineColorGrain(0.13, size: 0.86, roughness: 0.38, chroma: 0.26)
            )
        ),
        CuratedFilmStock(
            id: "polaroid669",
            code: "P669",
            name: "Polaroid 669",
            brand: "Polaroid",
            category: .color,
            process: .instant,
            subtitleZh: "经典宝丽来一次成像，柔和奶油色调",
            subtitleEn: "Classic instant film soft pastel palette",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.44,
                vignette: 0.26,
                silverDiffusion: 0.38,
                halation: bloomGlow(0.16, threshold: 0.80, radius: 1.55),
                grain: fineColorGrain(0.13, size: 0.86, roughness: 0.38, chroma: 0.26)
            )
        ),
        CuratedFilmStock(
            id: "polaroidPX680",
            code: "PX680",
            name: "Polaroid PX-680",
            brand: "Polaroid",
            category: .color,
            process: .instant,
            subtitleZh: "经典 600 相纸风味，复古偏青暗部",
            subtitleEn: "Vintage instant 600 teal-tinted shadows",
            haldRelativePath: "",
            fallbackBuiltinID: "portra400",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.44,
                vignette: 0.26,
                silverDiffusion: 0.44,
                halation: bloomGlow(0.16, threshold: 0.80, radius: 1.55),
                grain: fineColorGrain(0.14, size: 0.88, roughness: 0.40, chroma: 0.28)
            )
        ),

        // MARK: - Rollei (2) — Tier 3: B&W (2)
        CuratedFilmStock(
            id: "rolleiRetro80s",
            code: "R80S",
            name: "Rollei Retro 80s",
            brand: "Rollei",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "德系高反差黑白，深邃通透暗调",
            subtitleEn: "Deep contrast & extended red sensitivity",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.10,
                vignette: 0.16,
                silverDiffusion: 0.10,
                grain: monoFineGrain(0.13, size: 0.86, roughness: 0.50)
            )
        ),
        CuratedFilmStock(
            id: "rolleiIR400",
            code: "RIR",
            name: "Rollei IR 400",
            brand: "Rollei",
            category: .blackAndWhite,
            process: .bwNegative,
            subtitleZh: "近红外黑白感，深黑天空与通透植被",
            subtitleEn: "Infrared-inspired dark skies & bright foliage",
            haldRelativePath: "",
            fallbackBuiltinID: "ilfordHP5",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.12,
                vignette: 0.18,
                silverDiffusion: 0.23,
                halation: redHalation(0.16, threshold: 0.78, radius: 1.50),
                grain: monoSilverGrain(0.34, size: 1.15, roughness: 0.64)
            )
        ),

        // MARK: - Lomography (2) — Tier 1: Color Negative (2)
        CuratedFilmStock(
            id: "lomoXPro200",
            code: "XPRO",
            name: "Lomography X-Pro 200",
            brand: "Lomography",
            category: .color,
            process: .colorNegative,
            subtitleZh: "正片负冲戏剧色彩，青绿阴影与明黄高光",
            subtitleEn: "Cross-processed teal shadows & bold contrast",
            haldRelativePath: "",
            fallbackBuiltinID: "cinestill800t",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.48,
                vignette: 0.34,
                silverDiffusion: 0.24,
                halation: redHalation(0.18, threshold: 0.78, radius: 1.55),
                grain: warm200Grain(0.25, size: 1.02, roughness: 0.48, chroma: 0.34)
            )
        ),
        CuratedFilmStock(
            id: "lomoRedscale100",
            code: "RED",
            name: "Lomography Redscale 100",
            brand: "Lomography",
            category: .color,
            process: .colorNegative,
            subtitleZh: "反装红调胶片，炽热琥珀与落日红橙",
            subtitleEn: "Reverse-wound fiery amber & crimson look",
            haldRelativePath: "",
            fallbackBuiltinID: "gold200",
            characterRecipe: FilmCharacterRecipe(
                lensCharacter: 0.48,
                vignette: 0.34,
                silverDiffusion: 0.32,
                halation: redHalation(0.18, threshold: 0.78, radius: 1.55),
                grain: fineColorGrain(0.15, size: 0.88, roughness: 0.40, chroma: 0.28)
            )
        )
    ]

    public static func stock(for id: String?) -> CuratedFilmStock? {
        guard let id else { return nil }
        return allStocks.first { $0.id == id }
    }

    private let lock = NSLock()
    private var cache: [String: LUT3D] = [:]

    public init() {}

    private static let resourceBundle: Bundle? = {
        let bundleName = "blix_BlixCore.bundle"
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent(bundleName),
            Bundle.main.bundleURL.appendingPathComponent(bundleName),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(bundleName)
        ]
        for case let url? in candidates {
            if let b = Bundle(url: url) {
                return b
            }
        }
        return Bundle.module
    }()

    public func loadLUT(for stockID: String?) -> LUT3D? {
        guard let stock = Self.stock(for: stockID) else { return nil }

        lock.lock()
        if let cached = cache[stock.id] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var loaded: LUT3D?
        if let url = Self.resourceBundle?.url(forResource: stock.id, withExtension: "dlut", subdirectory: "FilmLUTs") {
            loaded = try? LUTParser.parseBinaryLUT(url: url, title: stock.name)
        }

        if loaded == nil {
            loaded = BuiltinFilmLUTs.preset(for: stock.fallbackBuiltinID)?.lut
        }

        // Enforce pure monochrome neutrality for all Black-and-White stocks
        if let lut = loaded, stock.category == .blackAndWhite {
            let monoData = lut.data.map { v -> SIMD4<Float> in
                let y = 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z
                return SIMD4<Float>(y, y, y, v.w)
            }
            loaded = LUT3D(
                title: lut.title,
                size: lut.size,
                flags: lut.flags,
                domainMin: lut.domainMin,
                domainMax: lut.domainMax,
                data: monoData
            )
        }

        if let lut = loaded {
            lock.lock()
            cache[stock.id] = lut
            lock.unlock()
        }
        return loaded
    }
}
