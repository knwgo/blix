import Foundation
import CoreImage
import Metal
import OSLog
import simd

public enum RenderEngineError: LocalizedError {
    case metalUnavailable
    case shaderCompilationFailed(String)
    case pipelineCreationFailed(String)
    case textureAllocationFailed
    case commandBufferFailed
    case transientGPUError(String)

    /// True when the failure stems from a recoverable GPU execution/reset event (e.g. watchdog hang,
    /// InnocentVictim abort during GPU recovery, transient timeout, or temporary OOM) that is safe to retry.
    public var isTransientGPUError: Bool {
        switch self {
        case .transientGPUError:
            return true
        default:
            return false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .metalUnavailable:
            return "Metal GPU device is not available on this Mac."
        case .shaderCompilationFailed(let msg):
            return "Metal shader compilation failed: \(msg)"
        case .pipelineCreationFailed(let msg):
            return "Failed to create Metal pipeline: \(msg)"
        case .textureAllocationFailed:
            return "Failed to allocate Metal texture."
        case .commandBufferFailed, .transientGPUError:
            return "Metal command buffer execution failed."
        }
    }
}

public struct ProcessUniforms {
    public var basic0: SIMD4<Float>
    public var basic1: SIMD4<Float>
    public var split0: SIMD4<Float>
    public var split1: SIMD4<Float>
    public var lutMin: SIMD4<Float>
    public var lutMax: SIMD4<Float>
    public var grain0: SIMD4<Float>
    public var cropRect: SIMD4<Float>
    public var dimensions: SIMD4<Float>
    public var wbGain: SIMD4<Float>
    public var grainPhysics: SIMD4<Float>
    public var optics0: SIMD4<Float>
    public var optics1: SIMD4<Float>
    public var film0: SIMD4<Float>
    public var film1: SIMD4<Float>
    public var optics2: SIMD4<Float>
}

public struct DisplayUniforms {
    public var viewTransform: SIMD4<Float>

    public init(viewTransform: SIMD4<Float>) {
        self.viewTransform = viewTransform
    }
}

public struct DisplayFragmentUniforms {
    public var flags: SIMD4<Float>               // x: isLinearSource, y: isWideGamutP3, z: showShadowOverlay, w: showHighlightOverlay
    public var viewTransform: SIMD4<Float>       // scaleX, scaleY, offsetX, offsetY
    public var loupe0: SIMD4<Float>              // centerPxX, centerPxY, radiusPx, magnification
    public var loupe1: SIMD4<Float>              // active (0/1), drawableW, drawableH, 0
    public var shadowThresholds: SIMD4<Float>    // xyz: active-gamut shadow crush thresholds, w: 0
    public var highlightThresholds: SIMD4<Float> // xyz: active-gamut highlight clip thresholds, w: 0
    public var transition0: SIMD4<Float>         // x: brightness, y: blurPx, z: safelightRed, w: photoOpacity
    public var shutter0: SIMD4<Float>            // x: gateHalfNDC (>=1.99 open/off, <=0.001 dark gate, else stationary optical gate half-width), y: gatePenumbraNDC, z: warmBloom (0..1), w: motionStretchX

    public init(
        flags: SIMD4<Float>,
        viewTransform: SIMD4<Float>,
        loupe0: SIMD4<Float>,
        loupe1: SIMD4<Float>,
        shadowThresholds: SIMD4<Float> = SIMD4<Float>(0.006, 0.006, 0.006, 0),
        highlightThresholds: SIMD4<Float> = SIMD4<Float>(0.980, 0.980, 0.980, 0),
        transition0: SIMD4<Float> = SIMD4<Float>(1.0, 0.0, 0.0, 1.0),
        shutter0: SIMD4<Float> = SIMD4<Float>(2.0, 0.0, 0.0, 0.0)
    ) {
        self.flags = flags
        self.viewTransform = viewTransform
        self.loupe0 = loupe0
        self.loupe1 = loupe1
        self.shadowThresholds = shadowThresholds
        self.highlightThresholds = highlightThresholds
        self.transition0 = transition0
        self.shutter0 = shutter0
    }
}

public struct HistogramUniforms {
    public var gridInfo: SIMD4<UInt32>           // x: gridW, y: gridH, z: bins, w: isWideGamutP3 (0/1)
    public var shadowThresholds: SIMD4<Float>    // xyz: active-gamut shadow crush thresholds, w: 0
    public var highlightThresholds: SIMD4<Float> // xyz: active-gamut highlight clip thresholds, w: 0

    public init(
        gridInfo: SIMD4<UInt32>,
        shadowThresholds: SIMD4<Float>,
        highlightThresholds: SIMD4<Float>
    ) {
        self.gridInfo = gridInfo
        self.shadowThresholds = shadowThresholds
        self.highlightThresholds = highlightThresholds
    }
}

public struct ClippingChannels: OptionSet, Sendable, Equatable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let red   = ClippingChannels(rawValue: 1 << 0)
    public static let green = ClippingChannels(rawValue: 1 << 1)
    public static let blue  = ClippingChannels(rawValue: 1 << 2)
    public static let all: ClippingChannels = [.red, .green, .blue]
}

public struct ClippingThresholds: Sendable, Equatable {
    public let shadow: SIMD3<Float>
    public let highlight: SIMD3<Float>

    public init(shadow: SIMD3<Float>, highlight: SIMD3<Float>) {
        self.shadow = shadow
        self.highlight = highlight
    }

    public static let standard = ClippingThresholds(
        shadow: SIMD3<Float>(0.006, 0.006, 0.006),
        highlight: SIMD3<Float>(0.980, 0.980, 0.980)
    )
}

public struct BlindUniforms {
    public var meta: SIMD4<Float>
    public var leak0: SIMD4<Float>
    public var leak1: SIMD4<Float>
    public var leakColor: SIMD4<Float>
    public var leakColor2: SIMD4<Float>
    public var uneven0: SIMD4<Float>
    public var misc: SIMD4<Float>
    public var scratch0: SIMD4<Float>
}

public struct HistogramData: Sendable {
    public let red: [Float]
    public let green: [Float]
    public let blue: [Float]
    public let luma: [Float]
    public let shadowClipped: Bool
    public let highlightClipped: Bool
    public let shadowClippedChannels: ClippingChannels
    public let highlightClippedChannels: ClippingChannels
    public let highlightAllChannelsClipped: Bool
    public let shadowClippedFraction: Float
    public let highlightClippedFraction: Float
    public let thresholds: ClippingThresholds
    public let isWideGamutP3: Bool

    public init(
        red: [Float],
        green: [Float],
        blue: [Float],
        luma: [Float],
        shadowClipped: Bool,
        highlightClipped: Bool,
        shadowClippedChannels: ClippingChannels = [],
        highlightClippedChannels: ClippingChannels = [],
        highlightAllChannelsClipped: Bool = false,
        shadowClippedFraction: Float = 0,
        highlightClippedFraction: Float = 0,
        thresholds: ClippingThresholds = .standard,
        isWideGamutP3: Bool = false
    ) {
        self.red = red
        self.green = green
        self.blue = blue
        self.luma = luma
        self.shadowClipped = shadowClipped
        self.highlightClipped = highlightClipped
        self.shadowClippedChannels = shadowClippedChannels
        self.highlightClippedChannels = highlightClippedChannels
        self.highlightAllChannelsClipped = highlightAllChannelsClipped
        self.shadowClippedFraction = shadowClippedFraction
        self.highlightClippedFraction = highlightClippedFraction
        self.thresholds = thresholds
        self.isWideGamutP3 = isWideGamutP3
    }

    public static let empty = HistogramData(
        red: [Float](repeating: 0, count: 128),
        green: [Float](repeating: 0, count: 128),
        blue: [Float](repeating: 0, count: 128),
        luma: [Float](repeating: 0, count: 128),
        shadowClipped: false,
        highlightClipped: false
    )
}

public final class RenderEngine: @unchecked Sendable {
    private static let gpuLogger = Logger(subsystem: "com.blix.engine", category: "Metal")

    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    /// Dedicated queue for raw Metal background compute renders (45MP HQ upgrade, thumbnails, Light Table),
    /// isolated from `.priorityRequestLow` CoreImage work to prevent AGX multi-priority queue contention.
    public let backgroundCommandQueue: MTLCommandQueue
    /// Dedicated queue backing `backgroundCIContext` (`.priorityRequestLow: true`) for background RAW
    /// demosaicing and `CIContext.createCGImage` readbacks.
    public let ciBackgroundCommandQueue: MTLCommandQueue
    public let ciContext: CIContext
    /// Dedicated low-priority CIContext on `ciBackgroundCommandQueue` for background full-res RAW
    /// demosaicing, neighbor proxy prefetching, and Light-Table thumbnails so interactive 2048px switching
    /// and 45MP Metal compute never contend on the same queue.
    public let backgroundCIContext: CIContext
    public let computePipeline: MTLComputePipelineState
    public let halationExtractPipeline: MTLComputePipelineState
    public let halationBlurPipeline: MTLComputePipelineState
    public let halationCompositePipeline: MTLComputePipelineState
    public let highlightPreparePipeline: MTLComputePipelineState
    public let clarityPreparePipeline: MTLComputePipelineState
    public let clarityABPipeline: MTLComputePipelineState
    public let clarityCompositePipeline: MTLComputePipelineState
    public let silverSkirtPreparePipeline: MTLComputePipelineState
    public let silverCoreBlurPipeline: MTLComputePipelineState
    public let silverFrieserCompositePipeline: MTLComputePipelineState
    public let paperDiffusionPipeline: MTLComputePipelineState
    public let filmGrainPipeline: MTLComputePipelineState
    public let blindDevelopPipeline: MTLComputePipelineState
    public let lightLeakRenderPipeline: MTLComputePipelineState
    public let lightLeakSmearPipeline: MTLComputePipelineState
    public let lightLeakAccumulatePipeline: MTLComputePipelineState
    public let histogramPipeline: MTLComputePipelineState
    public let displayPipeline: MTLRenderPipelineState
    public let displayBlendPipeline: MTLRenderPipelineState
    public let wideGamutDisplayPipeline: MTLRenderPipelineState

    private let dummyLUTTexture: MTLTexture
    private let dummyLeakTexture: MTLTexture
    private let dummyHighlightABTexture: MTLTexture
    private let cacheLock = NSLock()
    private var cachedCurveTexture: MTLTexture?
    private var cachedCurves: ToneCurves?
    private var cachedBakedCurves: [SIMD4<Float>]?

    private var cachedLUTTexture: MTLTexture?
    private var cachedLUTID: UUID?

    // Dedicated scratch pool for interactive preview rendering (used only by renderPreviewAsync)
    private let previewLock = NSLock()
    private var isPreviewPoolInFlight: Bool = false
    private var previewOutputRing: [MTLTexture] = []
    private var previewRingIndex: Int = 0
    private var previewWorkTex0: MTLTexture?
    private var previewWorkTex1: MTLTexture?
    private var previewMistA: MTLTexture?
    private var previewMistB: MTLTexture?
    private var previewHaloA: MTLTexture?
    private var previewHaloB: MTLTexture?
    private var previewHiA: MTLTexture?
    private var previewHiB: MTLTexture?
    private var previewSoftFineA: MTLTexture?
    private var previewSoftFineB: MTLTexture?
    private let histogramBins: Int = 128
    private let histogramClipCounterCount: Int = 6
    private let histogramBufferLength: Int = (128 * 4 + 6) * MemoryLayout<UInt32>.stride

    public init() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            throw RenderEngineError.metalUnavailable
        }
        self.device = device
        self.commandQueue = queue
        let linearSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        self.ciContext = CIContext(mtlCommandQueue: queue, options: [
            .workingColorSpace: linearSpace,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false
        ])
        let bgQueue = device.makeCommandQueue() ?? queue
        self.backgroundCommandQueue = bgQueue
        let ciBgQueue = device.makeCommandQueue() ?? bgQueue
        self.ciBackgroundCommandQueue = ciBgQueue
        self.backgroundCIContext = CIContext(mtlCommandQueue: ciBgQueue, options: [
            .workingColorSpace: linearSpace,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
            .priorityRequestLow: true
        ])

        let library: MTLLibrary
        do {
            let opts = MTLCompileOptions()
            library = try device.makeLibrary(source: ShaderSource.metalSource, options: opts)
        } catch {
            throw RenderEngineError.shaderCompilationFailed(error.localizedDescription)
        }

        guard let processFn = library.makeFunction(name: "blix_process"),
              let extractFn = library.makeFunction(name: "halation_extract"),
              let blurFn = library.makeFunction(name: "halation_blur"),
              let compFn = library.makeFunction(name: "halation_composite"),
              let hiPrepFn = library.makeFunction(name: "highlight_prepare"),
              let clarPrepFn = library.makeFunction(name: "clarity_prepare"),
              let clarABFn = library.makeFunction(name: "clarity_ab"),
              let clarCompFn = library.makeFunction(name: "clarity_composite"),
              let silverSkirtPrepFn = library.makeFunction(name: "silver_skirt_prepare"),
              let silverCoreBlurFn = library.makeFunction(name: "silver_core_blur"),
              let silverFrieserCompFn = library.makeFunction(name: "silver_frieser_composite"),
              let paperDiffFn = library.makeFunction(name: "paper_diffusion_apply"),
              let grainFn = library.makeFunction(name: "film_grain_apply"),
              let blindFn = library.makeFunction(name: "blind_develop_apply"),
              let leakRenderFn = library.makeFunction(name: "light_leak_render"),
              let leakSmearFn = library.makeFunction(name: "light_leak_smear"),
              let leakAccFn = library.makeFunction(name: "light_leak_accumulate"),
              let histFn = library.makeFunction(name: "blix_histogram") else {
            throw RenderEngineError.pipelineCreationFailed("Missing compute kernels")
        }
        do {
            self.computePipeline = try device.makeComputePipelineState(function: processFn)
            self.halationExtractPipeline = try device.makeComputePipelineState(function: extractFn)
            self.halationBlurPipeline = try device.makeComputePipelineState(function: blurFn)
            self.halationCompositePipeline = try device.makeComputePipelineState(function: compFn)
            self.highlightPreparePipeline = try device.makeComputePipelineState(function: hiPrepFn)
            self.clarityPreparePipeline = try device.makeComputePipelineState(function: clarPrepFn)
            self.clarityABPipeline = try device.makeComputePipelineState(function: clarABFn)
            self.clarityCompositePipeline = try device.makeComputePipelineState(function: clarCompFn)
            self.silverSkirtPreparePipeline = try device.makeComputePipelineState(function: silverSkirtPrepFn)
            self.silverCoreBlurPipeline = try device.makeComputePipelineState(function: silverCoreBlurFn)
            self.silverFrieserCompositePipeline = try device.makeComputePipelineState(function: silverFrieserCompFn)
            self.paperDiffusionPipeline = try device.makeComputePipelineState(function: paperDiffFn)
            self.filmGrainPipeline = try device.makeComputePipelineState(function: grainFn)
            self.blindDevelopPipeline = try device.makeComputePipelineState(function: blindFn)
            self.lightLeakRenderPipeline = try device.makeComputePipelineState(function: leakRenderFn)
            self.lightLeakSmearPipeline = try device.makeComputePipelineState(function: leakSmearFn)
            self.lightLeakAccumulatePipeline = try device.makeComputePipelineState(function: leakAccFn)
            self.histogramPipeline = try device.makeComputePipelineState(function: histFn)
        } catch {
            throw RenderEngineError.pipelineCreationFailed(error.localizedDescription)
        }

        guard let vertFn = library.makeFunction(name: "display_vertex"),
              let fragFn = library.makeFunction(name: "display_fragment") else {
            throw RenderEngineError.pipelineCreationFailed("Missing display shaders")
        }
        let rpDesc = MTLRenderPipelineDescriptor()
        rpDesc.vertexFunction = vertFn
        rpDesc.fragmentFunction = fragFn
        rpDesc.colorAttachments[0].pixelFormat = .bgra8Unorm

        let blendDesc = MTLRenderPipelineDescriptor()
        blendDesc.vertexFunction = vertFn
        blendDesc.fragmentFunction = fragFn
        blendDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
        blendDesc.colorAttachments[0].isBlendingEnabled = true
        blendDesc.colorAttachments[0].rgbBlendOperation = .add
        blendDesc.colorAttachments[0].alphaBlendOperation = .add
        blendDesc.colorAttachments[0].sourceRGBBlendFactor = .blendColor
        blendDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusBlendColor
        blendDesc.colorAttachments[0].sourceAlphaBlendFactor = .blendAlpha
        blendDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusBlendAlpha

        let wgDesc = MTLRenderPipelineDescriptor()
        wgDesc.vertexFunction = vertFn
        wgDesc.fragmentFunction = fragFn
        wgDesc.colorAttachments[0].pixelFormat = .rgba16Float
        do {
            self.displayPipeline = try device.makeRenderPipelineState(descriptor: rpDesc)
            self.displayBlendPipeline = try device.makeRenderPipelineState(descriptor: blendDesc)
            self.wideGamutDisplayPipeline = try device.makeRenderPipelineState(descriptor: wgDesc)
        } catch {
            throw RenderEngineError.pipelineCreationFailed(error.localizedDescription)
        }

        // Create 2x2x2 dummy 3D texture
        let dummyDesc = MTLTextureDescriptor()
        dummyDesc.textureType = .type3D
        dummyDesc.pixelFormat = .rgba32Float
        dummyDesc.width = 2
        dummyDesc.height = 2
        dummyDesc.depth = 2
        dummyDesc.usage = [.shaderRead]
        guard let dummy = device.makeTexture(descriptor: dummyDesc) else {
            throw RenderEngineError.textureAllocationFailed
        }
        let zeros = [SIMD4<Float>](repeating: SIMD4<Float>(0, 0, 0, 1), count: 8)
        zeros.withUnsafeBytes { ptr in
            dummy.replace(
                region: MTLRegionMake3D(0, 0, 0, 2, 2, 2),
                mipmapLevel: 0,
                slice: 0,
                withBytes: ptr.baseAddress!,
                bytesPerRow: 2 * MemoryLayout<SIMD4<Float>>.stride,
                bytesPerImage: 2 * 2 * MemoryLayout<SIMD4<Float>>.stride
            )
        }
        self.dummyLUTTexture = dummy

        // Create 1x1 dummy zero texture for light-leak slot when no leak is active
        let dummyLeakDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: 1,
            height: 1,
            mipmapped: false
        )
        dummyLeakDesc.usage = [.shaderRead]
        guard let dummyLeak = device.makeTexture(descriptor: dummyLeakDesc) else {
            throw RenderEngineError.textureAllocationFailed
        }
        var zeroPixel = [UInt16](repeating: 0, count: 4)
        dummyLeak.replace(
            region: MTLRegionMake2D(0, 0, 1, 1),
            mipmapLevel: 0,
            withBytes: &zeroPixel,
            bytesPerRow: 8
        )
        self.dummyLeakTexture = dummyLeak

        // Create 1x1 .private dummy texture for guided-filter highlight slot when highlights >= 0
        // (strictly .private for discrete AMD Radeon GPU compatibility)
        let dummyHiDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rg16Float,
            width: 1,
            height: 1,
            mipmapped: false
        )
        dummyHiDesc.usage = [.shaderRead, .shaderWrite]
        dummyHiDesc.storageMode = .private
        guard let dummyHi = device.makeTexture(descriptor: dummyHiDesc) else {
            throw RenderEngineError.textureAllocationFailed
        }
        self.dummyHighlightABTexture = dummyHi
    }

    /// Hardware 2D `MTLTexture` dimension ceiling on Apple Silicon / modern macOS GPUs.
    public static let maxTextureDimension: Int = 16384

    /// Returns the hardware-supported maximum 2D `MTLTexture` width/height for `device`.
    public static func maxTextureDimension(for device: MTLDevice) -> Int {
        if device.supportsFamily(.apple3) || device.supportsFamily(.mac2) {
            return 16384
        }
        return 8192
    }

    /// Exact inscribed zoom factor `k <= 1` that keeps all 4 corners inside `[0, 1]^2` after rotating by `degrees`.
    public static func straightenInscribedScale(aspect: Double, degrees: Float) -> Double {
        let rad = abs(Double(degrees)) * Double.pi / 180.0
        guard rad > 1e-6 else { return 1.0 }
        let safeAspect = max(0.05, aspect)
        let maxAxisRatio = max(safeAspect, 1.0 / safeAspect)
        let denom = abs(cos(rad)) + maxAxisRatio * abs(sin(rad))
        return denom > 1e-6 ? min(1.0, 1.0 / denom) : 1.0
    }

    /// Computes the minimum uncropped `source` long-edge resolution needed so that after 90° rotation,
    /// auto-inscribed straighten zoom, and `(cropWidth, cropHeight)` cropping, the output still reaches `targetMaxLongEdge`
    /// without upscaling (`nil` means decode full native sensor resolution).
    public static func requiredSourceLongEdge(
        sourceWidth: Int,
        sourceHeight: Int,
        geometry: GeometrySettings,
        targetMaxLongEdge: Int?
    ) -> Int? {
        guard let targetEdge = targetMaxLongEdge else { return nil }
        let cropW = max(0.05, Double(geometry.cropWidth))
        let cropH = max(0.05, Double(geometry.cropHeight))
        guard sourceWidth > 0, sourceHeight > 0 else {
            let fallbackScale = min(cropW, cropH) * straightenInscribedScale(aspect: 1.5, degrees: geometry.straightenDegrees)
            return Int((Double(targetEdge) / max(0.05, fallbackScale)).rounded(.up))
        }

        let isSwapped = (geometry.rotationSteps90 % 2) != 0
        let rotW = Double(isSwapped ? sourceHeight : sourceWidth)
        let rotH = Double(isSwapped ? sourceWidth : sourceHeight)
        let rotAspect = rotW / max(1.0, rotH)
        let inscribe = straightenInscribedScale(aspect: rotAspect, degrees: geometry.straightenDegrees)

        let effectiveNativeLong = max(1.0, max(rotW * cropW, rotH * cropH) * inscribe)
        let nativeLong = Double(max(sourceWidth, sourceHeight))
        if Double(targetEdge) >= effectiveNativeLong {
            return nil
        }
        let needed = Int((nativeLong * Double(targetEdge) / effectiveNativeLong).rounded(.up))
        if needed >= Int(nativeLong) || needed >= Self.maxTextureDimension {
            return nil
        }
        return max(targetEdge, needed)
    }

    public static func computeOutputDimensions(
        sourceWidth: Int,
        sourceHeight: Int,
        geometry: GeometrySettings,
        targetMaxLongEdge: Int? = nil,
        maxTextureDimension: Int = RenderEngine.maxTextureDimension
    ) -> (width: Int, height: Int) {
        let texCap = max(1, maxTextureDimension)
        var cappedSrcW = Double(max(1, sourceWidth))
        var cappedSrcH = Double(max(1, sourceHeight))
        let srcLong = max(cappedSrcW, cappedSrcH)
        if srcLong > Double(texCap) {
            let srcScale = Double(texCap) / srcLong
            cappedSrcW *= srcScale
            cappedSrcH *= srcScale
        }

        let isSwapped = (geometry.rotationSteps90 % 2) != 0
        let rotW = isSwapped ? cappedSrcH : cappedSrcW
        let rotH = isSwapped ? cappedSrcW : cappedSrcH

        let cropW = max(0.05, Double(geometry.cropWidth))
        let cropH = max(0.05, Double(geometry.cropHeight))

        var outW = rotW * cropW
        var outH = rotH * cropH

        let capEdge = targetMaxLongEdge.map { max(1, min($0, texCap)) } ?? texCap
        let currentLong = max(outW, outH)
        if currentLong > Double(capEdge) {
            let scale = Double(capEdge) / currentLong
            outW *= scale
            outH *= scale
        }

        return (
            min(texCap, max(1, Int(outW.rounded()))),
            min(texCap, max(1, Int(outH.rounded())))
        )
    }

    /// Deterministic per-photo grain seed derived from the file name (FNV-1a 32-bit, non-zero)
    /// so preview, HQ display, and full-res exports of the same photo share an identical grain field
    /// while distinct frames on the light table never repeat the same grain pattern.
    public static func grainSeed(for url: URL) -> UInt32 {
        var hash: UInt32 = 2166136261
        for byte in url.lastPathComponent.utf8 {
            hash ^= UInt32(byte)
            hash &*= 16777619
        }
        return hash == 0 ? 1 : hash
    }

    public func render(
        source: MTLTexture,
        params: EditParameters,
        lut: LUT3D?,
        targetMaxLongEdge: Int? = nil,
        storageMode: MTLStorageMode = .shared,
        blindRecipe: BlindDevelopRecipe? = nil,
        grainPhysics: GrainPhysicsOptions = GrainPhysicsOptions(),
        generateMipmaps: Bool = false,
        grainSeed: UInt32 = 0,
        useBackgroundQueue: Bool = false
    ) throws -> MTLTexture {
        let dims = Self.computeOutputDimensions(
            sourceWidth: source.width,
            sourceHeight: source.height,
            geometry: params.geometry,
            targetMaxLongEdge: targetMaxLongEdge,
            maxTextureDimension: Self.maxTextureDimension(for: device)
        )

        let wantMipmaps = generateMipmaps && (dims.width > 1 || dims.height > 1)
        let outDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: dims.width,
            height: dims.height,
            mipmapped: wantMipmaps
        )
        outDesc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        let effectiveStorageMode: MTLStorageMode = (storageMode == .shared && !device.hasUnifiedMemory) ? .managed : storageMode
        outDesc.storageMode = effectiveStorageMode

        guard let dstTexture = device.makeTexture(descriptor: outDesc) else {
            throw RenderEngineError.textureAllocationFailed
        }

        let queue = useBackgroundQueue ? backgroundCommandQueue : commandQueue
        let splitStages = max(dims.width, dims.height) > 2048
        guard let initialCmdBuffer = queue.makeCommandBuffer(),
              let initialEncoder = initialCmdBuffer.makeComputeCommandEncoder() else {
            Self.gpuLogger.error("render(\(dims.width)x\(dims.height)): failed to create Metal command buffer or compute encoder")
            throw RenderEngineError.commandBufferFailed
        }

        var committedBuffers: [MTLCommandBuffer] = []
        var currentCmdBuffer = initialCmdBuffer
        var currentEncoder: MTLComputeCommandEncoder? = initialEncoder
        defer {
            currentEncoder?.endEncoding()
        }

        let nextStageEncoder: (() throws -> MTLComputeCommandEncoder)? = splitStages ? {
            currentEncoder?.endEncoding()
            currentEncoder = nil
            currentCmdBuffer.commit()
            committedBuffers.append(currentCmdBuffer)
            guard let nextCB = queue.makeCommandBuffer(),
                  let nextEnc = nextCB.makeComputeCommandEncoder() else {
                Self.gpuLogger.error("render(\(dims.width)x\(dims.height)): failed to allocate stage Metal command buffer")
                throw RenderEngineError.commandBufferFailed
            }
            currentCmdBuffer = nextCB
            currentEncoder = nextEnc
            return nextEnc
        } : nil

        var workTextures: [MTLTexture] = []
        try encodePipeline(
            initialEncoder: initialEncoder,
            source: source,
            dstTexture: dstTexture,
            dims: dims,
            params: params,
            lut: lut,
            blindRecipe: blindRecipe,
            grainPhysics: grainPhysics,
            grainSeed: grainSeed,
            splitStages: splitStages,
            nextStageEncoder: nextStageEncoder,
            workTexProvider: { index in
                let workDesc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .rgba16Float,
                    width: dims.width,
                    height: dims.height,
                    mipmapped: false
                )
                workDesc.usage = [.shaderRead, .shaderWrite]
                workDesc.storageMode = .private
                while workTextures.count <= index {
                    guard let t = self.device.makeTexture(descriptor: workDesc) else {
                        throw RenderEngineError.textureAllocationFailed
                    }
                    workTextures.append(t)
                }
                return workTextures[index]
            },
            glowTexProvider: { _, w, h in
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .rgba16Float,
                    width: w,
                    height: h,
                    mipmapped: false
                )
                desc.usage = [.shaderRead, .shaderWrite]
                desc.storageMode = .private
                guard let t = self.device.makeTexture(descriptor: desc) else {
                    throw RenderEngineError.textureAllocationFailed
                }
                return t
            },
            softFineTexProvider: { _, w, h in
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .rgba16Float,
                    width: w,
                    height: h,
                    mipmapped: false
                )
                desc.usage = [.shaderRead, .shaderWrite]
                desc.storageMode = .private
                guard let t = self.device.makeTexture(descriptor: desc) else {
                    throw RenderEngineError.textureAllocationFailed
                }
                return t
            },
            highlightTexProvider: { _, w, h in
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .rg16Float,
                    width: w,
                    height: h,
                    mipmapped: false
                )
                desc.usage = [.shaderRead, .shaderWrite]
                desc.storageMode = .private
                guard let t = self.device.makeTexture(descriptor: desc) else {
                    throw RenderEngineError.textureAllocationFailed
                }
                return t
            }
        )

        currentEncoder?.endEncoding()
        currentEncoder = nil

        let needsMipmaps = dstTexture.mipmapLevelCount > 1
        let needsManagedSync = (dstTexture.storageMode == .managed)
        if needsMipmaps || needsManagedSync {
            let blitCmdBuffer: MTLCommandBuffer
            if splitStages {
                currentCmdBuffer.commit()
                committedBuffers.append(currentCmdBuffer)
                guard let nextCB = queue.makeCommandBuffer() else {
                    Self.gpuLogger.error("render(\(dims.width)x\(dims.height)): failed to allocate final blit Metal command buffer")
                    throw RenderEngineError.commandBufferFailed
                }
                blitCmdBuffer = nextCB
            } else {
                blitCmdBuffer = currentCmdBuffer
            }
            if let blit = blitCmdBuffer.makeBlitCommandEncoder() {
                if needsMipmaps {
                    blit.generateMipmaps(for: dstTexture)
                }
                if needsManagedSync {
                    blit.synchronize(resource: dstTexture)
                }
                blit.endEncoding()
            }
            blitCmdBuffer.commit()
            committedBuffers.append(blitCmdBuffer)
        } else {
            currentCmdBuffer.commit()
            committedBuffers.append(currentCmdBuffer)
        }

        for (stageIdx, cb) in committedBuffers.enumerated() {
            cb.waitUntilCompleted()
            if cb.status != .completed {
                throw Self.classifyCommandBufferError(
                    cb.error,
                    status: cb.status,
                    context: "render(stage \(stageIdx + 1)/\(committedBuffers.count), \(dims.width)x\(dims.height), bg=\(useBackgroundQueue))"
                )
            }
        }

        return dstTexture
    }

    /// Asynchronous, texture-pooled interactive preview render with GPU-computed histogram.
    /// Does not block the caller thread; invokes `completion` from Metal's completion handler.
    public func renderPreviewAsync(
        source: MTLTexture,
        params: EditParameters,
        lut: LUT3D?,
        grainPhysics: GrainPhysicsOptions = GrainPhysicsOptions(),
        grainSeed: UInt32 = 0,
        useWideGamutP3: Bool = false,
        completion: @escaping @Sendable (Result<(MTLTexture, HistogramData), Error>) -> Void
    ) {
        do {
            let dims = Self.computeOutputDimensions(
                sourceWidth: source.width,
                sourceHeight: source.height,
                geometry: params.geometry,
                targetMaxLongEdge: nil,
                maxTextureDimension: Self.maxTextureDimension(for: self.device)
            )

            let glowDims = Self.computeGlowDimensions(dims: dims)
            let needsSoftFine = params.silverDiffusion > 0.001
            let softFineDims = needsSoftFine
                ? Self.computeFineSoftDimensions(dims: dims)
                : (w: 1, h: 1)
            let needsHighlightGuided = params.highlights < -0.001
            let hiDims = needsHighlightGuided
                ? Self.computeHighlightDimensions(sourceWidth: source.width, sourceHeight: source.height)
                : (w: 1, h: 1)
            guard let histBuf = device.makeBuffer(length: histogramBufferLength, options: .storageModeShared) else {
                throw RenderEngineError.textureAllocationFailed
            }
            memset(histBuf.contents(), 0, histogramBufferLength)
            let thresholds = computeEffectiveClippingThresholds(
                params: params,
                lut: lut,
                useWideGamutP3: useWideGamutP3
            )

            previewLock.lock()
            var claimedSharedPool = false
            let usesSharedPool: Bool
            let dstTexture: MTLTexture
            let work0: MTLTexture
            let work1: MTLTexture
            let mistA: MTLTexture
            let mistB: MTLTexture
            let haloA: MTLTexture
            let haloB: MTLTexture
            let softFineA: MTLTexture
            let softFineB: MTLTexture
            let hiA: MTLTexture
            let hiB: MTLTexture
            do {
                if !isPreviewPoolInFlight {
                    usesSharedPool = true
                    isPreviewPoolInFlight = true
                    claimedSharedPool = true
                    dstTexture = try nextPreviewOutputTexture(width: dims.width, height: dims.height)
                    work0 = try ensureScratchTexture(&previewWorkTex0, width: dims.width, height: dims.height)
                    work1 = try ensureScratchTexture(&previewWorkTex1, width: dims.width, height: dims.height)
                    mistA = try ensureScratchTexture(&previewMistA, width: glowDims.w, height: glowDims.h)
                    mistB = try ensureScratchTexture(&previewMistB, width: glowDims.w, height: glowDims.h)
                    haloA = try ensureScratchTexture(&previewHaloA, width: glowDims.w, height: glowDims.h)
                    haloB = try ensureScratchTexture(&previewHaloB, width: glowDims.w, height: glowDims.h)
                    if needsSoftFine {
                        softFineA = try ensureScratchTexture(&previewSoftFineA, width: softFineDims.w, height: softFineDims.h)
                        softFineB = try ensureScratchTexture(&previewSoftFineB, width: softFineDims.w, height: softFineDims.h)
                    } else {
                        softFineA = mistA
                        softFineB = mistB
                    }
                    if needsHighlightGuided {
                        hiA = try ensureScratchTexture(&previewHiA, width: hiDims.w, height: hiDims.h, pixelFormat: .rg16Float)
                        hiB = try ensureScratchTexture(&previewHiB, width: hiDims.w, height: hiDims.h, pixelFormat: .rg16Float)
                    } else {
                        hiA = dummyHighlightABTexture
                        hiB = dummyHighlightABTexture
                    }
                } else {
                    usesSharedPool = false
                    var tmpOut: MTLTexture?
                    var tw0: MTLTexture?, tw1: MTLTexture?
                    var tmA: MTLTexture?, tmB: MTLTexture?, thA: MTLTexture?, thB: MTLTexture?
                    var tsfA: MTLTexture?, tsfB: MTLTexture?
                    var tHiA: MTLTexture?, tHiB: MTLTexture?
                    let outDesc = MTLTextureDescriptor.texture2DDescriptor(
                        pixelFormat: .rgba16Float,
                        width: dims.width,
                        height: dims.height,
                        mipmapped: false
                    )
                    outDesc.usage = [.shaderRead, .shaderWrite, .renderTarget]
                    outDesc.storageMode = .private
                    tmpOut = device.makeTexture(descriptor: outDesc)
                    guard let out = tmpOut else { throw RenderEngineError.textureAllocationFailed }
                    dstTexture = out
                    work0 = try ensureScratchTexture(&tw0, width: dims.width, height: dims.height)
                    work1 = try ensureScratchTexture(&tw1, width: dims.width, height: dims.height)
                    mistA = try ensureScratchTexture(&tmA, width: glowDims.w, height: glowDims.h)
                    mistB = try ensureScratchTexture(&tmB, width: glowDims.w, height: glowDims.h)
                    haloA = try ensureScratchTexture(&thA, width: glowDims.w, height: glowDims.h)
                    haloB = try ensureScratchTexture(&thB, width: glowDims.w, height: glowDims.h)
                    if needsSoftFine {
                        softFineA = try ensureScratchTexture(&tsfA, width: softFineDims.w, height: softFineDims.h)
                        softFineB = try ensureScratchTexture(&tsfB, width: softFineDims.w, height: softFineDims.h)
                    } else {
                        softFineA = mistA
                        softFineB = mistB
                    }
                    if needsHighlightGuided {
                        hiA = try ensureScratchTexture(&tHiA, width: hiDims.w, height: hiDims.h, pixelFormat: .rg16Float)
                        hiB = try ensureScratchTexture(&tHiB, width: hiDims.w, height: hiDims.h, pixelFormat: .rg16Float)
                    } else {
                        hiA = dummyHighlightABTexture
                        hiB = dummyHighlightABTexture
                    }
                }
                previewLock.unlock()
            } catch {
                if claimedSharedPool {
                    isPreviewPoolInFlight = false
                }
                previewLock.unlock()
                throw error
            }

            let releasePoolIfNeeded: @Sendable () -> Void = { [weak self] in
                guard usesSharedPool, let self = self else { return }
                self.previewLock.lock()
                self.isPreviewPoolInFlight = false
                self.previewLock.unlock()
            }

            guard let cmdBuffer = commandQueue.makeCommandBuffer(),
                  let encoder = cmdBuffer.makeComputeCommandEncoder() else {
                releasePoolIfNeeded()
                Self.gpuLogger.error("renderPreviewAsync(\(dims.width)x\(dims.height)): failed to create Metal command buffer or compute encoder")
                throw RenderEngineError.commandBufferFailed
            }

            let workPool = [work0, work1]
            let glowPool = [mistA, mistB, haloA, haloB]
            let softFinePool = [softFineA, softFineB]
            let hiPool = [hiA, hiB]

            do {
                try encodePipeline(
                    initialEncoder: encoder,
                    source: source,
                    dstTexture: dstTexture,
                    dims: dims,
                    params: params,
                    lut: lut,
                    blindRecipe: nil,
                    grainPhysics: grainPhysics,
                    grainSeed: grainSeed,
                    workTexProvider: { idx in workPool[idx] },
                    glowTexProvider: { slot, _, _ in glowPool[slot] },
                    softFineTexProvider: { slot, _, _ in softFinePool[slot] },
                    highlightTexProvider: { slot, _, _ in hiPool[slot] }
                )
            } catch {
                encoder.endEncoding()
                releasePoolIfNeeded()
                throw error
            }

            let gridW: UInt32 = 320
            let gridH: UInt32 = 240
            let bins = UInt32(histogramBins)
            var histUniforms = HistogramUniforms(
                gridInfo: SIMD4<UInt32>(gridW, gridH, bins, useWideGamutP3 ? 1 : 0),
                shadowThresholds: SIMD4<Float>(thresholds.shadow, 0),
                highlightThresholds: SIMD4<Float>(thresholds.highlight, 0)
            )

            encoder.setComputePipelineState(histogramPipeline)
            encoder.setTexture(dstTexture, index: 0)
            encoder.setBuffer(histBuf, offset: 0, index: 0)
            encoder.setBytes(&histUniforms, length: MemoryLayout<HistogramUniforms>.stride, index: 1)

            let histDispatch = Self.dispatchSizes(for: histogramPipeline, width: Int(gridW), height: Int(gridH))
            encoder.dispatchThreadgroups(histDispatch.groups, threadsPerThreadgroup: histDispatch.threadsPerGroup)

            encoder.endEncoding()

            let binCount = histogramBins
            let sampledTotal = Int(gridW * gridH)
            let capturedThresholds = thresholds
            let capturedWideGamutP3 = useWideGamutP3
            let previewDims = dims
            cmdBuffer.addCompletedHandler { buf in
                releasePoolIfNeeded()
                if buf.status != .completed {
                    let err = Self.classifyCommandBufferError(
                        buf.error,
                        status: buf.status,
                        context: "renderPreviewAsync(\(previewDims.width)x\(previewDims.height))"
                    )
                    completion(.failure(err))
                    return
                }
                let hist = Self.parseHistogramBuffer(
                    histBuf,
                    bins: binCount,
                    sampledTotal: sampledTotal,
                    thresholds: capturedThresholds,
                    isWideGamutP3: capturedWideGamutP3
                )
                completion(.success((dstTexture, hist)))
            }

            cmdBuffer.commit()
        } catch {
            completion(.failure(error))
        }
    }

    /// Logs exact Metal command buffer diagnostics (`domain`, `code`, `localizedDescription`, underlying error)
    /// and classifies recoverable GPU execution/reset faults (`InnocentVictim`, `Hang`/timeout, transient OOM,
    /// `notPermitted`, `deviceRemoved`) as `.transientGPUError` so interactive preview can retry transparently.
    static func classifyCommandBufferError(
        _ error: Error?,
        status: MTLCommandBufferStatus,
        context: String
    ) -> RenderEngineError {
        guard let nsErr = error as NSError? else {
            gpuLogger.error("\(context, privacy: .public) failed with status=\(status.rawValue, privacy: .public) error=nil")
            return .commandBufferFailed
        }

        let underlying = nsErr.userInfo[NSUnderlyingErrorKey] as? NSError
        let detail: String
        if let u = underlying {
            detail = "\(nsErr.domain)(\(nsErr.code)): \(nsErr.localizedDescription) [underlying \(u.domain)(\(u.code)): \(u.localizedDescription)]"
        } else {
            detail = "\(nsErr.domain)(\(nsErr.code)): \(nsErr.localizedDescription)"
        }
        gpuLogger.error("\(context, privacy: .public) failed with status=\(status.rawValue, privacy: .public) \(detail, privacy: .public)")

        var isTransient = false
        if nsErr.domain == MTLCommandBufferError.errorDomain,
           nsErr.code >= 0,
           let mtlCode = MTLCommandBufferError.Code(rawValue: UInt(nsErr.code)) {
            switch mtlCode {
            case .timeout, .internal, .notPermitted, .outOfMemory, .deviceRemoved:
                isTransient = true
            default:
                break
            }
        }
        if !isTransient {
            let desc = detail.lowercased()
            if desc.contains("innocentvictim")
                || desc.contains("victim of gpu")
                || desc.contains("gpu hang")
                || desc.contains("00000005")
                || desc.contains("00000003")
                || desc.contains("recovery") {
                isTransient = true
            }
        }
        if let u = underlying, !isTransient, (u.code == 3 || u.code == 5) {
            isTransient = true
        }

        return isTransient ? .transientGPUError(detail) : .commandBufferFailed
    }

    static func dispatchSizes(
        for pipeline: MTLComputePipelineState,
        width: Int,
        height: Int
    ) -> (groups: MTLSize, threadsPerGroup: MTLSize) {
        let maxThreads = max(1, pipeline.maxTotalThreadsPerThreadgroup)
        let w = max(1, min(pipeline.threadExecutionWidth, maxThreads))
        let h = max(1, maxThreads / w)
        let threadsPerGroup = MTLSize(width: w, height: h, depth: 1)
        let groups = MTLSize(
            width: (width + w - 1) / w,
            height: (height + h - 1) / h,
            depth: 1
        )
        return (groups, threadsPerGroup)
    }

    private static func computeGlowDimensions(dims: (width: Int, height: Int)) -> (w: Int, h: Int) {
        let longEdge = max(dims.width, dims.height)
        let targetLong = min(512, max(16, longEdge / 2))
        let scale = Double(targetLong) / Double(max(1, longEdge))
        return (
            w: max(16, Int((Double(dims.width) * scale).rounded())),
            h: max(16, Int((Double(dims.height) * scale).rounded()))
        )
    }

    private static func computeFineSoftDimensions(dims: (width: Int, height: Int)) -> (w: Int, h: Int) {
        let longEdge = max(dims.width, dims.height)
        let targetLong = min(1024, max(16, longEdge))
        let scale = Double(targetLong) / Double(max(1, longEdge))
        return (
            w: max(16, Int((Double(dims.width) * scale).rounded())),
            h: max(16, Int((Double(dims.height) * scale).rounded()))
        )
    }

    private static func computeHighlightDimensions(sourceWidth: Int, sourceHeight: Int) -> (w: Int, h: Int) {
        let longEdge = max(sourceWidth, sourceHeight)
        let targetLong = min(512, max(16, longEdge))
        let scale = Double(targetLong) / Double(max(1, longEdge))
        return (
            w: max(16, Int((Double(sourceWidth) * scale).rounded())),
            h: max(16, Int((Double(sourceHeight) * scale).rounded()))
        )
    }

    private func nextPreviewOutputTexture(width: Int, height: Int) throws -> MTLTexture {
        if previewOutputRing.count < 2 ||
            previewOutputRing[0].width != width ||
            previewOutputRing[0].height != height {
            previewOutputRing.removeAll(keepingCapacity: true)
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float,
                width: width,
                height: height,
                mipmapped: false
            )
            desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
            desc.storageMode = .private
            for _ in 0..<2 {
                guard let tex = device.makeTexture(descriptor: desc) else {
                    throw RenderEngineError.textureAllocationFailed
                }
                previewOutputRing.append(tex)
            }
            previewRingIndex = 0
        }
        let tex = previewOutputRing[previewRingIndex]
        previewRingIndex = (previewRingIndex + 1) % previewOutputRing.count
        return tex
    }

    private func ensureScratchTexture(
        _ slot: inout MTLTexture?,
        width: Int,
        height: Int,
        pixelFormat: MTLPixelFormat = .rgba16Float
    ) throws -> MTLTexture {
        if let existing = slot,
           existing.width == width,
           existing.height == height,
           existing.pixelFormat == pixelFormat {
            return existing
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw RenderEngineError.textureAllocationFailed
        }
        slot = tex
        return tex
    }

    private struct HistogramClipCounts {
        var shAll: Int = 0
        var hiAny: Int = 0
        var hiAll: Int = 0
        var hiR: Int = 0
        var hiG: Int = 0
        var hiB: Int = 0
    }

    private static let clippingAreaThreshold: Float = 0.0005 // 0.05%

    private static func normalizeHistogram(
        rBins: [Int],
        gBins: [Int],
        bBins: [Int],
        lBins: [Int],
        clipCounts: HistogramClipCounts,
        sampledTotal: Int,
        thresholds: ClippingThresholds,
        isWideGamutP3: Bool
    ) -> HistogramData {
        let bins = lBins.count
        let fullPeak = max(1, max(rBins.max() ?? 1, gBins.max() ?? 1, bBins.max() ?? 1, lBins.max() ?? 1))

        // Exclude outer ~4.5% shadow/highlight clipping walls from vertical auto-scale so dark silhouettes
        // or bright specular walls never squash midtones & highlights flat to the bottom axis.
        // Fall back to fullPeak when <5% of pixels fall inside the interior (e.g. uniform test frames).
        let edge = min(max(2, bins / 20), max(0, (bins - 4) / 2))
        var denom = Float(fullPeak)
        if bins > edge * 2 + 4 {
            var interiorLumaSum = 0
            var interiorCounts: [Int] = []
            interiorCounts.reserveCapacity((bins - edge * 2) * 4)
            for i in edge..<(bins - edge) {
                interiorLumaSum += lBins[i]
                interiorCounts.append(rBins[i])
                interiorCounts.append(gBins[i])
                interiorCounts.append(bBins[i])
                interiorCounts.append(lBins[i])
            }
            if interiorLumaSum >= max(1, sampledTotal / 20), !interiorCounts.isEmpty {
                interiorCounts.sort()
                let intMax = interiorCounts.last ?? 1
                let p98 = interiorCounts[Int(Double(interiorCounts.count - 1) * 0.98)]
                let robustPeak = min(Float(intMax), Float(max(p98, 1)) * 2.2)
                denom = max(1.0, min(Float(fullPeak), max(robustPeak, Float(intMax) * 0.35)))
            }
        }

        func norm(_ arr: [Int]) -> [Float] {
            arr.map { min(1.0, Float($0) / denom) }
        }

        let totalF = Float(max(1, sampledTotal))
        let shAllFrac = Float(clipCounts.shAll) / totalF
        let hiAnyFrac = Float(clipCounts.hiAny) / totalF
        let hiAllFrac = Float(clipCounts.hiAll) / totalF
        let hiRFrac = Float(clipCounts.hiR) / totalF
        let hiGFrac = Float(clipCounts.hiG) / totalF
        let hiBFrac = Float(clipCounts.hiB) / totalF

        let shadowClipped = shAllFrac >= clippingAreaThreshold
        let shadowClippedChannels: ClippingChannels = shadowClipped ? .all : []

        let highlightClipped = hiAnyFrac >= clippingAreaThreshold
        let highlightAllChannelsClipped = hiAllFrac >= clippingAreaThreshold
        var highlightClippedChannels: ClippingChannels = []
        if highlightClipped {
            if hiRFrac >= clippingAreaThreshold { highlightClippedChannels.insert(.red) }
            if hiGFrac >= clippingAreaThreshold { highlightClippedChannels.insert(.green) }
            if hiBFrac >= clippingAreaThreshold { highlightClippedChannels.insert(.blue) }
            if highlightClippedChannels.isEmpty {
                let maxC = max(clipCounts.hiR, max(clipCounts.hiG, clipCounts.hiB))
                if maxC > 0 {
                    if clipCounts.hiR == maxC { highlightClippedChannels.insert(.red) }
                    if clipCounts.hiG == maxC { highlightClippedChannels.insert(.green) }
                    if clipCounts.hiB == maxC { highlightClippedChannels.insert(.blue) }
                }
            }
        }

        return HistogramData(
            red: norm(rBins),
            green: norm(gBins),
            blue: norm(bBins),
            luma: norm(lBins),
            shadowClipped: shadowClipped,
            highlightClipped: highlightClipped,
            shadowClippedChannels: shadowClippedChannels,
            highlightClippedChannels: highlightClippedChannels,
            highlightAllChannelsClipped: highlightAllChannelsClipped,
            shadowClippedFraction: shAllFrac,
            highlightClippedFraction: hiAnyFrac,
            thresholds: thresholds,
            isWideGamutP3: isWideGamutP3
        )
    }

    private static func parseHistogramBuffer(
        _ buffer: MTLBuffer,
        bins: Int,
        sampledTotal: Int,
        thresholds: ClippingThresholds,
        isWideGamutP3: Bool
    ) -> HistogramData {
        let ptr = buffer.contents().bindMemory(to: UInt32.self, capacity: bins * 4 + 6)
        var rBins = [Int](repeating: 0, count: bins)
        var gBins = [Int](repeating: 0, count: bins)
        var bBins = [Int](repeating: 0, count: bins)
        var lBins = [Int](repeating: 0, count: bins)

        for i in 0..<bins {
            rBins[i] = Int(ptr[i])
            gBins[i] = Int(ptr[bins + i])
            bBins[i] = Int(ptr[bins * 2 + i])
            lBins[i] = Int(ptr[bins * 3 + i])
        }
        let clipBase = bins * 4
        let clipCounts = HistogramClipCounts(
            shAll: Int(ptr[clipBase]),
            hiAny: Int(ptr[clipBase + 1]),
            hiAll: Int(ptr[clipBase + 2]),
            hiR: Int(ptr[clipBase + 3]),
            hiG: Int(ptr[clipBase + 4]),
            hiB: Int(ptr[clipBase + 5])
        )

        return normalizeHistogram(
            rBins: rBins,
            gBins: gBins,
            bBins: bBins,
            lBins: lBins,
            clipCounts: clipCounts,
            sampledTotal: sampledTotal,
            thresholds: thresholds,
            isWideGamutP3: isWideGamutP3
        )
    }

    private func encodePipeline(
        initialEncoder: MTLComputeCommandEncoder,
        source: MTLTexture,
        dstTexture: MTLTexture,
        dims: (width: Int, height: Int),
        params: EditParameters,
        lut: LUT3D?,
        blindRecipe: BlindDevelopRecipe?,
        grainPhysics: GrainPhysicsOptions,
        grainSeed: UInt32,
        splitStages: Bool = false,
        nextStageEncoder: (() throws -> MTLComputeCommandEncoder)? = nil,
        workTexProvider: (Int) throws -> MTLTexture,
        glowTexProvider: (Int, Int, Int) throws -> MTLTexture,
        softFineTexProvider: (Int, Int, Int) throws -> MTLTexture,
        highlightTexProvider: (Int, Int, Int) throws -> MTLTexture
    ) throws {
        var encoder = initialEncoder
        let curveTex = try getOrBuildCurveTexture(curves: params.curves)
        let lutTex: MTLTexture
        if let lut = lut {
            lutTex = try getOrBuildLUTTexture(lut: lut)
        } else {
            lutTex = dummyLUTTexture
        }

        let straightenRad = params.geometry.straightenDegrees * Float.pi / 180.0
        let wbGain: SIMD4<Float>
        switch params.colorBalanceMode {
        case .cmy:
            let r = exp2(-params.filterC * 0.55)
            let g = exp2(-params.filterM * 0.55)
            let b = exp2(-params.filterY * 0.55)
            let lumaNorm = max(0.2, 0.2126 * r + 0.7152 * g + 0.0722 * b)
            wbGain = SIMD4<Float>(r / lumaNorm, g / lumaNorm, b / lumaNorm, 1.0)
        case .tempTint:
            let r = exp2(params.temperature * 0.65 + params.tint * 0.18)
            let g = exp2(-params.tint * 0.36)
            let b = exp2(-params.temperature * 0.65 + params.tint * 0.18)
            let lumaNorm = max(0.2, 0.2126 * r + 0.7152 * g + 0.0722 * b)
            wbGain = SIMD4<Float>(r / lumaNorm, g / lumaNorm, b / lumaNorm, 1.0)
        }

        let selectedStock = CuratedFilmCatalog.stock(for: params.filmLUT.selectedPresetID)
        let isBWStock = selectedStock?.category == .blackAndWhite
        let processCode: Float = selectedStock?.process.shaderCode ?? 0.0
        let effectiveLUTIntensity: Float = isBWStock ? 1.0 : params.filmLUT.intensity
        let lutModeFlag: Float = (lut == nil) ? 0.0 : (isBWStock ? 2.0 : 1.0)
        let stockExposureEV: Float = (lut == nil) ? 0.0 : ((selectedStock?.exposureBiasEV ?? 0.0) * effectiveLUTIntensity)
        let halationActive = params.halation.intensity > 0.001
        let scannerToneActive = params.scannerTone > 0.001
        let silverDiffusionActive = params.silverDiffusion > 0.001
        let paperDiffusionActive = params.silverDiffusion > 0.015
        let hasOpticalPostPasses = scannerToneActive
            || (params.mist > 0.001)
            || halationActive
            || silverDiffusionActive
        let grainActive = (params.grain.profile != .none) && (params.grain.intensity > 0.0001)
        let inlineGrainFlag: Float = (grainActive && !hasOpticalPostPasses && !splitStages) ? 1.0 : 0.0
        let grainSeedFloat: Float = grainSeed == 0 ? 0.0 : Float(grainSeed % 16_777_215) + 1.0

        let shoulderBlend: Float = (lut != nil) ? max(0.0, min(1.0, effectiveLUTIntensity)) : 0.0
        let targetP: Float
        let targetQ: Float
        let targetW: Float
        switch Int(processCode.rounded()) {
        case 1:
            targetP = 1.27; targetQ = 1.38; targetW = 6.5
        case 2:
            targetP = 1.26; targetQ = 1.36; targetW = 6.2
        case 3:
            targetP = 1.36; targetQ = 1.72; targetW = 3.9
        case 4:
            targetP = 1.31; targetQ = 1.48; targetW = 4.6
        case 5:
            targetP = 1.31; targetQ = 1.42; targetW = 6.4
        default:
            targetP = 1.38; targetQ = 1.45; targetW = 5.5
        }
        let filmP = 1.38 + (targetP - 1.38) * shoulderBlend
        let filmQ = 1.45 + (targetQ - 1.45) * shoulderBlend
        let filmW = 5.50 + (targetW - 5.50) * shoulderBlend
        let pq = Double(filmP) * Double(filmQ)
        let u0q = pow(0.18, pq)
        let uWq = pow(Double(filmW), pq)
        let m0q = pow(0.18, Double(filmQ))
        let filmK = Float((1.0 - m0q) / max(m0q / u0q - 1.0 / uWq, 1e-5))
        let filmScale = Float(pow(1.0 + Double(filmK) / uWq, 1.0 / Double(filmQ)))

        var uniforms = ProcessUniforms(
            basic0: SIMD4<Float>(params.exposure, params.contrast, params.highlights, params.shadows),
            basic1: SIMD4<Float>(params.saturation, params.temperature, params.tint, straightenRad),
            split0: SIMD4<Float>(
                params.splitToning.shadowHue,
                params.splitToning.shadowSaturation,
                params.splitToning.highlightHue,
                params.splitToning.highlightSaturation
            ),
            split1: SIMD4<Float>(
                params.splitToning.balance,
                effectiveLUTIntensity,
                Float(lut?.size ?? 2),
                Float(params.filmLUT.inputSpace.shaderCode)
            ),
            lutMin: SIMD4<Float>(
                lut?.domainMin.x ?? 0,
                lut?.domainMin.y ?? 0,
                lut?.domainMin.z ?? 0,
                lutModeFlag
            ),
            lutMax: SIMD4<Float>(
                lut?.domainMax.x ?? 1,
                lut?.domainMax.y ?? 1,
                lut?.domainMax.z ?? 1,
                Float(params.geometry.rotationSteps90)
            ),
            grain0: SIMD4<Float>(
                params.grain.profile == .none ? 0.0 : params.grain.intensity,
                params.grain.size,
                params.grain.roughness,
                (isBWStock || params.grain.profile.isMonochrome) ? 0.0 : params.grain.chromaAmount
            ),
            cropRect: SIMD4<Float>(
                params.geometry.cropX,
                params.geometry.cropY,
                params.geometry.cropWidth,
                params.geometry.cropHeight
            ),
            dimensions: SIMD4<Float>(
                Float(source.width),
                Float(source.height),
                Float(dims.width),
                Float(dims.height)
            ),
            wbGain: wbGain,
            grainPhysics: SIMD4<Float>(
                grainPhysics.enableMultiLayerNPS ? 1.0 : 0.0,
                grainPhysics.enableCrowdedEmulsions ? 1.0 : 0.0,
                grainPhysics.enableEmulsionMTF ? 1.0 : 0.0,
                grainPhysics.enableExposureCoupling ? 1.0 : 0.0
            ),
            optics0: SIMD4<Float>(
                params.fade,
                params.vignette,
                inlineGrainFlag,
                LightLeakEngine.emulsionKnee
            ),
            optics1: SIMD4<Float>(
                max(0.0, min(1.0, params.silverDiffusion)),
                (blindRecipe?.lightLeak.isActive == true) ? 1.0 : 0.0,
                LightLeakEngine.fieldMargin,
                Float((blindRecipe?.seed ?? 0) % 65521) + 1.0
            ),
            film0: SIMD4<Float>(
                processCode,
                grainSeedFloat,
                halationActive ? 1.0 : 0.0,
                stockExposureEV
            ),
            film1: SIMD4<Float>(
                filmK,
                filmScale,
                Float(lut?.flags ?? 0),
                8.0
            ),
            optics2: SIMD4<Float>(
                max(0.0, min(1.0, params.lensCharacter)),
                max(0.0, min(1.0, params.scannerTone)),
                0.0,
                0.0
            )
        )

        func runBlurPasses(texA: MTLTexture, texB: MTLTexture, width: Int, height: Int, radii: [Float]) {
            let blurDispatch = Self.dispatchSizes(for: halationBlurPipeline, width: width, height: height)
            encoder.setComputePipelineState(halationBlurPipeline)
            for radius in radii {
                var blurH = SIMD4<Float>(radius, 0, Float(width), Float(height))
                encoder.setTexture(texA, index: 0)
                encoder.setTexture(texB, index: 1)
                encoder.setBytes(&blurH, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(blurDispatch.groups, threadsPerThreadgroup: blurDispatch.threadsPerGroup)

                var blurV = SIMD4<Float>(0, radius, Float(width), Float(height))
                encoder.setTexture(texB, index: 0)
                encoder.setTexture(texA, index: 1)
                encoder.setBytes(&blurV, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(blurDispatch.groups, threadsPerThreadgroup: blurDispatch.threadsPerGroup)
            }
        }

        // Pre-pass: Physical 35mm Light-Leak Exposure Field (low-res canonical space -> smear -> 4-scale scattering PSF)
        var leakFieldTexture: MTLTexture = dummyLeakTexture
        if let recipe = blindRecipe, recipe.lightLeak.isActive {
            let srcLong = max(source.width, source.height)
            let srcShort = max(1, min(source.width, source.height))
            let canAspect = max(1.0, Float(srcLong) / Float(srcShort))
            let leakW = 512
            let leakH = max(64, Int((Double(leakW) / Double(canAspect)).rounded()))

            func makeLeakScratch() throws -> MTLTexture {
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .rgba16Float,
                    width: leakW,
                    height: leakH,
                    mipmapped: false
                )
                desc.usage = [.shaderRead, .shaderWrite]
                desc.storageMode = .private
                guard let t = device.makeTexture(descriptor: desc) else {
                    throw RenderEngineError.textureAllocationFailed
                }
                return t
            }

            var leakRun = try makeLeakScratch()
            var leakTmp = try makeLeakScratch()
            let leakAccA = try makeLeakScratch()
            let leakAccB = try makeLeakScratch()

            var leakUniforms = recipe.lightLeak.toGPU(isBW: isBWStock, aspect: canAspect)
            var leakDims = SIMD4<Float>(Float(leakW), Float(leakH), 0, 0)

            // 1. Render raw aperture / camera-chamber exposure field
            let leakRenderDispatch = Self.dispatchSizes(for: lightLeakRenderPipeline, width: leakW, height: leakH)
            encoder.setComputePipelineState(lightLeakRenderPipeline)
            encoder.setTexture(leakRun, index: 0)
            encoder.setBytes(&leakUniforms, length: MemoryLayout<LightLeakFieldGPU>.stride, index: 0)
            encoder.setBytes(&leakDims, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
            encoder.dispatchThreadgroups(leakRenderDispatch.groups, threadsPerThreadgroup: leakRenderDispatch.threadsPerGroup)

            // 2. Optional 1D film-advance smear along transport axis
            if recipe.lightLeak.hasSmear {
                let leakSmearDispatch = Self.dispatchSizes(for: lightLeakSmearPipeline, width: leakW, height: leakH)
                encoder.setComputePipelineState(lightLeakSmearPipeline)
                encoder.setTexture(leakRun, index: 0)
                encoder.setTexture(leakTmp, index: 1)
                encoder.setBytes(&leakUniforms, length: MemoryLayout<LightLeakFieldGPU>.stride, index: 0)
                encoder.setBytes(&leakDims, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                encoder.dispatchThreadgroups(leakSmearDispatch.groups, threadsPerThreadgroup: leakSmearDispatch.threadsPerGroup)
                swap(&leakRun, &leakTmp)
            }

            // 3. Multi-scale optical scattering PSF (4 cascaded Nyquist-safe blur scales)
            let bScale = max(0.35, recipe.lightLeak.blurScale)
            let psfW = recipe.lightLeak.psfWeights
            let leakAccDispatch = Self.dispatchSizes(for: lightLeakAccumulatePipeline, width: leakW, height: leakH)

            func accumulateLeak(accIn: MTLTexture, src: MTLTexture, accOut: MTLTexture, weight: Float, clear: Bool) {
                var accParams = SIMD4<Float>(weight, clear ? 1.0 : 0.0, Float(leakW), Float(leakH))
                encoder.setComputePipelineState(lightLeakAccumulatePipeline)
                encoder.setTexture(accIn, index: 0)
                encoder.setTexture(src, index: 1)
                encoder.setTexture(accOut, index: 2)
                encoder.setBytes(&accParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(leakAccDispatch.groups, threadsPerThreadgroup: leakAccDispatch.threadsPerGroup)
            }

            runBlurPasses(texA: leakRun, texB: leakTmp, width: leakW, height: leakH, radii: [0.65 * bScale])
            accumulateLeak(accIn: leakRun, src: leakRun, accOut: leakAccA, weight: psfW.x, clear: true)

            runBlurPasses(texA: leakRun, texB: leakTmp, width: leakW, height: leakH, radii: [1.55 * bScale])
            accumulateLeak(accIn: leakAccA, src: leakRun, accOut: leakAccB, weight: psfW.y, clear: false)

            runBlurPasses(texA: leakRun, texB: leakTmp, width: leakW, height: leakH, radii: [2.35 * bScale, 2.35 * bScale])
            accumulateLeak(accIn: leakAccB, src: leakRun, accOut: leakAccA, weight: psfW.z, clear: false)

            runBlurPasses(texA: leakRun, texB: leakTmp, width: leakW, height: leakH, radii: [4.10 * bScale, 4.10 * bScale])
            accumulateLeak(accIn: leakAccA, src: leakRun, accOut: leakAccB, weight: psfW.w, clear: false)

            leakFieldTexture = leakAccB
        }

        // Pre-pass: <=512px 2nd-Order Fast Guided Filter in log scene-linear luminance for Highlights < 0
        // (zero full-res copy, <2MB .private .rg16Float VRAM, resolution-invariant across 512..8256px)
        var highlightABTexture: MTLTexture = dummyHighlightABTexture
        if params.highlights < -0.001 {
            let hiDims = Self.computeHighlightDimensions(sourceWidth: source.width, sourceHeight: source.height)
            let hiA = try highlightTexProvider(0, hiDims.w, hiDims.h)
            let hiB = try highlightTexProvider(1, hiDims.w, hiDims.h)
            let hiScale = Float(max(hiDims.w, hiDims.h)) / 512.0
            let hiRadii: [Float] = [max(0.5, 1.5 * hiScale), max(0.5, 3.0 * hiScale)]

            let prepDispatch = Self.dispatchSizes(for: highlightPreparePipeline, width: hiDims.w, height: hiDims.h)
            var hiPrepParams = SIMD4<Float>(Float(hiDims.w), Float(hiDims.h), exp2(params.exposure), 0)
            var hiWB = wbGain
            encoder.setComputePipelineState(highlightPreparePipeline)
            encoder.setTexture(source, index: 0)
            encoder.setTexture(hiA, index: 1)
            encoder.setBytes(&hiPrepParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.setBytes(&hiWB, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
            encoder.dispatchThreadgroups(prepDispatch.groups, threadsPerThreadgroup: prepDispatch.threadsPerGroup)

            runBlurPasses(texA: hiA, texB: hiB, width: hiDims.w, height: hiDims.h, radii: hiRadii)

            let abDispatch = Self.dispatchSizes(for: clarityABPipeline, width: hiDims.w, height: hiDims.h)
            var abParams = SIMD4<Float>(0.28, Float(hiDims.w), Float(hiDims.h), 0)
            encoder.setComputePipelineState(clarityABPipeline)
            encoder.setTexture(hiA, index: 0)
            encoder.setTexture(hiB, index: 1)
            encoder.setBytes(&abParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.dispatchThreadgroups(abDispatch.groups, threadsPerThreadgroup: abDispatch.threadsPerGroup)

            runBlurPasses(texA: hiB, texB: hiA, width: hiDims.w, height: hiDims.h, radii: hiRadii)
            highlightABTexture = hiB
        }

        enum PostPass {
            case scannerTone, mist, halation, silverDiffusion, grain, paperDiffusion, blind
        }

        var activePasses: [PostPass] = []
        if scannerToneActive { activePasses.append(.scannerTone) }
        if params.mist > 0.001 { activePasses.append(.mist) }
        if halationActive { activePasses.append(.halation) }
        if silverDiffusionActive { activePasses.append(.silverDiffusion) }
        if grainActive && (hasOpticalPostPasses || splitStages) { activePasses.append(.grain) }
        if paperDiffusionActive { activePasses.append(.paperDiffusion) }
        if let r = blindRecipe,
           (r.unevenStrength > 0.001 || r.dustCount > 0 || r.fiberCount > 0 || r.scratchCount > 0 || r.remjetStrength > 0.001) {
            activePasses.append(.blind)
        }

        let processTarget: MTLTexture
        if activePasses.isEmpty {
            processTarget = dstTexture
        } else {
            processTarget = try workTexProvider(0)
        }

        let processDispatch = Self.dispatchSizes(for: computePipeline, width: dims.width, height: dims.height)
        encoder.setComputePipelineState(computePipeline)
        encoder.setTexture(source, index: 0)
        encoder.setTexture(processTarget, index: 1)
        encoder.setTexture(curveTex, index: 2)
        encoder.setTexture(lutTex, index: 3)
        encoder.setTexture(leakFieldTexture, index: 4)
        encoder.setTexture(highlightABTexture, index: 5)
        encoder.setBytes(&uniforms, length: MemoryLayout<ProcessUniforms>.stride, index: 0)

        encoder.dispatchThreadgroups(processDispatch.groups, threadsPerThreadgroup: processDispatch.threadsPerGroup)

        // Stage A -> Stage B boundary for >2048px renders so each stage commits in its own command buffer
        if splitStages, !activePasses.isEmpty, let makeNext = nextStageEncoder {
            encoder = try makeNext()
        }

        let glowDims = Self.computeGlowDimensions(dims: dims)

        var currentInput = processTarget
        for (idx, pass) in activePasses.enumerated() {
            let isLast = (idx == activePasses.count - 1)
            let target: MTLTexture = isLast ? dstTexture : try workTexProvider((idx + 1) % 2)

            if splitStages, idx > 0, (pass == .silverDiffusion || pass == .grain || pass == .paperDiffusion || pass == .blind), let makeNext = nextStageEncoder {
                encoder = try makeNext()
            }

            switch pass {
            case .scannerTone:
                let clarW = glowDims.w
                let clarH = glowDims.h
                let clarA = try glowTexProvider(0, clarW, clarH)
                let clarB = try glowTexProvider(1, clarW, clarH)

                let prepDispatch = Self.dispatchSizes(for: clarityPreparePipeline, width: clarW, height: clarH)
                var prepParams = SIMD4<Float>(Float(clarW), Float(clarH), 0, 0)
                encoder.setComputePipelineState(clarityPreparePipeline)
                encoder.setTexture(currentInput, index: 0)
                encoder.setTexture(clarA, index: 1)
                encoder.setBytes(&prepParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(prepDispatch.groups, threadsPerThreadgroup: prepDispatch.threadsPerGroup)

                runBlurPasses(texA: clarA, texB: clarB, width: clarW, height: clarH, radii: [1.4, 2.8])

                let abDispatch = Self.dispatchSizes(for: clarityABPipeline, width: clarW, height: clarH)
                var abParams = SIMD4<Float>(0.0055, Float(clarW), Float(clarH), 0)
                encoder.setComputePipelineState(clarityABPipeline)
                encoder.setTexture(clarA, index: 0)
                encoder.setTexture(clarB, index: 1)
                encoder.setBytes(&abParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(abDispatch.groups, threadsPerThreadgroup: abDispatch.threadsPerGroup)

                runBlurPasses(texA: clarB, texB: clarA, width: clarW, height: clarH, radii: [1.4, 2.8])

                let compDispatch = Self.dispatchSizes(for: clarityCompositePipeline, width: dims.width, height: dims.height)
                let effectiveScannerTone = max(0.0, min(1.0, params.scannerTone))
                var compParams = SIMD4<Float>(0, Float(dims.width), Float(dims.height), effectiveScannerTone)
                encoder.setComputePipelineState(clarityCompositePipeline)
                encoder.setTexture(currentInput, index: 0)
                encoder.setTexture(clarB, index: 1)
                encoder.setTexture(target, index: 2)
                encoder.setBytes(&compParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(compDispatch.groups, threadsPerThreadgroup: compDispatch.threadsPerGroup)

            case .silverDiffusion:
                let s = max(0.0, min(1.0, params.silverDiffusion))
                let outLong = Float(max(dims.width, dims.height))
                let filmPx = outLong / 2200.0

                // 1) Dual-scale linear-light Frieser exponential turbidity skirts (anchored to 35mm virtual film units)
                let fineDims = Self.computeFineSoftDimensions(dims: dims)
                let fineW = fineDims.w, fineH = fineDims.h
                let fineA = try softFineTexProvider(0, fineW, fineH)
                let fineB = try softFineTexProvider(1, fineW, fineH)

                let finePrepDispatch = Self.dispatchSizes(for: silverSkirtPreparePipeline, width: fineW, height: fineH)
                var finePrepParams = SIMD4<Float>(Float(fineW), Float(fineH), 0, 0)
                encoder.setComputePipelineState(silverSkirtPreparePipeline)
                encoder.setTexture(currentInput, index: 0)
                encoder.setTexture(fineA, index: 1)
                encoder.setBytes(&finePrepParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(finePrepDispatch.groups, threadsPerThreadgroup: finePrepDispatch.threadsPerGroup)

                let fineFilmPx = Float(max(fineW, fineH)) / 2200.0
                let rMid1 = min(2.40, max(0.08, fineFilmPx * (1.20 + 2.40 * s)))
                let rMid2 = min(4.80, max(0.14, fineFilmPx * (2.40 + 4.80 * s)))
                runBlurPasses(texA: fineA, texB: fineB, width: fineW, height: fineH, radii: [rMid1, rMid2])

                let wideW = glowDims.w, wideH = glowDims.h
                let wideA = try glowTexProvider(0, wideW, wideH)
                let wideB = try glowTexProvider(1, wideW, wideH)

                let widePrepDispatch = Self.dispatchSizes(for: silverSkirtPreparePipeline, width: wideW, height: wideH)
                var widePrepParams = SIMD4<Float>(Float(wideW), Float(wideH), 0, 0)
                encoder.setComputePipelineState(silverSkirtPreparePipeline)
                encoder.setTexture(currentInput, index: 0)
                encoder.setTexture(wideA, index: 1)
                encoder.setBytes(&widePrepParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(widePrepDispatch.groups, threadsPerThreadgroup: widePrepDispatch.threadsPerGroup)

                let wideFilmPx = Float(max(wideW, wideH)) / 2200.0
                let rWide1 = min(2.80, max(0.12, wideFilmPx * (3.20 + 6.40 * s)))
                let rWide2 = min(5.60, max(0.20, wideFilmPx * (6.40 + 12.80 * s)))
                runBlurPasses(texA: wideA, texB: wideB, width: wideW, height: wideH, radii: [rWide1, rWide2])

                // 2) Full-res Nyquist-safe cascaded separable linear-light optical core
                let targetSigma = filmPx * (1.55 * s + 2.65 * s * s)
                let passUnitSigma: Float = 1.45
                var remainingVar = targetSigma * targetSigma
                var radii: [Float] = []
                var maxStep: Float = 1.05
                while remainingVar > 0.002 && radii.count < 5 {
                    let idealR = sqrt(remainingVar) / passUnitSigma
                    let r = min(idealR, maxStep)
                    radii.append(r)
                    let passSigma = r * passUnitSigma
                    remainingVar -= passSigma * passSigma
                    maxStep *= 2.0
                }
                if radii.isEmpty {
                    radii.append(max(0.02, targetSigma / passUnitSigma))
                }

                let work0Ref = try workTexProvider(0)
                let midTex: MTLTexture = (target === dstTexture)
                    ? ((currentInput === work0Ref) ? try workTexProvider(1) : work0Ref)
                    : dstTexture
                let coreBlurDispatch = Self.dispatchSizes(for: silverCoreBlurPipeline, width: dims.width, height: dims.height)
                encoder.setComputePipelineState(silverCoreBlurPipeline)
                for (pIdx, radius) in radii.enumerated() {
                    let passSrc = (pIdx == 0) ? currentInput : midTex
                    var blurH = SIMD4<Float>(radius, 0, pIdx == 0 ? 1.0 : 0.0, 0)
                    encoder.setTexture(passSrc, index: 0)
                    encoder.setTexture(target, index: 1)
                    encoder.setBytes(&blurH, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                    encoder.dispatchThreadgroups(coreBlurDispatch.groups, threadsPerThreadgroup: coreBlurDispatch.threadsPerGroup)

                    var blurV = SIMD4<Float>(0, radius, 0.0, 0)
                    encoder.setTexture(target, index: 0)
                    encoder.setTexture(midTex, index: 1)
                    encoder.setBytes(&blurV, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                    encoder.dispatchThreadgroups(coreBlurDispatch.groups, threadsPerThreadgroup: coreBlurDispatch.threadsPerGroup)
                }

                // 3) Convex linear-light Frieser core + dual-skirt composite (strictly monotonic, zero halo)
                let frieserDispatch = Self.dispatchSizes(for: silverFrieserCompositePipeline, width: dims.width, height: dims.height)
                var frieserParams = SIMD4<Float>(s, isBWStock ? 1.0 : 0.0, 0.0, 0.0)
                encoder.setComputePipelineState(silverFrieserCompositePipeline)
                encoder.setTexture(currentInput, index: 0)
                encoder.setTexture(midTex, index: 1)
                encoder.setTexture(fineA, index: 2)
                encoder.setTexture(wideA, index: 3)
                encoder.setTexture(target, index: 4)
                encoder.setBytes(&frieserParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(frieserDispatch.groups, threadsPerThreadgroup: frieserDispatch.threadsPerGroup)

            case .mist:
                let mistW = glowDims.w
                let mistH = glowDims.h
                let mistA = try glowTexProvider(0, mistW, mistH)
                let mistB = try glowTexProvider(1, mistW, mistH)

                let mistExtractDispatch = Self.dispatchSizes(for: halationExtractPipeline, width: mistW, height: mistH)
                var mistExtract = SIMD4<Float>(0.28, Float(mistW), Float(mistH), isBWStock ? 4.0 : 3.0)
                encoder.setComputePipelineState(halationExtractPipeline)
                encoder.setTexture(currentInput, index: 0)
                encoder.setTexture(mistA, index: 1)
                encoder.setBytes(&mistExtract, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(mistExtractDispatch.groups, threadsPerThreadgroup: mistExtractDispatch.threadsPerGroup)

                runBlurPasses(texA: mistA, texB: mistB, width: mistW, height: mistH, radii: [1.6, 3.2])

                let mistCompDispatch = Self.dispatchSizes(for: halationCompositePipeline, width: dims.width, height: dims.height)
                var mistComp = SIMD4<Float>(params.mist * 0.55, Float(dims.width), Float(dims.height), halationActive ? 1.0 : 0.0)
                encoder.setComputePipelineState(halationCompositePipeline)
                encoder.setTexture(currentInput, index: 0)
                encoder.setTexture(mistA, index: 1)
                encoder.setTexture(target, index: 2)
                encoder.setBytes(&mistComp, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(mistCompDispatch.groups, threadsPerThreadgroup: mistCompDispatch.threadsPerGroup)

            case .halation:
                let haloW = glowDims.w
                let haloH = glowDims.h
                let haloA = try glowTexProvider(2, haloW, haloH)
                let haloB = try glowTexProvider(3, haloW, haloH)

                let haloExtractDispatch = Self.dispatchSizes(for: halationExtractPipeline, width: haloW, height: haloH)
                let modeCode: Float = isBWStock ? 2.0 : (params.halation.mode == .bloom ? 1.0 : 0.0)
                var extractParams = SIMD4<Float>(params.halation.threshold, Float(haloW), Float(haloH), modeCode)
                encoder.setComputePipelineState(halationExtractPipeline)
                encoder.setTexture(currentInput, index: 0)
                encoder.setTexture(haloA, index: 1)
                encoder.setBytes(&extractParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(haloExtractDispatch.groups, threadsPerThreadgroup: haloExtractDispatch.threadsPerGroup)

                let r = max(0.5, params.halation.radius)
                runBlurPasses(texA: haloA, texB: haloB, width: haloW, height: haloH, radii: [r * 0.65, r * 1.25])

                let haloCompDispatch = Self.dispatchSizes(for: halationCompositePipeline, width: dims.width, height: dims.height)
                var compParams = SIMD4<Float>(params.halation.intensity, Float(dims.width), Float(dims.height), 0)
                encoder.setComputePipelineState(halationCompositePipeline)
                encoder.setTexture(currentInput, index: 0)
                encoder.setTexture(haloA, index: 1)
                encoder.setTexture(target, index: 2)
                encoder.setBytes(&compParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.dispatchThreadgroups(haloCompDispatch.groups, threadsPerThreadgroup: haloCompDispatch.threadsPerGroup)

            case .grain:
                let pixelCount = dims.width * dims.height
                if splitStages, pixelCount > 16_000_000, let makeNext = nextStageEncoder {
                    let stripCount = 4
                    let rawRows = (dims.height + stripCount - 1) / stripCount
                    let rowsPerStrip = max(32, ((rawRows + 31) / 32) * 32)
                    var yStart = 0
                    var stripIndex = 0
                    while yStart < dims.height {
                        let yEnd = min(dims.height, yStart + rowsPerStrip)
                        let stripH = yEnd - yStart
                        if stripIndex > 0 {
                            encoder = try makeNext()
                        }
                        var stripUniforms = uniforms
                        stripUniforms.optics2.z = Float(yStart)
                        stripUniforms.optics2.w = Float(yEnd)
                        let stripDispatch = Self.dispatchSizes(for: filmGrainPipeline, width: dims.width, height: stripH)
                        encoder.setComputePipelineState(filmGrainPipeline)
                        encoder.setTexture(currentInput, index: 0)
                        encoder.setTexture(target, index: 1)
                        encoder.setBytes(&stripUniforms, length: MemoryLayout<ProcessUniforms>.stride, index: 0)
                        encoder.dispatchThreadgroups(stripDispatch.groups, threadsPerThreadgroup: stripDispatch.threadsPerGroup)
                        yStart = yEnd
                        stripIndex += 1
                    }
                } else {
                    let grainDispatch = Self.dispatchSizes(for: filmGrainPipeline, width: dims.width, height: dims.height)
                    encoder.setComputePipelineState(filmGrainPipeline)
                    encoder.setTexture(currentInput, index: 0)
                    encoder.setTexture(target, index: 1)
                    encoder.setBytes(&uniforms, length: MemoryLayout<ProcessUniforms>.stride, index: 0)
                    encoder.dispatchThreadgroups(grainDispatch.groups, threadsPerThreadgroup: grainDispatch.threadsPerGroup)
                }

            case .paperDiffusion:
                let s = max(0.0, min(1.0, params.silverDiffusion))
                let isBWFlag: Float = isBWStock ? 1.0 : 0.0
                let pixelCount = dims.width * dims.height
                if splitStages, pixelCount > 16_000_000, let makeNext = nextStageEncoder {
                    let stripCount = 4
                    let rawRows = (dims.height + stripCount - 1) / stripCount
                    let rowsPerStrip = max(32, ((rawRows + 31) / 32) * 32)
                    var yStart = 0
                    var stripIndex = 0
                    while yStart < dims.height {
                        let yEnd = min(dims.height, yStart + rowsPerStrip)
                        let stripH = yEnd - yStart
                        if stripIndex > 0 {
                            encoder = try makeNext()
                        }
                        var paperParams = SIMD4<Float>(s, isBWFlag, Float(yStart), Float(yEnd))
                        let stripDispatch = Self.dispatchSizes(for: paperDiffusionPipeline, width: dims.width, height: stripH)
                        encoder.setComputePipelineState(paperDiffusionPipeline)
                        encoder.setTexture(currentInput, index: 0)
                        encoder.setTexture(target, index: 1)
                        encoder.setBytes(&paperParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                        encoder.dispatchThreadgroups(stripDispatch.groups, threadsPerThreadgroup: stripDispatch.threadsPerGroup)
                        yStart = yEnd
                        stripIndex += 1
                    }
                } else {
                    var paperParams = SIMD4<Float>(s, isBWFlag, 0, 0)
                    let paperDispatch = Self.dispatchSizes(for: paperDiffusionPipeline, width: dims.width, height: dims.height)
                    encoder.setComputePipelineState(paperDiffusionPipeline)
                    encoder.setTexture(currentInput, index: 0)
                    encoder.setTexture(target, index: 1)
                    encoder.setBytes(&paperParams, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                    encoder.dispatchThreadgroups(paperDispatch.groups, threadsPerThreadgroup: paperDispatch.threadsPerGroup)
                }

            case .blind:
                if let recipe = blindRecipe {
                    let seedFloat = Float(recipe.seed % 65521) + 1.0
                    var blindUniforms = BlindUniforms(
                        meta: SIMD4<Float>(seedFloat, Float(dims.width), Float(dims.height), isBWStock ? 1.0 : 0.0),
                        leak0: SIMD4<Float>(recipe.leakIntensity, recipe.remjetStrength, Float(recipe.remjetEdge), recipe.remjetSpan),
                        leak1: SIMD4<Float>(0, 0, recipe.dustScale, recipe.dustOpacity),
                        leakColor: SIMD4<Float>(0, 0, 0, recipe.unevenStrength),
                        leakColor2: SIMD4<Float>(0, 0, 0, recipe.dustBrightRatio),
                        uneven0: SIMD4<Float>(Float(recipe.unevenStyle), recipe.unevenFreq, recipe.unevenAngle, recipe.fiberLengthScale),
                        misc: SIMD4<Float>(Float(recipe.dustCount), Float(recipe.fiberCount), recipe.fiberOpacity, Float(recipe.scratchCount)),
                        scratch0: SIMD4<Float>(recipe.scratchIntensity, recipe.scratchHorizontal ? 1.0 : 0.0, processCode, recipe.isCinemaGateScratch ? 1.0 : 0.0)
                    )
                    let blindDispatch = Self.dispatchSizes(for: blindDevelopPipeline, width: dims.width, height: dims.height)
                    encoder.setComputePipelineState(blindDevelopPipeline)
                    encoder.setTexture(currentInput, index: 0)
                    encoder.setTexture(target, index: 1)
                    encoder.setBytes(&blindUniforms, length: MemoryLayout<BlindUniforms>.stride, index: 0)
                    encoder.dispatchThreadgroups(blindDispatch.groups, threadsPerThreadgroup: blindDispatch.threadsPerGroup)
                }
            }

            currentInput = target
        }
    }

    // MARK: - Texture Caches

    private func getOrBuildCurveTexture(curves: ToneCurves) throws -> MTLTexture {
        cacheLock.lock()
        if let cached = cachedCurveTexture, cachedCurves == curves {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let resolution = 1024
        let baked = SplineCurve.bake(curves: curves, resolution: resolution)

        let desc = MTLTextureDescriptor()
        desc.textureType = .type1D
        desc.pixelFormat = .rgba32Float
        desc.width = resolution
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw RenderEngineError.textureAllocationFailed
        }

        baked.withUnsafeBytes { ptr in
            tex.replace(
                region: MTLRegionMake1D(0, resolution),
                mipmapLevel: 0,
                withBytes: ptr.baseAddress!,
                bytesPerRow: resolution * MemoryLayout<SIMD4<Float>>.stride
            )
        }

        cacheLock.lock()
        cachedCurveTexture = tex
        cachedCurves = curves
        cachedBakedCurves = baked
        cacheLock.unlock()
        return tex
    }

    private func getOrBakeCurvesCPU(_ curves: ToneCurves) -> [SIMD4<Float>] {
        cacheLock.lock()
        if let cached = cachedBakedCurves, cachedCurves == curves {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()
        return SplineCurve.bake(curves: curves, resolution: 1024)
    }

    // MARK: - Effective Pipeline Clipping Thresholds (O(1) CPU, Zero GPU Readback)

    @inline(__always)
    private static func linearToSRGBChannelCPU(_ c: Float) -> Float {
        let a = abs(c)
        let enc: Float = (a <= 0.0031308) ? (12.92 * a) : (1.055 * pow(a, 1.0 / 2.4) - 0.055)
        return c < 0 ? -enc : enc
    }

    @inline(__always)
    private static func linearToSRGBCPU(_ c: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(
            linearToSRGBChannelCPU(c.x),
            linearToSRGBChannelCPU(c.y),
            linearToSRGBChannelCPU(c.z)
        )
    }

    @inline(__always)
    private static func srgbToLinearChannelCPU(_ c: Float) -> Float {
        let a = abs(c)
        let lin: Float = (a <= 0.04045) ? (a / 12.92) : pow((a + 0.055) / 1.055, 2.4)
        return c < 0 ? -lin : lin
    }

    @inline(__always)
    private static func srgbToLinearCPU(_ c: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(
            srgbToLinearChannelCPU(c.x),
            srgbToLinearChannelCPU(c.y),
            srgbToLinearChannelCPU(c.z)
        )
    }

    @inline(__always)
    private static func linearSRGBToP3CPU(_ c: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(
            0.822462 * c.x + 0.177538 * c.y,
            0.033194 * c.x + 0.966806 * c.y,
            0.017083 * c.x + 0.072397 * c.y + 0.910520 * c.z
        )
    }

    @inline(__always)
    private static func linearP3ToSRGBCPU(_ c: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(
            1.224940 * c.x - 0.224940 * c.y,
            -0.042057 * c.x + 1.042057 * c.y,
            -0.019638 * c.x - 0.078636 * c.y + 1.098274 * c.z
        )
    }

    @inline(__always)
    private static func smoothstepCPU(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let span = max(edge1 - edge0, 1e-6)
        let t = max(0.0, min(1.0, (x - edge0) / span))
        return t * t * (3.0 - 2.0 * t)
    }

    @inline(__always)
    private static func toActiveGamutCPU(_ extSRGB: SIMD3<Float>, useWideGamutP3: Bool) -> SIMD3<Float> {
        if useWideGamutP3 {
            let p3Lin = simd_clamp(
                linearSRGBToP3CPU(srgbToLinearCPU(extSRGB)),
                SIMD3<Float>(repeating: 0),
                SIMD3<Float>(repeating: 1)
            )
            return simd_clamp(linearToSRGBCPU(p3Lin), SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
        }
        return simd_clamp(extSRGB, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
    }

    @inline(__always)
    private static func hdFilmicChannelCPU(_ x: Float, p: Float, q: Float, W: Float, k: Float, scale: Float) -> Float {
        if x <= 1e-7 { return 0.0 }
        let xc = max(1e-7, min(x, W))
        let xp = pow(xc, p)
        let denom = pow(pow(xp, q) + k, 1.0 / q)
        return (scale * xp) / max(denom, 1e-6)
    }

    private static func applyFilmicToneMapCPU(
        _ rgb: SIMD3<Float>,
        p: Float,
        q: Float,
        W: Float,
        k: Float,
        scale: Float,
        capKnee: Float
    ) -> SIMD3<Float> {
        let gamutFloor = simd_min(rgb, SIMD3<Float>(repeating: 0))
        let pos = simd_max(rgb, SIMD3<Float>(repeating: 0))
        let lumaW = SIMD3<Float>(0.2126, 0.7152, 0.0722)
        let luma0 = simd_dot(pos, lumaW)
        let thresh = SIMD3<Float>(max(luma0, 1.35), max(luma0, 1.35), max(luma0, 1.15))
        let dSpill = simd_max(pos - thresh, SIMD3<Float>(repeating: 0))
        let d2 = dSpill * dSpill
        let eSpill = (d2 * dSpill) / (d2 + 0.85 * dSpill + SIMD3<Float>(repeating: 0.25))
        let gGR = smoothstepCPU(0, max(0.35 * pos.y, 1e-4), max(pos.y - pos.x, 0))
        let gBR = smoothstepCPU(0, max(0.35 * pos.z, 1e-4), max(pos.z - pos.x, 0))
        let gRG = smoothstepCPU(0, max(0.35 * pos.x, 1e-4), max(pos.x - pos.y, 0))
        let gBG = smoothstepCPU(0, max(0.35 * pos.z, 1e-4), max(pos.z - pos.y, 0))
        let gRB = smoothstepCPU(0, max(0.35 * pos.x, 1e-4), max(pos.x - pos.z, 0))
        let gGB = smoothstepCPU(0, max(0.35 * pos.y, 1e-4), max(pos.y - pos.z, 0))
        let posEff = pos + SIMD3<Float>(
            0.12 * eSpill.y * gGR + 0.24 * eSpill.z * gBR,
            0.14 * eSpill.x * gRG + 0.30 * eSpill.z * gBG,
            0.10 * eSpill.x * gRB + 0.14 * eSpill.y * gGB
        )
        let pc = SIMD3<Float>(
            hdFilmicChannelCPU(posEff.x, p: p, q: q, W: W, k: k, scale: scale),
            hdFilmicChannelCPU(posEff.y, p: p, q: q, W: W, k: k, scale: scale),
            hdFilmicChannelCPU(posEff.z, p: p, q: q, W: W, k: k, scale: scale)
        )
        let luma = simd_dot(posEff, lumaW)
        let lMapped = hdFilmicChannelCPU(luma, p: p, q: q, W: W, k: k, scale: scale)
        let lScale: Float = luma > 1e-6 ? (lMapped / luma) : 0.0
        let luRaw = posEff * lScale
        let ones = SIMD3<Float>(repeating: 1)
        let capSpan = max(1.0 - capKnee, 0.05)
        let ex = simd_max(luRaw - SIMD3<Float>(repeating: capKnee), SIMD3<Float>(repeating: 0)) / capSpan
        let exNum = ex * (ones + ex)
        let exDen = ones + ex + ex * ex
        let luCapped = simd_min(luRaw, SIMD3<Float>(repeating: capKnee)) + (exNum / exDen) * capSpan
        let chromaGate = SIMD3<Float>(
            smoothstepCPU(0, max(0.25 * posEff.x, 1e-4), posEff.x - luma),
            smoothstepCPU(0, max(0.25 * posEff.y, 1e-4), posEff.y - luma),
            smoothstepCPU(0, max(0.25 * posEff.z, 1e-4), posEff.z - luma)
        )
        let lu = luRaw + (luCapped - luRaw) * chromaGate
        let hiEnd = max(W, 3.20)
        let wLuma = 0.85 * smoothstepCPU(0.14, 0.44, luma) * (1.0 - smoothstepCPU(1.80, hiEnd, luma))
        let mapped = pc + (lu - pc) * wLuma
        let gamutScale = max(0.0, min(1.5, lScale * (1.0 - smoothstepCPU(0.85, 2.50, luma))))
        return mapped + gamutFloor * gamutScale
    }

    private static func hslToRGBCPU(_ h: Float, _ s: Float, _ l: Float) -> SIMD3<Float> {
        let c = (1.0 - abs(2.0 * l - 1.0)) * s
        let hp = (h - floor(h)) * 6.0
        let x = c * (1.0 - abs(hp.truncatingRemainder(dividingBy: 2.0) - 1.0))
        let rgb: SIMD3<Float>
        if hp < 1.0 { rgb = SIMD3<Float>(c, x, 0) }
        else if hp < 2.0 { rgb = SIMD3<Float>(x, c, 0) }
        else if hp < 3.0 { rgb = SIMD3<Float>(0, c, x) }
        else if hp < 4.0 { rgb = SIMD3<Float>(0, x, c) }
        else if hp < 5.0 { rgb = SIMD3<Float>(x, 0, c) }
        else { rgb = SIMD3<Float>(c, 0, x) }
        let m = l - 0.5 * c
        return rgb + SIMD3<Float>(repeating: m)
    }

    /// Computes active-gamut shadow & highlight clipping thresholds anchored to the current pipeline's
    /// true black floor (`E=0` + `lensCharacter` veil) and saturated paper-white ceiling (`E=8.0`),
    /// tracing LUT, Contrast, Tone Curves, Split Toning, Film Fade, and `sRGB`/`Display P3` gamut in O(1) on CPU.
    public func computeEffectiveClippingThresholds(
        params: EditParameters,
        lut: LUT3D?,
        useWideGamutP3: Bool
    ) -> ClippingThresholds {
        let selectedStock = CuratedFilmCatalog.stock(for: params.filmLUT.selectedPresetID)
        let isBWStock = selectedStock?.category == .blackAndWhite
        let processCode: Float = selectedStock?.process.shaderCode ?? 0.0
        let effectiveLUTIntensity: Float = isBWStock ? 1.0 : params.filmLUT.intensity
        let hasLUT = (lut != nil) && (effectiveLUTIntensity > 1e-4)
        let isHDRP3LUT = hasLUT && (((lut?.flags ?? 0) & 1) != 0)
        let stockExposureEV: Float = (lut == nil) ? 0.0 : ((selectedStock?.exposureBiasEV ?? 0.0) * effectiveLUTIntensity)
        let lensChar = max(0.0, min(1.0, params.lensCharacter))

        let shoulderBlend: Float = (lut != nil) ? max(0.0, min(1.0, effectiveLUTIntensity)) : 0.0
        let targetP: Float, targetQ: Float, targetW: Float, targetCap: Float
        switch Int(processCode.rounded()) {
        case 1:  targetP = 1.27; targetQ = 1.38; targetW = 6.5; targetCap = 0.82
        case 2:  targetP = 1.26; targetQ = 1.36; targetW = 6.2; targetCap = 0.80
        case 3:  targetP = 1.36; targetQ = 1.72; targetW = 3.9; targetCap = 0.90
        case 4:  targetP = 1.31; targetQ = 1.48; targetW = 4.6; targetCap = 0.85
        case 5:  targetP = 1.31; targetQ = 1.42; targetW = 6.4; targetCap = 0.82
        default: targetP = 1.38; targetQ = 1.45; targetW = 5.5; targetCap = 0.86
        }
        let filmP = 1.38 + (targetP - 1.38) * shoulderBlend
        let filmQ = 1.45 + (targetQ - 1.45) * shoulderBlend
        let filmW = 5.50 + (targetW - 5.50) * shoulderBlend
        let filmCap = 0.86 + (targetCap - 0.86) * shoulderBlend
        let pq = Double(filmP) * Double(filmQ)
        let u0q = pow(0.18, pq)
        let uWq = pow(Double(filmW), pq)
        let m0q = pow(0.18, Double(filmQ))
        let filmK = Float((1.0 - m0q) / max(m0q / u0q - 1.0 / uWq, 1e-5))
        let filmScale = Float(pow(1.0 + Double(filmK) / uWq, 1.0 / Double(filmQ)))

        let bakedCurves = getOrBakeCurvesCPU(params.curves)
        let lumaW = SIMD3<Float>(0.2126, 0.7152, 0.0722)

        @inline(__always)
        func sampleCurve(_ x: Float, channel: Int) -> Float {
            let clamped = max(0.0, min(1.0, x))
            let pos = clamped * 1023.0
            let i0 = min(1023, Int(pos))
            let i1 = min(1023, i0 + 1)
            let f = pos - Float(i0)
            return bakedCurves[i0][channel] * (1.0 - f) + bakedCurves[i1][channel] * f
        }

        func evalEndpoint(_ linearIn: SIMD3<Float>) -> SIMD3<Float> {
            var rgb = linearIn
            // Uncoated lens veiling pedestal (matches blix_process)
            if lensChar > 1e-4 {
                let veilTint = isBWStock ? SIMD3<Float>(repeating: 1.0) : SIMD3<Float>(1.04, 1.00, 0.92)
                rgb += (0.0010 * lensChar) * veilTint
            }

            let rgbBase = Self.applyFilmicToneMapCPU(rgb, p: filmP, q: filmQ, W: filmW, k: filmK, scale: filmScale, capKnee: filmCap)

            if isHDRP3LUT, let lut = lut {
                let hdrWhite: Float = 8.0
                let p3Scene = Self.linearSRGBToP3CPU(rgb)
                let p3Neg = simd_min(p3Scene, SIMD3<Float>(repeating: 0))
                let p3Pos = simd_clamp(p3Scene, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: hdrWhite))
                let normFactor = (hdrWhite + 0.18) / hdrWhite
                let rP3 = simd_clamp((p3Pos / (p3Pos + SIMD3<Float>(repeating: 0.18))) * normFactor, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
                let uP3 = SIMD3<Float>(
                    p3Pos.x <= 1e-7 ? 0 : pow(max(rP3.x, 1e-7), 0.65),
                    p3Pos.y <= 1e-7 ? 0 : pow(max(rP3.y, 1e-7), 0.65),
                    p3Pos.z <= 1e-7 ? 0 : pow(max(rP3.z, 1e-7), 0.65)
                )
                let lutP3SRGB = simd_clamp(lut.sampleTetrahedral(uP3), SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
                var lutP3Lin = Self.srgbToLinearCPU(lutP3SRGB)
                if !isBWStock {
                    let p3Weights = SIMD3<Float>(0.228975, 0.691739, 0.079286)
                    let p3LumaIn = simd_dot(p3Pos, p3Weights)
                    let p3LumaOut = simd_dot(lutP3Lin, p3Weights)
                    var negScale: Float = p3LumaIn > 1e-5 ? max(0.0, min(1.5, p3LumaOut / p3LumaIn)) : 1.0
                    negScale *= (1.0 - Self.smoothstepCPU(0.85, 2.50, p3LumaIn))
                    lutP3Lin += p3Neg * (0.75 * negScale)
                }
                var rgbLUTLin = Self.linearP3ToSRGBCPU(lutP3Lin)
                if isBWStock {
                    let bwY = max(0.0, min(1.0, simd_dot(rgbLUTLin, lumaW)))
                    rgbLUTLin = SIMD3<Float>(repeating: bwY)
                }
                rgb = isBWStock ? rgbLUTLin : (rgbBase + (rgbLUTLin - rgbBase) * effectiveLUTIntensity)
            } else {
                rgb = rgbBase
            }

            // Print-Paper Grade Contrast (0.0 / 0.18 / 1.0 three-point Mobius S-curve)
            let contrast = params.contrast
            if abs(contrast) > 1e-4 {
                let gamutFloor = simd_min(rgb, SIMD3<Float>(repeating: 0))
                let cLuma = max(simd_dot(rgb, lumaW), 1e-5)
                var newLuma = cLuma
                var lumaScale: Float = 1.0
                if cLuma < 1.0 {
                    let uOdds = max(0.0, min(1.0, (0.82 * cLuma) / max(0.82 * cLuma + 0.18 * (1.0 - cLuma), 1e-5)))
                    let kC = exp2(contrast * 0.75)
                    let uC: Float = (uOdds < 0.5)
                        ? (0.5 * pow(max(2.0 * uOdds, 1e-7), kC))
                        : (1.0 - 0.5 * pow(max(2.0 * (1.0 - uOdds), 1e-7), kC))
                    newLuma = (0.18 * uC) / max(0.82 * (1.0 - uC) + 0.18 * uC, 1e-5)
                    lumaScale = newLuma / cLuma
                }
                rgb *= lumaScale
                let cSat = 1.0 + contrast * 0.10
                let minAllowed = simd_min(gamutFloor * lumaScale * max(cSat, 1.0), SIMD3<Float>(repeating: 0))
                rgb = simd_max(SIMD3<Float>(repeating: newLuma) + (rgb - SIMD3<Float>(repeating: newLuma)) * cSat, minAllowed)
            }

            // Per-stock middle-gray exposure calibration
            if abs(stockExposureEV) > 1e-4 {
                let gamutFloorS = simd_min(rgb, SIMD3<Float>(repeating: 0))
                let posS = simd_max(rgb, SIMD3<Float>(repeating: 0))
                let sLuma = max(simd_dot(posS, lumaW), 1e-5)
                let maxChS = max(posS.x, max(posS.y, posS.z))
                let targetMid = max(0.04, min(0.55, 0.18 * exp2(stockExposureEV)))
                let aMid = (0.82 * targetMid) / max(0.18 * (1.0 - targetMid), 1e-4)
                let anchorSig = (aMid > 1.0) ? max(sLuma, maxChS) : (sLuma + (maxChS - sLuma) * 0.65)
                let aEff = aMid + (1.0 - aMid) * Self.smoothstepCPU(0.68, 1.0, anchorSig)
                let mappedLuma = (aEff * sLuma) / max(1.0 + (aEff - 1.0) * sLuma, 1e-4)
                let scaleS = mappedLuma / sLuma
                rgb = simd_max(rgb * scaleS, simd_min(gamutFloorS * scaleS, SIMD3<Float>(repeating: 0)))
            }

            // Saturation
            let sat = 1.0 + params.saturation
            if abs(params.saturation) > 1e-4 {
                let gamutFloor = simd_min(rgb, SIMD3<Float>(repeating: 0))
                let minCh = min(rgb.x, min(rgb.y, rgb.z))
                let lumaSat = simd_dot(rgb, lumaW)
                var effSat = sat
                if sat > 1.0 {
                    let maxCh = max(rgb.x, max(rgb.y, rgb.z))
                    let curSat: Float = maxCh > 1e-4 ? max(0.0, min(1.0, (maxCh - max(minCh, 0.0)) / maxCh)) : 0.0
                    effSat = 1.0 + (sat - 1.0) * (1.0 - 0.55 * curSat * curSat)
                }
                var boosted = SIMD3<Float>(repeating: lumaSat) + (rgb - SIMD3<Float>(repeating: lumaSat)) * effSat
                let minB = min(boosted.x, min(boosted.y, boosted.z))
                if minCh >= 0.0 && minB < 0.0 && lumaSat > 1e-5 {
                    let safeScale = lumaSat / max(lumaSat - minB, 1e-5)
                    boosted = SIMD3<Float>(repeating: lumaSat) + (boosted - SIMD3<Float>(repeating: lumaSat)) * safeScale
                }
                rgb = simd_max(boosted, simd_max(gamutFloor * 1.15, SIMD3<Float>(repeating: -0.5)))
            }

            // Extended sRGB + 1D Tone Curves
            let srgbFull = simd_clamp(Self.linearToSRGBCPU(rgb), SIMD3<Float>(repeating: -0.5), SIMD3<Float>(repeating: 1.25))
            let srgbClamped = simd_clamp(srgbFull, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
            let gamutDelta = srgbFull - srgbClamped
            let mR = sampleCurve(srgbClamped.x, channel: 3)
            let mG = sampleCurve(srgbClamped.y, channel: 3)
            let mB = sampleCurve(srgbClamped.z, channel: 3)
            var srgb = SIMD3<Float>(
                sampleCurve(mR, channel: 0),
                sampleCurve(mG, channel: 1),
                sampleCurve(mB, channel: 2)
            ) + gamutDelta

            // flags == 0 Display-Referred sRGB LUT (or B&W clamp on flags == 1)
            if isHDRP3LUT {
                if isBWStock {
                    let bwMono = max(0.0, min(1.0, simd_dot(simd_clamp(srgb, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1)), lumaW)))
                    srgb = SIMD3<Float>(repeating: bwMono)
                }
            } else if hasLUT, let lut = lut {
                let srgbIn = simd_clamp(srgb, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
                let preLUTDelta = srgb - srgbIn
                var lutIn = srgbIn
                switch params.filmLUT.inputSpace {
                case .sRGB:
                    break
                case .rec709:
                    let lin = simd_max(Self.srgbToLinearCPU(srgbIn), SIMD3<Float>(repeating: 0))
                    func r709(_ c: Float) -> Float { c < 0.018 ? (4.5 * c) : (1.099 * pow(c, 0.45) - 0.099) }
                    lutIn = SIMD3<Float>(r709(lin.x), r709(lin.y), r709(lin.z))
                case .cineonLog:
                    let lin = simd_max(Self.srgbToLinearCPU(srgbIn), SIMD3<Float>(repeating: 0))
                    func clog(_ c: Float) -> Float { max(0.0, min(1.0, (685.0 + 300.0 * log10(max(c, 1e-5) * (1.0 - 0.0108) + 0.0108)) / 1023.0)) }
                    lutIn = SIMD3<Float>(clog(lin.x), clog(lin.y), clog(lin.z))
                case .linear:
                    lutIn = Self.srgbToLinearCPU(srgbIn)
                }
                let lutOut = simd_clamp(lut.sampleTetrahedral(lutIn), SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
                if isBWStock {
                    srgb = lutOut
                } else {
                    let targetSRGB = lutOut + preLUTDelta * 0.75
                    srgb = srgb + (targetSRGB - srgb) * effectiveLUTIntensity
                }
            }

            // Split Toning
            let shSat = params.splitToning.shadowSaturation
            let hiSat = params.splitToning.highlightSaturation
            if shSat > 1e-4 || hiSat > 1e-4 {
                let stClamped = simd_clamp(srgb, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
                let pLuma = simd_dot(stClamped, lumaW)
                let pivot = max(0.1, min(0.9, 0.5 - params.splitToning.balance * 0.35))
                let shWeight = max(0.0, min(1.0, (pivot - pLuma) / pivot))
                let hiWeight = max(0.0, min(1.0, (pLuma - pivot) / (1.0 - pivot)))
                let blackGuard = Self.smoothstepCPU(0.0, 0.10, pLuma)
                let whiteGuard = 1.0 - Self.smoothstepCPU(0.90, 1.0, pLuma)
                var shColor = Self.hslToRGBCPU(params.splitToning.shadowHue, 1.0, 0.5) - SIMD3<Float>(repeating: 0.5)
                var hiColor = Self.hslToRGBCPU(params.splitToning.highlightHue, 1.0, 0.5) - SIMD3<Float>(repeating: 0.5)
                shColor -= SIMD3<Float>(repeating: simd_dot(shColor, lumaW))
                hiColor -= SIMD3<Float>(repeating: simd_dot(hiColor, lumaW))
                let stDelta = shColor * (shSat * 0.42 * shWeight * shWeight * blackGuard)
                    + hiColor * (hiSat * 0.42 * hiWeight * hiWeight * whiteGuard)
                let minFloor = simd_min(srgb, SIMD3<Float>(repeating: 0))
                let maxCeil = simd_max(srgb, SIMD3<Float>(repeating: 1))
                srgb = simd_clamp(srgb + stDelta, minFloor, maxCeil)
            }

            // Film Fade
            let fade = params.fade
            if fade > 1e-4 {
                let fLuma = max(0.0, min(1.0, simd_dot(srgb, lumaW)))
                let lift = fade * 0.14
                let toe = max(1.0 - fLuma / 0.48, 0.0)
                let toe2 = toe * toe
                let matteMix = fade * toe2 * 0.28
                let matteRGB = srgb + (SIMD3<Float>(repeating: fLuma) - srgb) * matteMix
                let minFloor = simd_min(srgb, SIMD3<Float>(repeating: 0))
                let maxCeil = simd_max(srgb, SIMD3<Float>(repeating: 1))
                srgb = simd_clamp(matteRGB + SIMD3<Float>(repeating: lift * toe2), minFloor, maxCeil)
            }

            return Self.toActiveGamutCPU(srgb, useWideGamutP3: useWideGamutP3)
        }

        let bEff = evalEndpoint(SIMD3<Float>(0, 0, 0))
        let wEff = evalEndpoint(SIMD3<Float>(8.0, 8.0, 8.0))

        let hiThresh = simd_clamp(
            simd_min(SIMD3<Float>(repeating: 0.980), wEff - SIMD3<Float>(repeating: 0.020)),
            SIMD3<Float>(repeating: 0.10),
            SIMD3<Float>(repeating: 0.980)
        )
        let shRaw = simd_clamp(
            bEff + SIMD3<Float>(repeating: 0.006),
            SIMD3<Float>(repeating: 0.005),
            SIMD3<Float>(repeating: 0.90)
        )
        let shThresh = simd_min(shRaw, hiThresh - SIMD3<Float>(repeating: 0.02))
        return ClippingThresholds(shadow: shThresh, highlight: hiThresh)
    }

    private func getOrBuildLUTTexture(lut: LUT3D) throws -> MTLTexture {
        cacheLock.lock()
        if let cached = cachedLUTTexture,
           cachedLUTID == lut.cacheID {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let n = lut.size
        let desc = MTLTextureDescriptor()
        desc.textureType = .type3D
        desc.pixelFormat = .rgba32Float
        desc.width = n
        desc.height = n
        desc.depth = n
        desc.usage = [.shaderRead]

        guard let tex = device.makeTexture(descriptor: desc) else {
            throw RenderEngineError.textureAllocationFailed
        }

        let stride = MemoryLayout<SIMD4<Float>>.stride
        lut.data.withUnsafeBytes { ptr in
            tex.replace(
                region: MTLRegionMake3D(0, 0, 0, n, n, n),
                mipmapLevel: 0,
                slice: 0,
                withBytes: ptr.baseAddress!,
                bytesPerRow: n * stride,
                bytesPerImage: n * n * stride
            )
        }

        cacheLock.lock()
        cachedLUTTexture = tex
        cachedLUTID = lut.cacheID
        cacheLock.unlock()
        return tex
    }

    // MARK: - Real-Time Histogram

    public func computeHistogram(
        from texture: MTLTexture,
        bins: Int = 128,
        thresholds: ClippingThresholds = .standard,
        useWideGamutP3: Bool = false
    ) -> HistogramData {
        guard (texture.storageMode == .shared || texture.storageMode == .managed), texture.pixelFormat == .rgba16Float else {
            return .empty
        }
        let w = texture.width
        let h = texture.height
        let totalPixels = w * h
        guard totalPixels > 0 else { return .empty }

        var pixels = [UInt16](repeating: 0, count: totalPixels * 4)
        texture.getBytes(
            &pixels,
            bytesPerRow: w * 8,
            from: MTLRegionMake2D(0, 0, w, h),
            mipmapLevel: 0
        )

        var rBins = [Int](repeating: 0, count: bins)
        var gBins = [Int](repeating: 0, count: bins)
        var bBins = [Int](repeating: 0, count: bins)
        var lBins = [Int](repeating: 0, count: bins)

        // Stride to sample ~76,800 pixels matching GPU 320x240 blix_histogram grid density
        let pixelStride = max(1, totalPixels / 76_800)
        let maxIdx = bins - 1
        var sampled = 0
        var clipCounts = HistogramClipCounts()
        let shThr = thresholds.shadow
        let hiThr = thresholds.highlight

        for p in stride(from: 0, to: totalPixels, by: pixelStride) {
            let base = p * 4
            let raw = SIMD3<Float>(
                HalfFloat.toFloat(pixels[base]),
                HalfFloat.toFloat(pixels[base + 1]),
                HalfFloat.toFloat(pixels[base + 2])
            )
            let rgb = Self.toActiveGamutCPU(raw, useWideGamutP3: useWideGamutP3)
            let l: Float = useWideGamutP3
                ? (0.228975 * rgb.x + 0.691739 * rgb.y + 0.079286 * rgb.z)
                : (0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z)

            rBins[min(maxIdx, Int(rgb.x * Float(bins)))] += 1
            gBins[min(maxIdx, Int(rgb.y * Float(bins)))] += 1
            bBins[min(maxIdx, Int(rgb.z * Float(bins)))] += 1
            lBins[min(maxIdx, Int(l * Float(bins)))] += 1

            if rgb.x <= shThr.x && rgb.y <= shThr.y && rgb.z <= shThr.z {
                clipCounts.shAll += 1
            }
            let hiR = rgb.x >= hiThr.x
            let hiG = rgb.y >= hiThr.y
            let hiB = rgb.z >= hiThr.z
            if hiR || hiG || hiB {
                clipCounts.hiAny += 1
                if hiR && hiG && hiB { clipCounts.hiAll += 1 }
                if hiR { clipCounts.hiR += 1 }
                if hiG { clipCounts.hiG += 1 }
                if hiB { clipCounts.hiB += 1 }
            }
            sampled += 1
        }

        return Self.normalizeHistogram(
            rBins: rBins,
            gBins: gBins,
            bBins: bBins,
            lBins: lBins,
            clipCounts: clipCounts,
            sampledTotal: sampled,
            thresholds: thresholds,
            isWideGamutP3: useWideGamutP3
        )
    }
}
