import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import Metal
import simd
import BlixCore

func check(_ condition: Bool, _ message: String) throws {
    if !condition {
        throw NSError(domain: "BlixVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

func checkEqual<T: FloatingPoint>(_ a: T, _ b: T, accuracy: T, _ message: String) throws {
    if abs(a - b) > accuracy {
        throw NSError(domain: "BlixVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(message): \(a) != \(b)"])
    }
}

func XCTUnwrapCompat<T>(_ val: T?, _ message: String = "Unexpected nil") throws -> T {
    guard let v = val else {
        throw NSError(domain: "BlixVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    return v
}

@main
struct VerifyRunner {
    static func main() throws {
        if try ContactSheetRunner.runIfRequested(args: Array(CommandLine.arguments.dropFirst())) {
            return
        }
        print("=== Running blix verification suite ===")

        // 1. RAW-only validation
        let valid = ["photo.NEF", "shot.nef", "sony.ARW", "canon.CR3", "leica.DNG", "leica.RWL", "fuji.RAF", "hasselblad.FFF", "sigma.X3F"]
        for name in valid {
            try check(RAWLoader.isSupportedRAW(url: URL(fileURLWithPath: "/tmp/\(name)")), "\(name) should be accepted")
        }
        let invalid = ["photo.jpg", "image.PNG", "live.heic", "scan.tiff", "noext"]
        for name in invalid {
            try check(!RAWLoader.isSupportedRAW(url: URL(fileURLWithPath: "/tmp/\(name)")), "\(name) should be rejected")
        }
        let portraitDims = RAWLoader.orientedDimensions(rawWidth: 6000, rawHeight: 4000, orientation: 6)
        let landscapeDims = RAWLoader.orientedDimensions(rawWidth: 6000, rawHeight: 4000, orientation: 1)
        try check(portraitDims.width == 4000 && portraitDims.height == 6000, "EXIF orientation 6 swaps sensor dimensions to upright portrait")
        try check(landscapeDims.width == 6000 && landscapeDims.height == 4000, "EXIF orientation 1 preserves landscape dimensions")

        let squareCropGeo = GeometrySettings(cropX: 1.0 / 6.0, cropY: 0.0, cropWidth: 2.0 / 3.0, cropHeight: 1.0, aspectRatio: .ratio1x1)
        let reqDecode = RenderEngine.requiredSourceLongEdge(sourceWidth: 6000, sourceHeight: 4000, geometry: squareCropGeo, targetMaxLongEdge: 2048)
        try check(reqDecode == 3072, "1:1 crop on 6000x4000 for 2048px target requires 3072px source decode (got \(String(describing: reqDecode)))")
        let sqOutDims = RenderEngine.computeOutputDimensions(sourceWidth: 3072, sourceHeight: 2048, geometry: squareCropGeo, targetMaxLongEdge: 2048)
        try check(sqOutDims.width == 2048 && sqOutDims.height == 2048, "Decoded 3072x2048 produces exact 2048x2048 1:1 export (got \(sqOutDims))")

        // Oversized panorama (>16384px Metal 2D texture ceiling) safely clamps while preserving aspect ratio
        let panoDims = RenderEngine.computeOutputDimensions(sourceWidth: 19849, sourceHeight: 5877, geometry: GeometrySettings(), targetMaxLongEdge: nil)
        try check(
            panoDims.width == RenderEngine.maxTextureDimension
                && panoDims.height > 4800 && panoDims.height <= 4900,
            "19849x5877 panorama caps cleanly to Metal maxTextureDimension (got \(panoDims))"
        )
        let panoCrop = GeometrySettings(cropX: 0.25, cropY: 0.0, cropWidth: 0.5, cropHeight: 1.0, aspectRatio: .free)
        let panoCropDims = RenderEngine.computeOutputDimensions(sourceWidth: 19849, sourceHeight: 5877, geometry: panoCrop, targetMaxLongEdge: nil)
        try check(
            panoCropDims.width == 8192 && panoCropDims.height == panoDims.height,
            "Cropped 19849x5877 panorama computes consistent post-GPU-cap dimensions (got \(panoCropDims))"
        )

        var rotCropGeo = GeometrySettings(rotationSteps90: 0, cropX: 0.10, cropY: 0.20, cropWidth: 0.50, cropHeight: 0.30, aspectRatio: .ratio3x2)
        rotCropGeo.rotate90(clockwise: true)
        try check(
            rotCropGeo.rotationSteps90 == 1
                && abs(rotCropGeo.cropX - 0.50) < 1e-5
                && abs(rotCropGeo.cropY - 0.10) < 1e-5
                && abs(rotCropGeo.cropWidth - 0.30) < 1e-5
                && abs(rotCropGeo.cropHeight - 0.50) < 1e-5,
            "rotate90(clockwise: true) transforms active crop box accurately (\(rotCropGeo))"
        )
        rotCropGeo.rotate90(clockwise: false)
        try check(
            rotCropGeo.rotationSteps90 == 0
                && abs(rotCropGeo.cropX - 0.10) < 1e-5
                && abs(rotCropGeo.cropY - 0.20) < 1e-5,
            "rotate90 CW + CCW round-trips crop box"
        )

        // CustomAspectRatio & backwards-compatible CropAspectRatio Codable round-trips
        let xpan = CustomAspectRatio(width: 65, height: 24)
        let scope = CustomAspectRatio(width: 2.39, height: 1)
        try check(xpan.displayLabel == "65:24", "Integer custom aspect formats cleanly (got \(xpan.displayLabel))")
        try check(scope.displayLabel == "2.39:1", "Decimal custom aspect formats cleanly (got \(scope.displayLabel))")
        try check(abs((CropAspectRatio.custom(xpan).fixedRatio ?? 0) - 65.0 / 24.0) < 1e-5, "Custom fixedRatio matches W/H")
        try check(CustomAspectRatio.isValid(width: 21, height: 9) && !CustomAspectRatio.isValid(width: 100, height: 1) && !CustomAspectRatio.isValid(width: -3, height: 2), "CustomAspectRatio validation bounds 1:10..10:1")

        let legacyJSON = #"{"rotationSteps90":0,"straightenDegrees":0,"cropX":0,"cropY":0,"cropWidth":1,"cropHeight":1,"aspectRatio":"3:2"}"#.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(GeometrySettings.self, from: legacyJSON)
        try check(decodedLegacy.aspectRatio == .ratio3x2, "Legacy JSON raw string decodes to .ratio3x2")

        let customGeo = GeometrySettings(cropX: 0, cropY: 0.2, cropWidth: 1, cropHeight: 0.6, aspectRatio: .custom(scope))
        let encodedCustom = try JSONEncoder().encode(customGeo)
        let decodedCustom = try JSONDecoder().decode(GeometrySettings.self, from: encodedCustom)
        try check(decodedCustom == customGeo && decodedCustom.aspectRatio == .custom(scope), "Custom aspect ratio GeometrySettings round-trips through JSON")

        var customRotGeo = customGeo
        customRotGeo.rotate90(clockwise: true)
        try check(customRotGeo.aspectRatio == .free, "Rotating non-square custom crop transitions aspectRatio to .free")

        // LibRaw dynamic fallback bridge & EXIF property synthesis check
        let synMeta = LibRawDecoder.DecodedMetadata(
            width: 6000, height: 4000, flip: 0,
            cameraMake: "FUJIFILM", cameraModel: "X100VI", lensModel: "FUJINON 23mm f/2",
            focalLength: 23.0, aperture: 2.0, shutterSpeed: 1.0 / 250.0, iso: 160,
            captureDate: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let synProps = LibRawDecoder.synthesizeImageIOProperties(from: synMeta)
        let synTIFF = synProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let synEXIF = synProps[kCGImagePropertyExifDictionary] as? [CFString: Any]
        try check(
            (synProps[kCGImagePropertyPixelWidth] as? Int) == 6000
                && (synTIFF?[kCGImagePropertyTIFFModel] as? String) == "X100VI"
                && (synEXIF?[kCGImagePropertyExifLensModel] as? String) == "FUJINON 23mm f/2"
                && (synEXIF?[kCGImagePropertyExifISOSpeedRatings] as? [Int]) == [160],
            "LibRawDecoder.synthesizeImageIOProperties produces valid TIFF/EXIF dictionary"
        )
        try check(
            RAWLoader.extractEXIFISO(from: synEXIF) == 160
                && RAWLoader.extractEXIFISO(from: [kCGImagePropertyExifRecommendedExposureIndex: 800]) == 800
                && RAWLoader.extractEXIFISO(from: [kCGImagePropertyExifISOSpeedRatings: [0]]) == nil,
            "RAWLoader.extractEXIFISO extracts standard and EXIF 2.3 ISO tags"
        )
        let nefFrame = FilmFrame(url: URL(fileURLWithPath: "/tmp/中文批次/_DSC0001.nef"), frameNumber: 1)
        let rawFrame = FilmFrame(url: URL(fileURLWithPath: "/tmp/中文批次/IMG001.raw"), frameNumber: 2)
        try check(
            nefFrame.rawRebateStamp(iso: 400) == "NEF  ISO 400"
                && nefFrame.rawRebateStamp(iso: nil) == "NEF  RAW"
                && nefFrame.rawRebateStamp(iso: 0) == "NEF  RAW"
                && rawFrame.rawRebateStamp(iso: 1600) == "RAW  ISO 1600"
                && rawFrame.rawRebateStamp(iso: nil) == "RAW",
            "FilmFrame.rawRebateStamp formats uppercase RAW format + EXIF ISO cleanly"
        )
        // Cross-arch IEEE-754 HalfFloat codec validation
        for sample: Float in [-0.468, -0.18, 0.0, 0.0001, 0.04, 0.18, 0.5, 1.0, 2.6, 12.0, 65504.0] {
            let bits = HalfFloat.toBits(sample)
            let rt = HalfFloat.toFloat(bits)
            try check(abs(rt - sample) <= max(1e-3, abs(sample) * 1e-3), "HalfFloat round-trip for \(sample) -> \(rt)")
        }
        try check(HalfFloat.toFloat(HalfFloat.toBits(Float.infinity)).isInfinite && HalfFloat.toFloat(HalfFloat.toBits(Float.nan)).isNaN,
                  "HalfFloat preserves Inf and NaN")
        #if arch(arm64)
        for u in 0...Int(UInt16.max) {
            let bits = UInt16(u)
            let hw = Float(Swift.Float16(bitPattern: bits))
            let sw = HalfFloat.toFloat(bits)
            if hw.isNaN {
                try check(sw.isNaN, "HalfFloat NaN mismatch at 0x\(String(bits, radix: 16))")
            } else {
                try check(sw.bitPattern == hw.bitPattern, "HalfFloat toFloat mismatch at 0x\(String(bits, radix: 16)): \(sw) vs \(hw)")
                let rtBits = HalfFloat.toBits(hw)
                let hwBits = Swift.Float16(hw).bitPattern
                try check(rtBits == hwBits, "HalfFloat toBits mismatch at 0x\(String(bits, radix: 16)): \(rtBits) vs \(hwBits)")
            }
        }
        #endif

        // 1b. Fujifilm RAF DR200/DR400 EXIF/MakerNote parser verification (synthetic + adversarial fuzzing)
        do {
            func appendU16(_ d: inout Data, _ v: UInt16, le: Bool) {
                if le {
                    d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF))
                } else {
                    d.append(UInt8((v >> 8) & 0xFF)); d.append(UInt8(v & 0xFF))
                }
            }
            func appendU32(_ d: inout Data, _ v: UInt32, le: Bool) {
                if le {
                    d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF))
                    d.append(UInt8((v >> 16) & 0xFF)); d.append(UInt8((v >> 24) & 0xFF))
                } else {
                    d.append(UInt8((v >> 24) & 0xFF)); d.append(UInt8((v >> 16) & 0xFF))
                    d.append(UInt8((v >> 8) & 0xFF)); d.append(UInt8(v & 0xFF))
                }
            }
            func makeSyntheticFujiRAF(
                devDR: UInt16? = nil,
                autoDR: UInt16? = nil,
                tiffLittleEndian: Bool = true,
                prependAPP0: Bool = false
            ) -> Data {
                // Build Fujifilm MakerNote (always little-endian, offsets relative to "FUJIFILM")
                var mn = Data("FUJIFILM".utf8)
                appendU32(&mn, 12, le: true) // IFD starts at byte 12
                var tags: [(UInt16, UInt16)] = []
                if let devDR { tags.append((0x1403, devDR)) }
                if let autoDR { tags.append((0x140B, autoDR)) }
                appendU16(&mn, UInt16(tags.count), le: true)
                for (tag, val) in tags {
                    appendU16(&mn, tag, le: true)
                    appendU16(&mn, 3, le: true) // SHORT
                    appendU32(&mn, 1, le: true)
                    appendU16(&mn, val, le: true)
                    appendU16(&mn, 0, le: true)
                }
                appendU32(&mn, 0, le: true) // next IFD

                // Build TIFF (IFD0 @ 8 -> ExifIFD @ 26 -> MakerNote @ 44)
                var tiff = Data(tiffLittleEndian ? [0x49, 0x49] : [0x4D, 0x4D])
                appendU16(&tiff, 42, le: tiffLittleEndian)
                appendU32(&tiff, 8, le: tiffLittleEndian) // IFD0 offset = 8
                // IFD0: 1 entry (18 bytes -> ends at 26)
                appendU16(&tiff, 1, le: tiffLittleEndian)
                appendU16(&tiff, 0x8769, le: tiffLittleEndian) // ExifIFDPointer
                appendU16(&tiff, 4, le: tiffLittleEndian)      // LONG
                appendU32(&tiff, 1, le: tiffLittleEndian)
                appendU32(&tiff, 26, le: tiffLittleEndian)
                appendU32(&tiff, 0, le: tiffLittleEndian)
                // ExifIFD @ 26: 1 entry (18 bytes -> ends at 44)
                appendU16(&tiff, 1, le: tiffLittleEndian)
                appendU16(&tiff, 0x927C, le: tiffLittleEndian) // MakerNote
                appendU16(&tiff, 7, le: tiffLittleEndian)      // UNDEFINED
                appendU32(&tiff, UInt32(mn.count), le: tiffLittleEndian)
                appendU32(&tiff, 44, le: tiffLittleEndian)
                appendU32(&tiff, 0, le: tiffLittleEndian)
                tiff.append(mn)

                // Build JPEG with SOI + optional APP0 + APP1 Exif + EOI
                var jpeg = Data([0xFF, 0xD8])
                if prependAPP0 {
                    jpeg.append(contentsOf: [0xFF, 0xE0, 0x00, 0x08, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x00])
                }
                var app1Payload = Data([0x45, 0x78, 0x69, 0x66, 0x00, 0x00]) // "Exif\0\0"
                app1Payload.append(tiff)
                jpeg.append(contentsOf: [0xFF, 0xE1])
                appendU16(&jpeg, UInt16(app1Payload.count + 2), le: false)
                jpeg.append(app1Payload)
                jpeg.append(contentsOf: [0xFF, 0xD9])

                // Build RAF header (0x94 bytes) + embedded JPEG
                var raf = Data("FUJIFILMCCD-RAW ".utf8)
                raf.append(Data(count: 0x54 - raf.count))
                appendU32(&raf, 0x94, le: false) // jpegOffset
                appendU32(&raf, UInt32(jpeg.count), le: false) // jpegLength
                raf.append(Data(count: 0x94 - raf.count))
                raf.append(jpeg)
                return raf
            }

            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: makeSyntheticFujiRAF(devDR: 100)), 0.0, accuracy: 1e-6, "Fuji DR100 -> 0.0 EV")
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: makeSyntheticFujiRAF(devDR: 200)), 1.0, accuracy: 1e-6, "Fuji DR200 (II) -> +1.0 EV")
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: makeSyntheticFujiRAF(devDR: 200, tiffLittleEndian: false, prependAPP0: true)), 1.0, accuracy: 1e-6, "Fuji DR200 (MM + APP0) -> +1.0 EV")
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: makeSyntheticFujiRAF(devDR: 400)), 2.0, accuracy: 1e-6, "Fuji DR400 -> +2.0 EV")
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: makeSyntheticFujiRAF(devDR: 800)), 2.0, accuracy: 1e-6, "Fuji DR800 clamps to +2.0 EV")
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: makeSyntheticFujiRAF(devDR: nil, autoDR: 200)), 1.0, accuracy: 1e-6, "Fuji AutoDR fallback (nil DevDR) -> +1.0 EV")
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: makeSyntheticFujiRAF(devDR: 0, autoDR: 400)), 2.0, accuracy: 1e-6, "Fuji AutoDR fallback (0 DevDR) -> +2.0 EV")
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: makeSyntheticFujiRAF(devDR: 100, autoDR: 200)), 0.0, accuracy: 1e-6, "Fuji explicit DR100 takes precedence over AutoDR 200")
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: makeSyntheticFujiRAF(devDR: 50)), 0.0, accuracy: 1e-6, "Fuji invalid DR < 100 -> 0.0 EV")

            // Non-zero Data slice startIndex safety check
            let validDR200 = makeSyntheticFujiRAF(devDR: 200)
            var padded = Data([0xDE, 0xAD, 0xBE, 0xEF])
            padded.append(validDR200)
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: padded[4...]), 1.0, accuracy: 1e-6, "Fuji parser handles non-zero Data slice startIndex")

            // Truncation & adversarial corruption safety checks (must never trap, always return 0.0)
            for cut in [0, 1, 15, 16, 0x54, 0x5B, 0x5C, 0x94, 0x96, 0x9C, 0xA8, 0xC0, validDR200.count - 4] {
                if cut < validDR200.count {
                    let ev = RAWLoader.parseFujiDynamicRangeEV(from: validDR200.prefix(cut))
                    try check(ev >= 0.0 && ev <= 2.0, "Truncated RAF (\(cut)B) returned valid bounded EV")
                }
            }
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: Data("NOT_A_FUJI_FILE_".utf8 + [UInt8](repeating: 0, count: 128))), 0.0, accuracy: 1e-6, "Non-Fuji bytes -> 0.0")
            var badOffsets = Data("FUJIFILMCCD-RAW ".utf8)
            badOffsets.append(Data(count: 0x54 - badOffsets.count))
            appendU32(&badOffsets, 0xFFFF_FFFF, le: false)
            appendU32(&badOffsets, 0xFFFF_FFFF, le: false)
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: badOffsets), 0.0, accuracy: 1e-6, "Overflowing jpegOffset/jpegLength -> 0.0")

            var badSegLen = validDR200
            badSegLen[0x94 + 4] = 0xFF; badSegLen[0x94 + 5] = 0xFF // corrupt APP1 length > buffer
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: badSegLen), 0.0, accuracy: 1e-6, "Corrupt APP1 segment length -> 0.0")

            var zeroSegLen = validDR200
            zeroSegLen[0x94 + 4] = 0x00; zeroSegLen[0x94 + 5] = 0x00 // zero APP1 length (must not loop)
            try checkEqual(RAWLoader.parseFujiDynamicRangeEV(from: zeroSegLen), 0.0, accuracy: 1e-6, "Zero APP1 segment length -> 0.0")

            // File-based fast-path rejects non-RAF & missing files cleanly
            try checkEqual(RAWLoader.readFujiDynamicRangeEV(from: URL(fileURLWithPath: "/tmp/nonexistent.NEF")), 0.0, accuracy: 1e-6, "Non-RAF extension -> 0.0")
            try checkEqual(RAWLoader.readFujiDynamicRangeEV(from: URL(fileURLWithPath: "/tmp/nonexistent_fuji_test.RAF")), 0.0, accuracy: 1e-6, "Missing RAF file -> 0.0")

            // Verify FileHandle read path round-trips a temp RAF file
            let tmpRAF = FileManager.default.temporaryDirectory.appendingPathComponent("blix_verify_fuji_dr200.RAF")
            try validDR200.write(to: tmpRAF)
            defer { try? FileManager.default.removeItem(at: tmpRAF) }
            try checkEqual(RAWLoader.readFujiDynamicRangeEV(from: tmpRAF), 1.0, accuracy: 1e-6, "readFujiDynamicRangeEV(from:) reads temp DR200 RAF -> +1.0 EV")
        }

        if LibRawDecoder.shared.isAvailable {
            let ver = LibRawDecoder.shared.versionString ?? ""
            try check(ver.hasPrefix("0.22"), "LibRaw dynamic bridge loaded expected 0.22.x release (got '\(ver)')")
            let prevFallback = LibRawDecoder.shared.isFallbackEnabled
            LibRawDecoder.shared.isFallbackEnabled = false
            try check(!LibRawDecoder.shared.canUseAsFallback, "Disabling LibRaw fallback turns off canUseAsFallback")
            LibRawDecoder.shared.isFallbackEnabled = true
            try check(LibRawDecoder.shared.canUseAsFallback, "Enabling LibRaw fallback turns on canUseAsFallback")
            LibRawDecoder.shared.isFallbackEnabled = prevFallback
            print("[PASS] 1. RAWLoader.isSupportedRAW, EXIF orientation, crop geometry, Fuji DR parser & LibRaw \(ver) bridge")
        } else {
            print("[PASS] 1. RAWLoader.isSupportedRAW, EXIF orientation, crop geometry & Fuji DR parser (LibRaw dylib not built)")
        }

        // 2. SplineCurve
        let identity = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
        for i in 0...10 {
            let x = Float(i) / 10.0
            try checkEqual(SplineCurve.evaluate(points: identity, at: x), x, accuracy: 1e-5, "Identity curve")
        }
        let sCurve = [
            CurvePoint(x: 0.0, y: 0.0),
            CurvePoint(x: 0.25, y: 0.18),
            CurvePoint(x: 0.75, y: 0.84),
            CurvePoint(x: 1.0, y: 1.0)
        ]
        var prev: Float = -1.0
        for i in 0...100 {
            let x = Float(i) / 100.0
            let y = SplineCurve.evaluate(points: sCurve, at: x)
            try check(y >= prev - 1e-5, "S-curve monotonicity at x=\(x)")
            prev = y
        }
        print("[PASS] 2. SplineCurve identity & monotonicity")

        // 3. LUTParser (.cube 3D, .cube 1D, .3dl)
        let cube3D = """
        TITLE "Test Cube"
        LUT_3D_SIZE 2
        0.0 0.0 0.0
        1.0 0.0 0.0
        0.0 1.0 0.0
        1.0 1.0 0.0
        0.0 0.0 1.0
        1.0 0.0 1.0
        0.0 1.0 1.0
        1.0 1.0 1.0
        """
        let lut3d = try LUTParser.parseCube(cube3D)
        try check(lut3d.size == 2 && lut3d.data.count == 8, "3D .cube size")
        try checkEqual(lut3d.data[1].x, 1.0, accuracy: 1e-5, "3D .cube R=1")

        let cube1D = """
        TITLE "Test 1D"
        LUT_1D_SIZE 3
        0.0 0.0 0.0
        0.5 0.4 0.6
        1.0 1.0 1.0
        """
        let lut1d = try LUTParser.parseCube(cube1D)
        try check(lut1d.size == 33 && lut1d.data.count == 33 * 33 * 33, "1D .cube conversion")

        let content3dl = """
        0 1023
        0 0 0
        0 0 1023
        0 1023 0
        0 1023 1023
        1023 0 0
        1023 0 1023
        1023 1023 0
        1023 1023 1023
        """
        let lut3dl = try LUTParser.parse3DL(content3dl)
        try check(lut3dl.size == 2 && lut3dl.data.count == 8, "3DL size")
        try checkEqual(lut3dl.data[1].x, 1.0, accuracy: 1e-4, "3DL R=1")
        print("[PASS] 3. LUTParser (.cube 3D, .cube 1D, .3dl)")

        // 4. BuiltinFilmLUTs (5 presets + 3 Blix standard presets, 48^3 Display P3 HDR flags=1)
        try check(BuiltinFilmLUTs.allPresets.count == 5, "5 built-in presets")
        try check(BuiltinFilmLUTs.blixStandardPresets.count == 3, "3 Blix neutral standard presets")
        for preset in (BuiltinFilmLUTs.allPresets + BuiltinFilmLUTs.blixStandardPresets) {
            let lut = preset.lut
            try check(lut.size == 48 && lut.flags == 1 && lut.data.count == 48 * 48 * 48,
                      "Preset \(preset.id) size 48^3 flags=1 (got size=\(lut.size), flags=\(lut.flags))")
            for e in lut.data {
                try check(e.x >= 0 && e.x <= 1 && e.y >= 0 && e.y <= 1 && e.z >= 0 && e.z <= 1, "Preset \(preset.id) range")
            }
        }
        print("[PASS] 4. BuiltinFilmLUTs (5 fallback + 3 Blix standard presets, 48^3 Display P3 HDR flags=1)")

        // 5. Curated 70-Stock Bundled .dlut Catalog & B&W Neutrality (zero HaldCLUT/ dependency)
        let catalog = CuratedFilmCatalog()
        try check(CuratedFilmCatalog.allStocks.count == 70, "CuratedFilmCatalog has 70 stocks")
        let uniqueIDs = Set(CuratedFilmCatalog.allStocks.map(\.id))
        let uniqueCodes = Set(CuratedFilmCatalog.allStocks.map(\.code))
        try check(uniqueIDs.count == CuratedFilmCatalog.allStocks.count, "All stock IDs must be unique")
        try check(uniqueCodes.count == CuratedFilmCatalog.allStocks.count, "All stock codes must be unique")
        for stock in CuratedFilmCatalog.allStocks {
            let lut = catalog.loadLUT(for: stock.id)
            try check(lut != nil && (lut?.size ?? 0) == 48, "Curated bundled .dlut \(stock.code) (\(stock.name)) size 48")
            if stock.category == .blackAndWhite, let bwData = lut?.data {
                for i in stride(from: 0, to: bwData.count, by: 257) {
                    let v = bwData[i]
                    try check(abs(v.x - v.y) < 1e-4 && abs(v.y - v.z) < 1e-4, "B&W stock \(stock.code) must be pure monochrome")
                }
            }
            if stock.brand == "Blix", let lut = lut {
                let n = lut.size
                for i in 0..<n {
                    let idx = i + i * n + i * n * n
                    let v = lut.data[idx]
                    try check(abs(v.x - v.y) < 1e-4 && abs(v.y - v.z) < 1e-4, "Blix stock \(stock.code) must preserve neutral gray axis")
                }
            }
        }
        let processCounts = Dictionary(grouping: CuratedFilmCatalog.allStocks, by: \.process).mapValues(\.count)
        try check(processCounts[.colorNegative] == 27, "Expected 27 C-41 color negative stocks, got \(processCounts[.colorNegative] ?? 0)")
        try check(processCounts[.cinemaNegative] == 9, "Expected 9 ECN-2 cinema negative stocks, got \(processCounts[.cinemaNegative] ?? 0)")
        try check(processCounts[.bwNegative] == 16, "Expected 16 B&W negative stocks, got \(processCounts[.bwNegative] ?? 0)")
        try check(processCounts[.slide] == 12, "Expected 12 slide stocks, got \(processCounts[.slide] ?? 0)")
        try check(processCounts[.instant] == 6, "Expected 6 instant stocks, got \(processCounts[.instant] ?? 0)")
        print("[PASS] 5. CuratedFilmCatalog (70 stocks: 27 C-41, 9 ECN-2 cine, 16 B&W neg, 12 slide, 6 instant; size 48)")

        // 6. Orthogonal BlindDevelopRecipe Probabilities
        var sawLeakOnly = false, sawDustOnly = false, sawUnevenOnly = false, sawClean = false
        for i in 1...200 {
            let r = BlindDevelopRecipe.generate(editionNumber: i, seed: UInt32(i * 7919))
            try check(r.remjetStrength == 0 && !r.isCinemaGateScratch, "Non-cinema C-41 must never generate ECN-2 remjet or cinema gate scratches")
            let hasLeak = r.leakIntensity > 0.001
            let hasDust = r.dustCount > 0
            let hasFiber = r.fiberCount > 0
            let hasUneven = r.unevenStrength > 0.001
            if hasLeak && !hasDust { sawLeakOnly = true }
            if hasDust && !hasLeak { sawDustOnly = true }
            if hasUneven && !hasLeak { sawUnevenOnly = true }
            if !hasLeak && !hasDust && !hasFiber && !hasUneven && r.scratchCount == 0 { sawClean = true }
        }
        try check(sawLeakOnly && sawDustOnly && sawUnevenOnly && sawClean, "Orthogonal probabilities produce independent combinations")
        let sampleRecipe = BlindDevelopRecipe.generate(editionNumber: 12, seed: 0x7F3A9C1B)
        let sampleStamp = sampleRecipe.exifStamp(filmStockName: "Kodak Portra 400")
        try check(
            sampleStamp.hasPrefix("BLIX LAB | Edition #0012 | ")
                && sampleStamp.contains(" | Stock: Kodak Portra 400 | Print: ")
                && sampleStamp.hasSuffix(" | Seed 7F3A-9C1B"),
            "EXIF stamp formatting: \(sampleStamp)"
        )

        // 6b. ECN-2 Cinema BlindDevelopRecipe probabilities (rare remjet + cinema gate scratch)
        var cineRemjetHits = 0
        var cineGateScratchHits = 0
        for i in 1...400 {
            let rc = BlindDevelopRecipe.generate(editionNumber: i, seed: UInt32(i * 104729), process: .cinemaNegative)
            if rc.remjetStrength > 0.001 { cineRemjetHits += 1 }
            if rc.isCinemaGateScratch { cineGateScratchHits += 1 }
        }
        try check(cineRemjetHits >= 25 && cineRemjetHits <= 95,
                  "ECN-2 edge remjet residue must remain rare (~14%, got \(cineRemjetHits)/400)")
        try check(cineGateScratchHits >= 50 && cineGateScratchHits <= 135,
                  "ECN-2 cinema gate scratch rate must stay restrained (~22%, got \(cineGateScratchHits)/400)")
        let remjetSample = BlindDevelopRecipe(editionNumber: 7, seed: 0x5219BEEF, scratchCount: 1, scratchIntensity: 0.5, scratchHorizontal: true, isCinemaGateScratch: true, remjetStrength: 0.35, remjetEdge: 2, remjetSpan: 0.36)
        try check(remjetSample.summary(isChinese: true).contains("边缘碳粉残迹") && remjetSample.summary(isChinese: true).contains("电影片门过片划痕"),
                  "ECN-2 recipe Chinese summary includes remjet & cinema gate labels")
        try check(remjetSample.exifNotes.contains("Edge Remjet Residue") && remjetSample.exifNotes.contains("Cinema Gate Scratch"),
                  "ECN-2 recipe EXIF notes include remjet & cinema gate labels")
        print("[PASS] 6. BlindDevelopRecipe orthogonal probabilities & EXIF stamp (\(sampleStamp); ECN-2 remjet=\(cineRemjetHits)/400, gateScratch=\(cineGateScratchHits)/400)")

        // 7. HDR Highlight Recovery (monotonicity & detail preservation above 1.0)
        do {
            let engine = try RenderEngine()
            let w = 64, h = 64
            let hdrDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
            hdrDesc.usage = [.shaderRead]
            let hdrTex = engine.device.makeTexture(descriptor: hdrDesc)!
            var rawPixels = [UInt16](repeating: 0, count: w * h * 4)
            let ridgeVal = HalfFloat.toBits(2.6)
            let grooveVal = HalfFloat.toBits(1.4)
            let oneVal = HalfFloat.toBits(1.0)
            for y in 0..<h {
                for x in 0..<w {
                    let idx = (y * w + x) * 4
                    let v = x < w / 2 ? ridgeVal : grooveVal
                    rawPixels[idx] = v
                    rawPixels[idx + 1] = v
                    rawPixels[idx + 2] = v
                    rawPixels[idx + 3] = oneVal
                }
            }
            hdrTex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: rawPixels, bytesPerRow: w * 8)

            var hdrParams = EditParameters()
            hdrParams.highlights = -1.0
            let outHDR = try engine.render(source: hdrTex, params: hdrParams, lut: nil)
            var outPixels = [UInt16](repeating: 0, count: w * h * 4)
            outHDR.getBytes(&outPixels, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)

            let ridgeIdx = (32 * w + 16) * 4
            let grooveIdx = (32 * w + 48) * 4
            let ridgeOut = HalfFloat.toFloat(outPixels[ridgeIdx])
            let grooveOut = HalfFloat.toFloat(outPixels[grooveIdx])
            try check(ridgeOut < 0.98 && grooveOut < 0.98, "HDR highlights recovered below clipping (ridge=\(ridgeOut), groove=\(grooveOut))")
            try check(ridgeOut > grooveOut + 0.02, "HDR highlight detail separated monotonically (ridge=\(ridgeOut) > groove=\(grooveOut))")
            print("[PASS] 7. HDR Highlight Recovery (ridge=\(String(format: "%.3f", ridgeOut)) > groove=\(String(format: "%.3f", grooveOut)))")
        }

        // 8. GPU Color Pipeline (Shadows, Temp/Tint, Contrast, Split Toning)
        do {
            let engine = try RenderEngine()
            let w = 64, h = 64
            func makeSolidTex(_ r: Float, _ g: Float, _ b: Float) -> MTLTexture {
                let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
                desc.usage = [.shaderRead]
                let tex = engine.device.makeTexture(descriptor: desc)!
                var px = [UInt16](repeating: 0, count: w * h * 4)
                let rh = HalfFloat.toBits(r), gh = HalfFloat.toBits(g), bh = HalfFloat.toBits(b), ah = HalfFloat.toBits(1.0)
                for i in stride(from: 0, to: px.count, by: 4) {
                    px[i] = rh; px[i + 1] = gh; px[i + 2] = bh; px[i + 3] = ah
                }
                tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: w * 8)
                return tex
            }
            /// Realistically sized solid frame (default 4096x2731) for grain tests: grain is area-integrated on the
            /// film plane, so a 64px frame correctly shows almost no grain.
            func makeGrainFrame(_ v: Float, width: Int = 4096, height: Int = 2731) -> MTLTexture {
                let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
                desc.usage = [.shaderRead]
                let tex = engine.device.makeTexture(descriptor: desc)!
                let hv = HalfFloat.toBits(v), ah = HalfFloat.toBits(1.0)
                var row = [UInt16](repeating: 0, count: width * 4)
                for i in stride(from: 0, to: row.count, by: 4) { row[i] = hv; row[i + 1] = hv; row[i + 2] = hv; row[i + 3] = ah }
                for y in 0..<height {
                    tex.replace(region: MTLRegionMake2D(0, y, width, 1), mipmapLevel: 0, withBytes: row, bytesPerRow: width * 8)
                }
                return tex
            }
            func readPatch(_ tex: MTLTexture, x: Int, y: Int, size: Int) -> [UInt16] {
                var px = [UInt16](repeating: 0, count: size * size * 4)
                tex.getBytes(&px, bytesPerRow: size * 8, from: MTLRegionMake2D(x, y, size, size), mipmapLevel: 0)
                return px
            }
            func patchStats(_ px: [UInt16], nanLabel: String) throws -> (meanR: Float, stdR: Float) {
                let n = px.count / 4
                var sum: Float = 0
                for i in stride(from: 0, to: px.count, by: 4) {
                    let r = HalfFloat.toFloat(px[i])
                    try check(!r.isNaN, nanLabel)
                    sum += r
                }
                let mean = sum / Float(n)
                var v: Float = 0
                for i in stride(from: 0, to: px.count, by: 4) {
                    let d = HalfFloat.toFloat(px[i]) - mean
                    v += d * d
                }
                return (mean, sqrt(v / Float(n)))
            }
            func sampleCenter(_ tex: MTLTexture) throws -> (Float, Float, Float) {
                var px = [UInt16](repeating: 0, count: w * h * 4)
                tex.getBytes(&px, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                let idx = (32 * w + 32) * 4
                return (HalfFloat.toFloat(px[idx]), HalfFloat.toFloat(px[idx + 1]), HalfFloat.toFloat(px[idx + 2]))
            }

            // 8a. Shadows lift deep shadow without washing out midtones
            let shTex = makeSolidTex(0.015, 0.015, 0.015)
            let midTex = makeSolidTex(0.26, 0.26, 0.26)
            var shParams = EditParameters()
            shParams.shadows = 1.0
            let shBase = try sampleCenter(try engine.render(source: shTex, params: EditParameters(), lut: nil)).0
            let shLifted = try sampleCenter(try engine.render(source: shTex, params: shParams, lut: nil)).0
            let midBase = try sampleCenter(try engine.render(source: midTex, params: EditParameters(), lut: nil)).0
            let midWithSh = try sampleCenter(try engine.render(source: midTex, params: shParams, lut: nil)).0
            try check(shLifted > shBase + 0.10, "Shadows +1.0 strongly lifts deep shadow (\(shBase) -> \(shLifted))")
            try check(abs(midWithSh - midBase) < 0.03, "Shadows +1.0 preserves midtone (\(midBase) vs \(midWithSh))")

            // 8b. Temp/Tint preserves neutral luminance
            let grayTex = makeSolidTex(0.18, 0.18, 0.18)
            var tintParams = EditParameters()
            tintParams.colorBalanceMode = .tempTint
            tintParams.tint = 1.0
            let grayBase = try sampleCenter(try engine.render(source: grayTex, params: EditParameters(), lut: nil))
            let grayTint = try sampleCenter(try engine.render(source: grayTex, params: tintParams, lut: nil))
            let lumaBase = 0.2126 * grayBase.0 + 0.7152 * grayBase.1 + 0.0722 * grayBase.2
            let lumaTint = 0.2126 * grayTint.0 + 0.7152 * grayTint.1 + 0.0722 * grayTint.2
            try check(abs(lumaTint - lumaBase) < 0.03, "Temp/Tint preserves luminance (\(lumaBase) vs \(lumaTint))")

            // 8c. Contrast anchors 0.18 middle gray, deepens shadows, avoids highlight clipping
            let darkTex = makeSolidTex(0.05, 0.05, 0.05)
            let brightTex = makeSolidTex(0.36, 0.36, 0.36)
            var cParams = EditParameters()
            cParams.contrast = 1.0
            let gC = try sampleCenter(try engine.render(source: grayTex, params: cParams, lut: nil)).0
            let dBase = try sampleCenter(try engine.render(source: darkTex, params: EditParameters(), lut: nil)).0
            let dC = try sampleCenter(try engine.render(source: darkTex, params: cParams, lut: nil)).0
            let bBase = try sampleCenter(try engine.render(source: brightTex, params: EditParameters(), lut: nil)).0
            let bC = try sampleCenter(try engine.render(source: brightTex, params: cParams, lut: nil)).0
            try check(abs(gC - lumaBase) < 0.02, "Contrast anchors 0.18 gray (\(lumaBase) vs \(gC))")
            try check(dC < dBase - 0.03 && bC > bBase + 0.03 && bC < 0.90, "Contrast deepens shadows & lifts brights without clipping (dark \(dBase)->\(dC), bright \(bBase)->\(bC))")

            // 8d. Split Toning guards pure black & pure paper white
            let blackTex = makeSolidTex(0.0, 0.0, 0.0)
            let paperWhiteTex = makeSolidTex(6.5, 6.5, 6.5)
            var stParams = EditParameters()
            stParams.splitToning = SplitToning(shadowHue: 0.58, shadowSaturation: 1.0, highlightHue: 0.10, highlightSaturation: 1.0, balance: 0.0)
            let blk = try sampleCenter(try engine.render(source: blackTex, params: stParams, lut: nil))
            let wht = try sampleCenter(try engine.render(source: paperWhiteTex, params: stParams, lut: nil))
            try check(max(blk.0, max(blk.1, blk.2)) < 0.01, "Split Toning keeps pure black clean (\(blk))")
            try check(min(wht.0, min(wht.1, wht.2)) > 0.96, "Split Toning keeps pure paper white clean (\(wht))")

            // 8d-2. Split Toning Balance polarity: negative (left) favors Shadows; positive (right) favors Highlights
            var balNeg = EditParameters()
            balNeg.splitToning = SplitToning(shadowHue: 0.66, shadowSaturation: 0.85, highlightHue: 0.02, highlightSaturation: 0.85, balance: -1.0)
            var balPos = balNeg
            balPos.splitToning.balance = 1.0
            let midBalNeg = try sampleCenter(try engine.render(source: grayTex, params: balNeg, lut: nil))
            let midBalPos = try sampleCenter(try engine.render(source: grayTex, params: balPos, lut: nil))
            try check(midBalNeg.2 > midBalNeg.0 + 0.04, "Split Toning balance -1.0 (left) favors Shadows tint (\(midBalNeg))")
            try check(midBalPos.0 > midBalPos.2 + 0.04, "Split Toning balance +1.0 (right) favors Highlights tint (\(midBalPos))")

            // 8e. Film Fade lifts pure black smoothly while leaving bright tones untouched
            var fadeParams = EditParameters()
            fadeParams.fade = 1.0
            let blkFade = try sampleCenter(try engine.render(source: blackTex, params: fadeParams, lut: nil)).0
            let brBase = try sampleCenter(try engine.render(source: brightTex, params: EditParameters(), lut: nil)).0
            let brFade = try sampleCenter(try engine.render(source: brightTex, params: fadeParams, lut: nil)).0
            try check(blkFade > 0.10 && blkFade < 0.18, "Film Fade 1.0 lifts pure black to ~0.14 (\(blkFade))")
            try check(abs(brFade - brBase) < 0.01, "Film Fade leaves bright tones untouched (\(brBase) vs \(brFade))")

            // 8f. Lens Vignette keeps center bright and darkens corner
            var vigParams = EditParameters()
            vigParams.vignette = 1.0
            let vigTex = try engine.render(source: grayTex, params: vigParams, lut: nil)
            let vigCenter = try sampleCenter(vigTex).0
            var vigPx = [UInt16](repeating: 0, count: w * h * 4)
            vigTex.getBytes(&vigPx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            let cornerIdx = (2 * w + 2) * 4
            let vigCorner = HalfFloat.toFloat(vigPx[cornerIdx])
            try check(abs(vigCenter - lumaBase) < 0.02, "Vignette preserves center (\(lumaBase) vs \(vigCenter))")
            try check(vigCorner < vigCenter - 0.12, "Vignette darkens corner (\(vigCorner) < \(vigCenter))")

            // 8g. Silver Diffusion + Black Mist render cleanly without NaN, halo, or ghosting
            var optParams = EditParameters()
            optParams.silverDiffusion = 0.55
            optParams.mist = 0.4
            let optCenter = try sampleCenter(try engine.render(source: grayTex, params: optParams, lut: nil))
            try check(!optCenter.0.isNaN && !optCenter.1.isNaN && !optCenter.2.isNaN, "SilverDiffusion/Mist clean render")

            var pureDiffParams = EditParameters()
            pureDiffParams.silverDiffusion = 1.0
            let pureDiffCenter = try sampleCenter(try engine.render(source: grayTex, params: pureDiffParams, lut: nil))
            try check(abs(pureDiffCenter.0 - lumaBase) < 5e-4,
                      "Silver Diffusion 100% preserves exact uniform neutral luminance (base=\(lumaBase) vs \(pureDiffCenter.0))")

            // Step-edge synthetic texture (128x128: left 0.04, right 0.35)
            let edgeSize = 128
            let edgeDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: edgeSize, height: edgeSize, mipmapped: false)
            edgeDesc.usage = [.shaderRead]
            edgeDesc.storageMode = engine.device.hasUnifiedMemory ? .shared : .managed
            let edgeTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: edgeDesc))
            var edgeBytes = [UInt16](repeating: 0, count: edgeSize * edgeSize * 4)
            let leftF16 = HalfFloat.toBits(0.04)
            let rightF16 = HalfFloat.toBits(0.35)
            let oneF16 = HalfFloat.toBits(1.0)
            for y in 0..<edgeSize {
                for x in 0..<edgeSize {
                    let val = x < (edgeSize / 2) ? leftF16 : rightF16
                    let i = (y * edgeSize + x) * 4
                    edgeBytes[i] = val
                    edgeBytes[i + 1] = val
                    edgeBytes[i + 2] = val
                    edgeBytes[i + 3] = oneF16
                }
            }
            edgeBytes.withUnsafeBytes { ptr in
                edgeTex.replace(region: MTLRegionMake2D(0, 0, edgeSize, edgeSize), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: edgeSize * 8)
            }

            func readRowLuma(_ tex: MTLTexture, y: Int) -> [Float] {
                var px = [UInt16](repeating: 0, count: edgeSize * 4)
                tex.getBytes(&px, bytesPerRow: edgeSize * 8, from: MTLRegionMake2D(0, y, edgeSize, 1), mipmapLevel: 0)
                return (0..<edgeSize).map { HalfFloat.toFloat(px[$0 * 4]) }
            }

            var diffMaxParams = EditParameters()
            diffMaxParams.silverDiffusion = 1.0
            let diffEdgeOut = try engine.render(source: edgeTex, params: diffMaxParams, lut: nil)
            let diffEdgeRow = readRowLuma(diffEdgeOut, y: edgeSize / 2)
            let farDark = diffEdgeRow[16]
            let nearDark = diffEdgeRow[60]
            let nearBright = diffEdgeRow[68]
            let farBright = diffEdgeRow[112]
            let edgeHaloDark = abs(nearDark - farDark)
            let edgeHaloBright = abs(nearBright - farBright)
            try check(edgeHaloDark < 0.035 && edgeHaloBright < 0.035,
                      "Silver Diffusion 100% must remain frame-anchored without wide halo on 128px step edge (dark \(farDark) vs \(nearDark), bright \(farBright) vs \(nearBright))")
            for x in 16..<(edgeSize - 17) {
                try check(diffEdgeRow[x] <= diffEdgeRow[x + 1] + 1e-4,
                          "Silver Diffusion 100% must be strictly monotonic across step edge without ringing/ghosting at x=\(x)")
            }

            // High-res (4096x32, filmPx = 1.86) step-edge test to verify zero multi-res grid/ghosting
            let hiW = 4096, hiH = 32
            let hiDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: hiW, height: hiH, mipmapped: false)
            hiDesc.usage = [.shaderRead]
            hiDesc.storageMode = engine.device.hasUnifiedMemory ? .shared : .managed
            let hiEdgeTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: hiDesc))
            var hiBytes = [UInt16](repeating: 0, count: hiW * hiH * 4)
            for y in 0..<hiH {
                for x in 0..<hiW {
                    let val = x < (hiW / 2) ? leftF16 : rightF16
                    let i = (y * hiW + x) * 4
                    hiBytes[i] = val; hiBytes[i + 1] = val; hiBytes[i + 2] = val; hiBytes[i + 3] = oneF16
                }
            }
            hiBytes.withUnsafeBytes { ptr in
                hiEdgeTex.replace(region: MTLRegionMake2D(0, 0, hiW, hiH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: hiW * 8)
            }
            let hiBaseOut = try engine.render(source: hiEdgeTex, params: EditParameters(), lut: nil)
            let hiDiffOut = try engine.render(source: hiEdgeTex, params: diffMaxParams, lut: nil)
            var hiBaseRowPx = [UInt16](repeating: 0, count: hiW * 4)
            var hiRowPx = [UInt16](repeating: 0, count: hiW * 4)
            hiBaseOut.getBytes(&hiBaseRowPx, bytesPerRow: hiW * 8, from: MTLRegionMake2D(0, hiH / 2, hiW, 1), mipmapLevel: 0)
            hiDiffOut.getBytes(&hiRowPx, bytesPerRow: hiW * 8, from: MTLRegionMake2D(0, hiH / 2, hiW, 1), mipmapLevel: 0)
            let hiBaseRow = (0..<hiW).map { HalfFloat.toFloat(hiBaseRowPx[$0 * 4]) }
            let hiRow = (0..<hiW).map { HalfFloat.toFloat(hiRowPx[$0 * 4]) }
            for x in (hiW / 2 - 48)..<(hiW / 2 + 48) {
                try check(hiRow[x] <= hiRow[x + 1] + 1e-4,
                          "High-res 4096px Silver Diffusion 100% must be strictly monotonic without grid ghosting at x=\(x)")
            }
            let baseStepSlope = hiBaseRow[hiW / 2] - hiBaseRow[hiW / 2 - 1]
            let diffStepSlope = hiRow[hiW / 2] - hiRow[hiW / 2 - 1]
            try check(diffStepSlope < baseStepSlope * 0.28,
                      "High-res 4096px Silver Diffusion 100% meaningfully dissolves 1px digital razor step (\(baseStepSlope) -> \(diffStepSlope))")

            // High-res fine stripe texture at 2048x32 (`filmPx ~ 0.93`) verifying progressive softening across 0 -> 0.35 -> 1.0
            let hrStripeW = 2048, hrStripeH = 32
            let hrStripeDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: hrStripeW, height: hrStripeH, mipmapped: false)
            hrStripeDesc.usage = [.shaderRead]
            hrStripeDesc.storageMode = engine.device.hasUnifiedMemory ? .shared : .managed
            let hrStripeTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: hrStripeDesc))
            var hrStripeBytes = [UInt16](repeating: 0, count: hrStripeW * hrStripeH * 4)
            let loBar = HalfFloat.toBits(0.14)
            let hiBar = HalfFloat.toBits(0.82)
            for y in 0..<hrStripeH {
                for x in 0..<hrStripeW {
                    let val = ((x / 2) % 2 == 0) ? loBar : hiBar // 2px high-contrast razor fur/hair grating
                    let i = (y * hrStripeW + x) * 4
                    hrStripeBytes[i] = val; hrStripeBytes[i + 1] = val; hrStripeBytes[i + 2] = val; hrStripeBytes[i + 3] = oneF16
                }
            }
            hrStripeBytes.withUnsafeBytes { ptr in
                hrStripeTex.replace(region: MTLRegionMake2D(0, 0, hrStripeW, hrStripeH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: hrStripeW * 8)
            }
            func hrStripeContrast(_ tex: MTLTexture) -> Float {
                var px = [UInt16](repeating: 0, count: hrStripeW * 4)
                tex.getBytes(&px, bytesPerRow: hrStripeW * 8, from: MTLRegionMake2D(0, hrStripeH / 2, hrStripeW, 1), mipmapLevel: 0)
                let slice = (256..<1792).map { HalfFloat.toFloat(px[$0 * 4]) }
                return (slice.max() ?? 0) - (slice.min() ?? 0)
            }
            var diffMidParams = EditParameters(); diffMidParams.silverDiffusion = 0.30
            let c0 = hrStripeContrast(try engine.render(source: hrStripeTex, params: EditParameters(), lut: nil))
            let cMid = hrStripeContrast(try engine.render(source: hrStripeTex, params: diffMidParams, lut: nil))
            let cMax = hrStripeContrast(try engine.render(source: hrStripeTex, params: diffMaxParams, lut: nil))
            try check(cMid < c0 * 0.72 && cMax < cMid * 0.35,
                      "Silver Diffusion progressively softens high-contrast 2px razor stripes unlike edge-preserving guided filters (\(c0) -> \(cMid) -> \(cMax))")

            // 8g-2. Frieser Linear-Light PSF & Yule-Nielsen Paper Scatter regression checks:
            // (1) Zero chroma-noise amplification on tinted dark rock crevice surrounded by bright snow
            do {
                let creviceW = 512, creviceH = 64
                let crevDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: creviceW, height: creviceH, mipmapped: false)
                crevDesc.usage = [.shaderRead]
                crevDesc.storageMode = engine.device.hasUnifiedMemory ? .shared : .managed
                let creviceTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: crevDesc))
                var creviceBytes = [UInt16](repeating: 0, count: creviceW * creviceH * 4)
                let snowF16 = HalfFloat.toBits(0.75)
                let crevR = HalfFloat.toBits(0.05)
                let crevG = HalfFloat.toBits(0.04)
                let crevB = HalfFloat.toBits(0.08)
                for y in 0..<creviceH {
                    for x in 0..<creviceW {
                        let inCrevice = (x >= 252 && x < 260 && y >= 12 && y < 52)
                        let i = (y * creviceW + x) * 4
                        creviceBytes[i] = inCrevice ? crevR : snowF16
                        creviceBytes[i + 1] = inCrevice ? crevG : snowF16
                        creviceBytes[i + 2] = inCrevice ? crevB : snowF16
                        creviceBytes[i + 3] = oneF16
                    }
                }
                creviceBytes.withUnsafeBytes { ptr in
                    creviceTex.replace(region: MTLRegionMake2D(0, 0, creviceW, creviceH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: creviceW * 8)
                }
                let creviceBaseOut = try engine.render(source: creviceTex, params: EditParameters(), lut: nil)
                let creviceDiffOut = try engine.render(source: creviceTex, params: diffMaxParams, lut: nil)
                var crevBaseRow = [UInt16](repeating: 0, count: creviceW * 4)
                var crevDiffRow = [UInt16](repeating: 0, count: creviceW * 4)
                creviceBaseOut.getBytes(&crevBaseRow, bytesPerRow: creviceW * 8, from: MTLRegionMake2D(0, creviceH / 2, creviceW, 1), mipmapLevel: 0)
                creviceDiffOut.getBytes(&crevDiffRow, bytesPerRow: creviceW * 8, from: MTLRegionMake2D(0, creviceH / 2, creviceW, 1), mipmapLevel: 0)
                func rgbAt(_ row: [UInt16], _ x: Int) -> (r: Float, g: Float, b: Float) {
                    (HalfFloat.toFloat(row[x * 4]), HalfFloat.toFloat(row[x * 4 + 1]), HalfFloat.toFloat(row[x * 4 + 2]))
                }
                func pixelChroma(_ c: (r: Float, g: Float, b: Float)) -> Float {
                    max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b))
                }
                func pixelLuma(_ c: (r: Float, g: Float, b: Float)) -> Float {
                    0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
                }
                let baseCrevCenter = rgbAt(crevBaseRow, creviceW / 2)
                let diffCrevCenter = rgbAt(crevDiffRow, creviceW / 2)
                let baseCrevChroma = pixelChroma(baseCrevCenter)
                var maxCrevRowChroma: Float = 0
                for x in 32..<(creviceW - 32) {
                    maxCrevRowChroma = max(maxCrevRowChroma, pixelChroma(rgbAt(crevDiffRow, x)))
                }
                try check(maxCrevRowChroma <= baseCrevChroma + 0.012,
                          "Silver Diffusion 100% must not amplify rainbow chroma noise on dark crevice in bright snow (base=\(baseCrevChroma), max=\(maxCrevRowChroma))")
                try check(pixelLuma(diffCrevCenter) > pixelLuma(baseCrevCenter) + 0.015,
                          "Silver Diffusion 100% irradiates surrounding snow light smoothly into dark crevice (\(pixelLuma(baseCrevCenter)) -> \(pixelLuma(diffCrevCenter)))")

                // (2) Zero solarization / strict monotonicity on smooth ramp (0.01 -> 0.90 linear) embedded in bright 0.75 field
                let rampTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: edgeDesc))
                var rampBytes = [UInt16](repeating: 0, count: edgeSize * edgeSize * 4)
                for y in 0..<edgeSize {
                    let inBand = (y >= 56 && y < 72)
                    for x in 0..<edgeSize {
                        let t = Float(x) / Float(edgeSize - 1)
                        let val = inBand ? HalfFloat.toBits(0.01 + t * 0.89) : snowF16
                        let i = (y * edgeSize + x) * 4
                        rampBytes[i] = val; rampBytes[i + 1] = val; rampBytes[i + 2] = val; rampBytes[i + 3] = oneF16
                    }
                }
                rampBytes.withUnsafeBytes { ptr in
                    rampTex.replace(region: MTLRegionMake2D(0, 0, edgeSize, edgeSize), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: edgeSize * 8)
                }
                let rampOut = try engine.render(source: rampTex, params: diffMaxParams, lut: nil)
                let rampRow = readRowLuma(rampOut, y: edgeSize / 2)
                var worstRampDrop: Float = 0
                for x in 0..<(edgeSize - 1) {
                    worstRampDrop = max(worstRampDrop, rampRow[x] - rampRow[x + 1])
                }
                try check(worstRampDrop <= 0.001,
                          "Silver Diffusion 100% ramp (0.01->0.90) must stay strictly monotonic without solarization ring (worstDrop=\(worstRampDrop))")

                // (3) Coexistence of Silver Diffusion (1.0) + scannerTone (0.60)
                var diffScanParams = EditParameters()
                diffScanParams.silverDiffusion = 1.0
                diffScanParams.scannerTone = 0.60
                let diffScanCenter = try sampleCenter(try engine.render(source: creviceTex, params: diffScanParams, lut: nil))
                try check(!diffScanCenter.0.isNaN && !diffScanCenter.1.isNaN && !diffScanCenter.2.isNaN
                          && diffScanCenter.0 > pixelLuma(diffCrevCenter) + 0.015,
                          "Silver Diffusion 100% + scannerTone 0.60 coexist cleanly across scratch pools (center=\(diffScanCenter))")

                print(String(
                    format: "       [Silver Diffusion 3-Stage] edgeHalo=(dark=%.4f, bright=%.4f) | 2pxGrating=(30%%:%.3fx, 100%%:%.3fx) | creviceChroma=%.4f->%.4f luma=%.4f->%.4f | rampWorstDrop=%.5f",
                    edgeHaloDark, edgeHaloBright,
                    cMid / max(c0, 1e-6), cMax / max(c0, 1e-6),
                    baseCrevChroma, maxCrevRowChroma,
                    pixelLuma(baseCrevCenter), pixelLuma(diffCrevCenter),
                    worstRampDrop
                ))
            }

            // 8i. Shadows +1.0 & Highlights -1.0 must not introduce 5px sparse-tap edge halos
            for (label, mod): (String, (inout EditParameters) -> Void) in [
                ("Shadows +1.0", { $0.shadows = 1.0 }),
                ("Highlights -1.0", { $0.highlights = -1.0 })
            ] {
                var p = EditParameters()
                mod(&p)
                let out = try engine.render(source: edgeTex, params: p, lut: nil)
                let row = readRowLuma(out, y: edgeSize / 2)
                try check(abs(row[60] - row[16]) < 0.01 && abs(row[68] - row[112]) < 0.01,
                          "\(label) must not create edge halo (dark \(row[16]) vs \(row[60]), bright \(row[112]) vs \(row[68]))")
            }

            // 8j. Scene-referred H&D Filmic Base Curve: luminous diffuse white (+2.3 EV) with smooth headroom & vivid warm highlights
            let nearWhiteOut = try sampleCenter(try engine.render(source: makeSolidTex(0.90, 0.90, 0.90), params: EditParameters(), lut: nil)).0
            try check(nearWhiteOut > 0.87 && nearWhiteOut < 0.94, "Original RAW 0.90 linear (+2.3 EV) sits in luminous filmic highlight band with headroom (\(nearWhiteOut))")
            let hdrRedOut = try sampleCenter(try engine.render(source: makeSolidTex(1.50, 0.30, 0.10), params: EditParameters(), lut: nil))
            func srgbToLin(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            try check(hdrRedOut.0 > 0.94 && srgbToLin(hdrRedOut.1) > 0.25 && srgbToLin(hdrRedOut.2) < 0.14,
                      "Filmic hybrid highlight map rolls intense R without crushing G or washing B milky (got \(hdrRedOut))")

            // 8k. Diagonal-normalized Vignette consistency between 1:1 and 3:2 aspect ratios
            func vignetteCornerRatio(width vw: Int, height vh: Int) throws -> Float {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: vw, height: vh, mipmapped: false)
                d.usage = [.shaderRead]
                let t = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: d))
                var px = [UInt16](repeating: 0, count: vw * vh * 4)
                let g16 = HalfFloat.toBits(0.18)
                for i in stride(from: 0, to: px.count, by: 4) {
                    px[i] = g16; px[i + 1] = g16; px[i + 2] = g16; px[i + 3] = oneF16
                }
                t.replace(region: MTLRegionMake2D(0, 0, vw, vh), mipmapLevel: 0, withBytes: px, bytesPerRow: vw * 8)
                let out = try engine.render(source: t, params: vigParams, lut: nil)
                var outPx = [UInt16](repeating: 0, count: vw * vh * 4)
                out.getBytes(&outPx, bytesPerRow: vw * 8, from: MTLRegionMake2D(0, 0, vw, vh), mipmapLevel: 0)
                let cVal = HalfFloat.toFloat(outPx[((vh / 2) * vw + (vw / 2)) * 4])
                let kVal = HalfFloat.toFloat(outPx[0])
                return kVal / max(cVal, 1e-4)
            }
            let vigRatio1x1 = try vignetteCornerRatio(width: 128, height: 128)
            let vigRatio3x2 = try vignetteCornerRatio(width: 192, height: 128)
            try check(abs(vigRatio1x1 - vigRatio3x2) < 0.03,
                      "Vignette corner falloff consistent across 1:1 (\(vigRatio1x1)) and 3:2 (\(vigRatio3x2))")

            // 8l. Luminance-unified Film Fade avoids shadow color cast
            let darkRedFade = try sampleCenter(try engine.render(source: makeSolidTex(0.08, 0.005, 0.005), params: fadeParams, lut: nil))
            try check(darkRedFade.0 > darkRedFade.1 + 0.10 && abs(darkRedFade.1 - darkRedFade.2) < 1e-3,
                      "Film Fade preserves dark red hue without cyan cast (\(darkRedFade))")

            // 8m. Stage 2 Stochastic Grain-Edge Coalescence (Newson 2017):
            //     A razor vertical hair strand stays translationally invariant along Y when grain is OFF,
            //     but undergoes organic crystal-center lateral contour breakup when BOTH grain and Silver Diffusion are active.
            do {
                let hairW = 4096, hairH = 64
                let hairDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: hairW, height: hairH, mipmapped: false)
                hairDesc.usage = [.shaderRead]
                hairDesc.storageMode = engine.device.hasUnifiedMemory ? .shared : .managed
                let hairTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: hairDesc))
                var hairBytes = [UInt16](repeating: 0, count: hairW * hairH * 4)
                let bgF16 = HalfFloat.toBits(0.06)
                let strandF16 = HalfFloat.toBits(0.86)
                let hc = hairW / 2
                for y in 0..<hairH {
                    for x in 0..<hairW {
                        let v = (x == hc || x == hc + 1) ? strandF16 : bgF16
                        let i = (y * hairW + x) * 4
                        hairBytes[i] = v; hairBytes[i + 1] = v; hairBytes[i + 2] = v; hairBytes[i + 3] = oneF16
                    }
                }
                hairBytes.withUnsafeBytes { ptr in
                    hairTex.replace(region: MTLRegionMake2D(0, 0, hairW, hairH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: hairW * 8)
                }

                // (a) Grain OFF + Silver Diffusion ON -> zero Y-axis distortion (pure optical diffusion)
                var diffNoGrain = EditParameters()
                diffNoGrain.silverDiffusion = 0.45
                diffNoGrain.grain = .none
                let outNoGrain = try engine.render(source: hairTex, params: diffNoGrain, lut: nil, grainSeed: 777)
                var colPxNoG = [UInt16](repeating: 0, count: hairH * 4)
                outNoGrain.getBytes(&colPxNoG, bytesPerRow: 8, from: MTLRegionMake2D(hc, 0, 1, hairH), mipmapLevel: 0)
                let yValsNoG = (8..<(hairH - 8)).map { HalfFloat.toFloat(colPxNoG[$0 * 4]) }
                let ySpanNoG = (yValsNoG.max() ?? 0) - (yValsNoG.min() ?? 0)
                try check(ySpanNoG < 1e-4,
                          "Silver Diffusion with Grain=OFF must keep vertical hair strictly smooth along Y (ySpan=\(ySpanNoG))")

                // (b) Grain ON (silverDiffusion=0 vs silverDiffusion=0.45): compare horizontal centroid jitter of the bright hair across rows
                func hairCentroidJitter(_ tex: MTLTexture) -> Float {
                    let win = 16
                    var winPx = [UInt16](repeating: 0, count: win * hairH * 4)
                    tex.getBytes(&winPx, bytesPerRow: win * 8, from: MTLRegionMake2D(hc - win / 2, 0, win, hairH), mipmapLevel: 0)
                    var centroids: [Float] = []
                    for y in 6..<(hairH - 6) {
                        var wSum: Float = 0
                        var xSum: Float = 0
                        for dx in 0..<win {
                            let lum = max(0, HalfFloat.toFloat(winPx[(y * win + dx) * 4]) - 0.32)
                            wSum += lum
                            xSum += lum * Float(dx)
                        }
                        if wSum > 1e-4 {
                            centroids.append(xSum / wSum)
                        }
                    }
                    guard centroids.count > 4 else { return 0 }
                    let mean = centroids.reduce(0, +) / Float(centroids.count)
                    let variance = centroids.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(centroids.count)
                    return sqrt(variance)
                }

                var grainOnlyP = EditParameters()
                grainOnlyP.silverDiffusion = 0.0
                grainOnlyP.grain = GrainProfile.coarse800.defaultSettings
                var grainFusedP = grainOnlyP
                grainFusedP.silverDiffusion = 0.45

                let jitterUnfused = hairCentroidJitter(try engine.render(source: hairTex, params: grainOnlyP, lut: nil, grainSeed: 777))
                let jitterFused = hairCentroidJitter(try engine.render(source: hairTex, params: grainFusedP, lut: nil, grainSeed: 777))
                try check(jitterFused > jitterUnfused * 2.2 && jitterFused > 0.25,
                          "Stage 2 Grain-Edge Coalescence stochastically erodes 2px digital hair contour into grain cells (centroidStd \(jitterUnfused) -> \(jitterFused) px)")
            }

            // 8n. Film LUT default strength is 100% and B&W stocks lock to 100% pure monochrome
            try check(abs(EditParameters().filmLUT.intensity - 1.0) < 1e-4, "Default film LUT intensity is 100%")
            var bwLowInt = EditParameters()
            bwLowInt.filmLUT.selectedPresetID = "ilfordHP5"
            bwLowInt.filmLUT.intensity = 0.40
            let bwLUT = catalog.loadLUT(for: "ilfordHP5")
            let bwOut = try sampleCenter(try engine.render(source: makeSolidTex(0.50, 0.10, 0.05), params: bwLowInt, lut: bwLUT))
            try check(abs(bwOut.0 - bwOut.1) < 0.002 && abs(bwOut.1 - bwOut.2) < 0.002,
                      "B&W stock renders 100% pure monochrome regardless of intensity (\(bwOut))")

            // 8o. Async preview pool + GPU histogram parity with CPU computeHistogram
            let cpuOut = try engine.render(source: edgeTex, params: EditParameters(), lut: nil)
            let cpuHist = engine.computeHistogram(from: cpuOut)
            final class AsyncBox: @unchecked Sendable {
                var value: Result<(MTLTexture, HistogramData), Error>?
            }
            for iter in 0..<5 {
                let sem = DispatchSemaphore(value: 0)
                let box = AsyncBox()
                engine.renderPreviewAsync(source: edgeTex, params: EditParameters(), lut: nil) { res in
                    box.value = res
                    sem.signal()
                }
                try check(sem.wait(timeout: .now() + 5.0) == .success, "renderPreviewAsync completed within timeout (iter \(iter))")
                let (tex, gpuHist) = try XCTUnwrapCompat(box.value).get()
                try check(tex.width == edgeSize && tex.height == edgeSize, "renderPreviewAsync output dimensions match")
                try check(gpuHist.luma.count == 128 && (gpuHist.luma.max() ?? 0) > 0.99, "GPU histogram normalized cleanly")
                try check(gpuHist.shadowClipped == cpuHist.shadowClipped && gpuHist.highlightClipped == cpuHist.highlightClipped,
                          "GPU histogram clipping flags match CPU")
                let cpuPeakBin = cpuHist.luma.enumerated().max(by: { $0.element < $1.element })?.offset ?? -1
                let gpuPeakBin = gpuHist.luma.enumerated().max(by: { $0.element < $1.element })?.offset ?? -2
                try check(abs(cpuPeakBin - gpuPeakBin) <= 1, "GPU histogram peak bin (\(gpuPeakBin)) matches CPU (\(cpuPeakBin))")
            }

            // 8p. Physical LightLeakEngine stress test:
            //     zero NaN, strictly additive, source diversity, continuous spectra,
            //     core-vs-edge color progression, grain preservation in leaked region, roll-level consistency
            var seenKinds = Set<LightLeakSourceKind>()
            var distinctGreenWeights = Set<Int>()
            for s in 1...80 {
                let leak = LightLeakEngine.generate(seed: UInt32(s * 104729 + 17), probability: 1.0)
                try check(leak.isActive && !leak.sources.isEmpty, "LightLeakEngine probability 1.0 always emits")
                if let pk = leak.primaryKind { seenKinds.insert(pk) }
                for src in leak.sources {
                    seenKinds.insert(src.kind)
                    distinctGreenWeights.insert(Int((src.transmission.y * 100.0).rounded()))
                }
                if s <= 30 {
                    let testRecipe = BlindDevelopRecipe.leakOnly(
                        editionNumber: s,
                        seed: UInt32(s * 104729 + 17),
                        lightLeak: leak
                    )
                    let out = try engine.render(source: grayTex, params: EditParameters(), lut: nil, blindRecipe: testRecipe)
                    var px = [UInt16](repeating: 0, count: w * h * 4)
                    out.getBytes(&px, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                    var peakChannelDelta: Float = 0
                    for i in stride(from: 0, to: px.count, by: 4) {
                        let r = HalfFloat.toFloat(px[i])
                        let g = HalfFloat.toFloat(px[i + 1])
                        let b = HalfFloat.toFloat(px[i + 2])
                        try check(!r.isNaN && !g.isNaN && !b.isNaN, "LightLeak seed \(s) must not produce NaN")
                        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                        try check(lum >= lumaBase - 0.02, "LightLeak seed \(s) must be strictly additive (no black-bar NaN artifact: \(lum) < \(lumaBase))")
                        let dMax = max(r - grayBase.0, max(g - grayBase.1, b - grayBase.2))
                        if dMax > peakChannelDelta { peakChannelDelta = dMax }
                    }
                    try check(peakChannelDelta >= 0.14,
                              "LightLeak seed \(s) (\(leak.exifLabel ?? "-")) must be clearly visible in-frame (peakDelta=\(peakChannelDelta))")
                }
            }
            try check(seenKinds.count == 5, "LightLeakEngine free One-of-One mode covers all 5 physical source kinds (\(seenKinds.count)/5)")
            try check(distinctGreenWeights.count >= 12, "LightLeakEngine produces continuous non-fixed spectra (\(distinctGreenWeights.count) distinct G weights)")

            // Roll-end loading fog check on frame 0
            var sawLoadingFog = false
            let testRollID = UUID()
            for s in 1...40 {
                let rollCtx = LightLeakRollContext(rollID: testRollID, frameIndex: 0)
                let rLeak = LightLeakEngine.generate(seed: UInt32(s * 7919 + 3), probability: 0.0, roll: rollCtx)
                if rLeak.sources.contains(where: { $0.kind == .loadingFog }) {
                    sawLoadingFog = true
                    break
                }
            }
            try check(sawLoadingFog, "Roll frame 0 can produce roll-end loading fog")

            // Physics check: three-layer emulsion color progression (hot core more neutral than mid-density red/orange edge)
            // + film grain preservation inside leaked region
            let strongSource = LightLeakSourceGPU(
                p0: SIMD4<Float>(0.0, 0.0, 0.0, 1.0),
                p1: SIMD4<Float>(Float(LightLeakSourceKind.sealGap.rawValue), 12.0, 0.35, 1.0),
                p2: SIMD4<Float>(1.0, 0.20, 0.03, 1234.0),
                p3: SIMD4<Float>(2.5, 0.0, 0.6, 0.2),
                p4: .zero
            )
            let physicsLeak = LightLeakRecipe(
                sources: [strongSource],
                dwell: SIMD3<Float>(0, 1, 0),
                transportSign: 1,
                stripPosition: 0,
                smearLength: 0,
                smearDecay: 0,
                blurScale: 1.0,
                psfWeights: SIMD4<Float>(0.35, 0.30, 0.20, 0.15),
                occluder: SIMD4<Float>(0, 0, 0.01, 1),
                occluderNoise: .zero,
                seed: 4242
            )
            let physicsRecipe = BlindDevelopRecipe.leakOnly(editionNumber: 99, seed: 4242, lightLeak: physicsLeak)
            let physOut = try engine.render(source: grayTex, params: EditParameters(), lut: nil, blindRecipe: physicsRecipe)
            var physPx = [UInt16](repeating: 0, count: w * h * 4)
            physOut.getBytes(&physPx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            var coreGOverR: [Float] = []
            var edgeGOverR: [Float] = []
            for i in stride(from: 0, to: physPx.count, by: 4) {
                let r = HalfFloat.toFloat(physPx[i])
                let g = HalfFloat.toFloat(physPx[i + 1])
                let b = HalfFloat.toFloat(physPx[i + 2])
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                if lum > 0.85 && r > 0.90 {
                    coreGOverR.append(g / max(r, 1e-4))
                } else if lum > lumaBase + 0.08 && lum < 0.70 && r > b + 0.10 {
                    edgeGOverR.append(g / max(r, 1e-4))
                }
            }
            if !coreGOverR.isEmpty && !edgeGOverR.isEmpty {
                let coreMean = coreGOverR.reduce(0, +) / Float(coreGOverR.count)
                let edgeMean = edgeGOverR.reduce(0, +) / Float(edgeGOverR.count)
                try check(coreMean > edgeMean, "Leak hot core G/R (\(coreMean)) must shift more neutral/yellow-white than red edge (\(edgeMean))")
            }

            // Grain preservation inside leaked region (pre-grain injection).
            // Film grain is area-integrated on the film plane (Selwyn), so it is only measurable on a
            // realistically sized frame: render a 4096px gray frame and inspect a 512px tall band across the leak falloff.
            let bigGray = makeGrainFrame(0.18)
            let leakOnlyBig = try engine.render(source: bigGray, params: EditParameters(), lut: nil, blindRecipe: physicsRecipe)
            var leakGrainParams = EditParameters()
            leakGrainParams.grain = GrainProfile.medium400.defaultSettings
            let leakGrainOut = try engine.render(source: bigGray, params: leakGrainParams, lut: nil, blindRecipe: physicsRecipe)
            var physBigPx: [UInt16] = []
            var lgPx: [UInt16] = []
            for bx in stride(from: 0, to: 4096, by: 512) {
                physBigPx += readPatch(leakOnlyBig, x: bx, y: 1100, size: 512)
                lgPx += readPatch(leakGrainOut, x: bx, y: 1100, size: 512)
            }
            var leakDiffSq: Double = 0
            var leakDiffN = 0
            var minPhysLum: Float = 999
            var maxPhysLum: Float = -999
            for i in stride(from: 0, to: lgPx.count, by: 4) {
                let r0 = HalfFloat.toFloat(physBigPx[i])
                let g0 = HalfFloat.toFloat(physBigPx[i + 1])
                let b0 = HalfFloat.toFloat(physBigPx[i + 2])
                let lum0 = 0.2126 * r0 + 0.7152 * g0 + 0.0722 * b0
                if lum0 < minPhysLum { minPhysLum = lum0 }
                if lum0 > maxPhysLum { maxPhysLum = lum0 }
                if lum0 > lumaBase + 0.10 && lum0 < 0.80 {
                    let r1 = HalfFloat.toFloat(lgPx[i])
                    let g1 = HalfFloat.toFloat(lgPx[i + 1])
                    let b1 = HalfFloat.toFloat(lgPx[i + 2])
                    let d = Double(0.2126 * (r1 - r0) + 0.7152 * (g1 - g0) + 0.0722 * (b1 - b0))
                    leakDiffSq += d * d
                    leakDiffN += 1
                }
            }
            try check(
                leakDiffN > 20,
                "Mid-density leak region has enough samples (\(leakDiffN), lumaBase=\(lumaBase), physLum=[\(minPhysLum)..\(maxPhysLum)], device=\(engine.device.name), leakMaxTG=\(engine.lightLeakRenderPipeline.maxTotalThreadsPerThreadgroup))"
            )
            let leakGrainStd = sqrt(leakDiffSq / Double(max(1, leakDiffN)))
            try check(leakGrainStd > 0.005, "Film grain must be preserved inside leaked regions (std=\(leakGrainStd))")

            // 8h. Film Grain: zero-bias mean, perceptible stdDev, and B&W monochrome neutrality (full-res 4096px frame)
            var grainParams = EditParameters()
            grainParams.grain = GrainProfile.medium400.defaultSettings
            let grainTex = try engine.render(source: bigGray, params: grainParams, lut: nil)
            let grainPx = readPatch(grainTex, x: 1792, y: 1100, size: 512)
            let grainStats = try patchStats(grainPx, nanLabel: "Grain pixel must not be NaN")
            let meanR = grainStats.meanR
            let stdR = grainStats.stdR
            try check(abs(meanR - lumaBase) < 0.02, "Grain preserves mean luminance (\(lumaBase) vs \(meanR))")
            try check(stdR > 0.010 && stdR < 0.08, "Grain stdDev is perceptible and controlled (std=\(stdR))")

            var monoGrainParams = EditParameters()
            monoGrainParams.grain = GrainProfile.silverMono.defaultSettings
            let monoSample = try sampleCenter(try engine.render(source: grayTex, params: monoGrainParams, lut: nil))
            try check(abs(monoSample.0 - monoSample.1) < 1e-4 && abs(monoSample.1 - monoSample.2) < 1e-4, "Silver Mono grain preserves R=G=B neutrality (\(monoSample))")

            // 8h-2. Selwyn resolution consistency: grain rendered at 2048px must match the 4096px render
            // box-downsampled 2x (Kodak E-58 / Selwyn sigma*sqrt(A) law) instead of aliasing into per-pixel noise.
            let smallGray = makeGrainFrame(0.18, width: 2048, height: 1365)
            let smallGrainPx = readPatch(try engine.render(source: smallGray, params: grainParams, lut: nil), x: 896, y: 550, size: 256)
            let smallStd = try patchStats(smallGrainPx, nanLabel: "Small grain pixel must not be NaN").stdR
            var boxed = [UInt16](repeating: 0, count: 256 * 256 * 4)
            for y in 0..<256 {
                for x in 0..<256 {
                    var acc: Float = 0
                    for dy in 0..<2 { for dx in 0..<2 {
                        acc += HalfFloat.toFloat(grainPx[((y * 2 + dy) * 512 + x * 2 + dx) * 4])
                    } }
                    boxed[(y * 256 + x) * 4] = HalfFloat.toBits(acc / 4)
                }
            }
            let boxedStd = try patchStats(boxed, nanLabel: "Boxed grain must not be NaN").stdR
            let selwynRatio = smallStd / max(boxedStd, 1e-6)
            try check(selwynRatio > 0.85 && selwynRatio < 1.18, "2048px grain matches 4096px grain downsampled 2x (ratio=\(selwynRatio), \(smallStd) vs \(boxedStd))")

            // 8h-3. Natural tone grain curve: graininess is most apparent in the lighter middle tones (Kodak),
            // while paper white stays clean and deep shadows stay quiet.
            func grainStd(atLinear v: Float) throws -> Float {
                let tex = try engine.render(source: makeGrainFrame(v, width: 4096, height: 512), params: grainParams, lut: nil)
                let stats = try patchStats(readPatch(tex, x: 1792, y: 0, size: 512), nanLabel: "Tone grain NaN")
                return stats.stdR
            }
            let stdShadow = try grainStd(atLinear: 0.02)
            let stdMid = try grainStd(atLinear: 0.18)
            let stdLightMid = try grainStd(atLinear: 0.50)
            let stdWhite = try grainStd(atLinear: 4.8)
            try check(stdLightMid > stdMid && stdMid > stdShadow, "Grain peaks in lighter midtones (shadow \(stdShadow) < mid \(stdMid) < light-mid \(stdLightMid))")
            try check(stdWhite < stdMid * 0.25, "Paper white stays clean (white \(stdWhite) vs mid \(stdMid))")

            // 8h-4. Digital crop is the final photograph: a 50% crop rendered at the same output size keeps the
            // same grain as the uncropped frame (grain is anchored to the finished frame, not magnified by crop).
            var cropGrainParams = grainParams
            cropGrainParams.geometry.cropX = 0.25
            cropGrainParams.geometry.cropY = 0.25
            cropGrainParams.geometry.cropWidth = 0.5
            cropGrainParams.geometry.cropHeight = 0.5
            let cropStd = try patchStats(readPatch(try engine.render(source: bigGray, params: cropGrainParams, lut: nil), x: 896, y: 550, size: 256), nanLabel: "Crop grain NaN").stdR
            let uncropStd = try patchStats(readPatch(try engine.render(source: bigGray, params: grainParams, lut: nil, targetMaxLongEdge: 2048), x: 896, y: 550, size: 256), nanLabel: "Uncrop grain NaN").stdR
            let cropRatio = cropStd / max(uncropStd, 1e-6)
            try check(cropRatio > 0.92 && cropRatio < 1.08, "Cropped photo keeps the same grain at equal output size (ratio=\(cropRatio), \(cropStd) vs \(uncropStd))")

            // 8h-5. Per-photo grainSeed: distinct seeds produce spatially independent grain fields with matching stats,
            // while identical seeds remain bit-exact deterministic.
            let seedA = RenderEngine.grainSeed(for: URL(fileURLWithPath: "/tmp/DSC_0001.NEF"))
            let seedB = RenderEngine.grainSeed(for: URL(fileURLWithPath: "/tmp/DSC_0002.NEF"))
            try check(seedA != 0 && seedB != 0 && seedA != seedB, "RenderEngine.grainSeed produces distinct non-zero seeds (\(seedA) vs \(seedB))")
            let gSeedA1 = readPatch(try engine.render(source: smallGray, params: grainParams, lut: nil, grainSeed: seedA), x: 896, y: 550, size: 128)
            let gSeedA2 = readPatch(try engine.render(source: smallGray, params: grainParams, lut: nil, grainSeed: seedA), x: 896, y: 550, size: 128)
            let gSeedB  = readPatch(try engine.render(source: smallGray, params: grainParams, lut: nil, grainSeed: seedB), x: 896, y: 550, size: 128)
            var maxSameDiff: Float = 0
            var sumCrossDiff: Float = 0
            let seedPxCount = 128 * 128
            for i in stride(from: 0, to: gSeedA1.count, by: 4) {
                let a1 = HalfFloat.toFloat(gSeedA1[i])
                let a2 = HalfFloat.toFloat(gSeedA2[i])
                let b1 = HalfFloat.toFloat(gSeedB[i])
                maxSameDiff = max(maxSameDiff, abs(a1 - a2))
                sumCrossDiff += abs(a1 - b1)
            }
            let meanCrossDiff = sumCrossDiff / Float(seedPxCount)
            try check(maxSameDiff < 1e-6, "Identical grainSeed is bit-exact deterministic (diff=\(maxSameDiff))")
            try check(meanCrossDiff > smallStd * 0.5, "Distinct grainSeeds produce independent grain patterns (meanDiff=\(meanCrossDiff), std=\(smallStd))")

            // 8h-6. Grain Roughness monotonicity: 0% -> 50% -> 100% must strictly increase edge acutance & RMS
            // at both 4096px and 2048px (never inverted or U-dipped).
            func grainAcutanceAndStd(tex: MTLTexture, x: Int, y: Int, size: Int) throws -> (std: Float, acut: Float) {
                let patch = readPatch(tex, x: x, y: y, size: size)
                let stats = try patchStats(patch, nanLabel: "Roughness grain NaN")
                var diffSqSum: Float = 0
                var diffCount = 0
                for py in 0..<size {
                    for px in 0..<(size - 1) {
                        let a = HalfFloat.toFloat(patch[(py * size + px) * 4])
                        let b = HalfFloat.toFloat(patch[(py * size + px + 1) * 4])
                        let d = a - b
                        diffSqSum += d * d
                        diffCount += 1
                    }
                }
                return (stats.stdR, sqrt(diffSqSum / Float(max(1, diffCount))))
            }
            func measureRoughness(_ r: Float, source: MTLTexture, x: Int, y: Int, size: Int) throws -> (std: Float, acut: Float) {
                var rp = grainParams
                rp.grain.roughness = r
                let out = try engine.render(source: source, params: rp, lut: nil)
                return try grainAcutanceAndStd(tex: out, x: x, y: y, size: size)
            }
            let r4k00 = try measureRoughness(0.0, source: bigGray, x: 1792, y: 1100, size: 256)
            let r4k50 = try measureRoughness(0.5, source: bigGray, x: 1792, y: 1100, size: 256)
            let r4k10 = try measureRoughness(1.0, source: bigGray, x: 1792, y: 1100, size: 256)
            try check(r4k00.acut < r4k50.acut && r4k50.acut < r4k10.acut && r4k10.acut > r4k00.acut * 1.8,
                      "4096px grain roughness strictly increases edge acutance (0%=\(r4k00.acut) < 50%=\(r4k50.acut) < 100%=\(r4k10.acut))")
            try check(r4k00.std < r4k50.std && r4k50.std < r4k10.std,
                      "4096px grain roughness strictly increases RMS (0%=\(r4k00.std) < 50%=\(r4k50.std) < 100%=\(r4k10.std))")
            let r2k00 = try measureRoughness(0.0, source: smallGray, x: 896, y: 550, size: 256)
            let r2k50 = try measureRoughness(0.5, source: smallGray, x: 896, y: 550, size: 256)
            let r2k10 = try measureRoughness(1.0, source: smallGray, x: 896, y: 550, size: 256)
            try check(r2k00.acut < r2k50.acut && r2k50.acut < r2k10.acut,
                      "2048px grain roughness strictly increases edge acutance (0%=\(r2k00.acut) < 50%=\(r2k50.acut) < 100%=\(r2k10.acut))")
            try check(r2k00.std < r2k50.std && r2k50.std < r2k10.std,
                      "2048px grain roughness strictly increases RMS (0%=\(r2k00.std) < 50%=\(r2k50.std) < 100%=\(r2k10.std))")

            // 8h-7. Stationary Equal-Power Multi-Band Grain Morphing (zero spatial zoom/slide, constant RMS,
            // monotonic effective spatial scale, and 512/1024/2048/4096 Selwyn resolution parity)
            let morphSeed = RenderEngine.grainSeed(for: URL(fileURLWithPath: "/tmp/MORPH_TEST.NEF"))
            func renderGrainPatchR(source: MTLTexture, size: Float, x: Int, y: Int, patchSize: Int, monochrome: Bool = false) throws -> [Float] {
                var mp = grainParams
                if monochrome { mp.grain = GrainProfile.silverMono.defaultSettings }
                mp.grain.size = size
                let out = try engine.render(source: source, params: mp, lut: nil, grainSeed: morphSeed)
                let raw = readPatch(out, x: x, y: y, size: patchSize)
                var vals = [Float](repeating: 0, count: patchSize * patchSize)
                for i in 0..<vals.count {
                    vals[i] = HalfFloat.toFloat(raw[i * 4])
                }
                return vals
            }
            func meanAndStd(_ vals: [Float]) -> (mean: Float, std: Float) {
                let n = Float(max(1, vals.count))
                let m = vals.reduce(0, +) / n
                var v: Float = 0
                for x in vals { let d = x - m; v += d * d }
                return (m, sqrt(v / n))
            }

            // (a) Zero spatial sliding / zero zoom on far off-center corner patch (1536, 960) of 2048x1365
            let cPatchSize = 192
            let p100 = try renderGrainPatchR(source: smallGray, size: 1.00, x: 1536, y: 960, patchSize: cPatchSize)
            let p115 = try renderGrainPatchR(source: smallGray, size: 1.15, x: 1536, y: 960, patchSize: cPatchSize)
            let s100 = meanAndStd(p100), s115 = meanAndStd(p115)
            func xcorr(_ a: [Float], _ ma: Float, _ sa: Float, _ b: [Float], _ mb: Float, _ sb: Float, dim: Int, dx: Int, dy: Int) -> Float {
                let pad = 6
                var acc: Float = 0
                var cnt = 0
                for py in pad..<(dim - pad) {
                    for px in pad..<(dim - pad) {
                        let va = a[py * dim + px] - ma
                        let vb = b[(py + dy) * dim + (px + dx)] - mb
                        acc += va * vb
                        cnt += 1
                    }
                }
                return acc / max(Float(cnt) * sa * sb, 1e-7)
            }
            let rZero = xcorr(p100, s100.mean, s100.std, p115, s115.mean, s115.std, dim: cPatchSize, dx: 0, dy: 0)
            var bestCorr: Float = -2.0
            var bestShift = (0, 0)
            var maxFarCorr: Float = 0.0
            for dy in -6...6 {
                for dx in -6...6 {
                    let r = xcorr(p100, s100.mean, s100.std, p115, s115.mean, s115.std, dim: cPatchSize, dx: dx, dy: dy)
                    if r > bestCorr {
                        bestCorr = r
                        bestShift = (dx, dy)
                    }
                    if abs(dx) >= 3 || abs(dy) >= 3 {
                        maxFarCorr = max(maxFarCorr, abs(r))
                    }
                }
            }
            try check(bestShift.0 == 0 && bestShift.1 == 0 && rZero > 0.65 && maxFarCorr < 0.25,
                      "8h-7 stationary grain morph has zero spatial zoom/slide on off-center corner patch (peak at \(bestShift), r(0,0)=\(rZero), maxFar=\(maxFarCorr))")

            // (b) Constant RMS granularity across half-octave sweep (size = 1.00, 1.10, 1.19, 1.30, 1.41) — zero mid-band dip!
            let sweepSizes: [Float] = [1.00, 1.10, 1.19, 1.30, 1.41]
            var sweepStds: [Float] = []
            for sz in sweepSizes {
                let patch = try renderGrainPatchR(source: bigGray, size: sz, x: 1792, y: 1100, patchSize: 256)
                sweepStds.append(meanAndStd(patch).std)
            }
            let std0 = sweepStds.first!, std1 = sweepStds.last!
            let minEndpointStd = min(std0, std1)
            for (idx, sz) in sweepSizes.enumerated() {
                let u = log2(sz) * 2.0
                let frac = max(0, min(1, u - floor(u)))
                let ang = frac * (Float.pi * 0.5)
                let w0 = cos(ang), w1 = sin(ang)
                let expectedRMS = (idx == 0) ? std0 : ((idx == sweepSizes.count - 1) ? std1 : sqrt(w0 * w0 * std0 * std0 + w1 * w1 * std1 * std1))
                let ratio = sweepStds[idx] / max(expectedRMS, 1e-6)
                try check(sweepStds[idx] >= minEndpointStd * 0.94 && ratio > 0.90 && ratio < 1.10,
                          "8h-7 equal-power morph RMS stays dip-free at size=\(sz) (got=\(sweepStds[idx]), exp=\(expectedRMS), ratio=\(ratio))")
            }

            // (c) Monotonic effective spatial scale: lag-1 autocorrelation increases strictly as size grows 0.5 -> 1.0 -> 2.0 -> 3.0
            func lag1Autocorr(_ vals: [Float], dim: Int) -> Float {
                let st = meanAndStd(vals)
                let invVar = 1.0 / max(st.std * st.std, 1e-8)
                var sum: Float = 0
                var cnt = 0
                for py in 0..<(dim - 1) {
                    for px in 0..<(dim - 1) {
                        let c = vals[py * dim + px] - st.mean
                        let rx = vals[py * dim + (px + 1)] - st.mean
                        let ry = vals[(py + 1) * dim + px] - st.mean
                        sum += c * (rx + ry) * 0.5
                        cnt += 1
                    }
                }
                return (sum / Float(max(1, cnt))) * invVar
            }
            let scaleSizes: [Float] = [0.5, 1.0, 2.0, 3.0]
            var lag1Corrs: [Float] = []
            for sz in scaleSizes {
                let patch = try renderGrainPatchR(source: bigGray, size: sz, x: 1792, y: 1100, patchSize: 256)
                lag1Corrs.append(lag1Autocorr(patch, dim: 256))
            }
            try check(lag1Corrs[0] < lag1Corrs[1] && lag1Corrs[1] < lag1Corrs[2] && lag1Corrs[2] < lag1Corrs[3],
                      "8h-7 lag-1 spatial autocorrelation increases monotonically with grain size 0.5->1.0->2.0->3.0 (\(lag1Corrs))")

            // (d) Mid-band monochrome zero-chroma invariance + multi-resolution Selwyn parity (512/1024/2048/4096 at size=1.18)
            var monoMidP = EditParameters()
            monoMidP.grain = GrainProfile.silverMono.defaultSettings
            monoMidP.grain.size = 1.18
            let monoMidSample = try sampleCenter(try engine.render(source: grayTex, params: monoMidP, lut: nil, grainSeed: morphSeed))
            try check(abs(monoMidSample.0 - monoMidSample.1) < 1e-4 && abs(monoMidSample.1 - monoMidSample.2) < 1e-4,
                      "8h-7 mid-band Silver Mono grain preserves exact R=G=B neutrality (\(monoMidSample))")

            func boxDown2x(_ vals: [Float], dim: Int) -> [Float] {
                let half = dim / 2
                var out = [Float](repeating: 0, count: half * half)
                for py in 0..<half {
                    for px in 0..<half {
                        let a = vals[(py * 2) * dim + (px * 2)]
                        let b = vals[(py * 2) * dim + (px * 2 + 1)]
                        let c = vals[(py * 2 + 1) * dim + (px * 2)]
                        let d = vals[(py * 2 + 1) * dim + (px * 2 + 1)]
                        out[py * half + px] = 0.25 * (a + b + c + d)
                    }
                }
                return out
            }
            let g4kMorph = try renderGrainPatchR(source: bigGray, size: 1.18, x: 1792, y: 1100, patchSize: 512)
            let g2kMorph = try renderGrainPatchR(source: smallGray, size: 1.18, x: 896, y: 550, patchSize: 256)
            let gray1k = makeGrainFrame(0.18, width: 1024, height: 683)
            let gray512 = makeGrainFrame(0.18, width: 512, height: 341)
            let g1kMorph = try renderGrainPatchR(source: gray1k, size: 1.18, x: 448, y: 275, patchSize: 128)
            let g512Morph = try renderGrainPatchR(source: gray512, size: 1.18, x: 224, y: 137, patchSize: 64)

            let ratio2k4k = meanAndStd(g2kMorph).std / max(meanAndStd(boxDown2x(g4kMorph, dim: 512)).std, 1e-6)
            let ratio1k2k = meanAndStd(g1kMorph).std / max(meanAndStd(boxDown2x(g2kMorph, dim: 256)).std, 1e-6)
            let ratio5121k = meanAndStd(g512Morph).std / max(meanAndStd(boxDown2x(g1kMorph, dim: 128)).std, 1e-6)
            try check(ratio2k4k > 0.85 && ratio2k4k < 1.18
                      && ratio1k2k > 0.80 && ratio1k2k < 1.25
                      && ratio5121k > 0.72 && ratio5121k < 1.32,
                      "8h-7 mid-band Selwyn multi-res parity holds across 512/1024/2048/4096 (2k/4k=\(ratio2k4k), 1k/2k=\(ratio1k2k), 512/1k=\(ratio5121k))")
            print(String(
                format: "       [Stationary Grain Morph] peakShift=(%d,%d) r0=%.3f | RMS(1.0..1.41)=[%.4f,%.4f,%.4f,%.4f,%.4f] | acorr(0.5..3.0)=[%.3f,%.3f,%.3f,%.3f] | Selwyn(2k/1k/512)=[%.2f,%.2f,%.2f]",
                bestShift.0, bestShift.1, rZero,
                sweepStds[0], sweepStds[1], sweepStds[2], sweepStds[3], sweepStds[4],
                lag1Corrs[0], lag1Corrs[1], lag1Corrs[2], lag1Corrs[3],
                ratio2k4k, ratio1k2k, ratio5121k
            ))

            // 8h-8. Queue isolation, RenderEngineError transient classification & >16MP stage-split strip-tiled grain parity
            try check(engine.ciBackgroundCommandQueue !== engine.backgroundCommandQueue
                      && engine.ciBackgroundCommandQueue !== engine.commandQueue,
                      "8h-8 ciBackgroundCommandQueue is isolated from backgroundCommandQueue and commandQueue")
            try check(!RenderEngineError.commandBufferFailed.isTransientGPUError
                      && RenderEngineError.transientGPUError("InnocentVictim").isTransientGPUError,
                      "8h-8 RenderEngineError.isTransientGPUError classifies transient vs fatal errors")
            try check(!(RenderEngineError.transientGPUError("test").localizedDescription.isEmpty),
                      "8h-8 RenderEngineError.transientGPUError exposes non-empty localizedDescription")

            let hiResW = 4200, hiResH = 4000 // 16.8MP (>16MP triggers stage-split CBs + 4-strip film_grain_apply)
            let hiResGray = makeGrainFrame(0.18, width: hiResW, height: hiResH)
            var hiResParams = EditParameters()
            hiResParams.highlights = -0.5
            hiResParams.scannerTone = 0.30
            hiResParams.halation = HalationSettings(mode: .bloom, intensity: 0.12, threshold: 0.80, radius: 1.5)
            hiResParams.grain = FilmGrainSettings(profile: .coarse800, intensity: 0.42, size: 1.25, roughness: 0.60, chromaAmount: 0.40)
            let hiResOut = try engine.render(
                source: hiResGray,
                params: hiResParams,
                lut: nil,
                targetMaxLongEdge: nil,
                storageMode: .shared,
                generateMipmaps: true,
                grainSeed: morphSeed,
                useBackgroundQueue: true
            )
            try check(hiResOut.width == hiResW && hiResOut.height == hiResH && hiResOut.mipmapLevelCount > 1,
                      "8h-8 >16MP stage-split render produced full-res mipmapped output (\(hiResOut.width)x\(hiResOut.height), mips=\(hiResOut.mipmapLevelCount))")
            // Check every horizontal strip boundary (rowsPerStrip = 1024 -> seams at y=1024, 2048, 3072) for zero discontinuity
            for seamY in [1024, 2048, 3072] {
                let above = readPatch(hiResOut, x: 1800, y: seamY - 64, size: 64)
                let below = readPatch(hiResOut, x: 1800, y: seamY, size: 64)
                let stA = try patchStats(above, nanLabel: "8h-8 strip above seam \(seamY) NaN")
                let stB = try patchStats(below, nanLabel: "8h-8 strip below seam \(seamY) NaN")
                try check(abs(stA.meanR - stB.meanR) < 0.008 && abs(stA.stdR - stB.stdR) < 0.004 && stA.stdR > 0.006,
                          "8h-8 >16MP strip boundary y=\(seamY) has zero seam artifact (above mean=\(stA.meanR) std=\(stA.stdR) vs below mean=\(stB.meanR) std=\(stB.stdR))")
            }

            // 8i. B&W Film LUT + Split Toning preserves toning tint (Split Toning runs post-LUT)
            let bwStockLUT = CuratedFilmCatalog().loadLUT(for: "ilfordHP5")
            var bwToneParams = EditParameters()
            bwToneParams.filmLUT.selectedPresetID = "ilfordHP5"
            bwToneParams.splitToning = SplitToning(shadowHue: 0.58, shadowSaturation: 0.85, highlightHue: 0.10, highlightSaturation: 0.85, balance: 0.0)
            let bwToned = try sampleCenter(try engine.render(source: darkTex, params: bwToneParams, lut: bwStockLUT))
            try check(abs(bwToned.0 - bwToned.2) > 0.02, "B&W film stock + Split Toning applies visible split tone (\(bwToned))")

            // 8q. Light-leak inverse-shoulder responds on bright highlights (>0.80 linear) & single-RAW frameCount=1 skips loadingFog
            let hiSkyTex = makeSolidTex(0.85, 0.85, 0.85)
            let hiSkyBase = try sampleCenter(try engine.render(source: hiSkyTex, params: EditParameters(), lut: nil))
            let modLeakSource = LightLeakSourceGPU(
                p0: SIMD4<Float>(0.5, -0.02, 0.5, 1.02),
                p1: SIMD4<Float>(Float(LightLeakSourceKind.sealGap.rawValue), 0.55, 0.65, 1.2),
                p2: SIMD4<Float>(1.0, 0.18, 0.02, 777.0),
                p3: SIMD4<Float>(2.0, 0.0, 0.5, 0.0),
                p4: .zero
            )
            let modLeak = LightLeakRecipe(
                sources: [modLeakSource],
                dwell: SIMD3<Float>(0, 1, 0),
                transportSign: 1,
                stripPosition: 0,
                smearLength: 0,
                smearDecay: 0,
                blurScale: 1.0,
                psfWeights: SIMD4<Float>(0.25, 0.25, 0.25, 0.25),
                occluder: SIMD4<Float>(0, 0, 0.01, 1),
                occluderNoise: .zero,
                seed: 777
            )
            let hiSkyLeaked = try sampleCenter(try engine.render(
                source: hiSkyTex,
                params: EditParameters(),
                lut: nil,
                blindRecipe: BlindDevelopRecipe.leakOnly(editionNumber: 1, seed: 777, lightLeak: modLeak)
            ))
            try check(hiSkyLeaked.0 > hiSkyBase.0 + 0.008 && hiSkyLeaked.0 > hiSkyLeaked.2 + 0.005,
                      "Moderate light leak warms bright 0.85 linear highlight without dead zone (base=\(hiSkyBase) -> leaked=\(hiSkyLeaked))")

            for s in 1...50 {
                let singleFileCtx = LightLeakRollContext(rollID: testRollID, frameIndex: 0, frameCount: 1)
                let singleLeak = LightLeakEngine.generate(seed: UInt32(s * 6151 + 9), probability: 0.0, roll: singleFileCtx)
                try check(!singleLeak.isActive, "Single-RAW open (frameCount=1) must never trigger roll-leader loadingFog")
            }

            // 8r. Macroscopic print-grain RMS stays intact even under 100% Silver Diffusion + Yule-Nielsen paper scatter
            var softOpticsGrainParams = EditParameters()
            softOpticsGrainParams.silverDiffusion = 1.0
            softOpticsGrainParams.grain = GrainProfile.medium400.defaultSettings
            let softGrainTex = try engine.render(source: bigGray, params: softOpticsGrainParams, lut: nil)
            let softGrainPx = readPatch(softGrainTex, x: 1792, y: 1100, size: 512)
            let sgStd = try patchStats(softGrainPx, nanLabel: "Soft-optics grain NaN").stdR
            try check(sgStd > stdR * 0.85, "Print grain preserves macroscopic RMS under 100% Silver Diffusion (std=\(sgStd) vs \(stdR))")

            // 8s. High-res thin 2px specular line preserves Halation across >4x downsample + generates mipmaps when requested
            let specW = 2048, specH = 128
            let specDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: specW, height: specH, mipmapped: false)
            specDesc.usage = [.shaderRead]
            let specTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: specDesc))
            var specBytes = [UInt16](repeating: 0, count: specW * specH * 4)
            let darkBg16 = HalfFloat.toBits(0.02)
            let brightWire16 = HalfFloat.toBits(1.20)
            // x = 1020..1021 sits deliberately between 512px single-tap centers (which fall at x = 2, 6, 10, ..., 1018, 1022)
            for y in 0..<specH {
                for x in 0..<specW {
                    let v = (x == 1020 || x == 1021) ? brightWire16 : darkBg16
                    let i = (y * specW + x) * 4
                    specBytes[i] = v; specBytes[i + 1] = v; specBytes[i + 2] = v; specBytes[i + 3] = oneF16
                }
            }
            specBytes.withUnsafeBytes { ptr in
                specTex.replace(region: MTLRegionMake2D(0, 0, specW, specH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: specW * 8)
            }
            var thinHaloParams = EditParameters()
            thinHaloParams.halation = HalationSettings(mode: .halation, intensity: 0.90, threshold: 0.75, radius: 1.5)
            let thinHaloOut = try engine.render(source: specTex, params: thinHaloParams, lut: nil, generateMipmaps: true)
            try check(thinHaloOut.mipmapLevelCount > 5, "generateMipmaps: true builds full mipmap chain (\(thinHaloOut.mipmapLevelCount) levels)")
            var haloRowPx = [UInt16](repeating: 0, count: specW * 4)
            thinHaloOut.getBytes(&haloRowPx, bytesPerRow: specW * 8, from: MTLRegionMake2D(0, specH / 2, specW, 1), mipmapLevel: 0)
            let haloNeighborR = HalfFloat.toFloat(haloRowPx[1026 * 4])
            let haloNeighborB = HalfFloat.toFloat(haloRowPx[1026 * 4 + 2])
            try check(haloNeighborR > haloNeighborB + 0.025,
                      "Area-prefiltered halation_extract captures off-grid 2px specular wire (\(haloNeighborR) vs \(haloNeighborB))")

            // 8t. Auto-inscribed straighten eliminates black corner triangles & false shadowClipped; equal-width top histogram bin; UUID LUT cache
            var straightParams = EditParameters()
            straightParams.geometry.straightenDegrees = 12.0
            let straightOut = try engine.render(source: grayTex, params: straightParams, lut: nil)
            var stPx = [UInt16](repeating: 0, count: w * h * 4)
            straightOut.getBytes(&stPx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            for (cx, cy) in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)] {
                let cVal = HalfFloat.toFloat(stPx[(cy * w + cx) * 4])
                try check(cVal > 0.35, "Straighten 12° corner (\(cx),\(cy)) must be auto-inscribed with zero black border (got \(cVal))")
            }
            let straightHist = engine.computeHistogram(from: straightOut)
            try check(!straightHist.shadowClipped, "Straighten 12° must not trigger false shadowClipped warning")

            let nearPeakWhite = try engine.render(source: makeSolidTex(4.8, 4.8, 4.8), params: EditParameters(), lut: nil)
            let peakHist = engine.computeHistogram(from: nearPeakWhite)
            try check(peakHist.luma[127] > 0.99, "Equal-width 128-bin histogram places near-white highlights into top bin 127 (got \(peakHist.luma[127]))")

            // Spike-resistant histogram normalization: 80% pure black silhouette + 20% mid-gray must keep midtones legible!
            let silDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 128, height: 128, mipmapped: false)
            silDesc.usage = [.shaderRead]
            let silTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: silDesc))
            var silBytes = [UInt16](repeating: 0, count: 128 * 128 * 4)
            let mid16 = HalfFloat.toBits(0.22)
            for y in 0..<128 {
                let v = (y < 26) ? mid16 : UInt16(0) // 20% midtone sky, 80% black silhouette
                for x in 0..<128 {
                    let i = (y * 128 + x) * 4
                    silBytes[i] = v; silBytes[i + 1] = v; silBytes[i + 2] = v; silBytes[i + 3] = oneF16
                }
            }
            silTex.replace(region: MTLRegionMake2D(0, 0, 128, 128), mipmapLevel: 0, withBytes: silBytes, bytesPerRow: 128 * 8)
            let silRendered = try engine.render(source: silTex, params: EditParameters(), lut: nil)
            let silHist = engine.computeHistogram(from: silRendered)
            let silInteriorMax = silHist.luma[8..<120].max() ?? 0
            try check(silHist.luma[0] > 0.99 && silInteriorMax > 0.85,
                      "Histogram excludes edge silhouette spikes so midtones stay clearly readable (bin0=\(silHist.luma[0]), interiorMax=\(silInteriorMax))")

            let customA = LUT3D(title: "Custom LUT", size: 2, data: [
                SIMD4(0,0,0,1), SIMD4(1,0,0,1), SIMD4(0,1,0,1), SIMD4(1,1,0,1),
                SIMD4(0,0,1,1), SIMD4(1,0,1,1), SIMD4(0,1,1,1), SIMD4(1,1,1,1)
            ])
            let customB = LUT3D(title: "Custom LUT", size: 2, data: [
                SIMD4(0.2,0,0,1), SIMD4(1,0,0,1), SIMD4(0.2,0.5,0,1), SIMD4(1,0.5,0,1),
                SIMD4(0.2,0,0.5,1), SIMD4(1,0,0.5,1), SIMD4(0.2,0.5,0.5,1), SIMD4(1,0.5,0.5,1)
            ])
            var lutCacheParams = EditParameters()
            lutCacheParams.filmLUT.intensity = 1.0
            let outCustomA = try sampleCenter(try engine.render(source: grayTex, params: lutCacheParams, lut: customA))
            let outCustomB = try sampleCenter(try engine.render(source: grayTex, params: lutCacheParams, lut: customB))
            try check(abs(outCustomA.1 - outCustomB.1) > 0.05, "UUID-keyed LUT cache distinguishes untitled custom LUTs (\(outCustomA) vs \(outCustomB))")

            // 8u. B&W Blind-Develop keeps 100% pure monochrome neutrality across bright dust, fibers & scratches
            var bwBlindParams = EditParameters()
            bwBlindParams.filmLUT.selectedPresetID = "ilfordHP5"
            let bwBlindRecipe = BlindDevelopRecipe(
                editionNumber: 7,
                seed: 0x5150C0DE,
                dustCount: 20,
                dustScale: 1.4,
                dustOpacity: 0.85,
                dustBrightRatio: 1.0,
                fiberCount: 4,
                fiberLengthScale: 1.6,
                fiberOpacity: 0.80,
                unevenStyle: 1,
                unevenStrength: 0.12,
                unevenFreq: 2.2,
                unevenAngle: 0.7,
                scratchCount: 2,
                scratchIntensity: 0.36,
                scratchHorizontal: false
            )
            let bwBlindOut = try engine.render(source: grayTex, params: bwBlindParams, lut: bwStockLUT, blindRecipe: bwBlindRecipe)
            var bwBlindPx = [UInt16](repeating: 0, count: w * h * 4)
            bwBlindOut.getBytes(&bwBlindPx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w * 1, h), mipmapLevel: 0)
            for i in stride(from: 0, to: bwBlindPx.count, by: 4) {
                let r = HalfFloat.toFloat(bwBlindPx[i])
                let g = HalfFloat.toFloat(bwBlindPx[i + 1])
                let b = HalfFloat.toFloat(bwBlindPx[i + 2])
                try check(abs(r - g) < 1e-3 && abs(g - b) < 1e-3,
                          "B&W blind develop must stay pure monochrome on bright dust/scratches (\(r), \(g), \(b))")
            }

            // 8v. Physical Film Scratches & Micro-Scratches: visibility, zero NaN/AABB-flood, force non-uniformity & B&W purity
            let scratchBaseOut = try engine.render(source: grayTex, params: EditParameters(), lut: nil)
            var scratchBasePx = [UInt16](repeating: 0, count: w * h * 4)
            scratchBaseOut.getBytes(&scratchBasePx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            let baseLum0 = 0.2126 * HalfFloat.toFloat(scratchBasePx[0])
                         + 0.7152 * HalfFloat.toFloat(scratchBasePx[1])
                         + 0.0722 * HalfFloat.toFloat(scratchBasePx[2])

            var visibleScratchSeeds = 0
            var nonUniformSeeds = 0
            for sIdx in 0..<16 {
                let sSeed = UInt32(0x13572468 &+ UInt32(sIdx) &* 0x9E3779B9) | 1
                let sRecipe = BlindDevelopRecipe(
                    editionNumber: sIdx + 1,
                    seed: sSeed,
                    scratchCount: 2 + (sIdx % 2),
                    scratchIntensity: 0.72,
                    scratchHorizontal: (sIdx % 3 != 0)
                )
                let sOut = try engine.render(source: grayTex, params: EditParameters(), lut: nil, blindRecipe: sRecipe)
                var sPx = [UInt16](repeating: 0, count: w * h * 4)
                sOut.getBytes(&sPx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)

                var touchedCount = 0
                var activeSum: Float = 0
                var activeCount = 0
                var peakDelta: Float = 0
                for p in stride(from: 0, to: sPx.count, by: 4) {
                    let r = HalfFloat.toFloat(sPx[p])
                    let g = HalfFloat.toFloat(sPx[p + 1])
                    let b = HalfFloat.toFloat(sPx[p + 2])
                    try check(r.isFinite && g.isFinite && b.isFinite, "Scratch pixel must be finite (seed=\(sSeed))")
                    let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    let d = abs(lum - baseLum0)
                    if d > 0.005 {
                        touchedCount += 1
                    }
                    if d > 0.015 {
                        activeSum += d
                        activeCount += 1
                    }
                    if d > peakDelta {
                        peakDelta = d
                    }
                }
                let touchedRatio = Float(touchedCount) / Float(w * h)
                try check(touchedRatio < 0.035,
                          "Scratch AABB must never flood bounding box (seed=\(sSeed), ratio=\(touchedRatio))")
                if peakDelta > 0.06 && touchedCount >= 8 {
                    visibleScratchSeeds += 1
                }
                if activeCount >= 6 {
                    let meanActive = activeSum / Float(activeCount)
                    if peakDelta > meanActive * 1.65 {
                        nonUniformSeeds += 1
                    }
                }

                if sIdx < 4 {
                    let bwOut = try engine.render(source: grayTex, params: bwBlindParams, lut: bwStockLUT, blindRecipe: sRecipe)
                    var bwPx = [UInt16](repeating: 0, count: w * h * 4)
                    bwOut.getBytes(&bwPx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                    for p in stride(from: 0, to: bwPx.count, by: 16) {
                        let r = HalfFloat.toFloat(bwPx[p])
                        let g = HalfFloat.toFloat(bwPx[p + 1])
                        let b = HalfFloat.toFloat(bwPx[p + 2])
                        try check(abs(r - g) < 1e-3 && abs(g - b) < 1e-3,
                                  "B&W physical scratch must stay strictly monochrome (\(r), \(g), \(b))")
                    }
                }
            }
            try check(visibleScratchSeeds >= 14,
                      "At least 14/16 multi-scratch seeds must render perceptibly at preview scale (got \(visibleScratchSeeds)/16)")
            try check(nonUniformSeeds >= 13,
                      "Physical scratches must exhibit uneven pressure variation rather than flat uniform intensity (got \(nonUniformSeeds)/16)")

            // 8w. Process-aware Highlight Latitude Shoulder:
            //     Color/B&W negatives retain multi-stop highlight gradation (+3.0 vs +4.5 EV) while keeping diffuse white
            //     (0.90 linear) crisp; slide retains punchier highlights; lutIntensity=0 is continuous with Original RAW.
            let portraLUT = catalog.loadLUT(for: "portra400")
            let velviaLUT = catalog.loadLUT(for: "velvia50")
            let hp5LUT = catalog.loadLUT(for: "ilfordHP5")
            var portraParams = EditParameters(); portraParams.filmLUT.selectedPresetID = "portra400"
            var velviaParams = EditParameters(); velviaParams.filmLUT.selectedPresetID = "velvia50"
            var hp5Params = EditParameters(); hp5Params.filmLUT.selectedPresetID = "ilfordHP5"

            let pWhite090 = try sampleCenter(try engine.render(source: makeSolidTex(0.90, 0.90, 0.90), params: portraParams, lut: portraLUT))
            let pEv30 = try sampleCenter(try engine.render(source: makeSolidTex(1.44, 1.44, 1.44), params: portraParams, lut: portraLUT))
            let pEv45 = try sampleCenter(try engine.render(source: makeSolidTex(4.07, 4.07, 4.07), params: portraParams, lut: portraLUT))
            let pLum090 = 0.2126 * pWhite090.0 + 0.7152 * pWhite090.1 + 0.0722 * pWhite090.2
            let pLum30 = 0.2126 * pEv30.0 + 0.7152 * pEv30.1 + 0.0722 * pEv30.2
            let pLum45 = 0.2126 * pEv45.0 + 0.7152 * pEv45.1 + 0.0722 * pEv45.2
            try check(pLum090 > 0.85, "Portra 400 keeps 0.90 linear diffuse white luminous & airy (\(pLum090))")
            try check(pLum45 > pLum30 + 0.015, "Portra 400 retains multi-stop negative highlight latitude (+3.0 EV \(pLum30) -> +4.5 EV \(pLum45))")

            let pEv25 = try sampleCenter(try engine.render(source: makeSolidTex(1.02, 1.02, 1.02), params: portraParams, lut: portraLUT))
            let vEv25 = try sampleCenter(try engine.render(source: makeSolidTex(1.02, 1.02, 1.02), params: velviaParams, lut: velviaLUT))
            let pLum25 = 0.2126 * pEv25.0 + 0.7152 * pEv25.1 + 0.0722 * pEv25.2
            let vLum25 = 0.2126 * vEv25.0 + 0.7152 * vEv25.1 + 0.0722 * vEv25.2
            try check(vLum25 > pLum25 + 0.01, "Slide (Velvia 50) keeps punchier highlight roll-off than color negative (Portra 400) at +2.5 EV (\(vLum25) vs \(pLum25))")

            let hp5Ev25 = try sampleCenter(try engine.render(source: makeSolidTex(1.02, 1.02, 1.02), params: hp5Params, lut: hp5LUT)).0
            let hp5Ev35 = try sampleCenter(try engine.render(source: makeSolidTex(2.04, 2.04, 2.04), params: hp5Params, lut: hp5LUT)).0
            try check(hp5Ev25 < 0.985 && hp5Ev35 > hp5Ev25 + 0.01,
                      "B&W negative (HP5) avoids +2.5 EV hard clip and preserves +3.5 EV gradation (\(hp5Ev25) -> \(hp5Ev35))")

            var zeroIntPortra = portraParams; zeroIntPortra.filmLUT.intensity = 0.0
            let orig144 = try sampleCenter(try engine.render(source: makeSolidTex(1.44, 1.44, 1.44), params: EditParameters(), lut: nil)).0
            let zeroPortra144 = try sampleCenter(try engine.render(source: makeSolidTex(1.44, 1.44, 1.44), params: zeroIntPortra, lut: portraLUT)).0
            try check(abs(orig144 - zeroPortra144) < 1e-3,
                      "Film shoulder blends smoothly to Original RAW at lutIntensity=0 (\(orig144) vs \(zeroPortra144))")

            // 8x. HDR Energy-Aware Halation & Alpha=1.0 Invariant:
            //     16.0 > 4.0 > 1.0 peak spots radiate strictly increasing red-dominated halation rings,
            //     and combined optical post-passes preserve exact alpha = 1.0 on dstTexture.
            func measureSpotHalo(peakLinear: Float, withOptics: Bool = false) throws -> (dR: Float, dG: Float, dB: Float, alpha: Float) {
                let sw = 256, sh = 256
                let sd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: sw, height: sh, mipmapped: false)
                sd.usage = [.shaderRead]
                let st = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: sd))
                var bytes = [UInt16](repeating: 0, count: sw * sh * 4)
                let bg16 = HalfFloat.toBits(0.02)
                let pk16 = HalfFloat.toBits(peakLinear)
                for y in 0..<sh {
                    for x in 0..<sw {
                        let dx = x - sw / 2, dy = y - sh / 2
                        let v = (dx * dx + dy * dy <= 36) ? pk16 : bg16 // radius 6px bright lamp
                        let i = (y * sw + x) * 4
                        bytes[i] = v; bytes[i + 1] = v; bytes[i + 2] = v; bytes[i + 3] = oneF16
                    }
                }
                bytes.withUnsafeBytes { ptr in
                    st.replace(region: MTLRegionMake2D(0, 0, sw, sh), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: sw * 8)
                }
                var hp = EditParameters()
                hp.halation = HalationSettings(mode: .halation, intensity: 0.65, threshold: 0.80, radius: 1.5)
                if withOptics {
                    hp.silverDiffusion = 0.35
                    hp.scannerTone = 0.25
                    hp.mist = 0.20
                }
                let out = try engine.render(source: st, params: hp, lut: nil)
                var row = [UInt16](repeating: 0, count: sw * 4)
                out.getBytes(&row, bytesPerRow: sw * 8, from: MTLRegionMake2D(0, sh / 2, sw, 1), mipmapLevel: 0)
                let bgIdx = 4 * 4 // far dark background
                let bgR = HalfFloat.toFloat(row[bgIdx])
                let bgG = HalfFloat.toFloat(row[bgIdx + 1])
                let bgB = HalfFloat.toFloat(row[bgIdx + 2])
                let idx = (sw / 2 + 16) * 4 // 10px outside the lamp edge
                return (
                    HalfFloat.toFloat(row[idx]) - bgR,
                    HalfFloat.toFloat(row[idx + 1]) - bgG,
                    HalfFloat.toFloat(row[idx + 2]) - bgB,
                    HalfFloat.toFloat(row[idx + 3])
                )
            }
            let h1 = try measureSpotHalo(peakLinear: 1.0)
            let h4 = try measureSpotHalo(peakLinear: 4.0)
            let h16 = try measureSpotHalo(peakLinear: 16.0)
            let hOptics = try measureSpotHalo(peakLinear: 16.0, withOptics: true)
            try check(h4.dR > h1.dR * 3.0 && h16.dR > h4.dR * 1.8,
                      "Halation scales strictly with pre-shoulder HDR energy (1x=\(h1.dR) < 4x=\(h4.dR) < 16x=\(h16.dR))")
            try check(h16.dR > h16.dG * 2.5 && h16.dG > h16.dB * 4.0,
                      "Halation ring is physically red-orange dominated (dR=\(h16.dR), dG=\(h16.dG), dB=\(h16.dB))")
            try check(abs(hOptics.alpha - 1.0) < 1e-3 && hOptics.dR > h1.dR * 4.0,
                      "Combined desharpen+clarity+mist+halation preserves HDR energy & alpha == 1.0 (dR=\(hOptics.dR), a=\(hOptics.alpha))")

            // 8y. Process-Aware Blind-Develop Defect Polarity:
            //     Negatives (Portra/HP5) -> bright white dust/fibers & predominantly dark emulsion scratches;
            //     Slides (Velvia) -> dark dust/fibers & predominantly bright scratches.
            let midBlank = makeSolidTex(0.22, 0.22, 0.22)
            let dustFiberRecipe = BlindDevelopRecipe(
                editionNumber: 1,
                seed: 0x2468ACE1,
                dustCount: 24,
                dustScale: 1.5,
                dustOpacity: 0.85,
                dustBrightRatio: 0.50,
                fiberCount: 4,
                fiberLengthScale: 1.8,
                fiberOpacity: 0.85
            )
            func signedDeltaStats(params p: EditParameters, lut l: LUT3D?, recipe r: BlindDevelopRecipe) throws -> (meanDelta: Float, brightPx: Int, darkPx: Int) {
                let baseTex = try engine.render(source: midBlank, params: p, lut: l)
                let blindTex = try engine.render(source: midBlank, params: p, lut: l, blindRecipe: r)
                var bPx = [UInt16](repeating: 0, count: w * h * 4)
                var dPx = [UInt16](repeating: 0, count: w * h * 4)
                baseTex.getBytes(&bPx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                blindTex.getBytes(&dPx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                var sum: Float = 0
                var bright = 0, dark = 0
                for i in stride(from: 0, to: bPx.count, by: 4) {
                    let bL = 0.2126 * HalfFloat.toFloat(bPx[i]) + 0.7152 * HalfFloat.toFloat(bPx[i + 1]) + 0.0722 * HalfFloat.toFloat(bPx[i + 2])
                    let dL = 0.2126 * HalfFloat.toFloat(dPx[i]) + 0.7152 * HalfFloat.toFloat(dPx[i + 1]) + 0.0722 * HalfFloat.toFloat(dPx[i + 2])
                    let diff = dL - bL
                    sum += diff
                    if diff > 0.02 { bright += 1 }
                    else if diff < -0.02 { dark += 1 }
                }
                return (sum / Float(w * h), bright, dark)
            }
            let dfPortra = try signedDeltaStats(params: portraParams, lut: portraLUT, recipe: dustFiberRecipe)
            let dfHP5 = try signedDeltaStats(params: hp5Params, lut: hp5LUT, recipe: dustFiberRecipe)
            let dfVelvia = try signedDeltaStats(params: velviaParams, lut: velviaLUT, recipe: dustFiberRecipe)
            try check(dfPortra.brightPx > dfPortra.darkPx * 3 && dfHP5.brightPx > dfHP5.darkPx * 3,
                      "Negatives render dust & fibers predominantly bright (Portra \(dfPortra.brightPx):\(dfPortra.darkPx), HP5 \(dfHP5.brightPx):\(dfHP5.darkPx))")
            try check(dfVelvia.darkPx > dfVelvia.brightPx * 3,
                      "Slide (Velvia) renders dust & fibers predominantly dark (\(dfVelvia.darkPx):\(dfVelvia.brightPx))")

            var negScratchDark = 0, negScratchBright = 0
            var bwScratchDark = 0, bwScratchBright = 0
            var slideScratchDark = 0, slideScratchBright = 0
            for k in 0..<12 {
                let r = BlindDevelopRecipe(
                    editionNumber: k + 1,
                    seed: UInt32(0x31415927 &+ UInt32(k) &* 0x9E3779B9) | 1,
                    scratchCount: 3,
                    scratchIntensity: 0.80,
                    scratchHorizontal: true
                )
                let pSt = try signedDeltaStats(params: portraParams, lut: portraLUT, recipe: r)
                let bSt = try signedDeltaStats(params: hp5Params, lut: hp5LUT, recipe: r)
                let vSt = try signedDeltaStats(params: velviaParams, lut: velviaLUT, recipe: r)
                negScratchDark += pSt.darkPx; negScratchBright += pSt.brightPx
                bwScratchDark += bSt.darkPx; bwScratchBright += bSt.brightPx
                slideScratchDark += vSt.darkPx; slideScratchBright += vSt.brightPx
            }
            try check(negScratchDark > negScratchBright && bwScratchDark > bwScratchBright,
                      "Negatives render emulsion scratches predominantly dark (Portra \(negScratchDark):\(negScratchBright), HP5 \(bwScratchDark):\(bwScratchBright))")
            try check(slideScratchBright > slideScratchDark,
                      "Slide renders positive scratches predominantly bright (Velvia \(slideScratchBright):\(slideScratchDark))")

            // 8y-2. ECN-2 Edge Remjet Residue: strictly localized to outer margin (leaves frame center 100% untouched)
            let cineLUT = catalog.loadLUT(for: "kodakVision3_500T")
            var cineParams = EditParameters()
            cineParams.filmLUT.selectedPresetID = "kodakVision3_500T"
            let darkCineFrame = makeSolidTex(0.06, 0.06, 0.06)
            let remjetOnly = BlindDevelopRecipe(
                editionNumber: 1,
                seed: 0x52190001,
                remjetStrength: 0.42,
                remjetEdge: 2, // top edge
                remjetSpan: 0.45
            )
            let cineBaseTex = try engine.render(source: darkCineFrame, params: cineParams, lut: cineLUT)
            let cineRemjetTex = try engine.render(source: darkCineFrame, params: cineParams, lut: cineLUT, blindRecipe: remjetOnly)
            var cbPx = [UInt16](repeating: 0, count: w * h * 4)
            var crPx = [UInt16](repeating: 0, count: w * h * 4)
            cineBaseTex.getBytes(&cbPx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            cineRemjetTex.getBytes(&crPx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            var topEdgeMaxDiff: Float = 0
            var centerMaxDiff: Float = 0
            for y in 0..<h {
                for x in 0..<w {
                    let i = (y * w + x) * 4
                    let d = abs(HalfFloat.toFloat(crPx[i]) - HalfFloat.toFloat(cbPx[i]))
                    if y < 5 { topEdgeMaxDiff = max(topEdgeMaxDiff, d) }
                    if y >= h / 4 && y <= (3 * h) / 4 { centerMaxDiff = max(centerMaxDiff, d) }
                }
            }
            try check(topEdgeMaxDiff > 0.015 && topEdgeMaxDiff < 0.40,
                      "ECN-2 edge remjet residue must render subtly along chosen outer edge (maxDiff=\(topEdgeMaxDiff))")
            try check(centerMaxDiff < 1e-4,
                      "ECN-2 edge remjet residue must leave frame center completely untouched (centerDiff=\(centerMaxDiff))")

            // 8z. Film Pipeline Calibration Regressions:
            //     (1) Finite-white shoulder & luma-driven bright saturated color protection;
            //     (2) 70-stock 18% middle-gray exposure normalization (including Agfa APX 100 & Rollei Retro 80s);
            //     (3) Soft 2-tap dye-cloud chroma grain (anti-aliased Selwyn parity & softer acutance than silver luma);
            //     (4) Scanner base+fog shadow grain floor + perceptual-flat mode when crowdedEmulsions=false;
            //     (5) Linear-energy halation point-lamp vs broad-window differentiation;
            //     (6) Midtone-weighted uneven development protecting paper white.
            let pFiniteWhite = try sampleCenter(try engine.render(source: makeSolidTex(6.6, 6.6, 6.6), params: portraParams, lut: portraLUT))
            let pLumFinite = 0.2126 * pFiniteWhite.0 + 0.7152 * pFiniteWhite.1 + 0.0722 * pFiniteWhite.2
            try check(pLumFinite > 0.996, "Finite-white shoulder reaches paper white at HDR ceiling (\(pLumFinite))")

            let ektarLUT = try XCTUnwrapCompat(catalog.loadLUT(for: "ektar100"))
            var ektar100Params = EditParameters()
            ektar100Params.filmLUT.selectedPresetID = "ektar100"
            ektar100Params.filmLUT.intensity = 1.0
            let satYellowOut = try sampleCenter(try engine.render(source: makeSolidTex(0.95, 0.80, 0.05), params: ektar100Params, lut: ektarLUT))
            let satSkyOut = try sampleCenter(try engine.render(source: makeSolidTex(0.05, 0.35, 0.85), params: ektar100Params, lut: ektarLUT))
            try check(satYellowOut.0 > 0.75 && satYellowOut.1 > 0.74,
                      "Filmic H&D curve keeps bright saturated yellow luminous without dulling (\(satYellowOut))")
            try check(satSkyOut.2 > 0.80,
                      "Luma-driven shoulder preserves bright sky blue without maxRGB darkening (\(satSkyOut))")

            // 8aa. Saturated Sunset Highlight Ray Strict Monotonicity (prevents luminance-reversal halo rings)
            //      Sweep a saturated sunset-orange ray t * (1.0, 0.62, 0.18) across t = 0.70..2.20 on
            //      Original RAW, Color Negative (Portra 400), and Slide (Velvia 50) in a single GPU ramp texture.
            let rampW = 31
            let rampH = 4
            let rampDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: rampW, height: rampH, mipmapped: false)
            rampDesc.usage = [.shaderRead]
            let sunsetRampTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: rampDesc))
            var rampBytes = [UInt16](repeating: 0, count: rampW * rampH * 4)
            for ry in 0..<rampH {
                for rx in 0..<rampW {
                    let t = 0.70 + Float(rx) * 0.05 // 0.70 .. 2.20
                    let idx = (ry * rampW + rx) * 4
                    rampBytes[idx]     = HalfFloat.toBits(t * 1.00)
                    rampBytes[idx + 1] = HalfFloat.toBits(t * 0.62)
                    rampBytes[idx + 2] = HalfFloat.toBits(t * 0.18)
                    rampBytes[idx + 3] = oneF16
                }
            }
            sunsetRampTex.replace(region: MTLRegionMake2D(0, 0, rampW, rampH), mipmapLevel: 0, withBytes: rampBytes, bytesPerRow: rampW * 8)

            let sunsetCases: [(String, EditParameters, LUT3D?)] = [
                ("Original RAW", EditParameters(), nil),
                ("Portra 400", portraParams, portraLUT),
                ("Velvia 50", velviaParams, velviaLUT)
            ]
            for (label, sParams, sLUT) in sunsetCases {
                let rendered = try engine.render(source: sunsetRampTex, params: sParams, lut: sLUT)
                var outPx = [UInt16](repeating: 0, count: rampW * rampH * 4)
                rendered.getBytes(&outPx, bytesPerRow: rampW * 8, from: MTLRegionMake2D(0, 0, rampW, rampH), mipmapLevel: 0)
                let midRow = rampH / 2
                var prevLum: Float = -1
                var prevR: Float = -1
                for rx in 0..<rampW {
                    let idx = (midRow * rampW + rx) * 4
                    let r = HalfFloat.toFloat(outPx[idx])
                    let g = HalfFloat.toFloat(outPx[idx + 1])
                    let b = HalfFloat.toFloat(outPx[idx + 2])
                    let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    if rx > 0 {
                        let tVal = 0.70 + Float(rx) * 0.05
                        try check(lum >= prevLum - 1e-4,
                                  "\(label) sunset highlight ray must be strictly monotonic without reversal ring at t=\(tVal) (prev=\(prevLum), cur=\(lum))")
                        if label == "Original RAW" {
                            try check(r >= prevR - 1e-4,
                                      "Original RAW sunset red channel must be monotonic at t=\(tVal) (prev=\(prevR), cur=\(r))")
                        }
                    }
                    prevLum = lum
                    prevR = r
                }
            }

            // 8ab. Real-world varying-chroma sunset sky profile (measured from Nikon Z7 II _LXL0956.NEF):
            //      As the sky approaches the sun/horizon, R climbs past 1.0 while G/R drops (higher chroma).
            //      Per-channel D-logE must keep horizon brightness higher than the mid-sky without maxRGB halo dip!
            let skySamples: [(Float, Float, Float)] = [
                (0.769, 0.676, 0.556),
                (0.888, 0.762, 0.593),
                (1.018, 0.853, 0.620), // where maxRGB scaling created a false bright halo ring!
                (1.188, 0.959, 0.648),
                (1.386, 1.064, 0.654),
                (1.577, 1.138, 0.617)
            ]
            var prevSkyLum: Float = -1
            for (sIdx, (sr, sg, sb)) in skySamples.enumerated() {
                let sOut = try sampleCenter(try engine.render(source: makeSolidTex(sr, sg, sb), params: EditParameters(), lut: nil))
                let sLum = 0.2126 * sOut.0 + 0.7152 * sOut.1 + 0.0722 * sOut.2
                if sIdx > 0 {
                    try check(sLum >= prevSkyLum - 1e-3,
                              "Real sunset varying-chroma sky must increase monotonically toward sun without bright halo ring (step \(sIdx): \(prevSkyLum) -> \(sLum))")
                }
                prevSkyLum = sLum
            }

            for st in CuratedFilmCatalog.allStocks {
                var sp = EditParameters()
                sp.filmLUT.selectedPresetID = st.id
                let stLUT = catalog.loadLUT(for: st.id)
                let gOut = try sampleCenter(try engine.render(source: grayTex, params: sp, lut: stLUT))
                let gLum = 0.2126 * gOut.0 + 0.7152 * gOut.1 + 0.0722 * gOut.2
                let evShift = log2(max(srgbToLin(gLum), 1e-4) / 0.18)
                try check(abs(evShift) < 0.28,
                          "Stock \(st.id) middle-gray EV shift must stay anchored within +-0.28 EV (got \(evShift) EV, luma=\(gLum))")
                if st.id == "agfaAPX100" {
                    try check(abs(evShift) < 0.14, "Agfa APX 100 middle-gray anchored within +-0.14 EV (got \(evShift) EV)")
                }
                let wOut = try sampleCenter(try engine.render(source: paperWhiteTex, params: sp, lut: stLUT))
                let wLum = 0.2126 * wOut.0 + 0.7152 * wOut.1 + 0.0722 * wOut.2
                try check(wLum > 0.94, "Stock \(st.id) keeps paper white crisp > 0.94 (got \(wLum))")
            }

            // Dye-cloud chroma grain anti-aliasing & softness vs luma silver crystals
            var chromaGrainP = EditParameters()
            chromaGrainP.grain = FilmGrainSettings(profile: .medium400, intensity: 0.50, size: 1.15, roughness: 0.65, chromaAmount: 0.80)
            let cg4k = readPatch(try engine.render(source: bigGray, params: chromaGrainP, lut: nil, grainSeed: 4242), x: 1792, y: 1100, size: 512)
            let cg2k = readPatch(try engine.render(source: smallGray, params: chromaGrainP, lut: nil, grainSeed: 4242), x: 896, y: 550, size: 256)
            func chromaStats(_ px: [UInt16], side: Int) -> (stdRB: Float, relAcutRB: Float, relAcutY: Float) {
                let n = side * side
                var sumRB: Float = 0, sumY: Float = 0
                for i in 0..<n {
                    let r = HalfFloat.toFloat(px[i * 4])
                    let g = HalfFloat.toFloat(px[i * 4 + 1])
                    let b = HalfFloat.toFloat(px[i * 4 + 2])
                    sumRB += (r - b)
                    sumY += (0.2126 * r + 0.7152 * g + 0.0722 * b)
                }
                let meanRB = sumRB / Float(n)
                let meanY = sumY / Float(n)
                var varRB: Float = 0, varY: Float = 0, diffRB: Float = 0, diffY: Float = 0
                var dCount = 0
                for y in 0..<side {
                    for x in 0..<side {
                        let i = (y * side + x) * 4
                        let r = HalfFloat.toFloat(px[i])
                        let g = HalfFloat.toFloat(px[i + 1])
                        let b = HalfFloat.toFloat(px[i + 2])
                        let rb = r - b
                        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                        varRB += (rb - meanRB) * (rb - meanRB)
                        varY += (lum - meanY) * (lum - meanY)
                        if x + 1 < side {
                            let j = i + 4
                            let r2 = HalfFloat.toFloat(px[j])
                            let g2 = HalfFloat.toFloat(px[j + 1])
                            let b2 = HalfFloat.toFloat(px[j + 2])
                            let drb = (r2 - b2) - rb
                            let dy = (0.2126 * r2 + 0.7152 * g2 + 0.0722 * b2) - lum
                            diffRB += drb * drb
                            diffY += dy * dy
                            dCount += 1
                        }
                    }
                }
                let sRB = sqrt(varRB / Float(n))
                let sY = sqrt(varY / Float(n))
                let aRB = sqrt(diffRB / Float(max(1, dCount))) / max(sRB, 1e-6)
                let aY = sqrt(diffY / Float(max(1, dCount))) / max(sY, 1e-6)
                return (sRB, aRB, aY)
            }
            var cg4kBox = [UInt16](repeating: 0, count: 256 * 256 * 4)
            for y in 0..<256 {
                for x in 0..<256 {
                    for ch in 0..<3 {
                        var acc: Float = 0
                        for dy in 0..<2 { for dx in 0..<2 {
                            acc += HalfFloat.toFloat(cg4k[((y * 2 + dy) * 512 + x * 2 + dx) * 4 + ch])
                        } }
                        cg4kBox[(y * 256 + x) * 4 + ch] = HalfFloat.toBits(acc * 0.25)
                    }
                    cg4kBox[(y * 256 + x) * 4 + 3] = oneF16
                }
            }
            let cs4k = chromaStats(cg4k, side: 512)
            let cs2k = chromaStats(cg2k, side: 256)
            let csBox = chromaStats(cg4kBox, side: 256)
            let chromaSelwynRatio = cs2k.stdRB / max(csBox.stdRB, 1e-6)
            try check(chromaSelwynRatio > 0.78 && chromaSelwynRatio < 1.25,
                      "2-tap dye-cloud chroma grain matches 4096->2048 downsampled chroma std without aliasing (ratio=\(chromaSelwynRatio))")
            try check(cs4k.relAcutRB < cs4k.relAcutY * 0.72,
                      "Dye-cloud chroma grain is spatially softer than silver-crystal luma grain (chromaAcut=\(cs4k.relAcutRB) vs lumaAcut=\(cs4k.relAcutY))")

            // Shadow base+fog grain floor (default) & scanner-flat mode (enableCrowdedEmulsions = false)
            let stdPureBlack = try grainStd(atLinear: 0.0)
            try check(stdShadow > 0.0045 && stdPureBlack < 0.0005,
                      "Dark shadows retain perceptible film-scan grain (\(stdShadow)) while pure black stays clean (\(stdPureBlack))")
            let flatPhysics = GrainPhysicsOptions(enableMultiLayerNPS: true, enableCrowdedEmulsions: false, enableEmulsionMTF: true, enableExposureCoupling: true)
            let flatShadow = try patchStats(readPatch(try engine.render(source: makeGrainFrame(0.02, width: 4096, height: 512), params: grainParams, lut: nil, grainPhysics: flatPhysics), x: 1792, y: 0, size: 512), nanLabel: "Flat shadow NaN").stdR
            let flatMid = try patchStats(readPatch(try engine.render(source: makeGrainFrame(0.18, width: 4096, height: 512), params: grainParams, lut: nil, grainPhysics: flatPhysics), x: 1792, y: 0, size: 512), nanLabel: "Flat mid NaN").stdR
            try check(flatShadow > flatMid * 0.80 && flatShadow < flatMid * 1.20,
                      "Scanner-flat grain mode keeps uniform perceptual sigma across shadows & midtones (\(flatShadow) vs \(flatMid))")

            // Linear-energy halation: compact 12x point lamp radiates distinctly stronger halo than wide 3x window
            let hw = 512, hh = 256
            let hDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: hw, height: hh, mipmapped: false)
            hDesc.usage = [.shaderRead]
            let hScene = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: hDesc))
            var hBytes = [UInt16](repeating: 0, count: hw * hh * 4)
            let bgH16 = HalfFloat.toBits(0.03)
            let lampH16 = HalfFloat.toBits(12.0)
            let winH16 = HalfFloat.toBits(3.0)
            for y in 0..<hh {
                for x in 0..<hw {
                    let dx = x - 110, dy = y - 128
                    let v: UInt16
                    if dx * dx + dy * dy <= 25 {
                        v = lampH16 // compact r=5px 12x lamp
                    } else if x >= 300 && x <= 400 && y >= 78 && y <= 178 {
                        v = winH16  // broad 100x100px 3x window
                    } else {
                        v = bgH16
                    }
                    let i = (y * hw + x) * 4
                    hBytes[i] = v; hBytes[i + 1] = v; hBytes[i + 2] = v; hBytes[i + 3] = oneF16
                }
            }
            hBytes.withUnsafeBytes { ptr in
                hScene.replace(region: MTLRegionMake2D(0, 0, hw, hh), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: hw * 8)
            }
            var hTestP = EditParameters()
            hTestP.halation = HalationSettings(mode: .halation, intensity: 0.55, threshold: 0.80, radius: 1.5)
            let hOutTex = try engine.render(source: hScene, params: hTestP, lut: nil)
            var hOutRow = [UInt16](repeating: 0, count: hw * 4)
            hOutTex.getBytes(&hOutRow, bytesPerRow: hw * 8, from: MTLRegionMake2D(0, 128, hw, 1), mipmapLevel: 0)
            let hBgR = HalfFloat.toFloat(hOutRow[8 * 4])
            let lampHaloDeltaR = HalfFloat.toFloat(hOutRow[(110 + 11) * 4]) - hBgR
            let winHaloDeltaR = HalfFloat.toFloat(hOutRow[(400 + 6) * 4]) - hBgR
            try check(lampHaloDeltaR > winHaloDeltaR * 1.40,
                      "Linear-energy halation gives 12x compact lamp distinctly stronger halo than 3x window (lamp=\(lampHaloDeltaR) vs win=\(winHaloDeltaR))")

            // Midtone-weighted uneven development protects paper white while modulating midtones
            for uStyle in 0...2 {
                let uRecipe = BlindDevelopRecipe(
                    editionNumber: 1,
                    seed: 0x13579BDF,
                    unevenStyle: uStyle,
                    unevenStrength: 0.16,
                    unevenFreq: 2.6,
                    unevenAngle: 0.8
                )
                let wBase = try sampleCenter(try engine.render(source: paperWhiteTex, params: EditParameters(), lut: nil)).0
                let wUneven = try engine.render(source: paperWhiteTex, params: EditParameters(), lut: nil, blindRecipe: uRecipe)
                var wuPx = [UInt16](repeating: 0, count: w * h * 4)
                wUneven.getBytes(&wuPx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                var minWhite: Float = 2.0
                for i in stride(from: 0, to: wuPx.count, by: 4) {
                    minWhite = min(minWhite, HalfFloat.toFloat(wuPx[i]))
                }
                try check(minWhite > wBase - 0.015,
                          "Uneven development style \(uStyle) protects paper white from greying (base=\(wBase), min=\(minWhite))")

                let gUneven = try engine.render(source: grayTex, params: EditParameters(), lut: nil, blindRecipe: uRecipe)
                var guPx = [UInt16](repeating: 0, count: w * h * 4)
                gUneven.getBytes(&guPx, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                var minG: Float = 2.0, maxG: Float = -1.0
                for i in stride(from: 0, to: guPx.count, by: 4) {
                    let v = HalfFloat.toFloat(guPx[i])
                    minG = min(minG, v); maxG = max(maxG, v)
                }
                try check(maxG - minG > 0.035,
                          "Uneven development style \(uStyle) retains organic midtone modulation (span=\(maxG - minG))")
            }

            print("[PASS] 8. GPU Color Pipeline (Shadows, Temp/Tint, Contrast, Split Toning, Fade, Vignette, Optics, Latitude, 70-Stock Calibration, Dye-Cloud Grain, Linear Halation, Process Polarity, Grain std=\(String(format: "%.3f", stdR)))")
        }

        // 9. RollStore Session Persistence & CatalogStore.removeRecords
        do {
            let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("blix_roll_test_\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmpDir) }

            let rollsURL = tmpDir.appendingPathComponent("rolls.json")
            let catURL = tmpDir.appendingPathComponent("catalog.json")
            let folderA = tmpDir.appendingPathComponent("Trip_A", isDirectory: true)
            try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)

            let rStore = RollStore(storeURL: rollsURL)
            let roll = rStore.upsertRoll(folderURL: folderA)
            rStore.renameRoll(id: roll.id, title: "2026 川西")

            let reloaded = RollStore(storeURL: rollsURL)
            try check(reloaded.rolls.count == 1 && reloaded.rolls[0].title == "2026 川西", "RollStore persists & reloads roll")
            try check(reloaded.activeRollID == roll.id, "RollStore persists activeRollID")
            reloaded.removeRoll(id: roll.id)
            try check(reloaded.rolls.isEmpty && reloaded.activeRollID == nil, "RollStore removeRoll clears activeRollID")

            let cStore = CatalogStore(storeURL: catURL)
            let sampleFile = folderA.appendingPathComponent("DSC_0001.NEF")
            cStore.update(url: sampleFile, flag: .rejected, rating: 1)
            try check(cStore.record(for: sampleFile).flag == .rejected, "CatalogStore stores flag")
            cStore.removeRecords(for: [sampleFile])
            try check(cStore.record(for: sampleFile).flag == .unflagged, "CatalogStore.removeRecords prunes deleted file")
            print("[PASS] 9. RollStore Session Persistence & CatalogStore.removeRecords")
        }

        // 10. JPEGExporter Conflict Resolution & File Size Limit
        do {
            let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("blix_export_test_\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmpDir) }

            let baseFile = tmpDir.appendingPathComponent("photo_blix.jpg")
            try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: baseFile)
            let overwriteURL = JPEGExporter.resolveDestinationURL(baseFile, policy: .overwrite)
            try check(overwriteURL == baseFile, "Overwrite keeps original URL")
            let suffixURL = JPEGExporter.resolveDestinationURL(baseFile, policy: .appendSuffix)
            try check(suffixURL.lastPathComponent == "photo_blix_1.jpg", "Append suffix produces _1: \(suffixURL.lastPathComponent)")

            // High-entropy noisy 512x512 CGImage to test size limit convergence
            let w = 512, h = 512
            var pixels = [UInt8](repeating: 0, count: w * h * 4)
            var rng: UInt64 = 0x123456789ABCDEF0
            for i in stride(from: 0, to: pixels.count, by: 4) {
                rng = rng &* 6364136223846793005 &+ 1
                pixels[i] = UInt8((rng >> 56) & 0xFF)
                pixels[i + 1] = UInt8((rng >> 48) & 0xFF)
                pixels[i + 2] = UInt8((rng >> 40) & 0xFF)
                pixels[i + 3] = 255
            }
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let cgImg = ctx.makeImage()!
            let limitedData = JPEGExporter.encodeJPEGData(cgImage: cgImg, baseProperties: [:], targetQuality: 0.95, maxFileSizeMB: 0.05)
            try check(limitedData != nil && limitedData!.count <= 52_000, "Max file size 0.05MB caps JPEG (got \(limitedData?.count ?? -1) bytes)")

            // 10b. Unified Single-Render Master-Print Export (1:1 crop + companion Lanczos downscale + EXIF dimension sync + Wide-Gamut Display P3)
            let engine = try RenderEngine()
            let exporter = JPEGExporter()
            let srcW = 600, srcH = 400
            let linDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: srcW, height: srcH, mipmapped: false)
            linDesc.usage = [.shaderRead]
            let wideGamutTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: linDesc))
            // Out-of-sRGB-gamut Display P3 emerald green in extendedLinearSRGB: (-0.18, 0.83, -0.063) -> pure P3 ~(0, 0.80, 0)
            let rP3 = HalfFloat.toBits(-0.18)
            let gP3 = HalfFloat.toBits(0.83)
            let bP3 = HalfFloat.toBits(-0.063)
            let aOne = HalfFloat.toBits(1.0)
            var wgBytes = [UInt16](repeating: 0, count: srcW * srcH * 4)
            for i in stride(from: 0, to: wgBytes.count, by: 4) {
                wgBytes[i] = rP3; wgBytes[i + 1] = gP3; wgBytes[i + 2] = bP3; wgBytes[i + 3] = aOne
            }
            wgBytes.withUnsafeBytes { ptr in
                wideGamutTex.replace(region: MTLRegionMake2D(0, 0, srcW, srcH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: srcW * 8)
            }

            var crop1x1Params = EditParameters()
            crop1x1Params.geometry = GeometrySettings(cropX: 1.0 / 6.0, cropY: 0.0, cropWidth: 2.0 / 3.0, cropHeight: 1.0, aspectRatio: .ratio1x1)
            let staleRawProps: [CFString: Any] = [
                kCGImagePropertyExifDictionary: [
                    kCGImagePropertyExifPixelXDimension: 8256,
                    kCGImagePropertyExifPixelYDimension: 5504
                ] as [CFString: Any]
            ]
            let p3PrimaryDest = tmpDir.appendingPathComponent("master_p3.jpg")
            let p3Spec = JPEGExportSpec(
                resolutionPreset: .custom(400),
                colorSpace: .displayP3,
                quality: 0.98,
                preserveEXIF: true,
                stripGPS: true,
                companion: CompanionExportSpec(resolutionPreset: .custom(200), maxFileSizeMB: nil, suffix: "_200px")
            )
            let p3Pair = try exporter.exportFromLinearTexture(
                sourceTex: wideGamutTex,
                rawProperties: staleRawProps,
                params: crop1x1Params,
                lut: nil,
                spec: p3Spec,
                renderEngine: engine,
                destinationURL: p3PrimaryDest
            )
            let compURL = try XCTUnwrapCompat(p3Pair.companionURL, "Companion JPEG URL returned")
            for (url, expectedDim) in [(p3Pair.primaryURL, 400), (compURL, 200)] {
                let imgSrc = try XCTUnwrapCompat(CGImageSourceCreateWithURL(url as CFURL, nil))
                let props = try XCTUnwrapCompat(CGImageSourceCopyPropertiesAtIndex(imgSrc, 0, nil) as? [CFString: Any])
                let pw = props[kCGImagePropertyPixelWidth] as? Int
                let ph = props[kCGImagePropertyPixelHeight] as? Int
                let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
                let exW = exif?[kCGImagePropertyExifPixelXDimension] as? Int
                let exH = exif?[kCGImagePropertyExifPixelYDimension] as? Int
                try check(pw == expectedDim && ph == expectedDim, "Unified export dimensions \(String(describing: pw))x\(String(describing: ph)) == \(expectedDim)x\(expectedDim)")
                try check(exW == expectedDim && exH == expectedDim, "EXIF PixelX/YDimension synced to \(expectedDim) (got \(String(describing: exW))x\(String(describing: exH)))")
            }

            let srgbDest = tmpDir.appendingPathComponent("master_srgb.jpg")
            let srgbSpec = JPEGExportSpec(resolutionPreset: .custom(200), colorSpace: .sRGB, quality: 0.98)
            let srgbPair = try exporter.exportFromLinearTexture(
                sourceTex: wideGamutTex,
                params: crop1x1Params,
                lut: nil,
                spec: srgbSpec,
                renderEngine: engine,
                destinationURL: srgbDest
            )

            // Decode both JPEGs into extendedSRGB float buffer to verify true Display P3 wide-gamut preservation
            let extLinear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
            let extSRGB = CGColorSpace(name: CGColorSpace.extendedSRGB)!
            let readCtx = CIContext(options: [.workingColorSpace: extLinear, .workingFormat: CIFormat.RGBAh])
            func readExtendedCenterRed(_ url: URL) throws -> Float {
                let ci = try XCTUnwrapCompat(CIImage(contentsOf: url))
                var rgba = [Float](repeating: 0, count: 4)
                readCtx.render(ci, toBitmap: &rgba, rowBytes: 16, bounds: CGRect(x: 100, y: 100, width: 1, height: 1), format: .RGBAf, colorSpace: extSRGB)
                return rgba[0]
            }
            let p3ExtRed = try readExtendedCenterRed(compURL)
            let srgbExtRed = try readExtendedCenterRed(srgbPair.primaryURL)
            try check(p3ExtRed < -0.25 && srgbExtRed >= -0.02,
                      "Display P3 export preserves genuine out-of-sRGB-gamut chroma (P3 extR=\(p3ExtRed) vs sRGB extR=\(srgbExtRed))")

            print("[PASS] 10. JPEGExporter Unified Master-Print, Companion Lanczos, EXIF Sync, Size Limit & Wide-Gamut P3 (extR=\(String(format: "%.3f", p3ExtRed)))")
        }

        // 11. End-to-End Nikon NEF Pipeline & JPEG Export (when sample RAW exists in workspace)
        let workspaceDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let allScanned = LibraryScanner.scan(urls: [workspaceDir], recursive: true)
        guard let nefURL = allScanned.first else {
            // Still verify Metal RenderEngine with a synthetic linear texture
            let engine = try RenderEngine()
            let synDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 256, height: 256, mipmapped: false)
            synDesc.usage = [.shaderRead]
            let synTex = engine.device.makeTexture(descriptor: synDesc)!
            var p = EditParameters()
            p.exposure = 0.3
            p.halation = HalationSettings(intensity: 0.5, threshold: 0.75, radius: 1.5)
            let out = try engine.render(source: synTex, params: p, lut: catalog.loadLUT(for: "portra400"), blindRecipe: BlindDevelopRecipe.generate(editionNumber: 1, seed: 0x7F3A9C1B))
            try check(out.width == 256 && out.height == 256, "Synthetic Metal GPU render")
            print("[PASS] 11. Metal GPU render (synthetic texture; no sample RAW in workspace)")
            try runDualTrackSensitometryAndP3Verify(catalog: catalog)
            try runClippingDetectionAndOverlayVerify(catalog: catalog)
            try runGuidedHighlightRolloffVerify(catalog: catalog)
            try runCullingUndoHistoryVerify()
            print("=== All checks passed! ===")
            return
        }

        let loader = RAWLoader()
        let meta = try loader.loadMetadata(from: nefURL)
        try check(meta.width > 1000 && meta.height > 1000, "NEF dimensions \(meta.width)x\(meta.height)")
        print("       Loaded metadata: \(meta.summaryLine)")

        let engine = try RenderEngine()
        let proxy = try loader.decodeToLinearTexture(url: nefURL, maxLongEdge: 2048, device: engine.device, ciContext: engine.ciContext)
        try check(max(proxy.width, proxy.height) == 2048, "Proxy long edge 2048, got \(proxy.width)x\(proxy.height)")

        var params = EditParameters()
        params.exposure = 0.5
        params.curves.master = sCurve
        params.splitToning = SplitToning(shadowHue: 0.58, shadowSaturation: 0.25, highlightHue: 0.10, highlightSaturation: 0.20, balance: 0.1)
        params.filmLUT = FilmLUTSettings(selectedPresetID: "portra400", intensity: 0.85, inputSpace: .sRGB)
        params.grain = GrainProfile.medium400.defaultSettings
        params.geometry.straightenDegrees = 5.0
        params.geometry.cropX = 0.05
        params.geometry.cropY = 0.05
        params.geometry.cropWidth = 0.90
        params.geometry.cropHeight = 0.90
        params.geometry.aspectRatio = .ratio3x2

        let portraLUT = BuiltinFilmLUTs.preset(for: "portra400")?.lut
        let rendered = try engine.render(source: proxy, params: params, lut: portraLUT)
        try check(rendered.width > 1000 && rendered.height > 600, "Rendered texture dimensions \(rendered.width)x\(rendered.height)")

        var pixels = [UInt16](repeating: 0, count: rendered.width * rendered.height * 4)
        rendered.getBytes(&pixels, bytesPerRow: rendered.width * 8, from: MTLRegionMake2D(0, 0, rendered.width, rendered.height), mipmapLevel: 0)
        var nonZero = 0
        for i in stride(from: 0, to: pixels.count, by: 400) {
            let r = HalfFloat.toFloat(pixels[i])
            let g = HalfFloat.toFloat(pixels[i + 1])
            let b = HalfFloat.toFloat(pixels[i + 2])
            try check(!r.isNaN && !g.isNaN && !b.isNaN, "No NaN pixels")
            if r > 0.01 || g > 0.01 || b > 0.01 { nonZero += 1 }
        }
        try check(nonZero > 10, "Non-black output")

        // Discrete-GPU compatibility check: verify .managed output + blit.synchronize(resource:) parity
        let managedRendered = try engine.render(source: proxy, params: params, lut: portraLUT, storageMode: .managed)
        try check(managedRendered.storageMode == .managed && managedRendered.width == rendered.width && managedRendered.height == rendered.height,
                  "Managed texture dimensions & storageMode")
        var managedPixels = [UInt16](repeating: 0, count: managedRendered.width * managedRendered.height * 4)
        managedRendered.getBytes(&managedPixels, bytesPerRow: managedRendered.width * 8, from: MTLRegionMake2D(0, 0, managedRendered.width, managedRendered.height), mipmapLevel: 0)
        for i in stride(from: 0, to: pixels.count, by: 400) {
            for c in 0..<3 {
                let a = HalfFloat.toFloat(pixels[i + c])
                let b = HalfFloat.toFloat(managedPixels[i + c])
                try check(abs(a - b) < 1e-3, "Managed vs shared pixel parity at idx \(i + c): \(a) vs \(b)")
            }
        }
        let managedHist = engine.computeHistogram(from: managedRendered)
        try check(managedHist.luma.count == 128 && (managedHist.luma.max() ?? 0) > 0.5, "Histogram works on .managed texture")

        print("[PASS] 5a. Metal GPU render pipeline on \(nefURL.lastPathComponent) (\(rendered.width)x\(rendered.height), .managed parity OK)")

        let exporter = JPEGExporter()
        let tempDir = FileManager.default.temporaryDirectory
        let webHDURL = tempDir.appendingPathComponent("blix_verify_webhd_\(UUID().uuidString).jpg")
        let compactP3URL = tempDir.appendingPathComponent("blix_verify_p3_\(UUID().uuidString).jpg")
        defer {
            try? FileManager.default.removeItem(at: webHDURL)
            try? FileManager.default.removeItem(at: compactP3URL)
        }

        try exporter.export(
            rawURL: nefURL, metadata: meta, params: params, lut: portraLUT,
            spec: JPEGExportSpec(resolutionPreset: .resWebHD, colorSpace: .sRGB, quality: 0.92, preserveEXIF: true, stripGPS: true),
            renderEngine: engine, destinationURL: webHDURL
        )
        let src1 = CGImageSourceCreateWithURL(webHDURL as CFURL, nil)!
        let props1 = CGImageSourceCopyPropertiesAtIndex(src1, 0, nil) as! [CFString: Any]
        let w1 = props1[kCGImagePropertyPixelWidth] as! Int
        let h1 = props1[kCGImagePropertyPixelHeight] as! Int
        try check(max(w1, h1) == 2048, "WebHD long edge 2048, got \(w1)x\(h1)")
        try check(props1[kCGImagePropertyProfileName] != nil, "sRGB ICC profile embedded")
        try check(props1[kCGImagePropertyExifDictionary] != nil, "EXIF preserved")

        try exporter.export(
            rawURL: nefURL, metadata: meta, params: params, lut: portraLUT,
            spec: JPEGExportSpec(resolutionPreset: .resCompact, colorSpace: .displayP3, quality: 0.85, preserveEXIF: true, stripGPS: true),
            renderEngine: engine, destinationURL: compactP3URL
        )
        let src2 = CGImageSourceCreateWithURL(compactP3URL as CFURL, nil)!
        let props2 = CGImageSourceCopyPropertiesAtIndex(src2, 0, nil) as! [CFString: Any]
        let w2 = props2[kCGImagePropertyPixelWidth] as! Int
        let h2 = props2[kCGImagePropertyPixelHeight] as! Int
        try check(max(w2, h2) == 1200, "Compact long edge 1200, got \(w2)x\(h2)")
        try check(props2[kCGImagePropertyProfileName] != nil, "Display P3 ICC profile embedded")
        print("[PASS] 5b. Multi-spec JPEG export (Web HD sRGB \(w1)x\(h1) & Compact P3 \(w2)x\(h2))")

        // 6. LibraryScanner
        let scanned = LibraryScanner.scan(urls: [workspaceDir], recursive: true)
        try check(!scanned.isEmpty, "LibraryScanner finds RAW files")
        try check(scanned.allSatisfy { RAWLoader.isSupportedRAW(url: $0) }, "LibraryScanner excludes non-RAW files")
        print("[PASS] 6. LibraryScanner (\(scanned.count) RAW file(s) found)")

        // 7. Fast Thumbnail Extraction
        let thumb = loader.loadThumbnail(from: nefURL, maxPixelSize: 480)
        try check(thumb != nil, "RAWLoader.loadThumbnail should extract valid CGImage")
        if let t = thumb {
            try check(max(t.width, t.height) <= 480 && max(t.width, t.height) >= 120, "Thumbnail size \(t.width)x\(t.height)")
            print("[PASS] 7. RAWLoader.loadThumbnail (\(t.width)x\(t.height))")
        }

        // 8. CatalogStore Persistence Round-Trip
        let catalogURL = tempDir.appendingPathComponent("blix_catalog_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: catalogURL) }
        let store1 = CatalogStore(storeURL: catalogURL)
        store1.update(url: nefURL, flag: .picked, rating: 5, edits: params)
        store1.save()

        let store2 = CatalogStore(storeURL: catalogURL)
        let reloaded = store2.record(for: nefURL)
        try check(reloaded.flag == .picked, "CatalogStore flag round-trip")
        try check(reloaded.rating == 5, "CatalogStore rating round-trip")
        try check(reloaded.edits == params, "CatalogStore EditParameters round-trip")
        print("[PASS] 8. CatalogStore persistence round-trip")

        // 9. HaldCLUT Identity Accuracy & Library Integration
        let haldDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("HaldCLUT")
        let identityURL = haldDir.appendingPathComponent("Hald_CLUT_Identity_12.tif")
        if FileManager.default.fileExists(atPath: identityURL.path) {
            let idLUT = try LUTParser.parseHaldCLUT(url: identityURL, maxCubeSize: 48)
            let s = idLUT.size
            try check(s == 48, "HaldCLUT downsampled size 48, got \(s)")
            let c000 = idLUT.data[0]
            let c100 = idLUT.data[(s - 1)]
            let c010 = idLUT.data[(s - 1) * s]
            let c001 = idLUT.data[(s - 1) * s * s]
            let c111 = idLUT.data[s * s * s - 1]
            try checkEqual(c000.x, 0, accuracy: 0.02, "Identity (0,0,0) R")
            try checkEqual(c100.x, 1, accuracy: 0.02, "Identity (1,0,0) R")
            try checkEqual(c100.y, 0, accuracy: 0.02, "Identity (1,0,0) G")
            try checkEqual(c010.y, 1, accuracy: 0.02, "Identity (0,1,0) G")
            try checkEqual(c010.z, 0, accuracy: 0.02, "Identity (0,1,0) B")
            try checkEqual(c001.z, 1, accuracy: 0.02, "Identity (0,0,1) B")
            try checkEqual(c111.x, 1, accuracy: 0.02, "Identity (1,1,1) R")
            try checkEqual(c111.y, 1, accuracy: 0.02, "Identity (1,1,1) G")
            try checkEqual(c111.z, 1, accuracy: 0.02, "Identity (1,1,1) B")

            let catalog = CuratedFilmCatalog()
            try check(CuratedFilmCatalog.allStocks.count == 70, "CuratedFilmCatalog has 70 stocks")
            for stock in CuratedFilmCatalog.allStocks {
                let lut = catalog.loadLUT(for: stock.id)
                try check(lut != nil && (lut?.size ?? 0) == 48, "Curated bundled .dlut \(stock.code) (\(stock.name)) size 48")
                if stock.category == .blackAndWhite, let bwData = lut?.data {
                    for i in stride(from: 0, to: bwData.count, by: 257) {
                        let v = bwData[i]
                        try check(abs(v.x - v.y) < 1e-4 && abs(v.y - v.z) < 1e-4, "B&W stock \(stock.code) must be pure monochrome")
                    }
                }
            }

            var halationParams = params
            halationParams.halation = HalationSettings(intensity: 0.6, threshold: 0.75, radius: 1.5)
            let curatedLUT = catalog.loadLUT(for: "portra400")
            let halationRendered = try engine.render(source: proxy, params: halationParams, lut: curatedLUT)
            try check(halationRendered.width > 1000, "Curated + Halation render succeeded")

            let hist = engine.computeHistogram(from: halationRendered)
            try check(hist.luma.count == 128 && (hist.luma.max() ?? 0) > 0.5, "Histogram computed cleanly")
            print("[PASS] 9. HaldCLUT identity, Curated 12-stock Catalog, GPU Halation & Histogram")

            // 10. Full-Resolution Native RAW Decode + .private GPU Render
            let fullResSource = try loader.decodeToLinearTexture(url: nefURL, maxLongEdge: nil, device: engine.device, ciContext: engine.ciContext)
            try check(max(fullResSource.width, fullResSource.height) == max(meta.width, meta.height), "Full-res decode matches native \(meta.width)x\(meta.height)")
            let fullResOut = try engine.render(source: fullResSource, params: halationParams, lut: curatedLUT, targetMaxLongEdge: nil, storageMode: .private)
            try check(fullResOut.width > 4000 && fullResOut.height > 3000, "Full-res .private render \(fullResOut.width)x\(fullResOut.height)")
            print("[PASS] 10. Native full-res RAW decode & .private Metal render (\(fullResOut.width)x\(fullResOut.height))")

            // 11. One-of-One Blind Print (Orthogonal Probabilities, Unique Outputs & EXIF Stamp)
            var sawLeakOnly = false
            var sawDustOnly = false
            var sawUnevenOnly = false
            var sawClean = false
            for i in 1...200 {
                let r = BlindDevelopRecipe.generate(editionNumber: i, seed: UInt32(i * 7919))
                let hasLeak = r.leakIntensity > 0.001
                let hasDust = r.dustCount > 0
                let hasFiber = r.fiberCount > 0
                let hasUneven = r.unevenStrength > 0.001
                if hasLeak && !hasDust { sawLeakOnly = true }
                if hasDust && !hasLeak { sawDustOnly = true }
                if hasUneven && !hasLeak { sawUnevenOnly = true }
                if !hasLeak && !hasDust && !hasFiber && !hasUneven && r.scratchCount == 0 { sawClean = true }
            }
            try check(sawLeakOnly && sawDustOnly && sawUnevenOnly && sawClean, "Orthogonal probabilities produce independent combinations")

            let recipeA = BlindDevelopRecipe.generate(editionNumber: 1, seed: 0x7F3A9C1B)
            let recipeB = BlindDevelopRecipe.generate(editionNumber: 2, seed: 0x12AB45CD)
            let blindURLA = tempDir.appendingPathComponent("blix_blind_A_\(UUID().uuidString).jpg")
            let blindURLB = tempDir.appendingPathComponent("blix_blind_B_\(UUID().uuidString).jpg")
            defer {
                try? FileManager.default.removeItem(at: blindURLA)
                try? FileManager.default.removeItem(at: blindURLB)
            }

            let blindSpec = JPEGExportSpec(resolutionPreset: .resCompact, colorSpace: .sRGB, quality: 0.90, preserveEXIF: true, stripGPS: true, oneOfOnePrint: true)
            try exporter.export(rawURL: nefURL, metadata: meta, params: params, lut: curatedLUT, spec: blindSpec, renderEngine: engine, destinationURL: blindURLA, blindRecipe: recipeA)
            try exporter.export(rawURL: nefURL, metadata: meta, params: params, lut: curatedLUT, spec: blindSpec, renderEngine: engine, destinationURL: blindURLB, blindRecipe: recipeB)

            let bytesA = try Data(contentsOf: blindURLA)
            let bytesB = try Data(contentsOf: blindURLB)
            try check(bytesA != bytesB, "Two One-of-One exports of same RAW must be distinct")

            let blindSrcA = try XCTUnwrapCompat(CGImageSourceCreateWithURL(blindURLA as CFURL, nil))
            let blindPropsA = try XCTUnwrapCompat(CGImageSourceCopyPropertiesAtIndex(blindSrcA, 0, nil) as? [CFString: Any])
            let exifA = blindPropsA[kCGImagePropertyExifDictionary] as? [CFString: Any]
            let commentA = exifA?[kCGImagePropertyExifUserComment] as? String ?? ""
            try check(commentA.contains("#0001") && commentA.contains("7F3A-9C1B"), "EXIF UserComment contains Edition & Seed: \(commentA)")
            print("[PASS] 11. One-of-One Blind Print (unique exports + EXIF stamp: \(recipeA.formattedEdition) / \(recipeA.formattedSeed))")
        }

        try runDualTrackSensitometryAndP3Verify(catalog: catalog)
        try runClippingDetectionAndOverlayVerify(catalog: catalog)
        try runGuidedHighlightRolloffVerify(catalog: catalog)
        try runCullingUndoHistoryVerify()
        print("=== All checks passed! ===")
    }

    // 12. Dual-Track v1/v2 Sensitometric Engine, 48^3 Display P3 HDR .dlut, Wide-Gamut P3 Display & Legacy Codable Safety
    static func runDualTrackSensitometryAndP3Verify(catalog: CuratedFilmCatalog) throws {
        let engine = try RenderEngine()
        let w = 64, h = 64

        func makeTex(_ r: Float, _ g: Float, _ b: Float) -> MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
            desc.usage = [.shaderRead]
            let tex = engine.device.makeTexture(descriptor: desc)!
            var px = [UInt16](repeating: 0, count: w * h * 4)
            let rh = HalfFloat.toBits(r), gh = HalfFloat.toBits(g), bh = HalfFloat.toBits(b), ah = HalfFloat.toBits(1.0)
            for i in stride(from: 0, to: px.count, by: 4) {
                px[i] = rh; px[i + 1] = gh; px[i + 2] = bh; px[i + 3] = ah
            }
            tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: w * 8)
            return tex
        }

        func readCenter(_ tex: MTLTexture) -> (r: Float, g: Float, b: Float) {
            var px = [UInt16](repeating: 0, count: w * h * 4)
            tex.getBytes(&px, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            let idx = ((h / 2) * w + (w / 2)) * 4
            return (HalfFloat.toFloat(px[idx]), HalfFloat.toFloat(px[idx + 1]), HalfFloat.toFloat(px[idx + 2]))
        }

        func lumaOf(_ c: (r: Float, g: Float, b: Float)) -> Float {
            0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
        }

        func extSRGBToLin(_ c: Float) -> Float {
            let a = abs(c)
            let lin: Float = a <= 0.04045 ? (a / 12.92) : pow((a + 0.055) / 1.055, 2.4)
            return c < 0 ? -lin : lin
        }

        // 12a. v1 Neutral-Gray +2.0..+4.5 EV Shoulder (below Original RAW finite white W=5.5 / +4.93 EV):
        //      strictly monotonic, plateau-free & concave decay, converging cleanly to paper white at +5.0 EV.
        let hiEVs: [Float] = [2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0]
        var origHiLumas: [Float] = []
        var portraHiLumas: [Float] = []
        let portraLUT = try XCTUnwrapCompat(catalog.loadLUT(for: "portra400"))
        var portraP = EditParameters()
        portraP.filmLUT.selectedPresetID = "portra400"
        for ev in hiEVs {
            let e = 0.18 * pow(2.0, ev)
            let t = makeTex(e, e, e)
            origHiLumas.append(lumaOf(readCenter(try engine.render(source: t, params: EditParameters(), lut: nil))))
            portraHiLumas.append(lumaOf(readCenter(try engine.render(source: t, params: portraP, lut: portraLUT))))
        }
        for i in 0..<(hiEVs.count - 2) {
            try check(origHiLumas[i + 1] > origHiLumas[i] + 0.002,
                      "Original RAW highlight shoulder must increase monotonically (\(hiEVs[i]) EV \(origHiLumas[i]) -> \(hiEVs[i + 1]) EV \(origHiLumas[i + 1]))")
            try check(portraHiLumas[i + 1] > portraHiLumas[i] + 0.002,
                      "Portra 400 highlight shoulder must increase monotonically (\(hiEVs[i]) EV \(portraHiLumas[i]) -> \(hiEVs[i + 1]) EV \(portraHiLumas[i + 1]))")
        }
        try check(origHiLumas[6] >= origHiLumas[5] - 1e-4 && origHiLumas[6] > 0.999
                  && portraHiLumas[6] >= portraHiLumas[5] - 1e-4 && portraHiLumas[6] > 0.995,
                  "Highlight shoulder converges monotonically to paper white at +5.0 EV (orig=\(origHiLumas[6]), portra=\(portraHiLumas[6]))")
        // Old buggy capKnee plateau stalled +3.0 -> +4.0 EV to ~0.019; clean C2 H&D shoulder keeps > 0.030 span & concave decay
        let origSpan3to4 = origHiLumas[4] - origHiLumas[2]
        let origStep20_25 = origHiLumas[1] - origHiLumas[0]
        let origStep30_35 = origHiLumas[3] - origHiLumas[2]
        let origStep40_45 = origHiLumas[5] - origHiLumas[4]
        try check(origSpan3to4 > 0.030 && origStep20_25 > origStep30_35 && origStep30_35 > origStep40_45,
                  "v1 H&D shoulder eliminates +3..+4 EV grey plateau (span=\(origSpan3to4)) with strictly concave decay (\(origStep20_25) > \(origStep30_35) > \(origStep40_45))")

        // 12b. v1 HDR Abney Cross-Layer Emulsion Spill: Blue Neon (+4.2 -> +5.5 EV) & Hot Flame (+6.5 EV) Path-to-White
        let v500LUT = try XCTUnwrapCompat(catalog.loadLUT(for: "kodakVision3_500T"))
        var v500P = EditParameters()
        v500P.filmLUT.selectedPresetID = "kodakVision3_500T"
        v500P.filmLUT.intensity = 1.0

        let neon42Orig = readCenter(try engine.render(source: makeTex(0.04, 0.12, 3.20), params: EditParameters(), lut: nil))
        let neon55Orig = readCenter(try engine.render(source: makeTex(0.08, 0.25, 8.00), params: EditParameters(), lut: nil))
        try check(neon55Orig.b >= neon42Orig.b - 1e-4 && lumaOf(neon55Orig) > lumaOf(neon42Orig) + 0.10,
                  "Blue neon +4.2 -> +5.5 EV must brighten toward icy white without reverse darkening (\(neon42Orig) -> \(neon55Orig))")
        try check(neon55Orig.g > neon55Orig.r + 0.02 && neon55Orig.r > neon42Orig.r + 0.10,
                  "Abney-compensated blue spill lifts G slightly ahead of R to prevent purple hue shift (\(neon55Orig))")

        let neon42Cine = readCenter(try engine.render(source: makeTex(0.04, 0.12, 3.20), params: v500P, lut: v500LUT))
        let neon55Cine = readCenter(try engine.render(source: makeTex(0.08, 0.25, 8.00), params: v500P, lut: v500LUT))
        try check(lumaOf(neon55Cine) > lumaOf(neon42Cine) + 0.04,
                  "Vision3 500T HDR .dlut brightens overexposed blue neon smoothly (\(neon42Cine) -> \(neon55Cine))")

        let flameOrig = readCenter(try engine.render(source: makeTex(16.0, 5.0, 0.45), params: EditParameters(), lut: nil))
        let flameCine = readCenter(try engine.render(source: makeTex(16.0, 5.0, 0.45), params: v500P, lut: v500LUT))
        try check(flameOrig.r > 0.96 && flameOrig.g > 0.92 && flameOrig.b > 0.72,
                  "Original RAW +6.5 EV intense flame converges to incandescent white instead of stalling yellow (\(flameOrig))")
        try check(flameCine.r > 0.92 && flameCine.g > 0.90 && flameCine.b > 0.72,
                  "Vision3 500T +6.5 EV intense flame converges to warm print white (\(flameCine))")

        // 12c. v1 Print-Paper Grade Contrast (+1.0): 0.0 / 0.18 / 1.0 three-point lock, +3..+4 EV anti-clip & Halation hdrPeak decoupling
        var c1Params = EditParameters()
        c1Params.contrast = 1.0
        let blkC0 = lumaOf(readCenter(try engine.render(source: makeTex(0, 0, 0), params: EditParameters(), lut: nil)))
        let blkC1 = lumaOf(readCenter(try engine.render(source: makeTex(0, 0, 0), params: c1Params, lut: nil)))
        let midC0 = lumaOf(readCenter(try engine.render(source: makeTex(0.18, 0.18, 0.18), params: EditParameters(), lut: nil)))
        let midC1 = lumaOf(readCenter(try engine.render(source: makeTex(0.18, 0.18, 0.18), params: c1Params, lut: nil)))
        let whtC0 = lumaOf(readCenter(try engine.render(source: makeTex(6.5, 6.5, 6.5), params: EditParameters(), lut: nil)))
        let whtC1 = lumaOf(readCenter(try engine.render(source: makeTex(6.5, 6.5, 6.5), params: c1Params, lut: nil)))
        try check(blkC1 < 1e-4 && abs(blkC1 - blkC0) < 1e-4, "Print-grade Contrast +1.0 locks pure black 0.0 (\(blkC1))")
        try check(abs(midC1 - midC0) < 1e-3, "Print-grade Contrast +1.0 locks 0.18 middle gray (\(midC0) vs \(midC1))")
        try check(whtC1 > 0.999 && abs(whtC1 - whtC0) < 1e-3, "Print-grade Contrast +1.0 locks paper white 1.0 (\(whtC0) vs \(whtC1))")

        let hi3C1 = lumaOf(readCenter(try engine.render(source: makeTex(1.44, 1.44, 1.44), params: c1Params, lut: nil)))
        let hi4C1 = lumaOf(readCenter(try engine.render(source: makeTex(2.88, 2.88, 2.88), params: c1Params, lut: nil)))
        try check(hi3C1 < 0.997 && hi4C1 < 0.9999 && hi4C1 > hi3C1 + 0.003,
                  "Print-grade Contrast +1.0 preserves +3 -> +4 EV highlight separation without flat-top 1.0000 clip (\(hi3C1) -> \(hi4C1))")

        // Verify pre-curve Halation hdrPeak is unpolluted by post-curve print-grade Contrast
        let sw = 256, sh = 128
        let lampDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: sw, height: sh, mipmapped: false)
        lampDesc.usage = [.shaderRead]
        let lampTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: lampDesc))
        var lampBytes = [UInt16](repeating: 0, count: sw * sh * 4)
        let bg16 = HalfFloat.toBits(0.02), pk16 = HalfFloat.toBits(8.0), one16 = HalfFloat.toBits(1.0)
        for y in 0..<sh {
            for x in 0..<sw {
                let dx = x - sw / 2, dy = y - sh / 2
                let v = (dx * dx + dy * dy <= 25) ? pk16 : bg16
                let i = (y * sw + x) * 4
                lampBytes[i] = v; lampBytes[i + 1] = v; lampBytes[i + 2] = v; lampBytes[i + 3] = one16
            }
        }
        lampBytes.withUnsafeBytes { ptr in
            lampTex.replace(region: MTLRegionMake2D(0, 0, sw, sh), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: sw * 8)
        }
        func extractNetHaloRed(contrast: Float) throws -> Float {
            var hp = EditParameters()
            hp.contrast = contrast
            hp.halation = HalationSettings(mode: .halation, intensity: 0.60, threshold: 0.80, radius: 1.5)
            let out = try engine.render(source: lampTex, params: hp, lut: nil)
            var row = [UInt16](repeating: 0, count: sw * 4)
            out.getBytes(&row, bytesPerRow: sw * 8, from: MTLRegionMake2D(0, sh / 2, sw, 1), mipmapLevel: 0)
            let bgR = HalfFloat.toFloat(row[6 * 4])
            let ringR = HalfFloat.toFloat(row[(sw / 2 + 14) * 4])
            // Undo screen blend: ringR = 1 - (1 - bgR)*(1 - haloR) => haloR = (ringR - bgR) / (1 - bgR)
            return (ringR - bgR) / max(1.0 - bgR, 1e-4)
        }
        let haloC0 = try extractNetHaloRed(contrast: 0.0)
        let haloC1 = try extractNetHaloRed(contrast: 1.0)
        try check(haloC0 > 0.03 && abs(haloC1 - haloC0) < 2e-3,
                  "Pre-curve Halation hdrPeak stays decoupled from post-curve print Contrast (\(haloC0) vs \(haloC1))")

        // 12d. Full 70-Stock Hybrid Empirical-Spectral `flags=1` 48^3 Display P3 HDR Audit, `flags=0` Legacy Fallback & Specialty Emulsions
        var flags1Count = 0
        var flags0Count = 0
        for stock in CuratedFilmCatalog.allStocks {
            try check(abs(stock.exposureBiasEV) < 1e-6,
                      "Hybrid spectral stock \(stock.id) must have zero manual exposureBiasEV (got \(stock.exposureBiasEV))")
            try check(stock.haldRelativePath.isEmpty,
                      "Hybrid spectral stock \(stock.id) must have empty haldRelativePath (got '\(stock.haldRelativePath)')")
            let lut = try XCTUnwrapCompat(catalog.loadLUT(for: stock.id), "Missing LUT for \(stock.id)")
            try check(lut.size == 48, "Stock \(stock.id) must be 48^3 (got \(lut.size))")
            if lut.flags == 1 {
                flags1Count += 1
            } else {
                flags0Count += 1
            }
        }
        try check(flags1Count == 70 && flags0Count == 0,
                  "All 70 stocks (67 .dlut + 3 BX) must carry flags == 1 (got flags1=\(flags1Count), flags0=\(flags0Count))")

        // Backward-compatibility check for `flags == 0` Display-sRGB 3D LUT track (synthetic 17^3 LUT)
        let legSize = 17
        var legData = [SIMD4<Float>]()
        legData.reserveCapacity(legSize * legSize * legSize)
        let legDenom = Float(legSize - 1)
        for bz in 0..<legSize {
            let fb = Float(bz) / legDenom
            for gy in 0..<legSize {
                let fg = Float(gy) / legDenom
                for rx in 0..<legSize {
                    let fr = Float(rx) / legDenom
                    legData.append(SIMD4<Float>(min(1.0, fr * 0.90 + 0.08), fg * 0.94, fb * 0.78, 1.0))
                }
            }
        }
        let legacySRGBLUT = LUT3D(title: "LegacySRGBTest", size: legSize, flags: 0, data: legData)
        var legacyP = EditParameters()
        legacyP.filmLUT.intensity = 1.0
        let midTex = makeTex(0.18, 0.18, 0.18)
        let legMidOut = readCenter(try engine.render(source: midTex, params: legacyP, lut: legacySRGBLUT))
        let expectedLegR: Float = 0.4613 * 0.90 + 0.08
        try check(abs(legMidOut.r - expectedLegR) < 0.015 && legMidOut.r > legMidOut.b + 0.10,
                  "flags=0 Display-sRGB backward-compatible LUT track evaluates accurately (\(legMidOut))")

        // Out-of-sRGB Display P3 emerald green (-0.18, 0.83, -0.063) across C-41, Slide, ECN-2 & Blix Neutral stocks at 100% & 75%
        let p3GreenTex = makeTex(-0.18, 0.83, -0.063)
        for sid in ["portra400", "ektar100", "velvia50", "kodakVision3_500T", "kodakEktachromeE100", "blixNeutral100"] {
            let sLUT = try XCTUnwrapCompat(catalog.loadLUT(for: sid))
            for inten: Float in [1.0, 0.75] {
                var sp = EditParameters()
                sp.filmLUT.selectedPresetID = sid
                sp.filmLUT.intensity = inten
                let out = readCenter(try engine.render(source: p3GreenTex, params: sp, lut: sLUT))
                try check(out.r < -0.10 && out.g > 0.48,
                          "flags=1 stock \(sid) at \(Int(inten * 100))% preserves genuine Display P3 negative red excursion (\(out))")
            }
        }

        // Specialty emulsion physics: Rollei IR 400 near-infrared Wood Effect (lifts chlorophyll foliage & suppresses blue sky relative to panchromatic HP5)
        let rolleiIRLUT = try XCTUnwrapCompat(catalog.loadLUT(for: "rolleiIR400"))
        let hp5RefLUT   = try XCTUnwrapCompat(catalog.loadLUT(for: "ilfordHP5"))
        var irParams = EditParameters(); irParams.filmLUT.selectedPresetID = "rolleiIR400"
        var hp5RefP  = EditParameters(); hp5RefP.filmLUT.selectedPresetID = "ilfordHP5"
        let foliageScene = makeTex(0.12, 0.32, 0.05)
        let skyScene     = makeTex(0.05, 0.16, 0.52)
        let irFoliage  = readCenter(try engine.render(source: foliageScene, params: irParams, lut: rolleiIRLUT))
        let irSky      = readCenter(try engine.render(source: skyScene, params: irParams, lut: rolleiIRLUT))
        let hp5Foliage = readCenter(try engine.render(source: foliageScene, params: hp5RefP, lut: hp5RefLUT))
        let hp5Sky     = readCenter(try engine.render(source: skyScene, params: hp5RefP, lut: hp5RefLUT))
        let irGray     = readCenter(try engine.render(source: midTex, params: irParams, lut: rolleiIRLUT))
        try check(abs(irFoliage.r - irFoliage.g) < 1e-3 && abs(irFoliage.g - irFoliage.b) < 1e-3,
                  "Rollei IR 400 renders 100% pure monochrome (\(irFoliage))")
        try check(irFoliage.r > irSky.r + 0.10 && (irFoliage.r - irSky.r) > (hp5Foliage.r - hp5Sky.r) + 0.03,
                  "Rollei IR 400 near-infrared Wood Effect separates foliage over blue sky stronger than panchromatic HP5 (IR \(irFoliage.r) vs \(irSky.r); HP5 \(hp5Foliage.r) vs \(hp5Sky.r))")
        let irGrayEV = log2(max(extSRGBToLin(irGray.r), 1e-4) / 0.18)
        try check(abs(irGrayEV) < 0.28, "Rollei IR 400 keeps 18% neutral gray anchored within +-0.28 EV (\(irGrayEV) EV)")

        // Specialty emulsion physics: Lomography Redscale 100 reverse-wound base exposure (R > G > B midtones, warm white burn-through)
        let redscaleLUT = try XCTUnwrapCompat(catalog.loadLUT(for: "lomoRedscale100"))
        var rsParams = EditParameters()
        rsParams.filmLUT.selectedPresetID = "lomoRedscale100"
        rsParams.filmLUT.intensity = 1.0
        let rsMid = readCenter(try engine.render(source: midTex, params: rsParams, lut: redscaleLUT))
        let rsWhite = readCenter(try engine.render(source: makeTex(6.5, 6.5, 6.5), params: rsParams, lut: redscaleLUT))
        try check(rsMid.r > rsMid.g + 0.04 && rsMid.g > rsMid.b + 0.05,
                  "Lomography Redscale 100 exhibits reverse-wound R > G > B layer lag on neutral mid-gray (\(rsMid))")
        try check(lumaOf(rsWhite) > 0.94,
                  "Lomography Redscale 100 burns through to warm paper white > 0.94 at +5.17 EV (\(rsWhite))")

        // flags=1 intensity 0.0 -> Original RAW continuity, 0.75 interpolation & 1D ToneCurves response
        let hdrSampleTex = makeTex(1.44, 1.10, 0.65)
        let origSample = readCenter(try engine.render(source: hdrSampleTex, params: EditParameters(), lut: nil))
        var v500Zero = v500P; v500Zero.filmLUT.intensity = 0.0
        var v500Def = v500P; v500Def.filmLUT.intensity = 0.75
        let cZero = readCenter(try engine.render(source: hdrSampleTex, params: v500Zero, lut: v500LUT))
        let c75   = readCenter(try engine.render(source: hdrSampleTex, params: v500Def, lut: v500LUT))
        let c100  = readCenter(try engine.render(source: hdrSampleTex, params: v500P, lut: v500LUT))
        try check(abs(cZero.r - origSample.r) < 1e-3 && abs(cZero.g - origSample.g) < 1e-3 && abs(cZero.b - origSample.b) < 1e-3,
                  "flags=1 stock at intensity=0.0 matches Original RAW (\(origSample) vs \(cZero))")
        let loB = min(cZero.b, c100.b) - 1e-3, hiB = max(cZero.b, c100.b) + 1e-3
        try check(c75.b >= loB && c75.b <= hiB,
                  "flags=1 stock at 75% blends smoothly between 0% and 100% (B: 0%=\(cZero.b), 75%=\(c75.b), 100%=\(c100.b))")

        var v500Curved = v500Def
        v500Curved.curves.master = [CurvePoint(x: 0.0, y: 0.0), CurvePoint(x: 0.46, y: 0.62), CurvePoint(x: 1.0, y: 1.0)]
        let v500MidBase = lumaOf(readCenter(try engine.render(source: midTex, params: v500Def, lut: v500LUT)))
        let v500MidCurv = lumaOf(readCenter(try engine.render(source: midTex, params: v500Curved, lut: v500LUT)))
        try check(v500MidCurv > v500MidBase + 0.08,
                  "User 1D ToneCurves modulate flags=1 stock cleanly (\(v500MidBase) -> \(v500MidCurv))")

        // flags=1 B&W cinema stock (kodakDoubleX5222) strict monochrome enforcement even with asymmetric RGB curve & 0.35 intensity
        let dx5222LUT = try XCTUnwrapCompat(catalog.loadLUT(for: "kodakDoubleX5222"))
        try check(dx5222LUT.flags == 1, "kodakDoubleX5222 carries flags == 1")
        var dxParams = EditParameters()
        dxParams.filmLUT.selectedPresetID = "kodakDoubleX5222"
        dxParams.filmLUT.intensity = 0.35
        dxParams.curves.red = [CurvePoint(x: 0.0, y: 0.0), CurvePoint(x: 0.5, y: 0.72), CurvePoint(x: 1.0, y: 1.0)]
        let dxOut = readCenter(try engine.render(source: makeTex(0.85, 0.25, 0.08), params: dxParams, lut: dx5222LUT))
        try check(abs(dxOut.r - dxOut.g) < 1e-3 && abs(dxOut.g - dxOut.b) < 1e-3,
                  "kodakDoubleX5222 (flags=1 B&W) enforces 100% pure monochrome output (\(dxOut))")

        // 12e. Offscreen `.rgba16Float` Verification of `wideGamutDisplayPipeline` (Display P3 SDR [0,1]^3 Box Clamp)
        func renderDisplayFragment(input: (Float, Float, Float), isLinear: Bool, isWideGamutP3: Bool) throws -> (r: Float, g: Float, b: Float) {
            let srcT = makeTex(input.0, input.1, input.2)
            let rtDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
            rtDesc.usage = [.renderTarget, .shaderRead]
            rtDesc.storageMode = engine.device.hasUnifiedMemory ? .shared : .managed
            let rtTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: rtDesc))

            let rpd = MTLRenderPassDescriptor()
            rpd.colorAttachments[0].texture = rtTex
            rpd.colorAttachments[0].loadAction = .clear
            rpd.colorAttachments[0].storeAction = .store
            rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

            let cmdBuf = try XCTUnwrapCompat(engine.commandQueue.makeCommandBuffer())
            let enc = try XCTUnwrapCompat(cmdBuf.makeRenderCommandEncoder(descriptor: rpd))
            var dispU = DisplayUniforms(viewTransform: SIMD4<Float>(1, 1, 0, 0))
            var fragU = DisplayFragmentUniforms(
                flags: SIMD4<Float>(isLinear ? 1.0 : 0.0, isWideGamutP3 ? 1.0 : 0.0, 0, 0),
                viewTransform: SIMD4<Float>(1, 1, 0, 0),
                loupe0: .zero,
                loupe1: SIMD4<Float>(0, Float(w), Float(h), 0)
            )
            enc.setRenderPipelineState(engine.wideGamutDisplayPipeline)
            enc.setVertexBytes(&dispU, length: MemoryLayout<DisplayUniforms>.stride, index: 0)
            enc.setFragmentTexture(srcT, index: 0)
            enc.setFragmentBytes(&fragU, length: MemoryLayout<DisplayFragmentUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()

            if rtTex.storageMode == .managed, let blit = cmdBuf.makeBlitCommandEncoder() {
                blit.synchronize(resource: rtTex)
                blit.endEncoding()
            }
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
            try check(cmdBuf.status == .completed, "wideGamutDisplayPipeline offscreen command buffer completed")
            return readCenter(rtTex)
        }

        let dispP3Green = try renderDisplayFragment(input: (-0.45, 0.91, -0.26), isLinear: false, isWideGamutP3: true)
        let dispSRGBGreen = try renderDisplayFragment(input: (-0.45, 0.91, -0.26), isLinear: false, isWideGamutP3: false)
        try check(dispP3Green.r < -0.35 && dispSRGBGreen.r >= -1e-4,
                  "wideGamutDisplayPipeline preserves Display P3 negative red (\(dispP3Green.r)) while sRGB mode clamps to >=0 (\(dispSRGBGreen.r))")

        let dispSuperWhite = try renderDisplayFragment(input: (1.35, 1.35, 1.35), isLinear: false, isWideGamutP3: true)
        try check(abs(dispSuperWhite.r - 1.0) < 2e-3 && abs(dispSuperWhite.g - 1.0) < 2e-3 && abs(dispSuperWhite.b - 1.0) < 2e-3,
                  "wideGamutDisplayPipeline clamps neutral super-white strictly to SDR 1.0 (\(dispSuperWhite))")

        let dispBeyondP3 = try renderDisplayFragment(input: (-0.95, 1.35, -0.70), isLinear: false, isWideGamutP3: true)
        let bpLinR = extSRGBToLin(dispBeyondP3.r), bpLinG = extSRGBToLin(dispBeyondP3.g), bpLinB = extSRGBToLin(dispBeyondP3.b)
        let bpP3R = 0.822462 * bpLinR + 0.177538 * bpLinG
        let bpP3G = 0.033194 * bpLinR + 0.966806 * bpLinG
        let bpP3B = 0.017083 * bpLinR + 0.072397 * bpLinG + 0.910520 * bpLinB
        try check(bpP3R >= -2e-3 && bpP3R <= 1.002 && bpP3G >= -2e-3 && bpP3G <= 1.002 && bpP3B >= -2e-3 && bpP3B <= 1.002,
                  "wideGamutDisplayPipeline clamps out-of-P3 excursions strictly into Display P3 SDR [0,1]^3 box (P3_lin=(\(bpP3R), \(bpP3G), \(bpP3B)))")

        let dispLinGray = try renderDisplayFragment(input: (0.18, 0.18, 0.18), isLinear: true, isWideGamutP3: true)
        let dispLinP3   = try renderDisplayFragment(input: (-0.18, 0.83, -0.063), isLinear: true, isWideGamutP3: true)
        try check(abs(dispLinGray.r - 0.4613) < 0.004 && dispLinP3.r < -0.35,
                  "wideGamutDisplayPipeline isLinearSource=true tone-maps 0.18 gray (\(dispLinGray.r)) & preserves linear P3 green (\(dispLinP3.r))")

        // 12f. Backward-Compatible `Codable` Deserialization for Partial / Legacy `catalog.json` Sub-Structs
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("blix_codable_verify_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let legacyPhotoURL = tmpDir.appendingPathComponent("DSC_LEGACY.NEF").standardizedFileURL
        let partialCatalogJSON = """
        {
          "\(legacyPhotoURL.path)": {
            "filePath": "\(legacyPhotoURL.path)",
            "flag": "picked",
            "rating": 5,
            "isPrinted": true,
            "lastModified": "2026-12-20T12:00:00Z",
            "edits": {
              "exposure": 0.45,
              "filmLUT": { "selectedPresetID": "kodakVision3_500T" },
              "curves": {},
              "splitToning": { "balance": 0.25 },
              "grain": { "profile": "Medium 400" },
              "geometry": { "rotationSteps90": -1 }
            }
          }
        }
        """.data(using: .utf8)!
        let legacyCatURL = tmpDir.appendingPathComponent("catalog.json")
        try partialCatalogJSON.write(to: legacyCatURL)

        let legacyStore = CatalogStore(storeURL: legacyCatURL)
        let rec = legacyStore.record(for: legacyPhotoURL)
        try check(rec.flag == .picked && rec.rating == 5 && rec.isPrinted,
                  "CatalogStore preserves existing user record when nested EditParameters sub-structs omit newer fields")
        try check(rec.edits.exposure == 0.45
                  && rec.edits.filmLUT.selectedPresetID == "kodakVision3_500T"
                  && abs(rec.edits.filmLUT.intensity - 1.0) < 1e-5
                  && rec.edits.filmLUT.inputSpace == .sRGB
                  && abs(rec.edits.scannerTone) < 1e-5
                  && abs(rec.edits.lensCharacter) < 1e-5
                  && abs(rec.edits.silverDiffusion) < 1e-5
                  && rec.edits.curves == ToneCurves.default
                  && abs(rec.edits.splitToning.shadowHue - 0.58) < 1e-5
                  && abs(rec.edits.splitToning.balance - 0.25) < 1e-5
                  && rec.edits.grain.profile == .medium400
                  && rec.edits.geometry.rotationSteps90 == 3
                  && rec.edits.geometry.cropWidth == 1.0
                  && rec.edits.geometry.aspectRatio == .original,
                  "Partial JSON sub-structs decode cleanly with safe defaults (\(rec.edits))")

        let partialPhysics = try JSONDecoder().decode(GrainPhysicsOptions.self, from: #"{"enableMultiLayerNPS":false}"#.data(using: .utf8)!)
        try check(!partialPhysics.enableMultiLayerNPS && partialPhysics.enableCrowdedEmulsions && partialPhysics.enableEmulsionMTF && partialPhysics.enableExposureCoupling,
                  "GrainPhysicsOptions partial JSON decodes remaining flags to true")

        let legacySoftJSON = #"{"clarity":-0.10,"sharpness":-0.05}"#.data(using: .utf8)!
        let migratedSoft = try JSONDecoder().decode(EditParameters.self, from: legacySoftJSON)
        try check(migratedSoft.silverDiffusion > 0.07 && migratedSoft.silverDiffusion < 0.09,
                  "Legacy negative clarity/sharpness JSON migrates smoothly to silverDiffusion (\(migratedSoft.silverDiffusion))")

        // 9-tier GrainProfile Codable backward compatibility (legacy 5 + new 4 + unknown fallback -> .none) & monochrome GPU zero-chroma gate
        try check(GrainProfile.allCases.count == 9, "Expected 9 GrainProfile cases, got \(GrainProfile.allCases.count)")
        let expectedGrainRawMap: [(String, GrainProfile, Bool)] = [
            ("None", .none, false),
            ("Fine 100", .fine100, false),
            ("Everyday 200", .warm200, false),
            ("Medium 400", .medium400, false),
            ("Coarse 800", .coarse800, false),
            ("Night 1600", .night1600, false),
            ("Mono 100", .monoFine100, true),
            ("Silver Mono", .silverMono, true),
            ("Mono 1600", .monoPush1600, true),
            ("Unknown Future ISO 6400", .none, false),
            ("", .none, false)
        ]
        for (rawStr, expectedProf, expectedMono) in expectedGrainRawMap {
            let gJSON = #"{"profile":"\#(rawStr)","intensity":0.33}"#.data(using: .utf8)!
            let decodedG = try JSONDecoder().decode(FilmGrainSettings.self, from: gJSON)
            try check(decodedG.profile == expectedProf && decodedG.profile.isMonochrome == expectedMono,
                      "GrainProfile raw '\(rawStr)' must decode to \(expectedProf) (isMonochrome=\(expectedMono)), got \(decodedG.profile)")
            if expectedMono {
                try check(abs(expectedProf.defaultSettings.chromaAmount) < 1e-6,
                          "Monochrome GrainProfile \(expectedProf) defaultSettings must have zero chromaAmount")
            }
        }

        // GPU zero-chroma assertion when selecting a monochrome GrainProfile on a color photo (even if chromaAmount=0.90)
        // Use a 1024x16 strip so frame-anchored Selwyn scan-aperture integration (2200/size cells per long edge) resolves crisp grain.
        let mgW = 1024, mgH = 16
        let mgDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: mgW, height: mgH, mipmapped: false)
        mgDesc.usage = [.shaderRead]
        let mgGrayTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: mgDesc))
        let mgColorTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: mgDesc))
        let g18 = HalfFloat.toBits(0.18), cr16 = HalfFloat.toBits(0.28), cg16 = HalfFloat.toBits(0.20), cb16 = HalfFloat.toBits(0.14), ca16 = HalfFloat.toBits(1.0)
        var mgGrayIn = [UInt16](repeating: 0, count: mgW * mgH * 4)
        var mgColorIn = [UInt16](repeating: 0, count: mgW * mgH * 4)
        for i in 0..<(mgW * mgH) {
            mgGrayIn[i * 4] = g18; mgGrayIn[i * 4 + 1] = g18; mgGrayIn[i * 4 + 2] = g18; mgGrayIn[i * 4 + 3] = ca16
            mgColorIn[i * 4] = cr16; mgColorIn[i * 4 + 1] = cg16; mgColorIn[i * 4 + 2] = cb16; mgColorIn[i * 4 + 3] = ca16
        }
        mgGrayTex.replace(region: MTLRegionMake2D(0, 0, mgW, mgH), mipmapLevel: 0, withBytes: mgGrayIn, bytesPerRow: mgW * 8)
        mgColorTex.replace(region: MTLRegionMake2D(0, 0, mgW, mgH), mipmapLevel: 0, withBytes: mgColorIn, bytesPerRow: mgW * 8)

        var monoOnColorHiChroma = EditParameters()
        monoOnColorHiChroma.grain = FilmGrainSettings(profile: .monoPush1600, intensity: 0.60, size: 1.42, roughness: 0.76, chromaAmount: 0.90)
        var monoOnColorZeroChroma = monoOnColorHiChroma
        monoOnColorZeroChroma.grain.chromaAmount = 0.0
        let monoNeutralTex = try engine.render(source: mgGrayTex, params: monoOnColorHiChroma, lut: nil, grainSeed: 777)
        var monoNeutralPx = [UInt16](repeating: 0, count: mgW * mgH * 4)
        monoNeutralTex.getBytes(&monoNeutralPx, bytesPerRow: mgW * 8, from: MTLRegionMake2D(0, 0, mgW, mgH), mipmapLevel: 0)
        var maxMonoRG: Float = 0, maxMonoGB: Float = 0, monoMeanY: Float = 0
        for pIdx in 0..<(mgW * mgH) {
            let r = HalfFloat.toFloat(monoNeutralPx[pIdx * 4])
            let g = HalfFloat.toFloat(monoNeutralPx[pIdx * 4 + 1])
            let b = HalfFloat.toFloat(monoNeutralPx[pIdx * 4 + 2])
            maxMonoRG = max(maxMonoRG, abs(r - g))
            maxMonoGB = max(maxMonoGB, abs(g - b))
            monoMeanY += r
        }
        monoMeanY /= Float(mgW * mgH)
        var monoVarY: Float = 0
        for pIdx in 0..<(mgW * mgH) {
            let d = HalfFloat.toFloat(monoNeutralPx[pIdx * 4]) - monoMeanY
            monoVarY += d * d
        }
        let monoStdY = sqrt(monoVarY / Float(mgW * mgH))
        try check(monoStdY > 0.012 && maxMonoRG < 1e-4 && maxMonoGB < 1e-4,
                  "Monochrome grain profile on non-B&W photo produces active silver grain (std=\(monoStdY)) with strictly zero chroma noise (max|R-G|=\(maxMonoRG), max|G-B|=\(maxMonoGB))")

        var portraMonoHi = monoOnColorHiChroma
        portraMonoHi.filmLUT.selectedPresetID = "portra400"
        var portraMonoZero = monoOnColorZeroChroma
        portraMonoZero.filmLUT.selectedPresetID = "portra400"
        let pMonoHiTex = try engine.render(source: mgColorTex, params: portraMonoHi, lut: portraLUT, grainSeed: 777)
        let pMonoZeroTex = try engine.render(source: mgColorTex, params: portraMonoZero, lut: portraLUT, grainSeed: 777)
        var pmHiPx = [UInt16](repeating: 0, count: mgW * mgH * 4)
        var pmZeroPx = [UInt16](repeating: 0, count: mgW * mgH * 4)
        pMonoHiTex.getBytes(&pmHiPx, bytesPerRow: mgW * 8, from: MTLRegionMake2D(0, 0, mgW, mgH), mipmapLevel: 0)
        pMonoZeroTex.getBytes(&pmZeroPx, bytesPerRow: mgW * 8, from: MTLRegionMake2D(0, 0, mgW, mgH), mipmapLevel: 0)
        try check(pmHiPx == pmZeroPx,
                  "Color negative with isMonochrome grain profile ignores non-zero chromaAmount 100% identically on GPU")

        // 12g. Midtone Chromatic Shoulder Identity (`luRaw <= capKnee`) & Full `[0 .. 5.5]` HDR Neutral-Gray White-Balance Invariance
        let skyMidOut = readCenter(try engine.render(source: makeTex(0.2034, 0.2588, 0.3323), params: EditParameters(), lut: nil))
        try check(skyMidOut.b < 0.665 && (skyMidOut.b - skyMidOut.g) < 0.095 && skyMidOut.b > skyMidOut.g + 0.05 && skyMidOut.g > skyMidOut.r + 0.05,
                  "Midtone cobalt sky (luma=0.25) preserves natural cyan-blue ratio without violet luCapped pull-up (\(skyMidOut))")

        let warmCloudOut = readCenter(try engine.render(source: makeTex(0.4529, 0.3411, 0.2229), params: EditParameters(), lut: nil))
        try check(warmCloudOut.r < 0.765 && (warmCloudOut.r - warmCloudOut.g) < 0.105 && warmCloudOut.r > warmCloudOut.g + 0.06 && warmCloudOut.g > warmCloudOut.b + 0.09,
                  "Sunlit warm cloud (luma=0.36) preserves ivory-gold balance without salmon-pink luCapped surge (\(warmCloudOut))")

        let paleCloudOut = readCenter(try engine.render(source: makeTex(0.4255, 0.4517, 0.4111), params: EditParameters(), lut: nil))
        try check((paleCloudOut.g - paleCloudOut.b) < 0.035 && abs(paleCloudOut.g - paleCloudOut.r) < 0.025,
                  "Pale neutral-green cloud transition (luma=0.44) stays smooth without yellow-green contour spike (\(paleCloudOut))")

        // Verify smooth continuity across pos_i == luma zero-crossings from cobalt sky -> neutral cloud -> sunlit warm cloud
        var prevGrad: (r: Float, g: Float, b: Float)?
        for step in 0...8 {
            let t = Float(step) / 8.0
            let linR = 0.2830 + (0.4529 - 0.2830) * t
            let linG = 0.3429 + (0.3411 - 0.3429) * t
            let linB = 0.3925 + (0.2229 - 0.3925) * t
            let cur = readCenter(try engine.render(source: makeTex(linR, linG, linB), params: EditParameters(), lut: nil))
            if let prev = prevGrad {
                let maxStepJump = max(abs(cur.r - prev.r), max(abs(cur.g - prev.g), abs(cur.b - prev.b)))
                try check(maxStepJump < 0.045,
                          "Sky-to-cloud chromatic gradient crosses pos_i==luma smoothly at step \(step) (jump=\(maxStepJump), \(prev) -> \(cur))")
            }
            prevGrad = cur
        }

        // Verify near-neutral HDR (+2 EV) warm & cool clouds never invert channel order across luCapped / dSpill
        let hdrWarmCloud = readCenter(try engine.render(source: makeTex(1.46, 1.40, 1.32), params: EditParameters(), lut: nil))
        let hdrCoolCloud = readCenter(try engine.render(source: makeTex(1.32, 1.40, 1.46), params: EditParameters(), lut: nil))
        try check(hdrWarmCloud.r > hdrWarmCloud.g && hdrWarmCloud.g > hdrWarmCloud.b,
                  "HDR warm cloud (1.46, 1.40, 1.32) preserves R > G > B ordering (\(hdrWarmCloud))")
        try check(hdrCoolCloud.b > hdrCoolCloud.g && hdrCoolCloud.g > hdrCoolCloud.r,
                  "HDR cool cloud (1.32, 1.40, 1.46) preserves B > G > R ordering (\(hdrCoolCloud))")

        // Full [0.0 .. 5.5] neutral gray axis white-balance invariance (including >1.15 HDR emulsion spill onset zone)
        let hdrGrayAxis: [Float] = [0.0, 0.02, 0.08, 0.18, 0.35, 0.65, 1.00, 1.15, 1.25, 1.35, 1.60, 2.00, 2.88, 4.00, 5.50]
        for g in hdrGrayAxis {
            let gOut = readCenter(try engine.render(source: makeTex(g, g, g), params: EditParameters(), lut: nil))
            try check(abs(gOut.r - gOut.g) < 1e-4 && abs(gOut.g - gOut.b) < 1e-4,
                      "Original RAW neutral gray \(g) preserves exact achromatic white balance (|R-G|=\(abs(gOut.r - gOut.g)), |G-B|=\(abs(gOut.g - gOut.b)), out=\(gOut))")
            let dispG = try renderDisplayFragment(input: (g, g, g), isLinear: true, isWideGamutP3: true)
            try check(abs(dispG.r - dispG.g) < 1e-4 && abs(dispG.g - dispG.b) < 1e-4,
                      "wideGamutDisplayPipeline linear neutral gray \(g) preserves exact achromatic white balance (\(dispG))")
        }

        // 12h. One-Click Film Soul (`FilmCharacterRecipe`), `kodakFunSaver800` Frontier Chromaticity, Pre-Curve Vignette Toe, Guided-Filter `scannerTone` & Meniscus `lensCharacter`
        // 12h-1. Full 70-stock FilmCharacterRecipe bounds, Blix reference grain, intra-brand 3-tier ordering & 70-stock ISO grain staircase
        var bxCheckedCount = 0
        var bwGrainCount = 0
        var colorGrainCount = 0
        for stock in CuratedFilmCatalog.allStocks {
            let r = stock.characterRecipe
            try check(r.exposure >= -4.0 && r.exposure <= 4.0
                      && r.contrast >= -1.0 && r.contrast <= 1.0
                      && r.highlights >= -1.0 && r.highlights <= 1.0
                      && r.shadows >= -1.0 && r.shadows <= 1.0
                      && r.scannerTone >= 0.0 && r.scannerTone <= 1.0
                      && r.lensCharacter >= 0.0 && r.lensCharacter <= 1.0
                      && r.vignette >= 0.0 && r.vignette <= 1.0
                      && r.silverDiffusion >= 0.0 && r.silverDiffusion <= 1.0
                      && r.mist >= 0.0 && r.mist <= 1.0
                      && r.fade >= 0.0 && r.fade <= 1.0
                      && r.halation.intensity >= 0.0 && r.halation.intensity <= 1.0
                      && r.halation.threshold >= 0.50 && r.halation.threshold <= 0.98
                      && r.halation.radius >= 0.50 && r.halation.radius <= 3.0
                      && r.grain.profile != .none
                      && r.grain.intensity >= 0.08 && r.grain.intensity <= 0.65
                      && r.grain.size >= 0.25 && r.grain.size <= 2.5
                      && r.grain.roughness >= 0.0 && r.grain.roughness <= 1.0
                      && r.grain.chromaAmount >= 0.0 && r.grain.chromaAmount <= 1.0,
                      "Stock \(stock.id) characterRecipe parameters must lie within legal bounds with active ISO-matched grain (\(r))")
            if stock.brand == "Blix" {
                try check(abs(r.exposure) < 1e-6 && abs(r.contrast) < 1e-6
                          && abs(r.highlights) < 1e-6 && abs(r.shadows) < 1e-6
                          && abs(r.scannerTone) < 1e-6 && abs(r.lensCharacter) < 1e-6
                          && abs(r.vignette) < 1e-6 && abs(r.silverDiffusion) < 1e-6
                          && abs(r.mist) < 1e-6
                          && abs(r.fade) < 1e-6 && abs(r.halation.intensity) < 1e-6,
                          "Blix reference stock \(stock.id) must keep zero tone and zero spatial-optics offsets (\(r))")
                switch stock.id {
                case "blixSlide50":
                    try check(r.grain.profile == .fine100 && abs(r.grain.intensity - 0.08) < 1e-5,
                              "BX50 must carry .fine100 (0.08) grain, got \(r.grain)")
                case "blixNeutral100":
                    try check(r.grain.profile == .fine100 && abs(r.grain.intensity - 0.12) < 1e-5,
                              "BX100 must carry .fine100 (0.12) grain, got \(r.grain)")
                case "blixPrint200":
                    try check(r.grain.profile == .warm200 && abs(r.grain.intensity - 0.18) < 1e-5,
                              "BX200 must carry .warm200 (0.18) grain, got \(r.grain)")
                default:
                    try check(false, "Unexpected Blix stock id \(stock.id)")
                }
                bxCheckedCount += 1
            }
            if stock.category == .blackAndWhite {
                try check(r.grain.profile.isMonochrome && abs(r.grain.chromaAmount) < 1e-6,
                          "B&W stock \(stock.id) must use a monochrome GrainProfile with chromaAmount == 0 (\(r.grain))")
                bwGrainCount += 1
            } else {
                try check(!r.grain.profile.isMonochrome && r.grain.chromaAmount > 0.0,
                          "Color stock \(stock.id) must use a color GrainProfile with chromaAmount > 0 (\(r.grain))")
                colorGrainCount += 1
            }
            // Scheme 2 Orthogonal Layering Gate: all 70/70 stocks keep 100% zero Tone-tab parameters
            try check(abs(r.exposure) < 1e-6
                      && abs(r.contrast) < 1e-6
                      && abs(r.highlights) < 1e-6
                      && abs(r.shadows) < 1e-6
                      && abs(r.scannerTone) < 1e-6
                      && abs(r.fade) < 1e-6
                      && abs(r.mist) < 1e-6,
                      "Stock \(stock.id) must keep all 6 Tone-tab recipe parameters and Black Mist strictly 0.0 (\(r))")
            if stock.brand != "Blix" {
                try check(r.silverDiffusion >= 0.06 && r.silverDiffusion <= 0.45,
                          "Historical stock \(stock.id) must carry datasheet-calibrated Silver Diffusion in [0.06, 0.45] (got \(r.silverDiffusion))")
            }
        }
        try check(bxCheckedCount == 3 && bwGrainCount == 17 && colorGrainCount == 53,
                  "Expected 3 BX + 17 B&W + 53 Color stocks, got BX=\(bxCheckedCount), BW=\(bwGrainCount), Color=\(colorGrainCount)")

        // Intra-brand 3-tier sort order gate across all 7 non-Blix brands:
        // 0 = unbadged color negative / slide / color instant <= 1 = .cinemaNegative <= 2 = kodakFunSaver800 <= 3 = .blackAndWhite
        func expectedSortTier(_ st: CuratedFilmStock) -> Int {
            if st.category == .blackAndWhite { return 3 }
            if st.id == "kodakFunSaver800" { return 2 }
            if st.process == .cinemaNegative { return 1 }
            return 0
        }
        let allCatStocks = CuratedFilmCatalog.allStocks
        try check(allCatStocks.prefix(3).map(\.id) == ["blixNeutral100", "blixPrint200", "blixSlide50"],
                  "Blix reference trio must remain top-pinned as BX100, BX200, BX50")
        var seenBrands: Set<String> = ["Blix"]
        var activeBrand = "Blix"
        var prevTierInBrand = -1
        for st in allCatStocks.dropFirst(3) {
            let tier = expectedSortTier(st)
            if st.brand != activeBrand {
                try check(!seenBrands.contains(st.brand),
                          "Brand \(st.brand) stocks must stay contiguous in CuratedFilmCatalog.allStocks")
                seenBrands.insert(st.brand)
                activeBrand = st.brand
                prevTierInBrand = tier
            } else {
                try check(tier >= prevTierInBrand,
                          "Intra-brand 3-tier sort violation in \(st.brand) at \(st.id) (tier \(tier) after tier \(prevTierInBrand))")
                prevTierInBrand = tier
            }
        }
        try check(seenBrands.count == 8, "Expected 8 contiguous brands in catalog, found \(seenBrands.count)")

        // Strict monotonic ISO grain profile & intensity staircases across Color and B&W benchmarks
        let colorGrainStaircase: [(String, GrainProfile)] = [
            ("velvia50", .fine100),
            ("portra160", .fine100),
            ("kodakGold200", .warm200),
            ("portra400", .medium400),
            ("kodakUltramax400", .medium400),
            ("kodakFunSaver800", .coarse800),
            ("superia1600", .night1600)
        ]
        var prevColorGrainInt: Float = -1.0
        var prevColorGrainID = ""
        for (sid, expProf) in colorGrainStaircase {
            let st = try XCTUnwrapCompat(CuratedFilmCatalog.stock(for: sid), "Missing \(sid)")
            let g = st.characterRecipe.grain
            try check(g.profile == expProf, "Color staircase stock \(sid) expected \(expProf), got \(g.profile)")
            try check(g.intensity > prevColorGrainInt,
                      "Color grain staircase must strictly increase: \(prevColorGrainID)(\(prevColorGrainInt)) -> \(sid)(\(g.intensity))")
            prevColorGrainInt = g.intensity
            prevColorGrainID = sid
        }

        let bwGrainStaircase: [(String, GrainProfile)] = [
            ("ilfordPanF50", .monoFine100),
            ("acros100", .monoFine100),
            ("tmax400", .silverMono),
            ("trix400", .silverMono),
            ("neopan1600", .monoPush1600),
            ("ilfordDelta3200", .monoPush1600)
        ]
        var prevBWGrainInt: Float = -1.0
        var prevBWGrainID = ""
        for (sid, expProf) in bwGrainStaircase {
            let st = try XCTUnwrapCompat(CuratedFilmCatalog.stock(for: sid), "Missing \(sid)")
            let g = st.characterRecipe.grain
            try check(g.profile == expProf && g.profile.isMonochrome && abs(g.chromaAmount) < 1e-6,
                      "B&W staircase stock \(sid) expected monochrome \(expProf) with 0 chroma, got \(g)")
            try check(g.intensity > prevBWGrainInt,
                      "B&W grain staircase must strictly increase: \(prevBWGrainID)(\(prevBWGrainInt)) -> \(sid)(\(g.intensity))")
            prevBWGrainInt = g.intensity
            prevBWGrainID = sid
        }

        let fsStock = try XCTUnwrapCompat(CuratedFilmCatalog.stock(for: "kodakFunSaver800"), "Missing kodakFunSaver800 in catalog")
        let fsRecipe = fsStock.characterRecipe
        try check(fsRecipe.lensCharacter >= 0.55
                  && fsRecipe.vignette >= 0.40
                  && fsRecipe.silverDiffusion >= 0.40
                  && fsRecipe.halation.mode == .bloom && fsRecipe.halation.intensity >= 0.15
                  && fsRecipe.grain.profile == .coarse800 && fsRecipe.grain.intensity > 0.15,
                  "kodakFunSaver800 carries disposable meniscus optics + Silver Diffusion + bloom + coarse800 Optics recipe (\(fsRecipe))")

        // 4-Factor Datasheet Silver Diffusion physical ordering staircase across processes & ISOs
        let silverDiffusionStaircase: [String] = [
            "blixNeutral100",
            "kodachrome25",
            "provia100f",
            "ektar100",
            "portra160",
            "kodakGold200",
            "portra400",
            "kodakUltramax400",
            "fujiEterna500T",
            "superia1600",
            "fujiInstaxColor",
            "kodakFunSaver800",
            "polaroidPX680"
        ]
        var prevDiffVal: Float = -1.0
        var prevDiffID = ""
        for sid in silverDiffusionStaircase {
            let st = try XCTUnwrapCompat(CuratedFilmCatalog.stock(for: sid), "Missing \(sid)")
            let d = st.characterRecipe.silverDiffusion
            try check(d > prevDiffVal,
                      "Silver Diffusion datasheet staircase must strictly increase: \(prevDiffID)(\(prevDiffVal)) -> \(sid)(\(d))")
            prevDiffVal = d
            prevDiffID = sid
        }

        // 12h-2. Kodak consumer trio: FunSaver 800 (baked sunny Frontier .dlut) vs spectral_film_lut Gold 200 & UltraMax 400 (Portra Endura)
        let fsLUT = try XCTUnwrapCompat(catalog.loadLUT(for: "kodakFunSaver800"))
        let goldLUT = try XCTUnwrapCompat(catalog.loadLUT(for: "kodakGold200"))
        let umaxLUT = try XCTUnwrapCompat(catalog.loadLUT(for: "kodakUltramax400"))

        var fsPureP = EditParameters(); fsPureP.filmLUT.selectedPresetID = "kodakFunSaver800"; fsPureP.filmLUT.intensity = 1.0
        var goldPureP = EditParameters(); goldPureP.filmLUT.selectedPresetID = "kodakGold200"; goldPureP.filmLUT.intensity = 1.0
        var umaxPureP = EditParameters(); umaxPureP.filmLUT.selectedPresetID = "kodakUltramax400"; umaxPureP.filmLUT.intensity = 1.0

        let fsMid = readCenter(try engine.render(source: midTex, params: fsPureP, lut: fsLUT))
        let fsShadow = readCenter(try engine.render(source: makeTex(0.03, 0.03, 0.03), params: fsPureP, lut: fsLUT))
        let fsSky = readCenter(try engine.render(source: makeTex(0.10, 0.24, 0.52), params: fsPureP, lut: fsLUT))
        let fsCloud = readCenter(try engine.render(source: makeTex(0.55, 0.58, 0.62), params: fsPureP, lut: fsLUT))
        let fsMidEV = log2(max(extSRGBToLin(lumaOf(fsMid)), 1e-4) / 0.18)
        let fsShadowLuma = lumaOf(fsShadow)
        let fsGB = fsSky.g / max(fsSky.b, 1e-4)
        try check(fsMidEV > 0.18 && fsMidEV < 0.28 && fsShadowLuma > 0.11,
                  "kodakFunSaver800.dlut self-bakes sunny +EV midtones (\(fsMidEV) EV) and airy Frontier shadow toe (luma=\(fsShadowLuma) > 0.11) with Tone=0")
        try check(fsGB >= 0.76 && (fsCloud.r - fsCloud.b) >= 0.05,
                  "kodakFunSaver800 renders turquoise sky (G/B=\(fsGB) >= 0.76) and warm creamy clouds (R-B=\(fsCloud.r - fsCloud.b) >= +0.05, \(fsCloud))")

        let goldSky      = readCenter(try engine.render(source: makeTex(0.10, 0.24, 0.52), params: goldPureP, lut: goldLUT))
        let goldYellow   = readCenter(try engine.render(source: makeTex(0.45, 0.34, 0.08), params: goldPureP, lut: goldLUT))
        let goldRed      = readCenter(try engine.render(source: makeTex(0.45, 0.08, 0.06), params: goldPureP, lut: goldLUT))
        let goldCloud    = readCenter(try engine.render(source: makeTex(0.55, 0.58, 0.62), params: goldPureP, lut: goldLUT))
        let goldDarkBlue = readCenter(try engine.render(source: makeTex(0.047, 0.095, 0.242), params: goldPureP, lut: goldLUT))
        let _ = readCenter(try engine.render(source: makeTex(0.11, 0.18, 0.06), params: goldPureP, lut: goldLUT))
        // Gold 200 / UltraMax 400 character gates are datasheet-derived (spectral_film_lut 0.20.1 on Kodak Portra Endura, see
        // 12h-10). The former hand-written "royal-sapphire UltraMax sky" / "pure b<0.14 amber" thresholds encoded the v0.0.1
        // head_dlut Filmic-inversion defect (saturated single channels lifted onto the print shoulder) and were retired.
        try check(goldYellow.r > goldYellow.g && goldYellow.g > goldYellow.b && (goldYellow.r - goldYellow.b) > 0.35,
                  "kodakGold200 renders warm sunlit amber gold on (0.45,0.34,0.08): \(goldYellow)")
        try check(goldRed.r > 0.65 && (goldRed.r - goldRed.g) > 0.30 && goldRed.g > goldRed.b && abs(goldCloud.r - goldCloud.b) < 0.02,
                  "kodakGold200 renders warm vermilion red with separated dye layers (\(goldRed)) and clean balanced cloud (\(goldCloud))")
        let goldSkyGB = goldSky.g / max(goldSky.b, 1e-4)
        let goldDarkBlueGB = goldDarkBlue.g / max(goldDarkBlue.b, 1e-4)
        let goldDarkBlueRB = goldDarkBlue.r / max(goldDarkBlue.b, 1e-4)
        try check(goldDarkBlueGB >= 0.52 && goldDarkBlue.b <= 0.56 && goldDarkBlueRB <= 0.50,
                  "kodakGold200 renders calm steel-blue twilight/lake on (0.047,0.095,0.242) with zero electric-purple cast (G/B=\(goldDarkBlueGB), R/B=\(goldDarkBlueRB), \(goldDarkBlue))")

        let umaxSky      = readCenter(try engine.render(source: makeTex(0.10, 0.24, 0.52), params: umaxPureP, lut: umaxLUT))
        let umaxDarkBlue = readCenter(try engine.render(source: makeTex(0.047, 0.095, 0.242), params: umaxPureP, lut: umaxLUT))
        let umaxGB = umaxSky.g / max(umaxSky.b, 1e-4)
        let umaxDarkBlueGB = umaxDarkBlue.g / max(umaxDarkBlue.b, 1e-4)
        let umaxDarkBlueRB = umaxDarkBlue.r / max(umaxDarkBlue.b, 1e-4)
        try check(umaxSky.b > umaxSky.g && umaxSky.g > umaxSky.r && umaxGB < fsGB + 0.02 && goldSkyGB > 0.5,
                  "kodakUltramax400 renders a clean blue sky (G/B=\(umaxGB), Gold \(goldSkyGB), FunSaver \(fsGB), \(umaxSky))")
        try check(umaxDarkBlueGB >= 0.52 && umaxDarkBlueRB <= 0.50,
                  "kodakUltramax400 keeps dark storm-cloud/lake (0.047,0.095,0.242) cobalt without purple cast (G/B=\(umaxDarkBlueGB), R/B=\(umaxDarkBlueRB), \(umaxDarkBlue))")

        // Anti-electric-purple dark-blue storm-cloud/lake gate across all 26 regular C-41 color negatives
        let darkBluePatchTex = makeTex(0.047, 0.095, 0.242)
        var regularC41Checked = 0
        for st in CuratedFilmCatalog.allStocks where st.process == .colorNegative && st.id != "lomoRedscale100" {
            regularC41Checked += 1
            let stLUT = try XCTUnwrapCompat(catalog.loadLUT(for: st.id))
            var stP = EditParameters(); stP.filmLUT.selectedPresetID = st.id; stP.filmLUT.intensity = 1.0
            let dbOut = readCenter(try engine.render(source: darkBluePatchTex, params: stP, lut: stLUT))
            let dbGB = dbOut.g / max(dbOut.b, 1e-4)
            try check(dbGB >= 0.52,
                      "C-41 negative \(st.id) dark-blue (0.047,0.095,0.242) avoids electric-purple cast (G/B=\(dbGB) >= 0.52, \(dbOut))")
        }
        try check(regularC41Checked == 26, "Expected 26 regular C-41 colorNegative stocks, checked \(regularC41Checked)")

        // 12h-3. Pre-curve physical Vignette coupling with negative shadow toe on kodakFunSaver800
        let vigW = 192, vigH = 128
        let vigSkyDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: vigW, height: vigH, mipmapped: false)
        vigSkyDesc.usage = [.shaderRead]
        let vigSkyTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: vigSkyDesc))
        var vigSkyPx = [UInt16](repeating: 0, count: vigW * vigH * 4)
        let vr16 = HalfFloat.toBits(0.10), vg16 = HalfFloat.toBits(0.24), vb16 = HalfFloat.toBits(0.52)
        for i in 0..<(vigW * vigH) {
            vigSkyPx[i * 4] = vr16; vigSkyPx[i * 4 + 1] = vg16; vigSkyPx[i * 4 + 2] = vb16; vigSkyPx[i * 4 + 3] = one16
        }
        vigSkyPx.withUnsafeBytes { ptr in
            vigSkyTex.replace(region: MTLRegionMake2D(0, 0, vigW, vigH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: vigW * 8)
        }
        var fsVigP = EditParameters()
        fsVigP.filmLUT.selectedPresetID = "kodakFunSaver800"
        fsVigP.filmLUT.intensity = 1.0
        fsVigP.vignette = 0.45
        let fsVigOut = try engine.render(source: vigSkyTex, params: fsVigP, lut: fsLUT)
        func readPx(_ tex: MTLTexture, _ px: Int, _ py: Int) -> (r: Float, g: Float, b: Float) {
            var p = [UInt16](repeating: 0, count: 4)
            tex.getBytes(&p, bytesPerRow: tex.width * 8, from: MTLRegionMake2D(px, py, 1, 1), mipmapLevel: 0)
            return (HalfFloat.toFloat(p[0]), HalfFloat.toFloat(p[1]), HalfFloat.toFloat(p[2]))
        }
        let vigCtr = readPx(fsVigOut, vigW / 2, vigH / 2)
        let vigCrn = readPx(fsVigOut, 3, 3)
        let rRetainLin = extSRGBToLin(vigCrn.r) / max(extSRGBToLin(vigCtr.r), 1e-5)
        let bRetainLin = extSRGBToLin(vigCrn.b) / max(extSRGBToLin(vigCtr.b), 1e-5)
        try check(lumaOf(vigCrn) < lumaOf(vigCtr) - 0.09 && rRetainLin < bRetainLin - 0.10,
                  "Pre-curve Vignette on kodakFunSaver800 darkens corners into cyan-turquoise negative toe (ctr=\(vigCtr), crn=\(vigCrn), rRetain=\(rRetainLin) < bRetain=\(bRetainLin))")

        // 12h-4. Guided-filter `scannerTone` low-frequency shadow lift: opens dark region > +0.08 sRGB, anchors true blacks (<0.015), preserves micro-texture & zero step-edge halo
        let stW = 256, stH = 128
        let stDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: stW, height: stH, mipmapped: false)
        stDesc.usage = [.shaderRead]
        let stTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: stDesc))
        var stBytes = [UInt16](repeating: 0, count: stW * stH * 4)
        let yakBlack16 = HalfFloat.toBits(0.003), loDark16 = HalfFloat.toBits(0.020), hiDark16 = HalfFloat.toBits(0.030), skyBright16 = HalfFloat.toBits(0.85)
        for y in 0..<stH {
            let darkVal = ((y / 2) % 2 == 0) ? loDark16 : hiDark16
            for x in 0..<stW {
                let isYakBlack = abs(x - 20) <= 2 && abs(y - 64) <= 2
                let v = isYakBlack ? yakBlack16 : ((x < stW / 2) ? darkVal : skyBright16)
                let i = (y * stW + x) * 4
                stBytes[i] = v; stBytes[i + 1] = v; stBytes[i + 2] = v; stBytes[i + 3] = one16
            }
        }
        stBytes.withUnsafeBytes { ptr in
            stTex.replace(region: MTLRegionMake2D(0, 0, stW, stH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: stW * 8)
        }
        let stOffTex = try engine.render(source: stTex, params: EditParameters(), lut: nil)
        var stOnP = EditParameters()
        stOnP.scannerTone = 0.60
        let stOnTex = try engine.render(source: stTex, params: stOnP, lut: nil)

        let yakOff = lumaOf(readPx(stOffTex, 20, 64))
        let yakOn  = lumaOf(readPx(stOnTex, 20, 64))
        let darkOffLo = lumaOf(readPx(stOffTex, 64, 60)), darkOffHi = lumaOf(readPx(stOffTex, 64, 62))
        let darkOnLo  = lumaOf(readPx(stOnTex, 64, 60)),  darkOnHi  = lumaOf(readPx(stOnTex, 64, 62))
        let darkMeanOff = 0.5 * (darkOffLo + darkOffHi)
        let darkMeanOn  = 0.5 * (darkOnLo + darkOnHi)
        let microContrastOff = abs(darkOffHi - darkOffLo)
        let microContrastOn  = abs(darkOnHi - darkOnLo)
        let nearEdgeDarkOn   = 0.5 * (lumaOf(readPx(stOnTex, 124, 60)) + lumaOf(readPx(stOnTex, 124, 62)))
        let nearEdgeBrightOn = lumaOf(readPx(stOnTex, 131, 61))
        let interiorBrightOn = lumaOf(readPx(stOnTex, 200, 61))
        try check(yakOff < 0.015 && yakOn < 0.025 && abs(yakOn - yakOff) < 0.003,
                  "scannerTone=0.60 blackAnchor keeps true black patch (<0.015) solid and unwashed (\(yakOff) -> \(yakOn))")
        try check(darkMeanOn > darkMeanOff + 0.08,
                  "scannerTone=0.60 lifts low-frequency dark region by > +0.08 sRGB (\(darkMeanOff) -> \(darkMeanOn))")
        try check(microContrastOn >= microContrastOff * 0.95,
                  "scannerTone=0.60 preserves local shadow micro-texture contrast without muddy flattening (\(microContrastOff) -> \(microContrastOn))")
        try check(abs(nearEdgeDarkOn - darkMeanOn) < 0.035 && nearEdgeBrightOn <= interiorBrightOn + 0.015,
                  "2nd-order guided-filter scannerTone produces zero step-edge halo (darkEdge=\(nearEdgeDarkOn) vs \(darkMeanOn), brightEdge=\(nearEdgeBrightOn) vs \(interiorBrightOn))")

        // 12h-4b. Saturated Red & Blue protection + strict monotonicity under `scannerTone` (0.5 / 1.0) and `shadows` (+0.5 / +1.0)
        func makeSolidLinearTex(_ r: Float, _ g: Float, _ b: Float, size: Int = 64) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: size, height: size, mipmapped: false)
            d.usage = [.shaderRead]
            let t = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: d))
            let r16 = HalfFloat.toBits(r), g16 = HalfFloat.toBits(g), b16 = HalfFloat.toBits(b)
            var bytes = [UInt16](repeating: 0, count: size * size * 4)
            for p in 0..<(size * size) {
                bytes[p * 4] = r16; bytes[p * 4 + 1] = g16; bytes[p * 4 + 2] = b16; bytes[p * 4 + 3] = one16
            }
            bytes.withUnsafeBytes { ptr in
                t.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: size * 8)
            }
            return t
        }
        // Bright saturated red (sRGB ~0.85 -> lin ~0.69) and bright saturated blue (sRGB ~0.85 -> lin ~0.69)
        let vividRedTex  = try makeSolidLinearTex(0.69, 0.004, 0.004)
        let vividBlueTex = try makeSolidLinearTex(0.004, 0.007, 0.69)
        let redBasePx  = readPx(try engine.render(source: vividRedTex, params: EditParameters(), lut: nil), 32, 32)
        let blueBasePx = readPx(try engine.render(source: vividBlueTex, params: EditParameters(), lut: nil), 32, 32)
        for stVal: Float in [0.50, 1.00] {
            var pST = EditParameters(); pST.scannerTone = stVal
            let rPx = readPx(try engine.render(source: vividRedTex, params: pST, lut: nil), 32, 32)
            let bPx = readPx(try engine.render(source: vividBlueTex, params: pST, lut: nil), 32, 32)
            try check(rPx.r < 0.99 && abs(rPx.r - redBasePx.r) < 0.015,
                      "12h-4b scannerTone=\(stVal) does not blow up bright saturated red (base=\(redBasePx.r) -> \(rPx.r))")
            try check(bPx.b < 0.99 && abs(bPx.b - blueBasePx.b) < 0.015,
                      "12h-4b scannerTone=\(stVal) does not blow up bright saturated blue (base=\(blueBasePx.b) -> \(bPx.b))")
        }
        for shVal: Float in [0.50, 1.00] {
            var pSH = EditParameters(); pSH.shadows = shVal
            let rPx = readPx(try engine.render(source: vividRedTex, params: pSH, lut: nil), 32, 32)
            let bPx = readPx(try engine.render(source: vividBlueTex, params: pSH, lut: nil), 32, 32)
            try check(rPx.r < 0.99 && abs(rPx.r - redBasePx.r) < 0.015,
                      "12h-4b shadows=+\(shVal) does not blow up bright saturated red (base=\(redBasePx.r) -> \(rPx.r))")
            try check(bPx.b < 0.99 && abs(bPx.b - blueBasePx.b) < 0.015,
                      "12h-4b shadows=+\(shVal) does not blow up bright saturated blue (base=\(blueBasePx.b) -> \(bPx.b))")
        }

        // Strict monotonicity across saturated red & blue ramps (sRGB ~0.05..0.95 -> linear 0.004..0.89) at scannerTone=1.0 & shadows=+1.0
        let rampSteps: [Float] = stride(from: 0.05, through: 0.95, by: 0.05).map { Float($0) }
        func srgbToLinV(_ s: Float) -> Float {
            s <= 0.04045 ? (s / 12.92) : pow((s + 0.055) / 1.055, 2.4)
        }
        for (modeLabel, modeParams): (String, EditParameters) in [
            ("scannerTone=1.0", { var p = EditParameters(); p.scannerTone = 1.0; return p }()),
            ("shadows=+1.0",    { var p = EditParameters(); p.shadows = 1.0; return p }())
        ] {
            var prevR: Float = -1
            var prevB: Float = -1
            for sVal in rampSteps {
                let lin = srgbToLinV(sVal)
                let rTex = try makeSolidLinearTex(lin, 0.003, 0.003, size: 32)
                let bTex = try makeSolidLinearTex(0.003, 0.003, lin, size: 32)
                let rOut = readPx(try engine.render(source: rTex, params: modeParams, lut: nil), 16, 16).r
                let bOut = readPx(try engine.render(source: bTex, params: modeParams, lut: nil), 16, 16).b
                try check(rOut >= prevR - 1e-4 && rOut < 0.995,
                          "12h-4b \(modeLabel) red ramp strictly monotonic & unclipped at sRGB=\(sVal) (\(prevR) -> \(rOut))")
                try check(bOut >= prevB - 1e-4 && bOut < 0.995,
                          "12h-4b \(modeLabel) blue ramp strictly monotonic & unclipped at sRGB=\(sVal) (\(prevB) -> \(bOut))")
                prevR = rOut
                prevB = bOut
            }
        }

        // 12h-5. Meniscus `lensCharacter` single-element optics: center alignment vs outer-corner lateral R/B dispersion & softening
        let lcSize = 256
        let lcDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: lcSize, height: lcSize, mipmapped: false)
        lcDesc.usage = [.shaderRead]
        let lcTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: lcDesc))
        var lcBytes = [UInt16](repeating: 0, count: lcSize * lcSize * 4)
        let lcBg16 = HalfFloat.toBits(0.008), lcSpot16 = HalfFloat.toBits(0.90)
        let ctrPos = 128, crnPos = 232 // corner spot at (232,232) => rNorm = 104/128 = 0.8125 > 0.75
        for y in 0..<lcSize {
            for x in 0..<lcSize {
                let isCtrSpot = abs(x - ctrPos) <= 2 && abs(y - ctrPos) <= 2
                let isCrnSpot = abs(x - crnPos) <= 2 && abs(y - crnPos) <= 2
                let v = (isCtrSpot || isCrnSpot) ? lcSpot16 : lcBg16
                let i = (y * lcSize + x) * 4
                lcBytes[i] = v; lcBytes[i + 1] = v; lcBytes[i + 2] = v; lcBytes[i + 3] = one16
            }
        }
        lcBytes.withUnsafeBytes { ptr in
            lcTex.replace(region: MTLRegionMake2D(0, 0, lcSize, lcSize), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: lcSize * 8)
        }
        let lcOffTex = try engine.render(source: lcTex, params: EditParameters(), lut: nil)
        var lcOnP = EditParameters()
        lcOnP.lensCharacter = 0.75
        let lcOnTex = try engine.render(source: lcTex, params: lcOnP, lut: nil)

        let ctrInwardOn = readPx(lcOnTex, ctrPos - 3, ctrPos - 3)
        let crnInwardOn = readPx(lcOnTex, crnPos - 3, crnPos - 3)
        let crnOutwardOn = readPx(lcOnTex, crnPos + 3, crnPos + 3)
        let crnEdgeSlopeOff = lumaOf(readPx(lcOffTex, crnPos + 2, crnPos + 2)) - lumaOf(readPx(lcOffTex, crnPos + 3, crnPos + 3))
        let crnEdgeSlopeOn  = lumaOf(readPx(lcOnTex, crnPos + 2, crnPos + 2)) - lumaOf(readPx(lcOnTex, crnPos + 3, crnPos + 3))
        let cornerRBDispersion = abs((crnInwardOn.r - crnInwardOn.b) - (crnOutwardOn.r - crnOutwardOn.b))
        try check(abs(ctrInwardOn.r - ctrInwardOn.b) < 0.005,
                  "lensCharacter=0.75 keeps optical center free of lateral chromatic dispersion (\(ctrInwardOn))")
        try check(cornerRBDispersion > 0.10 && crnEdgeSlopeOn < crnEdgeSlopeOff - 0.15,
                  "lensCharacter=0.75 induces outer-corner lateral R/B chromatic dispersion (\(cornerRBDispersion)) and field-curvature edge softening (\(crnEdgeSlopeOff) -> \(crnEdgeSlopeOn))")

        // 12h-6. Full Color Catalog Pairwise Distinctness Gate (all 53 color stocks = 50 color .dlut + 3 built-in BX => 1,378 pairs on 16^3 = 4,096 grid)
        let colorStocks = CuratedFilmCatalog.allStocks.filter { $0.category == .color }
        try check(colorStocks.count == 53, "Expected 53 color stocks (50 color .dlut + 3 BX), got \(colorStocks.count)")
        let sampleCoords: [Int] = Array(stride(from: 0, to: 48, by: 3)) // 16^3 = 4,096 voxels across [0, 8.0] P3 shaper cube
        var colorGridSamples: [[Float]] = []
        colorGridSamples.reserveCapacity(colorStocks.count)
        var stockIndexByID: [String: Int] = [:]
        for (idx, st) in colorStocks.enumerated() {
            stockIndexByID[st.id] = idx
            let cLUT = try XCTUnwrapCompat(catalog.loadLUT(for: st.id))
            var vec = [Float]()
            vec.reserveCapacity(4096 * 3)
            for bz in sampleCoords {
                let zOff = bz * 48 * 48
                for gy in sampleCoords {
                    let yOff = zOff + gy * 48
                    for rx in sampleCoords {
                        let px = cLUT.data[yOff + rx]
                        vec.append(px.x)
                        vec.append(px.y)
                        vec.append(px.z)
                    }
                }
            }
            colorGridSamples.append(vec)
        }
        func pairwiseMeanL1(_ aIdx: Int, _ bIdx: Int) -> Float {
            let va = colorGridSamples[aIdx], vb = colorGridSamples[bIdx]
            var sum: Float = 0
            for k in 0..<va.count {
                sum += abs(va[k] - vb[k])
            }
            return sum / Float(va.count)
        }
        var globalMinPairL1: Float = 999.0
        var globalMinPairNames = ""
        // Documented same-family cinema siblings on the same print (see bake-spectral-dluts.swift) use a 0.008 floor:
        // Kodak Vision3 50D/250D/500T on 2383, and Fuji Eterna 500T / Eterna Vivid 500T on Eterna-CP 3513DI.
        let cineSiblingGroups: [Set<String>] = [
            ["kodakVision3_50D", "kodakVision3_250D", "kodakVision3_500T"], ["fujiEterna500T", "fujiEternaVivid500T"]
        ]
        for i in 0..<colorStocks.count {
            for j in (i + 1)..<colorStocks.count {
                let d = pairwiseMeanL1(i, j)
                if cineSiblingGroups.contains(where: { $0.contains(colorStocks[i].id) && $0.contains(colorStocks[j].id) }) {
                    try check(d >= 0.008, "Cinema sibling pair \(colorStocks[i].id)<->\(colorStocks[j].id) mean L1 \(d) < 0.008")
                    continue
                }
                if d < globalMinPairL1 {
                    globalMinPairL1 = d
                    globalMinPairNames = "\(colorStocks[i].id)<->\(colorStocks[j].id)"
                }
            }
        }
        try check(globalMinPairL1 >= 0.012,
                  "All \(colorStocks.count * (colorStocks.count - 1) / 2) color stock pairs (including 3 BX + 50 color .dlut) must maintain mean L1 >= 0.012 (min=\(globalMinPairL1) on \(globalMinPairNames))")

        let fsIdx   = try XCTUnwrapCompat(stockIndexByID["kodakFunSaver800"])
        let goldIdx = try XCTUnwrapCompat(stockIndexByID["kodakGold200"])
        let umaxIdx = try XCTUnwrapCompat(stockIndexByID["kodakUltramax400"])
        let l1FunGold = pairwiseMeanL1(fsIdx, goldIdx)
        let l1GoldUmax = pairwiseMeanL1(goldIdx, umaxIdx)
        let l1FunUmax = pairwiseMeanL1(fsIdx, umaxIdx)
        // Gold 200 & UltraMax 400 are sibling Kodak consumer emulsions whose published datasheets are genuinely close;
        // per the Arch C rule they are never hand-pushed apart, so they only need the catalog-wide 0.012 floor.
        try check(l1FunGold >= 0.060 && l1GoldUmax >= 0.012 && l1FunUmax >= 0.060,
                  "Kodak consumer trio pairwise L1 separation: Fun<->Gold=\(l1FunGold) (>=0.060), Gold<->UltraMax=\(l1GoldUmax) (>=0.012), Fun<->UltraMax=\(l1FunUmax) (>=0.060)")

        // 12h-7. Legacy EditParameters JSON omitting scannerTone, lensCharacter & filmLUT defaults cleanly
        let legacyMinimalEdits = try JSONDecoder().decode(EditParameters.self, from: #"{"exposure":0.25}"#.data(using: .utf8)!)
        try check(abs(legacyMinimalEdits.exposure - 0.25) < 1e-6
                  && abs(legacyMinimalEdits.scannerTone) < 1e-6
                  && abs(legacyMinimalEdits.lensCharacter) < 1e-6
                  && abs(legacyMinimalEdits.filmLUT.intensity - 1.0) < 1e-6,
                  "Legacy minimal EditParameters JSON decodes scannerTone=0, lensCharacter=0, filmLUT.intensity=1.0")

        // 12h-8. Empirical Measured-Target Fidelity Gate (`Ref64` unclipped midtone [0.05, 0.30, 0.55, 0.80]^3 when `scripts/empirical-spectral-params.json` is present)
        struct EmpiricalRefStock: Decodable {
            let id: String
            let refTargetSRGB: [Double]
        }
        struct EmpiricalRefPayload: Decodable {
            let refGridSRGB: [Double]
            let stocks: [EmpiricalRefStock]
        }
        let empiricalJSONURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("scripts/empirical-spectral-params.json")
        if FileManager.default.fileExists(atPath: empiricalJSONURL.path) {
            let empData = try Data(contentsOf: empiricalJSONURL)
            let empPayload = try JSONDecoder().decode(EmpiricalRefPayload.self, from: empData)
            try check(empPayload.refGridSRGB.count == 4, "Expected 4-point Ref64 grid in empirical-spectral-params.json")

            func srgbToLinD(_ c: Double) -> Double {
                let a = abs(c)
                let lin = (a <= 0.04045) ? (a / 12.92) : pow((a + 0.055) / 1.055, 2.4)
                return (c < 0.0) ? -lin : lin
            }
            func linToSRGBD(_ c: Double) -> Double {
                let a = abs(c)
                let enc = (a <= 0.0031308) ? (12.92 * a) : (1.055 * pow(a, 1.0 / 2.4) - 0.055)
                return (c < 0.0) ? -enc : enc
            }
            func shaperD(_ c: Double) -> Double {
                let cp = min(max(c, 0.0), 8.0)
                return pow((cp / (cp + 0.18)) * (8.18 / 8.0), 0.65)
            }
            let mP3ToSRGBD = simd_double3x3(rows: [
                SIMD3<Double>( 1.2249401, -0.2249401, 0.0),
                SIMD3<Double>(-0.0420569,  1.0420569, 0.0),
                SIMD3<Double>(-0.0196376, -0.0786360, 1.0982736)
            ])
            let mSRGBToP3D = mP3ToSRGBD.inverse

            var ref64LinPts: [SIMD3<Double>] = []
            ref64LinPts.reserveCapacity(64)
            for sb in empPayload.refGridSRGB {
                for sg in empPayload.refGridSRGB {
                    for sr in empPayload.refGridSRGB {
                        ref64LinPts.append(SIMD3<Double>(srgbToLinD(sr), srgbToLinD(sg), srgbToLinD(sb)))
                    }
                }
            }
            try check(ref64LinPts.count == 64, "Expected 64 Ref64 grid points")

            // Build a single 512x8 mosaic (64 uniform 8x8 blocks) to verify end-to-end GPU blix_process parity alongside exact tetrahedral LUT3D evaluation
            let mosW = 512, mosH = 8
            let mosDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: mosW, height: mosH, mipmapped: false)
            mosDesc.usage = [.shaderRead]
            let mosTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: mosDesc))
            var mosBytes = [UInt16](repeating: 0, count: mosW * mosH * 4)
            let alphaOne16 = HalfFloat.toBits(1.0)
            for q in 0..<64 {
                let pt = ref64LinPts[q]
                let r16 = HalfFloat.toBits(Float(pt.x))
                let g16 = HalfFloat.toBits(Float(pt.y))
                let b16 = HalfFloat.toBits(Float(pt.z))
                for py in 0..<mosH {
                    for px in (q * 8)..<((q + 1) * 8) {
                        let idx = (py * mosW + px) * 4
                        mosBytes[idx] = r16; mosBytes[idx + 1] = g16; mosBytes[idx + 2] = b16; mosBytes[idx + 3] = alphaOne16
                    }
                }
            }
            mosBytes.withUnsafeBytes { ptr in
                mosTex.replace(region: MTLRegionMake2D(0, 0, mosW, mosH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: mosW * 8)
            }

            func evalTetSRGB(_ lut: LUT3D, _ p3In: SIMD3<Double>) -> SIMD3<Double> {
                let sz = lut.size
                let maxIdx = Double(sz - 1)
                let pos = SIMD3<Double>(shaperD(p3In.x), shaperD(p3In.y), shaperD(p3In.z)) * maxIdx
                let i0x = min(Int(floor(pos.x)), sz - 1)
                let i0y = min(Int(floor(pos.y)), sz - 1)
                let i0z = min(Int(floor(pos.z)), sz - 1)
                let i1x = min(i0x + 1, sz - 1)
                let i1y = min(i0y + 1, sz - 1)
                let i1z = min(i0z + 1, sz - 1)
                let fx = pos.x - Double(i0x)
                let fy = pos.y - Double(i0y)
                let fz = pos.z - Double(i0z)
                func vox(_ rx: Int, _ gy: Int, _ bz: Int) -> SIMD3<Double> {
                    let v = lut.data[rx + gy * sz + bz * sz * sz]
                    return SIMD3<Double>(Double(v.x), Double(v.y), Double(v.z))
                }
                let c000 = vox(i0x, i0y, i0z)
                let c111 = vox(i1x, i1y, i1z)
                let p3SRGB: SIMD3<Double>
                if fx >= fy {
                    if fy >= fz {
                        let c1 = vox(i1x, i0y, i0z), c2 = vox(i1x, i1y, i0z)
                        p3SRGB = c000 + fx * (c1 - c000) + fy * (c2 - c1) + fz * (c111 - c2)
                    } else if fx >= fz {
                        let c1 = vox(i1x, i0y, i0z), c2 = vox(i1x, i0y, i1z)
                        p3SRGB = c000 + fx * (c1 - c000) + fz * (c2 - c1) + fy * (c111 - c2)
                    } else {
                        let c1 = vox(i0x, i0y, i1z), c2 = vox(i1x, i0y, i1z)
                        p3SRGB = c000 + fz * (c1 - c000) + fx * (c2 - c1) + fy * (c111 - c2)
                    }
                } else {
                    if fz >= fy {
                        let c1 = vox(i0x, i0y, i1z), c2 = vox(i0x, i1y, i1z)
                        p3SRGB = c000 + fz * (c1 - c000) + fy * (c2 - c1) + fx * (c111 - c2)
                    } else if fz >= fx {
                        let c1 = vox(i0x, i1y, i0z), c2 = vox(i0x, i1y, i1z)
                        p3SRGB = c000 + fy * (c1 - c000) + fz * (c2 - c1) + fx * (c111 - c2)
                    } else {
                        let c1 = vox(i0x, i1y, i0z), c2 = vox(i1x, i1y, i0z)
                        p3SRGB = c000 + fy * (c1 - c000) + fx * (c2 - c1) + fz * (c111 - c2)
                    }
                }
                let p3Lin = SIMD3<Double>(srgbToLinD(p3SRGB.x), srgbToLinD(p3SRGB.y), srgbToLinD(p3SRGB.z))
                let sLin = mP3ToSRGBD * p3Lin
                return SIMD3<Double>(linToSRGBD(sLin.x), linToSRGBD(sLin.y), linToSRGBD(sLin.z))
            }

            var tetL1List: [Double] = []
            var gpuL1List: [Double] = []
            var worstTet = ("", 0.0)
            var worstGPU = ("", 0.0)
            var mosOutRow = [UInt16](repeating: 0, count: mosW * 4)

            for rec in empPayload.stocks where !rec.refTargetSRGB.isEmpty {
                try check(rec.refTargetSRGB.count == 192, "Stock \(rec.id) Ref64 must contain 192 floats")
                let cLUT = try XCTUnwrapCompat(catalog.loadLUT(for: rec.id), "Missing LUT for empirical stock \(rec.id)")
                var stP = EditParameters()
                stP.filmLUT.selectedPresetID = rec.id
                stP.filmLUT.intensity = 1.0
                let gpuOutTex = try engine.render(source: mosTex, params: stP, lut: cLUT)
                gpuOutTex.getBytes(&mosOutRow, bytesPerRow: mosW * 8, from: MTLRegionMake2D(0, 4, mosW, 1), mipmapLevel: 0)

                var sumTet = 0.0
                var sumGPU = 0.0
                for q in 0..<64 {
                    let p3In = simd_clamp(mSRGBToP3D * ref64LinPts[q], SIMD3<Double>(repeating: 0.0), SIMD3<Double>(repeating: 8.0))
                    let predTet = evalTetSRGB(cLUT, p3In)
                    let tr = rec.refTargetSRGB[q * 3]
                    let tg = rec.refTargetSRGB[q * 3 + 1]
                    let tb = rec.refTargetSRGB[q * 3 + 2]
                    sumTet += abs(predTet.x - tr) + abs(predTet.y - tg) + abs(predTet.z - tb)

                    let cIdx = (q * 8 + 4) * 4
                    let gr = Double(HalfFloat.toFloat(mosOutRow[cIdx]))
                    let gg = Double(HalfFloat.toFloat(mosOutRow[cIdx + 1]))
                    let gb = Double(HalfFloat.toFloat(mosOutRow[cIdx + 2]))
                    sumGPU += abs(gr - tr) + abs(gg - tg) + abs(gb - tb)
                }
                let meanTet = sumTet / 192.0
                let meanGPU = sumGPU / 192.0
                try check(meanTet <= 0.016 && meanGPU <= 0.016,
                          "Empirical stock \(rec.id) Ref64 midtone Mean L1 must stay <= 0.016 (tet=\(meanTet), gpu=\(meanGPU))")
                tetL1List.append(meanTet)
                gpuL1List.append(meanGPU)
                if meanTet > worstTet.1 { worstTet = (rec.id, meanTet) }
                if meanGPU > worstGPU.1 { worstGPU = (rec.id, meanGPU) }
            }
            try check(tetL1List.count == 66, "Expected 66 empirical Ref64 stocks, verified \(tetL1List.count)")
            let medTet = tetL1List.sorted()[tetL1List.count / 2]
            let medGPU = gpuL1List.sorted()[gpuL1List.count / 2]
            try check(medTet < 0.008 && medGPU < 0.008,
                      "66-stock empirical Ref64 median Mean L1 must stay < 0.008 (tet=\(medTet), gpu=\(medGPU))")
            print(String(
                format: "       [Ref64 66-Stock Empirical Fidelity] Tet median=%.5f (worst %@=%.5f <=0.016) | GPU median=%.5f (worst %@=%.5f <=0.016)",
                medTet, worstTet.0, worstTet.1, medGPU, worstGPU.0, worstGPU.1
            ))
        }

        // 12h-9. All-70 (67 .dlut + 3 built-in) Neutral-Gray Per-Channel Monotonicity & Highlight Slope Continuity Gate
        try verifyDLUTMonotonicityAndSlopeContinuity(catalog: catalog)

        // 12h-10. Saturated-Primary Tonal Gradation Gate (no single-channel print-shoulder plateau on vivid subjects)
        try verifySaturatedPrimaryGradation(catalog: catalog)

        print("[PASS] 12. Hybrid Empirical-Spectral 70-Stock flags=1 Display P3 HDR Engine, One-Click Film Soul, De-Digital Optics, Wide-Gamut P3 Display & Codable Safety")
    }

    static func verifyDLUTMonotonicityAndSlopeContinuity(catalog: CuratedFilmCatalog) throws {
        func srgbToLin(_ c: Double) -> Double {
            let a = abs(c)
            let lin = (a <= 0.04045) ? (a / 12.92) : pow((a + 0.055) / 1.055, 2.4)
            return (c < 0.0) ? -lin : lin
        }
        func linToSRGB(_ c: Double) -> Double {
            let a = abs(c)
            let enc = (a <= 0.0031308) ? (12.92 * a) : (1.055 * pow(a, 1.0 / 2.4) - 0.055)
            return (c < 0.0) ? -enc : enc
        }
        let mP3ToSRGB = simd_double3x3(rows: [
            SIMD3<Double>( 1.2249401, -0.2249401, 0.0),
            SIMD3<Double>(-0.0420569,  1.0420569, 0.0),
            SIMD3<Double>(-0.0196376, -0.0786360, 1.0982736)
        ])
        func evalGraySRGB(_ lut: LUT3D, _ e: Double) -> SIMD3<Double> {
            let cp = min(max(e, 0.0), 8.0)
            let u = cp <= 0.0 ? 0.0 : pow((cp / (cp + 0.18)) * (8.18 / 8.0), 0.65)
            let sz = lut.size
            let pos = u * Double(sz - 1)
            let i0 = min(Int(floor(pos)), sz - 1)
            let i1 = min(i0 + 1, sz - 1)
            let f = pos - Double(i0)
            let v0 = lut.data[i0 + i0 * sz + i0 * sz * sz]
            let v1 = lut.data[i1 + i1 * sz + i1 * sz * sz]
            let p3s = SIMD3<Double>(
                Double(v0.x) * (1.0 - f) + Double(v1.x) * f,
                Double(v0.y) * (1.0 - f) + Double(v1.y) * f,
                Double(v0.z) * (1.0 - f) + Double(v1.z) * f
            )
            let sLin = mP3ToSRGB * SIMD3<Double>(srgbToLin(p3s.x), srgbToLin(p3s.y), srgbToLin(p3s.z))
            return SIMD3<Double>(linToSRGB(sLin.x), linToSRGB(sLin.y), linToSRGB(sLin.z))
        }

        let refit20: Set<String> = [
            "kodakVision3_50D", "fuji160c", "rolleiIR400",
            "kodachrome25", "agfaUltra100", "provia100f", "agfavista200",
            "ektachrome100", "kodachrome64", "astia100f", "agfaVista100",
            "fujiNatura1600", "kodakEktachromeE100", "kodakUltramax400", "sensia100",
            "kodakVericolor160", "elitechrome200", "agfaPrecisa100", "lomoXPro200", "fujiC200"
        ]
        var grayEs: [Double] = [0.0]
        let nLog = 64
        let eMin = 0.05, eMax = 8.0
        for k in 0..<nLog {
            let t = Double(k) / Double(nLog - 1)
            grayEs.append(eMin * pow(eMax / eMin, t))
        }
        let lumaW = SIMD3<Double>(0.2126, 0.7152, 0.0722)

        var checkedCount = 0
        var worstStepAll = ("", 0.0)
        var worstRatioAll = ("", 0.0)

        for st in CuratedFilmCatalog.allStocks {
            checkedCount += 1
            let lut = try XCTUnwrapCompat(catalog.loadLUT(for: st.id), "Missing LUT for \(st.id)")
            let pts = grayEs.map { evalGraySRGB(lut, $0) }
            let lums = pts.map { simd_dot($0, lumaW) }

            // Full-range E in [0..8.0] scalar luma monotonicity
            var minLumaStep = Double.greatestFiniteMagnitude
            for i in 1..<lums.count {
                minLumaStep = min(minLumaStep, lums[i] - lums[i - 1])
            }
            try check(minLumaStep >= -0.0005,
                      "12h-9 \(st.id) neutral-gray luma must be monotonic across E in [0..8.0] (minDeltaL=\(minLumaStep))")

            // Per-channel monotonicity across E in [0.05..8.0]
            var minChStep = Double.greatestFiniteMagnitude
            var maxCumDrop = 0.0
            var runMax = pts[1]
            for i in 2..<pts.count {
                let d = pts[i] - pts[i - 1]
                minChStep = min(minChStep, min(d.x, min(d.y, d.z)))
                runMax = simd_max(runMax, pts[i])
                let drop = runMax - pts[i]
                maxCumDrop = max(maxCumDrop, max(drop.x, max(drop.y, drop.z)))
            }
            let isRefit = refit20.contains(st.id)
            let stepFloor = isRefit ? -0.0015 : -0.0035
            let cumCeil = isRefit ? 0.0015 : 0.0055
            try check(minChStep >= stepFloor && maxCumDrop <= cumCeil,
                      "12h-9 \(st.id) per-channel neutral monotonicity failed (minStep=\(minChStep) >= \(stepFloor), cumDrop=\(maxCumDrop) <= \(cumCeil))")

            // Highlight slope continuity: max dL/dEV in E in [0.72..1.35] vs pre-slope in E in [0.50..0.72]
            let preIndices = grayEs.indices.filter { grayEs[$0] >= 0.50 && grayEs[$0] <= 0.72 }
            let hiIndices = grayEs.indices.filter { grayEs[$0] >= 0.72 && grayEs[$0] <= 1.35 }
            let preSlope = (lums[preIndices.last!] - lums[preIndices.first!]) / log2(grayEs[preIndices.last!] / grayEs[preIndices.first!])
            var maxHiSlope = 0.0
            for k in 0..<(hiIndices.count - 1) {
                let i0 = hiIndices[k], i1 = hiIndices[k + 1]
                let sl = (lums[i1] - lums[i0]) / log2(grayEs[i1] / grayEs[i0])
                if sl > maxHiSlope { maxHiSlope = sl }
            }
            let slopeRatio = maxHiSlope / max(preSlope, 0.08)
            let ratioCeil = isRefit ? 1.80 : 1.85
            try check(slopeRatio <= ratioCeil,
                      "12h-9 \(st.id) highlight slope cliff detected across E in [0.72..1.35] (ratio=\(slopeRatio) <= \(ratioCeil), pre=\(preSlope), hiMax=\(maxHiSlope))")

            if minChStep < worstStepAll.1 { worstStepAll = (st.id, minChStep) }
            if slopeRatio > worstRatioAll.1 { worstRatioAll = (st.id, slopeRatio) }
        }
        try check(checkedCount == 70, "12h-9 expected 70 catalog stocks (67 .dlut + 3 built-in), checked \(checkedCount)")
        print(String(
            format: "       [70-Stock Shoulder Continuity] Worst chStep=%@ (%.5f) | Worst slopeRatio=%@ (%.3fx <=1.85x)",
            worstStepAll.0, worstStepAll.1, worstRatioAll.0, worstRatioAll.1
        ))
    }

    /// 12h-10: For every color `flags=1` stock, a saturated subject ramped over +/-1 EV around a typical exposure must keep
    /// a real fraction of the neutral-gray luminance gradation. Catches single-channel print-shoulder plateaus where vivid
    /// reds/blues collapse into flat posterized blobs (v0.0.1 `head_dlut` Filmic-inversion defect: Gold 200 red jacket
    /// on _GOO4168 kept only ~45% of its gradation). Threshold calibrated from the 46 measured RawTherapee HaldCLUT stocks.
    static func verifySaturatedPrimaryGradation(catalog: CuratedFilmCatalog) throws {
        func srgbToLin(_ c: Float) -> Float {
            let a = abs(c); let l = (a <= 0.04045) ? (a / 12.92) : pow((a + 0.055) / 1.055, 2.4); return c < 0 ? -l : l
        }
        func linToSRGB(_ c: Float) -> Float {
            let a = max(c, 0); return (a <= 0.0031308) ? (12.92 * a) : (1.055 * pow(a, 1.0 / 2.4) - 0.055)
        }
        func evalLuma(_ lut: LUT3D, _ lin: SIMD3<Float>) -> Float {
            let p3 = SIMD3<Float>(
                0.822462 * lin.x + 0.177538 * lin.y,
                0.033194 * lin.x + 0.966806 * lin.y,
                0.017083 * lin.x + 0.072397 * lin.y + 0.910520 * lin.z
            )
            let c = simd_clamp(p3, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 8))
            let r = simd_clamp((c / (c + 0.18)) * (8.18 / 8.0), SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
            let u = SIMD3<Float>(pow(max(r.x, 1e-7), 0.65), pow(max(r.y, 1e-7), 0.65), pow(max(r.z, 1e-7), 0.65))
            let s = simd_clamp(lut.sampleTetrahedral(u), SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
            let pl = SIMD3<Float>(srgbToLin(s.x), srgbToLin(s.y), srgbToLin(s.z))
            let sl = SIMD3<Float>(
                1.224940 * pl.x - 0.224940 * pl.y,
                -0.042057 * pl.x + 1.042057 * pl.y,
                -0.019638 * pl.x - 0.078636 * pl.y + 1.098274 * pl.z
            )
            let e = SIMD3<Float>(linToSRGB(sl.x), linToSRGB(sl.y), linToSRGB(sl.z))
            return 0.2126 * e.x + 0.7152 * e.y + 0.0722 * e.z
        }
        // Saturated scene-linear chromaticities (unit luminance-normalized below); red = measured _GOO4168 jacket
        let hues: [(String, SIMD3<Float>)] = [
            ("red", SIMD3(1.0, 0.121, 0.138)), ("orange", SIMD3(1.0, 0.33, 0.05)), ("yellow", SIMD3(1.0, 0.80, 0.08)),
            ("green", SIMD3(0.14, 1.0, 0.10)), ("cyan", SIMD3(0.06, 0.62, 0.72)), ("blue", SIMD3(0.07, 0.16, 1.0)),
            ("magenta", SIMD3(0.75, 0.08, 0.62))
        ]
        let lumW = SIMD3<Float>(0.2126, 0.7152, 0.0722)
        let baseY: Float = 0.07
        var worst = ("", "", Float.greatestFiniteMagnitude)
        var rows: [(String, String, Float)] = []
        for st in CuratedFilmCatalog.allStocks where st.category != .blackAndWhite {
            guard let lut = catalog.loadLUT(for: st.id), (lut.flags & 1) != 0 else { continue }
            let gLo = evalLuma(lut, SIMD3<Float>(repeating: baseY * 0.5)), gHi = evalLuma(lut, SIMD3<Float>(repeating: baseY * 2.0))
            let dGray = max(gHi - gLo, 1e-3)
            for (hn, chroma) in hues {
                let c = chroma * (baseY / simd_dot(chroma, lumW))
                let ratio = (evalLuma(lut, c * 2.0) - evalLuma(lut, c * 0.5)) / dGray
                rows.append((st.id, hn, ratio))
                if ratio < worst.2 { worst = (st.id, hn, ratio) }
            }
        }
        if ProcessInfo.processInfo.environment["BLIX_VERIFY_DUMP_GRADATION"] != nil {
            for r in rows { print(String(format: "       12h-10 %-22@ %-8@ %.3f", r.0 as NSString, r.1 as NSString, r.2)) }
        }
        for r in rows {
            // Measured RawTherapee HaldCLUTs are ground truth (Arch C rule): their own minimum is 0.32 (slide magenta), so
            // the universal floor 0.30 only rejects generation defects (old head_dlut Gold 200 red = 0.28, Vista 100 = 0.23).
            // polaroid690's measured warm HaldCLUT itself plateaus saturated red (0.19) and is exempt as measured truth.
            // The 20 spectral_film_lut stocks (direct scene-linear negative->print simulation) must keep >= 0.45.
            if r.0 == "polaroid690" && r.1 == "red" { continue }
            let floor: Float = spectralSFL20.contains(r.0) ? 0.45 : 0.30
            try check(r.2 >= floor, "12h-10 \(r.0) saturated \(r.1) lost tonal gradation (dL ratio vs gray = \(r.2) < \(floor))")
        }
        let sflWorst = rows.filter { spectralSFL20.contains($0.0) }.min { $0.2 < $1.2 }!
        print(String(format: "       [Saturated-Primary Gradation] %d stock-hue ramps | worst=%@/%@ (%.3f) | spectral_film_lut worst=%@/%@ (%.3f >= 0.45)",
                     rows.count, worst.0, worst.1, worst.2, sflWorst.0, sflWorst.1, sflWorst.2))
    }

    /// The 20 stocks whose Arch C targets come directly from JanLohse/spectral_film_lut 0.20.1 (scene-linear input).
    static let spectralSFL20: Set<String> = [
        "kodakGold200", "kodakUltramax400", "kodakAerocolor125", "kodakVericolor160", "fujiC200", "fujiPro160S",
        "fujiNatura1600", "agfaVista100", "kodakVision3_50D", "kodakVision3_250D", "kodakVision3_500T",
        "kodakVerita200D", "kodakEastman5247", "kodakEXR200T", "kodakVision320T", "fujiEterna500T",
        "fujiEternaVivid500T", "kodakEktachromeE100", "fujiInstaxColor", "kodakDoubleX5222"
    ]

    // 13. Stock-Relative Gamut-Aware Clipping Detection, GPU/CPU Histogram Parity & Canvas Clipping Overlay
    static func runClippingDetectionAndOverlayVerify(catalog: CuratedFilmCatalog) throws {
        let engine = try RenderEngine()

        func makeRGBATex(width: Int, height: Int, fill: (Int, Int) -> SIMD3<Float>) throws -> MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
            desc.usage = [.shaderRead]
            desc.storageMode = engine.device.hasUnifiedMemory ? .shared : .managed
            let tex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: desc))
            var px = [UInt16](repeating: 0, count: width * height * 4)
            let one = HalfFloat.toBits(1.0)
            for y in 0..<height {
                for x in 0..<width {
                    let c = fill(x, y)
                    let i = (y * width + x) * 4
                    px[i] = HalfFloat.toBits(c.x)
                    px[i + 1] = HalfFloat.toBits(c.y)
                    px[i + 2] = HalfFloat.toBits(c.z)
                    px[i + 3] = one
                }
            }
            tex.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: px, bytesPerRow: width * 8)
            return tex
        }

        func readPixel(_ tex: MTLTexture, x: Int, y: Int) -> SIMD3<Float> {
            let w = tex.width, h = tex.height
            var px = [UInt16](repeating: 0, count: w * h * 4)
            tex.getBytes(&px, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            let i = (y * w + x) * 4
            return SIMD3<Float>(HalfFloat.toFloat(px[i]), HalfFloat.toFloat(px[i + 1]), HalfFloat.toFloat(px[i + 2]))
        }

        func srgbToLin(_ c: Float) -> Float {
            let a = abs(c)
            let l: Float = (a <= 0.04045) ? (a / 12.92) : pow((a + 0.055) / 1.055, 2.4)
            return c < 0 ? -l : l
        }
        func linToSRGB(_ c: Float) -> Float {
            let a = abs(c)
            let e: Float = (a <= 0.0031308) ? (12.92 * a) : (1.055 * pow(a, 1.0 / 2.4) - 0.055)
            return c < 0 ? -e : e
        }
        func toActiveGamut(_ extSRGB: SIMD3<Float>, useP3: Bool) -> SIMD3<Float> {
            if useP3 {
                let lr = srgbToLin(extSRGB.x), lg = srgbToLin(extSRGB.y), lb = srgbToLin(extSRGB.z)
                let pr = max(0, min(1, 0.822462 * lr + 0.177538 * lg))
                let pg = max(0, min(1, 0.033194 * lr + 0.966806 * lg))
                let pb = max(0, min(1, 0.017083 * lr + 0.072397 * lg + 0.910520 * lb))
                return SIMD3<Float>(linToSRGB(pr), linToSRGB(pg), linToSRGB(pb))
            }
            return simd_clamp(extSRGB, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
        }

        // 13a. computeEffectiveClippingThresholds matches GPU blix_process endpoints (<= 0.003)
        let darkTex16 = try makeRGBATex(width: 16, height: 16) { _, _ in SIMD3<Float>(0, 0, 0) }
        let whiteTex16 = try makeRGBATex(width: 16, height: 16) { _, _ in SIMD3<Float>(8.0, 8.0, 8.0) }

        var liftedCurve = ToneCurves()
        liftedCurve.master = [CurvePoint(x: 0.0, y: 0.12), CurvePoint(x: 1.0, y: 0.88)]

        let endpointCases: [(String, String?, Float, ToneCurves)] = [
            ("RAW", nil, 0.0, ToneCurves()),
            ("RAW+Fade0.5", nil, 0.5, ToneCurves()),
            ("RAW+Curve12-88", nil, 0.0, liftedCurve),
            ("kodakGold200", "kodakGold200", 0.0, ToneCurves()),
            ("portra400", "portra400", 0.0, ToneCurves()),
            ("portra400+Fade0.5", "portra400", 0.5, ToneCurves()),
            ("kodakVision3_250D", "kodakVision3_250D", 0.0, ToneCurves()),
            ("kodakFunSaver800", "kodakFunSaver800", 0.0, ToneCurves()),
            ("kodachrome25", "kodachrome25", 0.0, ToneCurves()),
            ("kodakVision3_50D", "kodakVision3_50D", 0.0, ToneCurves())
        ]

        for useP3 in [false, true] {
            for (label, stockID, fade, curves) in endpointCases {
                var p = EditParameters()
                if let sid = stockID, let stock = CuratedFilmCatalog.stock(for: sid) {
                    p.filmLUT.selectedPresetID = sid
                    p.filmLUT.intensity = 1.0
                    p.lensCharacter = stock.characterRecipe.lensCharacter
                }
                p.fade = fade
                p.curves = curves
                let lut = stockID.flatMap { catalog.loadLUT(for: $0) }

                let gpuDark = toActiveGamut(readPixel(try engine.render(source: darkTex16, params: p, lut: lut), x: 8, y: 8), useP3: useP3)
                let gpuWhite = toActiveGamut(readPixel(try engine.render(source: whiteTex16, params: p, lut: lut), x: 8, y: 8), useP3: useP3)
                let thr = engine.computeEffectiveClippingThresholds(params: p, lut: lut, useWideGamutP3: useP3)

                let expHi = simd_clamp(simd_min(SIMD3<Float>(repeating: 0.980), gpuWhite - SIMD3<Float>(repeating: 0.020)), SIMD3<Float>(repeating: 0.10), SIMD3<Float>(repeating: 0.980))
                let expSh = simd_min(simd_clamp(gpuDark + SIMD3<Float>(repeating: 0.006), SIMD3<Float>(repeating: 0.005), SIMD3<Float>(repeating: 0.90)), expHi - SIMD3<Float>(repeating: 0.02))

                let maxShErr = max(abs(thr.shadow.x - expSh.x), max(abs(thr.shadow.y - expSh.y), abs(thr.shadow.z - expSh.z)))
                let maxHiErr = max(abs(thr.highlight.x - expHi.x), max(abs(thr.highlight.y - expHi.y), abs(thr.highlight.z - expHi.z)))
                try check(maxShErr <= 0.003 && maxHiErr <= 0.003,
                          "13a \(label) (P3=\(useP3)) threshold parity failed: shErr=\(maxShErr) hiErr=\(maxHiErr) (got sh=\(thr.shadow) hi=\(thr.highlight) vs exp sh=\(expSh) hi=\(expHi))")
            }
        }

        // Guard against inverted/squashed ToneCurves: shThresh < hiThresh strictly
        var flatCurveParams = EditParameters()
        flatCurveParams.curves.master = [CurvePoint(x: 0.0, y: 0.5), CurvePoint(x: 1.0, y: 0.5)]
        let flatThr = engine.computeEffectiveClippingThresholds(params: flatCurveParams, lut: nil, useWideGamutP3: false)
        try check(flatThr.shadow.x < flatThr.highlight.x && flatThr.shadow.y < flatThr.highlight.y && flatThr.shadow.z < flatThr.highlight.z,
                  "13a squashed curve keeps shadowThresholds strictly below highlightThresholds (\(flatThr))")

        // Helper for synchronous renderPreviewAsync invocation
        final class PreviewHistBox: @unchecked Sendable {
            var result: Result<(MTLTexture, HistogramData), Error>?
        }
        func runPreviewHist(source: MTLTexture, params: EditParameters, lut: LUT3D?, useP3: Bool = false) throws -> HistogramData {
            let sem = DispatchSemaphore(value: 0)
            let box = PreviewHistBox()
            engine.renderPreviewAsync(source: source, params: params, lut: lut, useWideGamutP3: useP3) { res in
                box.result = res
                sem.signal()
            }
            try check(sem.wait(timeout: .now() + 5.0) == .success, "renderPreviewAsync timed out in Suite 13")
            let (_, hist) = try XCTUnwrapCompat(box.result).get()
            return hist
        }

        // 13b. Localized 0.15% blown/crushed patch detection vs < 0.02% isolated noise immunity + lifted-stock/soft-ceiling detection
        let pw = 320, ph = 240 // 76,800 pixels matching blix_histogram grid 1:1
        // 0.15% patch = 12x10 = 120 px (0.156%); < 0.02% noise = 4x3 = 12 px (0.0156%)
        let hiPatchTex = try makeRGBATex(width: pw, height: ph) { x, y in
            (x >= 100 && x < 112 && y >= 100 && y < 110) ? SIMD3<Float>(6.5, 6.5, 6.5) : SIMD3<Float>(0.18, 0.18, 0.18)
        }
        let hiNoiseTex = try makeRGBATex(width: pw, height: ph) { x, y in
            (x >= 100 && x < 104 && y >= 100 && y < 103) ? SIMD3<Float>(6.5, 6.5, 6.5) : SIMD3<Float>(0.18, 0.18, 0.18)
        }
        let shPatchTex = try makeRGBATex(width: pw, height: ph) { x, y in
            (x >= 100 && x < 112 && y >= 100 && y < 110) ? SIMD3<Float>(0.0, 0.0, 0.0) : SIMD3<Float>(0.18, 0.18, 0.18)
        }
        let shNoiseTex = try makeRGBATex(width: pw, height: ph) { x, y in
            (x >= 100 && x < 104 && y >= 100 && y < 103) ? SIMD3<Float>(0.0, 0.0, 0.0) : SIMD3<Float>(0.18, 0.18, 0.18)
        }

        let hiPatchGPU = try runPreviewHist(source: hiPatchTex, params: EditParameters(), lut: nil)
        let hiPatchCPU = engine.computeHistogram(from: try engine.render(source: hiPatchTex, params: EditParameters(), lut: nil), thresholds: .standard)
        try check(hiPatchGPU.highlightClipped && hiPatchCPU.highlightClipped
                  && hiPatchGPU.highlightAllChannelsClipped && hiPatchGPU.highlightClippedChannels == .all
                  && hiPatchGPU.highlightClippedFraction > 0.001 && hiPatchGPU.highlightClippedFraction < 0.003,
                  "13b 0.15% highlight patch detected with GPU/CPU parity (gpu=\(hiPatchGPU.highlightClippedFraction), cpu=\(hiPatchCPU.highlightClippedFraction))")

        let hiNoiseGPU = try runPreviewHist(source: hiNoiseTex, params: EditParameters(), lut: nil)
        let hiNoiseCPU = engine.computeHistogram(from: try engine.render(source: hiNoiseTex, params: EditParameters(), lut: nil), thresholds: .standard)
        try check(!hiNoiseGPU.highlightClipped && !hiNoiseCPU.highlightClipped,
                  "13b <0.02% highlight noise must NOT trigger highlightClipped (gpu=\(hiNoiseGPU.highlightClippedFraction), cpu=\(hiNoiseCPU.highlightClippedFraction))")

        let shPatchGPU = try runPreviewHist(source: shPatchTex, params: EditParameters(), lut: nil)
        let shPatchCPU = engine.computeHistogram(from: try engine.render(source: shPatchTex, params: EditParameters(), lut: nil), thresholds: .standard)
        try check(shPatchGPU.shadowClipped && shPatchCPU.shadowClipped && shPatchGPU.shadowClippedChannels == .all,
                  "13b 0.15% shadow patch detected with GPU/CPU parity (gpu=\(shPatchGPU.shadowClippedFraction), cpu=\(shPatchCPU.shadowClippedFraction))")

        let shNoiseGPU = try runPreviewHist(source: shNoiseTex, params: EditParameters(), lut: nil)
        let shNoiseCPU = engine.computeHistogram(from: try engine.render(source: shNoiseTex, params: EditParameters(), lut: nil), thresholds: .standard)
        try check(!shNoiseGPU.shadowClipped && !shNoiseCPU.shadowClipped,
                  "13b <0.02% shadow noise must NOT trigger shadowClipped (gpu=\(shNoiseGPU.shadowClippedFraction), cpu=\(shNoiseCPU.shadowClippedFraction))")

        // Lifted-black stock (Portra 400 + Fade 0.5) still detects crushed shadows; soft-ceiling stock (Vision3 250D) still detects blown highlights
        var p400Fade = EditParameters()
        p400Fade.filmLUT.selectedPresetID = "portra400"
        p400Fade.filmLUT.intensity = 1.0
        p400Fade.fade = 0.5
        let p400LUT = try XCTUnwrapCompat(catalog.loadLUT(for: "portra400"))
        let p400ShHist = try runPreviewHist(source: shPatchTex, params: p400Fade, lut: p400LUT)
        try check(p400ShHist.shadowClipped && p400ShHist.shadowClippedChannels == .all,
                  "13b Portra 400 + Fade 0.5 detects 0.15% crushed-black patch (frac=\(p400ShHist.shadowClippedFraction))")

        var v250dParams = EditParameters()
        v250dParams.filmLUT.selectedPresetID = "kodakVision3_250D"
        v250dParams.filmLUT.intensity = 1.0
        let v250dLUT = try XCTUnwrapCompat(catalog.loadLUT(for: "kodakVision3_250D"))
        let v250dHiHist = try runPreviewHist(source: hiPatchTex, params: v250dParams, lut: v250dLUT)
        try check(v250dHiHist.highlightClipped && v250dHiHist.highlightAllChannelsClipped,
                  "13b Vision3 250D (white ceiling 0.969) detects 0.15% blown-white patch (frac=\(v250dHiHist.highlightClippedFraction))")

        // 13c. Single-channel warm highlight vs midtone green grass (B=0 must NOT false-trigger shadowClipped)
        let redClipTex = try makeRGBATex(width: pw, height: ph) { x, y in
            (x >= 100 && x < 120 && y >= 100 && y < 120) ? SIMD3<Float>(0.995, 0.55, 0.30) : SIMD3<Float>(0.45, 0.45, 0.45)
        }
        let redClipHist = engine.computeHistogram(from: redClipTex, thresholds: .standard, useWideGamutP3: false)
        try check(redClipHist.highlightClipped
                  && redClipHist.highlightClippedChannels == [.red]
                  && !redClipHist.highlightAllChannelsClipped,
                  "13c single-channel R highlight sets [.red] and !highlightAllChannelsClipped (ch=\(redClipHist.highlightClippedChannels), all=\(redClipHist.highlightAllChannelsClipped))")

        let grassTex = try makeRGBATex(width: pw, height: ph) { x, y in
            (x < pw / 2) ? SIMD3<Float>(0.12, 0.35, 0.0) : SIMD3<Float>(0.45, 0.45, 0.45)
        }
        let grassHist = engine.computeHistogram(from: grassTex, thresholds: .standard, useWideGamutP3: false)
        try check(!grassHist.shadowClipped && grassHist.shadowClippedChannels.isEmpty,
                  "13c midtone green grass with B=0 must NOT trigger shadowClipped (frac=\(grassHist.shadowClippedFraction))")

        // 13d. sRGB vs Display P3 gamut-aware clipping & GPU/CPU parity
        // A saturated warm P3 color (extSRGB = 1.04, 0.45, 0.15) clips R in sRGB (R=1.00 >= 0.980)
        // but maps inside Display P3 (P3 perceptual R ≈ 0.968 < 0.980 -> NOT clipped!).
        let p3WarmRedTex = try makeRGBATex(width: pw, height: ph) { x, y in
            (x >= 80 && x < 140 && y >= 80 && y < 140) ? SIMD3<Float>(1.04, 0.45, 0.15) : SIMD3<Float>(0.45, 0.45, 0.45)
        }
        let p3TestSRGB = engine.computeHistogram(from: p3WarmRedTex, thresholds: .standard, useWideGamutP3: false)
        let p3TestP3   = engine.computeHistogram(from: p3WarmRedTex, thresholds: .standard, useWideGamutP3: true)
        try check(p3TestSRGB.highlightClipped && p3TestSRGB.highlightClippedChannels == [.red] && !p3TestSRGB.isWideGamutP3,
                  "13d sRGB mode clips extended-sRGB R=1.04 as [.red] (clipped=\(p3TestSRGB.highlightClipped))")
        try check(!p3TestP3.highlightClipped && p3TestP3.highlightClippedChannels.isEmpty && p3TestP3.isWideGamutP3,
                  "13d Display P3 mode keeps in-P3 R=1.04 unclipped (clipped=\(p3TestP3.highlightClipped), frac=\(p3TestP3.highlightClippedFraction))")

        // Verify GPU renderPreviewAsync vs CPU computeHistogram parity in both sRGB & Display P3 modes on a vivid P3 scene
        let vividLinearTex = try makeRGBATex(width: pw, height: ph) { x, y in
            if x >= 80 && x < 140 && y >= 80 && y < 140 {
                // Vivid Display P3 red-orange in linear extended sRGB (R>1, G low, B<0)
                return SIMD3<Float>(1.35, 0.10, -0.04)
            }
            return SIMD3<Float>(0.18, 0.18, 0.18)
        }
        let gpuP3Off = try runPreviewHist(source: vividLinearTex, params: EditParameters(), lut: nil, useP3: false)
        let gpuP3On  = try runPreviewHist(source: vividLinearTex, params: EditParameters(), lut: nil, useP3: true)
        let vividRendered = try engine.render(source: vividLinearTex, params: EditParameters(), lut: nil)
        let cpuP3Off = engine.computeHistogram(from: vividRendered, thresholds: gpuP3Off.thresholds, useWideGamutP3: false)
        let cpuP3On  = engine.computeHistogram(from: vividRendered, thresholds: gpuP3On.thresholds, useWideGamutP3: true)
        try check(gpuP3Off.highlightClipped == cpuP3Off.highlightClipped
                  && gpuP3Off.highlightClippedChannels == cpuP3Off.highlightClippedChannels
                  && gpuP3Off.shadowClipped == cpuP3Off.shadowClipped
                  && gpuP3On.highlightClipped == cpuP3On.highlightClipped
                  && gpuP3On.highlightClippedChannels == cpuP3On.highlightClippedChannels
                  && gpuP3On.shadowClipped == cpuP3On.shadowClipped,
                  "13d GPU/CPU histogram parity holds in both sRGB and Display P3 modes")

        // 13e. display_fragment canvas clipping overlay (`flags.zw`) verification
        func renderDisplayOverlay(
            input: SIMD3<Float>,
            isWideGamutP3: Bool,
            showShadow: Bool,
            showHighlight: Bool,
            thresholds: ClippingThresholds = .standard,
            viewTransform: SIMD4<Float> = SIMD4<Float>(1, 1, 0, 0),
            sampleAt: (Int, Int) = (32, 32)
        ) throws -> SIMD3<Float> {
            let dw = 64, dh = 64
            let srcT = try makeRGBATex(width: dw, height: dh) { _, _ in input }
            let rtDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: dw, height: dh, mipmapped: false)
            rtDesc.usage = [.renderTarget, .shaderRead]
            rtDesc.storageMode = engine.device.hasUnifiedMemory ? .shared : .managed
            let rtTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: rtDesc))

            let rpd = MTLRenderPassDescriptor()
            rpd.colorAttachments[0].texture = rtTex
            rpd.colorAttachments[0].loadAction = .clear
            rpd.colorAttachments[0].storeAction = .store
            rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

            let cmdBuf = try XCTUnwrapCompat(engine.commandQueue.makeCommandBuffer())
            let enc = try XCTUnwrapCompat(cmdBuf.makeRenderCommandEncoder(descriptor: rpd))
            var dispU = DisplayUniforms(viewTransform: viewTransform)
            var fragU = DisplayFragmentUniforms(
                flags: SIMD4<Float>(0, isWideGamutP3 ? 1.0 : 0.0, showShadow ? 1.0 : 0.0, showHighlight ? 1.0 : 0.0),
                viewTransform: viewTransform,
                loupe0: .zero,
                loupe1: SIMD4<Float>(0, Float(dw), Float(dh), 0),
                shadowThresholds: SIMD4<Float>(thresholds.shadow, 0),
                highlightThresholds: SIMD4<Float>(thresholds.highlight, 0)
            )
            enc.setRenderPipelineState(engine.wideGamutDisplayPipeline)
            enc.setVertexBytes(&dispU, length: MemoryLayout<DisplayUniforms>.stride, index: 0)
            enc.setFragmentTexture(srcT, index: 0)
            enc.setFragmentBytes(&fragU, length: MemoryLayout<DisplayFragmentUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()
            if rtTex.storageMode == .managed, let blit = cmdBuf.makeBlitCommandEncoder() {
                blit.synchronize(resource: rtTex)
                blit.endEncoding()
            }
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
            return readPixel(rtTex, x: sampleAt.0, y: sampleAt.1)
        }

        // Overlay OFF stays exact
        let midBase = try renderDisplayOverlay(input: SIMD3<Float>(0.50, 0.40, 0.30), isWideGamutP3: false, showShadow: false, showHighlight: false)
        let midOn   = try renderDisplayOverlay(input: SIMD3<Float>(0.50, 0.40, 0.30), isWideGamutP3: false, showShadow: true, showHighlight: true)
        try check(abs(midBase.x - midOn.x) < 1e-4 && abs(midBase.y - midOn.y) < 1e-4 && abs(midBase.z - midOn.z) < 1e-4,
                  "13e midtone pixel untouched when clipping overlays are ON (\(midBase) vs \(midOn))")

        // Shadow crush -> cool cobalt blue; midtone grass (B=0) -> untouched
        let shOverlay = try renderDisplayOverlay(input: SIMD3<Float>(0.002, 0.002, 0.002), isWideGamutP3: false, showShadow: true, showHighlight: false)
        try check(shOverlay.z > 0.78 && shOverlay.x < 0.22 && shOverlay.y > 0.35 && shOverlay.y < 0.50,
                  "13e shadow overlay paints cool cobalt blue on crushed black (got \(shOverlay))")
        let grassOverlay = try renderDisplayOverlay(input: SIMD3<Float>(0.12, 0.35, 0.0), isWideGamutP3: false, showShadow: true, showHighlight: false)
        try check(abs(grassOverlay.y - 0.35) < 0.01 && grassOverlay.z < 0.01,
                  "13e shadow overlay leaves midtone green grass (B=0) untouched (got \(grassOverlay))")

        // Canvas border outside [0,1]^2 never painted blue even with high shadow threshold
        let borderOverlay = try renderDisplayOverlay(
            input: SIMD3<Float>(0.0, 0.0, 0.0),
            isWideGamutP3: false,
            showShadow: true,
            showHighlight: false,
            thresholds: ClippingThresholds(shadow: SIMD3<Float>(0.25, 0.25, 0.25), highlight: SIMD3<Float>(0.98, 0.98, 0.98)),
            viewTransform: SIMD4<Float>(0.5, 0.5, 0, 0),
            sampleAt: (2, 2)
        )
        try check(borderOverlay.z < 0.08, "13e canvas background outside photo UV is never painted by shadow overlay (got \(borderOverlay))")

        // 3-channel highlight -> crimson; 1-channel highlight -> vermilion
        let hiAllOverlay = try renderDisplayOverlay(input: SIMD3<Float>(0.995, 0.995, 0.995), isWideGamutP3: false, showShadow: false, showHighlight: true)
        try check(hiAllOverlay.x > 0.90 && hiAllOverlay.y < 0.34 && hiAllOverlay.z < 0.34,
                  "13e 3-channel highlight overlay paints vivid crimson (got \(hiAllOverlay))")
        let hiOneOverlay = try renderDisplayOverlay(input: SIMD3<Float>(0.995, 0.50, 0.30), isWideGamutP3: false, showShadow: false, showHighlight: true)
        try check(hiOneOverlay.x > 0.90 && hiOneOverlay.y > 0.45 && hiOneOverlay.y < 0.58 && hiOneOverlay.z < 0.22,
                  "13e 1-channel highlight overlay paints warm vermilion (got \(hiOneOverlay))")

        // P3-valid warm red (1.04, 0.45, 0.15): paints vermilion in sRGB mode, untouched in Display P3 mode!
        let p3RedSRGBOverlay = try renderDisplayOverlay(input: SIMD3<Float>(1.04, 0.45, 0.15), isWideGamutP3: false, showShadow: false, showHighlight: true)
        let p3RedP3Overlay   = try renderDisplayOverlay(input: SIMD3<Float>(1.04, 0.45, 0.15), isWideGamutP3: true, showShadow: false, showHighlight: true)
        let p3RedP3Clean     = try renderDisplayOverlay(input: SIMD3<Float>(1.04, 0.45, 0.15), isWideGamutP3: true, showShadow: false, showHighlight: false)
        try check(p3RedSRGBOverlay.x > 0.90 && p3RedSRGBOverlay.y > 0.45 && p3RedSRGBOverlay.z < 0.22,
                  "13e P3-valid R=1.04 triggers vermilion highlight overlay in sRGB mode (got \(p3RedSRGBOverlay))")
        try check(abs(p3RedP3Overlay.x - p3RedP3Clean.x) < 1e-4 && abs(p3RedP3Overlay.y - p3RedP3Clean.y) < 1e-4 && abs(p3RedP3Overlay.z - p3RedP3Clean.z) < 1e-4,
                  "13e P3-valid R=1.04 stays un-painted in Display P3 mode (got \(p3RedP3Overlay) vs clean \(p3RedP3Clean))")

        // 13f. Slide Projector display_fragment shutter curtain, dark gate & mipmap-coupled linear bokeh defocus
        func renderProjectorDisplay(
            blurPx: Float,
            shutter0: SIMD4<Float>,
            viewTransform: SIMD4<Float> = SIMD4<Float>(1, 1, 0, 0),
            stepEdge: Bool = false
        ) throws -> (MTLTexture, (Int, Int) -> SIMD3<Float>) {
            let dw = 128, dh = 128
            let srcDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: dw, height: dh, mipmapped: true)
            srcDesc.usage = [.shaderRead]
            srcDesc.storageMode = engine.device.hasUnifiedMemory ? .shared : .managed
            let srcT = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: srcDesc))
            var bgra = [UInt8](repeating: 0, count: dw * dh * 4)
            for y in 0..<dh {
                for x in 0..<dw {
                    let i = (y * dw + x) * 4
                    let v: UInt8 = stepEdge ? (x < dw / 2 ? 235 : 20) : 205
                    bgra[i] = v; bgra[i + 1] = v; bgra[i + 2] = v; bgra[i + 3] = 255
                }
            }
            srcT.replace(region: MTLRegionMake2D(0, 0, dw, dh), mipmapLevel: 0, withBytes: bgra, bytesPerRow: dw * 4)

            let rtDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: dw, height: dh, mipmapped: false)
            rtDesc.usage = [.renderTarget, .shaderRead]
            rtDesc.storageMode = engine.device.hasUnifiedMemory ? .shared : .managed
            let rtTex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: rtDesc))

            let cmdBuf = try XCTUnwrapCompat(engine.commandQueue.makeCommandBuffer())
            if let mipBlit = cmdBuf.makeBlitCommandEncoder() {
                mipBlit.generateMipmaps(for: srcT)
                mipBlit.endEncoding()
            }

            let rpd = MTLRenderPassDescriptor()
            rpd.colorAttachments[0].texture = rtTex
            rpd.colorAttachments[0].loadAction = .clear
            rpd.colorAttachments[0].storeAction = .store
            rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0.0392, green: 0.0392, blue: 0.0392, alpha: 1)

            let enc = try XCTUnwrapCompat(cmdBuf.makeRenderCommandEncoder(descriptor: rpd))
            var dispU = DisplayUniforms(viewTransform: viewTransform)
            var fragU = DisplayFragmentUniforms(
                flags: SIMD4<Float>(0, 0, 0, 0),
                viewTransform: viewTransform,
                loupe0: .zero,
                loupe1: SIMD4<Float>(0, Float(dw), Float(dh), 0),
                transition0: SIMD4<Float>(1.0, blurPx, 0.0, 1.0),
                shutter0: shutter0
            )
            enc.setRenderPipelineState(engine.displayPipeline)
            enc.setVertexBytes(&dispU, length: MemoryLayout<DisplayUniforms>.stride, index: 0)
            enc.setFragmentTexture(srcT, index: 0)
            enc.setFragmentBytes(&fragU, length: MemoryLayout<DisplayFragmentUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()
            if rtTex.storageMode == .managed, let blit = cmdBuf.makeBlitCommandEncoder() {
                blit.synchronize(resource: rtTex)
                blit.endEncoding()
            }
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
            try check(cmdBuf.status == .completed, "13f projector display_fragment command buffer completed")

            let reader: (Int, Int) -> SIMD3<Float> = { x, y in
                var p = [UInt8](repeating: 0, count: 4)
                rtTex.getBytes(&p, bytesPerRow: dw * 4, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
                return SIMD3<Float>(Float(p[2]) / 255.0, Float(p[1]) / 255.0, Float(p[0]) / 255.0)
            }
            return (rtTex, reader)
        }

        // Closed dark gate -> uniform #0A0A0A across entire frame
        let (_, darkGateRead) = try renderProjectorDisplay(blurPx: 14.0, shutter0: SIMD4<Float>(0.0, 0.055, 0.85, 0.5))
        let dgLeft = darkGateRead(16, 64), dgCenter = darkGateRead(64, 64), dgRight = darkGateRead(112, 64)
        try check(abs(dgLeft.x - 0.0392) < 0.01 && abs(dgCenter.x - 0.0392) < 0.01 && abs(dgRight.x - 0.0392) < 0.01,
                  "13f dark gate (gateHalf=0) cleanly eclipses frame to #0A0A0A (got L=\(dgLeft.x) C=\(dgCenter.x) R=\(dgRight.x))")

        // Outgoing slide shifting LEFT through stationary optical gate (gateHalf=0.55):
        // photo spans NDC [-1.10..0.0]; left outside gate (x=12, ndc=-0.81) eclipsed, left-center inside gate (x=46, ndc=-0.28) lit, right (x=90, ndc=+0.41) dark
        let (_, exitLeftRead) = try renderProjectorDisplay(
            blurPx: 0.0,
            shutter0: SIMD4<Float>(0.55, 0.055, 0.0, 0.0),
            viewTransform: SIMD4<Float>(0.55, 0.55, -0.55, 0)
        )
        let exOutL = exitLeftRead(12, 64).x, exGateL = exitLeftRead(46, 64).x, exGateR = exitLeftRead(90, 64).x
        try check(exOutL < 0.06 && exGateL > 0.72 && exGateR < 0.06,
                  "13f stationary optical gate clips sliding-out photo cleanly at left gate edge (outL=\(exOutL) gateL=\(exGateL) gateR=\(exGateR))")

        // Incoming slide entering FROM RIGHT through stationary optical gate (exact mirror)
        let (_, enterRightRead) = try renderProjectorDisplay(
            blurPx: 0.0,
            shutter0: SIMD4<Float>(0.55, 0.055, 0.0, 0.0),
            viewTransform: SIMD4<Float>(0.55, 0.55, 0.55, 0)
        )
        let enGateL = enterRightRead(38, 64).x, enGateR = enterRightRead(82, 64).x, enOutR = enterRightRead(116, 64).x
        try check(enGateL < 0.06 && enGateR > 0.72 && enOutR < 0.06,
                  "13f stationary optical gate clips sliding-in photo cleanly at right gate edge (gateL=\(enGateL) gateR=\(enGateR) outR=\(enOutR))")

        // Optical defocus softens sharp interior step edge & subtly feathers outer frame border without NaN
        let (_, sharpRead) = try renderProjectorDisplay(blurPx: 0.0, shutter0: SIMD4<Float>(2.0, 0.0, 0.0, 0.0), viewTransform: SIMD4<Float>(0.65, 0.65, 0, 0), stepEdge: true)
        let (_, defocusRead) = try renderProjectorDisplay(blurPx: 10.0, shutter0: SIMD4<Float>(2.0, 0.0, 0.65, 0.0), viewTransform: SIMD4<Float>(0.65, 0.65, 0, 0), stepEdge: true)
        let sharpJump = abs(sharpRead(61, 64).x - sharpRead(67, 64).x)
        let defocusJump = abs(defocusRead(61, 64).x - defocusRead(67, 64).x)
        // Outer border of 0.65x scaled photo is at x ≈ 22.4; x=20 is just outside photo in #0A0A0A wall
        let sharpBorderOut = sharpRead(20, 64).x
        let defocusBorderOut = defocusRead(20, 64).x
        let farWall = defocusRead(2, 64)
        try check(sharpJump > 0.70 && defocusJump < sharpJump * 0.55,
                  "13f optical bokeh defocus smoothly softens interior step edge (sharpJump=\(sharpJump), defocusJump=\(defocusJump))")
        try check(sharpBorderOut < 0.05 && defocusBorderOut > 0.14 && abs(farWall.x - 0.0392) < 0.01,
                  "13f optical defocus feathers projected border softly into #0A0A0A wall while keeping far wall clean (sharpOut=\(sharpBorderOut), defocusOut=\(defocusBorderOut), farWall=\(farWall))")

        print("[PASS] 13. Stock-Relative Gamut-Aware Clipping Detection, 320x240 GPU/CPU Histogram Parity, Canvas Overlay & Slide Projector Shader")
    }

    // 14. Scene-Linear Edge-Preserving Guided-Filter Highlight Roll-Off (Highlights < 0)
    static func runGuidedHighlightRolloffVerify(catalog: CuratedFilmCatalog) throws {
        let engine = try RenderEngine()

        func makeSceneTex(width: Int, height: Int, fill: (Int, Int) -> SIMD3<Float>) throws -> MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
            desc.usage = [.shaderRead]
            desc.storageMode = engine.device.hasUnifiedMemory ? .shared : .managed
            let tex = try XCTUnwrapCompat(engine.device.makeTexture(descriptor: desc))
            var px = [UInt16](repeating: 0, count: width * height * 4)
            let one = HalfFloat.toBits(1.0)
            for y in 0..<height {
                for x in 0..<width {
                    let c = fill(x, y)
                    let i = (y * width + x) * 4
                    px[i] = HalfFloat.toBits(c.x)
                    px[i + 1] = HalfFloat.toBits(c.y)
                    px[i + 2] = HalfFloat.toBits(c.z)
                    px[i + 3] = one
                }
            }
            tex.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: px, bytesPerRow: width * 8)
            return tex
        }

        func readLuma(_ tex: MTLTexture, x: Int, y: Int) -> Float {
            var p = [UInt16](repeating: 0, count: 4)
            tex.getBytes(&p, bytesPerRow: tex.width * 8, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
            let r = HalfFloat.toFloat(p[0]), g = HalfFloat.toFloat(p[1]), b = HalfFloat.toFloat(p[2])
            return 0.2126 * r + 0.7152 * g + 0.0722 * b
        }

        // Build synthetic HDR scene with:
        // - Left half: dark edge (0.12) + shadow patch (0.06) + midtone patch (0.18)
        // - Right half: HDR bright patch with fine alternating 4px ridge (2.4) / groove (1.4) texture
        //               directly adjacent to the dark 0.12 edge at x = width / 2
        func synthHDRPixel(fx: Float, fy: Float, stripePeriod: Int, x: Int) -> SIMD3<Float> {
            if fx >= 0.50 {
                let isRidge = ((x / stripePeriod) % 2) == 0
                let v: Float = isRidge ? 2.4 : 1.4
                return SIMD3<Float>(v, v, v)
            } else if fy < 0.33 {
                return SIMD3<Float>(0.06, 0.06, 0.06) // shadow reference
            } else if fy > 0.67 {
                return SIMD3<Float>(0.18, 0.18, 0.18) // 18% midtone reference
            } else {
                return SIMD3<Float>(0.12, 0.12, 0.12) // dark edge adjacent to HDR patch
            }
        }

        let w512 = 512, h341 = 341
        let tex512 = try makeSceneTex(width: w512, height: h341) { x, y in
            synthHDRPixel(fx: Float(x) / Float(w512), fy: Float(y) / Float(h341), stripePeriod: 2, x: x)
        }

        // 14a. Highlights == 0.0 skips guided filter cleanly & Highlights > 0 brightens highlights
        let base512 = try engine.render(source: tex512, params: EditParameters(), lut: nil)
        var hiNegP = EditParameters()
        hiNegP.highlights = -0.6
        let rec512 = try engine.render(source: tex512, params: hiNegP, lut: nil)

        var hiPosP = EditParameters()
        hiPosP.highlights = 0.5
        let boost512 = try engine.render(source: tex512, params: hiPosP, lut: nil)

        // Sample ridge & groove deep inside the bright HDR patch (y = h341/2, x near 384)
        let cy = h341 / 2
        let ridgeX = 384 // (384 / 2) % 2 == 0 -> 2.4
        let grooveX = 386 // (386 / 2) % 2 == 1 -> 1.4
        let baseRidge = readLuma(base512, x: ridgeX, y: cy)
        let baseGroove = readLuma(base512, x: grooveX, y: cy)
        let recRidge = readLuma(rec512, x: ridgeX, y: cy)
        let recGroove = readLuma(rec512, x: grooveX, y: cy)
        let boostGroove = readLuma(boost512, x: grooveX, y: cy)

        // Theoretical point-wise Highlights = -0.6 baseline on identical 2.4 / 1.4 pixels (rendered via uniform solid textures!)
        let pwRidgeIn: Float = 0.18 + (2.4 - 0.18) / pow(1.0 + (1.80 * 0.6) * (2.4 - 0.18), 0.82)
        let pwGrooveIn: Float = 0.18 + (1.4 - 0.18) / pow(1.0 + (1.80 * 0.6) * (1.4 - 0.18), 0.82)
        let pwRefTex = try makeSceneTex(width: 32, height: 16) { x, _ in
            let v = (x < 16) ? pwRidgeIn : pwGrooveIn
            return SIMD3<Float>(v, v, v)
        }
        let pwRefOut = try engine.render(source: pwRefTex, params: EditParameters(), lut: nil)
        let pwContrast = readLuma(pwRefOut, x: 8, y: 8) - readLuma(pwRefOut, x: 24, y: 8)
        let guidedContrast = recRidge - recGroove

        try check(recRidge < 0.96 && recGroove < 0.90 && recRidge < baseRidge - 0.03,
                  "14a Highlights=-0.6 recovers HDR peak below clipping (baseRidge=\(baseRidge) -> recRidge=\(recRidge), recGroove=\(recGroove))")
        try check(guidedContrast >= pwContrast * 1.40,
                  "14a guided-filter Highlights=-0.6 preserves >= 1.4x more local ridge/groove contrast than point-wise compression (guided=\(guidedContrast) vs pointwise=\(pwContrast), ratio=\(guidedContrast / max(pwContrast, 1e-5))x)")
        try check(boostGroove > baseGroove + 0.01,
                  "14a Highlights=+0.5 brightens highlights monotonically (base=\(baseGroove) -> boost=\(boostGroove))")

        // 14b. Zero halo on adjacent dark edge & zero shift on shadow (0.06) / midtone (0.18) patches
        let darkEdgeBase = readLuma(base512, x: w512 / 2 - 3, y: cy)
        let darkEdgeRec  = readLuma(rec512, x: w512 / 2 - 3, y: cy)
        let darkFarRec   = readLuma(rec512, x: 64, y: cy)
        let shadowBase   = readLuma(base512, x: 64, y: 40)
        let shadowRec    = readLuma(rec512, x: 64, y: 40)
        let midBase      = readLuma(base512, x: 64, y: h341 - 40)
        let midRec       = readLuma(rec512, x: 64, y: h341 - 40)

        try check(abs(darkEdgeRec - darkEdgeBase) < 0.003 && abs(darkEdgeRec - darkFarRec) < 0.003,
                  "14b guided-filter Highlights=-0.6 produces <0.003 halo on adjacent dark edge (edge=\(darkEdgeRec) vs base=\(darkEdgeBase), far=\(darkFarRec))")
        try check(abs(shadowRec - shadowBase) < 0.002 && abs(midRec - midBase) < 0.002,
                  "14b guided-filter Highlights=-0.6 keeps shadows & 0.18 midtones untouched (<0.002: sh \(shadowBase)->\(shadowRec), mid \(midBase)->\(midRec))")

        // 14c. Multi-resolution parity: 512x341 vs 2048x1366 renders match in highlight roll-off
        let w2048 = 2048, h1366 = 1366
        let tex2048 = try makeSceneTex(width: w2048, height: h1366) { x, y in
            synthHDRPixel(fx: Float(x) / Float(w2048), fy: Float(y) / Float(h1366), stripePeriod: 8, x: x)
        }
        let rec2048 = try engine.render(source: tex2048, params: hiNegP, lut: nil)
        let cy2048 = h1366 / 2
        let ridge2048 = readLuma(rec2048, x: 1536 + 4, y: cy2048) // (1540/8)=192 even -> 2.4
        let groove2048 = readLuma(rec2048, x: 1544 + 4, y: cy2048) // (1548/8)=193 odd -> 1.4
        try check(abs(ridge2048 - recRidge) < 0.015 && abs(groove2048 - recGroove) < 0.015,
                  "14c multi-resolution parity 512px vs 2048px (512: \(recRidge)/\(recGroove) vs 2048: \(ridge2048)/\(groove2048))")

        // 14d. Crop + 90-degree rotation alignment & renderPreviewAsync parity
        var rotCropP = hiNegP
        rotCropP.geometry.rotationSteps90 = 1
        rotCropP.geometry.cropX = 0.1
        rotCropP.geometry.cropY = 0.1
        rotCropP.geometry.cropWidth = 0.8
        rotCropP.geometry.cropHeight = 0.8
        let rotOut = try engine.render(source: tex512, params: rotCropP, lut: nil)
        // After 90 deg CW rotation, source right half (x >= 0.5) maps to bottom half (y_rot >= 0.5),
        // and source left half (x < 0.5) maps to top half (y_rot < 0.5).
        let rotDarkL = readLuma(rotOut, x: rotOut.width / 2, y: rotOut.height / 5)
        let rotBrightL = readLuma(rotOut, x: rotOut.width / 2, y: (rotOut.height * 4) / 5)
        try check(rotDarkL < 0.45 && rotBrightL > 0.72 && rotBrightL < 0.96,
                  "14d crop + 90-deg rotation keeps guided-filter highlight map aligned (dark=\(rotDarkL), bright=\(rotBrightL))")

        // Also confirm renderPreviewAsync executes guided-filter Highlights cleanly with zero error
        final class HiPreviewBox: @unchecked Sendable {
            var result: Result<(MTLTexture, HistogramData), Error>?
        }
        let sem = DispatchSemaphore(value: 0)
        let hiBox = HiPreviewBox()
        engine.renderPreviewAsync(source: tex512, params: hiNegP, lut: catalog.loadLUT(for: "portra400")) { res in
            hiBox.result = res
            sem.signal()
        }
        try check(sem.wait(timeout: .now() + 5.0) == .success, "14d renderPreviewAsync timed out with Highlights=-0.6")
        let (prevTex, _) = try XCTUnwrapCompat(hiBox.result).get()
        try check(prevTex.width == w512 && prevTex.height == h341, "14d renderPreviewAsync guided Highlights dimensions match")

        print(String(
            format: "[PASS] 14. Scene-Linear Guided-Filter Highlight Roll-Off (contrast=%.3f vs pointwise=%.3f [%.2fx], halo=%.5f, 512/2048 delta=%.4f)",
            guidedContrast, pwContrast, guidedContrast / max(pwContrast, 1e-5), abs(darkEdgeRec - darkEdgeBase),
            max(abs(ridge2048 - recRidge), abs(groove2048 - recGroove))
        ))
    }

    // 15. Quick Culling & Compare Mode Undo / Redo History
    static func runCullingUndoHistoryVerify() throws {
        let u1 = URL(fileURLWithPath: "/tmp/roll/01.NEF")
        let u2 = URL(fileURLWithPath: "/tmp/roll/02.NEF")
        let u3 = URL(fileURLWithPath: "/tmp/roll/03.NEF")
        let u4 = URL(fileURLWithPath: "/tmp/roll/04.NEF")
        let allValid: Set<URL> = [u1, u2, u3, u4]

        // 15a. Flag (pick / reject / unflag) & rating record + undo + redo round-trip
        var history = CullingUndoHistory(maxSteps: 50)
        try check(!history.canUndo && !history.canRedo, "15a empty history has canUndo=false, canRedo=false")

        let e1 = CullUndoEntry(url: u1, operation: .flag(previous: .unflagged, current: .picked), selectedURLAfter: u2)
        let e2 = CullUndoEntry(url: u2, operation: .flag(previous: .unflagged, current: .rejected), selectedURLAfter: u3)
        let e3 = CullUndoEntry(url: u3, operation: .rating(previous: 0, current: 4), selectedURLAfter: u3)
        let e4 = CullUndoEntry(url: u3, operation: .flag(previous: .picked, current: .unflagged), selectedURLAfter: u3)
        history.record(e1)
        history.record(e2)
        history.record(e3)
        history.record(e4)
        try check(history.undoCount == 4 && history.canUndo && !history.canRedo && history.peekUndo == e4,
                  "15a recorded 4 cull actions cleanly")

        let uPop4 = history.popUndo(validURLs: allValid)
        let uPop3 = history.popUndo(validURLs: allValid)
        try check(uPop4 == e4 && uPop3 == e3 && history.undoCount == 2 && history.redoCount == 2 && history.peekRedo == e3,
                  "15a LIFO undo returns e4 then e3 and populates redo stack")

        let rPop3 = history.popRedo(validURLs: allValid)
        try check(rPop3 == e3 && history.undoCount == 3 && history.redoCount == 1,
                  "15a redo re-applies e3 and restores undo count")

        // 15b. Recording a new action after undo clears stale redo branch
        let e5 = CullUndoEntry(url: u4, operation: .flag(previous: .unflagged, current: .picked), selectedURLAfter: u4, showedSummaryAfter: true)
        history.record(e5)
        try check(!history.canRedo && history.redoCount == 0 && history.peekUndo == e5,
                  "15b new record clears redo stack cleanly")

        // 15c. Bounded maxSteps cap drops oldest entries
        var capped = CullingUndoHistory(maxSteps: 3)
        for i in 1...5 {
            let url = URL(fileURLWithPath: "/tmp/roll/cap_\(i).NEF")
            capped.record(CullUndoEntry(url: url, operation: .rating(previous: i - 1, current: i)))
        }
        try check(capped.undoCount == 3, "15c history caps strictly at maxSteps=3 (got \(capped.undoCount))")
        let validCap = Set((1...5).map { URL(fileURLWithPath: "/tmp/roll/cap_\($0).NEF") })
        let p5 = capped.popUndo(validURLs: validCap)
        let p4 = capped.popUndo(validURLs: validCap)
        let p3 = capped.popUndo(validURLs: validCap)
        let pNil = capped.popUndo(validURLs: validCap)
        try check(p5?.operation == .rating(previous: 4, current: 5)
                  && p4?.operation == .rating(previous: 3, current: 4)
                  && p3?.operation == .rating(previous: 2, current: 3)
                  && pNil == nil,
                  "15c oldest entries 1 & 2 evicted while keeping 3..5 in LIFO order")

        // 15d. Compare Mode elimination undo/redo & auto-exit vs manual-exit distinction
        let elimSnapOpen = CullCompareSnapshot(
            urlsBefore: [u1, u2, u3],
            focusIndexBefore: 1,
            urlsAfter: [u1, u3],
            focusIndexAfter: 1,
            exitedCompareAutomatically: false
        )
        let restoredOpen = try XCTUnwrapCompat(
            elimSnapOpen.resolvedUndoStrip(targetURL: u2, currentCompareURLs: [u1, u3], validURLs: allValid),
            "15d open Compare Mode restores eliminated u2 into index 1"
        )
        try check(restoredOpen.urls == [u1, u2, u3] && restoredOpen.focusIndex == 1,
                  "15d restored strip matches [u1, u2, u3] @ focus 1 (got \(restoredOpen))")

        let manualExitUndo = elimSnapOpen.resolvedUndoStrip(targetURL: u2, currentCompareURLs: [], validURLs: allValid)
        try check(manualExitUndo == nil,
                  "15d manual Compare Mode exit keeps single-frame mode on undo")

        let elimSnapLast = CullCompareSnapshot(
            urlsBefore: [u1],
            focusIndexBefore: 0,
            urlsAfter: [],
            focusIndexAfter: 0,
            exitedCompareAutomatically: true
        )
        let restoredAutoExit = try XCTUnwrapCompat(
            elimSnapLast.resolvedUndoStrip(targetURL: u1, currentCompareURLs: [], validURLs: allValid),
            "15d eliminating last frame re-opens Compare Mode on undo"
        )
        try check(restoredAutoExit.urls == [u1] && restoredAutoExit.focusIndex == 0,
                  "15d auto-exit Compare undo restores [u1] @ 0")

        // 15e. Compare Mode sole-winner pick undo & redo symmetry
        let redoOpen = try XCTUnwrapCompat(
            elimSnapOpen.resolvedRedoStrip(targetURL: u2, currentCompareURLs: [u1, u2, u3], validURLs: allValid),
            "15e redoing compare elimination removes u2 cleanly"
        )
        try check(redoOpen.urls == [u1, u3] && redoOpen.focusIndex == 1 && !redoOpen.shouldExitCompare,
                  "15e redo removes u2 and keeps [u1, u3] @ 1")

        let pickWinnerSnap = CullCompareSnapshot(
            urlsBefore: [u1],
            focusIndexBefore: 0,
            urlsAfter: [],
            focusIndexAfter: 0,
            exitedCompareAutomatically: true
        )
        let redoWinner = try XCTUnwrapCompat(
            pickWinnerSnap.resolvedRedoStrip(targetURL: u1, currentCompareURLs: [u1], validURLs: allValid),
            "15e redoing sole-winner pick exits Compare Mode cleanly"
        )
        try check(redoWinner.shouldExitCompare && redoWinner.urls.isEmpty,
                  "15e redo sole-winner pick signals shouldExitCompare=true")

        // 15f. Trash pruning, stale URL skipping & clear()
        var pruneHist = CullingUndoHistory(maxSteps: 10)
        pruneHist.record(CullUndoEntry(url: u1, operation: .flag(previous: .unflagged, current: .picked), selectedURLAfter: u2))
        pruneHist.record(CullUndoEntry(url: u2, operation: .flag(previous: .unflagged, current: .rejected), selectedURLAfter: u3, compareSnapshot: elimSnapOpen))
        pruneHist.record(CullUndoEntry(url: u3, operation: .flag(previous: .unflagged, current: .picked), selectedURLAfter: u4, compareSnapshot: elimSnapOpen))
        pruneHist.prune(removing: [u2])
        try check(pruneHist.undoCount == 2 && pruneHist.peekUndo?.url == u3,
                  "15f pruning trashed u2 removes u2 entry and preserves u1 & u3")
        try check(pruneHist.peekUndo?.compareSnapshot?.urlsBefore == [u1, u3],
                  "15f pruning trashed u2 also cleans u2 from surviving compare snapshots")

        // Stale URL skipping if u3 disappeared without explicit prune
        let poppedSurviving = pruneHist.popUndo(validURLs: [u1])
        try check(poppedSurviving?.url == u1 && !pruneHist.canUndo,
                  "15f popUndo skips missing u3 and cleanly returns surviving u1")

        pruneHist.clear()
        try check(!pruneHist.canUndo && !pruneHist.canRedo && pruneHist.undoCount == 0 && pruneHist.redoCount == 0,
                  "15f clear() empties both undo and redo stacks")

        // 15g. DarkroomFilter mutually exclusive processing stages, pick/rating facets & reject exclusion
        let fUnedited = FilmFrame(url: u1, frameNumber: 1, flag: .unflagged, rating: 2, hasEdits: false, isPrinted: false)
        let fPending  = FilmFrame(url: u2, frameNumber: 2, flag: .picked,    rating: 4, hasEdits: true,  isPrinted: false)
        let fPrinted  = FilmFrame(url: u3, frameNumber: 3, flag: .picked,    rating: 5, hasEdits: true,  isPrinted: true)
        let fRejected = FilmFrame(url: u4, frameNumber: 4, flag: .rejected,  rating: 5, hasEdits: true,  isPrinted: true)
        let sampleRoll = [fUnedited, fPending, fPrinted, fRejected]

        let allDarkroom = DarkroomFilter()
        try check(!allDarkroom.isActive, "15g default DarkroomFilter is inactive")
        let availFrames = sampleRoll.filter { allDarkroom.matches($0) }
        try check(availFrames.map(\.url) == [u1, u2, u3],
                  "15g DarkroomFilter always excludes rejected photos")

        let uneditedSet = sampleRoll.filter { DarkroomFilter(processFilter: .unedited).matches($0) }
        let pendingSet  = sampleRoll.filter { DarkroomFilter(processFilter: .editedPendingPrint).matches($0) }
        let printedSet  = sampleRoll.filter { DarkroomFilter(processFilter: .printed).matches($0) }
        try check(uneditedSet.map(\.url) == [u1]
                  && pendingSet.map(\.url) == [u2]
                  && printedSet.map(\.url) == [u3]
                  && uneditedSet.count + pendingSet.count + printedSet.count == availFrames.count,
                  "15g unedited / pending-print / printed strictly partition all non-rejected frames")

        let pickedHighStar = DarkroomFilter(processFilter: .all, flagFilter: .picked, minRating: 5)
        try check(pickedHighStar.isActive && sampleRoll.filter { pickedHighStar.matches($0) }.map(\.url) == [u3],
                  "15g DarkroomFilter composes pick flag + minimum star rating cleanly")

        print("[PASS] 15. Quick Culling & Compare Undo/Redo History + Darkroom Filter Partitioning")
    }
}
