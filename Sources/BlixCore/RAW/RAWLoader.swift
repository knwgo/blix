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
        rawFilter.exposure = 0.66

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
    /// Uses full-resolution embedded previews when they cover >= 90% of native sensor resolution
    /// (e.g. Nikon Z7 II 8256x5504 in ~120ms), and transparently falls back to full RAW decoding
    /// when a camera embeds only a reduced preview (e.g. Sony 1616px ARW or 160px panorama DNG).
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
                if gotLong >= threshold {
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
}
