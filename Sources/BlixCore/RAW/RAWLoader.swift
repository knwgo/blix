import Foundation
import CoreImage
import CoreGraphics
import ImageIO
import Metal

public enum RAWLoaderError: LocalizedError {
    case unsupportedFormat(String)
    case fileNotFound(URL)
    case metadataReadFailed(URL)
    case rawDecodeFailed(URL)
    case textureCreationFailed

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            return "Unsupported file format '.\(ext)'. Blix only supports camera RAW files (e.g., NEF, ARW, CR3, RAF, DNG)."
        case .fileNotFound(let url):
            return "RAW file not found: \(url.path)"
        case .metadataReadFailed(let url):
            return "Failed to read metadata from RAW file: \(url.lastPathComponent)"
        case .rawDecodeFailed(let url):
            return "Failed to decode RAW image: \(url.lastPathComponent)"
        case .textureCreationFailed:
            return "Failed to allocate Metal texture for RAW image."
        }
    }
}

public enum RAWDecodeBackend: String, Sendable {
    case automatic
    case appleNative
    case libraw
}

public struct RAWLightTableEXIF: Equatable, Sendable {
    public let captureDate: String?
    public let captureTimestamp: Date?
    public let iso: Int?

    public init(captureDate: String? = nil, captureTimestamp: Date? = nil, iso: Int? = nil) {
        self.captureDate = captureDate
        self.captureTimestamp = captureTimestamp
        self.iso = iso
    }
}

public final class RAWLoader: Sendable {
    public static let supportedExtensions: Set<String> = [
        "nef", "nrw", "arw", "srf", "sr2", "cr2", "cr3", "raf", "dng",
        "orf", "rw2", "rwl", "pef", "srw", "iiq", "3fr", "fff", "erf",
        "kdc", "dcr", "mrw", "mos", "x3f", "gpr", "raw"
    ]

    public static func isSupportedRAW(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return !ext.isEmpty && supportedExtensions.contains(ext)
    }

    public init() {}

    /// Applies EXIF/TIFF orientation (`5...8` swap width & height) to raw sensor pixel dimensions
    /// so metadata dimensions match `CIRAWFilter.outputImage` upright coordinates.
    public static func orientedDimensions(rawWidth: Int, rawHeight: Int, orientation: Int?) -> (width: Int, height: Int) {
        if let o = orientation, (5...8).contains(o) {
            return (rawHeight, rawWidth)
        }
        return (rawWidth, rawHeight)
    }

    public func loadMetadata(from url: URL) throws -> RAWMetadata {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw RAWLoaderError.fileNotFound(url)
        }
        guard Self.isSupportedRAW(url: url) else {
            throw RAWLoaderError.unsupportedFormat(url.pathExtension)
        }

        let srcOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        let source = CGImageSourceCreateWithURL(url as CFURL, srcOptions as CFDictionary)
        var rawProps = (source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }) ?? [:]
        let tiff = rawProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = rawProps[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let orientation = (rawProps[kCGImagePropertyOrientation] as? Int)
            ?? (tiff?[kCGImagePropertyTIFFOrientation] as? Int)

        var width = rawProps[kCGImagePropertyPixelWidth] as? Int ?? 0
        var height = rawProps[kCGImagePropertyPixelHeight] as? Int ?? 0
        if width > 0 && height > 0 {
            let oriented = Self.orientedDimensions(rawWidth: width, rawHeight: height, orientation: orientation)
            width = oriented.width
            height = oriented.height
        }

        var make = tiff?[kCGImagePropertyTIFFMake] as? String
        var model = tiff?[kCGImagePropertyTIFFModel] as? String
        var lens = exif?[kCGImagePropertyExifLensModel] as? String
        var focalLength = exif?[kCGImagePropertyExifFocalLength] as? Double
        var aperture = exif?[kCGImagePropertyExifFNumber] as? Double
        var shutter = exif?[kCGImagePropertyExifExposureTime] as? Double
        var iso = Self.extractEXIFISO(from: exif)

        // Fallback to CIRAWFilter oriented output extent (or nativeSize) if ImageIO dimensions are missing
        if width == 0 || height == 0 {
            if let filter = CIRAWFilter(imageURL: url) {
                if let ext = filter.outputImage?.extent, ext.width > 0, ext.height > 0 {
                    width = Int(ext.width.rounded())
                    height = Int(ext.height.rounded())
                } else {
                    let oriented = Self.orientedDimensions(
                        rawWidth: Int(filter.nativeSize.width),
                        rawHeight: Int(filter.nativeSize.height),
                        orientation: orientation
                    )
                    width = oriented.width
                    height = oriented.height
                }
            }
        }

        // Seamless LibRaw metadata fallback for newer camera bodies not recognized by host macOS ImageIO
        let needsLibRawMeta = (source == nil) || (width == 0 || height == 0) || (make == nil && model == nil)
        if needsLibRawMeta, LibRawDecoder.shared.canUseAsFallback, let lrMeta = LibRawDecoder.shared.readMetadata(from: url) {
            if width == 0 || height == 0 {
                width = lrMeta.width
                height = lrMeta.height
            }
            if make == nil { make = lrMeta.cameraMake }
            if model == nil { model = lrMeta.cameraModel }
            if lens == nil { lens = lrMeta.lensModel }
            if focalLength == nil { focalLength = lrMeta.focalLength }
            if aperture == nil { aperture = lrMeta.aperture }
            if shutter == nil { shutter = lrMeta.shutterSpeed }
            if iso == nil { iso = lrMeta.iso }
            if rawProps.isEmpty {
                rawProps = LibRawDecoder.synthesizeImageIOProperties(from: lrMeta)
            }
        } else if source == nil {
            throw RAWLoaderError.metadataReadFailed(url)
        }

        return RAWMetadata(
            fileName: url.lastPathComponent,
            fileURL: url,
            width: width,
            height: height,
            cameraMake: make,
            cameraModel: model,
            lensModel: lens,
            focalLength: focalLength,
            aperture: aperture,
            shutterSpeed: shutter,
            iso: iso,
            rawProperties: rawProps
        )
    }

    /// Extracts positive ISO speed from an ImageIO EXIF dictionary, checking standard
    /// `ISOSpeedRatings` first and falling back to EXIF 2.3 sensitivity tags.
    public static func extractEXIFISO(from exif: [CFString: Any]?) -> Int? {
        guard let exif else { return nil }
        if let list = exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber],
           let first = list.first?.intValue, first > 0 {
            return first
        }
        let fallbackKeys: [CFString] = [
            kCGImagePropertyExifRecommendedExposureIndex,
            kCGImagePropertyExifStandardOutputSensitivity,
            kCGImagePropertyExifISOSpeed
        ]
        for key in fallbackKeys {
            if let num = exif[key] as? NSNumber, num.intValue > 0 {
                return num.intValue
            }
        }
        return nil
    }

    private static func parseEXIFDateString(_ rawDate: String?) -> String? {
        guard let dateStr = rawDate?.trimmingCharacters(in: .whitespacesAndNewlines),
              dateStr.count >= 10 else {
            return nil
        }
        let datePart = String(dateStr.prefix(10))
        let parts = datePart.split(separator: ":")
        if parts.count == 3,
           let year = Int(parts[0]), (1900...2100).contains(year),
           let month = Int(parts[1]), (1...12).contains(month),
           let day = Int(parts[2]), (1...31).contains(day) {
            return String(format: "%04d.%02d.%02d", year, month, day)
        }
        return nil
    }

    private static func parseEXIFTimestamp(_ rawDate: String?) -> Date? {
        guard let dateStr = rawDate?.trimmingCharacters(in: .whitespacesAndNewlines),
              dateStr.count >= 19 else {
            return nil
        }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return fmt.date(from: String(dateStr.prefix(19)))
    }

    private static func formatCaptureDate(_ date: Date) -> String? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        if let y = comps.year, let m = comps.month, let d = comps.day, (1900...2100).contains(y) {
            return String(format: "%04d.%02d.%02d", y, m, d)
        }
        return nil
    }

    /// Reads capture date (`YYYY.MM.DD`), 1-second capture timestamp, and EXIF ISO in a single
    /// ImageIO header pass (falling back at most once to LibRaw when fields are missing).
    public func loadLightTableEXIF(from url: URL) -> RAWLightTableEXIF {
        var captureDate: String?
        var captureTimestamp: Date?
        var iso: Int?

        let srcOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let source = CGImageSourceCreateWithURL(url as CFURL, srcOptions as CFDictionary),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            let rawDate = (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized] as? String)
            captureDate = Self.parseEXIFDateString(rawDate)
            captureTimestamp = Self.parseEXIFTimestamp(rawDate)
            iso = Self.extractEXIFISO(from: exif)
        }

        if (captureDate == nil || captureTimestamp == nil || iso == nil),
           LibRawDecoder.shared.canUseAsFallback,
           let lrMeta = LibRawDecoder.shared.readMetadata(from: url) {
            if captureDate == nil, let date = lrMeta.captureDate {
                captureDate = Self.formatCaptureDate(date)
            }
            if captureTimestamp == nil {
                captureTimestamp = lrMeta.captureDate
            }
            if iso == nil, let lrISO = lrMeta.iso, lrISO > 0 {
                iso = lrISO
            }
        }

        return RAWLightTableEXIF(
            captureDate: captureDate,
            captureTimestamp: captureTimestamp,
            iso: iso
        )
    }

    /// Reads the strict EXIF capture date (`DateTimeOriginal`, falling back only to `DateTimeDigitized`).
    /// Never uses file modification date or TIFF DateTime. Returns `YYYY.MM.DD` or `nil`.
    public func loadCaptureDateString(from url: URL) -> String? {
        let srcOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let source = CGImageSourceCreateWithURL(url as CFURL, srcOptions as CFDictionary),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            let rawDate = (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized] as? String)
            if let parsed = Self.parseEXIFDateString(rawDate) {
                return parsed
            }
        }

        // Fallback to LibRaw EXIF timestamp for RAW containers unsupported by host macOS ImageIO
        if LibRawDecoder.shared.canUseAsFallback, let date = LibRawDecoder.shared.readMetadata(from: url)?.captureDate {
            return Self.formatCaptureDate(date)
        }
        return nil
    }

    /// Reads the strict EXIF capture timestamp (`DateTimeOriginal`, falling back to `DateTimeDigitized`)
    /// at 1-second precision for burst-group detection during Light Table culling.
    public func loadCaptureTimestamp(from url: URL) -> Date? {
        let srcOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let source = CGImageSourceCreateWithURL(url as CFURL, srcOptions as CFDictionary),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            let rawDate = (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized] as? String)
            if let parsed = Self.parseEXIFTimestamp(rawDate) {
                return parsed
            }
        }

        guard LibRawDecoder.shared.canUseAsFallback else { return nil }
        return LibRawDecoder.shared.readMetadata(from: url)?.captureDate
    }

    /// Decodes a RAW file into a 16-bit half-float linear sRGB Metal texture.
    /// Top-left of the photo corresponds to Metal texture (0, 0).
    /// Uses macOS `CIRAWFilter` first and seamlessly falls back to `LibRaw` when the host
    /// macOS version does not support the camera body or compression format.
    /// Pass `commandQueue` (matching `ciContext`'s backing queue) whenever the returned texture will be
    /// consumed on a *different* `MTLCommandQueue` (e.g. `backgroundCIContext` -> main `commandQueue`),
    /// so GPU writes are committed and completed before returning.
    public func decodeToLinearTexture(
        url: URL,
        maxLongEdge: Int? = 2048,
        device: MTLDevice,
        ciContext: CIContext,
        commandQueue: MTLCommandQueue? = nil,
        backend: RAWDecodeBackend = .automatic
    ) throws -> MTLTexture {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw RAWLoaderError.fileNotFound(url)
        }
        guard Self.isSupportedRAW(url: url) else {
            throw RAWLoaderError.unsupportedFormat(url.pathExtension)
        }

        switch backend {
        case .appleNative:
            return try decodeWithCIRAWFilter(
                url: url,
                maxLongEdge: maxLongEdge,
                device: device,
                ciContext: ciContext,
                commandQueue: commandQueue
            )

        case .libraw:
            return try LibRawDecoder.shared.decodeToLinearTexture(
                url: url,
                maxLongEdge: maxLongEdge,
                device: device,
                commandQueue: commandQueue
            )

        case .automatic:
            do {
                return try decodeWithCIRAWFilter(
                    url: url,
                    maxLongEdge: maxLongEdge,
                    device: device,
                    ciContext: ciContext,
                    commandQueue: commandQueue
                )
            } catch let nativeError {
                guard LibRawDecoder.shared.canUseAsFallback else {
                    throw nativeError
                }
                return try LibRawDecoder.shared.decodeToLinearTexture(
                    url: url,
                    maxLongEdge: maxLongEdge,
                    device: device,
                    commandQueue: commandQueue
                )
            }
        }
    }

    private func decodeWithCIRAWFilter(
        url: URL,
        maxLongEdge: Int?,
        device: MTLDevice,
        ciContext: CIContext,
        commandQueue: MTLCommandQueue?
    ) throws -> MTLTexture {
        guard let rawFilter = CIRAWFilter(imageURL: url) else {
            throw RAWLoaderError.rawDecodeFailed(url)
        }

        let maxTexDim = RenderEngine.maxTextureDimension(for: device)
        let effectiveMaxEdge = maxLongEdge.map { max(1, min($0, maxTexDim)) } ?? maxTexDim

        let nativeSize = rawFilter.nativeSize
        let nativeLong = max(nativeSize.width, nativeSize.height)
        if nativeLong > 0 {
            let scale = min(1.0, Double(effectiveMaxEdge) / Double(nativeLong))
            rawFilter.scaleFactor = Float(scale)
        } else {
            rawFilter.scaleFactor = 1.0
        }

        // True scene-referred linear RAW decode:
        // Disable Apple's consumer per-channel auto-boost (`boostAmount`, `boostShadowAmount`), which
        // over-lifts midtones, flattens shadow depth, and desaturates warm highlights (e.g. washing
        // golden sunsets into milky yellow-white). Keep `extendedDynamicRangeAmount = 2.0` so sensor
        // highlights > 1.0 remain unclipped, and apply pure linear +0.66 EV normalization so camera
        // 18% middle gray lands cleanly on 0.18 linear before our H&D Filmic Base Curve.
        rawFilter.isDraftModeEnabled = false
        rawFilter.boostAmount = 0.0
        rawFilter.boostShadowAmount = 0.0
        rawFilter.sharpnessAmount = 0.0
        rawFilter.contrastAmount = 0.0
        rawFilter.detailAmount = 0.0
        rawFilter.luminanceNoiseReductionAmount = 0.0
        rawFilter.colorNoiseReductionAmount = 0.20
        rawFilter.extendedDynamicRangeAmount = 2.0
        // Fujifilm DR200/DR400 deliberately underexposes the sensor by 1-2 EV to preserve highlight
        // roll-off and relies on the RAW developer to lift midtones back up. Apple's CIRAWFilter
        // currently ignores Fuji's DR tags (reporting fixed baselineExposure ~+0.05 EV). Guard with
        // baselineExposure < 0.75 so any future macOS update that incorporates DR200/400 is never double-boosted.
        let fujiDREV = Self.readFujiDynamicRangeEV(from: url)
        if fujiDREV > 0.01 && rawFilter.baselineExposure < 0.75 {
            rawFilter.exposure = 0.66 + Float(fujiDREV)
        } else {
            rawFilter.exposure = 0.66
        }

        guard var outputImage = rawFilter.outputImage else {
            throw RAWLoaderError.rawDecodeFailed(url)
        }

        var extent = outputImage.extent
        guard extent.width > 0, extent.height > 0 else {
            throw RAWLoaderError.rawDecodeFailed(url)
        }

        // Normalize origin to (0, 0)
        outputImage = outputImage
            .transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))

        // Defense-in-depth: guarantee texture dimensions never exceed the Metal 2D GPU ceiling
        // (e.g. panoramas >16384px, Float scaleFactor rounding, or linear DNGs that ignore scaleFactor).
        var outWidth = max(1, Int(extent.width.rounded()))
        var outHeight = max(1, Int(extent.height.rounded()))
        if outWidth > maxTexDim || outHeight > maxTexDim {
            let clampScale = Double(maxTexDim) / max(Double(extent.width), Double(extent.height))
            outputImage = outputImage.transformed(by: CGAffineTransform(scaleX: clampScale, y: clampScale))
            extent = outputImage.extent
            outputImage = outputImage.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
            outWidth = min(maxTexDim, max(1, Int(floor(extent.width))))
            outHeight = min(maxTexDim, max(1, Int(floor(extent.height))))
        }

        // Flip Y so Metal texture row 0 is top of image
        outputImage = outputImage
            .transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -extent.height))

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: outWidth,
            height: outHeight,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        desc.storageMode = .private

        guard let texture = device.makeTexture(descriptor: desc) else {
            throw RAWLoaderError.textureCreationFailed
        }

        guard let linearSRGB = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else {
            throw RAWLoaderError.textureCreationFailed
        }

        let renderBounds = CGRect(x: 0, y: 0, width: outWidth, height: outHeight)
        if let queue = commandQueue, let cmdBuf = queue.makeCommandBuffer() {
            ciContext.render(
                outputImage,
                to: texture,
                commandBuffer: cmdBuf,
                bounds: renderBounds,
                colorSpace: linearSRGB
            )
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
        } else {
            ciContext.render(
                outputImage,
                to: texture,
                commandBuffer: nil,
                bounds: renderBounds,
                colorSpace: linearSRGB
            )
        }

        return texture
    }

    /// Extracts a fast embedded JPEG thumbnail (falling back to full RAW thumbnail / LibRaw / draft decode)
    /// for Light Table grid, filmstrip & instant loupe previews. Automatically rejects tiny postage-stamp
    /// EXIF thumbnails (e.g. 160x120 in stitched panorama DNGs) and re-renders from the RAW image.
    public func loadThumbnail(from url: URL, maxPixelSize: Int = 480) -> CGImage? {
        guard FileManager.default.fileExists(atPath: url.path),
              Self.isSupportedRAW(url: url) else {
            return nil
        }

        let safeMaxPixel = max(64, min(maxPixelSize, RenderEngine.maxTextureDimension))
        let minAcceptable = safeMaxPixel >= 1200 ? 1200 : max(64, Int(Double(safeMaxPixel) * 0.65))
        let srcOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let source = CGImageSourceCreateWithURL(url as CFURL, srcOptions as CFDictionary) {
            let fastOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                kCGImageSourceCreateThumbnailFromImageAlways: false,
                kCGImageSourceThumbnailMaxPixelSize: safeMaxPixel,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            let fastImg = CGImageSourceCreateThumbnailAtIndex(source, 0, fastOptions as CFDictionary)
            if let cgImage = fastImg, max(cgImage.width, cgImage.height) >= minAcceptable {
                return cgImage
            }

            let alwaysOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: safeMaxPixel,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            if let rendered = CGImageSourceCreateThumbnailAtIndex(source, 0, alwaysOptions as CFDictionary) {
                return rendered
            }
            if let fastImg {
                return fastImg
            }
        }

        // Fast fallback for RAWs unsupported by macOS ImageIO: LibRaw embedded JPEG extraction (or half-size decode)
        if LibRawDecoder.shared.canUseAsFallback, let lrThumb = LibRawDecoder.shared.extractThumbnail(from: url, maxPixelSize: safeMaxPixel) {
            return lrThumb
        }

        // Final fallback: draft-mode CIRAWFilter thumbnail
        guard let rawFilter = CIRAWFilter(imageURL: url) else { return nil }
        let nativeLong = max(rawFilter.nativeSize.width, rawFilter.nativeSize.height)
        if nativeLong > 0 {
            rawFilter.scaleFactor = Float(min(1.0, Double(safeMaxPixel) / Double(nativeLong)))
        }
        rawFilter.isDraftModeEnabled = true
        guard let ciImg = rawFilter.outputImage else { return nil }
        let ctx = CIContext(options: [.useSoftwareRenderer: false])
        return ctx.createCGImage(ciImg, from: ciImg.extent)
    }

    /// Loads the highest native-resolution display preview (up to `maxPixelSize`, default `16384px`)
    /// for Light Table HQ display and Compare Mode optical loupe inspection.
    /// Uses high-resolution embedded previews when they cover >= 90% of native sensor resolution
    /// (e.g. Nikon Z7 II 8256x5504 in ~120ms) OR are >= 3000px on the long edge (e.g. Fujifilm X-S10
    /// 4416x2944 13MP JPEG), avoiding unnecessary ImageIO RAW fallbacks that cause exposure/lens jumps,
    /// while still falling back to full RAW decoding for small previews (e.g. Sony 1616px ARW or 160px DNG).
    public func loadFullResPreview(
        from url: URL,
        maxPixelSize: Int = RenderEngine.maxTextureDimension
    ) -> CGImage? {
        guard FileManager.default.fileExists(atPath: url.path),
              Self.isSupportedRAW(url: url) else {
            return nil
        }

        let safeMax = max(256, min(maxPixelSize, RenderEngine.maxTextureDimension))
        let srcOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let source = CGImageSourceCreateWithURL(url as CFURL, srcOptions as CFDictionary) {
            var expectedLong = 0
            if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
                let orientation = (props[kCGImagePropertyOrientation] as? Int)
                    ?? (tiff?[kCGImagePropertyTIFFOrientation] as? Int)
                let rawW = props[kCGImagePropertyPixelWidth] as? Int ?? 0
                let rawH = props[kCGImagePropertyPixelHeight] as? Int ?? 0
                if rawW > 0 && rawH > 0 {
                    let oriented = Self.orientedDimensions(rawWidth: rawW, rawHeight: rawH, orientation: orientation)
                    expectedLong = min(safeMax, max(oriented.width, oriented.height))
                }
            }

            let fastOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                kCGImageSourceCreateThumbnailFromImageAlways: false,
                kCGImageSourceThumbnailMaxPixelSize: safeMax,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            let fastImg = CGImageSourceCreateThumbnailAtIndex(source, 0, fastOptions as CFDictionary)
            if let cg = fastImg {
                let gotLong = max(cg.width, cg.height)
                let threshold = expectedLong > 0 ? Int(Double(expectedLong) * 0.90) : 4000
                if gotLong >= threshold || gotLong >= 3000 {
                    return cg
                }
            }

            let fullOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: safeMax,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            if let fullCG = CGImageSourceCreateThumbnailAtIndex(source, 0, fullOptions as CFDictionary) {
                return fullCG
            }
            if let fastImg {
                return fastImg
            }
        }

        if LibRawDecoder.shared.canUseAsFallback,
           let lrImg = LibRawDecoder.shared.extractThumbnail(from: url, maxPixelSize: safeMax) {
            return lrImg
        }

        guard let rawFilter = CIRAWFilter(imageURL: url) else { return nil }
        let nativeLong = max(rawFilter.nativeSize.width, rawFilter.nativeSize.height)
        if nativeLong > 0 {
            rawFilter.scaleFactor = Float(min(1.0, Double(safeMax) / Double(nativeLong)))
        }
        rawFilter.isDraftModeEnabled = false
        guard let ciImg = rawFilter.outputImage else { return nil }
        let ctx = CIContext(options: [.useSoftwareRenderer: false])
        return ctx.createCGImage(ciImg, from: ciImg.extent)
    }

    // MARK: - Fujifilm RAF Dynamic Range (DR200 / DR400) EV Parsing

    /// Reads Fujifilm's `DevelopmentDynamicRange` (`0x1403`, falling back to `AutoDynamicRange` `0x140B`)
    /// from a `.RAF` file's embedded JPEG APP1 EXIF MakerNote without reading the full RAW payload.
    /// Returns exposure compensation in EV (`DR100 -> 0.0`, `DR200 -> +1.0`, `DR400 -> +2.0`, clamped `[0, 2]`),
    /// or `0.0` for non-RAF / non-Fuji / malformed files.
    public static func readFujiDynamicRangeEV(from url: URL) -> Double {
        guard url.pathExtension.lowercased() == "raf" else { return 0.0 }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }

            guard let header = try handle.read(upToCount: 0x60), header.count >= 0x5C else {
                return 0.0
            }
            guard let (jpegOffset, jpegLength) = parseFujiRAFJPEGSliceBounds(from: header) else {
                return 0.0
            }

            // JPEG APP1 segments are <= 65,535 bytes by spec; 256 KB covers SOI + leading markers + full EXIF/MakerNote.
            let maxSliceBytes: UInt64 = 262_144
            let readCount = Int(min(jpegLength, maxSliceBytes))
            guard readCount >= 16 else { return 0.0 }

            try handle.seek(toOffset: jpegOffset)
            guard let jpegPrefix = try handle.read(upToCount: readCount), jpegPrefix.count >= 16 else {
                return 0.0
            }
            return parseFujiDynamicRangeEVFromJPEG(jpegPrefix)
        } catch {
            return 0.0
        }
    }

    /// Parses Fujifilm DR200/DR400 EV compensation directly from an in-memory `.RAF` header + JPEG slice.
    /// Strictly bounds-checked and overflow-safe on arbitrary or truncated input.
    public static func parseFujiDynamicRangeEV(from headerData: Data) -> Double {
        guard let (jpegOffset, jpegLength) = parseFujiRAFJPEGSliceBounds(from: headerData) else {
            return 0.0
        }
        let total = UInt64(headerData.count)
        guard jpegOffset < total else { return 0.0 }
        let available = total - jpegOffset
        let sliceLen = min(jpegLength, available)
        guard sliceLen >= 16,
              let startOffset = Int(exactly: jpegOffset),
              let length = Int(exactly: sliceLen),
              startOffset <= headerData.count,
              length <= headerData.count - startOffset else {
            return 0.0
        }
        let startIndex = headerData.index(headerData.startIndex, offsetBy: startOffset)
        let endIndex = headerData.index(startIndex, offsetBy: length)
        return parseFujiDynamicRangeEVFromJPEG(Data(headerData[startIndex..<endIndex]))
    }

    private static let fujiRAFMagic: [UInt8] = Array("FUJIFILMCCD-RAW ".utf8)
    private static let exifHeaderBytes: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00] // "Exif\0\0"
    private static let fujiMakerNoteMagic: [UInt8] = Array("FUJIFILM".utf8)

    private static func parseFujiRAFJPEGSliceBounds(from data: Data) -> (offset: UInt64, length: UInt64)? {
        data.withUnsafeBytes { raw in
            guard raw.count >= 0x5C,
                  matchesBytes(raw, at: 0, expected: fujiRAFMagic),
                  let jpegOffset = readU32(raw, at: 0x54, littleEndian: false),
                  let jpegLength = readU32(raw, at: 0x58, littleEndian: false),
                  jpegOffset >= 0x5C,
                  jpegLength >= 16 else {
                return nil
            }
            return (UInt64(jpegOffset), UInt64(jpegLength))
        }
    }

    private static func parseFujiDynamicRangeEVFromJPEG(_ jpegData: Data) -> Double {
        jpegData.withUnsafeBytes { raw in
            guard raw.count >= 16, raw[0] == 0xFF, raw[1] == 0xD8 else { return 0.0 }

            var pos = 2
            var segmentsVisited = 0
            let maxSegments = 64

            while pos < raw.count && segmentsVisited < maxSegments {
                segmentsVisited += 1
                guard raw[pos] == 0xFF else { break }

                // Skip any 0xFF fill bytes before the marker code
                while pos < raw.count && raw[pos] == 0xFF {
                    pos += 1
                }
                guard pos < raw.count else { break }
                let marker = raw[pos]
                pos += 1

                // Stop at EOI, SOS (image scan data), or invalid stuffed byte
                if marker == 0xD9 || marker == 0xDA || marker == 0x00 {
                    break
                }
                // Standalone markers without a length field (RST0..RST7, TEM, SOI)
                if (0xD0...0xD7).contains(marker) || marker == 0x01 || marker == 0xD8 {
                    continue
                }

                guard let segLenU16 = readU16(raw, at: pos, littleEndian: false) else { break }
                let segLen = Int(segLenU16)
                guard segLen >= 2, segLen <= raw.count - pos else { break }

                if marker == 0xE1 && segLen >= 16 && matchesBytes(raw, at: pos + 2, expected: exifHeaderBytes) {
                    let tiffStart = pos + 8
                    let tiffLen = segLen - 8
                    let tiffBuf = UnsafeRawBufferPointer(rebasing: raw[tiffStart..<(tiffStart + tiffLen)])
                    if let ev = parseFujiDynamicRangeEVFromTIFF(tiffBuf) {
                        return ev
                    }
                }

                pos += segLen
            }
            return 0.0
        }
    }

    private static func parseFujiDynamicRangeEVFromTIFF(_ tiff: UnsafeRawBufferPointer) -> Double? {
        guard tiff.count >= 8 else { return nil }
        let littleEndian: Bool
        if tiff[0] == 0x49 && tiff[1] == 0x49 {
            littleEndian = true
        } else if tiff[0] == 0x4D && tiff[1] == 0x4D {
            littleEndian = false
        } else {
            return nil
        }

        guard readU16(tiff, at: 2, littleEndian: littleEndian) == 42,
              let ifd0OffsetU32 = readU32(tiff, at: 4, littleEndian: littleEndian),
              let ifd0Offset = Int(exactly: ifd0OffsetU32),
              ifd0Offset >= 8,
              ifd0Offset < tiff.count else {
            return nil
        }

        // IFD0 -> ExifIFDPointer (0x8769)
        guard let exifPtr = findIFDEntry(in: tiff, ifdOffset: ifd0Offset, littleEndian: littleEndian, targetTag: 0x8769),
              (exifPtr.type == 4 || exifPtr.type == 13),
              exifPtr.count >= 1,
              let exifIFDOffset = Int(exactly: exifPtr.valueOrOffset),
              exifIFDOffset >= 8,
              exifIFDOffset < tiff.count else {
            return nil
        }

        // ExifIFD -> MakerNote (0x927C)
        guard let mnEntry = findIFDEntry(in: tiff, ifdOffset: exifIFDOffset, littleEndian: littleEndian, targetTag: 0x927C),
              mnEntry.count >= 14,
              let mnOffset = Int(exactly: mnEntry.valueOrOffset),
              let mnLength = Int(exactly: mnEntry.count),
              mnOffset >= 8,
              mnOffset <= tiff.count,
              mnLength <= tiff.count - mnOffset else {
            return nil
        }

        let mn = UnsafeRawBufferPointer(rebasing: tiff[mnOffset..<(mnOffset + mnLength)])
        guard matchesBytes(mn, at: 0, expected: fujiMakerNoteMagic),
              let fujiIFDOffsetU32 = readU32(mn, at: 8, littleEndian: true),
              let fujiIFDOffset = Int(exactly: fujiIFDOffsetU32),
              fujiIFDOffset >= 12,
              mn.count >= 2,
              fujiIFDOffset <= mn.count - 2 else {
            return nil
        }

        // Fujifilm MakerNote IFD is always little-endian with offsets relative to "FUJIFILM"
        guard let rawCount = readU16(mn, at: fujiIFDOffset, littleEndian: true) else { return nil }
        let remaining = mn.count - fujiIFDOffset - 2
        let entryCount = min(Int(rawCount), min(remaining / 12, 512))

        var devDR: UInt32 = 0
        var autoDR: UInt32 = 0

        for i in 0..<entryCount {
            let e = fujiIFDOffset + 2 + i * 12
            guard let tag = readU16(mn, at: e, littleEndian: true),
                  let type = readU16(mn, at: e + 2, littleEndian: true),
                  let count = readU32(mn, at: e + 4, littleEndian: true) else {
                break
            }
            if (tag == 0x1403 || tag == 0x140B), count == 1 {
                let value: UInt32?
                if type == 3 {
                    value = readU16(mn, at: e + 8, littleEndian: true).map(UInt32.init)
                } else if type == 4 {
                    value = readU32(mn, at: e + 8, littleEndian: true)
                } else {
                    value = nil
                }
                if let value {
                    if tag == 0x1403 {
                        devDR = value
                    } else {
                        autoDR = value
                    }
                }
            }
        }

        let effectiveDR = devDR > 0 ? devDR : autoDR
        guard effectiveDR >= 100 else { return 0.0 }
        let ev = log2(Double(effectiveDR) / 100.0)
        guard ev.isFinite else { return 0.0 }
        return min(max(ev, 0.0), 2.0)
    }

    private struct TIFFIFDEntry {
        let type: UInt16
        let count: UInt32
        let valueOrOffset: UInt32
    }

    private static func findIFDEntry(
        in buf: UnsafeRawBufferPointer,
        ifdOffset: Int,
        littleEndian: Bool,
        targetTag: UInt16
    ) -> TIFFIFDEntry? {
        guard ifdOffset >= 0, buf.count >= 2, ifdOffset <= buf.count - 2,
              let rawCount = readU16(buf, at: ifdOffset, littleEndian: littleEndian) else {
            return nil
        }
        let remaining = buf.count - ifdOffset - 2
        let entryCount = min(Int(rawCount), min(remaining / 12, 512))
        for i in 0..<entryCount {
            let e = ifdOffset + 2 + i * 12
            guard let tag = readU16(buf, at: e, littleEndian: littleEndian) else { break }
            if tag == targetTag {
                guard let type = readU16(buf, at: e + 2, littleEndian: littleEndian),
                      let count = readU32(buf, at: e + 4, littleEndian: littleEndian),
                      let valOff = readU32(buf, at: e + 8, littleEndian: littleEndian) else {
                    return nil
                }
                return TIFFIFDEntry(type: type, count: count, valueOrOffset: valOff)
            }
        }
        return nil
    }

    private static func matchesBytes(_ buf: UnsafeRawBufferPointer, at offset: Int, expected: [UInt8]) -> Bool {
        guard offset >= 0, expected.count <= buf.count, offset <= buf.count - expected.count else {
            return false
        }
        for i in 0..<expected.count where buf[offset + i] != expected[i] {
            return false
        }
        return true
    }

    private static func readU16(_ buf: UnsafeRawBufferPointer, at offset: Int, littleEndian: Bool) -> UInt16? {
        guard offset >= 0, buf.count >= 2, offset <= buf.count - 2 else { return nil }
        let b0 = UInt16(buf[offset])
        let b1 = UInt16(buf[offset + 1])
        return littleEndian ? (b0 | (b1 << 8)) : ((b0 << 8) | b1)
    }

    private static func readU32(_ buf: UnsafeRawBufferPointer, at offset: Int, littleEndian: Bool) -> UInt32? {
        guard offset >= 0, buf.count >= 4, offset <= buf.count - 4 else { return nil }
        let b0 = UInt32(buf[offset])
        let b1 = UInt32(buf[offset + 1])
        let b2 = UInt32(buf[offset + 2])
        let b3 = UInt32(buf[offset + 3])
        if littleEndian {
            return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
        } else {
            return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
        }
    }
}
