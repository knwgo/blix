import Foundation
import SwiftUI
import BlixCore

enum AppLanguage: String, CaseIterable, Identifiable {
    case zhHans = "zh-Hans"
    case en = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

enum DarkroomCanvasGamut: String, CaseIterable, Identifiable {
    case sRGB = "sRGB"
    case displayP3 = "Display P3"

    var id: String { rawValue }

    var displayName: String { rawValue }
}

enum ExportResolutionOption: String, CaseIterable, Identifiable {
    case original = "original"
    case res4K = "4k"
    case webHD = "webhd"
    case compact = "compact"
    case custom = "custom"

    var id: String { rawValue }

    var l10nKey: L10n.Key {
        switch self {
        case .original: return .resOriginal
        case .res4K: return .res4K
        case .webHD: return .resWebHD
        case .compact: return .resCompact
        case .custom: return .resCustom
        }
    }

    func toResolutionPreset(customLongEdge: Int) -> ResolutionPreset {
        switch self {
        case .original: return .original
        case .res4K: return .res4K
        case .webHD: return .resWebHD
        case .compact: return .resCompact
        case .custom: return .custom(max(128, customLongEdge))
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let language = "blix.settings.language"
        static let darkroomCanvasGamut = "blix.settings.darkroomCanvasGamut"
        static let defaultColorSpace = "blix.settings.defaultColorSpace"
        static let defaultJPEGQuality = "blix.settings.defaultJPEGQuality"
        static let defaultResolutionPreset = "blix.settings.defaultResolutionPreset"
        static let defaultCustomLongEdge = "blix.settings.defaultCustomLongEdge"
        static let defaultPreserveEXIF = "blix.settings.defaultPreserveEXIF"
        static let defaultStripGPS = "blix.settings.defaultStripGPS"
        static let defaultOneOfOnePrint = "blix.settings.defaultOneOfOnePrint"
        static let enableDevelopingTrayAnimation = "blix.settings.enableDevelopingTrayAnimation"
        static let defaultExportFolderPath = "blix.settings.defaultExportFolderPath"
        static let defaultConflictPolicy = "blix.settings.defaultConflictPolicy"
        static let defaultLimitFileSize = "blix.settings.defaultLimitFileSize"
        static let defaultMaxFileSizeMB = "blix.settings.defaultMaxFileSizeMB"
        static let defaultEnableCompanionExport = "blix.settings.defaultEnableCompanionExport"
        static let defaultCompanionResolution = "blix.settings.defaultCompanionResolution"
        static let defaultCompanionLimitFileSize = "blix.settings.defaultCompanionLimitFileSize"
        static let defaultCompanionMaxFileSizeMB = "blix.settings.defaultCompanionMaxFileSizeMB"
        static let showFilmstrip = "blix.settings.showFilmstrip"
        static let showLightTableFilmstrip = "blix.settings.showLightTableFilmstrip"
        static let favoriteStocks = "blix.settings.favoriteStocks"
        static let printEditionCounter = "blix.printEditionCounter"
        static let physicsNPS = "blix.settings.physicsNPS"
        static let physicsCrowded = "blix.settings.physicsCrowded"
        static let physicsMTF = "blix.settings.physicsMTF"
        static let physicsPush = "blix.settings.physicsPush"
        static let enableSoundEffects = "blix.settings.enableSoundEffects"
        static let enableHaptics = "blix.settings.enableHaptics"
        static let enableLibRawFallback = "blix.settings.enableLibRawFallback"
        static let customAspectRatios = "blix.settings.customAspectRatios"
    }

    @Published var language: AppLanguage {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: Keys.language) }
    }

    @Published var darkroomCanvasGamut: DarkroomCanvasGamut {
        didSet { UserDefaults.standard.set(darkroomCanvasGamut.rawValue, forKey: Keys.darkroomCanvasGamut) }
    }

    @Published var defaultExportColorSpace: OutputColorSpace {
        didSet { UserDefaults.standard.set(defaultExportColorSpace.rawValue, forKey: Keys.defaultColorSpace) }
    }

    @Published var defaultJPEGQuality: Double {
        didSet { UserDefaults.standard.set(defaultJPEGQuality, forKey: Keys.defaultJPEGQuality) }
    }

    @Published var defaultResolutionPreset: ExportResolutionOption {
        didSet { UserDefaults.standard.set(defaultResolutionPreset.rawValue, forKey: Keys.defaultResolutionPreset) }
    }

    @Published var defaultCustomLongEdge: Int {
        didSet { UserDefaults.standard.set(defaultCustomLongEdge, forKey: Keys.defaultCustomLongEdge) }
    }

    @Published var defaultPreserveEXIF: Bool {
        didSet { UserDefaults.standard.set(defaultPreserveEXIF, forKey: Keys.defaultPreserveEXIF) }
    }

    @Published var defaultStripGPS: Bool {
        didSet { UserDefaults.standard.set(defaultStripGPS, forKey: Keys.defaultStripGPS) }
    }

    @Published var defaultOneOfOnePrint: Bool {
        didSet { UserDefaults.standard.set(defaultOneOfOnePrint, forKey: Keys.defaultOneOfOnePrint) }
    }

    @Published var enableDevelopingTrayAnimation: Bool {
        didSet { UserDefaults.standard.set(enableDevelopingTrayAnimation, forKey: Keys.enableDevelopingTrayAnimation) }
    }

    @Published var defaultExportFolderPath: String {
        didSet { UserDefaults.standard.set(defaultExportFolderPath, forKey: Keys.defaultExportFolderPath) }
    }

    @Published var defaultConflictPolicy: ExportConflictPolicy {
        didSet { UserDefaults.standard.set(defaultConflictPolicy.rawValue, forKey: Keys.defaultConflictPolicy) }
    }

    @Published var defaultLimitFileSize: Bool {
        didSet { UserDefaults.standard.set(defaultLimitFileSize, forKey: Keys.defaultLimitFileSize) }
    }

    @Published var defaultMaxFileSizeMB: Double {
        didSet { UserDefaults.standard.set(defaultMaxFileSizeMB, forKey: Keys.defaultMaxFileSizeMB) }
    }

    @Published var defaultEnableCompanionExport: Bool {
        didSet { UserDefaults.standard.set(defaultEnableCompanionExport, forKey: Keys.defaultEnableCompanionExport) }
    }

    @Published var defaultCompanionResolution: ExportResolutionOption {
        didSet { UserDefaults.standard.set(defaultCompanionResolution.rawValue, forKey: Keys.defaultCompanionResolution) }
    }

    @Published var defaultCompanionLimitFileSize: Bool {
        didSet { UserDefaults.standard.set(defaultCompanionLimitFileSize, forKey: Keys.defaultCompanionLimitFileSize) }
    }

    @Published var defaultCompanionMaxFileSizeMB: Double {
        didSet { UserDefaults.standard.set(defaultCompanionMaxFileSizeMB, forKey: Keys.defaultCompanionMaxFileSizeMB) }
    }

    @Published var showFilmstrip: Bool {
        didSet { UserDefaults.standard.set(showFilmstrip, forKey: Keys.showFilmstrip) }
    }

    @Published var showLightTableFilmstrip: Bool {
        didSet { UserDefaults.standard.set(showLightTableFilmstrip, forKey: Keys.showLightTableFilmstrip) }
    }

    @Published var favoriteStockIDs: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(favoriteStockIDs), forKey: Keys.favoriteStocks)
        }
    }

    @Published var enableMultiLayerNPS: Bool {
        didSet { UserDefaults.standard.set(enableMultiLayerNPS, forKey: Keys.physicsNPS) }
    }

    @Published var enableCrowdedEmulsions: Bool {
        didSet { UserDefaults.standard.set(enableCrowdedEmulsions, forKey: Keys.physicsCrowded) }
    }

    @Published var enableEmulsionMTF: Bool {
        didSet { UserDefaults.standard.set(enableEmulsionMTF, forKey: Keys.physicsMTF) }
    }

    @Published var enableExposureCoupling: Bool {
        didSet { UserDefaults.standard.set(enableExposureCoupling, forKey: Keys.physicsPush) }
    }

    @Published var enableSoundEffects: Bool {
        didSet {
            UserDefaults.standard.set(enableSoundEffects, forKey: Keys.enableSoundEffects)
            BlixFeedback.shared.soundEnabled = enableSoundEffects
        }
    }

    @Published var enableHaptics: Bool {
        didSet {
            UserDefaults.standard.set(enableHaptics, forKey: Keys.enableHaptics)
            BlixFeedback.shared.hapticsEnabled = enableHaptics
        }
    }

    @Published var enableLibRawFallback: Bool {
        didSet {
            UserDefaults.standard.set(enableLibRawFallback, forKey: Keys.enableLibRawFallback)
            LibRawDecoder.shared.isFallbackEnabled = enableLibRawFallback
        }
    }

    @Published var customAspectRatios: [CustomAspectRatio] {
        didSet {
            if let data = try? JSONEncoder().encode(customAspectRatios) {
                UserDefaults.standard.set(data, forKey: Keys.customAspectRatios)
            }
        }
    }

    var grainPhysics: GrainPhysicsOptions {
        GrainPhysicsOptions(
            enableMultiLayerNPS: enableMultiLayerNPS,
            enableCrowdedEmulsions: enableCrowdedEmulsions,
            enableEmulsionMTF: enableEmulsionMTF,
            enableExposureCoupling: enableExposureCoupling
        )
    }

    init() {
        let ud = UserDefaults.standard

        if let savedLang = ud.string(forKey: Keys.language),
           let parsed = AppLanguage(rawValue: savedLang) {
            self.language = parsed
        } else {
            let sys = Locale.preferredLanguages.first ?? "en"
            self.language = sys.hasPrefix("zh") ? .zhHans : .en
        }

        if let savedGamut = ud.string(forKey: Keys.darkroomCanvasGamut),
           let parsedGamut = DarkroomCanvasGamut(rawValue: savedGamut) {
            self.darkroomCanvasGamut = parsedGamut
        } else {
            self.darkroomCanvasGamut = .sRGB
        }

        if let savedCS = ud.string(forKey: Keys.defaultColorSpace),
           let parsed = OutputColorSpace(rawValue: savedCS) {
            self.defaultExportColorSpace = parsed
        } else {
            self.defaultExportColorSpace = .sRGB
        }

        let q = ud.double(forKey: Keys.defaultJPEGQuality)
        self.defaultJPEGQuality = (q >= 0.5 && q <= 1.0) ? q : 0.92

        if let savedRes = ud.string(forKey: Keys.defaultResolutionPreset),
           let parsedRes = ExportResolutionOption(rawValue: savedRes) {
            self.defaultResolutionPreset = parsedRes
        } else {
            self.defaultResolutionPreset = .webHD
        }

        let edge = ud.integer(forKey: Keys.defaultCustomLongEdge)
        self.defaultCustomLongEdge = edge >= 128 ? edge : 1600

        self.defaultPreserveEXIF = ud.object(forKey: Keys.defaultPreserveEXIF) != nil ? ud.bool(forKey: Keys.defaultPreserveEXIF) : true
        self.defaultStripGPS = ud.object(forKey: Keys.defaultStripGPS) != nil ? ud.bool(forKey: Keys.defaultStripGPS) : true
        self.defaultOneOfOnePrint = ud.object(forKey: Keys.defaultOneOfOnePrint) != nil ? ud.bool(forKey: Keys.defaultOneOfOnePrint) : false
        self.enableDevelopingTrayAnimation = ud.object(forKey: Keys.enableDevelopingTrayAnimation) != nil ? ud.bool(forKey: Keys.enableDevelopingTrayAnimation) : true

        self.defaultExportFolderPath = ud.string(forKey: Keys.defaultExportFolderPath) ?? ""
        if let savedConflict = ud.string(forKey: Keys.defaultConflictPolicy),
           let parsedConflict = ExportConflictPolicy(rawValue: savedConflict) {
            self.defaultConflictPolicy = parsedConflict
        } else {
            self.defaultConflictPolicy = .appendSuffix
        }
        self.defaultLimitFileSize = ud.object(forKey: Keys.defaultLimitFileSize) != nil ? ud.bool(forKey: Keys.defaultLimitFileSize) : false
        let maxMB = ud.double(forKey: Keys.defaultMaxFileSizeMB)
        self.defaultMaxFileSizeMB = maxMB > 0.1 ? maxMB : 10.0

        self.defaultEnableCompanionExport = ud.object(forKey: Keys.defaultEnableCompanionExport) != nil ? ud.bool(forKey: Keys.defaultEnableCompanionExport) : false
        if let savedCompRes = ud.string(forKey: Keys.defaultCompanionResolution),
           let parsedCompRes = ExportResolutionOption(rawValue: savedCompRes) {
            self.defaultCompanionResolution = parsedCompRes
        } else {
            self.defaultCompanionResolution = .webHD
        }
        self.defaultCompanionLimitFileSize = ud.object(forKey: Keys.defaultCompanionLimitFileSize) != nil ? ud.bool(forKey: Keys.defaultCompanionLimitFileSize) : true
        let compMaxMB = ud.double(forKey: Keys.defaultCompanionMaxFileSizeMB)
        self.defaultCompanionMaxFileSizeMB = compMaxMB > 0.1 ? compMaxMB : 5.0

        if ud.object(forKey: Keys.showFilmstrip) != nil {
            self.showFilmstrip = ud.bool(forKey: Keys.showFilmstrip)
        } else {
            self.showFilmstrip = true
        }

        if ud.object(forKey: Keys.showLightTableFilmstrip) != nil {
            self.showLightTableFilmstrip = ud.bool(forKey: Keys.showLightTableFilmstrip)
        } else {
            self.showLightTableFilmstrip = true
        }

        if let savedFavs = ud.array(forKey: Keys.favoriteStocks) as? [String] {
            self.favoriteStockIDs = Set(savedFavs)
        } else {
            self.favoriteStockIDs = ["portra400", "pro400h", "acros100"]
        }

        self.enableMultiLayerNPS = ud.object(forKey: Keys.physicsNPS) != nil ? ud.bool(forKey: Keys.physicsNPS) : true
        self.enableCrowdedEmulsions = ud.object(forKey: Keys.physicsCrowded) != nil ? ud.bool(forKey: Keys.physicsCrowded) : true
        self.enableEmulsionMTF = ud.object(forKey: Keys.physicsMTF) != nil ? ud.bool(forKey: Keys.physicsMTF) : true
        self.enableExposureCoupling = ud.object(forKey: Keys.physicsPush) != nil ? ud.bool(forKey: Keys.physicsPush) : true

        let soundOn = ud.object(forKey: Keys.enableSoundEffects) != nil ? ud.bool(forKey: Keys.enableSoundEffects) : true
        let hapticsOn = ud.object(forKey: Keys.enableHaptics) != nil ? ud.bool(forKey: Keys.enableHaptics) : true
        self.enableSoundEffects = soundOn
        self.enableHaptics = hapticsOn
        BlixFeedback.shared.soundEnabled = soundOn
        BlixFeedback.shared.hapticsEnabled = hapticsOn

        let librawOn = ud.object(forKey: Keys.enableLibRawFallback) != nil ? ud.bool(forKey: Keys.enableLibRawFallback) : true
        self.enableLibRawFallback = librawOn
        LibRawDecoder.shared.isFallbackEnabled = librawOn

        if let data = ud.data(forKey: Keys.customAspectRatios),
           let decoded = try? JSONDecoder().decode([CustomAspectRatio].self, from: data) {
            self.customAspectRatios = decoded.filter { CustomAspectRatio.isValid(width: $0.width, height: $0.height) }
        } else {
            self.customAspectRatios = []
        }
    }

    func t(_ key: L10n.Key) -> String {
        L10n.text(key, lang: language)
    }

    func formatFrameCount(_ count: Int) -> String {
        L10n.formatFrameCount(count, lang: language)
    }

    func formatPickedCount(_ count: Int) -> String {
        L10n.formatPickedCount(count, lang: language)
    }

    func formatRejectedCount(_ count: Int) -> String {
        L10n.formatRejectedCount(count, lang: language)
    }

    func formatFramePosition(current: Int, total: Int) -> String {
        L10n.formatFramePosition(current: current, total: total, lang: language)
    }

    func toggleFavorite(_ stockID: String) {
        if favoriteStockIDs.contains(stockID) {
            favoriteStockIDs.remove(stockID)
        } else {
            favoriteStockIDs.insert(stockID)
        }
    }

    /// Read-only preview of the next archival print edition number (never mutates `blix.printEditionCounter`).
    var peekNextPrintEditionNumber: Int {
        UserDefaults.standard.integer(forKey: Keys.printEditionCounter) + 1
    }

    /// Read-only formatted print edition stamp preview (e.g. `"#0071"`).
    var formattedNextPrintEditionPreview: String {
        String(format: "#%04d", peekNextPrintEditionNumber)
    }

    func nextPrintEditionNumber() -> Int {
        let current = UserDefaults.standard.integer(forKey: Keys.printEditionCounter)
        let next = current + 1
        UserDefaults.standard.set(next, forKey: Keys.printEditionCounter)
        return next
    }

    enum AddCustomAspectRatioResult: Equatable {
        case added(CustomAspectRatio)
        case invalidInput
        case outOfRange
        case alreadyExists
    }

    @discardableResult
    func addCustomAspectRatio(width: Double, height: Double) -> AddCustomAspectRatioResult {
        guard width.isFinite, height.isFinite, width >= 0.05, height >= 0.05, width <= 9999, height <= 9999 else {
            return .invalidInput
        }
        guard CustomAspectRatio.isValid(width: width, height: height) else {
            return .outOfRange
        }
        let candidate = CustomAspectRatio(width: width, height: height)
        if CropAspectRatio.builtInFixedLabels.contains(candidate.id)
            || customAspectRatios.contains(where: { $0.id == candidate.id }) {
            return .alreadyExists
        }
        customAspectRatios.append(candidate)
        return .added(candidate)
    }

    func removeCustomAspectRatio(_ ratio: CustomAspectRatio) {
        customAspectRatios.removeAll { $0.id == ratio.id }
    }

    func rollbackPrintEditionNumber(ifCurrentEquals expected: Int) {
        let current = UserDefaults.standard.integer(forKey: Keys.printEditionCounter)
        if current == expected && current > 0 {
            UserDefaults.standard.set(current - 1, forKey: Keys.printEditionCounter)
        }
    }
}
