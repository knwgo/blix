import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import Metal
import Darwin

/// Runtime-loaded (`dlopen`) LibRaw 0.22.x fallback decoder for camera RAW formats
/// not supported by the host macOS version's `CIRAWFilter`.
///
/// Loads `libblix_libraw.dylib` (which dynamically links unmodified `libraw_r.dylib`
/// via `@loader_path/libraw_r.dylib`), preserving full LGPL 2.1 / CDDL 1.0 separation
/// and zero compile-time dependency for `swift build`.
public final class LibRawDecoder: @unchecked Sendable {
    public static let shared = LibRawDecoder()

    /// Calibration offset (in EV) aligning LibRaw linear Rec.2020 scene-referred output
    /// (`adjust_maximum_thr = 0`, `highlight = 2`, unscaled by `1/min(pre_mul)`)
    /// to Blix's 18%-gray linear reference (matching `CIRAWFilter(boostAmount: 0, exposure: 0.66)`).
    public static let exposureCalibrationEV: Float = 1.06

    public struct DecodedMetadata: Sendable {
        public let width: Int
        public let height: Int
        public let flip: Int
        public let cameraMake: String?
        public let cameraModel: String?
        public let lensModel: String?
        public let focalLength: Double?
        public let aperture: Double?
        public let shutterSpeed: Double?
        public let iso: Int?
        public let captureDate: Date?

        public init(
            width: Int,
            height: Int,
            flip: Int,
            cameraMake: String?,
            cameraModel: String?,
            lensModel: String?,
            focalLength: Double?,
            aperture: Double?,
            shutterSpeed: Double?,
            iso: Int?,
            captureDate: Date?
        ) {
            self.width = width
            self.height = height
            self.flip = flip
            self.cameraMake = cameraMake
            self.cameraModel = cameraModel
            self.lensModel = lensModel
            self.focalLength = focalLength
            self.aperture = aperture
            self.shutterSpeed = shutterSpeed
            self.iso = iso
            self.captureDate = captureDate
        }
    }

    // MARK: - C ABI Mirrors (exact match with Sources/LibRawBridge/blix_libraw_bridge.cpp)

    private struct CMetadata {
        var width: Int32 = 0
        var height: Int32 = 0
        var flip: Int32 = 0
        var iso: Int32 = 0
        var focalLength: Double = 0
        var aperture: Double = 0
        var shutterSpeed: Double = 0
        var timestamp: Int64 = 0
        var make: (
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar
        ) = (
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        )
        var model: (
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar
        ) = (
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        )
        var lens: (
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
            CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar
        ) = (
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        )
    }

    private struct CThumb {
        var isJPEG: Int32 = 0
        var width: Int32 = 0
        var height: Int32 = 0
        var colors: Int32 = 0
        var bits: Int32 = 0
        var flip: Int32 = 0
        var dataSize: UInt32 = 0
        var data: UnsafeMutablePointer<UInt8>? = nil
    }

    private struct CLinearImage {
        var width: Int32 = 0
        var height: Int32 = 0
        var colors: Int32 = 0
        var bits: Int32 = 0
        var headroomScale: Float = 1.0
        var baselineExposureEV: Float = 0.0
        var dataSize: UInt32 = 0
        var data: UnsafeMutablePointer<UInt8>? = nil
    }

    private typealias CancelCheckFn = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    private typealias VersionFn = @convention(c) () -> UnsafePointer<CChar>?
    private typealias ReadMetaFn = @convention(c) (UnsafePointer<CChar>, UnsafeMutableRawPointer) -> Int32
    private typealias ExtractThumbFn = @convention(c) (UnsafePointer<CChar>, UnsafeMutableRawPointer) -> Int32
    private typealias DecodeLinearFn = @convention(c) (
        UnsafePointer<CChar>, Int32, Int32, Int32, Int32,
        CancelCheckFn?, UnsafeMutableRawPointer?,
        UnsafeMutableRawPointer
    ) -> Int32
    private typealias FreeFn = @convention(c) (UnsafeMutableRawPointer?) -> Void

    private struct API {
        let handle: UnsafeMutableRawPointer
        let version: VersionFn
        let readMetadata: ReadMetaFn
        let extractThumbnail: ExtractThumbFn
        let decodeLinearRec2020: DecodeLinearFn
        let freeBuffer: FreeFn
    }

    private struct ConvertUniforms {
        var srcWidth: UInt32
        var srcHeight: UInt32
        var outWidth: UInt32
        var outHeight: UInt32
        var colors: UInt32
        var linearScale: Float
    }

    private final class CancelBox {
        let shouldCancel: () -> Bool
        init(_ fn: @escaping () -> Bool) { self.shouldCancel = fn }
    }

    private let api: API?
    private let fallbackLock = NSLock()
    private var _isFallbackEnabled: Bool = true
    private let fullResSemaphore = DispatchSemaphore(value: 1)
    private let previewSemaphore = DispatchSemaphore(value: 2)
    private let pipelineLock = NSLock()
    private var pipelineCache: [UInt64: (pipeline: MTLComputePipelineState, queue: MTLCommandQueue)] = [:]

    public var isAvailable: Bool { api != nil }

    /// User-configurable switch controlling whether `RAWLoader` automatically falls back
    /// to LibRaw when macOS native `CIRAWFilter` / `ImageIO` does not support a RAW file.
    public var isFallbackEnabled: Bool {
        get {
            fallbackLock.lock()
            defer { fallbackLock.unlock() }
            return _isFallbackEnabled
        }
        set {
            fallbackLock.lock()
            _isFallbackEnabled = newValue
            fallbackLock.unlock()
        }
    }

    public var canUseAsFallback: Bool {
        isAvailable && isFallbackEnabled
    }

    public var versionString: String? {
        guard let api, let cstr = api.version() else { return nil }
        return String(cString: cstr)
    }

    private init() {
        self.api = Self.loadBridgeAPI()
    }

    private static func candidateBridgePaths() -> [String] {
        var paths: [String] = []
        let libName = "libblix_libraw.dylib"

        if let env = ProcessInfo.processInfo.environment["BLIX_LIBRAW_PATH"], !env.isEmpty {
            paths.append(env)
        }
        if let fwURL = Bundle.main.privateFrameworksURL {
            paths.append(fwURL.appendingPathComponent(libName).path)
        }
        paths.append(
            Bundle.main.bundleURL
                .appendingPathComponent("Contents/Frameworks")
                .appendingPathComponent(libName).path
        )
        if let exeURL = Bundle.main.executableURL {
            let exeDir = exeURL.deletingLastPathComponent()
            paths.append(exeDir.appendingPathComponent("../Frameworks/\(libName)").standardized.path)
            paths.append(exeDir.appendingPathComponent(libName).path)

            // Walk up from SwiftPM `.build/arm64-apple-macosx/{debug,release}/...` to workspace `Vendor/libraw`
            var cursor = exeDir
            for _ in 0..<6 {
                paths.append(cursor.appendingPathComponent("Vendor/libraw/\(libName)").path)
                let parent = cursor.deletingLastPathComponent()
                if parent.path == cursor.path { break }
                cursor = parent
            }
        }
        let cwd = FileManager.default.currentDirectoryPath
        paths.append((cwd as NSString).appendingPathComponent("Vendor/libraw/\(libName)"))

        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }

    private static func loadBridgeAPI() -> API? {
        let fm = FileManager.default
        for path in candidateBridgePaths() where fm.fileExists(atPath: path) {
            guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
                continue
            }
            guard let vSym = dlsym(handle, "blix_libraw_version"),
                  let mSym = dlsym(handle, "blix_libraw_read_metadata"),
                  let tSym = dlsym(handle, "blix_libraw_extract_thumbnail"),
                  let dSym = dlsym(handle, "blix_libraw_decode_linear_rec2020"),
                  let fSym = dlsym(handle, "blix_libraw_free") else {
                dlclose(handle)
                continue
            }
            return API(
                handle: handle,
                version: unsafeBitCast(vSym, to: VersionFn.self),
                readMetadata: unsafeBitCast(mSym, to: ReadMetaFn.self),
                extractThumbnail: unsafeBitCast(tSym, to: ExtractThumbFn.self),
                decodeLinearRec2020: unsafeBitCast(dSym, to: DecodeLinearFn.self),
                freeBuffer: unsafeBitCast(fSym, to: FreeFn.self)
            )
        }
        return nil
    }

    // MARK: - Metadata

    public func readMetadata(from url: URL) -> DecodedMetadata? {
        guard let api else { return nil }
        var meta = CMetadata()
        let rc = url.path.withCString { cPath in
            withUnsafeMutablePointer(to: &meta) { ptr in
                api.readMetadata(cPath, UnsafeMutableRawPointer(ptr))
            }
        }
        guard rc == 0 else { return nil }

        let make = withUnsafePointer(to: meta.make) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) }
        }
        let model = withUnsafePointer(to: meta.model) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) }
        }
        let lens = withUnsafePointer(to: meta.lens) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 128) { String(cString: $0) }
        }

        let date: Date? = meta.timestamp > 0 ? Date(timeIntervalSince1970: TimeInterval(meta.timestamp)) : nil

        return DecodedMetadata(
            width: max(0, Int(meta.width)),
            height: max(0, Int(meta.height)),
            flip: Int(meta.flip),
            cameraMake: make.isEmpty ? nil : make,
            cameraModel: model.isEmpty ? nil : model,
            lensModel: lens.isEmpty ? nil : lens,
            focalLength: meta.focalLength > 0 ? meta.focalLength : nil,
            aperture: meta.aperture > 0 ? meta.aperture : nil,
            shutterSpeed: meta.shutterSpeed > 0 ? meta.shutterSpeed : nil,
            iso: meta.iso > 0 ? Int(meta.iso) : nil,
            captureDate: date
        )
    }

    /// Synthesizes a minimal ImageIO-compatible EXIF/TIFF dictionary from LibRaw metadata
    /// when macOS `CGImageSource` could not parse properties of an unsupported camera RAW.
    public static func synthesizeImageIOProperties(from meta: DecodedMetadata) -> [CFString: Any] {
        var props: [CFString: Any] = [:]
        if meta.width > 0 { props[kCGImagePropertyPixelWidth] = meta.width }
        if meta.height > 0 { props[kCGImagePropertyPixelHeight] = meta.height }

        var tiff: [CFString: Any] = [:]
        if let make = meta.cameraMake { tiff[kCGImagePropertyTIFFMake] = make }
        if let model = meta.cameraModel { tiff[kCGImagePropertyTIFFModel] = model }
        if !tiff.isEmpty { props[kCGImagePropertyTIFFDictionary] = tiff }

        var exif: [CFString: Any] = [:]
        if let lens = meta.lensModel { exif[kCGImagePropertyExifLensModel] = lens }
        if let fl = meta.focalLength { exif[kCGImagePropertyExifFocalLength] = fl }
        if let ap = meta.aperture { exif[kCGImagePropertyExifFNumber] = ap }
        if let ss = meta.shutterSpeed { exif[kCGImagePropertyExifExposureTime] = ss }
        if let iso = meta.iso { exif[kCGImagePropertyExifISOSpeedRatings] = [iso] }
        if let date = meta.captureDate {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "yyyy:MM:dd HH:mm:ss"
            let str = fmt.string(from: date)
            exif[kCGImagePropertyExifDateTimeOriginal] = str
            exif[kCGImagePropertyExifDateTimeDigitized] = str
        }
        if !exif.isEmpty { props[kCGImagePropertyExifDictionary] = exif }
        return props
    }

    // MARK: - Thumbnail Extraction

    public func extractThumbnail(from url: URL, maxPixelSize: Int = 480) -> CGImage? {
        guard let api else { return nil }
        let targetMax = max(64, maxPixelSize)

        var thumb = CThumb()
        let rc = url.path.withCString { cPath in
            withUnsafeMutablePointer(to: &thumb) { ptr in
                api.extractThumbnail(cPath, UnsafeMutableRawPointer(ptr))
            }
        }
        if rc == 0, let rawPtr = thumb.data, thumb.dataSize > 0 {
            let data = Data(bytes: rawPtr, count: Int(thumb.dataSize))
            api.freeBuffer(rawPtr)

            if thumb.isJPEG != 0 {
                if let img = decodeJPEGThumbnail(data: data, maxPixelSize: targetMax, fallbackFlip: Int(thumb.flip)) {
                    return img
                }
            } else if thumb.bits == 8, thumb.width > 0, thumb.height > 0, (thumb.colors == 3 || thumb.colors == 1) {
                if let img = decodeBitmapThumbnail(
                    data: data,
                    width: Int(thumb.width),
                    height: Int(thumb.height),
                    colors: Int(thumb.colors),
                    maxPixelSize: targetMax,
                    flip: Int(thumb.flip)
                ) {
                    return img
                }
            }
        } else if let rawPtr = thumb.data {
            api.freeBuffer(rawPtr)
        }

        // Fallback for RAWs without embedded thumbnail: fast half-size LibRaw linear decode -> sRGB CGImage
        return decodeHalfSizeFallbackThumbnail(url: url, maxPixelSize: targetMax)
    }

    private func decodeJPEGThumbnail(data: Data, maxPixelSize: Int, fallbackFlip: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let tiff = props?[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let jpegOrientation = (props?[kCGImagePropertyOrientation] as? Int)
            ?? (tiff?[kCGImagePropertyTIFFOrientation] as? Int)

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            return nil
        }
        // Only apply RAW container flip if the embedded JPEG had no orientation tag of its own
        if (jpegOrientation == nil || jpegOrientation == 1), fallbackFlip != 0 {
            return orientCGImage(cgImg, librawFlip: fallbackFlip) ?? cgImg
        }
        return cgImg
    }

    private func decodeBitmapThumbnail(
        data: Data,
        width: Int,
        height: Int,
        colors: Int,
        maxPixelSize: Int,
        flip: Int
    ) -> CGImage? {
        let expectedBytes = width * height * colors
        guard data.count >= expectedBytes else { return nil }

        // Expand RGB8/Mono8 to RGBA8 for CoreGraphics
        var rgba = Data(count: width * height * 4)
        data.withUnsafeBytes { srcRaw in
            rgba.withUnsafeMutableBytes { dstRaw in
                guard let src = srcRaw.bindMemory(to: UInt8.self).baseAddress,
                      let dst = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return }
                let count = width * height
                if colors == 3 {
                    for i in 0..<count {
                        dst[i * 4 + 0] = src[i * 3 + 0]
                        dst[i * 4 + 1] = src[i * 3 + 1]
                        dst[i * 4 + 2] = src[i * 3 + 2]
                        dst[i * 4 + 3] = 255
                    }
                } else {
                    for i in 0..<count {
                        let v = src[i]
                        dst[i * 4 + 0] = v
                        dst[i * 4 + 1] = v
                        dst[i * 4 + 2] = v
                        dst[i * 4 + 3] = 255
                    }
                }
            }
        }

        guard let provider = CGDataProvider(data: rgba as CFData),
              let cs = CGColorSpace(name: CGColorSpace.sRGB),
              var cgImg = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: cs,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return nil
        }

        if flip != 0, let oriented = orientCGImage(cgImg, librawFlip: flip) {
            cgImg = oriented
        }

        let longEdge = max(cgImg.width, cgImg.height)
        if longEdge > maxPixelSize {
            let scale = CGFloat(maxPixelSize) / CGFloat(longEdge)
            let ci = CIImage(cgImage: cgImg).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let ctx = CIContext(options: [.useSoftwareRenderer: false])
            if let scaled = ctx.createCGImage(ci, from: ci.extent) {
                return scaled
            }
        }
        return cgImg
    }

    private func decodeHalfSizeFallbackThumbnail(url: URL, maxPixelSize: Int) -> CGImage? {
        guard let api else { return nil }
        previewSemaphore.wait()
        defer { previewSemaphore.signal() }

        var img = CLinearImage()
        let rc = url.path.withCString { cPath in
            withUnsafeMutablePointer(to: &img) { ptr in
                api.decodeLinearRec2020(cPath, Int32(maxPixelSize), 0, 2, 0, nil, nil, UnsafeMutableRawPointer(ptr))
            }
        }
        guard rc == 0, let ptr = img.data, img.width > 0, img.height > 0, img.dataSize > 0 else {
            if let p = img.data { api.freeBuffer(p) }
            return nil
        }
        defer { api.freeBuffer(ptr) }

        let srcW = Int(img.width)
        let srcH = Int(img.height)
        let colors = Int(img.colors)
        let longEdge = max(srcW, srcH)
        let scale = longEdge > maxPixelSize ? Double(maxPixelSize) / Double(longEdge) : 1.0
        let outW = max(1, Int((Double(srcW) * scale).rounded()))
        let outH = max(1, Int((Double(srcH) * scale).rounded()))

        let gain = img.headroomScale * powf(2.0, img.baselineExposureEV + Self.exposureCalibrationEV)
        let srcU16 = UnsafeRawPointer(ptr).assumingMemoryBound(to: UInt16.self)

        var rgba = Data(count: outW * outH * 4)
        rgba.withUnsafeMutableBytes { dstRaw in
            guard let dst = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return }
            func toSRGB8(_ linear: Float) -> UInt8 {
                let x = max(0.0 as Float, min(1.0 as Float, linear))
                let s: Float = x <= 0.0031308 ? (12.92 * x) : (1.055 * powf(x, 1.0 / 2.4) - 0.055)
                return UInt8(max(0, min(255, Int((s * 255.0).rounded()))))
            }
            for y in 0..<outH {
                let sy = min(srcH - 1, Int((Double(y) + 0.5) * Double(srcH) / Double(outH)))
                for x in 0..<outW {
                    let sx = min(srcW - 1, Int((Double(x) + 0.5) * Double(srcW) / Double(outW)))
                    let idx = (sy * srcW + sx) * colors
                    let rLin: Float
                    let gLin: Float
                    let bLin: Float
                    if colors >= 3 {
                        let r20 = Float(srcU16[idx + 0]) * (gain / 65535.0)
                        let g20 = Float(srcU16[idx + 1]) * (gain / 65535.0)
                        let b20 = Float(srcU16[idx + 2]) * (gain / 65535.0)
                        rLin = 1.6603637 * r20 - 0.5875414 * g20 - 0.0728223 * b20
                        gLin = -0.1245633 * r20 + 1.1329115 * g20 - 0.0083482 * b20
                        bLin = -0.0181575 * r20 - 0.1006013 * g20 + 1.1187588 * b20
                    } else {
                        let v = Float(srcU16[idx]) * (gain / 65535.0)
                        rLin = v; gLin = v; bLin = v
                    }
                    let o = (y * outW + x) * 4
                    dst[o + 0] = toSRGB8(rLin)
                    dst[o + 1] = toSRGB8(gLin)
                    dst[o + 2] = toSRGB8(bLin)
                    dst[o + 3] = 255
                }
            }
        }

        guard let provider = CGDataProvider(data: rgba as CFData),
              let cs = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        return CGImage(
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: outW * 4,
            space: cs,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private func orientCGImage(_ image: CGImage, librawFlip: Int) -> CGImage? {
        let exifOrientation: Int32
        switch librawFlip {
        case 1: exifOrientation = 2
        case 2: exifOrientation = 4
        case 3: exifOrientation = 3
        case 4: exifOrientation = 5
        case 5: exifOrientation = 8
        case 6: exifOrientation = 6
        case 7: exifOrientation = 7
        default: return image
        }
        let ci = CIImage(cgImage: image).oriented(forExifOrientation: exifOrientation)
        let ctx = CIContext(options: [.useSoftwareRenderer: false])
        return ctx.createCGImage(ci, from: ci.extent)
    }

    // MARK: - Linear Texture Decode (Scene-Referred extendedLinearSRGB .rgba16Float)

    public func decodeToLinearTexture(
        url: URL,
        maxLongEdge: Int? = 2048,
        device: MTLDevice,
        commandQueue: MTLCommandQueue? = nil,
        shouldCancel: (() -> Bool)? = nil
    ) throws -> MTLTexture {
        guard let api else {
            throw RAWLoaderError.rawDecodeFailed(url)
        }

        // Preview requests (<= 2400px) may run concurrently (2 slots) while full-res decodes
        // stay serialized (1 slot) to cap peak 45MP–100MP LibRaw working memory.
        let isPreviewRequest = (maxLongEdge != nil && (maxLongEdge ?? 0) <= 2400)
        let semaphore = isPreviewRequest ? previewSemaphore : fullResSemaphore
        semaphore.wait()
        defer { semaphore.signal() }

        if shouldCancel?() == true || Task.isCancelled {
            throw CancellationError()
        }

        let cancelBox = CancelBox {
            (shouldCancel?() ?? false) || Task.isCancelled
        }
        let cancelCallback: CancelCheckFn = { ctx in
            guard let ctx else { return 0 }
            let box = Unmanaged<CancelBox>.fromOpaque(ctx).takeUnretainedValue()
            return box.shouldCancel() ? 1 : 0
        }

        var decoded = CLinearImage()
        let requestedEdge = Int32(maxLongEdge ?? 0)
        let rc: Int32 = withExtendedLifetime(cancelBox) {
            let opaque = Unmanaged.passUnretained(cancelBox).toOpaque()
            return url.path.withCString { cPath in
                withUnsafeMutablePointer(to: &decoded) { ptr in
                    api.decodeLinearRec2020(
                        cPath,
                        requestedEdge,
                        3, // AHD demosaic for crisp full-res output
                        2, // Highlight Blend: preserves unclipped luminance headroom with zero magenta cast
                        0, // Keep film grain & detail pristine; no heavy FBDD smoothing
                        cancelCallback,
                        opaque,
                        UnsafeMutableRawPointer(ptr)
                    )
                }
            }
        }

        if rc == -100009 || Task.isCancelled || shouldCancel?() == true {
            if let p = decoded.data { api.freeBuffer(p) }
            throw CancellationError()
        }

        guard rc == 0,
              let rawPtr = decoded.data,
              decoded.width > 0,
              decoded.height > 0,
              decoded.bits == 16,
              (decoded.colors == 3 || decoded.colors == 1),
              decoded.dataSize > 0 else {
            if let p = decoded.data { api.freeBuffer(p) }
            throw RAWLoaderError.rawDecodeFailed(url)
        }
        defer { api.freeBuffer(rawPtr) }

        let srcW = Int(decoded.width)
        let srcH = Int(decoded.height)
        let colors = Int(decoded.colors)

        let maxTexDim = RenderEngine.maxTextureDimension(for: device)
        let capEdge = maxLongEdge.map { max(1, min($0, maxTexDim)) } ?? maxTexDim
        let outW: Int
        let outH: Int
        if max(srcW, srcH) > capEdge {
            let scale = Double(capEdge) / Double(max(srcW, srcH))
            outW = min(maxTexDim, max(1, Int((Double(srcW) * scale).rounded(.down))))
            outH = min(maxTexDim, max(1, Int((Double(srcH) * scale).rounded(.down))))
        } else {
            outW = max(1, srcW)
            outH = max(1, srcH)
        }

        let totalEV = decoded.baselineExposureEV + Self.exposureCalibrationEV
        let linearScale = decoded.headroomScale * powf(2.0, totalEV)

        return try uploadToMetalTexture(
            srcBytes: rawPtr,
            byteCount: Int(decoded.dataSize),
            srcWidth: srcW,
            srcHeight: srcH,
            outWidth: outW,
            outHeight: outH,
            colors: colors,
            linearScale: linearScale,
            device: device,
            preferredQueue: commandQueue
        )
    }

    // MARK: - GPU Upload + Exact Rec.2020 -> extendedLinearSRGB Conversion

    private func getMetalResources(for device: MTLDevice) throws -> (MTLComputePipelineState, MTLCommandQueue) {
        pipelineLock.lock()
        defer { pipelineLock.unlock() }

        let key = device.registryID
        if let cached = pipelineCache[key] {
            return cached
        }

        let library = try device.makeLibrary(source: Self.convertMetalSource, options: nil)
        guard let fn = library.makeFunction(name: "libraw_rec2020_to_linear_srgb"),
              let queue = device.makeCommandQueue() else {
            throw RAWLoaderError.textureCreationFailed
        }
        let pipeline = try device.makeComputePipelineState(function: fn)
        pipelineCache[key] = (pipeline, queue)
        return (pipeline, queue)
    }

    private func uploadToMetalTexture(
        srcBytes: UnsafeRawPointer,
        byteCount: Int,
        srcWidth: Int,
        srcHeight: Int,
        outWidth: Int,
        outHeight: Int,
        colors: Int,
        linearScale: Float,
        device: MTLDevice,
        preferredQueue: MTLCommandQueue?
    ) throws -> MTLTexture {
        let (pipeline, fallbackQueue) = try getMetalResources(for: device)
        let queue = preferredQueue ?? fallbackQueue

        let maxTexDim = RenderEngine.maxTextureDimension(for: device)
        guard byteCount > 0,
              byteCount <= device.maxBufferLength,
              outWidth >= 1, outHeight >= 1,
              outWidth <= maxTexDim, outHeight <= maxTexDim,
              let srcBuffer = device.makeBuffer(bytes: srcBytes, length: byteCount, options: .storageModeShared) else {
            throw RAWLoaderError.textureCreationFailed
        }

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: outWidth,
            height: outHeight,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        desc.storageMode = .private

        guard let dstTexture = device.makeTexture(descriptor: desc),
              let cmdBuf = queue.makeCommandBuffer(),
              let encoder = cmdBuf.makeComputeCommandEncoder() else {
            throw RAWLoaderError.textureCreationFailed
        }

        var uniforms = ConvertUniforms(
            srcWidth: UInt32(srcWidth),
            srcHeight: UInt32(srcHeight),
            outWidth: UInt32(outWidth),
            outHeight: UInt32(outHeight),
            colors: UInt32(colors),
            linearScale: linearScale
        )

        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(srcBuffer, offset: 0, index: 0)
        encoder.setBytes(&uniforms, length: MemoryLayout<ConvertUniforms>.stride, index: 1)
        encoder.setTexture(dstTexture, index: 0)

        let w = pipeline.threadExecutionWidth
        let h = max(1, pipeline.maxTotalThreadsPerThreadgroup / w)
        let tgSize = MTLSize(width: w, height: h, depth: 1)
        let gridSize = MTLSize(width: outWidth, height: outHeight, depth: 1)
        encoder.dispatchThreads(gridSize, threadsPerThreadgroup: tgSize)
        encoder.endEncoding()

        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()

        return dstTexture
    }

    private static let convertMetalSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct LibRawConvertUniforms {
        uint srcWidth;
        uint srcHeight;
        uint outWidth;
        uint outHeight;
        uint colors;
        float linearScale;
    };

    inline float3 readSrcPixel(device const ushort* src, uint x, uint y, uint srcW, uint colors) {
        uint idx = (y * srcW + x) * colors;
        if (colors >= 3) {
            return float3(float(src[idx]), float(src[idx + 1]), float(src[idx + 2])) * (1.0f / 65535.0f);
        } else {
            float v = float(src[idx]) * (1.0f / 65535.0f);
            return float3(v, v, v);
        }
    }

    kernel void libraw_rec2020_to_linear_srgb(
        device const ushort* src [[buffer(0)]],
        constant LibRawConvertUniforms& u [[buffer(1)]],
        texture2d<half, access::write> dst [[texture(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= u.outWidth || gid.y >= u.outHeight) return;

        float3 rec2020;
        if (u.srcWidth == u.outWidth && u.srcHeight == u.outHeight) {
            rec2020 = readSrcPixel(src, gid.x, gid.y, u.srcWidth, u.colors);
        } else {
            // Exact area-weighted box average over the source footprint for alias-free proxy downscaling
            float fx0 = float(gid.x) * float(u.srcWidth) / float(u.outWidth);
            float fx1 = float(gid.x + 1) * float(u.srcWidth) / float(u.outWidth);
            float fy0 = float(gid.y) * float(u.srcHeight) / float(u.outHeight);
            float fy1 = float(gid.y + 1) * float(u.srcHeight) / float(u.outHeight);

            uint ix0 = uint(floor(fx0));
            uint ix1 = min(u.srcWidth, max(ix0 + 1, uint(ceil(fx1))));
            uint iy0 = uint(floor(fy0));
            uint iy1 = min(u.srcHeight, max(iy0 + 1, uint(ceil(fy1))));

            // Cap stride to keep extreme downscales bounded while covering the full footprint
            uint stepX = max(1u, (ix1 - ix0 + 5u) / 6u);
            uint stepY = max(1u, (iy1 - iy0 + 5u) / 6u);

            float3 acc = float3(0.0f);
            float wSum = 0.0f;
            for (uint y = iy0; y < iy1; y += stepY) {
                float wy = max(0.0f, min(fy1, float(y + stepY)) - max(fy0, float(y)));
                for (uint x = ix0; x < ix1; x += stepX) {
                    float wx = max(0.0f, min(fx1, float(x + stepX)) - max(fx0, float(x)));
                    float w = wx * wy;
                    acc += readSrcPixel(src, x, y, u.srcWidth, u.colors) * w;
                    wSum += w;
                }
            }
            rec2020 = (wSum > 1e-6f) ? (acc / wSum) : readSrcPixel(src, min(ix0, u.srcWidth - 1), min(iy0, u.srcHeight - 1), u.srcWidth, u.colors);
        }

        rec2020 *= u.linearScale;

        float3 linearSRGB;
        if (u.colors >= 3) {
            // Exact inverse of LibRaw_constants::rec2020_rgb (D65 -> extendedLinearSRGB)
            // Preserves >1.0 HDR highlights and <0.0 wide-gamut Display P3 / Adobe RGB excursions
            linearSRGB = float3(
                 1.6603637f * rec2020.r - 0.5875414f * rec2020.g - 0.0728223f * rec2020.b,
                -0.1245633f * rec2020.r + 1.1329115f * rec2020.g - 0.0083482f * rec2020.b,
                -0.0181575f * rec2020.r - 0.1006013f * rec2020.g + 1.1187588f * rec2020.b
            );
            linearSRGB = max(linearSRGB, float3(-0.5f));
        } else {
            linearSRGB = max(rec2020, float3(0.0f));
        }

        dst.write(half4(half3(linearSRGB), half(1.0h)), gid);
    }
    """
}
