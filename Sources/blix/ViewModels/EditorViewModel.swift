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

/// Intent behind a single-frame switch so Light Table (crossfade under constant light / Ratchet /
/// Tweezers / Fast Culling directional exit) and Darkroom (Enlarger Lamp) render the right physical transition.
enum FrameSwitchKind: Equatable {
    case step(direction: Int)           // ← (-1) or → (+1) single step (crossfade under constant light)
    case rapid(direction: Int)          // interval < 120ms or key repeat (Ratchet Degradation)
    case tweezers(sourceFrame: CGRect)  // clicked different FilmstripView thumbnail (frame in "blix-light-table-stage" coord space)
    case cullPick                       // Fast Culling P: drift UP 10pt + pickEmerald flash
    case cullReject                     // Fast Culling X: drift DOWN 10pt + safelightCrimson flash
    case instant                        // programmatic / roll / filter switch
}

struct FrameSwitchEvent: Equatable {
    let id: UUID
    let targetURL: URL
    let outgoingURL: URL?
    let kind: FrameSwitchKind
    let timestamp: CFAbsoluteTime
}

/// Brief visual confirmation banner displayed when undoing or redoing a Quick Culling / Compare action.
struct FocusCullingUndoFeedback: Equatable {
    let id: UUID
    let isRedo: Bool
    let frameCode: String?
    let operation: CullUndoOperation
}

/// Aggregated roll metadata for both Light Table sidebar canisters and Darkroom top-bar progress hub (§3.8).
struct RollMetadataSummary: Equatable, Sendable {
    let totalCount: Int
    let pickedCount: Int
    let rejectedCount: Int
    let editedPendingCount: Int
    let printedCount: Int
    let earliestCaptureDate: Date?
    let latestCaptureDate: Date?

    /// Non-rejected frames eligible for Darkroom developing & printing.
    var availableCount: Int {
        max(0, totalCount - rejectedCount)
    }

    /// Non-rejected frames with neither edits nor prints.
    var uneditedCount: Int {
        max(0, availableCount - editedPendingCount - printedCount)
    }

    /// Ratio of printed frames among available frames (`0...1`, emerald segment).
    var printedProgress: Double {
        guard availableCount > 0 else { return 0 }
        return min(1.0, max(0.0, Double(printedCount) / Double(availableCount)))
    }

    /// Ratio of edited-pending-print frames among available frames (`0...1`, warm amber segment).
    var editedPendingProgress: Double {
        guard availableCount > 0 else { return 0 }
        let raw = max(0.0, Double(editedPendingCount) / Double(availableCount))
        return min(max(0.0, 1.0 - printedProgress), raw)
    }

    /// Combined ratio of processed (printed + edited-pending-print) frames (`0...1`).
    var processedProgress: Double {
        min(1.0, printedProgress + editedPendingProgress)
    }

    /// Compact capture date span such as `"2026.09"`, `"2026.08–09"`, or `"2025.12–2026.01"`.
    var formattedDateSpan: String? {
        guard let earliest = earliestCaptureDate else { return nil }
        let latest = latestCaptureDate ?? earliest
        let start = min(earliest, latest)
        let end = max(earliest, latest)
        let cal = Calendar.current
        let c1 = cal.dateComponents([.year, .month], from: start)
        let c2 = cal.dateComponents([.year, .month], from: end)
        guard let y1 = c1.year, let m1 = c1.month, let y2 = c2.year, let m2 = c2.month else {
            return nil
        }
        if y1 == y2 && m1 == m2 {
            return String(format: "%04d.%02d", y1, m1)
        }
        if y1 == y2 {
            return String(format: "%04d.%02d–%02d", y1, m1, m2)
        }
        return String(format: "%04d.%02d–%04d.%02d", y1, m1, y2, m2)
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

private struct UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
}

private final class AtomicCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

@MainActor
final class EditorViewModel: ObservableObject {
    private var pendingExitLightTableSubmodesOnUnmount = false

    @Published var workspaceMode: WorkspaceMode = .contactSheet {
        didSet {
            if workspaceMode != oldValue {
                cancelRapidBrowseTracking()
                if workspaceMode == .contactSheet {
                    pendingExitLightTableSubmodesOnUnmount = false
                    peekShadowClipping = false
                    peekHighlightClipping = false
                    cancelDarkroomBackgroundDecodeTasks()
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
    @Published private(set) var darkroomScrubPreviewImage: NSImage? = nil
    @Published private(set) var darkroomScrubPreviewURL: URL? = nil
    @Published private(set) var darkroomScrubMetadata: RAWMetadata? = nil
    @Published var isLoading = false

    /// Live Darkroom EXIF telemetry: reflects the frame being scrubbed immediately on cold frames
    /// before the 2048px linear RAW proxy finishes decoding, then seamlessly uses settled `metadata`.
    var activeDarkroomMetadata: RAWMetadata? {
        if darkroomScrubPreviewURL != nil {
            return darkroomScrubMetadata ?? metadata
        }
        return metadata
    }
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
                finalizeContinuousEditIfNeeded()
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
                let savedPreCropGeometry = preCropGeometry
                preCropGeometry = nil
                guard !isCancelingCrop else { return }
                var next = params
                next.geometry.cropX = Float(draftCrop.origin.x)
                next.geometry.cropY = Float(draftCrop.origin.y)
                next.geometry.cropWidth = Float(draftCrop.width)
                next.geometry.cropHeight = Float(draftCrop.height)

                var beforeSnapshot = params
                if let savedPreCropGeometry {
                    beforeSnapshot.geometry = savedPreCropGeometry
                }
                if next != beforeSnapshot {
                    pushDarkroomUndoSnapshot(beforeSnapshot)
                }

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
    @Published private(set) var lastFrameSwitch: FrameSwitchEvent?
    @Published private(set) var lastFrameSwitchOutgoingImage: NSImage?
    @Published private(set) var lastFrameSwitchTweezersImage: NSImage?
    @Published private(set) var rapidBrowseSettledToken: UUID?
    @Published private(set) var isInRapidBrowse: Bool = false
    @Published var showExportSheet = false
    @Published var showSettingsSheet = false
    @Published private(set) var canUndoDarkroomEdit = false
    @Published private(set) var canRedoDarkroomEdit = false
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
    @Published var filter = LibraryFilter()
    @Published var darkroomFilter = DarkroomFilter()
    /// Temporarily pins the active Darkroom frame when an edit/print/flag/rating change causes it to stop matching
    /// `darkroomFilter`, preventing the photo under active adjustment from abruptly disappearing off screen.
    @Published private(set) var darkroomStickyActiveURL: URL? {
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
    @Published var focusCullingUndoFeedback: FocusCullingUndoFeedback?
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
    @Published private(set) var canUndoCull: Bool = false
    @Published private(set) var canRedoCull: Bool = false
    @Published private(set) var nextUndoableCullEntry: CullUndoEntry?

    // Active Rolls Workbench & Safe Reject Trash
    @Published var rolls: [FilmRoll] = []
    @Published var activeRollID: UUID?
    @Published var rollStats: [UUID: (total: Int, picked: Int, rejected: Int, editedPending: Int, printed: Int)] = [:]
    @Published private(set) var rollSummaries: [UUID: RollMetadataSummary] = [:]
    @Published var showRollsSidebar: Bool = true
    @Published var showRejectReviewSheet: Bool = false
    @Published var showShortcutsPopover: Bool = false
    @Published var isLightTableSearchPresented: Bool = false
    @Published var lightTableSearchFocusToken: Int = 0
    @Published var isSearchInputFocused: Bool = false

    var canUseLightTableSearch: Bool {
        workspaceMode == .contactSheet && !isFocusCullingMode && !isCompareMode && !libraryItems.isEmpty
    }

    var currentScopeTotalBeforeSearch: Int {
        let scopeFilter = LibraryFilter(flagFilter: filter.flagFilter, minRating: filter.minRating, searchText: "")
        return libraryItems.reduce(0) { $0 + (scopeFilter.matches($1) ? 1 : 0) }
    }

    var searchMatchesAcrossAllFramesCount: Int {
        let q = filter.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return libraryItems.count }
        let allFilter = LibraryFilter(flagFilter: .all, minRating: 0, searchText: q)
        return libraryItems.reduce(0) { $0 + (allFilter.matches($1) ? 1 : 0) }
    }

    func openLightTableSearch() {
        guard canUseLightTableSearch else { return }
        showShortcutsPopover = false
        isLightTableSearchPresented = true
        lightTableSearchFocusToken &+= 1
    }

    func closeLightTableSearch(clearQuery: Bool = true) {
        if clearQuery && !filter.searchText.isEmpty {
            filter.searchText = ""
        }
        isLightTableSearchPresented = false
        isSearchInputFocused = false
    }

    /// Standalone window bridges wired by `BlixApp` (`Window(..., id: "settings" / "about")`).
    var openSettingsHandler: (() -> Void)?
    var openAboutHandler: (() -> Void)?

    func openSettingsWindow() {
        if let handler = openSettingsHandler {
            handler()
        } else {
            NotificationCenter.default.post(name: .blixOpenSettingsWindow, object: nil)
        }
    }

    func openAboutWindow() {
        if let handler = openAboutHandler {
            handler()
        } else {
            NotificationCenter.default.post(name: .blixOpenAboutWindow, object: nil)
        }
    }

    /// Read-only preview of the next print edition number without incrementing the counter.
    var nextPrintEditionPreviewNumber: Int {
        settings.peekNextPrintEditionNumber
    }

    /// Formatted read-only preview of the next print edition stamp (e.g. `"#0071"`).
    var nextPrintEditionPreviewStamp: String {
        settings.formattedNextPrintEditionPreview
    }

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
    private var cullUndoFeedbackTask: Task<Void, Never>?
    private var loupeImageCache: [URL: NSImage] = [:]
    private var loupeImageLRU: [URL] = []
    private var developedFullResLoupeEdits: EditParameters?
    private var captureTimestamps: [URL: Date] = [:]
    private var loadedLightTableEXIFURLs: Set<URL> = []
    private var cullingUndoHistory = CullingUndoHistory()
    private var savedSidebarBeforeFocus: Bool = true
    private struct DarkroomProxyDecodeRequest {
        let url: URL
        let token: UInt64
        let savedEdits: EditParameters
    }

    private struct DarkroomFastPreviewRequest {
        let url: URL
        let token: UInt64
        let needsImage: Bool
        let needsMetadata: Bool
    }

    // Dedicated serial GCD queues — zero Swift cooperative pool threads blocked on CoreImage / RawCamera / ImageIO
    private let darkroomProxyDecodeQueue = DispatchQueue(label: "com.blix.darkroom.proxyDecode", qos: .userInitiated)
    private let darkroomFastPreviewQueue = DispatchQueue(label: "com.blix.darkroom.fastPreview", qos: .userInteractive)
    private let backgroundRAWDecodeQueue = DispatchQueue(label: "com.blix.raw.backgroundDecode", qos: .utility)

    private var developedLoupeTask: Task<Void, Never>?
    private var developedLoupeCache: [URL: (edits: EditParameters, image: NSImage)] = [:]
    private var isDarkroomProxyWorkerBusy = false
    private var pendingDarkroomProxyRequest: DarkroomProxyDecodeRequest?
    private var loadingIndicatorWorkItem: DispatchWorkItem?
    private var isDarkroomFastPreviewBusy = false
    private var pendingDarkroomFastPreviewRequest: DarkroomFastPreviewRequest?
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

    // Per-photo in-memory Darkroom Undo / Redo stacks (P0-3, never persisted to catalog.json)
    private struct PhotoUndoHistory {
        var undoStack: [EditParameters] = []
        var redoStack: [EditParameters] = []
    }
    private static let maxDarkroomUndoSteps = 50
    private var darkroomUndoHistories: [String: PhotoUndoHistory] = [:]
    private var continuousEditPhotoKey: String?
    private var continuousEditStartSnapshot: EditParameters?

    // Roll date spans & background summary scan
    private var rollDateSpans: [UUID: (earliest: Date, latest: Date)] = [:]
    private var rollSummariesTask: Task<Void, Never>?

    // Frame-switch rapid-browse timing & settle debounce (Main RunLoop DispatchWorkItem)
    private static let rapidStepThresholdSeconds: CFAbsoluteTime = 0.120
    private var lastStepTimestamp: CFAbsoluteTime = 0
    private var rapidBrowseSettleWorkItem: DispatchWorkItem?

    /// Runs any `engine.backgroundCIContext` / `engine.ciBackgroundCommandQueue` RAW decode or
    /// CGImage readback on the single serial `backgroundRAWDecodeQueue`, so:
    /// 1. Cooperative Swift concurrency threads are never blocked by synchronous CIRAWFilter / CoreImage calls.
    /// 2. `engine.backgroundCIContext` is never hit concurrently by two threads (eliminating CoreImage/RawCamera deadlocks).
    /// 3. Cancelled Tasks bail immediately before touching CoreImage.
    nonisolated private func runSerializedBackgroundRAW<T>(
        _ work: @escaping @Sendable () throws -> T
    ) async throws -> T {
        if Task.isCancelled { throw CancellationError() }
        let cancelFlag = AtomicCancelFlag()
        let queue = backgroundRAWDecodeQueue
        let boxed: UncheckedSendableBox<T> = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    if cancelFlag.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    do {
                        let value = try work()
                        continuation.resume(returning: UncheckedSendableBox(value: value))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancelFlag.cancel()
        }
        return boxed.value
    }

    var filteredItems: [FilmFrame] {
        libraryItems.filter { filter.matches($0) }
    }

    /// Strictly matched frames for the active Darkroom filter (always excludes rejected photos).
    var darkroomMatchedItems: [FilmFrame] {
        libraryItems.filter { darkroomFilter.matches($0) }
    }

    /// Frames visible in the Darkroom workspace & bottom filmstrip: always excludes rejected photos and
    /// follows `darkroomFilter` (decoupled from the Light Table filter), while keeping a temporarily pinned
    /// `darkroomStickyActiveURL` visible until the user navigates away or changes the filter.
    var darkroomItems: [FilmFrame] {
        let sticky = darkroomStickyActiveURL
        return libraryItems.filter { item in
            guard item.flag != .rejected else { return false }
            if darkroomFilter.matches(item) { return true }
            return sticky != nil && item.url == sticky
        }
    }

    /// Live processing summary for the active roll's non-rejected Darkroom frames.
    var darkroomRollBreakdown: (available: Int, unedited: Int, editedPending: Int, printed: Int, picked: Int, unflagged: Int) {
        var avail = 0
        var unedited = 0
        var editedPending = 0
        var printed = 0
        var picked = 0
        var unflagged = 0
        for item in libraryItems where item.flag != .rejected {
            avail += 1
            if item.isPrinted {
                printed += 1
            } else if item.hasEdits {
                editedPending += 1
            } else {
                unedited += 1
            }
            if item.flag == .picked {
                picked += 1
            } else if item.flag == .unflagged {
                unflagged += 1
            }
        }
        return (avail, unedited, editedPending, printed, picked, unflagged)
    }

    /// Faceted counts for the Darkroom Status selector (respecting active Pick Flag & Min Rating).
    func darkroomProcessOptionCount(_ option: DarkroomProcessFilter) -> Int {
        var probe = darkroomFilter
        probe.processFilter = option
        return libraryItems.reduce(into: 0) { acc, item in
            if probe.matches(item) { acc += 1 }
        }
    }

    /// Faceted counts for the Darkroom Pick Flag selector (respecting active Status & Min Rating).
    func darkroomFlagOptionCount(_ option: DarkroomFlagFilter) -> Int {
        var probe = darkroomFilter
        probe.flagFilter = option
        return libraryItems.reduce(into: 0) { acc, item in
            if probe.matches(item) { acc += 1 }
        }
    }

    func setDarkroomProcessFilter(_ next: DarkroomProcessFilter) {
        guard darkroomFilter.processFilter != next else { return }
        darkroomFilter.processFilter = next
        reconcileDarkroomSelectionAfterFilterChange()
    }

    func setDarkroomFlagFilter(_ next: DarkroomFlagFilter) {
        guard darkroomFilter.flagFilter != next else { return }
        darkroomFilter.flagFilter = next
        reconcileDarkroomSelectionAfterFilterChange()
    }

    func setDarkroomMinRating(_ rating: Int) {
        let clamped = max(0, min(5, rating))
        guard darkroomFilter.minRating != clamped else { return }
        darkroomFilter.minRating = clamped
        reconcileDarkroomSelectionAfterFilterChange()
    }

    func resetDarkroomFilter() {
        guard darkroomFilter.isActive || darkroomStickyActiveURL != nil else { return }
        darkroomFilter = DarkroomFilter()
        darkroomStickyActiveURL = nil
        BlixFeedback.shared.dialDetent()
    }

    private func reconcileDarkroomSelectionAfterFilterChange() {
        darkroomStickyActiveURL = nil
        BlixFeedback.shared.dialDetent()
        guard workspaceMode == .darkroom else { return }
        let matched = darkroomMatchedItems
        guard !matched.isEmpty else { return }
        if let active = currentActiveURL, matched.contains(where: { $0.url == active }) {
            return
        }
        openInDarkroomInternal(matched[0].url, emitSwitchEvent: false)
    }

    func rollProgressTooltip(for roll: FilmRoll, summary: RollMetadataSummary?) -> String {
        guard roll.isAvailable else { return settings.t(.rollOffline) }
        guard let summary else { return roll.title }
        if summary.rejectedCount > 0 {
            return String(
                format: settings.t(.rollProgressTooltipWithRejectedFmt),
                roll.title,
                summary.availableCount,
                summary.rejectedCount,
                summary.printedCount,
                summary.editedPendingCount,
                summary.uneditedCount
            )
        }
        return String(
            format: settings.t(.rollProgressTooltipFmt),
            roll.title,
            summary.availableCount,
            summary.printedCount,
            summary.editedPendingCount,
            summary.uneditedCount
        )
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
            refreshRollMetadataSummaries()
        }

        cancelDarkroomDecodeAndScrubState()
        cancelPendingFullResWork(clearTextures: false)
        proxyCache.clear()
        clearCullUndoHistory()
        darkroomFilter = DarkroomFilter()
        darkroomStickyActiveURL = nil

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
        guard libraryItems.isEmpty, !rolls.isEmpty else {
            if !rolls.isEmpty {
                refreshRollMetadataSummaries()
            }
            return
        }
        if let targetID = activeRollID, rolls.contains(where: { $0.id == targetID }) {
            selectRoll(targetID)
        } else if let first = rolls.first {
            selectRoll(first.id)
        }
        refreshRollMetadataSummaries()
    }

    func selectRoll(_ id: UUID) {
        guard let roll = rolls.first(where: { $0.id == id }) else { return }
        cancelRapidBrowseTracking()
        flushPendingSaveIfNeeded()
        cancelDarkroomDecodeAndScrubState()
        cancelPendingFullResWork(clearTextures: false)
        proxyCache.clear()
        clearCullUndoHistory()
        darkroomFilter = DarkroomFilter()
        darkroomStickyActiveURL = nil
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
        refreshRollMetadataSummaries()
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
        cancelRapidBrowseTracking()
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
                let key = u.standardizedFileURL.path
                darkroomUndoHistories.removeValue(forKey: key)
            }
            clearCullUndoHistory()
        } else if let roll = rolls.first(where: { $0.id == id }), roll.isAvailable {
            let urls = LibraryScanner.scan(urls: [roll.folderURL], recursive: false)
            catalogStore.removeRecords(for: urls)
            proxyCache.remove(urls: urls)
            for u in urls {
                let key = u.standardizedFileURL.path
                darkroomUndoHistories.removeValue(forKey: key)
            }
        }
        rollStats.removeValue(forKey: id)
        rollDateSpans.removeValue(forKey: id)
        rollSummaries.removeValue(forKey: id)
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
            cancelDarkroomDecodeAndScrubState()
            clearContinuousEditTracking()
            currentActiveURL = nil
            syncDarkroomUndoAvailability()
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
        var p = 0, r = 0, editedPending = 0, printed = 0
        var earliest: Date? = rollDateSpans[id]?.earliest
        var latest: Date? = rollDateSpans[id]?.latest
        for item in items {
            if item.flag == .picked { p += 1 }
            else if item.flag == .rejected { r += 1 }
            if item.flag != .rejected {
                if item.isPrinted {
                    printed += 1
                } else if item.hasEdits {
                    editedPending += 1
                }
            }
            if let ts = captureTimestamps[item.url] {
                if let e = earliest {
                    if ts < e { earliest = ts }
                } else {
                    earliest = ts
                }
                if let l = latest {
                    if ts > l { latest = ts }
                } else {
                    latest = ts
                }
            }
        }
        if let e = earliest, let l = latest {
            rollDateSpans[id] = (e, l)
        }
        rollStats[id] = (items.count, p, r, editedPending, printed)
        rollSummaries[id] = RollMetadataSummary(
            totalCount: items.count,
            pickedCount: p,
            rejectedCount: r,
            editedPendingCount: editedPending,
            printedCount: printed,
            earliestCaptureDate: earliest,
            latestCaptureDate: latest
        )
    }

    private func updateActiveRollDateSpan(with timestamp: Date, for url: URL) {
        guard let id = activeRollID,
              libraryItems.contains(where: { $0.url == url }) else {
            return
        }
        let nextEarliest: Date
        let nextLatest: Date
        if let existing = rollDateSpans[id] {
            nextEarliest = min(existing.earliest, timestamp)
            nextLatest = max(existing.latest, timestamp)
            if nextEarliest == existing.earliest && nextLatest == existing.latest {
                return
            }
        } else {
            nextEarliest = timestamp
            nextLatest = timestamp
        }
        rollDateSpans[id] = (nextEarliest, nextLatest)
        let breakdown = darkroomRollBreakdown
        let stats = rollStats[id] ?? (libraryItems.count, flagCounts.picked, flagCounts.rejected, breakdown.editedPending, breakdown.printed)
        rollSummaries[id] = RollMetadataSummary(
            totalCount: stats.total,
            pickedCount: stats.picked,
            rejectedCount: stats.rejected,
            editedPendingCount: stats.editedPending,
            printedCount: stats.printed,
            earliestCaptureDate: nextEarliest,
            latestCaptureDate: nextLatest
        )
    }

    /// Returns cached sidebar metadata summary for `rollID` (frame count, picked/rejected/processing counts, capture date span).
    func rollSummary(for rollID: UUID) -> RollMetadataSummary? {
        if let summary = rollSummaries[rollID] {
            return summary
        }
        if let stats = rollStats[rollID] {
            let span = rollDateSpans[rollID]
            return RollMetadataSummary(
                totalCount: stats.total,
                pickedCount: stats.picked,
                rejectedCount: stats.rejected,
                editedPendingCount: stats.editedPending,
                printedCount: stats.printed,
                earliestCaptureDate: span?.earliest,
                latestCaptureDate: span?.latest
            )
        }
        return nil
    }

    /// Localized roll subtitle (e.g. `"291 张 · 14 精选 · 2026.09"` / `"291 frames · 14 picked · 2026.09"`)
    /// without ever duplicating the roll title (§3.8).
    func rollSubtitle(for roll: FilmRoll) -> String {
        guard roll.isAvailable else {
            return settings.t(.rollOffline)
        }
        if let summary = rollSummary(for: roll.id) {
            var parts: [String] = [settings.formatFrameCount(summary.totalCount)]
            if summary.pickedCount > 0 {
                parts.append(settings.formatPickedCount(summary.pickedCount))
            }
            if let span = summary.formattedDateSpan {
                parts.append(span)
            }
            return parts.joined(separator: " · ")
        }
        let comps = Calendar.current.dateComponents([.year, .month], from: roll.addedAt)
        if let y = comps.year, let m = comps.month {
            return String(format: "%04d.%02d", y, m)
        }
        return ""
    }

    /// Lightweight background scan populating `rollSummaries` and `rollStats` (including capture date span)
    /// for both active and inactive rolls in the sidebar without blocking the main thread.
    func refreshRollMetadataSummaries() {
        rollSummariesTask?.cancel()
        let currentRolls = rolls
        guard !currentRolls.isEmpty else { return }

        let loader = rawLoader
        let store = catalogStore
        rollSummariesTask = Task.detached(priority: .utility) {
            for roll in currentRolls {
                if Task.isCancelled { return }
                guard roll.isAvailable else { continue }

                let scanned = LibraryScanner.scan(urls: [roll.folderURL], recursive: false)
                if Task.isCancelled { return }

                var picked = 0
                var rejected = 0
                var editedPending = 0
                var printed = 0
                for url in scanned {
                    let rec = store.record(for: url)
                    if rec.flag == .picked { picked += 1 }
                    else if rec.flag == .rejected { rejected += 1 }
                    if rec.flag != .rejected {
                        if rec.isPrinted {
                            printed += 1
                        } else if rec.hasEdits {
                            editedPending += 1
                        }
                    }
                }

                // Sample up to 24 evenly spaced frames (always including first & last) for fast date span discovery.
                var earliest: Date?
                var latest: Date?
                let count = scanned.count
                if count > 0 {
                    let maxSamples = 24
                    let indices: [Int]
                    if count <= maxSamples {
                        indices = Array(0..<count)
                    } else {
                        var sampled: [Int] = []
                        sampled.reserveCapacity(maxSamples)
                        for s in 0..<maxSamples {
                            let idx = Int((Double(s) * Double(count - 1) / Double(maxSamples - 1)).rounded())
                            if sampled.last != idx {
                                sampled.append(idx)
                            }
                        }
                        indices = sampled
                    }

                    for idx in indices {
                        if Task.isCancelled { return }
                        let url = scanned[idx]
                        let ts: Date? = loader.loadCaptureTimestamp(from: url) ?? {
                            let vals = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
                            return vals?.creationDate ?? vals?.contentModificationDate
                        }()
                        if let ts {
                            if let e = earliest {
                                if ts < e { earliest = ts }
                            } else {
                                earliest = ts
                            }
                            if let l = latest {
                                if ts > l { latest = ts }
                            } else {
                                latest = ts
                            }
                        }
                    }
                }

                if Task.isCancelled { return }
                let rollID = roll.id
                let totalCount = count
                let pickedCount = picked
                let rejectedCount = rejected
                let editedPendingCount = editedPending
                let printedCount = printed
                let foundEarliest = earliest
                let foundLatest = latest

                await MainActor.run {
                    guard self.rolls.contains(where: { $0.id == rollID }) else { return }
                    let mergedEarliest: Date?
                    let mergedLatest: Date?
                    if let existing = self.rollDateSpans[rollID] {
                        mergedEarliest = foundEarliest.map { min(existing.earliest, $0) } ?? existing.earliest
                        mergedLatest = foundLatest.map { max(existing.latest, $0) } ?? existing.latest
                    } else {
                        mergedEarliest = foundEarliest
                        mergedLatest = foundLatest
                    }
                    if let e = mergedEarliest, let l = mergedLatest {
                        self.rollDateSpans[rollID] = (e, l)
                    }

                    if self.activeRollID == rollID {
                        let live = self.flagCounts
                        let breakdown = self.darkroomRollBreakdown
                        self.rollStats[rollID] = (live.all, live.picked, live.rejected, breakdown.editedPending, breakdown.printed)
                        self.rollSummaries[rollID] = RollMetadataSummary(
                            totalCount: live.all,
                            pickedCount: live.picked,
                            rejectedCount: live.rejected,
                            editedPendingCount: breakdown.editedPending,
                            printedCount: breakdown.printed,
                            earliestCaptureDate: mergedEarliest,
                            latestCaptureDate: mergedLatest
                        )
                    } else {
                        self.rollStats[rollID] = (totalCount, pickedCount, rejectedCount, editedPendingCount, printedCount)
                        self.rollSummaries[rollID] = RollMetadataSummary(
                            totalCount: totalCount,
                            pickedCount: pickedCount,
                            rejectedCount: rejectedCount,
                            editedPendingCount: editedPendingCount,
                            printedCount: printedCount,
                            earliestCaptureDate: mergedEarliest,
                            latestCaptureDate: mergedLatest
                        )
                    }
                }
            }
        }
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
            cullingUndoHistory.prune(removing: trashedSet)
            syncCullUndoAvailability()
            libraryItems.removeAll { trashedSet.contains($0.url) }
            for u in trashedURLs {
                thumbnails.removeValue(forKey: u)
                developedThumbnails.removeValue(forKey: u)
                captureDates.removeValue(forKey: u)
                captureISOs.removeValue(forKey: u)
                captureTimestamps.removeValue(forKey: u)
                loadedLightTableEXIFURLs.remove(u)
                let key = u.standardizedFileURL.path
                darkroomUndoHistories.removeValue(forKey: key)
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
                cancelDarkroomDecodeAndScrubState()
                clearContinuousEditTracking()
                currentActiveURL = nil
                syncDarkroomUndoAvailability()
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
        rollDevelopedThumbnailsTask = Task.detached(priority: .utility) { [weak self] in
            for job in jobs {
                if Task.isCancelled { return }
                guard let self else { return }
                while await MainActor.run(body: { self.workspaceMode == .darkroom && (self.isInRapidBrowse || self.isDecodingProxy) }) {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if Task.isCancelled { return }
                }
                do {
                    let sourceTex: MTLTexture
                    if let cached = cache.getProxy(for: job.url) {
                        sourceTex = cached.texture
                    } else {
                        sourceTex = try await self.runSerializedBackgroundRAW {
                            try loader.decodeToLinearTexture(
                                url: job.url,
                                maxLongEdge: 512,
                                device: engine.device,
                                ciContext: engine.backgroundCIContext,
                                commandQueue: engine.ciBackgroundCommandQueue
                            )
                        }
                    }
                    if Task.isCancelled { return }
                    let sourceBox = UncheckedSendableBox(value: sourceTex)
                    guard let cgImage = try await self.runSerializedBackgroundRAW({
                        Self.renderThumbnailCGImage(
                            engine: engine,
                            source: sourceBox.value,
                            params: job.edits,
                            lut: job.lut,
                            grainPhysics: physics,
                            grainSeed: RenderEngine.grainSeed(for: job.url)
                        )
                    }) else { continue }
                    if Task.isCancelled { return }
                    let imgSize = NSSize(width: cgImage.width, height: cgImage.height)
                    await MainActor.run {
                        guard self.catalogStore.record(for: job.url).edits == job.edits else { return }
                        self.developedThumbnails[job.url] = NSImage(cgImage: cgImage, size: imgSize)
                    }
                } catch {
                    if error is CancellationError || Task.isCancelled { return }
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
        let sourceBox = UncheckedSendableBox(value: source)

        let task = Task.detached(priority: .utility) { [weak self] in
            if !immediate {
                try? await Task.sleep(nanoseconds: 380_000_000)
                if Task.isCancelled { return }
            }
            guard let self else { return }
            guard let cgImage = try? await self.runSerializedBackgroundRAW({
                Self.renderThumbnailCGImage(
                    engine: engine,
                    source: sourceBox.value,
                    params: snapshotParams,
                    lut: snapshotLUT,
                    grainPhysics: snapshotPhysics,
                    grainSeed: grainSeed
                )
            }) else { return }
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

    nonisolated private static let lightTableDisplayPreviewMaxPx = 2560
    private static let maxLoupeCacheCount = 18

    private func cacheLoupeImage(_ image: NSImage, for url: URL) {
        loupeImageCache[url] = image
        loupeImageLRU.removeAll { $0 == url }
        loupeImageLRU.append(url)
        while loupeImageLRU.count > Self.maxLoupeCacheCount {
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
            updateActiveRollDateSpan(with: ts, for: url)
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

    func loadLoupePreview(
        for url: URL,
        hqExtraDelayNs: UInt64 = 0,
        deferHQForRapidBrowse: Bool = false,
        hqCommitNotBefore: CFAbsoluteTime? = nil,
        preloadImmediately: Bool = false,
        cachedList: [FilmFrame]? = nil
    ) {
        loupePreviewTask?.cancel()
        if fullResLoupeImageURL != url {
            if fullResLoupeImage != nil { fullResLoupeImage = nil }
            if fullResLoupeImageURL != nil { fullResLoupeImageURL = nil }
        }
        if developedFullResLoupeURL != url {
            if developedFullResLoupeImage != nil { developedFullResLoupeImage = nil }
            if developedFullResLoupeURL != nil { developedFullResLoupeURL = nil }
            developedFullResLoupeEdits = nil
        }

        // Instant hit from 2560px LRU prefetch cache (0.0ms RAM hit, zero spinner)
        if let cached = loupeImageCache[url] {
            if loupeImage !== cached { loupeImage = cached }
            if loupeImageURL != url { loupeImageURL = url }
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
            prefetchLoupePreviews(around: url, cachedList: cachedList)
            loadDevelopedLoupeIfNeeded(for: url, immediate: preloadImmediately)
            if deferHQForRapidBrowse {
                loupeFullResTask?.cancel()
                loupeFullResTask = nil
                if isUpgradingLightTableHQ { isUpgradingLightTableHQ = false }
            } else {
                scheduleLightTableFullResUpgrade(
                    for: url,
                    immediate: isOpticalLoupeActive,
                    extraDelayNs: hqExtraDelayNs,
                    commitNotBefore: hqCommitNotBefore,
                    preloadImmediately: preloadImmediately || isOpticalLoupeActive
                )
            }
            return
        }

        if loupeImageURL != url {
            if loupeImage != nil { loupeImage = nil }
            if loupeImageURL != nil { loupeImageURL = nil }
        }

        let loader = rawLoader
        let needsEXIF = !loadedLightTableEXIFURLs.contains(url)
        let shouldDebouncePreview = deferHQForRapidBrowse && !preloadImmediately
        loupePreviewTask = Task.detached(priority: .userInitiated) {
            // Only debounce 2560px preview decode during rapid hold-key repeats; single steps & clicks start at t = 0ms
            if shouldDebouncePreview {
                try? await Task.sleep(nanoseconds: 20_000_000)
                if Task.isCancelled { return }
            }

            let cgImg = loader.loadThumbnail(from: url, maxPixelSize: Self.lightTableDisplayPreviewMaxPx)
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
        loadDevelopedLoupeIfNeeded(for: url, immediate: preloadImmediately)
        if deferHQForRapidBrowse {
            loupeFullResTask?.cancel()
            loupeFullResTask = nil
            if isUpgradingLightTableHQ { isUpgradingLightTableHQ = false }
        } else {
            scheduleLightTableFullResUpgrade(
                for: url,
                immediate: isOpticalLoupeActive,
                extraDelayNs: hqExtraDelayNs,
                commitNotBefore: hqCommitNotBefore,
                preloadImmediately: preloadImmediately || isOpticalLoupeActive
            )
        }
    }

    /// Background full-resolution HQ upgrade for the active Light Table frame (both Original RAW
    /// and Developed edits). Debounces 45MP decoding (`180ms` Original / `220ms` Developed) when
    /// Optical Loupe is OFF so rapid single taps never decode skipped frames, while preloading
    /// immediately (`0ms`) when Optical Loupe is ON or during `.tweezers` flight.
    func scheduleLightTableFullResUpgrade(
        for url: URL,
        immediate: Bool = false,
        extraDelayNs: UInt64 = 0,
        commitNotBefore: CFAbsoluteTime? = nil,
        preloadImmediately: Bool = false
    ) {
        loupeFullResTask?.cancel()
        loupeFullResTask = nil

        guard workspaceMode == .contactSheet,
              (isLoupeMode || isFocusCullingMode),
              !isCompareMode else {
            if isUpgradingLightTableHQ { isUpgradingLightTableHQ = false }
            return
        }

        if isInRapidBrowse && !immediate {
            if isUpgradingLightTableHQ { isUpgradingLightTableHQ = false }
            return
        }

        let edits = catalogStore.record(for: url).edits
        let wantDeveloped = isLightTableShowDeveloped && edits != EditParameters()

        if wantDeveloped {
            if developedFullResLoupeURL == url,
               developedFullResLoupeEdits == edits,
               developedFullResLoupeImage != nil {
                if isUpgradingLightTableHQ { isUpgradingLightTableHQ = false }
                return
            }
            guard let engine = renderEngine else {
                if isUpgradingLightTableHQ { isUpgradingLightTableHQ = false }
                return
            }
            let lut = resolveLUT(for: edits.filmLUT)
            let grainPhysics = settings.grainPhysics
            let loader = rawLoader
            let reusableFullTex: MTLTexture? = (currentActiveURL == url) ? fullResTexture : nil
            let preDecodeNs: UInt64 = {
                if preloadImmediately { return 0 }
                if immediate { return 30_000_000 }
                return max(220_000_000, extraDelayNs)
            }()

            loupeFullResTask = Task.detached(priority: .utility) {
                if preDecodeNs > 0 {
                    try? await Task.sleep(nanoseconds: preDecodeNs)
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
                    let hasFastOnScreen = (self.developedLoupeImageURL == url && self.developedLoupeImage != nil)
                        || (self.loupeImageURL == url && self.loupeImage != nil)
                    let needsSpinner = self.isOpticalLoupeActive || self.lightTableZoomScale > 1.01 || !hasFastOnScreen
                    if needsSpinner && !self.isUpgradingLightTableHQ {
                        self.isUpgradingLightTableHQ = true
                    }
                    return true
                }
                guard stillValid else { return }

                do {
                    let fullTex: MTLTexture
                    if let reused = reusableFullTex {
                        fullTex = reused
                    } else {
                        fullTex = try await self.runSerializedBackgroundRAW {
                            try loader.decodeToLinearTexture(
                                url: url,
                                maxLongEdge: nil,
                                device: engine.device,
                                ciContext: engine.backgroundCIContext,
                                commandQueue: engine.ciBackgroundCommandQueue
                            )
                        }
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

                    let renderedBox = UncheckedSendableBox(value: renderedTex)
                    guard let cgImage = try await self.runSerializedBackgroundRAW({ () -> CGImage? in
                        let tex = renderedBox.value
                        guard let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
                              let extSRGB = CGColorSpace(name: CGColorSpace.extendedSRGB),
                              var ciImage = CIImage(mtlTexture: tex, options: [.colorSpace: extSRGB]) else {
                            return nil
                        }
                        let w = CGFloat(tex.width)
                        let h = CGFloat(tex.height)
                        ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -h))
                        return engine.backgroundCIContext.createCGImage(
                            ciImage,
                            from: CGRect(x: 0, y: 0, width: w, height: h),
                            format: .RGBA8,
                            colorSpace: srgbSpace
                        )
                    }) else {
                        await MainActor.run {
                            if self.selectedItemURL == url && self.isUpgradingLightTableHQ {
                                self.isUpgradingLightTableHQ = false
                            }
                        }
                        return
                    }
                    if Task.isCancelled { return }

                    if let deadline = commitNotBefore {
                        let remaining = deadline - CFAbsoluteTimeGetCurrent()
                        if remaining > 0.001 {
                            let ns = UInt64(min(remaining, 2.0) * 1_000_000_000)
                            try? await Task.sleep(nanoseconds: ns)
                            if Task.isCancelled { return }
                        }
                    }

                    let size = NSSize(width: cgImage.width, height: cgImage.height)
                    await MainActor.run {
                        guard self.selectedItemURL == url else { return }
                        if self.isLightTableShowDeveloped && self.catalogStore.record(for: url).edits == edits {
                            self.developedFullResLoupeImage = NSImage(cgImage: cgImage, size: size)
                            self.developedFullResLoupeURL = url
                            self.developedFullResLoupeEdits = edits
                        }
                        if self.isUpgradingLightTableHQ {
                            self.isUpgradingLightTableHQ = false
                        }
                    }
                } catch {
                    await MainActor.run {
                        if self.selectedItemURL == url && self.isUpgradingLightTableHQ {
                            self.isUpgradingLightTableHQ = false
                        }
                    }
                }
            }
        } else {
            if fullResLoupeImageURL == url && fullResLoupeImage != nil {
                if isUpgradingLightTableHQ { isUpgradingLightTableHQ = false }
                return
            }
            let loader = rawLoader
            let preDecodeNs: UInt64 = {
                if preloadImmediately || immediate { return 0 }
                return max(180_000_000, extraDelayNs)
            }()
            loupeFullResTask = Task.detached(priority: .utility) {
                if preDecodeNs > 0 {
                    try? await Task.sleep(nanoseconds: preDecodeNs)
                }
                if Task.isCancelled { return }

                let stillValid = await MainActor.run { () -> Bool in
                    guard self.workspaceMode == .contactSheet,
                          (self.isLoupeMode || self.isFocusCullingMode),
                          !self.isCompareMode,
                          self.selectedItemURL == url else {
                        return false
                    }
                    let hasFastOnScreen = (self.loupeImageURL == url && self.loupeImage != nil)
                    let needsSpinner = self.isOpticalLoupeActive || self.lightTableZoomScale > 1.01 || !hasFastOnScreen
                    if needsSpinner && !self.isUpgradingLightTableHQ {
                        self.isUpgradingLightTableHQ = true
                    }
                    return true
                }
                guard stillValid else { return }

                let cgImg = loader.loadFullResPreview(from: url, maxPixelSize: RenderEngine.maxTextureDimension)
                if Task.isCancelled { return }

                if let deadline = commitNotBefore {
                    let remaining = deadline - CFAbsoluteTimeGetCurrent()
                    if remaining > 0.001 {
                        let ns = UInt64(min(remaining, 2.0) * 1_000_000_000)
                        try? await Task.sleep(nanoseconds: ns)
                        if Task.isCancelled { return }
                    }
                }

                await MainActor.run {
                    guard self.selectedItemURL == url else { return }
                    if let cgImg {
                        self.fullResLoupeImage = NSImage(
                            cgImage: cgImg,
                            size: NSSize(width: cgImg.width, height: cgImg.height)
                        )
                        self.fullResLoupeImageURL = url
                    }
                    if self.isUpgradingLightTableHQ {
                        self.isUpgradingLightTableHQ = false
                    }
                }
            }
        }
    }

    private func prefetchLoupePreviews(around url: URL, cachedList: [FilmFrame]? = nil) {
        loupePrefetchTask?.cancel()
        let list = cachedList ?? filteredItems
        guard let idx = list.firstIndex(where: { $0.url == url }) else { return }

        // Warm ±3 neighbors prioritized along current browsing direction so stepping forward/back hits RAM in 0ms
        let offsets = navigationDirection >= 0 ? [1, 2, 3, -1, -2, -3] : [-1, -2, -3, 1, 2, 3]
        var targets: [URL] = []
        targets.reserveCapacity(6)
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
            // Brief yield so the active frame's 120fps transition and any userInitiated decode run uncontended
            try? await Task.sleep(nanoseconds: 35_000_000)
            if Task.isCancelled { return }

            for targetURL in targets {
                if Task.isCancelled { return }
                let cgImg = missingImages.contains(targetURL)
                    ? loader.loadThumbnail(from: targetURL, maxPixelSize: Self.lightTableDisplayPreviewMaxPx)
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
        clearCullUndoFeedback()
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

    private func syncCullUndoAvailability() {
        let nextCanUndo = cullingUndoHistory.canUndo
        let nextCanRedo = cullingUndoHistory.canRedo
        let nextEntry = cullingUndoHistory.peekUndo
        if canUndoCull != nextCanUndo { canUndoCull = nextCanUndo }
        if canRedoCull != nextCanRedo { canRedoCull = nextCanRedo }
        if nextUndoableCullEntry != nextEntry { nextUndoableCullEntry = nextEntry }
    }

    private func clearCullUndoHistory() {
        cullingUndoHistory.clear()
        clearCullUndoFeedback()
        syncCullUndoAvailability()
    }

    private func clearCullUndoFeedback() {
        cullUndoFeedbackTask?.cancel()
        cullUndoFeedbackTask = nil
        if focusCullingUndoFeedback != nil {
            focusCullingUndoFeedback = nil
        }
    }

    private func showCullUndoFeedback(isRedo: Bool, url: URL, operation: CullUndoOperation) {
        cullUndoFeedbackTask?.cancel()
        let code = libraryItems.first(where: { $0.url == url })?.frameCode
        let feedback = FocusCullingUndoFeedback(
            id: UUID(),
            isRedo: isRedo,
            frameCode: code,
            operation: operation
        )
        focusCullingUndoFeedback = feedback
        let feedbackID = feedback.id
        cullUndoFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 950_000_000)
            guard let self, !Task.isCancelled, self.focusCullingUndoFeedback?.id == feedbackID else { return }
            withAnimation(.easeOut(duration: 0.16)) {
                self.focusCullingUndoFeedback = nil
            }
            self.cullUndoFeedbackTask = nil
        }
    }

    private func applyFlagSilently(_ flag: PickFlag, for url: URL) {
        catalogStore.update(url: url, flag: flag)
        catalogStore.save()
        if let idx = libraryItems.firstIndex(where: { $0.url == url }) {
            libraryItems[idx].flag = flag
        }
        updateStats(for: activeRollID, items: libraryItems)
    }

    private func applyRatingSilently(_ rating: Int, for url: URL) {
        let clamped = max(0, min(5, rating))
        catalogStore.update(url: url, rating: clamped)
        catalogStore.save()
        if let idx = libraryItems.firstIndex(where: { $0.url == url }) {
            libraryItems[idx].rating = clamped
        }
    }

    private func navigateForCullHistory(to targetURL: URL, direction: Int) {
        cancelRapidBrowseTracking()
        let oldURL = selectedItemURL
        let now = CFAbsoluteTimeGetCurrent()
        if let oldURL, oldURL != targetURL {
            navigationDirection = direction
            frameTransitionToken &+= 1
            lastFrameSwitchOutgoingImage = fastCachedPreviewImage(for: oldURL)
            lastFrameSwitchTweezersImage = nil
            lastFrameSwitch = FrameSwitchEvent(
                id: UUID(),
                targetURL: targetURL,
                outgoingURL: oldURL,
                kind: .step(direction: direction),
                timestamp: now
            )
            selectedItemURL = targetURL
            BlixFeedback.shared.projectorAdvance()
            if workspaceMode == .contactSheet && (isLoupeMode || isFocusCullingMode) {
                loadLoupePreview(
                    for: targetURL,
                    deferHQForRapidBrowse: false,
                    hqCommitNotBefore: now + BlixMotion.projectorTotalDuration,
                    preloadImmediately: isOpticalLoupeActive
                )
            }
        } else {
            selectedItemURL = targetURL
            BlixFeedback.shared.play(.filmAdvance)
            if workspaceMode == .contactSheet && (isLoupeMode || isFocusCullingMode) && loupeImageURL != targetURL {
                loadLoupePreview(for: targetURL)
            }
        }
    }

    func setCullFlagAndAdvance(_ flag: PickFlag) {
        cullCurrentPhoto(as: flag)
    }

    func cullCurrentPhoto(as flag: PickFlag) {
        guard !isCullingSummaryVisible, let target = selectedItemURL else { return }
        let listBefore = filteredItems
        let currentIdx = listBefore.firstIndex(where: { $0.url == target })
        let previousFlag = libraryItems.first(where: { $0.url == target })?.flag ?? .unflagged
        let willAutoAdvance = isFocusCullingMode && autoAdvanceOnFlag

        // Avoid polluting the undo stack with pure no-op taps when auto-advance is off
        if !willAutoAdvance && previousFlag == flag {
            return
        }

        clearCullUndoFeedback()
        let outgoingImage = fastCachedPreviewImage(for: target)
        setFlag(flag, for: target)

        guard willAutoAdvance else {
            cullingUndoHistory.record(
                CullUndoEntry(
                    url: target,
                    operation: .flag(previous: previousFlag, current: flag),
                    selectedURLAfter: target,
                    showedSummaryAfter: false
                )
            )
            syncCullUndoAvailability()
            return
        }

        autoAdvanceTask?.cancel()
        cancelRapidBrowseTracking()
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

        cullingUndoHistory.record(
            CullUndoEntry(
                url: target,
                operation: .flag(previous: previousFlag, current: flag),
                selectedURLAfter: nextURL ?? target,
                showedSummaryAfter: nextURL == nil
            )
        )
        syncCullUndoAvailability()

        if let next = nextURL {
            let switchKind: FrameSwitchKind
            switch flag {
            case .picked: switchKind = .cullPick
            case .rejected: switchKind = .cullReject
            case .unflagged: switchKind = .step(direction: 1)
            }
            let now = CFAbsoluteTimeGetCurrent()
            navigationDirection = 1
            frameTransitionToken &+= 1
            lastFrameSwitchOutgoingImage = outgoingImage
            lastFrameSwitchTweezersImage = nil
            lastFrameSwitch = FrameSwitchEvent(
                id: UUID(),
                targetURL: next,
                outgoingURL: target,
                kind: switchKind,
                timestamp: now
            )
            selectedItemURL = next
            BlixFeedback.shared.slideDrop()
            if workspaceMode == .contactSheet && (isLoupeMode || isFocusCullingMode) {
                loadLoupePreview(
                    for: next,
                    deferHQForRapidBrowse: false,
                    hqCommitNotBefore: now + BlixMotion.slideCrossfadeDuration,
                    preloadImmediately: isOpticalLoupeActive
                )
            }

            autoAdvanceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 160_000_000)
                guard let self, !Task.isCancelled else { return }
                self.focusCullingFeedbackFlag = nil
            }
        } else {
            autoAdvanceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 145_000_000)
                guard let self, !Task.isCancelled else { return }
                self.focusCullingFeedbackFlag = nil
                withAnimation(.easeInOut(duration: 0.22)) {
                    self.isCullingSummaryVisible = true
                }
                BlixFeedback.shared.play(.editionStamp)
            }
        }
    }

    func unflagCurrentPhotoInFocusCulling() {
        guard !isCullingSummaryVisible, !isCompareMode, let target = selectedItemURL else { return }
        let previousFlag = libraryItems.first(where: { $0.url == target })?.flag ?? .unflagged
        guard previousFlag != .unflagged else { return }
        clearCullUndoFeedback()
        cullingUndoHistory.record(
            CullUndoEntry(
                url: target,
                operation: .flag(previous: previousFlag, current: .unflagged),
                selectedURLAfter: target,
                showedSummaryAfter: false
            )
        )
        syncCullUndoAvailability()
        setFlag(.unflagged, for: target)
    }

    func setRatingInFocusCulling(_ rating: Int) {
        guard !isCullingSummaryVisible, !isCompareMode, let target = selectedItemURL else { return }
        let clamped = max(0, min(5, rating))
        let previousRating = libraryItems.first(where: { $0.url == target })?.rating ?? 0
        guard previousRating != clamped else { return }
        clearCullUndoFeedback()
        cullingUndoHistory.record(
            CullUndoEntry(
                url: target,
                operation: .rating(previous: previousRating, current: clamped),
                selectedURLAfter: target,
                showedSummaryAfter: false
            )
        )
        syncCullUndoAvailability()
        setRating(clamped, for: target)
    }

    func undoLastCull() {
        let validURLs = Set(libraryItems.map(\.url))
        guard let entry = cullingUndoHistory.popUndo(validURLs: validURLs) else {
            syncCullUndoAvailability()
            return
        }
        syncCullUndoAvailability()

        autoAdvanceTask?.cancel()
        autoAdvanceTask = nil
        focusCullingFeedbackFlag = nil
        isCullingSummaryVisible = false

        switch entry.operation {
        case .flag(let previousFlag, _):
            applyFlagSilently(previousFlag, for: entry.url)
        case .rating(let previousRating, _):
            applyRatingSilently(previousRating, for: entry.url)
        }

        if let compareSnap = entry.compareSnapshot,
           let restored = compareSnap.resolvedUndoStrip(
               targetURL: entry.url,
               currentCompareURLs: compareURLs,
               validURLs: validURLs
           ) {
            let missingURLs = restored.urls.filter { compareImages[$0] == nil }
            withAnimation(.easeInOut(duration: 0.18)) {
                compareURLs = restored.urls
                compareFocusIndex = restored.focusIndex
                selectedItemURL = restored.urls[restored.focusIndex]
            }
            if !missingURLs.isEmpty {
                loadCompareImages(for: missingURLs)
            }
            BlixFeedback.shared.play(.filmAdvance)
            showCullUndoFeedback(isRedo: false, url: entry.url, operation: entry.operation)
            return
        }

        // Keep user's current filter intact whenever the restored frame reappears in it
        if !filteredItems.contains(where: { $0.url == entry.url }) {
            switch entry.operation {
            case .flag:
                filter.flagFilter = .all
            case .rating(let prevRating, _):
                if filter.minRating > prevRating {
                    filter.minRating = 0
                }
            }
            if !filteredItems.contains(where: { $0.url == entry.url }) {
                filter.flagFilter = .all
                filter.minRating = 0
            }
        }

        navigateForCullHistory(to: entry.url, direction: -1)
        showCullUndoFeedback(isRedo: false, url: entry.url, operation: entry.operation)
    }

    func redoLastCull() {
        let validURLs = Set(libraryItems.map(\.url))
        guard let entry = cullingUndoHistory.popRedo(validURLs: validURLs) else {
            syncCullUndoAvailability()
            return
        }
        syncCullUndoAvailability()

        autoAdvanceTask?.cancel()
        autoAdvanceTask = nil
        focusCullingFeedbackFlag = nil
        isCullingSummaryVisible = false

        switch entry.operation {
        case .flag(_, let currentFlag):
            applyFlagSilently(currentFlag, for: entry.url)
        case .rating(_, let currentRating):
            applyRatingSilently(currentRating, for: entry.url)
        }

        if let compareSnap = entry.compareSnapshot,
           let updated = compareSnap.resolvedRedoStrip(
               targetURL: entry.url,
               currentCompareURLs: compareURLs,
               validURLs: validURLs
           ) {
            if updated.shouldExitCompare {
                exitCompareMode()
                if entry.showedSummaryAfter && isFocusCullingMode {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        isCullingSummaryVisible = true
                    }
                    BlixFeedback.shared.play(.editionStamp)
                } else if let nextURL = entry.selectedURLAfter,
                          filteredItems.contains(where: { $0.url == nextURL }) {
                    navigateForCullHistory(to: nextURL, direction: 1)
                } else {
                    BlixFeedback.shared.play(.filmAdvance)
                }
            } else {
                withAnimation(.easeInOut(duration: 0.18)) {
                    compareURLs = updated.urls
                    compareFocusIndex = updated.focusIndex
                    selectedItemURL = updated.urls[updated.focusIndex]
                }
                BlixFeedback.shared.play(.filmAdvance)
            }
            showCullUndoFeedback(isRedo: true, url: entry.url, operation: entry.operation)
            return
        }

        if entry.showedSummaryAfter && isFocusCullingMode {
            withAnimation(.easeInOut(duration: 0.22)) {
                isCullingSummaryVisible = true
            }
            BlixFeedback.shared.play(.editionStamp)
        } else if let nextURL = entry.selectedURLAfter,
                  nextURL != entry.url,
                  filteredItems.contains(where: { $0.url == nextURL }) {
            navigateForCullHistory(to: nextURL, direction: 1)
        } else if filteredItems.contains(where: { $0.url == entry.url }) {
            navigateForCullHistory(to: entry.url, direction: 1)
        } else {
            if let fallback = filteredItems.first?.url {
                navigateForCullHistory(to: fallback, direction: 1)
            } else {
                BlixFeedback.shared.play(.filmAdvance)
            }
        }
        showCullUndoFeedback(isRedo: true, url: entry.url, operation: entry.operation)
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
        clearCullUndoFeedback()
        let urlsBefore = compareURLs
        let removedURL = compareURLs[index]
        let prevFlag = libraryItems.first(where: { $0.url == removedURL })?.flag ?? .unflagged
        setFlag(.rejected, for: removedURL)

        var urlsAfter = urlsBefore
        urlsAfter.remove(at: index)
        let focusAfter = urlsAfter.isEmpty ? 0 : min(compareFocusIndex, urlsAfter.count - 1)
        let nextSelected = urlsAfter.isEmpty ? selectedItemURL : urlsAfter[focusAfter]

        cullingUndoHistory.record(
            CullUndoEntry(
                url: removedURL,
                operation: .flag(previous: prevFlag, current: .rejected),
                selectedURLAfter: nextSelected,
                showedSummaryAfter: false,
                compareSnapshot: CullCompareSnapshot(
                    urlsBefore: urlsBefore,
                    focusIndexBefore: index,
                    urlsAfter: urlsAfter,
                    focusIndexAfter: focusAfter,
                    exitedCompareAutomatically: urlsAfter.isEmpty
                )
            )
        )
        syncCullUndoAvailability()

        withAnimation(.easeInOut(duration: 0.18)) {
            compareURLs = urlsAfter
            compareFocusIndex = focusAfter
            if !urlsAfter.isEmpty {
                selectedItemURL = urlsAfter[focusAfter]
            }
        }
    }

    func pickInCompare(at index: Int) {
        guard index >= 0 && index < compareURLs.count else { return }
        let urlsBefore = compareURLs
        let targetURL = compareURLs[index]
        let prevFlag = libraryItems.first(where: { $0.url == targetURL })?.flag ?? .unflagged
        let willAutoExitAndAdvance = (compareURLs.count == 1 && isFocusCullingMode && autoAdvanceOnFlag)

        // Skip duplicate no-op pick when already picked and staying in compare strip
        if !willAutoExitAndAdvance && prevFlag == .picked {
            selectedItemURL = targetURL
            return
        }

        clearCullUndoFeedback()
        setFlag(.picked, for: targetURL)
        selectedItemURL = targetURL

        // If this was the sole surviving winner in Focus Culling, advance smoothly to the next unviewed photo
        if willAutoExitAndAdvance {
            let list = filteredItems
            let nextURL: URL? = {
                guard let idx = list.firstIndex(where: { $0.url == targetURL }), idx + 1 < list.count else { return nil }
                return list[idx + 1].url
            }()
            cullingUndoHistory.record(
                CullUndoEntry(
                    url: targetURL,
                    operation: .flag(previous: prevFlag, current: .picked),
                    selectedURLAfter: nextURL ?? targetURL,
                    showedSummaryAfter: nextURL == nil,
                    compareSnapshot: CullCompareSnapshot(
                        urlsBefore: urlsBefore,
                        focusIndexBefore: index,
                        urlsAfter: [],
                        focusIndexAfter: 0,
                        exitedCompareAutomatically: true
                    )
                )
            )
            syncCullUndoAvailability()
            exitCompareMode()
            if let next = nextURL {
                selectItem(next)
            } else {
                isCullingSummaryVisible = true
            }
        } else {
            cullingUndoHistory.record(
                CullUndoEntry(
                    url: targetURL,
                    operation: .flag(previous: prevFlag, current: .picked),
                    selectedURLAfter: targetURL,
                    showedSummaryAfter: false,
                    compareSnapshot: CullCompareSnapshot(
                        urlsBefore: urlsBefore,
                        focusIndexBefore: index,
                        urlsAfter: urlsBefore,
                        focusIndexAfter: index,
                        exitedCompareAutomatically: false
                    )
                )
            )
            syncCullUndoAvailability()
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
                    if let cgImg = loader.loadThumbnail(from: targetURL, maxPixelSize: Self.lightTableDisplayPreviewMaxPx) {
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

    func loadDevelopedLoupeIfNeeded(for url: URL, immediate: Bool = false) {
        developedLoupeTask?.cancel()
        guard isLightTableShowDeveloped else {
            if developedLoupeImage != nil { developedLoupeImage = nil }
            if developedLoupeImageURL != nil { developedLoupeImageURL = nil }
            if isRenderingLoupeDeveloped { isRenderingLoupeDeveloped = false }
            return
        }

        let edits = catalogStore.record(for: url).edits
        guard edits != EditParameters() else {
            if developedLoupeImage != nil { developedLoupeImage = nil }
            if developedLoupeImageURL != nil { developedLoupeImageURL = nil }
            if isRenderingLoupeDeveloped { isRenderingLoupeDeveloped = false }
            return
        }

        if let cached = developedLoupeCache[url], cached.edits == edits {
            if developedLoupeImage !== cached.image { developedLoupeImage = cached.image }
            if developedLoupeImageURL != url { developedLoupeImageURL = url }
            if isRenderingLoupeDeveloped { isRenderingLoupeDeveloped = false }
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
        let skipDelay = immediate
        developedLoupeTask = Task.detached(priority: .utility) { [weak self] in
            do {
                if !skipDelay {
                    try? await Task.sleep(nanoseconds: 35_000_000)
                    if Task.isCancelled { return }
                }
                guard let self else { return }

                let sourceTex: MTLTexture
                if let cached = cache.getProxy(for: url) {
                    sourceTex = cached.texture
                } else {
                    let meta = try (cache.getMetadata(for: url) ?? loader.loadMetadata(from: url))
                    if Task.isCancelled { return }
                    let decoded = try await self.runSerializedBackgroundRAW {
                        try loader.decodeToLinearTexture(
                            url: url,
                            maxLongEdge: 2048,
                            device: engine.device,
                            ciContext: engine.backgroundCIContext,
                            commandQueue: engine.ciBackgroundCommandQueue
                        )
                    }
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

                let renderedBox = UncheckedSendableBox(value: renderedTex)
                guard let cgImage = try await self.runSerializedBackgroundRAW({ () -> CGImage? in
                    let tex = renderedBox.value
                    guard let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
                          let extSRGB = CGColorSpace(name: CGColorSpace.extendedSRGB),
                          var ciImage = CIImage(mtlTexture: tex, options: [.colorSpace: extSRGB]) else {
                        return nil
                    }
                    let w = CGFloat(tex.width)
                    let h = CGFloat(tex.height)
                    ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -h))
                    return engine.backgroundCIContext.createCGImage(
                        ciImage,
                        from: CGRect(x: 0, y: 0, width: w, height: h),
                        format: .RGBA8,
                        colorSpace: srgbSpace
                    )
                }) else {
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
                if error is CancellationError || Task.isCancelled { return }
                await MainActor.run { [weak self] in
                    self?.isRenderingLoupeDeveloped = false
                }
            }
        }
    }

    // MARK: - Selection, Frame-Switch Intent & Culling

    /// Returns a fast, already-cached non-45MP preview image for smooth outgoing lift/exit animation
    /// (never returns 45MP `fullResLoupeImage` so SwiftUI transitions stay 120fps).
    private func fastCachedPreviewImage(for url: URL?) -> NSImage? {
        guard let url else { return nil }
        if isLightTableShowDeveloped {
            if developedLoupeImageURL == url, let img = developedLoupeImage { return img }
            if let cached = developedLoupeCache[url]?.image { return cached }
            if let devThumb = developedThumbnails[url] { return devThumb }
        }
        if loupeImageURL == url, let img = loupeImage { return img }
        if let cached = loupeImageCache[url] { return cached }
        return displayThumbnail(for: url)
    }

    private func cancelRapidBrowseTracking() {
        rapidBrowseSettleWorkItem?.cancel()
        rapidBrowseSettleWorkItem = nil
        if isInRapidBrowse {
            isInRapidBrowse = false
        }
    }

    private func armRapidBrowseSettleTimer() {
        rapidBrowseSettleWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.rapidBrowseSettleWorkItem = nil
                self.completeRapidBrowseSettle()
            }
        }
        rapidBrowseSettleWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: workItem)
    }

    private func completeRapidBrowseSettle() {
        rapidBrowseSettleWorkItem?.cancel()
        rapidBrowseSettleWorkItem = nil
        guard isInRapidBrowse else { return }
        isInRapidBrowse = false
        rapidBrowseSettledToken = UUID()
        if workspaceMode == .contactSheet && (isLoupeMode || isFocusCullingMode) {
            BlixFeedback.shared.slideDrop()
            if !isCompareMode, let url = selectedItemURL {
                scheduleLightTableFullResUpgrade(
                    for: url,
                    immediate: isOpticalLoupeActive,
                    commitNotBefore: CFAbsoluteTimeGetCurrent() + BlixMotion.projectorRapidSettleDuration,
                    preloadImmediately: isOpticalLoupeActive
                )
            }
        } else if workspaceMode == .darkroom, let url = selectedItemURL {
            if currentActiveURL != url || proxyTexture == nil {
                loadRAWIntoDarkroom(url: url)
            } else {
                if darkroomScrubPreviewURL != nil && darkroomScrubPreviewURL != url {
                    clearDarkroomScrubPreview()
                }
                if outputTexture == nil && !isPreviewRendering {
                    reprocess()
                }
                prefetchAdjacentProxies(around: url)
                ensureFullResUpToDateIfNeeded()
            }
        }
    }

    /// Called on `← / →` `keyUp`; immediately fires the closing `cueDrop` landing + `slideDrop()`
    /// if the user was in Tier 2 rapid-browse mode, cancelling the 150ms fallback settle timer.
    func endRapidBrowseIfNeeded() {
        guard isInRapidBrowse else { return }
        completeRapidBrowseSettle()
    }

    /// Unified single-step (Tier 1 crossfade under constant light / Darkroom Enlarger Lamp) and rapid-browse
    /// (Tier 2 Ratchet Degradation) frame stepper. Automatically detects rapid mode when `isKeyRepeat`,
    /// `NSApp.currentEvent?.isARepeat == true`, or inter-step interval `< 120ms`.
    func stepFrame(direction: Int, isKeyRepeat: Bool = false) {
        let step = direction >= 0 ? 1 : -1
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

        if step > 0 && idx + 1 >= list.count {
            if workspaceMode == .contactSheet && isFocusCullingMode && !isCompareMode {
                cancelRapidBrowseTracking()
                withAnimation(.easeInOut(duration: 0.22)) {
                    isCullingSummaryVisible = true
                }
                BlixFeedback.shared.play(.editionStamp)
            }
            return
        }
        if step < 0 && idx == 0 {
            return
        }

        let targetURL = list[idx + step].url
        guard targetURL != current else { return }

        let now = CFAbsoluteTimeGetCurrent()
        let currentEventIsRepeat = (NSApp.currentEvent?.type == .keyDown && NSApp.currentEvent?.isARepeat == true)
        let isRapid = isKeyRepeat || currentEventIsRepeat || (lastStepTimestamp > 0 && (now - lastStepTimestamp) < Self.rapidStepThresholdSeconds)
        lastStepTimestamp = now

        let switchKind: FrameSwitchKind
        if isRapid {
            isInRapidBrowse = true
            switchKind = .rapid(direction: step)
            armRapidBrowseSettleTimer()
            BlixFeedback.shared.filmAdvanceRatchet()
        } else {
            cancelRapidBrowseTracking()
            switchKind = .step(direction: step)
            if workspaceMode == .contactSheet && (isLoupeMode || isFocusCullingMode) {
                BlixFeedback.shared.projectorAdvance()
            } else {
                BlixFeedback.shared.play(.filmAdvance)
            }
        }

        if navigationDirection != step { navigationDirection = step }
        frameTransitionToken &+= 1
        lastFrameSwitchOutgoingImage = fastCachedPreviewImage(for: current)
        if lastFrameSwitchTweezersImage != nil { lastFrameSwitchTweezersImage = nil }
        lastFrameSwitch = FrameSwitchEvent(
            id: UUID(),
            targetURL: targetURL,
            outgoingURL: current,
            kind: switchKind,
            timestamp: now
        )

        if workspaceMode == .darkroom {
            openInDarkroomInternal(targetURL, emitSwitchEvent: false)
        } else {
            selectedItemURL = targetURL
            if isLoupeMode || isFocusCullingMode {
                loadLoupePreview(
                    for: targetURL,
                    deferHQForRapidBrowse: isRapid,
                    hqCommitNotBefore: isRapid ? nil : (now + BlixMotion.projectorTotalDuration),
                    preloadImmediately: false,
                    cachedList: list
                )
            }
        }
    }

    /// Tier 3 Filmstrip Thumbnail Tweezers Pickup (~400ms 3-phase lift -> carry arc -> place).
    /// Immediately preloads fast preview, developed preview, and background full-res HQ at `t = 0ms`,
    /// holding HQ commit until touchdown (`BlixMotion.tweezersTouchdownDelay` = 0.37s). No-ops if `url == selectedItemURL`.
    func selectPhotoWithTweezers(_ url: URL, sourceFrame: CGRect, thumbnail: NSImage?) {
        guard url != selectedItemURL else { return }
        if workspaceMode == .darkroom && isRejected(url) { return }

        cancelRapidBrowseTracking()
        let now = CFAbsoluteTimeGetCurrent()
        let outgoingURL = selectedItemURL
        let list = (workspaceMode == .darkroom) ? darkroomItems : filteredItems
        if let oldURL = outgoingURL,
           let oldIdx = list.firstIndex(where: { $0.url == oldURL }),
           let newIdx = list.firstIndex(where: { $0.url == url }) {
            navigationDirection = newIdx >= oldIdx ? 1 : -1
        }
        frameTransitionToken &+= 1
        lastFrameSwitchOutgoingImage = fastCachedPreviewImage(for: outgoingURL)
        lastFrameSwitchTweezersImage = thumbnail ?? displayThumbnail(for: url)
        lastFrameSwitch = FrameSwitchEvent(
            id: UUID(),
            targetURL: url,
            outgoingURL: outgoingURL,
            kind: .tweezers(sourceFrame: sourceFrame),
            timestamp: now
        )

        if workspaceMode == .darkroom {
            openInDarkroomInternal(url, emitSwitchEvent: false)
        } else {
            selectedItemURL = url
            if isLoupeMode || isFocusCullingMode {
                loadLoupePreview(
                    for: url,
                    deferHQForRapidBrowse: false,
                    hqCommitNotBefore: now + BlixMotion.tweezersTouchdownDelay,
                    preloadImmediately: true
                )
            }
        }
    }

    func selectItem(_ url: URL) {
        cancelRapidBrowseTracking()
        let oldURL = selectedItemURL
        if let oldURL, oldURL != url {
            let list = filteredItems
            if let oldIdx = list.firstIndex(where: { $0.url == oldURL }),
               let newIdx = list.firstIndex(where: { $0.url == url }) {
                navigationDirection = newIdx >= oldIdx ? 1 : -1
                frameTransitionToken &+= 1
            }
            lastFrameSwitchOutgoingImage = fastCachedPreviewImage(for: oldURL)
            lastFrameSwitchTweezersImage = nil
            lastFrameSwitch = FrameSwitchEvent(
                id: UUID(),
                targetURL: url,
                outgoingURL: oldURL,
                kind: .instant,
                timestamp: CFAbsoluteTimeGetCurrent()
            )
        }
        selectedItemURL = url
        if workspaceMode == .contactSheet && isLoupeMode {
            loadLoupePreview(for: url)
        }
    }

    func handlePickShortcut() {
        guard !(NSApp.keyWindow?.firstResponder is NSTextView), !showShortcutsPopover else { return }
        if workspaceMode == .contactSheet && isCompareMode {
            pickInCompare(at: compareFocusIndex)
        } else if workspaceMode == .contactSheet && isFocusCullingMode {
            guard !isCullingSummaryVisible else { return }
            cullCurrentPhoto(as: .picked)
        } else {
            setFlag(.picked)
        }
    }

    func handleRejectShortcut() {
        guard !(NSApp.keyWindow?.firstResponder is NSTextView), !showShortcutsPopover else { return }
        if workspaceMode == .contactSheet && isCompareMode {
            eliminateFromCompare(at: compareFocusIndex)
        } else if workspaceMode == .contactSheet && isFocusCullingMode {
            guard !isCullingSummaryVisible else { return }
            cullCurrentPhoto(as: .rejected)
        } else {
            setFlag(.rejected)
        }
    }

    func handleUnflagShortcut() {
        guard !(NSApp.keyWindow?.firstResponder is NSTextView), !showShortcutsPopover else { return }
        if workspaceMode == .contactSheet && isCompareMode {
            return
        }
        if workspaceMode == .contactSheet && isFocusCullingMode {
            unflagCurrentPhotoInFocusCulling()
        } else {
            setFlag(.unflagged)
        }
    }

    func handleToggleBeforeShortcut() {
        guard !(NSApp.keyWindow?.firstResponder is NSTextView), !showShortcutsPopover else { return }
        showBefore.toggle()
    }

    func handleToggleLoupeShortcut() {
        guard !(NSApp.keyWindow?.firstResponder is NSTextView), !showShortcutsPopover else { return }
        toggleOpticalLoupe()
    }

    func selectNextPhoto() {
        stepFrame(direction: 1)
    }

    func selectPreviousPhoto() {
        stepFrame(direction: -1)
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
        if workspaceMode == .darkroom && flag != .rejected && darkroomFilter.isActive && target == currentActiveURL {
            darkroomStickyActiveURL = target
        }
        if let idx = libraryItems.firstIndex(where: { $0.url == target }) {
            libraryItems[idx].flag = flag
        }
        updateStats(for: activeRollID, items: libraryItems)
        BlixFeedback.shared.play(.stampMark)

        // Dynamically remove rejected frames from the Darkroom workspace & advance smoothly
        if removingFromDarkroom && (target == currentActiveURL || target == selectedItemURL) {
            if darkroomStickyActiveURL == target {
                darkroomStickyActiveURL = nil
            }
            var remaining = darkroomItems
            if remaining.isEmpty && darkroomFilter.isActive {
                darkroomFilter = DarkroomFilter()
                remaining = darkroomItems
            }
            if !remaining.isEmpty {
                let nextIdx = min(prevDarkroomIdx ?? 0, remaining.count - 1)
                navigationDirection = (prevDarkroomIdx ?? 0) < remaining.count ? 1 : -1
                frameTransitionToken &+= 1
                openInDarkroom(remaining[nextIdx].url)
            } else {
                flushPendingSaveIfNeeded()
                cancelDarkroomDecodeAndScrubState()
                clearContinuousEditTracking()
                currentActiveURL = nil
                syncDarkroomUndoAvailability()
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
        if workspaceMode == .darkroom && darkroomFilter.isActive && target == currentActiveURL && !isRejected(target) {
            darkroomStickyActiveURL = target
        }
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
        var items = darkroomItems
        if items.isEmpty && darkroomFilter.isActive {
            darkroomFilter = DarkroomFilter()
            darkroomStickyActiveURL = nil
            items = darkroomItems
        }
        guard !items.isEmpty else { return }
        let target: URL
        if let selected = selectedItemURL, items.contains(where: { $0.url == selected }) {
            target = selected
        } else if let selected = selectedItemURL, !isRejected(selected) {
            // User explicitly selected a non-rejected frame on the Light Table that didn't match an old Darkroom filter
            darkroomFilter = DarkroomFilter()
            darkroomStickyActiveURL = nil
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

    func openInDarkroom(_ url: URL, exitLightTableSubmodes: Bool = false) {
        if exitLightTableSubmodes && workspaceMode != .darkroom {
            pendingExitLightTableSubmodesOnUnmount = true
        }
        openInDarkroomInternal(url, emitSwitchEvent: true)
    }

    /// Runs strictly after the obsidian shutter closes and Light Table unmounts,
    /// avoiding HQ badge blinks, zoom snaps, or sidebar flashes during the 60ms close.
    func cleanupAfterLeavingLightTableView() {
        guard workspaceMode != .contactSheet else { return }
        clearLightTableFullRes()
        resetLightTableZoom()
        if pendingExitLightTableSubmodesOnUnmount {
            pendingExitLightTableSubmodesOnUnmount = false
            compareLoadTask?.cancel()
            compareLoadTask = nil
            compareFullResTask?.cancel()
            compareFullResTask = nil
            compareImages.removeAll()
            compareURLs = []
            compareFocusIndex = 0
            autoAdvanceTask?.cancel()
            autoAdvanceTask = nil
            clearCullUndoFeedback()
            isCullingSummaryVisible = false
            focusCullingFeedbackFlag = nil
            if isFocusCullingMode {
                isFocusCullingMode = false
                showRollsSidebar = savedSidebarBeforeFocus
            }
        }
    }

    /// Runs strictly after the obsidian shutter closes and Darkroom unmounts.
    func cleanupAfterLeavingDarkroomView() {
        guard workspaceMode != .darkroom else { return }
        cancelDarkroomDecodeAndScrubState()
    }

    private func openInDarkroomInternal(_ url: URL, emitSwitchEvent: Bool) {
        guard !isRejected(url) else { return }
        loupePreviewTask?.cancel()
        developedLoupeTask?.cancel()
        let wasInDarkroom = (workspaceMode == .darkroom)
        if wasInDarkroom {
            clearLightTableFullRes()
        }
        if !wasInDarkroom,
           darkroomFilter.isActive,
           let item = libraryItems.first(where: { $0.url == url }),
           !darkroomFilter.matches(item) {
            // Opening a specific photo directly from Light Table resets any stale Darkroom filter
            darkroomFilter = DarkroomFilter()
            darkroomStickyActiveURL = nil
        } else if darkroomStickyActiveURL != nil && darkroomStickyActiveURL != url {
            darkroomStickyActiveURL = nil
        }
        let oldURL = selectedItemURL
        var stepDir = navigationDirection
        if let oldURL, oldURL != url {
            let list = darkroomItems
            if let oldIdx = list.firstIndex(where: { $0.url == oldURL }),
               let newIdx = list.firstIndex(where: { $0.url == url }) {
                stepDir = newIdx >= oldIdx ? 1 : -1
                navigationDirection = stepDir
                frameTransitionToken &+= 1
            }
            if emitSwitchEvent {
                cancelRapidBrowseTracking()
                lastFrameSwitchOutgoingImage = fastCachedPreviewImage(for: oldURL)
                lastFrameSwitchTweezersImage = nil
                lastFrameSwitch = FrameSwitchEvent(
                    id: UUID(),
                    targetURL: url,
                    outgoingURL: oldURL,
                    kind: wasInDarkroom ? .step(direction: stepDir) : .instant,
                    timestamp: CFAbsoluteTimeGetCurrent()
                )
            }
        }
        selectedItemURL = url
        let wasAlreadyActive = (currentActiveURL == url && proxyTexture != nil)
        workspaceMode = .darkroom
        if !wasAlreadyActive {
            loadRAWIntoDarkroom(url: url)
        } else {
            cancelDarkroomDecodeAndScrubState()
            if outputTexture == nil && !isPreviewRendering {
                reprocess()
            }
            if !isInRapidBrowse {
                prefetchAdjacentProxies(around: url)
                ensureFullResUpToDateIfNeeded()
            }
        }
    }

    private func clearDarkroomScrubPreview() {
        if darkroomScrubPreviewImage != nil { darkroomScrubPreviewImage = nil }
        if darkroomScrubPreviewURL != nil { darkroomScrubPreviewURL = nil }
        if darkroomScrubMetadata != nil { darkroomScrubMetadata = nil }
    }

    private func cancelDarkroomLoadingIndicator() {
        loadingIndicatorWorkItem?.cancel()
        loadingIndicatorWorkItem = nil
        if isLoading { isLoading = false }
    }

    private func armDarkroomLoadingIndicator(for token: UInt64, delay: TimeInterval) {
        loadingIndicatorWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.loadingIndicatorWorkItem = nil
                guard self.workspaceMode == .darkroom,
                      self.activeLoadToken == token,
                      !self.isInRapidBrowse,
                      self.isDecodingProxy else {
                    return
                }
                if !self.isLoading {
                    self.isLoading = true
                }
            }
        }
        loadingIndicatorWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func cancelDarkroomBackgroundDecodeTasks() {
        activeLoadToken &+= 1
        pendingDarkroomProxyRequest = nil
        pendingDarkroomFastPreviewRequest = nil
        prefetchProxyTask?.cancel()
        prefetchProxyTask = nil
        isDecodingProxy = false
        cancelDarkroomLoadingIndicator()
    }

    private func cancelDarkroomDecodeAndScrubState() {
        cancelDarkroomBackgroundDecodeTasks()
        clearDarkroomScrubPreview()
    }

    private func bestInMemoryDarkroomScrubImage(for url: URL, edits: EditParameters) -> NSImage? {
        if edits != EditParameters() {
            if let cached = developedLoupeCache[url], cached.edits == edits {
                return cached.image
            }
            if let devThumb = developedThumbnails[url] {
                return devThumb
            }
        }
        if let loupe = loupeImageCache[url] {
            return loupe
        }
        if let thumb = thumbnails[url] {
            return thumb
        }
        return developedThumbnails[url]
    }

    private func beginDarkroomFastScrubPreview(for url: URL, edits: EditParameters, token: UInt64) {
        let hasDevelopedPreview = (edits != EditParameters())
            && ((developedLoupeCache[url]?.edits == edits) || developedThumbnails[url] != nil)
        let inMemoryImage = bestInMemoryDarkroomScrubImage(for: url, edits: edits)
        let inMemoryMeta = proxyCache.getMetadata(for: url)
            ?? libraryItems.first(where: { $0.url == url })?.metadata

        darkroomScrubPreviewURL = url
        darkroomScrubMetadata = inMemoryMeta
        darkroomScrubPreviewImage = inMemoryImage

        let needsImage: Bool
        if hasDevelopedPreview {
            needsImage = false
        } else if let img = inMemoryImage {
            needsImage = max(img.size.width, img.size.height) < 1200
        } else {
            needsImage = true
        }
        let needsMetadata = (inMemoryMeta == nil)

        guard needsImage || needsMetadata else {
            pendingDarkroomFastPreviewRequest = nil
            return
        }

        let request = DarkroomFastPreviewRequest(
            url: url,
            token: token,
            needsImage: needsImage,
            needsMetadata: needsMetadata
        )
        if isDarkroomFastPreviewBusy {
            pendingDarkroomFastPreviewRequest = request
        } else {
            startDarkroomFastPreviewRequest(request)
        }
    }

    private func startDarkroomFastPreviewRequest(_ request: DarkroomFastPreviewRequest) {
        isDarkroomFastPreviewBusy = true
        let loader = rawLoader
        let cache = proxyCache
        darkroomFastPreviewQueue.async { [weak self] in
            var cgImage: CGImage?
            if request.needsImage {
                cgImage = loader.loadThumbnail(from: request.url, maxPixelSize: 2048)
            }
            var loadedMeta: RAWMetadata?
            if request.needsMetadata {
                if let cachedMeta = cache.getMetadata(for: request.url) {
                    loadedMeta = cachedMeta
                } else if let meta = try? loader.loadMetadata(from: request.url) {
                    cache.storeMetadata(meta, for: request.url)
                    loadedMeta = meta
                }
            }
            let imageBox = cgImage.map { UncheckedSendableBox(value: $0) }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isDarkroomFastPreviewBusy = false

                    var nsImage: NSImage?
                    if let cg = imageBox?.value {
                        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                        self.cacheLoupeImage(img, for: request.url)
                        nsImage = img
                    }
                    if let meta = loadedMeta, let iso = meta.iso, iso > 0 {
                        self.captureISOs[request.url] = iso
                    }

                    if self.workspaceMode == .darkroom,
                       self.activeLoadToken == request.token,
                       self.darkroomScrubPreviewURL == request.url {
                        if let meta = loadedMeta {
                            self.darkroomScrubMetadata = meta
                        }
                        if let img = nsImage, request.needsImage {
                            let hadPreview = (self.darkroomScrubPreviewImage != nil)
                            self.darkroomScrubPreviewImage = img
                            if !hadPreview && !self.isLoading && self.isDecodingProxy && !self.isInRapidBrowse {
                                self.armDarkroomLoadingIndicator(for: request.token, delay: 0.65)
                            }
                        }
                    }

                    self.drainPendingDarkroomFastPreviewIfNeeded()
                }
            }
        }
    }

    private func drainPendingDarkroomFastPreviewIfNeeded() {
        guard !isDarkroomFastPreviewBusy, let next = pendingDarkroomFastPreviewRequest else { return }
        pendingDarkroomFastPreviewRequest = nil
        guard workspaceMode == .darkroom,
              activeLoadToken == next.token,
              darkroomScrubPreviewURL == next.url else {
            return
        }
        startDarkroomFastPreviewRequest(next)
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

        // Finalize any in-flight continuous drag and flush dirty edits of the previous photo
        finalizeContinuousEditIfNeeded()
        flushPendingSaveIfNeeded()

        if isCropping {
            preCropGeometry = nil
            isCancelingCrop = true
            isCropping = false
            isCancelingCrop = false
        }

        pendingDarkroomProxyRequest = nil
        pendingDarkroomFastPreviewRequest = nil
        cancelDarkroomLoadingIndicator()
        prefetchProxyTask?.cancel()
        prefetchProxyTask = nil
        cancelPendingFullResWork(clearTextures: false)

        activeLoadToken &+= 1
        let loadToken = activeLoadToken
        errorMessage = nil

        let savedEdits = catalogStore.record(for: url).edits

        // Fast path: 0ms synchronous VRAM cache hit (from previous visit or neighbor prefetch)
        if let cached = proxyCache.getProxy(for: url) {
            isDecodingProxy = false
            if isInRapidBrowse || darkroomScrubPreviewImage != nil {
                if let fastImg = bestInMemoryDarkroomScrubImage(for: url, edits: savedEdits) {
                    darkroomScrubPreviewURL = url
                    darkroomScrubMetadata = cached.metadata
                    darkroomScrubPreviewImage = fastImg
                } else {
                    clearDarkroomScrubPreview()
                }
            } else {
                clearDarkroomScrubPreview()
            }
            applyLoadedDarkroomFrame(url: url, meta: cached.metadata, tex: cached.texture, savedEdits: savedEdits)
            return
        }

        cancelPendingFullResWork(clearTextures: true)
        beginDarkroomFastScrubPreview(for: url, edits: savedEdits, token: loadToken)

        // While rapidly scrubbing (holding ← / →), NEVER dispatch heavy CIRAWFilter decodes;
        // fast ImageIO previews + live EXIF carry the canvas until keyUp / 140ms settle triggers decode.
        if isInRapidBrowse {
            isDecodingProxy = false
            return
        }

        isDecodingProxy = true
        let spinnerDelay: TimeInterval = (darkroomScrubPreviewImage == nil) ? 0.14 : 0.65
        armDarkroomLoadingIndicator(for: loadToken, delay: spinnerDelay)

        let request = DarkroomProxyDecodeRequest(url: url, token: loadToken, savedEdits: savedEdits)
        if isDarkroomProxyWorkerBusy {
            pendingDarkroomProxyRequest = request
        } else {
            startDarkroomProxyDecodeRequest(request, engine: engine)
        }
    }

    private func startDarkroomProxyDecodeRequest(_ request: DarkroomProxyDecodeRequest, engine: RenderEngine) {
        isDarkroomProxyWorkerBusy = true
        let loader = rawLoader
        let cache = proxyCache
        // HANDBOOK §4: Darkroom 2048px proxy decode MUST use engine.ciContext + engine.commandQueue,
        // strictly serialized on darkroomProxyDecodeQueue (1-in-flight + 1-pending, never on Swift cooperative pool).
        darkroomProxyDecodeQueue.async { [weak self] in
            let result: Result<(RAWMetadata, UncheckedSendableBox<MTLTexture>), Error>
            do {
                let meta: RAWMetadata
                if let cachedMeta = cache.getMetadata(for: request.url) {
                    meta = cachedMeta
                } else {
                    let loadedMeta = try loader.loadMetadata(from: request.url)
                    cache.storeMetadata(loadedMeta, for: request.url)
                    meta = loadedMeta
                }
                let tex = try loader.decodeToLinearTexture(
                    url: request.url,
                    maxLongEdge: 2048,
                    device: engine.device,
                    ciContext: engine.ciContext,
                    commandQueue: engine.commandQueue
                )
                cache.insert(url: request.url, metadata: meta, texture: tex)
                result = .success((meta, UncheckedSendableBox(value: tex)))
            } catch {
                result = .failure(error)
            }

            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isDarkroomProxyWorkerBusy = false

                    if self.workspaceMode == .darkroom && self.activeLoadToken == request.token {
                        self.isDecodingProxy = false
                        self.cancelDarkroomLoadingIndicator()
                        switch result {
                        case .success(let (meta, texBox)):
                            self.applyLoadedDarkroomFrame(
                                url: request.url,
                                meta: meta,
                                tex: texBox.value,
                                savedEdits: request.savedEdits
                            )
                        case .failure(let error):
                            self.clearDarkroomScrubPreview()
                            self.isUpgradingFullRes = false
                            self.errorMessage = error.localizedDescription
                        }
                    }

                    self.drainPendingDarkroomProxyRequestIfNeeded()
                }
            }
        }
    }

    private func drainPendingDarkroomProxyRequestIfNeeded() {
        guard !isDarkroomProxyWorkerBusy, let next = pendingDarkroomProxyRequest else { return }
        pendingDarkroomProxyRequest = nil
        guard workspaceMode == .darkroom,
              activeLoadToken == next.token,
              !isInRapidBrowse,
              let engine = renderEngine else {
            return
        }
        if let cached = proxyCache.getProxy(for: next.url) {
            isDecodingProxy = false
            cancelDarkroomLoadingIndicator()
            applyLoadedDarkroomFrame(
                url: next.url,
                meta: cached.metadata,
                tex: cached.texture,
                savedEdits: next.savedEdits
            )
            return
        }
        startDarkroomProxyDecodeRequest(next, engine: engine)
    }

    private func applyLoadedDarkroomFrame(
        url: URL,
        meta: RAWMetadata,
        tex: MTLTexture,
        savedEdits: EditParameters
    ) {
        finalizeContinuousEditIfNeeded()
        isSuppressingPersist = true
        hasDirtyEdits = false
        currentActiveURL = url
        syncDarkroomUndoAvailability()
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
        if !isInRapidBrowse && savedEdits != EditParameters() && developedThumbnails[url] == nil {
            scheduleDevelopedThumbnailUpdate(immediate: false)
        }
        prefetchAdjacentProxies(around: url)
        startFullResDecode(for: url)
    }

    private func prefetchAdjacentProxies(around url: URL) {
        guard let engine = renderEngine else { return }
        prefetchProxyTask?.cancel()
        prefetchProxyTask = nil

        guard workspaceMode == .darkroom, !isInRapidBrowse, !isDecodingProxy else { return }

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
        prefetchProxyTask = Task.detached(priority: .utility) { [weak self] in
            // Let the active frame's ~6ms GPU preview complete first
            try? await Task.sleep(nanoseconds: 55_000_000)
            for targetURL in uncached {
                if Task.isCancelled { return }
                guard let self else { return }
                let canPrefetch = await MainActor.run {
                    self.workspaceMode == .darkroom
                        && !self.isInRapidBrowse
                        && !self.isDecodingProxy
                        && self.currentActiveURL == url
                }
                guard canPrefetch, !Task.isCancelled else { return }
                if cache.hasProxy(for: targetURL) { continue }
                do {
                    let meta = try (cache.getMetadata(for: targetURL) ?? loader.loadMetadata(from: targetURL))
                    if Task.isCancelled { return }
                    let tex = try await self.runSerializedBackgroundRAW {
                        try loader.decodeToLinearTexture(
                            url: targetURL,
                            maxLongEdge: 2048,
                            device: engine.device,
                            ciContext: engine.backgroundCIContext,
                            commandQueue: engine.ciBackgroundCommandQueue
                        )
                    }
                    cache.insert(url: targetURL, metadata: meta, texture: tex)
                } catch {
                    if error is CancellationError || Task.isCancelled { return }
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
        fullResDecodeTask = nil
        isFullResDecodingActive = false
        syncUpgradingFullResIndicator()

        guard workspaceMode == .darkroom, !isInRapidBrowse, !isDecodingProxy else { return }

        // Wait until the user settles on the frame before starting an uninterruptible 45MP+ RAW demosaic,
        // so `← / →` browsing never gets queued behind full-sensor CIRAWFilter & 14-level mipmap work.
        let settleNs: UInt64 = (isOpticalLoupeActive || zoomScale > 1.05) ? 160_000_000 : 420_000_000
        fullResDecodeTask = Task.detached(priority: .utility) { [rawLoader, weak self] in
            try? await Task.sleep(nanoseconds: settleNs)
            if Task.isCancelled { return }

            let stillCurrent = await MainActor.run { [weak self] () -> Bool in
                guard let self,
                      self.workspaceMode == .darkroom,
                      !self.isInRapidBrowse,
                      !self.isDecodingProxy,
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
            guard stillCurrent, let self else { return }

            do {
                let fullTex = try await self.runSerializedBackgroundRAW {
                    try rawLoader.decodeToLinearTexture(
                        url: url,
                        maxLongEdge: nil,
                        device: engine.device,
                        ciContext: engine.backgroundCIContext,
                        commandQueue: engine.ciBackgroundCommandQueue
                    )
                }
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
                if workspaceMode == .darkroom && darkroomFilter.isActive && url == currentActiveURL {
                    darkroomStickyActiveURL = url
                }
                libraryItems[idx].hasEdits = edited
                libraryItems[idx].isPrinted = false
                updateStats(for: activeRollID, items: libraryItems)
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
            let resultBox = UncheckedSendableBox(value: result)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self = self else { return }
                    self.isPreviewRendering = false
                    if self.previewGeneration == generation {
                        switch resultBox.value {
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
                            if self.darkroomScrubPreviewURL == nil || self.darkroomScrubPreviewURL == self.currentActiveURL {
                                self.clearDarkroomScrubPreview()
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
                                if self.darkroomScrubPreviewURL == nil || self.darkroomScrubPreviewURL == self.currentActiveURL {
                                    self.clearDarkroomScrubPreview()
                                }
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
    }

    // MARK: - Darkroom Undo / Redo (P0-3, In-Memory Per-Photo Snapshot Stack)

    private var currentPhotoUndoKey: String? {
        currentActiveURL?.standardizedFileURL.path
    }

    private func syncDarkroomUndoAvailability() {
        guard let key = currentPhotoUndoKey, let history = darkroomUndoHistories[key] else {
            if canUndoDarkroomEdit { canUndoDarkroomEdit = false }
            if canRedoDarkroomEdit { canRedoDarkroomEdit = false }
            return
        }
        let nextUndo = !history.undoStack.isEmpty
        let nextRedo = !history.redoStack.isEmpty
        if canUndoDarkroomEdit != nextUndo { canUndoDarkroomEdit = nextUndo }
        if canRedoDarkroomEdit != nextRedo { canRedoDarkroomEdit = nextRedo }
    }

    private func clearContinuousEditTracking() {
        continuousEditPhotoKey = nil
        continuousEditStartSnapshot = nil
    }

    private func finalizeContinuousEditIfNeeded() {
        guard let startSnapshot = continuousEditStartSnapshot,
              let startKey = continuousEditPhotoKey else {
            return
        }
        clearContinuousEditTracking()
        if !isCropping, startKey == currentPhotoUndoKey, params != startSnapshot {
            pushDarkroomUndoSnapshot(startSnapshot, forKey: startKey)
        }
    }

    private func pushDarkroomUndoSnapshot(_ snapshot: EditParameters, forKey explicitKey: String? = nil) {
        guard let key = explicitKey ?? currentPhotoUndoKey else { return }
        var history = darkroomUndoHistories[key] ?? PhotoUndoHistory()
        if history.undoStack.last != snapshot {
            history.undoStack.append(snapshot)
            if history.undoStack.count > Self.maxDarkroomUndoSteps {
                history.undoStack.removeFirst(history.undoStack.count - Self.maxDarkroomUndoSteps)
            }
        }
        history.redoStack.removeAll()
        darkroomUndoHistories[key] = history
        syncDarkroomUndoAvailability()
    }

    /// Captures a continuous slider / dial / curve gesture as a single undo step.
    /// Call with `true` when interaction starts (captures pre-drag `EditParameters` if not already dragging)
    /// and `false` when interaction ends (pushes the pre-drag snapshot if `params` changed).
    func recordContinuousEditChanged(_ isEditing: Bool) {
        guard let key = currentPhotoUndoKey else {
            if !isEditing { clearContinuousEditTracking() }
            return
        }
        // Crop mode commits its entire session atomically via `preCropGeometry` on `commitCrop()`.
        if isCropping {
            if !isEditing { clearContinuousEditTracking() }
            return
        }
        if isEditing {
            if continuousEditStartSnapshot == nil || continuousEditPhotoKey != key {
                continuousEditPhotoKey = key
                continuousEditStartSnapshot = params
            }
        } else {
            guard let startSnapshot = continuousEditStartSnapshot,
                  let startKey = continuousEditPhotoKey else {
                return
            }
            clearContinuousEditTracking()
            if startKey == key && params != startSnapshot {
                pushDarkroomUndoSnapshot(startSnapshot, forKey: key)
            }
        }
    }

    /// Pushes the active photo's current `EditParameters` onto its in-memory undo stack and clears its redo stack.
    /// Avoids pushing duplicate consecutive identical snapshots.
    func recordDiscreteEditUndoCheckpoint() {
        finalizeContinuousEditIfNeeded()
        guard let key = currentPhotoUndoKey else { return }
        pushDarkroomUndoSnapshot(params, forKey: key)
    }

    /// Restores the active photo's previous `EditParameters` snapshot without violating photo/film orthogonality.
    func undoDarkroomEdit() {
        finalizeContinuousEditIfNeeded()
        guard let key = currentPhotoUndoKey,
              var history = darkroomUndoHistories[key],
              let previous = history.undoStack.popLast() else {
            syncDarkroomUndoAvailability()
            return
        }
        let currentSnapshot: EditParameters = {
            if isCropping, let saved = preCropGeometry {
                var p = params
                p.geometry = saved
                return p
            }
            return params
        }()
        if history.redoStack.last != currentSnapshot {
            history.redoStack.append(currentSnapshot)
            if history.redoStack.count > Self.maxDarkroomUndoSteps {
                history.redoStack.removeFirst(history.redoStack.count - Self.maxDarkroomUndoSteps)
            }
        }
        darkroomUndoHistories[key] = history
        applyRestoredUndoSnapshot(previous)
        syncDarkroomUndoAvailability()
        BlixFeedback.shared.play(.loupeClick)
    }

    /// Re-applies the active photo's next undone `EditParameters` snapshot.
    func redoDarkroomEdit() {
        finalizeContinuousEditIfNeeded()
        guard let key = currentPhotoUndoKey,
              var history = darkroomUndoHistories[key],
              let nextSnapshot = history.redoStack.popLast() else {
            syncDarkroomUndoAvailability()
            return
        }
        let currentSnapshot: EditParameters = {
            if isCropping, let saved = preCropGeometry {
                var p = params
                p.geometry = saved
                return p
            }
            return params
        }()
        if history.undoStack.last != currentSnapshot {
            history.undoStack.append(currentSnapshot)
            if history.undoStack.count > Self.maxDarkroomUndoSteps {
                history.undoStack.removeFirst(history.undoStack.count - Self.maxDarkroomUndoSteps)
            }
        }
        darkroomUndoHistories[key] = history
        applyRestoredUndoSnapshot(nextSnapshot)
        syncDarkroomUndoAvailability()
        BlixFeedback.shared.play(.loupeClick)
    }

    private func applyRestoredUndoSnapshot(_ snapshot: EditParameters) {
        clearContinuousEditTracking()
        if isCropping {
            isCancelingCrop = true
            isCropping = false
            isCancelingCrop = false
        }
        preCropGeometry = nil
        if isStraightening {
            isStraightening = false
        }
        if showBefore {
            showBefore = false
        }
        let restoredCrop = CGRect(
            x: CGFloat(snapshot.geometry.cropX),
            y: CGFloat(snapshot.geometry.cropY),
            width: CGFloat(snapshot.geometry.cropWidth),
            height: CGFloat(snapshot.geometry.cropHeight)
        )
        if draftCrop != restoredCrop {
            draftCrop = restoredCrop
        }
        if params != snapshot {
            params = snapshot
        } else {
            reprocess()
        }
    }

    func resetAll() {
        finalizeContinuousEditIfNeeded()
        let defaultParams = EditParameters()
        let preResetParams: EditParameters = {
            if isCropping, let saved = preCropGeometry {
                var p = params
                p.geometry = saved
                return p
            }
            return params
        }()
        if preResetParams != defaultParams {
            pushDarkroomUndoSnapshot(preResetParams)
        }
        clearContinuousEditTracking()
        if isCropping {
            isCancelingCrop = true
            isCropping = false
            isCancelingCrop = false
        }
        preCropGeometry = nil
        draftCrop = CGRect(x: 0, y: 0, width: 1, height: 1)
        isStraightening = false
        if params != defaultParams {
            params = defaultParams
        } else {
            reprocess()
        }
    }

    func resetGeometry() {
        finalizeContinuousEditIfNeeded()
        let preResetParams: EditParameters = {
            if isCropping, let saved = preCropGeometry {
                var p = params
                p.geometry = saved
                return p
            }
            return params
        }()
        var next = params
        next.geometry = GeometrySettings()
        if preResetParams != next {
            pushDarkroomUndoSnapshot(preResetParams)
        }
        clearContinuousEditTracking()
        if isCropping {
            isCancelingCrop = true
            isCropping = false
            isCancelingCrop = false
        }
        preCropGeometry = nil
        draftCrop = CGRect(x: 0, y: 0, width: 1, height: 1)
        isStraightening = false
        if params != next {
            params = next
        } else {
            reprocess()
        }
        BlixFeedback.shared.play(.loupeClick)
    }

    func resetTone() {
        finalizeContinuousEditIfNeeded()
        var next = params
        next.exposure = 0
        next.contrast = 0
        next.highlights = 0
        next.shadows = 0
        next.scannerTone = 0
        next.fade = 0
        next.curves = .default
        guard next != params else { return }
        recordDiscreteEditUndoCheckpoint()
        params = next
        BlixFeedback.shared.play(.loupeClick)
    }

    func resetColor() {
        finalizeContinuousEditIfNeeded()
        var next = params
        next.colorBalanceMode = .cmy
        next.filterC = 0
        next.filterM = 0
        next.filterY = 0
        next.temperature = 0
        next.tint = 0
        next.saturation = 0
        next.splitToning = SplitToning()
        guard next != params else { return }
        recordDiscreteEditUndoCheckpoint()
        params = next
        BlixFeedback.shared.play(.loupeClick)
    }

    func resetOptics() {
        finalizeContinuousEditIfNeeded()
        let recipe = activeStockRecipe
        var next = params
        next.lensCharacter = recipe.lensCharacter
        next.vignette = recipe.vignette
        next.silverDiffusion = recipe.silverDiffusion
        next.mist = recipe.mist
        next.halation = recipe.halation
        next.grain = recipe.grain
        guard next != params else { return }
        recordDiscreteEditUndoCheckpoint()
        params = next
        BlixFeedback.shared.play(.loupeClick)
    }

    func setColorBalanceMode(_ mode: ColorBalanceMode) {
        guard params.colorBalanceMode != mode else { return }
        recordDiscreteEditUndoCheckpoint()
        params.colorBalanceMode = mode
    }

    func setHalationMode(_ mode: HalationMode) {
        guard params.halation.mode != mode else { return }
        recordDiscreteEditUndoCheckpoint()
        params.halation.mode = mode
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

    func applyAspectRatio(_ ratio: CropAspectRatio, recordUndo: Bool = true) {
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
                if next != params {
                    if recordUndo {
                        recordDiscreteEditUndoCheckpoint()
                    }
                    params = next
                }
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
                if next != params {
                    if recordUndo {
                        recordDiscreteEditUndoCheckpoint()
                    }
                    params = next
                }
            }
        } else {
            if !isCropping && next != params && recordUndo {
                recordDiscreteEditUndoCheckpoint()
            }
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
        let wasZoomed = lightTableZoomScale != 1.0
        if wasZoomed {
            lightTableZoomScale = 1.0
        }
        if wasZoomed || !isLightTableLit {
            lightTableZoomCommandToken &+= 1
        }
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
        cancelRapidBrowseTracking()
        cancelDarkroomDecodeAndScrubState()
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
        clearCullUndoHistory()
        darkroomUndoHistories.removeAll()
        clearContinuousEditTracking()
        syncDarkroomUndoAvailability()
        rollDateSpans.removeAll()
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
        if abs(params.silverDiffusion - recipe.silverDiffusion) > 1e-3 { return true }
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
        next.silverDiffusion = recipe.silverDiffusion
        next.mist = recipe.mist
        next.halation = recipe.halation
        next.grain = recipe.grain
        if next != params {
            recordDiscreteEditUndoCheckpoint()
            params = next
        }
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
        // - Film LUT + Optics (lensCharacter, vignette, halation, mist, silverDiffusion, grain) belong 100% to the stock.
        next.lensCharacter = nextRecipe.lensCharacter
        next.vignette = nextRecipe.vignette
        next.halation = nextRecipe.halation
        next.mist = nextRecipe.mist
        next.silverDiffusion = nextRecipe.silverDiffusion
        if stock != nil && userMutedGrainOnPreviousStock {
            next.grain = .none
        } else {
            next.grain = nextRecipe.grain
        }

        if next != params {
            recordDiscreteEditUndoCheckpoint()
            params = next
        }
        if previousID != params.filmLUT.selectedPresetID {
            BlixFeedback.shared.leverWind()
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

    func selectGrainTier(_ tier: GrainISOTier?, recordUndo: Bool = true) {
        guard let tier else {
            selectGrainProfile(.none, recordUndo: recordUndo)
            return
        }
        selectGrainProfile(tier.resolvedProfile(isBWStock: isActiveStockBW), recordUndo: recordUndo)
    }

    func selectGrainProfile(_ profile: GrainProfile, recordUndo: Bool = true) {
        let nextGrain: FilmGrainSettings
        if profile == .none {
            nextGrain = .none
        } else {
            let recipeGrain = activeStockRecipe.grain
            if profile == recipeGrain.profile {
                nextGrain = recipeGrain
            } else {
                var next = profile.defaultSettings
                if isActiveStockBW {
                    next.chromaAmount = 0.0
                }
                nextGrain = next
            }
        }
        guard nextGrain != params.grain else { return }
        if recordUndo {
            recordDiscreteEditUndoCheckpoint()
        }
        params.grain = nextGrain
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
        } else {
            recordDiscreteEditUndoCheckpoint()
        }
        var next = params
        next.geometry.rotate90(clockwise: clockwise)
        params = next
        BlixFeedback.shared.play(.stampMark)
    }

    // MARK: - Print Bench Mat Preview (§3.6)

    /// Renders a clean, up-to-date sRGB preview `NSImage` of the active Darkroom frame for the Print Bench
    /// mat preview (§3.6). Strictly omits analog lab leaks/dust (per HANDBOOK §4) and avoids `ciBackgroundCommandQueue`.
    func renderCurrentDarkroomPreviewImage(maxLongEdge: Int = 640) async -> NSImage? {
        guard let engine = renderEngine,
              proxyTexture != nil,
              let activeURL = currentActiveURL else {
            return nil
        }
        guard !Task.isCancelled else { return nil }

        let clampedEdge = max(64, min(1024, maxLongEdge))
        var waitedMs = 0
        while isPreviewRendering || isFullResGPUWorkInFlight {
            if Task.isCancelled || waitedMs >= 800 { break }
            try? await Task.sleep(nanoseconds: 30_000_000)
            waitedMs += 30
        }
        guard !Task.isCancelled,
              currentActiveURL == activeURL,
              let currentSource = proxyTexture else {
            return nil
        }

        let snapshotParams = params
        let snapshotLUT = activeLUT
        let snapshotPhysics = settings.grainPhysics
        let grainSeed = RenderEngine.grainSeed(for: activeURL)

        let cgImage: CGImage? = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            if Task.isCancelled { return nil }
            return Self.renderSmallSRGBCGImage(
                engine: engine,
                source: currentSource,
                params: snapshotParams,
                lut: snapshotLUT,
                maxLongEdge: clampedEdge,
                grainPhysics: snapshotPhysics,
                grainSeed: grainSeed
            )
        }.value

        guard !Task.isCancelled, let cgImage else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    /// Renders a small sRGB `CGImage` on `backgroundCommandQueue` with direct CPU `HalfFloat` readback,
    /// bypassing `ciBackgroundCommandQueue` and `commandQueue` (AGX multi-queue & discrete AMD GPU safe).
    nonisolated private static func renderSmallSRGBCGImage(
        engine: RenderEngine,
        source: MTLTexture,
        params: EditParameters,
        lut: LUT3D?,
        maxLongEdge: Int,
        grainPhysics: GrainPhysicsOptions,
        grainSeed: UInt32
    ) -> CGImage? {
        guard let renderedTex = try? engine.render(
            source: source,
            params: params,
            lut: lut,
            targetMaxLongEdge: maxLongEdge,
            storageMode: .shared,
            grainPhysics: grainPhysics,
            grainSeed: grainSeed,
            useBackgroundQueue: true
        ) else {
            return nil
        }
        let w = renderedTex.width
        let h = renderedTex.height
        guard w > 0, h > 0 else { return nil }

        let pixelCount = w * h
        var halfPixels = [UInt16](repeating: 0, count: pixelCount * 4)
        renderedTex.getBytes(
            &halfPixels,
            bytesPerRow: w * 8,
            from: MTLRegionMake2D(0, 0, w, h),
            mipmapLevel: 0
        )

        var rgba8 = [UInt8](repeating: 255, count: pixelCount * 4)
        for i in stride(from: 0, to: pixelCount * 4, by: 4) {
            let rf = HalfFloat.toFloat(halfPixels[i])
            let gf = HalfFloat.toFloat(halfPixels[i + 1])
            let bf = HalfFloat.toFloat(halfPixels[i + 2])
            let r = rf.isFinite ? max(Float(0), min(Float(1), rf)) : 0
            let g = gf.isFinite ? max(Float(0), min(Float(1), gf)) : 0
            let b = bf.isFinite ? max(Float(0), min(Float(1), bf)) : 0
            rgba8[i] = UInt8(r * 255.0 + 0.5)
            rgba8[i + 1] = UInt8(g * 255.0 + 0.5)
            rgba8[i + 2] = UInt8(b * 255.0 + 0.5)
            rgba8[i + 3] = 255
        }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(rgba8) as CFData) else {
            return nil
        }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        return CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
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
        let allocatedEdition: Int? = spec.numberedPrint ? settings.nextPrintEditionNumber() : nil
        // Each One-of-One print draws its own independent camera leak profile from its unique edition seed
        let selectedProcess = CuratedFilmCatalog.stock(for: currentParams.filmLUT.selectedPresetID)?.process ?? .colorNegative
        let recipe: BlindDevelopRecipe? = spec.oneOfOnePrint
            ? BlindDevelopRecipe.generate(editionNumber: allocatedEdition ?? 0, roll: nil, process: selectedProcess)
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
                    grainPhysics: currentPhysics,
                    editionNumber: allocatedEdition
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
                    if let ed = allocatedEdition, ed > 0 {
                        self.settings.rollbackPrintEditionNumber(ifCurrentEquals: ed)
                    }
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
            if workspaceMode == .darkroom && darkroomFilter.isActive && url == currentActiveURL {
                darkroomStickyActiveURL = url
            }
            if let idx = libraryItems.firstIndex(where: { $0.url == url }) {
                libraryItems[idx].isPrinted = true
            }
        }
        updateStats(for: activeRollID, items: libraryItems)
        catalogStore.save()
    }
}
