import Foundation
import SwiftUI
import Metal
import CoreImage
import AppKit
import UniformTypeIdentifiers
import BlixCore

enum WorkspaceMode: String, CaseIterable {
    case contactSheet
    case darkroom
}

enum FilmShelfFilter: String, CaseIterable {
    case all, favorites, color, bw
}

/// Canonical 5-tier ISO grain texture presets for the Darkroom UI.
/// Maps cleanly onto all 8 non-none `GrainProfile` cases while keeping `BlixCore` rawValues untouched.
enum GrainISOTier: Int, CaseIterable, Identifiable, Equatable {
    case iso100
    case iso200
    case iso400
    case iso800
    case iso1600

    var id: Int { rawValue }

    init?(profile: GrainProfile) {
        switch profile {
        case .none:
            return nil
        case .fine100, .monoFine100:
            self = .iso100
        case .warm200:
            self = .iso200
        case .medium400, .silverMono:
            self = .iso400
        case .coarse800:
            self = .iso800
        case .night1600, .monoPush1600:
            self = .iso1600
        }
    }

    func resolvedProfile(isBWStock: Bool) -> GrainProfile {
        switch self {
        case .iso100: return isBWStock ? .monoFine100 : .fine100
        case .iso200: return .warm200
        case .iso400: return isBWStock ? .silverMono : .medium400
        case .iso800: return .coarse800
        case .iso1600: return isBWStock ? .monoPush1600 : .night1600
        }
    }

    var l10nKey: L10n.Key {
        switch self {
        case .iso100: return .grainFine100
        case .iso200: return .grainWarm200
        case .iso400: return .grainClassic400
        case .iso800: return .grainCoarse800
        case .iso1600: return .grainNight1600
        }
    }
}

enum LoupeMagnification: Int, CaseIterable, Identifiable {
    case x2 = 2
    case x4 = 4
    case x8 = 8

    var id: Int { rawValue }
    var label: String { "\(rawValue)×" }
    var factor: CGFloat { CGFloat(rawValue) }

    func stepped(up: Bool) -> LoupeMagnification {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return self }
        let next = up ? min(all.count - 1, idx + 1) : max(0, idx - 1)
        return all[next]
    }
}

/// Thread-safe bounded LRU cache for 2048px linear RAW proxy textures (~22 MB each; 10 slots ~ 220 MB VRAM)
/// plus lightweight RAWMetadata so `← / →` navigation and neighbor prefetching switch in <10ms without re-decoding.
private final class ProxyTextureCache: @unchecked Sendable {
    struct Entry {
        let metadata: RAWMetadata
        let texture: MTLTexture
    }

    private let lock = NSLock()
    private let maxProxyCount: Int
    private var entries: [URL: Entry] = [:]
    private var lruOrder: [URL] = []
    private var metadataCache: [URL: RAWMetadata] = [:]

    init(maxProxyCount: Int = 10) {
        self.maxProxyCount = max(2, maxProxyCount)
    }

    func getProxy(for url: URL) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[url] else { return nil }
        if lruOrder.last != url {
            lruOrder.removeAll { $0 == url }
            lruOrder.append(url)
        }
        return entry
    }

    func hasProxy(for url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return entries[url] != nil
    }

    func getMetadata(for url: URL) -> RAWMetadata? {
        lock.lock()
        defer { lock.unlock() }
        return entries[url]?.metadata ?? metadataCache[url]
    }

    func storeMetadata(_ meta: RAWMetadata, for url: URL) {
        lock.lock()
        defer { lock.unlock() }
        metadataCache[url] = meta
    }

    func insert(url: URL, metadata: RAWMetadata, texture: MTLTexture) {
        lock.lock()
        defer { lock.unlock() }
        metadataCache[url] = metadata
        entries[url] = Entry(metadata: metadata, texture: texture)
        lruOrder.removeAll { $0 == url }
        lruOrder.append(url)
        while lruOrder.count > maxProxyCount {
            let evicted = lruOrder.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }

    func remove(urls: [URL]) {
        lock.lock()
        defer { lock.unlock() }
        let set = Set(urls)
        for u in set {
            entries.removeValue(forKey: u)
            metadataCache.removeValue(forKey: u)
        }
        lruOrder.removeAll { set.contains($0) }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
        lruOrder.removeAll()
        metadataCache.removeAll()
    }
}

@MainActor
final class EditorViewModel: ObservableObject {
    @Published var workspaceMode: WorkspaceMode = .contactSheet {
        didSet {
            if workspaceMode != oldValue {
                resetLightTableZoom()
                if workspaceMode != .darkroom {
                    peekShadowClipping = false
                    peekHighlightClipping = false
                }
            }
            if workspaceMode == .contactSheet && isLoupeMode, let url = selectedItemURL {
                loadLoupePreview(for: url)
            }
        }
    }

    // Active Darkroom photo parameters
    @Published var params = EditParameters() {
        didSet {
            if params != oldValue && !isSuppressingPersist {
                hasDirtyEdits = true
                reprocess()
                persistCurrentEdits()
            }
        }
    }

    @Published var metadata: RAWMetadata?
    @Published var isLoading = false
    @Published var isExporting = false
    @Published var exportProgress: Double = 0
    @Published var errorMessage: String?
    @Published var showBefore = false {
        didSet {
            if showBefore != oldValue && !isSuppressingPersist {
                reprocess()
            }
        }
    }
    private var preCropGeometry: GeometrySettings?
    private var isCancelingCrop = false

    @Published var isCropping = false {
        didSet {
            guard isCropping != oldValue else { return }
            if isCropping {
                preCropGeometry = params.geometry
                isOpticalLoupeActive = false
                resetDarkroomZoom()
                draftCrop = CGRect(
                    x: CGFloat(params.geometry.cropX),
                    y: CGFloat(params.geometry.cropY),
                    width: CGFloat(params.geometry.cropWidth),
                    height: CGFloat(params.geometry.cropHeight)
                )
                reprocess()
            } else {
                preCropGeometry = nil
                guard !isCancelingCrop else { return }
                var next = params
                next.geometry.cropX = Float(draftCrop.origin.x)
                next.geometry.cropY = Float(draftCrop.origin.y)
                next.geometry.cropWidth = Float(draftCrop.width)
                next.geometry.cropHeight = Float(draftCrop.height)
                if next != params {
                    params = next
                } else {
                    reprocess()
                }
            }
        }
    }
    @Published var isStraightening = false
    @Published var draftCrop: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    @Published var zoomScale: CGFloat = 1.0 {
        didSet {
            if zoomScale > 1.01 && isOpticalLoupeActive {
                isOpticalLoupeActive = false
            }
        }
    }
    @Published var panOffset: CGSize = .zero
    @Published var isOpticalLoupeActive: Bool = false {
        didSet {
            if isOpticalLoupeActive {
                if zoomScale > 1.01 {
                    resetDarkroomZoom()
                }
                if lightTableZoomScale > 1.01 {
                    resetLightTableZoom()
                }
            }
        }
    }
    @Published var loupeMagnification: LoupeMagnification = .x4
    @Published var isLightTableLit: Bool = true {
        didSet {
            if isLightTableLit {
                resetLightTableZoom()
            }
        }
    }
    @Published var lightTableZoomScale: CGFloat = 1.0 {
        didSet {
            if lightTableZoomScale > 1.01 && (isLightTableLit || isOpticalLoupeActive) {
                lightTableZoomScale = 1.0
                lightTableZoomCommandToken &+= 1
            }
        }
    }
    @Published private(set) var lightTableZoomCommandToken: Int = 0
    @Published var captureDates: [URL: String] = [:]
    @Published var captureISOs: [URL: Int] = [:]
    @Published var navigationDirection: Int = 1
    @Published var frameTransitionToken: Int = 0
    @Published var showExportSheet = false
    @Published var showSettingsSheet = false
    @Published var histogram: HistogramData?
    @Published var showShadowClipping = false
    @Published var showHighlightClipping = false
    @Published var peekShadowClipping = false
    @Published var peekHighlightClipping = false
    @Published var isUpgradingFullRes = false
    @Published var isFullResReady = false
    @Published private(set) var renderVersion: Int = 0
    @Published var filmShelfFilter: FilmShelfFilter = .all

    // Library / Contact Sheet state
    @Published var libraryItems: [FilmFrame] = []
    @Published var selectedItemURL: URL? {
        didSet {
            if selectedItemURL != oldValue {
                resetLightTableZoom()
            }
        }
    }
    @Published var thumbnails: [URL: NSImage] = [:]
    @Published var developedThumbnails: [URL: NSImage] = [:]
    @Published var loupeImage: NSImage?
    @Published var loupeImageURL: URL?
    @Published var fullResLoupeImage: NSImage?
    @Published var fullResLoupeImageURL: URL?
    @Published var developedLoupeImage: NSImage?
    @Published var developedLoupeImageURL: URL?
    @Published var developedFullResLoupeImage: NSImage?
    @Published var developedFullResLoupeURL: URL?
    @Published var isRenderingLoupeDeveloped: Bool = false
    @Published var isUpgradingLightTableHQ: Bool = false
    @Published var isLightTableShowDeveloped: Bool = true {
        didSet {
            if isLoupeMode, let url = selectedItemURL {
                loadDevelopedLoupeIfNeeded(for: url)
                scheduleLightTableFullResUpgrade(for: url, immediate: isOpticalLoupeActive)
            }
        }
    }
    @Published var filter = LibraryFilter() {
        didSet {
            let items = filteredItems
            let needsReselect = selectedItemURL == nil
                || !items.contains(where: { $0.url == selectedItemURL })
            if needsReselect {
                let firstURL = items.first?.url
                selectedItemURL = firstURL
                if isLoupeMode {
                    if let firstURL {
                        loadLoupePreview(for: firstURL)
                    } else {
                        loupeImage = nil
                        loupeImageURL = nil
                        clearLightTableFullRes()
                        developedLoupeImage = nil
                        developedLoupeImageURL = nil
                    }
                }
            }
        }
    }
    @Published var gridColumnSize: CGFloat = 210
    @Published var isLoupeMode = true {
        didSet {
            if !isLoupeMode {
                resetLightTableZoom()
            }
        }
    }

    // Focus Culling & Light Table Compare state
    @Published var isFocusCullingMode: Bool = false
    @Published var autoAdvanceOnFlag: Bool = true
    @Published var isCullingSummaryVisible: Bool = false {
        didSet {
            if isCullingSummaryVisible {
                resetLightTableZoom()
            }
        }
    }
    @Published var focusCullingFeedbackFlag: PickFlag?
    @Published var compareURLs: [URL] = [] {
        didSet {
            if !compareURLs.isEmpty {
                resetLightTableZoom()
            }
        }
    }
    @Published var compareFocusIndex: Int = 0
    @Published var compareImages: [URL: NSImage] = [:]

    var isCompareMode: Bool { !compareURLs.isEmpty }
    var canUndoCull: Bool { !cullingUndoStack.isEmpty }

    // Active Rolls Workbench & Safe Reject Trash
    @Published var rolls: [FilmRoll] = []
    @Published var activeRollID: UUID?
    @Published var rollStats: [UUID: (total: Int, picked: Int, rejected: Int)] = [:]
    @Published var showRollsSidebar: Bool = true
    @Published var showRejectReviewSheet: Bool = false

    let settings: AppSettings
    let renderEngine: RenderEngine?
    private let rawLoader = RAWLoader()
    private let exporter = JPEGExporter()
    private let catalogStore = CatalogStore()
    private let rollStore = RollStore()
    private let filmCatalog = CuratedFilmCatalog()

    private(set) var proxyTexture: MTLTexture?
    private(set) var outputTexture: MTLTexture?
    private(set) var fullResTexture: MTLTexture?
    private(set) var fullResOutputTexture: MTLTexture?
    private var currentActiveURL: URL?
    private let proxyCache = ProxyTextureCache(maxProxyCount: 10)
    private var thumbnailTask: Task<Void, Never>?
    private var developedThumbnailTask: Task<Void, Never>?
    private var rollDevelopedThumbnailsTask: Task<Void, Never>?
    private var loupePreviewTask: Task<Void, Never>?
    private var loupeFullResTask: Task<Void, Never>?
    private var loupePrefetchTask: Task<Void, Never>?
    private var compareLoadTask: Task<Void, Never>?
    private var compareFullResTask: Task<Void, Never>?
    private var autoAdvanceTask: Task<Void, Never>?
    private var loupeImageCache: [URL: NSImage] = [:]
    private var loupeImageLRU: [URL] = []
    private var developedFullResLoupeEdits: EditParameters?
    private var captureTimestamps: [URL: Date] = [:]
    private var loadedLightTableEXIFURLs: Set<URL> = []
    private var cullingUndoStack: [(url: URL, previousFlag: PickFlag)] = []
    private var savedSidebarBeforeFocus: Bool = true
    private var developedLoupeTask: Task<Void, Never>?
    private var developedLoupeCache: [URL: (edits: EditParameters, image: NSImage)] = [:]
    private var proxyDecodeTask: Task<Void, Never>?
    private var loadingIndicatorTask: Task<Void, Never>?
    private var prefetchProxyTask: Task<Void, Never>?
    private var fullResDecodeTask: Task<Void, Never>?
    private var fullResRenderDebounceTask: Task<Void, Never>?
    private var saveDebounceTask: Task<Void, Never>?
    private var activeLoadToken: UInt64 = 0
    private var isDecodingProxy = false
    private var hasDirtyEdits = false
    private var isSuppressingPersist = false
    private var previewRetryTask: Task<Void, Never>?
    private var previewRetryCount: Int = 0
    private var isPreviewRendering = false
    private var hasPendingPreviewRender = false
    private var previewGeneration: Int = 0
    private var editRevision: UInt64 = 0
    private var previewOutputRevision: UInt64 = 0
    private var fullResOutputRevision: UInt64 = 0
    private var fullResDecodeToken: UInt64 = 0
    private var isFullResDecodingActive = false
    private var isFullResGPUWorkInFlight = false
    private var fullResRenderPhotoGeneration: Int = -1
    private var hasPendingFullResRender = false
    private var fullResRenderImmediatePending = false

    var filteredItems: [FilmFrame] {
        libraryItems.filter { filter.matches($0) }
    }

    /// Frames visible in the Darkroom workspace: always excludes rejected photos.
    /// If the Light Table filter happens to be `.rejected`, falls back to all non-rejected frames in the roll.
    var darkroomItems: [FilmFrame] {
        if filter.flagFilter == .rejected {
            var base = filter
            base.flagFilter = .all
            return libraryItems.filter { base.matches($0) && $0.flag != .rejected }
        }
        return filteredItems.filter { $0.flag != .rejected }
    }

    func isRejected(_ url: URL) -> Bool {
        libraryItems.first(where: { $0.url == url })?.flag == .rejected
    }

    var rejectedItems: [FilmFrame] {
        libraryItems.filter { $0.flag == .rejected }
    }

    func displayThumbnail(for url: URL) -> NSImage? {
        developedThumbnails[url] ?? thumbnails[url]
    }

    var activeRoll: FilmRoll? {
        guard let id = activeRollID else { return nil }
        return rolls.first { $0.id == id }
    }

    var flagCounts: (all: Int, picked: Int, unflagged: Int, rejected: Int) {
        var p = 0, u = 0, r = 0
        for item in libraryItems {
            switch item.flag {
            case .picked: p += 1
            case .unflagged: u += 1
            case .rejected: r += 1
            }
        }
        return (libraryItems.count, p, u, r)
    }

    var selectedLibraryItem: FilmFrame? {
        guard let url = selectedItemURL else { return nil }
        return libraryItems.first { $0.url == url }
    }

    var activeLUT: LUT3D? {
        resolveLUT(for: params.filmLUT)
    }

    func resolveLUT(for filmSettings: FilmLUTSettings) -> LUT3D? {
        filmCatalog.loadLUT(for: filmSettings.selectedPresetID)
    }

    var displayTexture: MTLTexture? {
        fullResOutputTexture ?? outputTexture ?? proxyTexture
    }

    var isDisplayingLinearFallback: Bool {
        fullResOutputTexture == nil && outputTexture == nil
    }

    var effectiveShowShadowClipping: Bool {
        !isCropping && (showShadowClipping || peekShadowClipping)
    }

    var effectiveShowHighlightClipping: Bool {
        !isCropping && (showHighlightClipping || peekHighlightClipping)
    }

    var activeClippingThresholds: ClippingThresholds {
        if showBefore || isDisplayingLinearFallback {
            return .standard
        }
        let useP3 = settings.darkroomCanvasGamut == .displayP3
        if let hist = histogram, hist.isWideGamutP3 == useP3 {
            return hist.thresholds
        }
        guard let engine = renderEngine else { return .standard }
        return engine.computeEffectiveClippingThresholds(
            params: params,
            lut: activeLUT,
            useWideGamutP3: useP3
        )
    }

    func toggleClippingWarnings() {
        guard workspaceMode == .darkroom, metadata != nil, !isCropping else { return }
        if NSApp.keyWindow?.firstResponder is NSTextView { return }
        if showShadowClipping || showHighlightClipping {
            showShadowClipping = false
            showHighlightClipping = false
            peekShadowClipping = false
            peekHighlightClipping = false
        } else {
            showShadowClipping = true
            showHighlightClipping = true
        }
        BlixFeedback.shared.play(.loupeClick)
    }

    func toggleShadowClipping() {
        showShadowClipping.toggle()
        if !showShadowClipping {
            peekShadowClipping = false
        }
        BlixFeedback.shared.play(.loupeClick)
    }

    func toggleHighlightClipping() {
        showHighlightClipping.toggle()
        if !showHighlightClipping {
            peekHighlightClipping = false
        }
        BlixFeedback.shared.play(.loupeClick)
    }

    init(settings: AppSettings) {
        self.settings = settings
        do {
            self.renderEngine = try RenderEngine()
        } catch {
            self.renderEngine = nil
            self.errorMessage = error.localizedDescription
        }
    }

    // MARK: - Import & Scanning

    func openFolderDialog() {
        let panel = NSOpenPanel()
        panel.title = settings.t(.openFolder)
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let folderURL = panel.url {
            importURLs([folderURL], openFirstInDarkroom: false)
        }
    }

    func openRAWFilesDialog() {
        let panel = NSOpenPanel()
        panel.title = settings.t(.openRAW)
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [
            UTType(filenameExtension: "nef") ?? .rawImage,
            UTType(filenameExtension: "dng") ?? .rawImage,
            UTType(filenameExtension: "arw") ?? .rawImage,
            UTType(filenameExtension: "cr2") ?? .rawImage,
            UTType(filenameExtension: "cr3") ?? .rawImage,
            UTType(filenameExtension: "raf") ?? .rawImage,
            .rawImage
        ]
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let singleFile = panel.urls.count == 1 ? panel.urls.first : nil
            importURLs(panel.urls, openFirstInDarkroom: singleFile != nil, preferredURL: singleFile)
        }
    }

    func handleDroppedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count == 1 {
            var isDir: ObjCBool = false
            let url = urls[0]
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
                if isDir.boolValue {
                    importURLs([url], openFirstInDarkroom: false)
                } else if RAWLoader.isSupportedRAW(url: url) {
                    // Single RAW dropped: also scan sibling RAWs in its folder for the filmstrip
                    let parent = url.deletingLastPathComponent()
                    importURLs([parent], openFirstInDarkroom: true, preferredURL: url.standardizedFileURL)
                } else {
                    errorMessage = RAWLoaderError.unsupportedFormat(url.pathExtension).localizedDescription
                }
                return
            }
        }
        importURLs(urls, openFirstInDarkroom: false)
    }

    func handleCLIArgument(path: String) {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            errorMessage = RAWLoaderError.fileNotFound(url).localizedDescription
            return
        }
        if isDir.boolValue {
            importURLs([url], openFirstInDarkroom: false)
        } else if RAWLoader.isSupportedRAW(url: url) {
            let parent = url.deletingLastPathComponent()
            importURLs([parent], openFirstInDarkroom: true, preferredURL: url)
        } else {
            errorMessage = RAWLoaderError.unsupportedFormat(url.pathExtension).localizedDescription
        }
    }

    func importURLs(_ urls: [URL], openFirstInDarkroom: Bool, preferredURL: URL? = nil) {
        let scanned = LibraryScanner.scan(urls: urls, recursive: false)
        guard !scanned.isEmpty else {
            errorMessage = settings.t(.noRAWsFoundInDrop)
            return
        }

        let newItems: [FilmFrame] = scanned.enumerated().map { idx, url in
            let rec = catalogStore.record(for: url)
            return FilmFrame(
                url: url,
                frameNumber: idx + 1,
                flag: rec.flag,
                rating: rec.rating,
                hasEdits: rec.hasEdits,
                isPrinted: rec.isPrinted,
                metadata: nil
            )
        }

        // Persist as an active roll when importing a directory or sibling folder
        let rollFolderURL: URL? = {
            if let first = urls.first {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir), isDir.boolValue {
                    return first.standardizedFileURL
                }
            }
            return scanned.first?.deletingLastPathComponent().standardizedFileURL
        }()

        if let folderURL = rollFolderURL {
            let roll = rollStore.upsertRoll(folderURL: folderURL)
            self.rolls = rollStore.rolls
            self.activeRollID = roll.id
            updateStats(for: roll.id, items: newItems)
        }

        proxyDecodeTask?.cancel()
        prefetchProxyTask?.cancel()
        cancelPendingFullResWork(clearTextures: false)
        proxyCache.clear()

        self.libraryItems = newItems
        let targetURL = preferredURL ?? newItems.first?.url
        self.selectedItemURL = targetURL
        loadThumbnails(for: newItems)

        if openFirstInDarkroom,
           let target = (targetURL.flatMap { !isRejected($0) ? $0 : nil }) ?? darkroomItems.first?.url {
            openInDarkroom(target)
        } else {
            workspaceMode = .contactSheet
            if let target = targetURL {
                loadLoupePreview(for: target)
            }
        }
    }

    // MARK: - Active Rolls Session Persistence

    func restoreLastSessionIfNeeded() {
        rolls = rollStore.rolls
        activeRollID = rollStore.activeRollID
        guard libraryItems.isEmpty, !rolls.isEmpty else { return }
        if let targetID = activeRollID, rolls.contains(where: { $0.id == targetID }) {
            selectRoll(targetID)
        } else if let first = rolls.first {
            selectRoll(first.id)
        }
    }

    func selectRoll(_ id: UUID) {
        guard let roll = rolls.first(where: { $0.id == id }) else { return }
        flushPendingSaveIfNeeded()
        proxyDecodeTask?.cancel()
        prefetchProxyTask?.cancel()
        cancelPendingFullResWork(clearTextures: false)
        proxyCache.clear()
        activeRollID = id
        rollStore.setActiveRoll(id)
        workspaceMode = .contactSheet
        loupeImage = nil
        loupeImageURL = nil
        clearLightTableFullRes()

        guard roll.isAvailable else {
            libraryItems = []
            selectedItemURL = nil
            return
        }

        let scanned = LibraryScanner.scan(urls: [roll.folderURL], recursive: false)
        let items: [FilmFrame] = scanned.enumerated().map { idx, url in
            let rec = catalogStore.record(for: url)
            return FilmFrame(
                url: url,
                frameNumber: idx + 1,
                flag: rec.flag,
                rating: rec.rating,
                hasEdits: rec.hasEdits,
                isPrinted: rec.isPrinted,
                metadata: nil
            )
        }
        libraryItems = items
        selectedItemURL = items.first?.url
        updateStats(for: id, items: items)
        loadThumbnails(for: items)
        if isLoupeMode, let firstURL = selectedItemURL {
            loadLoupePreview(for: firstURL)
        }
    }

    func rescanRoll(_ id: UUID) {
        selectRoll(id)
    }

    func renameRoll(_ id: UUID, to newTitle: String) {
        rollStore.renameRoll(id: id, title: newTitle)
        rolls = rollStore.rolls
    }

    func closeRoll(_ id: UUID) {
        if activeRollID == id {
            let urls = libraryItems.map(\.url)
            catalogStore.removeRecords(for: urls)
            proxyCache.remove(urls: urls)
            for u in urls {
                thumbnails.removeValue(forKey: u)
                developedThumbnails.removeValue(forKey: u)
                captureDates.removeValue(forKey: u)
                captureISOs.removeValue(forKey: u)
                captureTimestamps.removeValue(forKey: u)
                loadedLightTableEXIFURLs.remove(u)
            }
        } else if let roll = rolls.first(where: { $0.id == id }), roll.isAvailable {
            let urls = LibraryScanner.scan(urls: [roll.folderURL], recursive: false)
            catalogStore.removeRecords(for: urls)
            proxyCache.remove(urls: urls)
        }
        rollStats.removeValue(forKey: id)
        rollStore.removeRoll(id: id)
        rolls = rollStore.rolls
        activeRollID = rollStore.activeRollID

        if let nextID = activeRollID {
            selectRoll(nextID)
        } else {
            libraryItems = []
            selectedItemURL = nil
            loupeImage = nil
            loupeImageURL = nil
            clearLightTableFullRes()
            currentActiveURL = nil
            metadata = nil
            previewGeneration &+= 1
            editRevision &+= 1
            previewOutputRevision = 0
            hasPendingPreviewRender = false
            resetPreviewRetryState()
            proxyTexture = nil
            outputTexture = nil
            cancelPendingFullResWork(clearTextures: true)
            workspaceMode = .contactSheet
        }
    }

    private func updateStats(for rollID: UUID?, items: [FilmFrame]) {
        guard let id = rollID else { return }
        var p = 0, r = 0
        for item in items {
            if item.flag == .picked { p += 1 }
            else if item.flag == .rejected { r += 1 }
        }
        rollStats[id] = (items.count, p, r)
    }

    // MARK: - Safe Reject Trash

    func rejectedTotalBytes() -> Int64 {
        var total: Int64 = 0
        for item in rejectedItems {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: item.url.path),
               let size = attrs[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }

    func rescueFromRejected(_ url: URL) {
        setFlag(.unflagged, for: url)
    }

    /// Picks the nearest surviving photo BEFORE `oldIndex` (`oldIndex - 1` down to `0`);
    /// falls forward only when index `0` or all preceding photos were removed, or returns `nil` if empty.
    private static func nearestPreviousSurvivingURL(
        previousURLs: [URL],
        oldIndex: Int,
        survivingURLs: [URL]
    ) -> URL? {
        guard !survivingURLs.isEmpty else { return nil }
        let survivingSet = Set(survivingURLs)
        if oldIndex > 0 {
            for i in stride(from: min(oldIndex - 1, previousURLs.count - 1), through: 0, by: -1) {
                if survivingSet.contains(previousURLs[i]) {
                    return previousURLs[i]
                }
            }
        }
        if oldIndex + 1 < previousURLs.count {
            for i in (oldIndex + 1)..<previousURLs.count {
                if survivingSet.contains(previousURLs[i]) {
                    return previousURLs[i]
                }
            }
        }
        return survivingURLs.first
    }

    @discardableResult
    func trashRejectedOriginals() -> (trashedCount: Int, freedBytes: Int64, failedCount: Int) {
        let targets = rejectedItems
        var trashedURLs: [URL] = []
        var freedBytes: Int64 = 0
        var failedCount = 0

        for item in targets {
            let fileSize = ((try? FileManager.default.attributesOfItem(atPath: item.url.path))?[.size] as? NSNumber)?.int64Value ?? 0
            do {
                try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                trashedURLs.append(item.url)
                freedBytes += fileSize
            } catch {
                failedCount += 1
            }
        }

        if !trashedURLs.isEmpty {
            let trashedSet = Set(trashedURLs)
            let prevFilteredURLs = filteredItems.map(\.url)
            let prevLibraryURLs = libraryItems.map(\.url)
            let prevSelectedURL = selectedItemURL
            let prevSelectedFilteredIdx = prevSelectedURL.flatMap { prevFilteredURLs.firstIndex(of: $0) }
            let prevSelectedLibraryIdx = prevSelectedURL.flatMap { prevLibraryURLs.firstIndex(of: $0) }

            catalogStore.removeRecords(for: trashedURLs)
            proxyCache.remove(urls: trashedURLs)
            libraryItems.removeAll { trashedSet.contains($0.url) }
            for u in trashedURLs {
                thumbnails.removeValue(forKey: u)
                developedThumbnails.removeValue(forKey: u)
                captureDates.removeValue(forKey: u)
                captureISOs.removeValue(forKey: u)
                captureTimestamps.removeValue(forKey: u)
                loadedLightTableEXIFURLs.remove(u)
            }
            // Re-number remaining frames sequentially before updating selection / previews
            for i in libraryItems.indices {
                let old = libraryItems[i]
                libraryItems[i] = FilmFrame(
                    url: old.url,
                    frameNumber: i + 1,
                    flag: old.flag,
                    rating: old.rating,
                    hasEdits: old.hasEdits,
                    isPrinted: old.isPrinted,
                    metadata: old.metadata
                )
            }

            if let sel = prevSelectedURL, trashedSet.contains(sel) {
                let survivingFilteredURLs = filteredItems.map(\.url)
                let survivingLibraryURLs = libraryItems.map(\.url)
                let nextURL: URL?
                if !survivingFilteredURLs.isEmpty {
                    if let oldIdx = prevSelectedFilteredIdx {
                        nextURL = Self.nearestPreviousSurvivingURL(
                            previousURLs: prevFilteredURLs,
                            oldIndex: oldIdx,
                            survivingURLs: survivingFilteredURLs
                        )
                    } else if let oldIdx = prevSelectedLibraryIdx {
                        nextURL = Self.nearestPreviousSurvivingURL(
                            previousURLs: prevLibraryURLs,
                            oldIndex: oldIdx,
                            survivingURLs: survivingFilteredURLs
                        )
                    } else {
                        nextURL = survivingFilteredURLs.first
                    }
                } else if let oldIdx = prevSelectedLibraryIdx {
                    nextURL = Self.nearestPreviousSurvivingURL(
                        previousURLs: prevLibraryURLs,
                        oldIndex: oldIdx,
                        survivingURLs: survivingLibraryURLs
                    )
                } else {
                    nextURL = survivingLibraryURLs.first
                }

                selectedItemURL = nextURL
                loupeImage = nil
                loupeImageURL = nil
                developedLoupeImage = nil
                developedLoupeImageURL = nil
                clearLightTableFullRes()
                if isLoupeMode, let nextURL {
                    loadLoupePreview(for: nextURL)
                }
            }
            if let active = currentActiveURL, trashedSet.contains(active) {
                currentActiveURL = nil
                metadata = nil
                previewGeneration &+= 1
                editRevision &+= 1
                previewOutputRevision = 0
                hasPendingPreviewRender = false
                resetPreviewRetryState()
                proxyTexture = nil
                outputTexture = nil
                cancelPendingFullResWork(clearTextures: true)
                workspaceMode = .contactSheet
            }
            updateStats(for: activeRollID, items: libraryItems)
        }

        return (trashedURLs.count, freedBytes, failedCount)
    }

    // MARK: - Thumbnails & Loupe

    private func loadThumbnails(for items: [FilmFrame]) {
        thumbnailTask?.cancel()
        rollDevelopedThumbnailsTask?.cancel()
        let loader = rawLoader
        thumbnailTask = Task.detached(priority: .utility) {
            for item in items {
                if Task.isCancelled { return }
                let url = item.url
                let alreadyCached = await MainActor.run { self.thumbnails[url] != nil }
                if alreadyCached { continue }

                if let cgImg = loader.loadThumbnail(from: url, maxPixelSize: 480) {
                    await MainActor.run {
                        let nsImg = NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
                        self.thumbnails[url] = nsImg
                    }
                }
            }
            await MainActor.run {
                self.loadPersistedDevelopedThumbnails(for: items)
            }
        }
    }

    /// Renders lightweight 360px developed thumbnails in the background for frames with saved edits
    /// so Filmstrip & Contact Sheet match Darkroom edits immediately after switching rolls or relaunching.
    private func loadPersistedDevelopedThumbnails(for items: [FilmFrame]) {
        rollDevelopedThumbnailsTask?.cancel()
        guard let engine = renderEngine else { return }
        let editedURLs = items.filter { $0.hasEdits && developedThumbnails[$0.url] == nil }.map(\.url)
        guard !editedURLs.isEmpty else { return }

        var jobs: [(url: URL, edits: EditParameters, lut: LUT3D?)] = []
        for url in editedURLs {
            let edits = catalogStore.record(for: url).edits
            if edits != EditParameters() {
                jobs.append((url, edits, resolveLUT(for: edits.filmLUT)))
            }
        }
        guard !jobs.isEmpty else { return }

        let loader = rawLoader
        let cache = proxyCache
        let physics = settings.grainPhysics
        rollDevelopedThumbnailsTask = Task.detached(priority: .utility) {
            for job in jobs {
                if Task.isCancelled { return }
                do {
                    let sourceTex: MTLTexture
                    if let cached = cache.getProxy(for: job.url) {
                        sourceTex = cached.texture
                    } else {
                        sourceTex = try loader.decodeToLinearTexture(
                            url: job.url,
                            maxLongEdge: 512,
                            device: engine.device,
                            ciContext: engine.backgroundCIContext,
                            commandQueue: engine.ciBackgroundCommandQueue
                        )
                    }
                    if Task.isCancelled { return }
                    guard let cgImage = Self.renderThumbnailCGImage(
                        engine: engine,
                        source: sourceTex,
                        params: job.edits,
                        lut: job.lut,
                        grainPhysics: physics,
                        grainSeed: RenderEngine.grainSeed(for: job.url)
                    ) else { continue }
                    if Task.isCancelled { return }
                    let imgSize = NSSize(width: cgImage.width, height: cgImage.height)
                    await MainActor.run {
                        guard self.catalogStore.record(for: job.url).edits == job.edits else { return }
                        self.developedThumbnails[job.url] = NSImage(cgImage: cgImage, size: imgSize)
                    }
                } catch {
                    continue
                }
            }
        }
    }

    nonisolated private static func renderThumbnailCGImage(
        engine: RenderEngine,
        source: MTLTexture,
        params: EditParameters,
        lut: LUT3D?,
        grainPhysics: GrainPhysicsOptions,
        grainSeed: UInt32
    ) -> CGImage? {
        guard let renderedTex = try? engine.render(
            source: source,
            params: params,
            lut: lut,
            targetMaxLongEdge: 360,
            storageMode: .private,
            grainPhysics: grainPhysics,
            grainSeed: grainSeed,
            useBackgroundQueue: true
        ),
        let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
        let extSRGB = CGColorSpace(name: CGColorSpace.extendedSRGB),
        var ciImage = CIImage(mtlTexture: renderedTex, options: [.colorSpace: extSRGB]) else {
            return nil
        }
        let w = CGFloat(renderedTex.width)
        let h = CGFloat(renderedTex.height)
        ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -h))
        return engine.backgroundCIContext.createCGImage(
            ciImage,
            from: CGRect(x: 0, y: 0, width: w, height: h),
            format: .RGBA8,
            colorSpace: srgbSpace
        )
    }

    private func scheduleDevelopedThumbnailUpdate(immediate: Bool = false) {
        developedThumbnailTask?.cancel()
        developedThumbnailTask = nil
        guard let url = currentActiveURL else { return }

        if params == EditParameters() {
            developedThumbnails.removeValue(forKey: url)
            return
        }
        guard let engine = renderEngine, let source = proxyTexture else { return }

        let snapshotParams = params
        let snapshotLUT = activeLUT
        let snapshotPhysics = settings.grainPhysics
        let grainSeed = RenderEngine.grainSeed(for: url)

        let task = Task.detached(priority: .utility) {
            if !immediate {
                try? await Task.sleep(nanoseconds: 380_000_000)
                if Task.isCancelled { return }
            }
            guard let cgImage = Self.renderThumbnailCGImage(
                engine: engine,
                source: source,
                params: snapshotParams,
                lut: snapshotLUT,
                grainPhysics: snapshotPhysics,
                grainSeed: grainSeed
            ) else { return }
            if !immediate && Task.isCancelled { return }
            let imgSize = NSSize(width: cgImage.width, height: cgImage.height)
            await MainActor.run {
                guard self.catalogStore.record(for: url).edits == snapshotParams else { return }
                self.developedThumbnails[url] = NSImage(cgImage: cgImage, size: imgSize)
            }
        }
        if !immediate {
            developedThumbnailTask = task
        }
    }

    func appliedFilmStock(for url: URL) -> CuratedFilmStock? {
        let presetID = catalogStore.record(for: url).edits.filmLUT.selectedPresetID
        return CuratedFilmCatalog.stock(for: presetID)
    }

    private func cacheLoupeImage(_ image: NSImage, for url: URL) {
        loupeImageCache[url] = image
        loupeImageLRU.removeAll { $0 == url }
        loupeImageLRU.append(url)
        while loupeImageLRU.count > 14 {
            let evicted = loupeImageLRU.removeFirst()
            loupeImageCache.removeValue(forKey: evicted)
        }
    }

    private func applyLightTableEXIF(_ info: RAWLightTableEXIF, for url: URL) {
        loadedLightTableEXIFURLs.insert(url)
        if let date = info.captureDate {
            captureDates[url] = date
        }
        if let ts = info.captureTimestamp {
            captureTimestamps[url] = ts
        }
        if let iso = info.iso, iso > 0 {
            captureISOs[url] = iso
        }
    }

    func isLightTableHQReady(for item: FilmFrame) -> Bool {
        if isLightTableShowDeveloped && item.hasEdits {
            return developedFullResLoupeURL == item.url && developedFullResLoupeImage != nil
        }
        return fullResLoupeImageURL == item.url && fullResLoupeImage != nil
    }

    private func clearLightTableFullRes() {
        loupeFullResTask?.cancel()
        loupeFullResTask = nil
        fullResLoupeImage = nil
        fullResLoupeImageURL = nil
        developedFullResLoupeImage = nil
        developedFullResLoupeURL = nil
        developedFullResLoupeEdits = nil
        isUpgradingLightTableHQ = false
    }

    func loadLoupePreview(for url: URL) {
        loupePreviewTask?.cancel()
        if fullResLoupeImageURL != url {
            fullResLoupeImage = nil
            fullResLoupeImageURL = nil
        }
        if developedFullResLoupeURL != url {
            developedFullResLoupeImage = nil
            developedFullResLoupeURL = nil
            developedFullResLoupeEdits = nil
        }

        // Instant hit from 3200px LRU prefetch cache (zero spinner, zero flash during rapid culling)
        if let cached = loupeImageCache[url] {
            loupeImage = cached
            loupeImageURL = url
            if !loadedLightTableEXIFURLs.contains(url) {
                let loader = rawLoader
                loupePreviewTask = Task.detached(priority: .userInitiated) {
                    let info = loader.loadLightTableEXIF(from: url)
                    if Task.isCancelled { return }
                    await MainActor.run {
                        self.applyLightTableEXIF(info, for: url)
                    }
                }
            }
            prefetchLoupePreviews(around: url)
            loadDevelopedLoupeIfNeeded(for: url)
            scheduleLightTableFullResUpgrade(for: url, immediate: isOpticalLoupeActive)
            return
        }

        if loupeImageURL != url {
            loupeImage = nil
            loupeImageURL = nil
        }

        let loader = rawLoader
        let needsEXIF = !loadedLightTableEXIFURLs.contains(url)
        loupePreviewTask = Task.detached(priority: .userInitiated) {
            // Brief debounce so holding arrow keys skips intermediate 3200px decodes
            try? await Task.sleep(nanoseconds: 20_000_000)
            if Task.isCancelled { return }

            let cgImg = loader.loadThumbnail(from: url, maxPixelSize: 3200)
            if Task.isCancelled { return }
            let exifInfo = needsEXIF ? loader.loadLightTableEXIF(from: url) : nil
            if Task.isCancelled { return }

            await MainActor.run {
                if let exifInfo {
                    self.applyLightTableEXIF(exifInfo, for: url)
                }
                if let cgImg {
                    let nsImg = NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
                    self.cacheLoupeImage(nsImg, for: url)
                    if self.selectedItemURL == url {
                        self.loupeImage = nsImg
                        self.loupeImageURL = url
                    }
                }
                if self.selectedItemURL == url {
                    self.prefetchLoupePreviews(around: url)
                }
            }
        }
        loadDevelopedLoupeIfNeeded(for: url)
        scheduleLightTableFullResUpgrade(for: url, immediate: isOpticalLoupeActive)
    }

    /// Background full-resolution HQ upgrade for the active Light Table frame (both Original RAW
    /// and Developed edits). Keeps rapid arrow-key culling instant via a brief settle debounce,
    /// then upgrades the single active frame to full native sensor resolution (capped at GPU limit).
    func scheduleLightTableFullResUpgrade(for url: URL, immediate: Bool = false) {
        loupeFullResTask?.cancel()
        loupeFullResTask = nil

        guard workspaceMode == .contactSheet,
              (isLoupeMode || isFocusCullingMode),
              !isCompareMode else {
            isUpgradingLightTableHQ = false
            return
        }

        let edits = catalogStore.record(for: url).edits
        let wantDeveloped = isLightTableShowDeveloped && edits != EditParameters()

        if wantDeveloped {
            if developedFullResLoupeURL == url,
               developedFullResLoupeEdits == edits,
               developedFullResLoupeImage != nil {
                isUpgradingLightTableHQ = false
                return
            }
            guard let engine = renderEngine else {
                isUpgradingLightTableHQ = false
                return
            }
            let lut = resolveLUT(for: edits.filmLUT)
            let grainPhysics = settings.grainPhysics
            let loader = rawLoader
            let reusableFullTex: MTLTexture? = (currentActiveURL == url) ? fullResTexture : nil
            let settleNs: UInt64 = immediate ? 30_000_000 : 220_000_000

            loupeFullResTask = Task.detached(priority: .utility) {
                if settleNs > 0 {
                    try? await Task.sleep(nanoseconds: settleNs)
                }
                if Task.isCancelled { return }

                let stillValid = await MainActor.run { () -> Bool in
                    guard self.workspaceMode == .contactSheet,
                          (self.isLoupeMode || self.isFocusCullingMode),
                          !self.isCompareMode,
                          self.selectedItemURL == url,
                          self.isLightTableShowDeveloped else {
                        return false
                    }
                    self.isUpgradingLightTableHQ = true
                    return true
                }
                guard stillValid else { return }

                do {
                    let fullTex: MTLTexture
                    if let reused = reusableFullTex {
                        fullTex = reused
                    } else {
                        fullTex = try loader.decodeToLinearTexture(
                            url: url,
                            maxLongEdge: nil,
                            device: engine.device,
                            ciContext: engine.backgroundCIContext,
                            commandQueue: engine.ciBackgroundCommandQueue
                        )
                    }
                    if Task.isCancelled { return }

                    let renderedTex = try engine.render(
                        source: fullTex,
                        params: edits,
                        lut: lut,
                        targetMaxLongEdge: nil,
                        storageMode: .private,
                        grainPhysics: grainPhysics,
                        grainSeed: RenderEngine.grainSeed(for: url),
                        useBackgroundQueue: true
                    )
                    if Task.isCancelled { return }

                    guard let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
                          let extSRGB = CGColorSpace(name: CGColorSpace.extendedSRGB),
                          var ciImage = CIImage(mtlTexture: renderedTex, options: [.colorSpace: extSRGB]) else {
                        await MainActor.run {
                            if self.selectedItemURL == url { self.isUpgradingLightTableHQ = false }
                        }
                        return
                    }
                    let w = CGFloat(renderedTex.width)
                    let h = CGFloat(renderedTex.height)
                    ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -h))

                    guard let cgImage = engine.backgroundCIContext.createCGImage(
                        ciImage,
                        from: CGRect(x: 0, y: 0, width: w, height: h),
                        format: .RGBA8,
                        colorSpace: srgbSpace
                    ) else {
                        await MainActor.run {
                            if self.selectedItemURL == url { self.isUpgradingLightTableHQ = false }
                        }
                        return
                    }
                    if Task.isCancelled { return }

                    let size = NSSize(width: cgImage.width, height: cgImage.height)
                    await MainActor.run {
                        guard self.selectedItemURL == url else { return }
                        if self.isLightTableShowDeveloped && self.catalogStore.record(for: url).edits == edits {
                            self.developedFullResLoupeImage = NSImage(cgImage: cgImage, size: size)
                            self.developedFullResLoupeURL = url
                            self.developedFullResLoupeEdits = edits
                        }
                        self.isUpgradingLightTableHQ = false
                    }
                } catch {
                    await MainActor.run {
                        if self.selectedItemURL == url {
                            self.isUpgradingLightTableHQ = false
                        }
                    }
                }
            }
        } else {
            if fullResLoupeImageURL == url && fullResLoupeImage != nil {
                isUpgradingLightTableHQ = false
                return
            }
            let loader = rawLoader
            let settleNs: UInt64 = immediate ? 0 : 110_000_000
            loupeFullResTask = Task.detached(priority: .utility) {
                if settleNs > 0 {
                    try? await Task.sleep(nanoseconds: settleNs)
                }
                if Task.isCancelled { return }

                let stillValid = await MainActor.run { () -> Bool in
                    guard self.workspaceMode == .contactSheet,
                          (self.isLoupeMode || self.isFocusCullingMode),
                          !self.isCompareMode,
                          self.selectedItemURL == url else {
                        return false
                    }
                    self.isUpgradingLightTableHQ = true
                    return true
                }
                guard stillValid else { return }

                let cgImg = loader.loadFullResPreview(from: url, maxPixelSize: RenderEngine.maxTextureDimension)
                if Task.isCancelled { return }

                await MainActor.run {
                    guard self.selectedItemURL == url else { return }
                    if let cgImg {
                        self.fullResLoupeImage = NSImage(
                            cgImage: cgImg,
                            size: NSSize(width: cgImg.width, height: cgImg.height)
                        )
                        self.fullResLoupeImageURL = url
                    }
                    self.isUpgradingLightTableHQ = false
                }
            }
        }
    }

    private func prefetchLoupePreviews(around url: URL) {
        loupePrefetchTask?.cancel()
        let list = filteredItems
        guard let idx = list.firstIndex(where: { $0.url == url }) else { return }

        // Prioritize +1, +2, +3 ahead (forward culling flow) and -1 behind (quick undo/step-back)
        let offsets = [1, 2, 3, -1]
        var targets: [URL] = []
        for off in offsets {
            let i = idx + off
            if i >= 0 && i < list.count {
                let candidate = list[i].url
                if loupeImageCache[candidate] == nil || !loadedLightTableEXIFURLs.contains(candidate) {
                    targets.append(candidate)
                }
            }
        }
        guard !targets.isEmpty else { return }

        let loader = rawLoader
        let missingImages = Set(targets.filter { loupeImageCache[$0] == nil })
        let missingEXIF = Set(targets.filter { !loadedLightTableEXIFURLs.contains($0) })

        loupePrefetchTask = Task.detached(priority: .utility) {
            for targetURL in targets {
                if Task.isCancelled { return }
                let cgImg = missingImages.contains(targetURL)
                    ? loader.loadThumbnail(from: targetURL, maxPixelSize: 3200)
                    : nil
                if Task.isCancelled { return }
                let exifInfo = missingEXIF.contains(targetURL)
                    ? loader.loadLightTableEXIF(from: targetURL)
                    : nil
                if Task.isCancelled { return }

                await MainActor.run {
                    if let exifInfo {
                        self.applyLightTableEXIF(exifInfo, for: targetURL)
                    }
                    if let cgImg {
                        let nsImg = NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
                        self.cacheLoupeImage(nsImg, for: targetURL)
                        if self.compareURLs.contains(targetURL) {
                            self.compareImages[targetURL] = nsImg
                        }
                    }
                }
            }
        }
    }

    // MARK: - Focus Culling & Light Table Compare

    func enterFocusCulling() {
        guard !libraryItems.isEmpty else { return }
        savedSidebarBeforeFocus = showRollsSidebar
        showRollsSidebar = false
        isLoupeMode = true
        isCullingSummaryVisible = false
        exitCompareMode()
        if selectedItemURL == nil, let first = filteredItems.first?.url {
            selectedItemURL = first
        }
        if let url = selectedItemURL {
            loadLoupePreview(for: url)
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            isFocusCullingMode = true
        }
        BlixFeedback.shared.play(.lightSwitch)
    }

    func exitFocusCulling() {
        autoAdvanceTask?.cancel()
        autoAdvanceTask = nil
        exitCompareMode()
        resetLightTableZoom()
        isCullingSummaryVisible = false
        focusCullingFeedbackFlag = nil
        withAnimation(.easeInOut(duration: 0.2)) {
            isFocusCullingMode = false
            showRollsSidebar = savedSidebarBeforeFocus
        }
        BlixFeedback.shared.play(.lightSwitch)
    }

    func cullCurrentPhoto(as flag: PickFlag) {
        guard let target = selectedItemURL else { return }
        let listBefore = filteredItems
        let currentIdx = listBefore.firstIndex(where: { $0.url == target })
        let previousFlag = libraryItems.first(where: { $0.url == target })?.flag ?? .unflagged

        cullingUndoStack.append((url: target, previousFlag: previousFlag))
        if cullingUndoStack.count > 40 {
            cullingUndoStack.removeFirst()
        }

        setFlag(flag, for: target)

        guard isFocusCullingMode && autoAdvanceOnFlag else { return }

        autoAdvanceTask?.cancel()
        focusCullingFeedbackFlag = flag

        // Determine next photo cleanly even if current filter hides the newly flagged item
        let nextURL: URL? = {
            let listAfter = filteredItems
            if let idxAfter = listAfter.firstIndex(where: { $0.url == target }) {
                return (idxAfter + 1 < listAfter.count) ? listAfter[idxAfter + 1].url : nil
            } else if let oldIdx = currentIdx, !listAfter.isEmpty {
                return listAfter[min(oldIdx, listAfter.count - 1)].url
            }
            return nil
        }()

        autoAdvanceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 145_000_000)
            guard !Task.isCancelled else { return }
            self.focusCullingFeedbackFlag = nil
            if let next = nextURL {
                BlixFeedback.shared.play(.filmAdvance)
                self.selectItem(next)
            } else {
                withAnimation(.easeInOut(duration: 0.22)) {
                    self.isCullingSummaryVisible = true
                }
                BlixFeedback.shared.play(.editionStamp)
            }
        }
    }

    func undoLastCull() {
        guard let last = cullingUndoStack.popLast() else { return }
        autoAdvanceTask?.cancel()
        focusCullingFeedbackFlag = nil
        isCullingSummaryVisible = false
        setFlag(last.previousFlag, for: last.url)
        if filteredItems.contains(where: { $0.url == last.url }) {
            selectItem(last.url)
        } else {
            filter.flagFilter = .all
            selectItem(last.url)
        }
    }

    func toggleCompareMode() {
        if isCompareMode {
            exitCompareMode()
            return
        }
        let list = filteredItems
        guard list.count >= 2, let current = selectedItemURL,
              let idx = list.firstIndex(where: { $0.url == current }) else {
            return
        }
        loupeFullResTask?.cancel()
        loupeFullResTask = nil
        isUpgradingLightTableHQ = false

        // Detect burst group via EXIF timestamps (<= 8s interval between adjacent frames, up to 4 frames)
        let loader = rawLoader
        func timestamp(at i: Int) -> Date? {
            let u = list[i].url
            if let cached = captureTimestamps[u] { return cached }
            if let loaded = loader.loadCaptureTimestamp(from: u) {
                captureTimestamps[u] = loaded
                return loaded
            }
            return nil
        }

        var groupIndices: [Int] = [idx]
        if let centerTS = timestamp(at: idx) {
            var lastTS = centerTS
            var r = idx + 1
            while r < list.count && groupIndices.count < 4 {
                if let ts = timestamp(at: r), abs(ts.timeIntervalSince(lastTS)) <= 8.0 {
                    groupIndices.append(r)
                    lastTS = ts
                    r += 1
                } else {
                    break
                }
            }
            var firstTS = centerTS
            var l = idx - 1
            while l >= 0 && groupIndices.count < 4 {
                if let ts = timestamp(at: l), abs(firstTS.timeIntervalSince(ts)) <= 8.0 {
                    groupIndices.insert(l, at: 0)
                    firstTS = ts
                    l -= 1
                } else {
                    break
                }
            }
        }

        // Fallback when not a burst: pair current frame with its immediate neighbor
        if groupIndices.count == 1 {
            if idx + 1 < list.count {
                groupIndices.append(idx + 1)
            } else if idx - 1 >= 0 {
                groupIndices.insert(idx - 1, at: 0)
            }
        }

        let urls = groupIndices.map { list[$0].url }
        compareURLs = urls
        compareFocusIndex = urls.firstIndex(of: current) ?? 0
        isCullingSummaryVisible = false
        loadCompareImages(for: urls)
        BlixFeedback.shared.play(.loupeClick)
    }

    func addNextToCompare() {
        guard isCompareMode, compareURLs.count < 4, let lastURL = compareURLs.last else { return }
        let list = filteredItems
        guard let idx = list.firstIndex(where: { $0.url == lastURL }), idx + 1 < list.count else { return }
        let nextURL = list[idx + 1].url
        guard !compareURLs.contains(nextURL) else { return }
        compareURLs.append(nextURL)
        loadCompareImages(for: [nextURL])
        BlixFeedback.shared.play(.filmAdvance)
    }

    func exitCompareMode() {
        compareLoadTask?.cancel()
        compareLoadTask = nil
        compareFullResTask?.cancel()
        compareFullResTask = nil
        compareImages.removeAll()
        guard !compareURLs.isEmpty else { return }
        if compareFocusIndex < compareURLs.count {
            let active = compareURLs[compareFocusIndex]
            if selectedItemURL != active {
                selectItem(active)
            }
        }
        compareURLs = []
        compareFocusIndex = 0
        if isLoupeMode, let url = selectedItemURL {
            scheduleLightTableFullResUpgrade(for: url, immediate: isOpticalLoupeActive)
        }
    }

    func eliminateFromCompare(at index: Int) {
        guard index >= 0 && index < compareURLs.count else { return }
        let removedURL = compareURLs[index]
        let prevFlag = libraryItems.first(where: { $0.url == removedURL })?.flag ?? .unflagged
        cullingUndoStack.append((url: removedURL, previousFlag: prevFlag))
        setFlag(.rejected, for: removedURL)

        withAnimation(.easeInOut(duration: 0.18)) {
            compareURLs.remove(at: index)
            if compareURLs.isEmpty {
                compareFocusIndex = 0
            } else {
                compareFocusIndex = min(compareFocusIndex, compareURLs.count - 1)
                selectedItemURL = compareURLs[compareFocusIndex]
            }
        }
    }

    func pickInCompare(at index: Int) {
        guard index >= 0 && index < compareURLs.count else { return }
        let targetURL = compareURLs[index]
        let prevFlag = libraryItems.first(where: { $0.url == targetURL })?.flag ?? .unflagged
        cullingUndoStack.append((url: targetURL, previousFlag: prevFlag))
        setFlag(.picked, for: targetURL)
        selectedItemURL = targetURL

        // If this was the sole surviving winner in Focus Culling, advance smoothly to the next unviewed photo
        if compareURLs.count == 1 && isFocusCullingMode && autoAdvanceOnFlag {
            let list = filteredItems
            let nextURL: URL? = {
                guard let idx = list.firstIndex(where: { $0.url == targetURL }), idx + 1 < list.count else { return nil }
                return list[idx + 1].url
            }()
            exitCompareMode()
            if let next = nextURL {
                selectItem(next)
            } else {
                isCullingSummaryVisible = true
            }
        }
    }

    private func loadCompareImages(for urls: [URL]) {
        var missingFast: [URL] = []
        for u in urls {
            if let cached = loupeImageCache[u] {
                if compareImages[u] == nil {
                    compareImages[u] = cached
                }
            } else if let thumb = thumbnails[u], compareImages[u] == nil {
                compareImages[u] = thumb
                missingFast.append(u)
            } else if compareImages[u] == nil {
                missingFast.append(u)
            }
        }

        let loader = rawLoader
        if !missingFast.isEmpty {
            compareLoadTask?.cancel()
            compareLoadTask = Task.detached(priority: .userInitiated) {
                for targetURL in missingFast {
                    if Task.isCancelled { return }
                    if let cgImg = loader.loadThumbnail(from: targetURL, maxPixelSize: 3200) {
                        let size = NSSize(width: cgImg.width, height: cgImg.height)
                        await MainActor.run {
                            let nsImg = NSImage(cgImage: cgImg, size: size)
                            self.cacheLoupeImage(nsImg, for: targetURL)
                            if self.compareURLs.contains(targetURL), self.compareImages[targetURL] == nil || self.compareImages[targetURL] === self.thumbnails[targetURL] {
                                self.compareImages[targetURL] = nsImg
                            }
                        }
                    }
                }
            }
        }

        // Upgrade all 2-4 active compare frames to full native resolution for razor-sharp 4x/8x synced loupe focus culling
        let targets = compareURLs
        guard !targets.isEmpty else { return }
        compareFullResTask?.cancel()
        compareFullResTask = Task.detached(priority: .utility) {
            for targetURL in targets {
                if Task.isCancelled { return }
                if let cgImg = loader.loadFullResPreview(from: targetURL, maxPixelSize: RenderEngine.maxTextureDimension) {
                    if Task.isCancelled { return }
                    let size = NSSize(width: cgImg.width, height: cgImg.height)
                    await MainActor.run {
                        if self.compareURLs.contains(targetURL) {
                            self.compareImages[targetURL] = NSImage(cgImage: cgImg, size: size)
                        }
                    }
                }
            }
        }
    }

    func loadDevelopedLoupeIfNeeded(for url: URL) {
        developedLoupeTask?.cancel()
        guard isLightTableShowDeveloped else {
            developedLoupeImage = nil
            developedLoupeImageURL = nil
            isRenderingLoupeDeveloped = false
            return
        }

        let edits = catalogStore.record(for: url).edits
        guard edits != EditParameters() else {
            developedLoupeImage = nil
            developedLoupeImageURL = nil
            isRenderingLoupeDeveloped = false
            return
        }

        if let cached = developedLoupeCache[url], cached.edits == edits {
            developedLoupeImage = cached.image
            developedLoupeImageURL = url
            isRenderingLoupeDeveloped = false
            return
        }

        guard let engine = renderEngine else { return }
        let lut = resolveLUT(for: edits.filmLUT)
        let grainPhysics = settings.grainPhysics
        let loader = rawLoader

        developedLoupeImage = nil
        developedLoupeImageURL = nil
        isRenderingLoupeDeveloped = true

        let cache = proxyCache
        developedLoupeTask = Task.detached(priority: .utility) {
            do {
                try? await Task.sleep(nanoseconds: 35_000_000)
                if Task.isCancelled { return }

                let sourceTex: MTLTexture
                if let cached = cache.getProxy(for: url) {
                    sourceTex = cached.texture
                } else {
                    let meta = try (cache.getMetadata(for: url) ?? loader.loadMetadata(from: url))
                    if Task.isCancelled { return }
                    let decoded = try loader.decodeToLinearTexture(
                        url: url,
                        maxLongEdge: 2048,
                        device: engine.device,
                        ciContext: engine.backgroundCIContext,
                        commandQueue: engine.ciBackgroundCommandQueue
                    )
                    cache.insert(url: url, metadata: meta, texture: decoded)
                    sourceTex = decoded
                }
                if Task.isCancelled { return }

                let renderedTex = try engine.render(
                    source: sourceTex,
                    params: edits,
                    lut: lut,
                    targetMaxLongEdge: 2048,
                    storageMode: .private,
                    grainPhysics: grainPhysics,
                    grainSeed: RenderEngine.grainSeed(for: url),
                    useBackgroundQueue: true
                )
                if Task.isCancelled { return }

                guard let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let extSRGB = CGColorSpace(name: CGColorSpace.extendedSRGB),
                      var ciImage = CIImage(mtlTexture: renderedTex, options: [.colorSpace: extSRGB]) else {
                    await MainActor.run { self.isRenderingLoupeDeveloped = false }
                    return
                }
                let w = CGFloat(renderedTex.width)
                let h = CGFloat(renderedTex.height)
                ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -h))

                guard let cgImage = engine.backgroundCIContext.createCGImage(
                    ciImage,
                    from: CGRect(x: 0, y: 0, width: w, height: h),
                    format: .RGBA8,
                    colorSpace: srgbSpace
                ) else {
                    await MainActor.run { self.isRenderingLoupeDeveloped = false }
                    return
                }
                if Task.isCancelled { return }

                let nsImgSize = NSSize(width: cgImage.width, height: cgImage.height)
                await MainActor.run {
                    let nsImg = NSImage(cgImage: cgImage, size: nsImgSize)
                    if self.developedLoupeCache.count >= 10, let firstKey = self.developedLoupeCache.keys.first {
                        self.developedLoupeCache.removeValue(forKey: firstKey)
                    }
                    self.developedLoupeCache[url] = (edits, nsImg)
                    if self.selectedItemURL == url && self.isLightTableShowDeveloped {
                        self.developedLoupeImage = nsImg
                        self.developedLoupeImageURL = url
                    }
                    self.isRenderingLoupeDeveloped = false
                }
            } catch {
                await MainActor.run {
                    self.isRenderingLoupeDeveloped = false
                }
            }
        }
    }

    // MARK: - Selection & Culling

    func selectItem(_ url: URL) {
        if let oldURL = selectedItemURL, oldURL != url {
            let list = filteredItems
            if let oldIdx = list.firstIndex(where: { $0.url == oldURL }),
               let newIdx = list.firstIndex(where: { $0.url == url }) {
                navigationDirection = newIdx >= oldIdx ? 1 : -1
                frameTransitionToken &+= 1
            }
        }
        selectedItemURL = url
        if workspaceMode == .contactSheet && isLoupeMode {
            loadLoupePreview(for: url)
        }
    }

    func handlePickShortcut() {
        if workspaceMode == .contactSheet && isCompareMode {
            pickInCompare(at: compareFocusIndex)
        } else if workspaceMode == .contactSheet && isFocusCullingMode {
            cullCurrentPhoto(as: .picked)
        } else {
            setFlag(.picked)
        }
    }

    func handleRejectShortcut() {
        if workspaceMode == .contactSheet && isCompareMode {
            eliminateFromCompare(at: compareFocusIndex)
        } else if workspaceMode == .contactSheet && isFocusCullingMode {
            cullCurrentPhoto(as: .rejected)
        } else {
            setFlag(.rejected)
        }
    }

    func selectNextPhoto() {
        let list = (workspaceMode == .darkroom) ? darkroomItems : filteredItems
        guard !list.isEmpty else { return }
        guard let current = selectedItemURL,
              let idx = list.firstIndex(where: { $0.url == current }) else {
            let first = list[0].url
            if workspaceMode == .darkroom {
                openInDarkroom(first)
            } else {
                selectItem(first)
            }
            return
        }
        if idx + 1 >= list.count {
            if workspaceMode == .contactSheet && isFocusCullingMode && !isCompareMode {
                withAnimation(.easeInOut(duration: 0.22)) {
                    isCullingSummaryVisible = true
                }
                BlixFeedback.shared.play(.editionStamp)
            }
            return
        }
        let nextURL = list[idx + 1].url
        guard nextURL != current else { return }
        BlixFeedback.shared.play(.filmAdvance)
        if workspaceMode == .darkroom {
            openInDarkroom(nextURL)
        } else {
            selectItem(nextURL)
        }
    }

    func selectPreviousPhoto() {
        let list = (workspaceMode == .darkroom) ? darkroomItems : filteredItems
        guard !list.isEmpty else { return }
        guard let current = selectedItemURL,
              let idx = list.firstIndex(where: { $0.url == current }) else {
            let first = list[0].url
            if workspaceMode == .darkroom {
                openInDarkroom(first)
            } else {
                selectItem(first)
            }
            return
        }
        let prevIdx = max(0, idx - 1)
        let prevURL = list[prevIdx].url
        guard prevURL != current else { return }
        BlixFeedback.shared.play(.filmAdvance)
        if workspaceMode == .darkroom {
            openInDarkroom(prevURL)
        } else {
            selectItem(prevURL)
        }
    }

    func setFlag(_ flag: PickFlag, for url: URL? = nil) {
        guard let target = url ?? selectedItemURL else { return }
        let removingFromDarkroom = (workspaceMode == .darkroom && flag == .rejected)
        let prevDarkroomIdx = removingFromDarkroom
            ? darkroomItems.firstIndex(where: { $0.url == target })
            : nil
        let trackLightTableFilterRemoval = (workspaceMode == .contactSheet && !isFocusCullingMode && !isCompareMode && target == selectedItemURL)
        let prevFilteredURLs = trackLightTableFilterRemoval ? filteredItems.map(\.url) : []
        let prevFilteredIdx = trackLightTableFilterRemoval ? prevFilteredURLs.firstIndex(of: target) : nil

        catalogStore.update(url: target, flag: flag)
        catalogStore.save()
        if let idx = libraryItems.firstIndex(where: { $0.url == target }) {
            libraryItems[idx].flag = flag
        }
        updateStats(for: activeRollID, items: libraryItems)
        BlixFeedback.shared.play(.stampMark)

        // Dynamically remove rejected frames from the Darkroom workspace & advance smoothly
        if removingFromDarkroom && (target == currentActiveURL || target == selectedItemURL) {
            let remaining = darkroomItems
            if !remaining.isEmpty {
                let nextIdx = min(prevDarkroomIdx ?? 0, remaining.count - 1)
                navigationDirection = (prevDarkroomIdx ?? 0) < remaining.count ? 1 : -1
                frameTransitionToken &+= 1
                openInDarkroom(remaining[nextIdx].url)
            } else {
                flushPendingSaveIfNeeded()
                proxyDecodeTask?.cancel()
                loadingIndicatorTask?.cancel()
                prefetchProxyTask?.cancel()
                currentActiveURL = nil
                metadata = nil
                previewGeneration &+= 1
                editRevision &+= 1
                previewOutputRevision = 0
                hasPendingPreviewRender = false
                resetPreviewRetryState()
                proxyTexture = nil
                outputTexture = nil
                cancelPendingFullResWork(clearTextures: true)
                histogram = nil
                isLoading = false
                workspaceMode = .contactSheet
            }
        } else if trackLightTableFilterRemoval {
            let survivingFilteredURLs = filteredItems.map(\.url)
            if !survivingFilteredURLs.contains(target) {
                let nextURL = prevFilteredIdx.flatMap {
                    Self.nearestPreviousSurvivingURL(
                        previousURLs: prevFilteredURLs,
                        oldIndex: $0,
                        survivingURLs: survivingFilteredURLs
                    )
                } ?? survivingFilteredURLs.first
                selectedItemURL = nextURL
                if isLoupeMode {
                    if let nextURL {
                        loadLoupePreview(for: nextURL)
                    } else {
                        loupeImage = nil
                        loupeImageURL = nil
                        clearLightTableFullRes()
                        developedLoupeImage = nil
                        developedLoupeImageURL = nil
                    }
                }
            }
        }
    }

    func setRating(_ rating: Int, for url: URL? = nil) {
        guard let target = url ?? selectedItemURL else { return }
        let clamped = max(0, min(5, rating))
        catalogStore.update(url: target, rating: clamped)
        catalogStore.save()
        if let idx = libraryItems.firstIndex(where: { $0.url == target }) {
            libraryItems[idx].rating = clamped
        }
        BlixFeedback.shared.play(.stampMark)
    }

    // MARK: - Darkroom Loading & Processing

    func openInLightTable(_ url: URL) {
        selectItem(url)
        isLoupeMode = true
        loadLoupePreview(for: url)
    }

    func enterDarkroom() {
        let items = darkroomItems
        guard !items.isEmpty else { return }
        let target: URL
        if let selected = selectedItemURL, items.contains(where: { $0.url == selected }) {
            target = selected
        } else if let active = currentActiveURL, items.contains(where: { $0.url == active }) {
            target = active
        } else {
            target = items[0].url
        }
        if metadata?.fileURL != target || proxyTexture == nil {
            openInDarkroom(target)
        } else {
            selectedItemURL = target
            workspaceMode = .darkroom
            ensureFullResUpToDateIfNeeded()
        }
    }

    func openInDarkroom(_ url: URL) {
        guard !isRejected(url) else { return }
        loupePreviewTask?.cancel()
        developedLoupeTask?.cancel()
        clearLightTableFullRes()
        if let oldURL = selectedItemURL, oldURL != url {
            let list = darkroomItems
            if let oldIdx = list.firstIndex(where: { $0.url == oldURL }),
               let newIdx = list.firstIndex(where: { $0.url == url }) {
                navigationDirection = newIdx >= oldIdx ? 1 : -1
                frameTransitionToken &+= 1
            }
        }
        selectedItemURL = url
        let wasAlreadyActive = (currentActiveURL == url && proxyTexture != nil)
        workspaceMode = .darkroom
        if !wasAlreadyActive {
            loadRAWIntoDarkroom(url: url)
        } else {
            ensureFullResUpToDateIfNeeded()
        }
    }

    func loadRAWIntoDarkroom(url: URL) {
        guard let engine = renderEngine else {
            errorMessage = "Metal render engine is unavailable."
            return
        }
        guard RAWLoader.isSupportedRAW(url: url) else {
            errorMessage = RAWLoaderError.unsupportedFormat(url.pathExtension).localizedDescription
            return
        }

        // Flush any dirty edits of the previous photo without mutating CatalogStore on untouched photos
        flushPendingSaveIfNeeded()

        proxyDecodeTask?.cancel()
        loadingIndicatorTask?.cancel()
        prefetchProxyTask?.cancel()
        cancelPendingFullResWork(clearTextures: false)

        activeLoadToken &+= 1
        let loadToken = activeLoadToken
        errorMessage = nil

        let savedEdits = catalogStore.record(for: url).edits

        // Fast path: 0ms synchronous VRAM cache hit (from previous visit or neighbor prefetch)
        if let cached = proxyCache.getProxy(for: url) {
            isDecodingProxy = false
            isLoading = false
            applyLoadedDarkroomFrame(url: url, meta: cached.metadata, tex: cached.texture, savedEdits: savedEdits)
            return
        }

        let isRapidScrub = isDecodingProxy
        isDecodingProxy = true
        cancelPendingFullResWork(clearTextures: true)

        // Only surface the blocking modal spinner if cold RAW decode exceeds 140ms (eliminates black flash strobing)
        loadingIndicatorTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled, let self = self, self.activeLoadToken == loadToken else { return }
            self.isLoading = true
        }

        let cache = proxyCache
        proxyDecodeTask = Task.detached(priority: .userInitiated) { [rawLoader] in
            do {
                // Coalesce rapid arrow-key repeats so intermediate frames skip heavy CIRAWFilter setup
                if isRapidScrub {
                    try? await Task.sleep(nanoseconds: 25_000_000)
                    if Task.isCancelled { return }
                }

                let meta: RAWMetadata
                if let cachedMeta = cache.getMetadata(for: url) {
                    meta = cachedMeta
                } else {
                    let loadedMeta = try rawLoader.loadMetadata(from: url)
                    cache.storeMetadata(loadedMeta, for: url)
                    meta = loadedMeta
                }
                if Task.isCancelled { return }

                let tex = try rawLoader.decodeToLinearTexture(
                    url: url,
                    maxLongEdge: 2048,
                    device: engine.device,
                    ciContext: engine.ciContext,
                    commandQueue: engine.commandQueue
                )
                cache.insert(url: url, metadata: meta, texture: tex)
                if Task.isCancelled { return }

                await MainActor.run {
                    guard self.activeLoadToken == loadToken else { return }
                    self.isDecodingProxy = false
                    self.loadingIndicatorTask?.cancel()
                    self.isLoading = false
                    self.applyLoadedDarkroomFrame(url: url, meta: meta, tex: tex, savedEdits: savedEdits)
                }
            } catch {
                if Task.isCancelled { return }
                await MainActor.run {
                    guard self.activeLoadToken == loadToken else { return }
                    self.isDecodingProxy = false
                    self.loadingIndicatorTask?.cancel()
                    self.isLoading = false
                    self.isUpgradingFullRes = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func applyLoadedDarkroomFrame(
        url: URL,
        meta: RAWMetadata,
        tex: MTLTexture,
        savedEdits: EditParameters
    ) {
        isSuppressingPersist = true
        hasDirtyEdits = false
        currentActiveURL = url
        metadata = meta
        if let iso = meta.iso, iso > 0 {
            captureISOs[url] = iso
        }
        previewGeneration &+= 1
        editRevision &+= 1
        previewOutputRevision = 0
        hasPendingPreviewRender = false
        resetPreviewRetryState()
        cancelPendingFullResWork(clearTextures: true)
        proxyTexture = tex
        if params != savedEdits {
            params = savedEdits
        }
        let targetDraft = CGRect(
            x: CGFloat(savedEdits.geometry.cropX),
            y: CGFloat(savedEdits.geometry.cropY),
            width: CGFloat(savedEdits.geometry.cropWidth),
            height: CGFloat(savedEdits.geometry.cropHeight)
        )
        if draftCrop != targetDraft { draftCrop = targetDraft }
        preCropGeometry = nil
        if isCropping {
            isCancelingCrop = true
            isCropping = false
            isCancelingCrop = false
        }
        if isStraightening { isStraightening = false }
        if zoomScale != 1.0 { zoomScale = 1.0 }
        if panOffset != .zero { panOffset = .zero }
        if showBefore { showBefore = false }
        isSuppressingPersist = false

        reprocess()
        if savedEdits != EditParameters() && developedThumbnails[url] == nil {
            scheduleDevelopedThumbnailUpdate(immediate: false)
        }
        prefetchAdjacentProxies(around: url)
        startFullResDecode(for: url)
    }

    private func prefetchAdjacentProxies(around url: URL) {
        guard let engine = renderEngine else { return }
        prefetchProxyTask?.cancel()

        let list = darkroomItems
        guard list.count > 1, let idx = list.firstIndex(where: { $0.url == url }) else { return }

        let primaryStep = navigationDirection >= 0 ? 1 : -1
        var neighborURLs: [URL] = []
        let firstIdx = idx + primaryStep
        if firstIdx >= 0 && firstIdx < list.count {
            neighborURLs.append(list[firstIdx].url)
        }
        let secondIdx = idx - primaryStep
        if secondIdx >= 0 && secondIdx < list.count {
            neighborURLs.append(list[secondIdx].url)
        }

        let uncached = neighborURLs.filter { !proxyCache.hasProxy(for: $0) }
        guard !uncached.isEmpty else { return }

        let cache = proxyCache
        let loader = rawLoader
        prefetchProxyTask = Task.detached(priority: .utility) {
            // Let the active frame's ~6ms GPU preview complete first
            try? await Task.sleep(nanoseconds: 55_000_000)
            for targetURL in uncached {
                if Task.isCancelled { return }
                if cache.hasProxy(for: targetURL) { continue }
                do {
                    let meta = try (cache.getMetadata(for: targetURL) ?? loader.loadMetadata(from: targetURL))
                    if Task.isCancelled { return }
                    let tex = try loader.decodeToLinearTexture(
                        url: targetURL,
                        maxLongEdge: 2048,
                        device: engine.device,
                        ciContext: engine.backgroundCIContext,
                        commandQueue: engine.ciBackgroundCommandQueue
                    )
                    cache.insert(url: targetURL, metadata: meta, texture: tex)
                } catch {
                    continue
                }
            }
        }
    }

    private func syncUpgradingFullResIndicator() {
        let activeRenderForCurrentPhoto = !isCropping && (
            (isFullResGPUWorkInFlight && fullResRenderPhotoGeneration == previewGeneration)
            || (hasPendingFullResRender && fullResRenderImmediatePending)
        )
        let shouldShowSpinner = isFullResDecodingActive || activeRenderForCurrentPhoto
        if isUpgradingFullRes != shouldShowSpinner {
            isUpgradingFullRes = shouldShowSpinner
        }
    }

    private func cancelPendingFullResWork(clearTextures: Bool) {
        fullResDecodeToken &+= 1
        fullResDecodeTask?.cancel()
        fullResDecodeTask = nil
        isFullResDecodingActive = false
        fullResRenderDebounceTask?.cancel()
        fullResRenderDebounceTask = nil
        hasPendingFullResRender = false
        fullResRenderImmediatePending = false
        if clearTextures {
            fullResTexture = nil
            fullResOutputTexture = nil
            fullResOutputRevision = 0
            isFullResReady = false
        }
        syncUpgradingFullResIndicator()
    }

    private func ensureFullResUpToDateIfNeeded() {
        guard let url = currentActiveURL, proxyTexture != nil else { return }
        if fullResTexture == nil {
            if fullResDecodeTask == nil {
                startFullResDecode(for: url)
            }
        } else if !isCropping,
                  fullResOutputRevision < editRevision,
                  fullResRenderDebounceTask == nil,
                  !isFullResGPUWorkInFlight {
            scheduleFullResRender(immediate: true)
        }
    }

    private func startFullResDecode(for url: URL) {
        guard let engine = renderEngine else { return }
        fullResDecodeToken &+= 1
        let decodeToken = fullResDecodeToken
        let generation = previewGeneration
        fullResDecodeTask?.cancel()
        isFullResDecodingActive = false
        syncUpgradingFullResIndicator()

        // Wait until the user settles on the frame before starting an uninterruptible 45MP+ RAW demosaic,
        // so `← / →` browsing never gets queued behind full-sensor CIRAWFilter & 14-level mipmap work.
        let settleNs: UInt64 = (isOpticalLoupeActive || zoomScale > 1.05) ? 160_000_000 : 420_000_000
        fullResDecodeTask = Task.detached(priority: .utility) { [rawLoader, weak self] in
            try? await Task.sleep(nanoseconds: settleNs)
            if Task.isCancelled { return }

            let stillCurrent = await MainActor.run { [weak self] () -> Bool in
                guard let self,
                      self.fullResDecodeToken == decodeToken,
                      self.previewGeneration == generation,
                      self.currentActiveURL == url,
                      !Task.isCancelled else {
                    return false
                }
                self.isFullResDecodingActive = true
                self.syncUpgradingFullResIndicator()
                return true
            }
            guard stillCurrent else { return }

            do {
                let fullTex = try rawLoader.decodeToLinearTexture(
                    url: url,
                    maxLongEdge: nil,
                    device: engine.device,
                    ciContext: engine.backgroundCIContext,
                    commandQueue: engine.ciBackgroundCommandQueue
                )
                if Task.isCancelled {
                    await MainActor.run { [weak self] in
                        guard let self, self.fullResDecodeToken == decodeToken else { return }
                        self.isFullResDecodingActive = false
                        self.fullResDecodeTask = nil
                        self.syncUpgradingFullResIndicator()
                    }
                    return
                }
                await MainActor.run { [weak self] in
                    guard let self,
                          self.fullResDecodeToken == decodeToken,
                          self.previewGeneration == generation,
                          self.currentActiveURL == url else {
                        return
                    }
                    self.isFullResDecodingActive = false
                    self.fullResDecodeTask = nil
                    self.fullResTexture = fullTex
                    self.isFullResReady = true
                    if !self.isCropping {
                        self.scheduleFullResRender(immediate: true)
                    } else {
                        self.syncUpgradingFullResIndicator()
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.fullResDecodeToken == decodeToken else { return }
                    self.isFullResDecodingActive = false
                    self.fullResDecodeTask = nil
                    self.syncUpgradingFullResIndicator()
                }
            }
        }
    }

    private func scheduleFullResRender(immediate: Bool, retryCount: Int = 0) {
        fullResRenderDebounceTask?.cancel()
        fullResRenderDebounceTask = nil

        guard renderEngine != nil,
              fullResTexture != nil,
              currentActiveURL != nil,
              !isCropping else {
            hasPendingFullResRender = false
            fullResRenderImmediatePending = false
            syncUpgradingFullResIndicator()
            return
        }

        if immediate && !isPreviewRendering {
            executeFullResRenderNow(retryCount: retryCount)
            return
        }

        // Clear any immediate-pending flag so active dragging waits for this new debounce window.
        hasPendingFullResRender = false
        fullResRenderImmediatePending = false

        let generation = previewGeneration
        let scheduledRevision = editRevision
        let delayNs: UInt64 = immediate
            ? 120_000_000
            : (retryCount > 0 ? 500_000_000 : 450_000_000)
        fullResRenderDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard let self, !Task.isCancelled else { return }
            // Never launch a 45MP background compute pass while an interactive preview render is in flight.
            while self.isPreviewRendering {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
                guard self.previewGeneration == generation,
                      self.editRevision == scheduledRevision,
                      !self.isCropping,
                      self.fullResTexture != nil else {
                    self.fullResRenderDebounceTask = nil
                    self.syncUpgradingFullResIndicator()
                    return
                }
            }
            self.fullResRenderDebounceTask = nil
            guard self.previewGeneration == generation,
                  self.editRevision == scheduledRevision,
                  !self.isCropping,
                  self.fullResTexture != nil else {
                self.syncUpgradingFullResIndicator()
                return
            }
            self.executeFullResRenderNow(retryCount: retryCount)
        }
    }

    private func executeFullResRenderNow(retryCount: Int = 0) {
        guard let engine = renderEngine,
              let fullTex = fullResTexture,
              let url = currentActiveURL,
              !isCropping else {
            hasPendingFullResRender = false
            fullResRenderImmediatePending = false
            syncUpgradingFullResIndicator()
            return
        }

        if fullResOutputTexture != nil && fullResOutputRevision == editRevision {
            hasPendingFullResRender = false
            fullResRenderImmediatePending = false
            syncUpgradingFullResIndicator()
            return
        }

        // Serialize 45MP GPU renders so rapid edit pauses never pile up multiple ~1.2GB allocations.
        if isFullResGPUWorkInFlight {
            hasPendingFullResRender = true
            fullResRenderImmediatePending = true
            return
        }

        let generation = previewGeneration
        let targetRevision = editRevision
        let snapshotParams = params
        let snapshotBefore = showBefore
        let renderParams = snapshotBefore ? EditParameters(geometry: snapshotParams.geometry) : snapshotParams
        let snapshotLUT: LUT3D? = snapshotBefore ? nil : activeLUT
        let snapshotPhysics = settings.grainPhysics

        isFullResGPUWorkInFlight = true
        fullResRenderPhotoGeneration = generation
        hasPendingFullResRender = false
        fullResRenderImmediatePending = false
        syncUpgradingFullResIndicator()

        Task.detached(priority: .userInitiated) { [weak self] in
            let renderedResult: Result<MTLTexture, Error>
            do {
                let rendered = try engine.render(
                    source: fullTex,
                    params: renderParams,
                    lut: snapshotLUT,
                    targetMaxLongEdge: nil,
                    storageMode: .private,
                    grainPhysics: snapshotPhysics,
                    generateMipmaps: true,
                    grainSeed: RenderEngine.grainSeed(for: url),
                    useBackgroundQueue: true
                )
                renderedResult = .success(rendered)
            } catch {
                renderedResult = .failure(error)
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isFullResGPUWorkInFlight = false

                let isCurrentPhoto = (self.previewGeneration == generation && self.currentActiveURL == url)
                var didFailCurrentRevision = false

                if isCurrentPhoto && !self.isCropping {
                    switch renderedResult {
                    case .success(let rendered):
                        if self.editRevision == targetRevision {
                            self.fullResOutputTexture = rendered
                            self.fullResOutputRevision = targetRevision
                            self.renderVersion &+= 1
                        }
                    case .failure:
                        if self.editRevision == targetRevision {
                            didFailCurrentRevision = true
                        }
                    }
                }

                let needsFullRes = !self.isCropping
                    && self.fullResTexture != nil
                    && self.fullResOutputRevision < self.editRevision

                if needsFullRes {
                    if self.hasPendingFullResRender {
                        self.hasPendingFullResRender = false
                        let runNow = self.fullResRenderImmediatePending
                        self.fullResRenderImmediatePending = false
                        if runNow {
                            self.scheduleFullResRender(immediate: true, retryCount: 0)
                        } else if self.fullResRenderDebounceTask == nil {
                            self.scheduleFullResRender(immediate: false, retryCount: 0)
                        }
                    } else if didFailCurrentRevision {
                        if retryCount < 1 && self.fullResRenderDebounceTask == nil {
                            self.scheduleFullResRender(immediate: false, retryCount: retryCount + 1)
                        }
                    } else if self.fullResRenderDebounceTask == nil {
                        self.scheduleFullResRender(immediate: false, retryCount: 0)
                    }
                } else {
                    self.hasPendingFullResRender = false
                    self.fullResRenderImmediatePending = false
                }

                self.syncUpgradingFullResIndicator()
            }
        }
    }

    private func flushPendingSaveIfNeeded() {
        if developedThumbnailTask != nil {
            // Ensure outgoing photo's filmstrip thumbnail still updates even if switched before debounce settles
            scheduleDevelopedThumbnailUpdate(immediate: true)
        }
        guard hasDirtyEdits || saveDebounceTask != nil else { return }
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        if hasDirtyEdits, !isSuppressingPersist, let url = currentActiveURL {
            catalogStore.update(url: url, edits: params)
            hasDirtyEdits = false
        }
        catalogStore.save()
    }

    private func persistCurrentEdits() {
        guard !isSuppressingPersist, let url = currentActiveURL else { return }
        catalogStore.update(url: url, edits: params)
        hasDirtyEdits = false
        developedLoupeCache.removeValue(forKey: url)
        if developedFullResLoupeURL == url {
            developedFullResLoupeImage = nil
            developedFullResLoupeURL = nil
            developedFullResLoupeEdits = nil
        }
        let edited = params != EditParameters()
        if let idx = libraryItems.firstIndex(where: { $0.url == url }) {
            if libraryItems[idx].hasEdits != edited || libraryItems[idx].isPrinted {
                libraryItems[idx].hasEdits = edited
                libraryItems[idx].isPrinted = false
            }
        }
        scheduleDevelopedThumbnailUpdate(immediate: false)
        saveDebounceTask?.cancel()
        saveDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.saveDebounceTask = nil
            self?.catalogStore.save()
        }
    }

    private func resetPreviewRetryState() {
        previewRetryTask?.cancel()
        previewRetryTask = nil
        previewRetryCount = 0
    }

    func reprocess() {
        guard renderEngine != nil, proxyTexture != nil else { return }

        editRevision &+= 1
        previewRetryTask?.cancel()
        previewRetryTask = nil

        if !isCropping && fullResTexture != nil {
            scheduleFullResRender(immediate: false)
        } else {
            fullResRenderDebounceTask?.cancel()
            fullResRenderDebounceTask = nil
            hasPendingFullResRender = false
            fullResRenderImmediatePending = false
            syncUpgradingFullResIndicator()
        }

        if isPreviewRendering {
            hasPendingPreviewRender = true
            return
        }
        startPreviewRender()
    }

    private func startPreviewRender() {
        guard let engine = renderEngine, let source = proxyTexture else { return }
        previewRetryTask?.cancel()
        previewRetryTask = nil

        var effectiveParams = showBefore ? EditParameters(geometry: params.geometry) : params
        if isCropping {
            effectiveParams.geometry.cropX = 0
            effectiveParams.geometry.cropY = 0
            effectiveParams.geometry.cropWidth = 1
            effectiveParams.geometry.cropHeight = 1
        }

        isPreviewRendering = true
        hasPendingPreviewRender = false
        let generation = previewGeneration
        let targetRevision = editRevision
        let lut: LUT3D? = showBefore ? nil : activeLUT
        let physics = settings.grainPhysics

        let grainSeed = currentActiveURL.map { RenderEngine.grainSeed(for: $0) } ?? 0
        let useWideGamutP3 = settings.darkroomCanvasGamut == .displayP3

        engine.renderPreviewAsync(
            source: source,
            params: effectiveParams,
            lut: lut,
            grainPhysics: physics,
            grainSeed: grainSeed,
            useWideGamutP3: useWideGamutP3
        ) { result in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isPreviewRendering = false
                if self.previewGeneration == generation {
                    switch result {
                    case .success(let (outTex, hist)):
                        self.resetPreviewRetryState()
                        if targetRevision >= self.previewOutputRevision {
                            self.outputTexture = outTex
                            self.previewOutputRevision = targetRevision
                            self.histogram = hist
                            // Never clobber a full-res render that has already caught up to this revision!
                            if self.fullResOutputRevision < targetRevision {
                                self.fullResOutputTexture = nil
                                self.fullResOutputRevision = 0
                            }
                            self.renderVersion &+= 1
                        }
                    case .failure(let error):
                        let isRetryableGPUFailure: Bool
                        if let renderErr = error as? RenderEngineError {
                            if renderErr.isTransientGPUError {
                                isRetryableGPUFailure = true
                            } else if case .commandBufferFailed = renderErr {
                                isRetryableGPUFailure = true
                            } else {
                                isRetryableGPUFailure = false
                            }
                        } else {
                            isRetryableGPUFailure = false
                        }

                        let retryDelaysNs: [UInt64] = [150_000_000, 350_000_000]
                        if isRetryableGPUFailure && self.previewRetryCount < retryDelaysNs.count && self.proxyTexture != nil {
                            let delayNs = retryDelaysNs[self.previewRetryCount]
                            self.previewRetryCount += 1
                            self.hasPendingPreviewRender = false
                            let retryGen = self.previewGeneration
                            let retryRev = self.editRevision
                            self.previewRetryTask?.cancel()
                            self.previewRetryTask = Task { @MainActor [weak self] in
                                try? await Task.sleep(nanoseconds: delayNs)
                                guard let self, !Task.isCancelled else { return }
                                self.previewRetryTask = nil
                                guard self.previewGeneration == retryGen,
                                      self.editRevision == retryRev,
                                      self.proxyTexture != nil else {
                                    return
                                }
                                if self.isPreviewRendering {
                                    self.hasPendingPreviewRender = true
                                } else {
                                    self.startPreviewRender()
                                }
                            }
                            return
                        } else {
                            self.resetPreviewRetryState()
                            self.hasPendingPreviewRender = false
                            self.errorMessage = error.localizedDescription
                            return
                        }
                    }
                }
                if self.hasPendingPreviewRender && self.proxyTexture != nil {
                    self.startPreviewRender()
                }
            }
        }
    }

    func resetAll() {
        params = EditParameters()
        draftCrop = CGRect(x: 0, y: 0, width: 1, height: 1)
        preCropGeometry = nil
        isCropping = false
        isStraightening = false
    }

    func commitCrop() {
        guard isCropping else { return }
        isCropping = false
        BlixFeedback.shared.play(.stampMark)
    }

    func cancelCrop() {
        guard isCropping else { return }
        let saved = preCropGeometry
        preCropGeometry = nil
        isCancelingCrop = true
        if let saved {
            draftCrop = CGRect(
                x: CGFloat(saved.cropX),
                y: CGFloat(saved.cropY),
                width: CGFloat(saved.cropWidth),
                height: CGFloat(saved.cropHeight)
            )
        }
        isCropping = false
        isCancelingCrop = false
        if let saved, params.geometry != saved {
            var next = params
            next.geometry = saved
            params = next
        } else {
            reprocess()
        }
        BlixFeedback.shared.play(.loupeClick)
    }

    func applyAspectRatio(_ ratio: CropAspectRatio) {
        if ratio != .original && !isCropping {
            isCropping = true
        }

        var next = params
        next.geometry.aspectRatio = ratio

        if let fixed = ratio.fixedRatio {
            let baseW = proxyTexture?.width ?? metadata?.width ?? 3
            let baseH = proxyTexture?.height ?? metadata?.height ?? 2
            let swapped = (next.geometry.rotationSteps90 % 2) != 0
            let rw = Double(swapped ? baseH : baseW)
            let rh = Double(swapped ? baseW : baseH)
            let rotatedAspect = max(0.01, rw / max(1.0, rh))
            let normalizedRatio = fixed / rotatedAspect

            let newW: CGFloat
            let newH: CGFloat
            if normalizedRatio >= 1.0 {
                newW = 1.0
                newH = CGFloat(1.0 / normalizedRatio)
            } else {
                newH = 1.0
                newW = CGFloat(normalizedRatio)
            }
            let rect = CGRect(
                x: (1.0 - newW) * 0.5,
                y: (1.0 - newH) * 0.5,
                width: newW,
                height: newH
            )
            if isCropping {
                params = next
                draftCrop = rect
            } else {
                next.geometry.cropX = Float(rect.origin.x)
                next.geometry.cropY = Float(rect.origin.y)
                next.geometry.cropWidth = Float(rect.width)
                next.geometry.cropHeight = Float(rect.height)
                params = next
            }
        } else if ratio == .original {
            let full = CGRect(x: 0, y: 0, width: 1, height: 1)
            if isCropping {
                params = next
                draftCrop = full
            } else {
                next.geometry.cropX = 0
                next.geometry.cropY = 0
                next.geometry.cropWidth = 1
                next.geometry.cropHeight = 1
                params = next
            }
        } else {
            params = next
        }
    }

    // MARK: - Zoom & Pan

    /// Manual zoom/pan in Light Table is only permitted when the 5000K backlight frame is OFF
    /// and Optical Loupe is OFF (strictly mutually exclusive with both).
    var canManuallyZoomLightTable: Bool {
        workspaceMode == .contactSheet
            && (isLoupeMode || isFocusCullingMode)
            && !isCompareMode
            && !isCullingSummaryVisible
            && !isLightTableLit
            && !isOpticalLoupeActive
            && selectedItemURL != nil
    }

    var canUseZoomMenuCommands: Bool {
        if workspaceMode == .darkroom {
            return metadata != nil && !isCropping
        }
        return canManuallyZoomLightTable
    }

    /// Programmatic zoom update (Cmd+/-/0, Esc, reset pill) — bumps command token so the Metal canvas syncs.
    func setLightTableZoom(_ newScale: CGFloat) {
        guard canManuallyZoomLightTable else {
            resetLightTableZoom()
            return
        }
        let clamped = max(1.0, min(12.0, newScale))
        if clamped <= 1.01 {
            resetLightTableZoom()
        } else {
            let wasUnzoomed = lightTableZoomScale <= 1.01
            lightTableZoomScale = clamped
            lightTableZoomCommandToken &+= 1
            if wasUnzoomed, let url = selectedItemURL {
                scheduleLightTableFullResUpgrade(for: url, immediate: true)
            }
        }
    }

    /// Lightweight gesture readout sync from the 120fps Metal canvas (does not bump command token).
    func syncLightTableZoomFromGesture(_ scale: CGFloat, justStartedZooming: Bool) {
        guard canManuallyZoomLightTable else {
            resetLightTableZoom()
            return
        }
        let clamped = scale <= 1.01 ? 1.0 : min(12.0, scale)
        if abs(lightTableZoomScale - clamped) > 0.005 || (clamped == 1.0 && lightTableZoomScale != 1.0) {
            lightTableZoomScale = clamped
        }
        if justStartedZooming, let url = selectedItemURL {
            scheduleLightTableFullResUpgrade(for: url, immediate: true)
        }
    }

    func resetLightTableZoom() {
        if lightTableZoomScale != 1.0 {
            lightTableZoomScale = 1.0
        }
        lightTableZoomCommandToken &+= 1
    }

    func setZoom(_ newScale: CGFloat) {
        let clamped = max(1.0, min(12.0, newScale))
        if clamped <= 1.01 {
            zoomScale = 1.0
            panOffset = .zero
        } else {
            zoomScale = clamped
        }
    }

    func zoomIn() {
        if workspaceMode == .contactSheet {
            setLightTableZoom(lightTableZoomScale * 1.35)
        } else {
            setZoom(zoomScale * 1.35)
        }
    }

    func zoomOut() {
        if workspaceMode == .contactSheet {
            setLightTableZoom(lightTableZoomScale / 1.35)
        } else {
            setZoom(zoomScale / 1.35)
        }
    }

    func resetDarkroomZoom() {
        if zoomScale != 1.0 {
            zoomScale = 1.0
        }
        if panOffset != .zero {
            panOffset = .zero
        }
    }

    func resetZoom() {
        if workspaceMode == .contactSheet {
            resetLightTableZoom()
        } else {
            resetDarkroomZoom()
        }
    }

    func toggleDetailZoom() {
        if zoomScale > 1.05 {
            resetZoom()
        } else {
            setZoom(3.0)
        }
    }

    func toggleOpticalLoupe() {
        guard !isCropping else { return }
        isOpticalLoupeActive.toggle()
        if isOpticalLoupeActive,
           workspaceMode == .contactSheet,
           (isLoupeMode || isFocusCullingMode),
           let url = selectedItemURL {
            scheduleLightTableFullResUpgrade(for: url, immediate: true)
        }
        BlixFeedback.shared.play(.loupeClick)
    }

    func stepLoupeMagnification(up: Bool) {
        let next = loupeMagnification.stepped(up: up)
        guard next != loupeMagnification else { return }
        loupeMagnification = next
        BlixFeedback.shared.play(.loupeClick)
    }

    func clearCatalogCache() {
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        hasDirtyEdits = false
        catalogStore.clearCache()
        proxyCache.clear()
        developedLoupeCache.removeAll()
        developedThumbnails.removeAll()
        developedThumbnailTask?.cancel()
        rollDevelopedThumbnailsTask?.cancel()
        developedLoupeImage = nil
        developedLoupeImageURL = nil
        clearLightTableFullRes()
        loupeImageCache.removeAll()
        loupeImageLRU.removeAll()
        captureDates.removeAll()
        captureISOs.removeAll()
        captureTimestamps.removeAll()
        loadedLightTableEXIFURLs.removeAll()
        compareImages.removeAll()
        cullingUndoStack.removeAll()
        exitCompareMode()
        for i in libraryItems.indices {
            libraryItems[i].flag = .unflagged
            libraryItems[i].rating = 0
            libraryItems[i].hasEdits = false
            libraryItems[i].isPrinted = false
        }
        updateStats(for: activeRollID, items: libraryItems)
        if currentActiveURL != nil {
            isSuppressingPersist = true
            params = EditParameters()
            isSuppressingPersist = false
            reprocess()
        }
    }

    // MARK: - Film Stock & Grain

    var activeStockRecipe: FilmCharacterRecipe {
        CuratedFilmCatalog.stock(for: params.filmLUT.selectedPresetID)?.characterRecipe ?? .rawDefault
    }

    private static func matchesHalation(_ a: HalationSettings, _ b: HalationSettings) -> Bool {
        if a == b { return true }
        if a.intensity < 1e-3 && b.intensity < 1e-3 { return true }
        return a.mode == b.mode
            && abs(a.intensity - b.intensity) < 1e-3
            && abs(a.threshold - b.threshold) < 1e-3
            && abs(a.radius - b.radius) < 1e-3
    }

    private static func matchesGrain(_ a: FilmGrainSettings, _ b: FilmGrainSettings) -> Bool {
        if a == b { return true }
        if a.profile == .none && b.profile == .none { return true }
        return a.profile == b.profile
            && abs(a.intensity - b.intensity) < 1e-3
            && abs(a.size - b.size) < 1e-3
            && abs(a.roughness - b.roughness) < 1e-3
            && abs(a.chromaAmount - b.chromaAmount) < 1e-3
    }

    var hasModifiedStockRecipe: Bool {
        let selectedStock = CuratedFilmCatalog.stock(for: params.filmLUT.selectedPresetID)
        let recipe = selectedStock?.characterRecipe ?? .rawDefault
        if let selectedStock, selectedStock.category != .blackAndWhite, abs(params.filmLUT.intensity - 1.0) > 1e-3 {
            return true
        }
        if abs(params.lensCharacter - recipe.lensCharacter) > 1e-3 { return true }
        if abs(params.vignette - recipe.vignette) > 1e-3 { return true }
        if abs(params.sharpness - recipe.sharpness) > 1e-3 { return true }
        if abs(params.clarity - recipe.clarity) > 1e-3 { return true }
        if abs(params.mist - recipe.mist) > 1e-3 { return true }
        if !Self.matchesHalation(params.halation, recipe.halation) { return true }
        if !Self.matchesGrain(params.grain, recipe.grain) { return true }
        return false
    }

    func resetToActiveStockRecipe() {
        let recipe = activeStockRecipe
        var next = params
        next.filmLUT.intensity = 1.0
        next.lensCharacter = recipe.lensCharacter
        next.vignette = recipe.vignette
        next.sharpness = recipe.sharpness
        next.clarity = recipe.clarity
        next.mist = recipe.mist
        next.halation = recipe.halation
        next.grain = recipe.grain
        params = next
        BlixFeedback.shared.play(.loupeClick)
    }

    static let brandDisplayOrder = ["Blix", "Kodak", "Fuji", "Ilford", "Agfa", "Polaroid", "Rollei", "Lomography"]

    /// Intra-brand 3-tier sort rank for non-Blix brands:
    /// `0` = standard unbadged color negative / color slide / color instant
    /// `1` = cinema negative (`[电影 / CINE]`)
    /// `2` = disposable (`kodakFunSaver800`, `[一次性 / FUN]`)
    /// `3` = black & white (`[黑白 / B&W]`)
    static func intraBrandSortTier(for stock: CuratedFilmStock) -> Int {
        guard stock.brand != "Blix" else { return 0 }
        if stock.category == .blackAndWhite { return 3 }
        if stock.id == "kodakFunSaver800" { return 2 }
        if stock.process == .cinemaNegative { return 1 }
        return 0
    }

    static func sortBrandStocks(_ stocks: [CuratedFilmStock]) -> [CuratedFilmStock] {
        stocks.enumerated()
            .sorted { lhs, rhs in
                let t0 = intraBrandSortTier(for: lhs.element)
                let t1 = intraBrandSortTier(for: rhs.element)
                if t0 != t1 { return t0 < t1 }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    func selectStock(_ stock: CuratedFilmStock?) {
        if stock?.id == params.filmLUT.selectedPresetID && params.filmLUT.customLUTPath == nil {
            return
        }
        let previousID = params.filmLUT.selectedPresetID
        let previousStock = CuratedFilmCatalog.stock(for: previousID)
        let nextRecipe = stock?.characterRecipe ?? .rawDefault
        let userMutedGrainOnPreviousStock = (previousStock != nil) && (params.grain.profile == .none)

        var next = params
        if let stock = stock {
            next.filmLUT.selectedPresetID = stock.id
            next.filmLUT.customLUTPath = nil
            next.filmLUT.inputSpace = .sRGB
            next.filmLUT.intensity = 1.0
        } else {
            next.filmLUT.selectedPresetID = nil
            next.filmLUT.customLUTPath = nil
            next.filmLUT.intensity = 1.0
        }

        // Strict orthogonal layering:
        // - Tone (exposure, contrast, highlights, shadows, scannerTone, fade, curves),
        //   Color (CMY / Temp-Tint, saturation, splitToning), and Crop (geometry) belong 100% to the photo.
        // - Film LUT + Optics (lensCharacter, vignette, halation, mist, clarity, sharpness, grain) belong 100% to the stock.
        next.lensCharacter = nextRecipe.lensCharacter
        next.vignette = nextRecipe.vignette
        next.halation = nextRecipe.halation
        next.mist = nextRecipe.mist
        next.clarity = nextRecipe.clarity
        next.sharpness = nextRecipe.sharpness
        if stock != nil && userMutedGrainOnPreviousStock {
            next.grain = .none
        } else {
            next.grain = nextRecipe.grain
        }

        params = next
        if previousID != params.filmLUT.selectedPresetID {
            BlixFeedback.shared.play(.filmAdvance)
        }
    }

    var groupedVisibleFilmStocks: [(brand: String, stocks: [CuratedFilmStock])] {
        let filtered = CuratedFilmCatalog.allStocks.filter { stock in
            switch filmShelfFilter {
            case .all: return true
            case .favorites: return settings.favoriteStockIDs.contains(stock.id)
            case .color: return stock.category == .color
            case .bw: return stock.category == .blackAndWhite
            }
        }
        return Self.brandDisplayOrder.compactMap { brand in
            let matching = Self.sortBrandStocks(filtered.filter { $0.brand == brand })
            return matching.isEmpty ? nil : (brand, matching)
        }
    }

    var visibleFilmStocks: [CuratedFilmStock] {
        groupedVisibleFilmStocks.flatMap(\.stocks)
    }

    func selectNextStock() {
        let list = visibleFilmStocks
        guard !list.isEmpty else { return }
        guard let currentID = params.filmLUT.selectedPresetID,
              let idx = list.firstIndex(where: { $0.id == currentID }) else {
            selectStock(list[0])
            return
        }
        let nextIdx = min(list.count - 1, idx + 1)
        if nextIdx != idx {
            selectStock(list[nextIdx])
        }
    }

    func selectPreviousStock() {
        let list = visibleFilmStocks
        guard let currentID = params.filmLUT.selectedPresetID else { return }
        guard let idx = list.firstIndex(where: { $0.id == currentID }) else {
            selectStock(nil)
            return
        }
        if idx == 0 {
            selectStock(nil)
        } else {
            selectStock(list[idx - 1])
        }
    }

    var isActiveStockBW: Bool {
        CuratedFilmCatalog.stock(for: params.filmLUT.selectedPresetID)?.category == .blackAndWhite
    }

    /// Reference defaults for the currently active grain profile, respecting stock-tailored recipes
    /// and zeroing chroma on B&W stocks so slider reset and `Custom` detection stay consistent.
    var activeGrainDefaults: FilmGrainSettings {
        let currentProfile = params.grain.profile
        guard currentProfile != .none else { return .none }
        let recipeGrain = activeStockRecipe.grain
        if currentProfile == recipeGrain.profile {
            return recipeGrain
        }
        var defaults = currentProfile.defaultSettings
        if isActiveStockBW {
            defaults.chromaAmount = 0.0
        }
        return defaults
    }

    /// True when fine-tune texture controls (`size`, `roughness`, or color `chromaAmount`) deviate from
    /// `activeGrainDefaults` (> 0.005). Adjusting `intensity` alone never marks a preset as Custom.
    var isGrainTextureCustomized: Bool {
        let grain = params.grain
        guard grain.profile != .none else { return false }
        let defaults = activeGrainDefaults
        if abs(grain.size - defaults.size) > 0.005 { return true }
        if abs(grain.roughness - defaults.roughness) > 0.005 { return true }
        if !isActiveStockBW && !grain.profile.isMonochrome && abs(grain.chromaAmount - defaults.chromaAmount) > 0.005 {
            return true
        }
        return false
    }

    func selectGrainTier(_ tier: GrainISOTier?) {
        guard let tier else {
            selectGrainProfile(.none)
            return
        }
        selectGrainProfile(tier.resolvedProfile(isBWStock: isActiveStockBW))
    }

    func selectGrainProfile(_ profile: GrainProfile) {
        if profile == .none {
            params.grain = .none
            return
        }
        let recipeGrain = activeStockRecipe.grain
        if profile == recipeGrain.profile {
            params.grain = recipeGrain
        } else {
            var next = profile.defaultSettings
            if isActiveStockBW {
                next.chromaAmount = 0.0
            }
            params.grain = next
        }
    }

    func rotate90(clockwise: Bool) {
        if isCropping {
            let old = draftCrop
            if clockwise {
                draftCrop = CGRect(
                    x: max(0, min(1, 1.0 - old.origin.y - old.height)),
                    y: max(0, min(1, old.origin.x)),
                    width: old.height,
                    height: old.width
                )
            } else {
                draftCrop = CGRect(
                    x: max(0, min(1, old.origin.y)),
                    y: max(0, min(1, 1.0 - old.origin.x - old.width)),
                    width: old.height,
                    height: old.width
                )
            }
        }
        var next = params
        next.geometry.rotate90(clockwise: clockwise)
        params = next
        BlixFeedback.shared.play(.stampMark)
    }

    // MARK: - Single & Batch JPEG Export

    func exportJPEG(
        spec: JPEGExportSpec,
        to destinationURL: URL,
        deferMarkPrinted: Bool = false,
        completion: @escaping (Result<(URL, BlindDevelopRecipe?), Error>) -> Void
    ) {
        guard let engine = renderEngine, let meta = metadata else { return }
        let currentParams = params
        let currentLUT = activeLUT
        let currentPhysics = settings.grainPhysics
        // Each One-of-One print draws its own independent camera leak profile from its unique edition seed
        let selectedProcess = CuratedFilmCatalog.stock(for: currentParams.filmLUT.selectedPresetID)?.process ?? .colorNegative
        let recipe: BlindDevelopRecipe? = spec.oneOfOnePrint
            ? BlindDevelopRecipe.generate(editionNumber: settings.nextPrintEditionNumber(), roll: nil, process: selectedProcess)
            : nil

        isExporting = true
        exportProgress = 0

        Task.detached(priority: .userInitiated) { [exporter] in
            do {
                let writtenURL = try exporter.export(
                    rawURL: meta.fileURL,
                    metadata: meta,
                    params: currentParams,
                    lut: currentLUT,
                    spec: spec,
                    renderEngine: engine,
                    destinationURL: destinationURL,
                    blindRecipe: recipe,
                    grainPhysics: currentPhysics
                )
                await MainActor.run {
                    if !deferMarkPrinted {
                        self.markPrinted([meta.fileURL])
                    }
                    self.exportProgress = 1.0
                    self.isExporting = false
                    completion(.success((writtenURL, recipe)))
                }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.errorMessage = error.localizedDescription
                    completion(.failure(error))
                }
            }
        }
    }

    func markPhotoPrinted(_ url: URL) {
        markPrinted([url])
    }

    private func markPrinted(_ urls: [URL]) {
        for url in urls {
            catalogStore.update(url: url, isPrinted: true)
            if let idx = libraryItems.firstIndex(where: { $0.url == url }) {
                libraryItems[idx].isPrinted = true
            }
        }
        catalogStore.save()
    }
}
