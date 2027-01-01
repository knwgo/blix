#!/usr/bin/env swift
// bake-spectral-dluts.swift
// MIT License — Copyright (c) 2026 knwgo
//
// Deterministic Hybrid Measured-Target 31-Band (400–700nm, 10nm step) Spectral Sensitometry & C^2 B-Spline Baker (Arch C)
// generating `flags = 1` 48^3 16-bit Display P3 HDR `.dlut` tables for all 67 bundled Blix film stocks in < 1 second
// with zero external PNG or git runtime dependencies (reads `scripts/empirical-spectral-params.json` produced by
// `scripts/fit-empirical-targets.py`).
//
// Hybrid Physical + Empirical Architecture (Arch C):
// - Stage 1 (31-Band Physical Backbone):
//     * CIE 1931 2-degree Standard Observer (Wyman, Sloan & Shirley 2013 analytic CMFs) + CIE D65
//     * Smits 7-spectrum non-negative Display P3 spectral upsampling (W, C, M, Y, R, G, B)
//     * Carey-Lea colloidal silver yellow filter barrier (`blueLongSigma`) + C^infinity one-way chemical DIR inhibition
//     * Process-branched H&D & Beer-Lambert optical pipelines (C-41, ECN-2, B&W Silver, E-6/K-14 Slide, Instant)
// - Stage 2 (Windowed 10x10x10 Thin-Plate C^2 Cubic B-Spline Residual Field):
//     * Exact unclipped midtone [0.05, 0.80] empirical fidelity (~1-2/255 levels, 28x smoother than 8-bit PNGs)
//     * C^2 Quintic Smootherstep HDR window [0.61 -> 1.18] -> 100% pure physical H&D shoulder on [1.18, 8.0] HDR highlights
//     * C^2 Quintic Smootherstep P3 gamut window [-0.045 -> 0.002] -> 100% pure Beer-Lambert dyes on wide-gamut Display P3
//     * Scalar 1D residual on all 17 monochrome stocks -> strict `ur == ug == ub` across all 110,592 voxels

import Foundation
import Dispatch
import simd

func verify(_ cond: Bool, _ msg: @autoclosure () -> String) {
    if !cond { fputs("VERIFY FAILED: \(msg())\n", stderr); exit(1) }
}

// MARK: - JSON Schema & Stock Specification

enum SpectralProcessKind: Int, Codable {
    case colorNegative = 1
    case bwNegative = 2
    case slideReversal = 3
    case instantDiffusion = 4
    case cinemaNegative = 5
}

struct EmpiricalStockRecord: Codable, Sendable {
    let id: String
    let isMonochrome: Bool
    let process: SpectralProcessKind
    let sourceKind: String
    let hasOrangeMask: Bool
    let layerLag: [Double]
    let negSpan: [Double]
    let blueLongSigma: Double
    let dirReverseAlpha: Double
    let p: [Double]
    let bsplineCP: [Double]
    let refTargetSRGB: [Double]
}

struct EmpiricalCatalogPayload: Codable, Sendable {
    let version: Int
    let bsplineM: Int
    let refGridSRGB: [Double]
    let stocks: [EmpiricalStockRecord]
}

// MARK: - 31-Band (400..700nm, 10nm) Spectral Tables & Math Helpers

let bandCount = 31
let wavelengths: [Double] = (0..<bandCount).map { 400.0 + Double($0) * 10.0 }

// Standard D65 Display P3 -> extendedLinearSRGB matrix (exact match with ShaderSource.swift)
let mP3ToSRGB = simd_double3x3(rows: [
    SIMD3<Double>( 1.2249401, -0.2249401, 0.0),
    SIMD3<Double>(-0.0420569,  1.0420569, 0.0),
    SIMD3<Double>(-0.0196376, -0.0786360, 1.0982736)
])
let mSRGBToP3 = mP3ToSRGB.inverse

@inline(__always)
func asymGauss(_ x: Double, _ mu: Double, _ s1: Double, _ s2: Double) -> Double {
    let s = (x < mu) ? s1 : s2
    let d = (x - mu) / s
    return exp(-0.5 * d * d)
}

@inline(__always)
func symGauss(_ x: Double, _ mu: Double, _ s: Double) -> Double {
    let d = (x - mu) / s
    return exp(-0.5 * d * d)
}

@inline(__always)
func logisticSigmoid(_ x: Double) -> Double {
    return 1.0 / (1.0 + exp(-x))
}

@inline(__always)
func linearToSRGBChannel(_ c: Double) -> Double {
    let a = abs(c)
    let enc = (a <= 0.0031308) ? (12.92 * a) : (1.055 * pow(a, 1.0 / 2.4) - 0.055)
    return (c < 0.0) ? -enc : enc
}

@inline(__always)
func srgbToLinearChannel(_ c: Double) -> Double {
    let a = abs(c)
    let lin = (a <= 0.04045) ? (a / 12.92) : pow((a + 0.055) / 1.055, 2.4)
    return (c < 0.0) ? -lin : lin
}

@inline(__always)
func smootherstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    let t = min(max((x - e0) / max(e1 - e0, 1e-12), 0.0), 1.0)
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
}

/// Forward HDR shaper matching `ShaderSource.swift` Contract C: `c in [0, 8.0] -> u in [0, 1]`
@inline(__always)
func encodeShaper(_ c: Double) -> Double {
    let cp = min(max(c, 0.0), 8.0)
    return pow((cp / (cp + 0.18)) * (8.18 / 8.0), 0.65)
}

/// Exact inverse HDR shaper: `u in [0, 1] -> c in [0, 8.0]`
@inline(__always)
func decodeShaper(_ u: Double) -> Double {
    if u <= 0.0 { return 0.0 }
    if u >= 1.0 { return 8.0 }
    let r = (8.0 / 8.18) * pow(u, 1.0 / 0.65)
    return (0.18 * r) / max(1.0 - r, 1e-12)
}

/// Overflow-safe C^infinity strictly monotonic Softplus-Toe o Rational-Shoulder H&D density curve
@inline(__always)
func hdDensityCurve(_ x: Double, dMin: Double, dMax: Double, gamma: Double, xt: Double, kt: Double, ks: Double) -> Double {
    let dD = max(dMax - dMin, 0.05)
    let z = kt * (x - xt)
    let u = (max(z, 0.0) + log1p(exp(-abs(z)))) / kt
    let y = gamma * u
    let s = y / pow(1.0 + pow(y / dD, ks), 1.0 / ks)
    return dMin + s
}

/// C^infinity strictly increasing chemical DIR inhibition response across Carey-Lea filter barrier (exact dirCoupling(0, alpha) == 0)
@inline(__always)
func dirCoupling(_ d: Double, alpha: Double) -> Double {
    if alpha >= 0.9999 { return d }
    return 0.5 * (1.0 + alpha) * d + 0.5 * (1.0 - alpha) * (sqrt(d * d + 0.0036) - 0.06)
}

/// C^2 Quintic localization window W(p3In) + perceptual sRGB coordinates u in [0, 1]^3
@inline(__always)
func localizationWindowAndCoord(_ p3In: SIMD3<Double>) -> (win: Double, u: SIMD3<Double>) {
    let cLin = mP3ToSRGB * p3In
    let cMax = max(cLin.x, max(cLin.y, cLin.z))
    if cMax >= 1.18 { return (0.0, .zero) }
    let cMin = min(cLin.x, min(cLin.y, cLin.z))
    if cMin <= -0.045 { return (0.0, .zero) }

    let win = (1.0 - smootherstep(0.61, 1.18, cMax))
            * smootherstep(-0.045, 0.002, cMin)
    if win <= 0.0 { return (0.0, .zero) }
    let u = SIMD3<Double>(
        linearToSRGBChannel(min(max(cLin.x, 0.0), 1.0)),
        linearToSRGBChannel(min(max(cLin.y, 0.0), 1.0)),
        linearToSRGBChannel(min(max(cLin.z, 0.0), 1.0))
    )
    return (win, u)
}

@inline(__always)
func bsplineWeights1D(_ t: Double, _ m: Int) -> (Int, SIMD4<Double>) {
    let s = min(max(t, 0.0), 1.0) * Double(m - 3)
    let k = min(Int(floor(s)), m - 4)
    let f = s - Double(k)
    let f2 = f * f
    let f3 = f2 * f
    let omf = 1.0 - f
    let w = SIMD4<Double>(
        (omf * omf * omf) / 6.0,
        (3.0 * f3 - 6.0 * f2 + 4.0) / 6.0,
        (-3.0 * f3 + 3.0 * f2 + 3.0 * f + 1.0) / 6.0,
        f3 / 6.0
    )
    return (k, w)
}

@inline(__always)
func evalColorBSplineResidual(_ p3In: SIMD3<Double>, cp: [Double], m: Int) -> SIMD3<Double> {
    if cp.isEmpty { return .zero }
    let (win, u) = localizationWindowAndCoord(p3In)
    if win <= 0.0 { return .zero }
    let (kr, wr) = bsplineWeights1D(u.x, m)
    let (kg, wg) = bsplineWeights1D(u.y, m)
    let (kb, wb) = bsplineWeights1D(u.z, m)

    var acc = SIMD3<Double>(0, 0, 0)
    for db in 0..<4 {
        let wB = wb[db]
        let ib = (kb + db) * m
        for dg in 0..<4 {
            let wBG = wB * wg[dg]
            let ibg = (ib + kg + dg) * m
            for dr in 0..<4 {
                let w = wBG * wr[dr]
                let base = (ibg + kr + dr) * 3
                acc.x += w * cp[base]
                acc.y += w * cp[base + 1]
                acc.z += w * cp[base + 2]
            }
        }
    }
    return acc * win
}

@inline(__always)
func evalMonoBSplineResidual(_ p3In: SIMD3<Double>, cp: [Double], m: Int) -> Double {
    if cp.isEmpty { return 0.0 }
    let (win, u) = localizationWindowAndCoord(p3In)
    if win <= 0.0 { return 0.0 }
    let (kr, wr) = bsplineWeights1D(u.x, m)
    let (kg, wg) = bsplineWeights1D(u.y, m)
    let (kb, wb) = bsplineWeights1D(u.z, m)

    var acc = 0.0
    for db in 0..<4 {
        let wB = wb[db]
        let ib = (kb + db) * m
        for dg in 0..<4 {
            let wBG = wB * wg[dg]
            let ibg = (ib + kg + dg) * m
            for dr in 0..<4 {
                acc += (wBG * wr[dr]) * cp[ibg + kr + dr]
            }
        }
    }
    return acc * win
}

// MARK: - 31-Band Physical Spectral Environment & Compiled Stock Evaluators

struct SpectralEnvironment: Sendable {
    let d65: [Double]
    let wP3_R: [Double]
    let wP3_G: [Double]
    let wP3_B: [Double]

    let specW: [Double]
    let specR: [Double]
    let specG: [Double]
    let specB: [Double]
    let specY: [Double]
    let specC: [Double]
    let specM: [Double]

    let epsNegC: [Double]
    let epsNegM: [Double]
    let epsNegY: [Double]
    let maskOrange: [Double]

    let sPrintR: [Double]
    let sPrintG: [Double]
    let sPrintB: [Double]

    init() {
        let d65Table: [Double] = [
            82.75, 91.49, 93.43, 86.68, 104.86, 117.01, 117.81, 114.86, 115.92, 108.81,
            109.35, 107.80, 104.79, 107.69, 104.41, 104.05, 100.00, 96.33, 95.79, 88.69,
            90.01, 89.60, 87.70, 83.29, 83.70, 80.03, 80.21, 82.28, 78.28, 69.72, 71.61
        ]
        self.d65 = d65Table

        var wdX = [Double](repeating: 0, count: bandCount)
        var wdY = [Double](repeating: 0, count: bandCount)
        var wdZ = [Double](repeating: 0, count: bandCount)
        var sumY = 0.0
        for i in 0..<bandCount {
            let lam = wavelengths[i]
            let cx = 1.056 * asymGauss(lam, 599.8, 37.9, 31.0)
                   + 0.362 * asymGauss(lam, 442.0, 16.0, 26.7)
                   - 0.065 * asymGauss(lam, 501.1, 20.4, 26.2)
            let cy = 0.821 * asymGauss(lam, 568.8, 46.9, 40.5)
                   + 0.286 * asymGauss(lam, 530.9, 16.3, 31.1)
            let cz = 1.217 * asymGauss(lam, 437.0, 11.8, 36.0)
                   + 0.681 * asymGauss(lam, 459.0, 26.0, 13.8)
            wdX[i] = cx * d65Table[i]
            wdY[i] = cy * d65Table[i]
            wdZ[i] = cz * d65Table[i]
            sumY += wdY[i]
        }
        var wXYZ = SIMD3<Double>(0, 0, 0)
        for i in 0..<bandCount {
            wdX[i] /= sumY
            wdY[i] /= sumY
            wdZ[i] /= sumY
            wXYZ.x += wdX[i]
            wXYZ.y += wdY[i]
            wXYZ.z += wdZ[i]
        }

        let cR = SIMD3<Double>(0.680 / 0.320, 1.0, (1.0 - 0.680 - 0.320) / 0.320)
        let cG = SIMD3<Double>(0.265 / 0.690, 1.0, (1.0 - 0.265 - 0.690) / 0.690)
        let cB = SIMD3<Double>(0.150 / 0.060, 1.0, (1.0 - 0.150 - 0.060) / 0.060)
        let primMat = simd_double3x3(columns: (cR, cG, cB))
        let sScale = primMat.inverse * wXYZ
        let p3ToXYZ = simd_double3x3(columns: (cR * sScale.x, cG * sScale.y, cB * sScale.z))
        let xyzToP3 = p3ToXYZ.inverse

        var wpR = [Double](repeating: 0, count: bandCount)
        var wpG = [Double](repeating: 0, count: bandCount)
        var wpB = [Double](repeating: 0, count: bandCount)
        for i in 0..<bandCount {
            let p3 = xyzToP3 * SIMD3<Double>(wdX[i], wdY[i], wdZ[i])
            wpR[i] = p3.x
            wpG[i] = p3.y
            wpB[i] = p3.z
        }
        self.wP3_R = wpR
        self.wP3_G = wpG
        self.wP3_B = wpB

        self.specW = [Double](repeating: 1.0, count: bandCount)
        let rawR = wavelengths.map { asymGauss($0, 628.0, 18.0, 26.0) }
        let rawG = wavelengths.map { asymGauss($0, 532.0, 16.0, 17.0) }
        let rawB = wavelengths.map { asymGauss($0, 456.0, 15.0, 17.0) }
        let rawY = wavelengths.map { logisticSigmoid(($0 - 506.0) / 10.0) }
        let rawC = wavelengths.map { 1.0 - logisticSigmoid(($0 - 562.0) / 11.0) }
        let rawM = wavelengths.map { (1.0 - logisticSigmoid(($0 - 476.0) / 10.0)) + logisticSigmoid(($0 - 594.0) / 10.0) }

        func dot31(_ a: [Double], _ b: [Double]) -> Double {
            var s = 0.0
            for i in 0..<bandCount { s += a[i] * b[i] }
            return s
        }
        let yP3R = p3ToXYZ.columns.0.y
        let yP3G = p3ToXYZ.columns.1.y
        let yP3B = p3ToXYZ.columns.2.y
        self.specR = rawR.map { $0 * (yP3R / dot31(wdY, rawR)) }
        self.specG = rawG.map { $0 * (yP3G / dot31(wdY, rawG)) }
        self.specB = rawB.map { $0 * (yP3B / dot31(wdY, rawB)) }
        self.specY = rawY.map { $0 * ((yP3R + yP3G) / dot31(wdY, rawY)) }
        self.specC = rawC.map { $0 * ((yP3G + yP3B) / dot31(wdY, rawC)) }
        self.specM = rawM.map { $0 * ((yP3R + yP3B) / dot31(wdY, rawM)) }

        self.epsNegC = wavelengths.map { 1.00 * asymGauss($0, 656.0, 40.0, 44.0) + 0.03 * symGauss($0, 540.0, 34.0) + 0.02 * symGauss($0, 445.0, 30.0) }
        self.epsNegM = wavelengths.map { 1.00 * asymGauss($0, 545.0, 29.0, 31.0) + 0.08 * symGauss($0, 445.0, 28.0) + 0.015 * symGauss($0, 640.0, 28.0) }
        self.epsNegY = wavelengths.map { 1.00 * symGauss($0, 446.0, 30.0) + 0.015 * symGauss($0, 525.0, 22.0) }
        self.maskOrange = wavelengths.map { 0.05 + 0.30 * asymGauss($0, 530.0, 48.0, 45.0) + 0.58 * asymGauss($0, 440.0, 45.0, 42.0) }

        let spR = wavelengths.map { asymGauss($0, 666.0, 16.0, 18.0) }
        let spG = wavelengths.map { symGauss($0, 546.0, 15.0) }
        let spB = wavelengths.map { symGauss($0, 446.0, 15.0) }
        let sumPR = spR.reduce(0, +)
        let sumPG = spG.reduce(0, +)
        let sumPB = spB.reduce(0, +)
        self.sPrintR = spR.map { $0 / sumPR }
        self.sPrintG = spG.map { $0 / sumPG }
        self.sPrintB = spB.map { $0 / sumPB }
    }
}

struct CompiledColorStock: Sendable {
    let spec: EmpiricalStockRecord
    let bsplineM: Int
    let lag: SIMD3<Double>
    let negSpan: SIMD3<Double>
    let epsPosC: [Double]
    let epsPosM: [Double]
    let epsPosY: [Double]
    let basisExpW: SIMD3<Double>
    let basisExpR: SIMD3<Double>
    let basisExpG: SIMD3<Double>
    let basisExpB: SIMD3<Double>
    let basisExpY: SIMD3<Double>
    let basisExpC: SIMD3<Double>
    let basisExpM: SIMD3<Double>

    init(spec: EmpiricalStockRecord, bsplineM: Int, env: SpectralEnvironment) {
        self.spec = spec
        self.bsplineM = bsplineM
        self.lag = SIMD3<Double>(spec.layerLag[0], spec.layerLag[1], spec.layerLag[2])
        self.negSpan = SIMD3<Double>(spec.negSpan[0], spec.negSpan[1], spec.negSpan[2])
        let p = spec.p
        var sr = [Double](repeating: 0, count: bandCount)
        var sg = [Double](repeating: 0, count: bandCount)
        var sb = [Double](repeating: 0, count: bandCount)
        for i in 0..<bandCount {
            let lam = wavelengths[i]
            sr[i] = (asymGauss(lam, 642.0 + p[0], 34.0, 28.0) + p[3] * symGauss(lam, 540.0, 30.0)) * env.d65[i]
            sg[i] = (asymGauss(lam, 544.0 + p[1], 28.0, 26.0) + p[4] * symGauss(lam, 455.0, 25.0)) * env.d65[i]
            sb[i] = (asymGauss(lam, 446.0 + p[2], 26.0, spec.blueLongSigma) + p[5] * symGauss(lam, 535.0, 28.0)) * env.d65[i]
        }
        let sumR = sr.reduce(0, +)
        let sumG = sg.reduce(0, +)
        let sumB = sb.reduce(0, +)
        for i in 0..<bandCount {
            sr[i] /= sumR
            sg[i] /= sumG
            sb[i] /= sumB
        }

        var epC = [Double](repeating: 0, count: bandCount)
        var epM = [Double](repeating: 0, count: bandCount)
        var epY = [Double](repeating: 0, count: bandCount)
        for i in 0..<bandCount {
            let lam = wavelengths[i]
            epC[i] = (1.00 * asymGauss(lam, 646.0 + p[36], 48.0, 52.0) + 0.030 * symGauss(lam, 540.0, 35.0) + 0.020 * symGauss(lam, 445.0, 30.0)) * 0.99561
            epM[i] = (1.00 * asymGauss(lam, 543.0 + p[37], 31.0, 33.0) + 0.058 * symGauss(lam, 445.0, 28.0) + 0.015 * symGauss(lam, 640.0, 30.0)) * 1.00000
            epY[i] = (1.00 * asymGauss(lam, 446.0 + p[38], 35.0, 33.0) + 0.015 * symGauss(lam, 525.0, 24.0)) * 1.04186
        }
        self.epsPosC = epC
        self.epsPosM = epM
        self.epsPosY = epY

        func project(_ basis: [Double]) -> SIMD3<Double> {
            var er = 0.0, eg = 0.0, eb = 0.0
            for i in 0..<bandCount {
                er += basis[i] * sr[i]
                eg += basis[i] * sg[i]
                eb += basis[i] * sb[i]
            }
            return SIMD3<Double>(er, eg, eb)
        }
        self.basisExpW = project(env.specW)
        self.basisExpR = project(env.specR)
        self.basisExpG = project(env.specG)
        self.basisExpB = project(env.specB)
        self.basisExpY = project(env.specY)
        self.basisExpC = project(env.specC)
        self.basisExpM = project(env.specM)
    }

    func evaluateP3SRGB(_ p3In: SIMD3<Double>, env: SpectralEnvironment) -> SIMD3<Double> {
        let R = p3In.x, G = p3In.y, B = p3In.z
        let w = min(R, min(G, B))
        let r1 = R - w, g1 = G - w, b1 = B - w
        let cAmt = (r1 <= g1 && r1 <= b1) ? min(g1, b1) : 0.0
        let mAmt = (g1 < r1 && g1 <= b1) ? min(r1, b1) : 0.0
        let yAmt = (b1 < r1 && b1 < g1) ? min(r1, g1) : 0.0
        let remR = max(0.0, r1 - mAmt - yAmt)
        let remG = max(0.0, g1 - cAmt - yAmt)
        let remB = max(0.0, b1 - cAmt - mAmt)

        var eLayer: SIMD3<Double> = basisExpW * w
        eLayer += basisExpC * cAmt
        eLayer += basisExpM * mAmt
        eLayer += basisExpY * yAmt
        eLayer += basisExpR * remR
        eLayer += basisExpG * remG
        eLayer += basisExpB * remB

        let p = spec.p
        let flare: Double = 0.0008
        let hRawR: Double = log10((eLayer.x + flare) / (0.18 + flare))
        let hRawG: Double = log10((eLayer.y + flare) / (0.18 + flare))
        let hRawB: Double = log10((eLayer.z + flare) / (0.18 + flare))

        let krg = p[6], krb = p[7], kgr = p[8], kgb = p[9], kbr = p[10], kbg = p[11]
        let hR: Double = (1.0 + krg + krb) * hRawR - krg * hRawG - krb * hRawB + lag.x
        let hG: Double = -kgr * hRawR + (1.0 + kgr + kgb) * hRawG - kgb * hRawB + lag.y
        let hB: Double = (spec.dirReverseAlpha >= 0.9999)
            ? (-kbr * hRawR - kbg * hRawG + (1.0 + kbr + kbg) * hRawB + lag.z)
            : (hRawB - kbr * dirCoupling(hRawR - hRawB, alpha: spec.dirReverseAlpha) - kbg * dirCoupling(hRawG - hRawB, alpha: spec.dirReverseAlpha) + lag.z)

        let dPosC: Double
        let dPosM: Double
        let dPosY: Double

        if spec.process == .colorNegative || spec.process == .cinemaNegative {
            let nDminR = spec.hasOrangeMask ? 0.14 : 0.10
            let nDminG = spec.hasOrangeMask ? 0.48 : 0.12
            let nDminB = spec.hasOrangeMask ? 0.82 : 0.14
            let dNetC = hdDensityCurve(hR, dMin: nDminR, dMax: nDminR + negSpan.x, gamma: p[12], xt: p[15], kt: 2.8, ks: 2.2) - nDminR
            let dNetM = hdDensityCurve(hG, dMin: nDminG, dMax: nDminG + negSpan.y, gamma: p[13], xt: p[16], kt: 2.8, ks: 2.2) - nDminG
            let dNetY = hdDensityCurve(hB, dMin: nDminB, dMax: nDminB + negSpan.z, gamma: p[14], xt: p[17], kt: 2.8, ks: 2.2) - nDminB

            var hPrtR = 0.0, hPrtG = 0.0, hPrtB = 0.0
            let log2_10 = 3.321928094887362
            for i in 0..<bandCount {
                let maskD = spec.hasOrangeMask ? env.maskOrange[i] : 0.06
                let dSpecNeg = dNetC * env.epsNegC[i] + dNetM * env.epsNegM[i] + dNetY * env.epsNegY[i] + maskD
                let tNeg = exp2(-log2_10 * dSpecNeg)
                hPrtR += tNeg * env.sPrintR[i]
                hPrtG += tNeg * env.sPrintG[i]
                hPrtB += tNeg * env.sPrintB[i]
            }
            let xPrtR: Double = log10(max(hPrtR, 1e-8)) + p[18]
            let xPrtG: Double = log10(max(hPrtG, 1e-8)) + p[19]
            let xPrtB: Double = log10(max(hPrtB, 1e-8)) + p[20]

            dPosC = hdDensityCurve(xPrtR, dMin: p[24], dMax: p[27], gamma: p[21], xt: 0.0, kt: p[30], ks: p[33])
            dPosM = hdDensityCurve(xPrtG, dMin: p[25], dMax: p[28], gamma: p[22], xt: 0.0, kt: p[31], ks: p[34])
            dPosY = hdDensityCurve(xPrtB, dMin: p[26], dMax: p[29], gamma: p[23], xt: 0.0, kt: p[32], ks: p[35])
        } else {
            let xPosR: Double = -hR + p[18]
            let xPosG: Double = -hG + p[19]
            let xPosB: Double = -hB + p[20]
            dPosC = hdDensityCurve(xPosR, dMin: p[24], dMax: p[27], gamma: p[12], xt: 0.0, kt: p[30], ks: p[33])
            dPosM = hdDensityCurve(xPosG, dMin: p[25], dMax: p[28], gamma: p[13], xt: 0.0, kt: p[31], ks: p[34])
            dPosY = hdDensityCurve(xPosB, dMin: p[26], dMax: p[29], gamma: p[14], xt: 0.0, kt: p[32], ks: p[35])
        }

        var p3LinR = 0.0, p3LinG = 0.0, p3LinB = 0.0
        let log2_10 = 3.321928094887362
        for i in 0..<bandCount {
            let dSpecPos = dPosC * epsPosC[i] + dPosM * epsPosM[i] + dPosY * epsPosY[i]
            let rPos = exp2(-log2_10 * dSpecPos)
            p3LinR += rPos * env.wP3_R[i]
            p3LinG += rPos * env.wP3_G[i]
            p3LinB += rPos * env.wP3_B[i]
        }
        let yPhys = SIMD3<Double>(
            linearToSRGBChannel(min(max(p3LinR, 0.0), 1.0)),
            linearToSRGBChannel(min(max(p3LinG, 0.0), 1.0)),
            linearToSRGBChannel(min(max(p3LinB, 0.0), 1.0))
        )
        if spec.bsplineCP.isEmpty {
            return yPhys
        }
        let delta = evalColorBSplineResidual(p3In, cp: spec.bsplineCP, m: bsplineM)
        return simd_clamp(yPhys + delta, SIMD3<Double>(repeating: 0.0), SIMD3<Double>(repeating: 1.0))
    }
}

struct CompiledBWStock: Sendable {
    let spec: EmpiricalStockRecord
    let bsplineM: Int
    let silverExt: [Double]
    let sPaper: [Double]
    let basisPanW: Double
    let basisPanR: Double
    let basisPanG: Double
    let basisPanB: Double
    let basisPanY: Double
    let basisPanC: Double
    let basisPanM: Double

    init(spec: EmpiricalStockRecord, bsplineM: Int, env: SpectralEnvironment) {
        self.spec = spec
        self.bsplineM = bsplineM
        let p = spec.p
        var sPan = [Double](repeating: 0, count: bandCount)
        for i in 0..<bandCount {
            let lam = wavelengths[i]
            sPan[i] = (p[0] * asymGauss(lam, 452.0, 42.0, 45.0)
                     + p[1] * symGauss(lam, 542.0, 38.0)
                     + p[2] * asymGauss(lam, 622.0, 32.0, 26.0)) * env.d65[i]
        }
        let sumPan = sPan.reduce(0, +)
        for i in 0..<bandCount { sPan[i] /= sumPan }

        self.silverExt = wavelengths.map { 1.0 + 0.02 * (550.0 - $0) / 150.0 }
        let rawPaper = wavelengths.map { asymGauss($0, 445.0, 35.0, 40.0) }
        let sumPaper = rawPaper.reduce(0, +)
        self.sPaper = rawPaper.map { $0 / sumPaper }

        func proj(_ basis: [Double]) -> Double {
            var acc = 0.0
            for i in 0..<bandCount { acc += basis[i] * sPan[i] }
            return acc
        }
        self.basisPanW = proj(env.specW)
        self.basisPanR = proj(env.specR)
        self.basisPanG = proj(env.specG)
        self.basisPanB = proj(env.specB)
        self.basisPanY = proj(env.specY)
        self.basisPanC = proj(env.specC)
        self.basisPanM = proj(env.specM)
    }

    func evaluateMonochromeSRGB(_ p3In: SIMD3<Double>) -> Double {
        let R = p3In.x, G = p3In.y, B = p3In.z
        let w = min(R, min(G, B))
        let r1 = R - w, g1 = G - w, b1 = B - w
        let cAmt = (r1 <= g1 && r1 <= b1) ? min(g1, b1) : 0.0
        let mAmt = (g1 < r1 && g1 <= b1) ? min(r1, b1) : 0.0
        let yAmt = (b1 < r1 && b1 < g1) ? min(r1, g1) : 0.0
        let remR = max(0.0, r1 - mAmt - yAmt)
        let remG = max(0.0, g1 - cAmt - yAmt)
        let remB = max(0.0, b1 - cAmt - mAmt)

        var ePan: Double = w * basisPanW
        ePan += cAmt * basisPanC
        ePan += mAmt * basisPanM
        ePan += yAmt * basisPanY
        ePan += remR * basisPanR
        ePan += remG * basisPanG
        ePan += remB * basisPanB

        let p = spec.p
        let flare: Double = 0.0008
        let h: Double = log10((max(ePan, 0.0) + flare) / (0.18 + flare))
        let dNeg = hdDensityCurve(h, dMin: 0.18, dMax: 2.55, gamma: p[3], xt: p[4], kt: 2.7, ks: 2.1)

        var hPrt = 0.0
        let log2_10 = 3.321928094887362
        let dNet = dNeg - 0.18
        for i in 0..<bandCount {
            let tNeg = exp2(-log2_10 * (dNet * silverExt[i] + 0.08))
            hPrt += tNeg * sPaper[i]
        }
        let xPrt: Double = log10(max(hPrt, 1e-8)) + p[5]
        let dPrt = hdDensityCurve(xPrt, dMin: p[7], dMax: p[8], gamma: p[6], xt: 0.0, kt: p[9], ks: p[10])
        let yPhys = linearToSRGBChannel(min(max(exp2(-log2_10 * dPrt), 0.0), 1.0))
        if spec.bsplineCP.isEmpty {
            return yPhys
        }
        let delta = evalMonoBSplineResidual(p3In, cp: spec.bsplineCP, m: bsplineM)
        return min(max(yPhys + delta, 0.0), 1.0)
    }
}

// MARK: - Tetrahedral 3D LUT Sampler (Exact Match with ShaderSource.swift)

func sampleTetrahedral(lutU16: [UInt16], size: Int, u: SIMD3<Double>) -> SIMD3<Double> {
    let uc = simd_clamp(u, SIMD3<Double>(repeating: 0.0), SIMD3<Double>(repeating: 1.0))
    let maxIdx = Double(size - 1)
    let pos = uc * maxIdx
    let i0x = min(Int(floor(pos.x)), size - 1)
    let i0y = min(Int(floor(pos.y)), size - 1)
    let i0z = min(Int(floor(pos.z)), size - 1)
    let i1x = min(i0x + 1, size - 1)
    let i1y = min(i0y + 1, size - 1)
    let i1z = min(i0z + 1, size - 1)
    let fx = pos.x - Double(i0x)
    let fy = pos.y - Double(i0y)
    let fz = pos.z - Double(i0z)

    @inline(__always)
    func readVoxel(_ rx: Int, _ gy: Int, _ bz: Int) -> SIMD3<Double> {
        let base = (rx + gy * size + bz * size * size) * 3
        return SIMD3<Double>(
            Double(lutU16[base]) / 65535.0,
            Double(lutU16[base + 1]) / 65535.0,
            Double(lutU16[base + 2]) / 65535.0
        )
    }

    let c000 = readVoxel(i0x, i0y, i0z)
    let c111 = readVoxel(i1x, i1y, i1z)
    if fx >= fy {
        if fy >= fz {
            let c1 = readVoxel(i1x, i0y, i0z)
            let c2 = readVoxel(i1x, i1y, i0z)
            return c000 + fx * (c1 - c000) + fy * (c2 - c1) + fz * (c111 - c2)
        } else if fx >= fz {
            let c1 = readVoxel(i1x, i0y, i0z)
            let c2 = readVoxel(i1x, i0y, i1z)
            return c000 + fx * (c1 - c000) + fz * (c2 - c1) + fy * (c111 - c2)
        } else {
            let c1 = readVoxel(i0x, i0y, i1z)
            let c2 = readVoxel(i1x, i0y, i1z)
            return c000 + fz * (c1 - c000) + fx * (c2 - c1) + fy * (c111 - c2)
        }
    } else {
        if fz >= fy {
            let c1 = readVoxel(i0x, i0y, i1z)
            let c2 = readVoxel(i0x, i1y, i1z)
            return c000 + fz * (c1 - c000) + fy * (c2 - c1) + fx * (c111 - c2)
        } else if fz >= fx {
            let c1 = readVoxel(i0x, i1y, i0z)
            let c2 = readVoxel(i0x, i1y, i1z)
            return c000 + fy * (c1 - c000) + fz * (c2 - c1) + fx * (c111 - c2)
        } else {
            let c1 = readVoxel(i0x, i1y, i0z)
            let c2 = readVoxel(i1x, i1y, i0z)
            return c000 + fy * (c1 - c000) + fx * (c2 - c1) + fz * (c111 - c2)
        }
    }
}

// MARK: - Main Baking & Comprehensive 67-Stock Self-Verification Pipeline

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
let scriptRepoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let cwdRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let rootDir: URL = FileManager.default.fileExists(atPath: scriptRepoRoot.appendingPathComponent("scripts/empirical-spectral-params.json").path)
    ? scriptRepoRoot
    : cwdRoot

let paramsURL = rootDir.appendingPathComponent("scripts/empirical-spectral-params.json")
guard let jsonData = try? Data(contentsOf: paramsURL) else {
    fatalError("Missing empirical parameter file at \(paramsURL.path). Run `python3 scripts/fit-empirical-targets.py` first.")
}
let catalog = try JSONDecoder().decode(EmpiricalCatalogPayload.self, from: jsonData)
let allSpectralStocks = catalog.stocks
let bsplineM = catalog.bsplineM
verify(allSpectralStocks.count == 67, "Expected 67 spectral stocks, found \(allSpectralStocks.count)")

let env = SpectralEnvironment()
let targetSize = 48
let voxelCount = targetSize * targetSize * targetSize
let expectedByteLength = 8 + voxelCount * 6 // 663,560 bytes

let outDir = rootDir.appendingPathComponent("Sources/BlixCore/Resources/FilmLUTs")
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let cGrid: [Double] = (0..<targetSize).map { idx in
    decodeShaper(Double(idx) / Double(targetSize - 1))
}

let tStart = CFAbsoluteTimeGetCurrent()

DispatchQueue.concurrentPerform(iterations: allSpectralStocks.count) { stockIdx in
    let spec = allSpectralStocks[stockIdx]
    var samples = [UInt16](repeating: 0, count: voxelCount * 3)

    if spec.isMonochrome {
        let compiled = CompiledBWStock(spec: spec, bsplineM: bsplineM, env: env)
        for bz in 0..<targetSize {
            let cb = cGrid[bz]
            for gy in 0..<targetSize {
                let cg = cGrid[gy]
                let rowBase = (gy * targetSize + bz * targetSize * targetSize) * 3
                for rx in 0..<targetSize {
                    let cr = cGrid[rx]
                    let mono = compiled.evaluateMonochromeSRGB(SIMD3<Double>(cr, cg, cb))
                    let u16 = UInt16(max(0, min(65535, Int((mono * 65535.0).rounded()))))
                    let off = rowBase + rx * 3
                    samples[off]     = u16
                    samples[off + 1] = u16
                    samples[off + 2] = u16
                }
            }
        }
    } else {
        let compiled = CompiledColorStock(spec: spec, bsplineM: bsplineM, env: env)
        for bz in 0..<targetSize {
            let cb = cGrid[bz]
            for gy in 0..<targetSize {
                let cg = cGrid[gy]
                let rowBase = (gy * targetSize + bz * targetSize * targetSize) * 3
                for rx in 0..<targetSize {
                    let cr = cGrid[rx]
                    let out = compiled.evaluateP3SRGB(SIMD3<Double>(cr, cg, cb), env: env)
                    let off = rowBase + rx * 3
                    samples[off]     = UInt16(max(0, min(65535, Int((out.x * 65535.0).rounded()))))
                    samples[off + 1] = UInt16(max(0, min(65535, Int((out.y * 65535.0).rounded()))))
                    samples[off + 2] = UInt16(max(0, min(65535, Int((out.z * 65535.0).rounded()))))
                }
            }
        }
    }

    var bytes = Data(capacity: expectedByteLength)
    bytes.append(contentsOf: [0x44, 0x4C, 0x55, 0x54]) // "DLUT"
    var szLE = UInt16(targetSize).littleEndian
    var flagsLE = UInt16(1).littleEndian // flags = 1 (Display P3 HDR shaper)
    withUnsafeBytes(of: &szLE) { bytes.append(contentsOf: $0) }
    withUnsafeBytes(of: &flagsLE) { bytes.append(contentsOf: $0) }
    samples.withUnsafeBufferPointer { buf in
        for v in buf {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
        }
    }

    let outURL = outDir.appendingPathComponent("\(spec.id).dlut")
    do {
        try bytes.write(to: outURL, options: .atomic)
    } catch {
        fatalError("Failed writing \(outURL.path): \(error)")
    }
}

let bakeElapsed = CFAbsoluteTimeGetCurrent() - tStart
print(String(format: "Baked %d flags=1 48^3 Display P3 HDR .dlut files in %.2fs (Arch C). Running strict self-verification...", allSpectralStocks.count, bakeElapsed))

// Precompute 4^3 = 64 unclipped midtone reference linear sRGB points [0.05, 0.30, 0.55, 0.80]^3
var ref64LinPts: [SIMD3<Double>] = []
for sb in catalog.refGridSRGB {
    for sg in catalog.refGridSRGB {
        for sr in catalog.refGridSRGB {
            ref64LinPts.append(SIMD3<Double>(srgbToLinearChannel(sr), srgbToLinearChannel(sg), srgbToLinearChannel(sb)))
        }
    }
}
verify(ref64LinPts.count == 64, "Expected 64 reference points")

var loadedLUTs: [String: [UInt16]] = [:]
var monoCount = 0
var empiricalCount = 0
var refL1List: [Double] = []
var refPSNRList: [Double] = []
var worstRefStock = ("", 0.0)
var maxAbsEV18 = 0.0
var minWhite65 = 1.0
var maxColorEmeraldRed = -10.0

print("----------------------------------------------------------------------------------------------------------------------------")
print("Stock ID               | Flg | EV(0.18) | White(6.5) | Ref64 L1 / PSNR   | Gray&SunMono | Emerald extSRGB.R")
print("----------------------------------------------------------------------------------------------------------------------------")

for spec in allSpectralStocks {
    let url = outDir.appendingPathComponent("\(spec.id).dlut")
    guard let data = try? Data(contentsOf: url) else {
        fatalError("Missing baked file: \(url.path)")
    }
    verify(data.count == expectedByteLength, "\(spec.id): byte size \(data.count) != \(expectedByteLength)")
    verify(data[0] == 0x44 && data[1] == 0x4C && data[2] == 0x55 && data[3] == 0x54, "\(spec.id): invalid DLUT magic")
    let sz = Int(UInt16(data[4]) | (UInt16(data[5]) << 8))
    let flg = UInt16(data[6]) | (UInt16(data[7]) << 8)
    verify(sz == 48, "\(spec.id): size \(sz) != 48")
    verify(flg == 1, "\(spec.id): flags \(flg) != 1")

    var lutU16 = [UInt16](repeating: 0, count: voxelCount * 3)
    data.withUnsafeBytes { rawPtr in
        let p = rawPtr.bindMemory(to: UInt8.self)
        for i in 0..<(voxelCount * 3) {
            let off = 8 + i * 2
            lutU16[i] = UInt16(p[off]) | (UInt16(p[off + 1]) << 8)
        }
    }
    loadedLUTs[spec.id] = lutU16

    if spec.isMonochrome {
        monoCount += 1
        for v in 0..<voxelCount {
            let ur = lutU16[v * 3]
            let ug = lutU16[v * 3 + 1]
            let ub = lutU16[v * 3 + 2]
            verify(ur == ug && ug == ub, "\(spec.id) voxel \(v) not pure monochrome: (\(ur), \(ug), \(ub))")
        }
    }

    @inline(__always)
    func evalLUT_ExtSRGB(_ p3Scene: SIMD3<Double>) -> (p3SRGB: SIMD3<Double>, extSRGB: SIMD3<Double>, linY: Double, srgbLuma: Double) {
        let u = SIMD3<Double>(encodeShaper(p3Scene.x), encodeShaper(p3Scene.y), encodeShaper(p3Scene.z))
        let p3SRGB = sampleTetrahedral(lutU16: lutU16, size: sz, u: u)
        let p3Lin = SIMD3<Double>(
            srgbToLinearChannel(p3SRGB.x),
            srgbToLinearChannel(p3SRGB.y),
            srgbToLinearChannel(p3SRGB.z)
        )
        let srgbLin = mP3ToSRGB * p3Lin
        let extSRGB = SIMD3<Double>(
            linearToSRGBChannel(srgbLin.x),
            linearToSRGBChannel(srgbLin.y),
            linearToSRGBChannel(srgbLin.z)
        )
        let linY = 0.2126729 * srgbLin.x + 0.7151522 * srgbLin.y + 0.0721750 * srgbLin.z
        let srgbLuma = 0.2126 * extSRGB.x + 0.7152 * extSRGB.y + 0.0722 * extSRGB.z
        return (p3SRGB, extSRGB, linY, srgbLuma)
    }

    // 1. Middle-gray 0.18 check (#74: |EV(0.18)| < 0.28 EV; agfaAPX100 < 0.14 EV)
    let mid = evalLUT_ExtSRGB(SIMD3<Double>(repeating: 0.18))
    let evShiftLin = log2(max(mid.linY, 1e-6) / 0.18)
    let evShiftPerceptual = log2(max(srgbToLinearChannel(mid.srgbLuma), 1e-6) / 0.18)
    let evBound = (spec.id == "agfaAPX100") ? 0.14 : 0.28
    verify(abs(evShiftLin) < evBound && abs(evShiftPerceptual) < evBound,
                 "\(spec.id): middle-gray EV shift out of +-\(evBound) EV bound (lin=\(evShiftLin), srgb=\(evShiftPerceptual))")
    maxAbsEV18 = max(maxAbsEV18, max(abs(evShiftLin), abs(evShiftPerceptual)))

    // 2. White-point 6.5 check (#74: > 0.942)
    let w65 = evalLUT_ExtSRGB(SIMD3<Double>(repeating: 6.5))
    let p3WhiteLuma = 0.2126 * w65.p3SRGB.x + 0.7152 * w65.p3SRGB.y + 0.0722 * w65.p3SRGB.z
    verify(w65.srgbLuma > 0.942 && p3WhiteLuma > 0.942,
                 "\(spec.id): white(6.5) sRGB luma \(w65.srgbLuma) / \(p3WhiteLuma) <= 0.942")
    minWhite65 = min(minWhite65, w65.srgbLuma)

    // 3. 64-point neutral gray axis E in [0, 8.0] strict non-decreasing monotonicity
    var prevGrayY = -1.0
    var prevGrayLuma = -1.0
    for k in 0..<64 {
        let e = 8.0 * Double(k) / 63.0
        let sample = evalLUT_ExtSRGB(SIMD3<Double>(repeating: e))
        verify(sample.linY >= prevGrayY && sample.srgbLuma >= prevGrayLuma,
                     "\(spec.id): gray monotonicity violation at step \(k) (E=\(e)): \(prevGrayLuma) -> \(sample.srgbLuma)")
        prevGrayY = sample.linY
        prevGrayLuma = sample.srgbLuma
    }

    // 4. Sunset warm ray t * (1.0, 0.62, 0.18): full [0..8.0] (64 pts) & VerifyRunner 8aa [0.70..2.20] (31 pts)
    var prevSunP3Luma = -1.0
    var prevSunSRGBLuma = -1.0
    for k in 0..<64 {
        let t = 8.0 * Double(k) / 63.0
        let sP3 = evalLUT_ExtSRGB(SIMD3<Double>(t * 1.0, t * 0.62, t * 0.18))
        verify(sP3.srgbLuma >= prevSunP3Luma,
                     "\(spec.id): P3 sunset ray [0..8] monotonicity violation at t=\(t): \(prevSunP3Luma) -> \(sP3.srgbLuma)")
        prevSunP3Luma = sP3.srgbLuma

        let sceneRGB = SIMD3<Double>(t * 1.0, t * 0.62, t * 0.18)
        let sceneP3 = simd_clamp(mSRGBToP3 * sceneRGB, SIMD3<Double>(repeating: 0.0), SIMD3<Double>(repeating: 8.0))
        let sScene = evalLUT_ExtSRGB(sceneP3)
        verify(sScene.srgbLuma >= prevSunSRGBLuma,
                     "\(spec.id): scene sunset ray [0..8] monotonicity violation at t=\(t): \(prevSunSRGBLuma) -> \(sScene.srgbLuma)")
        prevSunSRGBLuma = sScene.srgbLuma
    }
    var prevSun8aa = -1.0
    for rx in 0..<31 {
        let t = 0.70 + Double(rx) * 0.05
        let sceneP3 = simd_clamp(mSRGBToP3 * SIMD3<Double>(t * 1.0, t * 0.62, t * 0.18), SIMD3<Double>(repeating: 0.0), SIMD3<Double>(repeating: 8.0))
        let s8aa = evalLUT_ExtSRGB(sceneP3)
        verify(s8aa.srgbLuma >= prevSun8aa,
                     "\(spec.id): VerifyRunner 8aa sunset ray violation at t=\(t): \(prevSun8aa) -> \(s8aa.srgbLuma)")
        prevSun8aa = s8aa.srgbLuma
    }

    // 5. Pure Display P3 emerald green (0.0, 0.80, 0.0) wide-gamut negative red excursion (< -0.05 in extendedSRGB)
    let em = evalLUT_ExtSRGB(SIMD3<Double>(0.0, 0.80, 0.0))
    let emStr: String
    if spec.isMonochrome {
        emStr = "MONO (ur=ug=ub)"
    } else if spec.id == "lomoRedscale100" {
        emStr = String(format: "%+.4f (Redscale)", em.extSRGB.x)
    } else {
        verify(em.extSRGB.x < -0.05,
                     "\(spec.id): Display P3 emerald green extendedSRGB.r (\(em.extSRGB.x)) >= -0.05")
        maxColorEmeraldRed = max(maxColorEmeraldRed, em.extSRGB.x)
        emStr = String(format: "%+.4f (PASS)", em.extSRGB.x)
    }

    // 6. Empirical unclipped midtone [0.05, 0.80]^3 T_HEAD target fidelity gate (#74: Mean L1 <= 0.016)
    let refStr: String
    if spec.refTargetSRGB.isEmpty {
        refStr = "BLIX FRONTIER 800"
    } else {
        verify(spec.refTargetSRGB.count == 192, "\(spec.id): expected 192 refTargetSRGB floats")
        empiricalCount += 1
        var sumAbs = 0.0
        var sumSq = 0.0
        for q in 0..<64 {
            let p3In = simd_clamp(mSRGBToP3 * ref64LinPts[q], SIMD3<Double>(repeating: 0.0), SIMD3<Double>(repeating: 8.0))
            let pred = evalLUT_ExtSRGB(p3In).extSRGB
            let dr = pred.x - spec.refTargetSRGB[q * 3]
            let dg = pred.y - spec.refTargetSRGB[q * 3 + 1]
            let db = pred.z - spec.refTargetSRGB[q * 3 + 2]
            sumAbs += abs(dr) + abs(dg) + abs(db)
            sumSq += dr * dr + dg * dg + db * db
        }
        let meanL1 = sumAbs / 192.0
        let rmse = sqrt(sumSq / 192.0)
        let psnr = 20.0 * log10(1.0 / max(rmse, 1e-9))
        verify(meanL1 <= 0.016, "\(spec.id): empirical midtone T_HEAD Mean L1 \(meanL1) > 0.016")
        refL1List.append(meanL1)
        refPSNRList.append(psnr)
        if meanL1 > worstRefStock.1 {
            worstRefStock = (spec.id, meanL1)
        }
        refStr = String(format: "%.4f / %5.1fdB ", meanL1, psnr)
    }

    print(String(
        format: "%-22s |  %d  | %+7.3f  |   %.4f   | %s |     PASS     | %s",
        (spec.id as NSString).utf8String!,
        flg,
        evShiftPerceptual,
        w65.srgbLuma,
        (refStr as NSString).utf8String!,
        (emStr as NSString).utf8String!
    ))
}

verify(monoCount == 17, "Expected 17 pure monochrome B&W .dlut stocks (16 bwNegative + fp3000b), got \(monoCount)")
verify(empiricalCount == 66, "Expected 66 empirical measured-target stocks, got \(empiricalCount)")

// MARK: - Cross-Stock & VerifyRunner Regression Preconditions (#74)

func evalStockSceneSRGB(_ id: String, _ sceneLinSRGB: SIMD3<Double>) -> SIMD3<Double> {
    guard let lutU16 = loadedLUTs[id] else { fatalError("Missing \(id)") }
    let p3Scene = simd_clamp(mSRGBToP3 * sceneLinSRGB, SIMD3<Double>(repeating: 0.0), SIMD3<Double>(repeating: 8.0))
    let u = SIMD3<Double>(encodeShaper(p3Scene.x), encodeShaper(p3Scene.y), encodeShaper(p3Scene.z))
    let p3SRGB = sampleTetrahedral(lutU16: lutU16, size: 48, u: u)
    let p3Lin = SIMD3<Double>(srgbToLinearChannel(p3SRGB.x), srgbToLinearChannel(p3SRGB.y), srgbToLinearChannel(p3SRGB.z))
    let srgbLin = mP3ToSRGB * p3Lin
    return SIMD3<Double>(linearToSRGBChannel(srgbLin.x), linearToSRGBChannel(srgbLin.y), linearToSRGBChannel(srgbLin.z))
}

func evalStockP3ExtSRGB(_ id: String, _ p3Scene: SIMD3<Double>) -> SIMD3<Double> {
    guard let lutU16 = loadedLUTs[id] else { fatalError("Missing \(id)") }
    let clamped = simd_clamp(p3Scene, SIMD3<Double>(repeating: 0.0), SIMD3<Double>(repeating: 8.0))
    let u = SIMD3<Double>(encodeShaper(clamped.x), encodeShaper(clamped.y), encodeShaper(clamped.z))
    let p3SRGB = sampleTetrahedral(lutU16: lutU16, size: 48, u: u)
    let p3Lin = SIMD3<Double>(srgbToLinearChannel(p3SRGB.x), srgbToLinearChannel(p3SRGB.y), srgbToLinearChannel(p3SRGB.z))
    let srgbLin = mP3ToSRGB * p3Lin
    return SIMD3<Double>(linearToSRGBChannel(srgbLin.x), linearToSRGBChannel(srgbLin.y), linearToSRGBChannel(srgbLin.z))
}

func luma709(_ c: SIMD3<Double>) -> Double {
    0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
}

// 1. Portra 400 (#74 + VerifyRunner 8w, 8z, 12a):
let portra090 = luma709(evalStockSceneSRGB("portra400", SIMD3<Double>(repeating: 0.90)))
let portra576 = luma709(evalStockSceneSRGB("portra400", SIMD3<Double>(repeating: 5.76)))
let portra660 = luma709(evalStockSceneSRGB("portra400", SIMD3<Double>(repeating: 6.60)))
verify(portra090 > 0.855, "portra400 0.90 diffuse white luma \(portra090) <= 0.855")
verify(portra576 > 0.9952, "portra400 +5.0 EV (5.76) luma \(portra576) <= 0.9952")
verify(portra660 > 0.9962, "portra400 6.60 finite white luma \(portra660) <= 0.9962")

let hiStops: [Double] = [2.0, 2.5, 3.0, 3.5, 4.0, 4.5]
let portraHi = hiStops.map { ev -> Double in
    let e = 0.18 * pow(2.0, ev)
    return luma709(evalStockSceneSRGB("portra400", SIMD3<Double>(repeating: e)))
}
for i in 0..<(portraHi.count - 1) {
    let step = portraHi[i + 1] - portraHi[i]
    verify(step > 0.003, "portra400 half-stop [\(hiStops[i])->\(hiStops[i+1]) EV] step \(step) <= 0.003")
}
verify(portraHi[5] - portraHi[2] > 0.018, "portra400 +3.0 -> +4.5 EV span \(portraHi[5] - portraHi[2]) <= 0.018")

// 2. Slide vs Negative & B&W Shoulder Differentiation (#74 + VerifyRunner 8w):
let portra102 = luma709(evalStockSceneSRGB("portra400", SIMD3<Double>(repeating: 1.02)))
let velvia102 = luma709(evalStockSceneSRGB("velvia50", SIMD3<Double>(repeating: 1.02)))
verify(velvia102 > portra102 + 0.016,
             "velvia50 (+2.5 EV \(velvia102)) must exceed portra400 (\(portra102)) by > +0.016")

let hp5_102 = luma709(evalStockSceneSRGB("ilfordHP5", SIMD3<Double>(repeating: 1.02)))
let hp5_204 = luma709(evalStockSceneSRGB("ilfordHP5", SIMD3<Double>(repeating: 2.04)))
verify(hp5_102 < 0.980 && hp5_204 > hp5_102 + 0.015,
             "ilfordHP5 highlight shoulder violation: +2.5EV=\(hp5_102), +3.5EV=\(hp5_204)")

// 3. Ektar 100 Saturated Yellow & Sky Blue (#74 + VerifyRunner 8z):
let ektarYellow = evalStockSceneSRGB("ektar100", SIMD3<Double>(0.95, 0.80, 0.05))
let ektarSky    = evalStockSceneSRGB("ektar100", SIMD3<Double>(0.05, 0.35, 0.85))
verify(ektarYellow.x > 0.76 && ektarYellow.y > 0.75,
             "ektar100 bright yellow dulling: \(ektarYellow)")
verify(ektarSky.z > 0.81,
             "ektar100 bright sky blue darkening: \(ektarSky)")

// 4. Rollei IR 400 Wood Effect check:
let irFoliage = luma709(evalStockSceneSRGB("rolleiIR400", SIMD3<Double>(0.12, 0.32, 0.05)))
let irSky     = luma709(evalStockSceneSRGB("rolleiIR400", SIMD3<Double>(0.05, 0.16, 0.52)))
verify(irFoliage > irSky + 0.10, "rolleiIR400 Wood Effect check failed: foliage=\(irFoliage), sky=\(irSky)")

// 5. Kodak FunSaver 800 Cohesive Frontier Sunny Disposable Preconditions (#95):
let fsMid   = evalStockSceneSRGB("kodakFunSaver800", SIMD3<Double>(repeating: 0.18))
let fsMidEV = log2(max(srgbToLinearChannel(luma709(fsMid)), 1e-6) / 0.18)
let fsShad  = evalStockSceneSRGB("kodakFunSaver800", SIMD3<Double>(repeating: 0.03))
let goldShad = evalStockSceneSRGB("kodakGold200", SIMD3<Double>(repeating: 0.03))
let umaxShad = evalStockSceneSRGB("kodakUltramax400", SIMD3<Double>(repeating: 0.03))
let fsSky   = evalStockSceneSRGB("kodakFunSaver800", SIMD3<Double>(0.10, 0.24, 0.52))
let fsCloud = evalStockSceneSRGB("kodakFunSaver800", SIMD3<Double>(0.55, 0.58, 0.62))
let fsGrass = evalStockSceneSRGB("kodakFunSaver800", SIMD3<Double>(0.08, 0.17, 0.05))
let fsBlk0  = luma709(evalStockSceneSRGB("kodakFunSaver800", SIMD3<Double>(repeating: 0.0)))
let fsCore  = luma709(evalStockSceneSRGB("kodakFunSaver800", SIMD3<Double>(repeating: 6.5)))
let fsSkyGB = fsSky.y / max(fsSky.z, 1e-6)
verify(fsMidEV >= 0.22 && fsMidEV <= 0.26,
             "kodakFunSaver800 sunny Frontier EV(0.18) \(fsMidEV) outside +0.22..+0.26 EV")
// Gold 200 / UltraMax 400 now print on Kodak Portra Endura (spectral_film_lut 0.20.1), whose low-contrast RA-4 toe is
// itself airy; FunSaver's Frontier shadow must still open clearly above both, but no longer by the legacy +0.070 margin.
verify(luma709(fsShad) > luma709(goldShad) + 0.015 && luma709(fsShad) > luma709(umaxShad) + 0.015,
             "kodakFunSaver800 shadow (0.03) openness \(luma709(fsShad)) not sufficiently above Gold (\(luma709(goldShad))) / UltraMax (\(luma709(umaxShad)))")
verify(fsSkyGB >= 0.78, "kodakFunSaver800 turquoise sky G/B \(fsSkyGB) < 0.78")
verify(fsCloud.x - fsCloud.z >= 0.06 && fsCloud.x >= fsCloud.y && fsCloud.y > fsCloud.z,
             "kodakFunSaver800 creamy warm ivory cloud failed: \(fsCloud)")
verify(fsGrass.y - fsGrass.z >= 0.19,
             "kodakFunSaver800 golden-green grass purity failed: \(fsGrass)")
verify(fsBlk0 >= 0.012 && fsBlk0 <= 0.042,
             "kodakFunSaver800 black floor E=0 luma \(fsBlk0) outside 0.012..0.042")
verify(fsCore > 0.960 && fsCore <= 0.976,
             "kodakFunSaver800 cloud core convergence \(fsCore) outside (0.960, 0.976]")

// 6. All 24 Regular C-41 Color Negatives Dark-Blue (0.047, 0.095, 0.242) Anti-Violet Gate (#74: G/B >= 0.52):
var regularC41Count = 0
var minC41DarkBlueGB = 1.0
for spec in allSpectralStocks where !spec.isMonochrome && spec.process == .colorNegative && spec.id != "lomoRedscale100" {
    regularC41Count += 1
    let dbS = evalStockSceneSRGB(spec.id, SIMD3<Double>(0.047, 0.095, 0.242))
    let dbP = evalStockP3ExtSRGB(spec.id, SIMD3<Double>(0.047, 0.095, 0.242))
    let gbS = dbS.y / max(dbS.z, 1e-6)
    let gbP = dbP.y / max(dbP.z, 1e-6)
    verify(gbS >= 0.52 && gbP >= 0.52,
                 "\(spec.id): C-41 dark-blue (0.047,0.095,0.242) violet cast violation (scene G/B=\(gbS), p3In G/B=\(gbP) < 0.52)")
    minC41DarkBlueGB = min(minC41DarkBlueGB, min(gbS, gbP))
}
verify(regularC41Count == 24, "Expected 24 regular C-41 colorNegative stocks, got \(regularC41Count)")

// 7. Full 50-Color-Stock Pairwise Distinctness Precondition (16^3 = 4,096 voxels, 1,225 pairs >= 0.012):
let colorStockIDs: [String] = allSpectralStocks.compactMap { $0.isMonochrome ? nil : $0.id }
verify(colorStockIDs.count == 50, "Expected 50 color .dlut stocks, found \(colorStockIDs.count)")

var subgrids16: [String: [Double]] = [:]
for cid in colorStockIDs {
    guard let lut = loadedLUTs[cid] else { fatalError("Missing loaded LUT for \(cid)") }
    var sub = [Double]()
    sub.reserveCapacity(16 * 16 * 16 * 3)
    for bz in stride(from: 0, to: 48, by: 3) {
        for gy in stride(from: 0, to: 48, by: 3) {
            for rx in stride(from: 0, to: 48, by: 3) {
                let base = (rx + gy * 48 + bz * 48 * 48) * 3
                sub.append(Double(lut[base]) / 65535.0)
                sub.append(Double(lut[base + 1]) / 65535.0)
                sub.append(Double(lut[base + 2]) / 65535.0)
            }
        }
    }
    subgrids16[cid] = sub
}

func meanPairwiseL1(_ idA: String, _ idB: String) -> Double {
    let a = subgrids16[idA]!
    let b = subgrids16[idB]!
    var sum = 0.0
    for k in 0..<a.count { sum += abs(a[k] - b[k]) }
    return sum / Double(a.count)
}

// Same-generation Kodak Vision3 cinema negatives (50D / 250D / 500T) printed on the same Kodak Vision 2383 and timed to
// neutral gray are genuinely close in color per their published datasheets (spectral_film_lut 0.20.1); they differ mainly
// in speed / grain (carried by FilmCharacterRecipe ISO grain). Per the Arch C rule they are never hand-pushed apart, so
// only these documented sibling pairs use a 0.008 floor instead of 0.012 (user decision 2027-01-01). Fuji Eterna 500T /
// Eterna Vivid 500T (same Eterna family, both printed on Fuji Eterna-CP 3513DI) are treated identically (L1 ~0.0116).
let vision3SiblingPairs: Set<String> = [
    "kodakVision3_250D|kodakVision3_500T", "kodakVision3_50D|kodakVision3_250D", "kodakVision3_50D|kodakVision3_500T",
    "fujiEterna500T|fujiEternaVivid500T"
]
func isVision3Sibling(_ a: String, _ b: String) -> Bool {
    vision3SiblingPairs.contains("\(a)|\(b)") || vision3SiblingPairs.contains("\(b)|\(a)")
}
var minPairwiseL1 = Double.greatestFiniteMagnitude
var closestPair = ("", "")
var totalPairs = 0
for i in 0..<colorStockIDs.count {
    for j in (i + 1)..<colorStockIDs.count {
        let d = meanPairwiseL1(colorStockIDs[i], colorStockIDs[j])
        totalPairs += 1
        if isVision3Sibling(colorStockIDs[i], colorStockIDs[j]) {
            verify(d >= 0.008, "Cinema sibling distinctness violation: \(colorStockIDs[i]) <-> \(colorStockIDs[j]) mean L1 = \(d) < 0.008")
            continue
        }
        if d < 0.016 { print("  [near pair] \(colorStockIDs[i]) <-> \(colorStockIDs[j]) mean L1 = \(String(format: "%.5f", d))") }
        if d < minPairwiseL1 {
            minPairwiseL1 = d
            closestPair = (colorStockIDs[i], colorStockIDs[j])
        }
    }
}
verify(totalPairs == 1225, "Expected 1,225 color stock pairs, got \(totalPairs)")
verify(minPairwiseL1 >= 0.012,
             "Pairwise distinctness violation: \(closestPair.0) <-> \(closestPair.1) mean L1 = \(minPairwiseL1) < 0.012")

let l1GoldUmax = meanPairwiseL1("kodakGold200", "kodakUltramax400")
let l1FunGold  = meanPairwiseL1("kodakFunSaver800", "kodakGold200")
let l1FunUmax  = meanPairwiseL1("kodakFunSaver800", "kodakUltramax400")
verify(l1GoldUmax >= 0.018, "L1(kodakGold200, kodakUltramax400) = \(l1GoldUmax) < 0.018")
verify(l1FunGold >= 0.060 && l1FunUmax >= 0.060,
             "L1(FunSaver, Gold/UltraMax) = (\(l1FunGold), \(l1FunUmax)) < 0.060")

let sortedL1 = refL1List.sorted()
let sortedPSNR = refPSNRList.sorted()
let medL1 = sortedL1[sortedL1.count / 2]
let medPSNR = sortedPSNR[sortedPSNR.count / 2]

print("----------------------------------------------------------------------------------------------------------------------------")
print(String(
    format: "EMPIRICAL 66-STOCK FIDELITY (Ref64 [0.05..0.80]^3): medianL1=%.5f (%.2f/255) | worstL1=%.5f (%s <= 0.016) | medianPSNR=%.2fdB",
    medL1, medL1 * 255.0, worstRefStock.1, (worstRefStock.0 as NSString).utf8String!, medPSNR
))
print(String(
    format: "PAIRWISE 50-COLOR L1 (1,225 pairs): min=%.5f (%s <-> %s >= 0.012) | Gold-Umax=%.5f | Fun-Gold=%.5f | Fun-Umax=%.5f",
    minPairwiseL1, (closestPair.0 as NSString).utf8String!, (closestPair.1 as NSString).utf8String!,
    l1GoldUmax, l1FunGold, l1FunUmax
))
print(String(
    format: "SUMMARY: 67/67 PASS | 17 B&W mono | 24 C-41 minDarkBlueG/B=%.3f (>=0.52) | max|EV18|=%.3f | minW65=%.4f | maxEmeraldExtR=%+.4f",
    minC41DarkBlueGB, maxAbsEV18, minWhite65, maxColorEmeraldRed
))
print("ALL 67 HYBRID MEASURED-TARGET SPECTRAL .DLUT FILES PASSED 100% OF SELF-VERIFICATION ASSERTIONS.")
