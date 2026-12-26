import Foundation
import simd

public struct FilmPreset: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let defaultInputSpace: LUTInputSpace
    public let lut: LUT3D
}

public enum BuiltinFilmLUTs {
    private static let hdrLutSize: Int = 48

    private struct HDParams {
        let p: Float
        let q: Float
        let W: Float
        let dMinLin: Float
        let whiteCeilLin: Float
        let span: Float
        let k: Float
        let scale: Float

        init(p: Float, q: Float, W: Float, dMinLin: Float, whiteCeilLin: Float) {
            self.p = p
            self.q = q
            self.W = W
            self.dMinLin = dMinLin
            self.whiteCeilLin = whiteCeilLin
            let sp = max(whiteCeilLin - dMinLin, 1e-4)
            self.span = sp
            let target018 = Double(max(0.18 - dMinLin, 1e-4) / sp)
            let pq = Double(p) * Double(q)
            let u0q = pow(0.18, pq)
            let uWq = pow(Double(W), pq)
            let m0q = pow(target018, Double(q))
            let kVal = (1.0 - m0q) / max(m0q / u0q - 1.0 / uWq, 1e-6)
            self.k = Float(kVal)
            self.scale = Float(pow(1.0 + kVal / uWq, 1.0 / Double(q)))
        }

        @inline(__always)
        func eval(_ x: Float) -> Float {
            if x <= 1e-7 { return dMinLin }
            let xc = min(max(x, 1e-7), W)
            let xp = pow(xc, p)
            let denom = pow(pow(xp, q) + k, 1.0 / q)
            let normY = (scale * xp) / max(denom, 1e-6)
            return dMinLin + span * min(1.0, max(0.0, normY))
        }
    }

    public static let allPresets: [FilmPreset] = [
        FilmPreset(
            id: "portra400",
            name: "Kodak Portra 400",
            subtitle: "Warm skin tones & soft highlights",
            defaultInputSpace: .sRGB,
            lut: buildStyledHDRP3LUT(
                title: "Kodak Portra 400",
                hd: HDParams(p: 1.25, q: 1.36, W: 8.8, dMinLin: 0.0006, whiteCeilLin: 0.985),
                dirStrength: 0.18,
                densityStrength: 0.16,
                baseSat: 0.96,
                hiDesat: 0.24,
                shadowTintP3: SIMD3<Float>(-0.004, 0.004, 0.005),
                highlightTintP3: SIMD3<Float>(0.016, 0.006, -0.012)
            )
        ),
        FilmPreset(
            id: "superia400",
            name: "Fuji Superia 400",
            subtitle: "Cool emerald shadows & crisp mids",
            defaultInputSpace: .sRGB,
            lut: buildStyledHDRP3LUT(
                title: "Fuji Superia 400",
                hd: HDParams(p: 1.29, q: 1.42, W: 8.4, dMinLin: 0.0004, whiteCeilLin: 0.988),
                dirStrength: 0.22,
                densityStrength: 0.20,
                baseSat: 1.02,
                hiDesat: 0.20,
                shadowTintP3: SIMD3<Float>(-0.008, 0.010, 0.005),
                highlightTintP3: SIMD3<Float>(0.006, -0.003, 0.008)
            )
        ),
        FilmPreset(
            id: "cinestill800t",
            name: "CineStill 800T",
            subtitle: "Tungsten teal shadows & amber highlights",
            defaultInputSpace: .sRGB,
            lut: buildStyledHDRP3LUT(
                title: "CineStill 800T",
                hd: HDParams(p: 1.32, q: 1.44, W: 8.8, dMinLin: 0.0005, whiteCeilLin: 0.982),
                dirStrength: 0.24,
                densityStrength: 0.22,
                baseSat: 1.01,
                hiDesat: 0.22,
                shadowTintP3: SIMD3<Float>(-0.014, 0.006, 0.018),
                highlightTintP3: SIMD3<Float>(0.022, 0.008, -0.018)
            )
        ),
        FilmPreset(
            id: "gold200",
            name: "Kodak Gold 200",
            subtitle: "Sunlit warmth & nostalgic reds",
            defaultInputSpace: .sRGB,
            lut: buildStyledHDRP3LUT(
                title: "Kodak Gold 200",
                hd: HDParams(p: 1.30, q: 1.40, W: 8.5, dMinLin: 0.0005, whiteCeilLin: 0.986),
                dirStrength: 0.22,
                densityStrength: 0.20,
                baseSat: 1.04,
                hiDesat: 0.20,
                shadowTintP3: SIMD3<Float>(0.005, 0.002, -0.005),
                highlightTintP3: SIMD3<Float>(0.018, 0.010, -0.016)
            )
        ),
        FilmPreset(
            id: "ilfordHP5",
            name: "Ilford HP5 Plus 400",
            subtitle: "Classic panchromatic silver B&W",
            defaultInputSpace: .sRGB,
            lut: buildMonoHDRP3LUT(
                title: "Ilford HP5 Plus 400",
                hd: HDParams(p: 1.26, q: 1.36, W: 8.2, dMinLin: 0.0004, whiteCeilLin: 0.990),
                spectralWeightsP3: SIMD3<Float>(0.33, 0.57, 0.10)
            )
        )
    ]

    public static let blixStandardPresets: [FilmPreset] = [
        FilmPreset(
            id: "blixNeutral100",
            name: "Blix Neutral 100",
            subtitle: "Neutral color negative with smooth highlight roll-off",
            defaultInputSpace: .sRGB,
            lut: buildNeutralHDRP3LUT(
                title: "Blix Neutral 100",
                hd: HDParams(p: 1.27, q: 1.38, W: 8.8, dMinLin: 0.0002, whiteCeilLin: 0.985),
                dirStrength: 0.20,
                densityStrength: 0.18,
                baseSat: 0.99,
                hiDesat: 0.22
            )
        ),
        FilmPreset(
            id: "blixPrint200",
            name: "Blix Print 200",
            subtitle: "Soft matte print tone with gentle contrast & airy shadows",
            defaultInputSpace: .sRGB,
            lut: buildNeutralHDRP3LUT(
                title: "Blix Print 200",
                hd: HDParams(p: 1.20, q: 1.32, W: 8.4, dMinLin: 0.00248, whiteCeilLin: 0.942),
                dirStrength: 0.15,
                densityStrength: 0.14,
                baseSat: 0.93,
                hiDesat: 0.30
            )
        ),
        FilmPreset(
            id: "blixSlide50",
            name: "Blix Slide 50",
            subtitle: "Neutral positive slide with deep shadows & rich color density",
            defaultInputSpace: .sRGB,
            lut: buildNeutralHDRP3LUT(
                title: "Blix Slide 50",
                hd: HDParams(p: 1.40, q: 1.76, W: 4.4, dMinLin: 0.0000, whiteCeilLin: 1.000),
                dirStrength: 0.28,
                densityStrength: 0.26,
                baseSat: 1.05,
                hiDesat: 0.16
            )
        )
    ]

    public static func preset(for id: String?) -> FilmPreset? {
        guard let id else { return nil }
        return allPresets.first { $0.id == id }
            ?? blixStandardPresets.first { $0.id == id }
    }

    // MARK: - Display P3 HDR [0, 8.0] Shaper & Builders (flags = 1)

    /// Exact inverse of `blix_process` `flags = 1` shaper `u = ((c / (c + 0.18)) * (8.18 / 8.0))^0.65`.
    @inline(__always)
    private static func unshapeHDRP3(_ u: Float) -> Float {
        if u <= 0.0 { return 0.0 }
        if u >= 1.0 { return 8.0 }
        let r = (8.0 / 8.18) * pow(Double(u), 1.0 / 0.65)
        return Float(min(8.0, (0.18 * r) / max(1.0 - r, 1e-6)))
    }

    private static let unshapedAxis48: [Float] = {
        let denom = Float(hdrLutSize - 1)
        return (0..<hdrLutSize).map { i in unshapeHDRP3(Float(i) / denom) }
    }()

    @inline(__always)
    private static func linearToSRGBChannel(_ c: Float) -> Float {
        let clamped = max(0.0, min(1.0, c))
        return clamped <= 0.0031308 ? (12.92 * clamped) : (1.055 * pow(clamped, 1.0 / 2.4) - 0.055)
    }

    @inline(__always)
    private static func smoothRamp(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - edge0) / max(edge1 - edge0, 1e-5)))
        return t * t * (3.0 - 2.0 * t)
    }

    @inline(__always)
    private static func spillOnset(_ d: Float) -> Float {
        let d2 = d * d
        return (d2 * d) / (d2 + 0.85 * d + 0.25)
    }

    /// Log-exposure row-normalized 3x3 DIR interlayer inhibitor purity coupling (`M_DIR * 1 == 1`) in Linear Display P3.
    /// Pairwise log-difference formulation guarantees bit-exact zero delta (`|R - G| == 0`) on the neutral gray axis.
    @inline(__always)
    private static func applyDIRLinearP3(_ c: SIMD3<Float>, strength: Float) -> SIMD3<Float> {
        let maxC = max(c.x, max(c.y, c.z))
        let minC = min(c.x, min(c.y, c.z))
        guard strength > 1e-5, (maxC - minC) > 1e-7 else { return c }

        let env = strength * smoothRamp(0.002, 0.025, maxC) * (1.0 - smoothRamp(1.20, 4.50, minC))
        guard env > 1e-6 else { return c }

        let safe = simd_max(c, SIMD3<Float>(repeating: 1e-4))
        let h = SIMD3<Float>(
            log2(safe.x / 0.18),
            log2(safe.y / 0.18),
            log2(safe.z / 0.18)
        )
        let hr = h.x + env * (0.30 * (h.x - h.y) + 0.06 * (h.x - h.z))
        let hg = h.y + env * (0.12 * (h.y - h.x) + 0.06 * (h.y - h.z))
        let hb = h.z + env * (0.24 * (h.z - h.x) + 0.08 * (h.z - h.y))

        return simd_min(
            SIMD3<Float>(0.18 * exp2(hr), 0.18 * exp2(hg), 0.18 * exp2(hb)),
            SIMD3<Float>(repeating: 12.0)
        )
    }

    /// Chroma-gated HDR Abney cross-layer dye spill in Linear Display P3 (`|R - G| == 0` on neutral gray).
    @inline(__always)
    private static func applyAbneyPathToWhiteP3(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let maxC = max(c.x, max(c.y, c.z))
        let minC = min(c.x, min(c.y, c.z))
        guard (maxC - minC) > 1e-7 else { return c }

        let er = spillOnset(max(c.x - 1.25, 0.0))
        let eg = spillOnset(max(c.y - 1.25, 0.0))
        let eb = spillOnset(max(c.z - 1.05, 0.0))

        @inline(__always)
        func excessGate(_ cj: Float, _ ci: Float) -> Float {
            smoothRamp(0.0, max(0.35 * cj, 1e-4), max(cj - ci, 0.0))
        }

        let rAdd = 0.12 * eg * excessGate(c.y, c.x) + 0.24 * eb * excessGate(c.z, c.x)
        let gAdd = 0.15 * er * excessGate(c.x, c.y) + 0.30 * eb * excessGate(c.z, c.y)
        let bAdd = 0.11 * er * excessGate(c.x, c.z) + 0.15 * eg * excessGate(c.y, c.z)
        return c + SIMD3<Float>(rAdd, gAdd, bAdd)
    }

    @inline(__always)
    private static func evaluateNeutralP3Linear(
        _ c: SIMD3<Float>,
        hd: HDParams,
        dirStrength: Float,
        densityStrength: Float,
        baseSat: Float,
        hiDesat: Float
    ) -> SIMD3<Float> {
        let c1 = applyDIRLinearP3(c, strength: dirStrength)
        let c2 = applyAbneyPathToWhiteP3(c1)

        let pc = SIMD3<Float>(hd.eval(c2.x), hd.eval(c2.y), hd.eval(c2.z))
        let p3Weights = SIMD3<Float>(0.228975, 0.691739, 0.079286)
        let lumaIn = simd_dot(c2, p3Weights)
        let lMap = hd.eval(lumaIn)
        let lScale = (lumaIn > 1e-6) ? ((lMap - hd.dMinLin) / lumaIn) : 0.0
        let luRaw = SIMD3<Float>(repeating: hd.dMinLin) + c2 * lScale

        let capKnee = 0.82 * hd.whiteCeilLin
        let capSpan = max(hd.whiteCeilLin - capKnee, 0.04)

        @inline(__always)
        func softCapChannel(_ uVal: Float, _ srcVal: Float) -> Float {
            guard uVal > capKnee else { return uVal }
            let ex = (uVal - capKnee) / capSpan
            let capped = capKnee + capSpan * ((ex * (1.0 + ex)) / (1.0 + ex + ex * ex))
            let gate = smoothRamp(0.0, max(0.25 * srcVal, 1e-4), srcVal - lumaIn)
            return uVal + (capped - uVal) * gate
        }

        let lu = SIMD3<Float>(
            softCapChannel(luRaw.x, c2.x),
            softCapChannel(luRaw.y, c2.y),
            softCapChannel(luRaw.z, c2.z)
        )
        let wLuma = 0.82 * smoothRamp(0.14, 0.44, lumaIn) * (1.0 - smoothRamp(1.80, max(hd.W, 3.20), lumaIn))
        var mapped = pc * (1.0 - wLuma) + lu * wLuma

        let outLuma = simd_dot(mapped, p3Weights)
        let chroma = max(mapped.x, max(mapped.y, mapped.z)) - min(mapped.x, min(mapped.y, mapped.z))
        let densityDrop = chroma * outLuma * max(0.0, hd.whiteCeilLin - outLuma) * densityStrength
        mapped *= max(0.0, 1.0 - densityDrop)

        let outLuma2 = simd_dot(mapped, p3Weights)
        let hiFade = hiDesat * pow(smoothRamp(0.70, hd.whiteCeilLin, outLuma2), 1.5)
        let satEff = baseSat * (1.0 - hiFade)
        var boosted = SIMD3<Float>(repeating: outLuma2) + (mapped - SIMD3<Float>(repeating: outLuma2)) * satEff
        let minB = min(boosted.x, min(boosted.y, boosted.z))
        if satEff > 1.0 && minB < 0.0 && outLuma2 > 1e-5 {
            let safeScale = outLuma2 / max(outLuma2 - minB, 1e-5)
            boosted = SIMD3<Float>(repeating: outLuma2) + (boosted - SIMD3<Float>(repeating: outLuma2)) * safeScale
        }
        return simd_clamp(boosted, SIMD3<Float>(repeating: 0.0), SIMD3<Float>(repeating: 1.0))
    }

    private static func buildNeutralHDRP3LUT(
        title: String,
        hd: HDParams,
        dirStrength: Float,
        densityStrength: Float,
        baseSat: Float,
        hiDesat: Float
    ) -> LUT3D {
        let n = hdrLutSize
        let axis = unshapedAxis48
        var data = [SIMD4<Float>]()
        data.reserveCapacity(n * n * n)

        for b in 0..<n {
            let cb = axis[b]
            for g in 0..<n {
                let cg = axis[g]
                for r in 0..<n {
                    if r == g && g == b {
                        // Bit-exact R == G == B neutral gray axis invariance
                        let s = linearToSRGBChannel(hd.eval(cb))
                        data.append(SIMD4<Float>(s, s, s, 1.0))
                    } else {
                        let p3Lin = evaluateNeutralP3Linear(
                            SIMD3<Float>(axis[r], cg, cb),
                            hd: hd,
                            dirStrength: dirStrength,
                            densityStrength: densityStrength,
                            baseSat: baseSat,
                            hiDesat: hiDesat
                        )
                        data.append(SIMD4<Float>(
                            linearToSRGBChannel(p3Lin.x),
                            linearToSRGBChannel(p3Lin.y),
                            linearToSRGBChannel(p3Lin.z),
                            1.0
                        ))
                    }
                }
            }
        }
        return LUT3D(title: title, size: n, flags: 1, data: data)
    }

    private static func buildStyledHDRP3LUT(
        title: String,
        hd: HDParams,
        dirStrength: Float,
        densityStrength: Float,
        baseSat: Float,
        hiDesat: Float,
        shadowTintP3: SIMD3<Float>,
        highlightTintP3: SIMD3<Float>
    ) -> LUT3D {
        let n = hdrLutSize
        let axis = unshapedAxis48
        let p3Weights = SIMD3<Float>(0.228975, 0.691739, 0.079286)
        var data = [SIMD4<Float>]()
        data.reserveCapacity(n * n * n)

        for b in 0..<n {
            let cb = axis[b]
            for g in 0..<n {
                let cg = axis[g]
                for r in 0..<n {
                    var p3Lin = evaluateNeutralP3Linear(
                        SIMD3<Float>(axis[r], cg, cb),
                        hd: hd,
                        dirStrength: dirStrength,
                        densityStrength: densityStrength,
                        baseSat: baseSat,
                        hiDesat: hiDesat
                    )
                    let lum = simd_dot(p3Lin, p3Weights)
                    let shMask = smoothRamp(0.002, 0.04, lum) * (1.0 - smoothRamp(0.12, 0.55, lum))
                    let hiMask = smoothRamp(0.25, 0.80, lum) * (1.0 - smoothRamp(0.88, 0.99, lum))
                    p3Lin = simd_clamp(
                        p3Lin + shadowTintP3 * shMask + highlightTintP3 * hiMask,
                        SIMD3<Float>(repeating: 0.0),
                        SIMD3<Float>(repeating: 1.0)
                    )
                    data.append(SIMD4<Float>(
                        linearToSRGBChannel(p3Lin.x),
                        linearToSRGBChannel(p3Lin.y),
                        linearToSRGBChannel(p3Lin.z),
                        1.0
                    ))
                }
            }
        }
        return LUT3D(title: title, size: n, flags: 1, data: data)
    }

    private static func buildMonoHDRP3LUT(
        title: String,
        hd: HDParams,
        spectralWeightsP3: SIMD3<Float>
    ) -> LUT3D {
        let n = hdrLutSize
        let axis = unshapedAxis48
        let normW = spectralWeightsP3 / max(spectralWeightsP3.x + spectralWeightsP3.y + spectralWeightsP3.z, 1e-5)
        var data = [SIMD4<Float>]()
        data.reserveCapacity(n * n * n)

        for b in 0..<n {
            let cb = axis[b]
            for g in 0..<n {
                let cg = axis[g]
                for r in 0..<n {
                    let monoExp = (r == g && g == b) ? cb : simd_dot(SIMD3<Float>(axis[r], cg, cb), normW)
                    let s = linearToSRGBChannel(hd.eval(monoExp))
                    data.append(SIMD4<Float>(s, s, s, 1.0))
                }
            }
        }
        return LUT3D(title: title, size: n, flags: 1, data: data)
    }
}
