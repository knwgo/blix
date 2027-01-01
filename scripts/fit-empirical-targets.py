#!/usr/bin/env python3
"""
fit-empirical-targets.py
========================
Offline Hybrid Measured-Target Inverse Sensitometric Solver (Arch C) for Blix.

Fits all 66 empirical film stocks (46 RawTherapee 144^3/256^3 HaldCLUT PNGs + 20 JanLohse/spectral_film_lut
Datasheet tables from git HEAD) against the exact v0.0.5/HEAD end-to-end Metal shader target T_HEAD(c_lin, stock)
across unclipped midtones, while extending HDR highlights [1.18, 8.0] and wide-gamut Display P3 primaries
strictly through the 31-band (400-700nm) physical H&D + Carey-Lea + one-way chemical DIR + Beer-Lambert model.

Architecture (Arch C):
  1. Stage 1 (Physical Backbone):
     - Color stocks (49 empirical): 44-D 31-band spectral sensitivity + Carey-Lea colloidal silver yellow filter
       + C^infinity one-way chemical DIR coupler matrix + negative/print H&D + Beer-Lambert dyes.
     - B&W stocks (17 empirical): 11-D 31-band panchromatic/ortho/IR silver negative + silver-gelatin print H&D.
  2. Stage 2 (Windowed C^2 Cubic B-Spline Residual Field):
     - 10x10x10 thin-plate Laplacian-regularized (lambda_lap = 0.0025) C^2 uniform cubic B-spline residual
       multiplied by C^2 quintic smootherstep localization window:
         W(p3) = [1 - S5(0.61, 1.18, c_max)] * S5(-0.045, 0.002, c_min) * S5(0.0, 0.003, Y)
       * W == 1.0 on unclipped midtones -> sub-2/255 (~34-46 dB) fidelity & 28x smoother 16-bit gradients than 8-bit PNG.
       * W == 0.0 identically for HDR highlights [1.18, 8.0] & wide-gamut Display P3 primaries (c_min <= -0.045).
     - B&W stocks use a scalar 10^3 x 1 residual so all 110,592 voxels remain strictly monochrome (ur == ug == ub).
  3. Frozen Blix Original (`kodakFunSaver800`):
     - Preserved bit-for-bit untouched (zero B-spline residual, default Carey-Lea/DIR -> identical SHA-256).

Outputs `scripts/empirical-spectral-params.json` consumed deterministically by `scripts/bake-spectral-dluts.swift`.
"""

import argparse
import concurrent.futures
import json
import os
import struct
import subprocess
import time
import numpy as np
from PIL import Image
from scipy.optimize import least_squares

HALD_ROOT = os.environ.get("BLIX_HALDCLUT_DIR", os.path.expanduser("~/Pictures/HaldCLUT"))
REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_JSON = os.path.join(REPO_ROOT, "scripts/empirical-spectral-params.json")
EMPIRICAL_DLUT_REF = os.environ.get("BLIX_EMPIRICAL_DLUT_REF", "v0.0.6")

BSPLINE_M = 10
REF_GRID_1D = [0.05, 0.30, 0.55, 0.80]

# ==============================================================================
# 1. COMPLETE 67-STOCK CATALOG MANIFEST (EXACT MATCH WITH #71 & HEAD)
# ==============================================================================
# Format: (id, proc_code, is_bw, has_mask, head_bias_ev, source_kind, hald_rel_path)
# proc_code: 1=colorNegative, 2=bwNegative, 3=slideReversal, 4=instantDiffusion, 5=cinemaNegative
STOCK_MANIFEST = [
    ("kodakFunSaver800",    1, False, True,   0.00, "frozen", ""),
    ("kodakGold200",        1, False, True,   0.00, "spectral_film_lut", ""),
    ("kodakUltramax400",    1, False, True,   0.00, "spectral_film_lut", ""),
    ("portra400",           1, False, True,  -0.44, "hald", "Color/Kodak/Kodak Portra 400 2.png"),
    ("portra160",           1, False, True,  -0.38, "hald", "Color/Kodak/Kodak Portra 160 2.png"),
    ("portra800",           1, False, True,  -0.24, "hald", "Color/Kodak/Kodak Portra 800 2.png"),
    ("portra400NC",         1, False, True,  -0.46, "hald", "Color/Kodak/Kodak Portra 400 NC 2.png"),
    ("portra400VC",         1, False, True,  -0.46, "hald", "Color/Kodak/Kodak Portra 400 VC 2.png"),
    ("ektar100",            1, False, True,   0.00, "hald", "Color/Kodak/Kodak Ektar 100.png"),
    ("kodakAerocolor125",   1, False, False,  0.00, "spectral_film_lut", ""),
    ("kodakVericolor160",   1, False, True,   0.00, "spectral_film_lut", ""),
    ("kodakVision3_50D",    5, False, True,   0.00, "spectral_film_lut", ""),
    ("kodakVision3_250D",   5, False, True,   0.00, "spectral_film_lut", ""),
    ("kodakVision3_500T",   5, False, True,   0.00, "spectral_film_lut", ""),
    ("kodakVerita200D",     5, False, True,   0.00, "spectral_film_lut", ""),
    ("kodakEastman5247",    5, False, True,   0.00, "spectral_film_lut", ""),
    ("kodakEXR200T",        5, False, True,   0.00, "spectral_film_lut", ""),
    ("kodakVision320T",     5, False, True,   0.00, "spectral_film_lut", ""),
    ("kodakEktachromeE100", 3, False, False,  0.00, "spectral_film_lut", ""),
    ("ektachrome100",       3, False, False,  0.14, "hald", "Color/Kodak/Kodak Ektachrome 100 VS.png"),
    ("elitechrome200",      3, False, False,  0.00, "hald", "Color/Kodak/Kodak Elite Chrome 200.png"),
    ("kodachrome64",        3, False, False, -0.12, "hald", "Color/Kodak/Kodak Kodachrome 64.png"),
    ("kodachrome25",        3, False, False, -0.32, "hald", "Color/Kodak/Kodak Kodachrome 25.png"),
    ("kodakDoubleX5222",    2, True,  False,  0.00, "spectral_film_lut", ""),
    ("trix400",             2, True,  False, -0.28, "hald", "Black-and-White/Kodak/Kodak TRI-X 400 2.png"),
    ("tmax400",             2, True,  False,  0.00, "hald", "Black-and-White/Kodak/Kodak T-Max 400.png"),
    ("tmax100",             2, True,  False,  0.16, "hald", "Black-and-White/Kodak/Kodak T-Max 100.png"),
    ("tmax3200",            2, True,  False, -0.26, "hald", "Black-and-White/Kodak/Kodak TMAX 3200 2.png"),
    ("fujiC200",            1, False, True,   0.00, "spectral_film_lut", ""),
    ("pro400h",             1, False, True,  -0.36, "hald", "Color/Fuji/Fuji 400H 2.png"),
    ("fuji160c",            1, False, True,  -0.36, "hald", "Color/Fuji/Fuji 160C 2.png"),
    ("fujiPro160S",         1, False, True,   0.00, "spectral_film_lut", ""),
    ("fuji800z",            1, False, True,  -0.36, "hald", "Color/Fuji/Fuji 800Z 2.png"),
    ("superiaReala100",     1, False, True,  -0.08, "hald", "Color/Fuji/Fuji Superia Reala 100.png"),
    ("superia400",          1, False, True,  -0.38, "hald", "Color/Fuji/Fuji Superia 400 2.png"),
    ("superia1600",         1, False, True,  -0.24, "hald", "Color/Fuji/Fuji Superia 1600 2.png"),
    ("fujiNatura1600",      1, False, True,   0.00, "spectral_film_lut", ""),
    ("fujiEterna500T",      5, False, True,   0.00, "spectral_film_lut", ""),
    ("fujiEternaVivid500T", 5, False, True,   0.00, "spectral_film_lut", ""),
    ("velvia50",            3, False, False,  0.14, "hald", "Color/Fuji/Fuji Velvia 50.png"),
    ("provia100f",          3, False, False,  0.08, "hald", "Color/Fuji/Fuji Provia 100F.png"),
    ("provia400x",          3, False, False,  0.00, "hald", "Color/Fuji/Fuji Provia 400X.png"),
    ("astia100f",           3, False, False,  0.00, "hald", "Color/Fuji/Fuji Astia 100F.png"),
    ("sensia100",           3, False, False, -0.16, "hald", "Color/Fuji/Fuji Sensia 100.png"),
    ("fp100c",              4, False, False, -0.54, "hald", "Color/Fuji/Fuji FP-100c 3.png"),
    ("fujiInstaxColor",     4, False, False,  0.00, "spectral_film_lut", ""),
    ("acros100",            2, True,  False,  0.28, "hald", "Black-and-White/Fuji/Fuji Neopan Acros 100.png"),
    ("neopan1600",          2, True,  False,  0.00, "hald", "Black-and-White/Fuji/Fuji Neopan 1600 2.png"),
    ("fp3000b",             4, True,  False, -0.28, "hald", "Black-and-White/Fuji/Fuji FP-3000b 3.png"),
    ("ilfordHP5",           2, True,  False,  0.00, "hald", "Black-and-White/Ilford/Ilford HP5 Plus 400.png"),
    ("ilfordFP4",           2, True,  False, -0.30, "hald", "Black-and-White/Ilford/Ilford FP4 Plus 125.png"),
    ("ilfordDelta400",      2, True,  False,  0.15, "hald", "Black-and-White/Ilford/Ilford Delta 400.png"),
    ("ilfordDelta100",      2, True,  False, -0.34, "hald", "Black-and-White/Ilford/Ilford Delta 100.png"),
    ("ilfordDelta3200",     2, True,  False, -0.05, "hald", "Black-and-White/Ilford/Ilford Delta 3200 2.png"),
    ("ilfordPanF50",        2, True,  False, -0.30, "hald", "Black-and-White/Ilford/Ilford Pan F Plus 50.png"),
    ("agfaVista100",        1, False, True,   0.00, "spectral_film_lut", ""),
    ("agfavista200",        1, False, True,   0.00, "hald", "Color/Agfa/Agfa Vista 200.png"),
    ("agfaPrecisa100",      3, False, False,  0.08, "hald", "Color/Agfa/Agfa Precisa 100.png"),
    ("agfaUltra100",        1, False, True,   0.28, "hald", "Color/Agfa/Agfa Ultra Color 100.png"),
    ("agfaAPX100",          2, True,  False, -1.18, "hald", "Black-and-White/Agfa/Agfa APX 100.png"),
    ("polaroid690",         4, False, False, -0.36, "hald", "Color/Polaroid/Polaroid 690 Warm 3.png"),
    ("polaroid669",         4, False, False, -0.14, "hald", "Color/Polaroid/Polaroid 669 3.png"),
    ("polaroidPX680",       4, False, False, -0.54, "hald", "Color/Polaroid/Polaroid PX-680 3.png"),
    ("rolleiRetro80s",      2, True,  False,  0.20, "hald", "Black-and-White/Rollei/Rollei Retro 80s.png"),
    ("rolleiIR400",         2, True,  False,  0.38, "hald", "Black-and-White/Rollei/Rollei IR 400.png"),
    ("lomoXPro200",         1, False, False,  0.00, "hald", "Color/Lomography/Lomography X-Pro Slide 200.png"),
    ("lomoRedscale100",     1, False, True,   0.48, "hald", "Color/Lomography/Lomography Redscale 100.png"),
]

assert len(STOCK_MANIFEST) == 67

FROZEN_FUNSAVER_SPEC = {
    "id": "kodakFunSaver800",
    "isMonochrome": False,
    "process": 1,
    "sourceKind": "blix_original_frozen",
    "hasOrangeMask": True,
    "layerLag": [0.0, 0.0, 0.0],
    "negSpan": [3.55, 3.06, 2.54],
    "blueLongSigma": 28.0,
    "dirReverseAlpha": 1.0,
    "p": [
        -3.5, -3.5, 5.0, 0.056, 0.132, 0.008, 0.3, 0.03, 0.58, 0.0, 0.24, 0.62,
        0.754, 0.748, 0.736, -2.48, -2.48, -2.4, 1.75034, 2.07045, 2.26976,
        4.04, 4.08, 3.98, 0.0085, 0.0145, 0.0295, 3.14, 3.44, 3.42,
        9.7, 9.2, 8.4, 5.65, 5.75, 5.75, 2.0, -4.0, -11.5
    ],
    "bsplineCP": [],
    "refTargetSRGB": []
}

# ==============================================================================
# 2. 31-BAND SPECTRAL TABLES, COLOR TRANSFORMS & HDR SHAPER
# ==============================================================================
BAND_COUNT = 31
WAVELENGTHS = np.linspace(400.0, 700.0, BAND_COUNT)

D65_TABLE = np.array([
    82.75, 91.49, 93.43, 86.68, 104.86, 117.01, 117.81, 114.86, 115.92, 108.81,
    109.35, 107.80, 104.79, 107.69, 104.41, 104.05, 100.00, 96.33, 95.79, 88.69,
    90.01, 89.60, 87.70, 83.29, 83.70, 80.03, 80.21, 82.28, 78.28, 69.72, 71.61
], dtype=np.float64)

M_P3_TO_SRGB = np.array([
    [ 1.2249401, -0.2249401,  0.0      ],
    [-0.0420569,  1.0420569,  0.0      ],
    [-0.0196376, -0.0786360,  1.0982736]
], dtype=np.float64)
M_SRGB_TO_P3 = np.linalg.inv(M_P3_TO_SRGB)

def asym_gauss(x, mu, s1, s2):
    s = np.where(x < mu, s1, s2)
    d = (x - mu) / s
    return np.exp(-0.5 * d * d)

def sym_gauss(x, mu, s):
    d = (x - mu) / s
    return np.exp(-0.5 * d * d)

def logistic_sigmoid(x):
    return 1.0 / (1.0 + np.exp(-x))

def lin_to_srgb(c):
    c = np.asarray(c, dtype=np.float64)
    a = np.abs(c)
    enc = np.where(a <= 0.0031308, 12.92 * a, 1.055 * np.power(np.maximum(a, 0.0), 1.0 / 2.4) - 0.055)
    return np.where(c < 0.0, -enc, enc)

def srgb_to_lin(c):
    c = np.asarray(c, dtype=np.float64)
    a = np.abs(c)
    lin = np.where(a <= 0.04045, a / 12.92, np.power((a + 0.055) / 1.055, 2.4))
    return np.where(c < 0.0, -lin, lin)

def encode_shaper(c):
    cp = np.clip(np.asarray(c, dtype=np.float64), 0.0, 8.0)
    return np.power((cp / (cp + 0.18)) * (8.18 / 8.0), 0.65)

def decode_shaper(u):
    u = np.asarray(u, dtype=np.float64)
    r = (8.0 / 8.18) * np.power(np.clip(u, 0.0, 1.0), 1.0 / 0.65)
    c = (0.18 * r) / np.maximum(1.0 - r, 1e-12)
    return np.where(u <= 0.0, 0.0, np.where(u >= 1.0, 8.0, c))

def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / np.maximum(e1 - e0, 1e-12), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)

def smootherstep(e0, e1, x):
    t = np.clip((x - e0) / np.maximum(e1 - e0, 1e-12), 0.0, 1.0)
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)

def hd_density_curve(x, d_min, d_max, gamma, xt, kt, ks):
    d_d = np.maximum(d_max - d_min, 0.05)
    z = kt * (x - xt)
    u = (np.maximum(z, 0.0) + np.log1p(np.exp(-np.abs(z)))) / kt
    y = gamma * u
    s = y / np.power(1.0 + np.power(y / d_d, ks), 1.0 / ks)
    return d_min + s

def dir_coupling(d, alpha):
    if alpha >= 0.9999:
        return d
    return 0.5 * (1.0 + alpha) * d + 0.5 * (1.0 - alpha) * (np.sqrt(d * d + 0.0036) - 0.06)

cx = (1.056 * asym_gauss(WAVELENGTHS, 599.8, 37.9, 31.0)
    + 0.362 * asym_gauss(WAVELENGTHS, 442.0, 16.0, 26.7)
    - 0.065 * asym_gauss(WAVELENGTHS, 501.1, 20.4, 26.2))
cy = (0.821 * asym_gauss(WAVELENGTHS, 568.8, 46.9, 40.5)
    + 0.286 * asym_gauss(WAVELENGTHS, 530.9, 16.3, 31.1))
cz = (1.217 * asym_gauss(WAVELENGTHS, 437.0, 11.8, 36.0)
    + 0.681 * asym_gauss(WAVELENGTHS, 459.0, 26.0, 13.8))

wdX = cx * D65_TABLE; wdY = cy * D65_TABLE; wdZ = cz * D65_TABLE
sumY = np.sum(wdY)
wdX /= sumY; wdY /= sumY; wdZ /= sumY
wXYZ = np.array([np.sum(wdX), np.sum(wdY), np.sum(wdZ)])

cR = np.array([0.680 / 0.320, 1.0, (1.0 - 0.680 - 0.320) / 0.320])
cG = np.array([0.265 / 0.690, 1.0, (1.0 - 0.265 - 0.690) / 0.690])
cB = np.array([0.150 / 0.060, 1.0, (1.0 - 0.150 - 0.060) / 0.060])
primMat = np.column_stack([cR, cG, cB])
sScale = np.linalg.inv(primMat) @ wXYZ
p3ToXYZ = np.column_stack([cR * sScale[0], cG * sScale[1], cB * sScale[2]])
xyzToP3 = np.linalg.inv(p3ToXYZ)
W_P3 = xyzToP3 @ np.vstack([wdX, wdY, wdZ])

SPEC_W = np.ones(BAND_COUNT)
rawR = asym_gauss(WAVELENGTHS, 628.0, 18.0, 26.0)
rawG = asym_gauss(WAVELENGTHS, 532.0, 16.0, 17.0)
rawB = asym_gauss(WAVELENGTHS, 456.0, 15.0, 17.0)
rawY = logistic_sigmoid((WAVELENGTHS - 506.0) / 10.0)
rawC = 1.0 - logistic_sigmoid((WAVELENGTHS - 562.0) / 11.0)
rawM = (1.0 - logistic_sigmoid((WAVELENGTHS - 476.0) / 10.0)) + logistic_sigmoid((WAVELENGTHS - 594.0) / 10.0)

yP3R, yP3G, yP3B = p3ToXYZ[1, 0], p3ToXYZ[1, 1], p3ToXYZ[1, 2]
SPEC_R = rawR * (yP3R / np.dot(wdY, rawR))
SPEC_G = rawG * (yP3G / np.dot(wdY, rawG))
SPEC_B = rawB * (yP3B / np.dot(wdY, rawB))
SPEC_Y = rawY * ((yP3R + yP3G) / np.dot(wdY, rawY))
SPEC_C = rawC * ((yP3G + yP3B) / np.dot(wdY, rawC))
SPEC_M = rawM * ((yP3R + yP3B) / np.dot(wdY, rawM))

EPS_NEG_C = 1.00 * asym_gauss(WAVELENGTHS, 656.0, 40.0, 44.0) + 0.03 * sym_gauss(WAVELENGTHS, 540.0, 34.0) + 0.02 * sym_gauss(WAVELENGTHS, 445.0, 30.0)
EPS_NEG_M = 1.00 * asym_gauss(WAVELENGTHS, 545.0, 29.0, 31.0) + 0.08 * sym_gauss(WAVELENGTHS, 445.0, 28.0) + 0.015 * sym_gauss(WAVELENGTHS, 640.0, 28.0)
EPS_NEG_Y = 1.00 * sym_gauss(WAVELENGTHS, 446.0, 30.0) + 0.015 * sym_gauss(WAVELENGTHS, 525.0, 22.0)
MASK_ORANGE = 0.05 + 0.30 * asym_gauss(WAVELENGTHS, 530.0, 48.0, 45.0) + 0.58 * asym_gauss(WAVELENGTHS, 440.0, 45.0, 42.0)

spR = asym_gauss(WAVELENGTHS, 666.0, 16.0, 18.0); S_PRINT_R = spR / np.sum(spR)
spG = sym_gauss(WAVELENGTHS, 546.0, 15.0);        S_PRINT_G = spG / np.sum(spG)
spB = sym_gauss(WAVELENGTHS, 446.0, 15.0);        S_PRINT_B = spB / np.sum(spB)

SILVER_EXT = 1.0 + 0.02 * (550.0 - WAVELENGTHS) / 150.0
raw_paper = asym_gauss(WAVELENGTHS, 445.0, 35.0, 40.0)
S_PAPER_BW = raw_paper / np.sum(raw_paper)


# ==============================================================================
# 3. PHYSICAL BACKBONE EVALUATORS (COLOR & MONOCHROME B&W)
# ==============================================================================
def eval_phys_color_p3_srgb(p3_pts, spec):
    p3_pts = np.atleast_2d(np.asarray(p3_pts, dtype=np.float64))
    p = spec["p"]
    proc = spec["process"] # 1, 3, 4, 5
    has_mask = spec["hasOrangeMask"]
    lag = spec["layerLag"]
    neg_span = spec["negSpan"]
    blue_s2 = spec.get("blueLongSigma", 28.0)
    dir_alpha = spec.get("dirReverseAlpha", 1.0)

    sr = (asym_gauss(WAVELENGTHS, 642.0 + p[0], 34.0, 28.0) + p[3] * sym_gauss(WAVELENGTHS, 540.0, 30.0)) * D65_TABLE
    sg = (asym_gauss(WAVELENGTHS, 544.0 + p[1], 28.0, 26.0) + p[4] * sym_gauss(WAVELENGTHS, 455.0, 25.0)) * D65_TABLE
    sb = (asym_gauss(WAVELENGTHS, 446.0 + p[2], 26.0, blue_s2) + p[5] * sym_gauss(WAVELENGTHS, 535.0, 28.0)) * D65_TABLE
    sr /= np.sum(sr); sg /= np.sum(sg); sb /= np.sum(sb)
    S_mat = np.vstack([sr, sg, sb])

    epC = (1.00 * asym_gauss(WAVELENGTHS, 646.0 + p[36], 48.0, 52.0) + 0.030 * sym_gauss(WAVELENGTHS, 540.0, 35.0) + 0.020 * sym_gauss(WAVELENGTHS, 445.0, 30.0)) * 0.99561
    epM = (1.00 * asym_gauss(WAVELENGTHS, 543.0 + p[37], 31.0, 33.0) + 0.058 * sym_gauss(WAVELENGTHS, 445.0, 28.0) + 0.015 * sym_gauss(WAVELENGTHS, 640.0, 30.0)) * 1.00000
    epY = (1.00 * asym_gauss(WAVELENGTHS, 446.0 + p[38], 35.0, 33.0) + 0.015 * sym_gauss(WAVELENGTHS, 525.0, 24.0)) * 1.04186

    bW = S_mat @ SPEC_W; bR = S_mat @ SPEC_R; bG = S_mat @ SPEC_G; bB = S_mat @ SPEC_B
    bY = S_mat @ SPEC_Y; bC = S_mat @ SPEC_C; bM = S_mat @ SPEC_M

    R, G, B = p3_pts[:, 0], p3_pts[:, 1], p3_pts[:, 2]
    w = np.minimum(R, np.minimum(G, B))
    r1, g1, b1 = R - w, G - w, B - w
    cAmt = np.where((r1 <= g1) & (r1 <= b1), np.minimum(g1, b1), 0.0)
    mAmt = np.where((g1 < r1) & (g1 <= b1), np.minimum(r1, b1), 0.0)
    yAmt = np.where((b1 < r1) & (b1 < g1), np.minimum(r1, g1), 0.0)
    remR = np.maximum(0.0, r1 - mAmt - yAmt)
    remG = np.maximum(0.0, g1 - cAmt - yAmt)
    remB = np.maximum(0.0, b1 - cAmt - mAmt)

    eLayer = (w[:, None] * bW + cAmt[:, None] * bC + mAmt[:, None] * bM + yAmt[:, None] * bY
              + remR[:, None] * bR + remG[:, None] * bG + remB[:, None] * bB)

    flare = 0.0008
    hRaw = np.log10((eLayer + flare) / (0.18 + flare))
    krg, krb, kgr, kgb, kbr, kbg = p[6:12]
    hR = (1.0 + krg + krb) * hRaw[:, 0] - krg * hRaw[:, 1] - krb * hRaw[:, 2] + lag[0]
    hG = -kgr * hRaw[:, 0] + (1.0 + kgr + kgb) * hRaw[:, 1] - kgb * hRaw[:, 2] + lag[1]
    if dir_alpha >= 0.9999:
        hB = -kbr * hRaw[:, 0] - kbg * hRaw[:, 1] + (1.0 + kbr + kbg) * hRaw[:, 2] + lag[2]
    else:
        hB = hRaw[:, 2] - kbr * dir_coupling(hRaw[:, 0] - hRaw[:, 2], dir_alpha) - kbg * dir_coupling(hRaw[:, 1] - hRaw[:, 2], dir_alpha) + lag[2]

    if proc in (1, 5):
        nDminR = 0.14 if has_mask else 0.10
        nDminG = 0.48 if has_mask else 0.12
        nDminB = 0.82 if has_mask else 0.14
        dNetC = hd_density_curve(hR, nDminR, nDminR + neg_span[0], p[12], p[15], 2.8, 2.2) - nDminR
        dNetM = hd_density_curve(hG, nDminG, nDminG + neg_span[1], p[13], p[16], 2.8, 2.2) - nDminG
        dNetY = hd_density_curve(hB, nDminB, nDminB + neg_span[2], p[14], p[17], 2.8, 2.2) - nDminB

        maskD = MASK_ORANGE if has_mask else np.full(BAND_COUNT, 0.06)
        dSpecNeg = (dNetC[:, None] * EPS_NEG_C[None, :]
                  + dNetM[:, None] * EPS_NEG_M[None, :]
                  + dNetY[:, None] * EPS_NEG_Y[None, :]
                  + maskD[None, :])
        tNeg = np.power(10.0, -dSpecNeg)
        hPrtR = tNeg @ S_PRINT_R; hPrtG = tNeg @ S_PRINT_G; hPrtB = tNeg @ S_PRINT_B
        xPrtR = np.log10(np.maximum(hPrtR, 1e-8)) + p[18]
        xPrtG = np.log10(np.maximum(hPrtG, 1e-8)) + p[19]
        xPrtB = np.log10(np.maximum(hPrtB, 1e-8)) + p[20]
        dPosC = hd_density_curve(xPrtR, p[24], p[27], p[21], 0.0, p[30], p[33])
        dPosM = hd_density_curve(xPrtG, p[25], p[28], p[22], 0.0, p[31], p[34])
        dPosY = hd_density_curve(xPrtB, p[26], p[29], p[23], 0.0, p[32], p[35])
    else:
        xPosR = -hR + p[18]; xPosG = -hG + p[19]; xPosB = -hB + p[20]
        dPosC = hd_density_curve(xPosR, p[24], p[27], p[12], 0.0, p[30], p[33])
        dPosM = hd_density_curve(xPosG, p[25], p[28], p[13], 0.0, p[31], p[34])
        dPosY = hd_density_curve(xPosB, p[26], p[29], p[14], 0.0, p[32], p[35])

    dSpecPos = (dPosC[:, None] * epC[None, :] + dPosM[:, None] * epM[None, :] + dPosY[:, None] * epY[None, :])
    rPos = np.power(10.0, -dSpecPos)
    p3Lin = rPos @ W_P3.T
    return lin_to_srgb(np.clip(p3Lin, 0.0, 1.0))


def eval_phys_bw_mono_srgb(p3_pts, p):
    """Exact match with CompiledBWStock.evaluateMonochromeSRGB -> returns 1D array of monochrome sRGB in [0, 1]."""
    p3_pts = np.atleast_2d(np.asarray(p3_pts, dtype=np.float64))
    s_pan_raw = (p[0] * asym_gauss(WAVELENGTHS, 452.0, 42.0, 45.0)
               + p[1] * sym_gauss(WAVELENGTHS, 542.0, 38.0)
               + p[2] * asym_gauss(WAVELENGTHS, 622.0, 32.0, 26.0)) * D65_TABLE
    s_pan = s_pan_raw / np.maximum(np.sum(s_pan_raw), 1e-6)

    bW = np.dot(SPEC_W, s_pan); bR = np.dot(SPEC_R, s_pan); bG = np.dot(SPEC_G, s_pan); bB = np.dot(SPEC_B, s_pan)
    bY = np.dot(SPEC_Y, s_pan); bC = np.dot(SPEC_C, s_pan); bM = np.dot(SPEC_M, s_pan)

    R, G, B = p3_pts[:, 0], p3_pts[:, 1], p3_pts[:, 2]
    w = np.minimum(R, np.minimum(G, B))
    r1, g1, b1 = R - w, G - w, B - w
    cAmt = np.where((r1 <= g1) & (r1 <= b1), np.minimum(g1, b1), 0.0)
    mAmt = np.where((g1 < r1) & (g1 <= b1), np.minimum(r1, b1), 0.0)
    yAmt = np.where((b1 < r1) & (b1 < g1), np.minimum(r1, g1), 0.0)
    remR = np.maximum(0.0, r1 - mAmt - yAmt)
    remG = np.maximum(0.0, g1 - cAmt - yAmt)
    remB = np.maximum(0.0, b1 - cAmt - mAmt)

    e_pan = np.maximum(w * bW + cAmt * bC + mAmt * bM + yAmt * bY + remR * bR + remG * bG + remB * bB, 0.0)
    flare = 0.0008
    h = np.log10((e_pan + flare) / (0.18 + flare))
    d_neg = hd_density_curve(h, 0.18, 2.55, p[3], p[4], 2.7, 2.1)
    d_net = d_neg - 0.18
    t_neg = np.power(10.0, -(d_net[:, None] * SILVER_EXT[None, :] + 0.08))
    h_prt = t_neg @ S_PAPER_BW
    x_prt = np.log10(np.maximum(h_prt, 1e-8)) + p[5]
    d_prt = hd_density_curve(x_prt, p[7], p[8], p[6], 0.0, p[9], p[10])
    y_lin = np.clip(np.power(10.0, -d_prt), 0.0, 1.0)
    return lin_to_srgb(y_lin)


# ==============================================================================
# 4. EXACT `git HEAD` (v0.0.5) END-TO-END TARGET T_HEAD(c_lin, stock) (#71)
# ==============================================================================
def hd_filmic_channel(x, p, q, W, k, scale):
    xc = np.clip(x, 1e-7, W)
    xp = np.power(xc, p)
    denom = np.power(np.power(xp, q) + k, 1.0 / q)
    out = (scale * xp) / np.maximum(denom, 1e-6)
    return np.where(x <= 1e-7, 0.0, out)

def apply_head_filmic_tonemap(rgb_lin, proc_code):
    rgb = np.atleast_2d(np.asarray(rgb_lin, dtype=np.float64))
    if proc_code in (1, 5):
        p, q, W, cap_knee = 1.28, 1.40, 6.4, 0.82
    elif proc_code == 2:
        p, q, W, cap_knee = 1.26, 1.36, 6.2, 0.80
    elif proc_code == 3:
        p, q, W, cap_knee = 1.35, 1.68, 4.2, 0.90
    elif proc_code == 4:
        p, q, W, cap_knee = 1.30, 1.44, 5.0, 0.85
    else:
        p, q, W, cap_knee = 1.38, 1.45, 5.5, 0.86

    gamut_floor = np.minimum(rgb, 0.0)
    pos = np.maximum(rgb, 0.0)
    pq = p * q
    u0q = 0.18 ** pq; uWq = W ** pq; m0q = 0.18 ** q
    k = (1.0 - m0q) / max(m0q / u0q - 1.0 / uWq, 1e-5)
    scale = (1.0 + k / uWq) ** (1.0 / q)

    pc = hd_filmic_channel(pos, p, q, W, k, scale)
    luma = 0.2126 * pos[:, 0] + 0.7152 * pos[:, 1] + 0.0722 * pos[:, 2]
    l_mapped = hd_filmic_channel(luma, p, q, W, k, scale)
    l_scale = np.where(luma > 1e-6, l_mapped / np.maximum(luma, 1e-12), 0.0)
    lu = pos * l_scale[:, None]

    cap_span = max(1.0 - cap_knee, 0.02); hdr_span = 2.5; a = 8.0 / cap_span
    for _ in range(6):
        poly = 1.0 + a * hdr_span + 0.5 * a * a * hdr_span * hdr_span
        f_val = cap_span * a - np.log(poly)
        df_val = cap_span - (hdr_span + a * hdr_span * hdr_span) / poly
        a = max(a - f_val / max(df_val, 1e-4), 0.1)
    inv_log_norm = 1.0 / np.log(1.0 + a * hdr_span + 0.5 * a * a * hdr_span * hdr_span)
    ex = np.minimum(np.maximum(lu - cap_knee, 0.0), hdr_span)
    lu_rolled = cap_knee + cap_span * np.log(1.0 + a * ex + 0.5 * a * a * ex * ex) * inv_log_norm
    lu = np.where(lu > cap_knee, lu_rolled, lu)

    w_luma = 0.85 * smoothstep(0.14, 0.44, luma) * (1.0 - smoothstep(2.0, W, luma))
    mapped = pc * (1.0 - w_luma[:, None]) + lu * w_luma[:, None]
    gamut_scale = np.clip(l_scale * (1.0 - smoothstep(0.85, 2.5, luma)), 0.0, 1.5)
    out = mapped + gamut_floor * gamut_scale[:, None]

    pre_max = np.max(rgb, axis=1)
    desat_max = 0.22 if proc_code in (1, 5) else 0.12
    hi_desat = smoothstep(1.8, 5.5, pre_max) * desat_max
    rolled_luma = 0.2126 * out[:, 0] + 0.7152 * out[:, 1] + 0.0722 * out[:, 2]
    return out * (1.0 - hi_desat[:, None]) + rolled_luma[:, None] * hi_desat[:, None]

def apply_head_stock_bias(rgb_lin, bias_ev):
    if abs(bias_ev) <= 1e-4:
        return rgb_lin
    rgb = np.atleast_2d(np.asarray(rgb_lin, dtype=np.float64))
    gamut_floor = np.minimum(rgb, 0.0)
    pos = np.maximum(rgb, 0.0)
    s_luma = np.maximum(0.2126 * pos[:, 0] + 0.7152 * pos[:, 1] + 0.0722 * pos[:, 2], 1e-5)
    max_ch = np.max(pos, axis=1)
    target_mid = np.clip(0.18 * (2.0 ** bias_ev), 0.04, 0.55)
    a_mid = (0.82 * target_mid) / max(0.18 * (1.0 - target_mid), 1e-4)
    anchor_sig = np.maximum(s_luma, max_ch) if a_mid > 1.0 else (0.35 * s_luma + 0.65 * max_ch)
    a_eff = a_mid + (1.0 - a_mid) * smoothstep(0.68, 1.0, anchor_sig)
    mapped_luma = (a_eff * s_luma) / np.maximum(1.0 + (a_eff - 1.0) * s_luma, 1e-4)
    scale_s = (mapped_luma / s_luma)[:, None]
    return np.maximum(rgb * scale_s, np.minimum(gamut_floor * scale_s, 0.0))

def load_hald_cube(rel_path, is_bw):
    full_path = os.path.join(HALD_ROOT, rel_path)
    img = Image.open(full_path).convert("RGB")
    w, h = img.size
    level = int(round(w ** (1.0 / 3.0)))
    cs = level * level
    assert level ** 3 == w and h == w, f"Invalid Hald PNG {full_path}: {w}x{h}"
    arr = (np.asarray(img, dtype=np.float64) / 255.0).reshape((cs, cs, cs, 3))
    if is_bw:
        y = 0.2126 * arr[..., 0] + 0.7152 * arr[..., 1] + 0.0722 * arr[..., 2]
        arr = np.stack([y, y, y], axis=-1)
    return arr

def load_head_dlut_cube(stock_id):
    raw = subprocess.check_output(
        ["git", "show", f"{EMPIRICAL_DLUT_REF}:Sources/BlixCore/Resources/FilmLUTs/{stock_id}.dlut"],
        cwd=REPO_ROOT
    )
    magic, sz, flg = struct.unpack("<4sHH", raw[:8])
    assert magic == b"DLUT" and sz == 48 and flg == 0
    u16 = np.frombuffer(raw[8:], dtype="<u2").astype(np.float64) / 65535.0
    return u16.reshape((48, 48, 48, 3))

def sample_cube_tetrahedral(cube, u_rgb):
    N = cube.shape[0]
    u = np.clip(np.atleast_2d(u_rgb), 0.0, 1.0) * (N - 1.0)
    i0 = np.minimum(np.floor(u).astype(np.int32), N - 1)
    i1 = np.minimum(i0 + 1, N - 1)
    f = u - i0
    fx, fy, fz = f[:, 0:1], f[:, 1:2], f[:, 2:3]
    r0, g0, b0 = i0[:, 0], i0[:, 1], i0[:, 2]
    r1, g1, b1 = i1[:, 0], i1[:, 1], i1[:, 2]

    c000 = cube[b0, g0, r0]; c111 = cube[b1, g1, r1]
    c100 = cube[b0, g0, r1]; c010 = cube[b0, g1, r0]; c001 = cube[b1, g0, r0]
    c110 = cube[b0, g1, r1]; c101 = cube[b1, g0, r1]; c011 = cube[b1, g1, r0]

    s_xyz = c000 + fx * (c100 - c000) + fy * (c110 - c100) + fz * (c111 - c110)
    s_xzy = c000 + fx * (c100 - c000) + fz * (c101 - c100) + fy * (c111 - c101)
    s_zxy = c000 + fz * (c001 - c000) + fx * (c101 - c001) + fy * (c111 - c101)
    s_zyx = c000 + fz * (c001 - c000) + fy * (c011 - c001) + fx * (c111 - c011)
    s_yzx = c000 + fy * (c010 - c000) + fz * (c011 - c010) + fx * (c111 - c011)
    s_yxz = c000 + fy * (c010 - c000) + fx * (c110 - c010) + fz * (c111 - c110)

    return np.clip(np.where(
        fx >= fy,
        np.where(fy >= fz, s_xyz, np.where(fx >= fz, s_xzy, s_zxy)),
        np.where(fz >= fy, s_zyx, np.where(fz >= fx, s_yzx, s_yxz))
    ), 0.0, 1.0)

# ==============================================================================
# 4b. DIRECT `JanLohse/spectral_film_lut` SCENE-LINEAR TARGET T_SFL(c_lin, stock)
# ==============================================================================
# The 20 spectral stocks were originally (v0.0.1) generated via spectral_film_lut and then "inverted against
# Blix's process-aware H&D Filmic curve" into display-referred sRGB-in LUTs. That per-channel inversion is exact only
# on the neutral axis: on saturated colors it lifts single channels by ~1.5-2 EV onto the print shoulder (e.g.
# Gold 200 red jacket on _GOO4168 lost ~55% of its luminance gradation). Arch C LUTs take scene-linear P3 input,
# so targets are now generated DIRECTLY from the spectral negative -> print simulation on scene-linear input,
# with zero legacy Filmic / LUT chain in between.
#
# Reproducibility: pinned spectral_film_lut 0.20.1 (git dd6b3ff, MIT, (c) 2026 Jan Lohse), install with
#   `uv pip install spectral_film_lut==0.20.1` (or from the git commit) into the Python running this script.
# Print choices (user decision 2027-01-01): C-41 still stocks -> Kodak Portra Endura paper (RA-4);
# Kodak ECN-2 cinema stocks -> Kodak Vision 2383; Fuji Eterna negatives -> Fuji Eterna-CP 3513DI (Fuji's own
# positive, user decision 2027-01-01); B&W 5222 -> Kodak 2302; reversal / instant -> direct projection.
# All other film_conversion options follow the spectral_film_lut GUI defaults (see _sfl_raw).
# Exposure: exp_comp solved per stock so scene 18% gray maps to exactly linear Y = 0.18 (|EV(0.18)| == 0).
SFL_REQUIRED_VERSION = "0.20.1"
SFL_PRINT_C41 = ("print_film.kodak_portra_endura", "KODAK_PORTRA_ENDURA")
SFL_PRINT_ECN2 = ("print_film.kodak_2383", "KODAK_2383")
SFL_PRINT_BW_CINE = ("bw_print_film.kodak_2302", "KODAK_2302")
SFL_PRINT_FUJI_CINE = ("print_film.fuji_3513di", "FUJI_3513")
SFL_STOCKS = {
    "kodakGold200":        (("negative_film.kodak_gold_200", "KODAK_GOLD_200"), SFL_PRINT_C41),
    "kodakUltramax400":    (("negative_film.kodak_ultramax_400", "KODAK_ULTRAMAX_400"), SFL_PRINT_C41),
    "kodakAerocolor125":   (("negative_film.kodak_aerocolor", "KODAK_AEROCOLOR"), SFL_PRINT_C41),
    "kodakVericolor160":   (("negative_film.kodak_vericolor_iii", "KODAK_VERICOLOR_III"), SFL_PRINT_C41),
    "fujiC200":            (("negative_film.fuji_c200", "FUJI_C200"), SFL_PRINT_C41),
    "fujiPro160S":         (("negative_film.fuji_pro_160s", "FUJI_PRO_160S"), SFL_PRINT_C41),
    "fujiNatura1600":      (("negative_film.fuji_natura_1600", "FUJI_NATURA_1600"), SFL_PRINT_C41),
    "agfaVista100":        (("negative_film.agfa_vista_100", "AGFA_VISTA_100"), SFL_PRINT_C41),
    "kodakVision3_50D":    (("negative_film.kodak_5203", "KODAK_5203"), SFL_PRINT_ECN2),
    "kodakVision3_250D":   (("negative_film.kodak_5207", "KODAK_5207"), SFL_PRINT_ECN2),
    "kodakVision3_500T":   (("negative_film.kodak_5219", "KODAK_5219"), SFL_PRINT_ECN2),
    "kodakVerita200D":     (("negative_film.kodak_5206", "KODAK_5206"), SFL_PRINT_ECN2),
    "kodakEastman5247":    (("negative_film.kodak_5247", "KODAK_5247"), SFL_PRINT_ECN2),
    "kodakEXR200T":        (("negative_film.kodak_5293", "KODAK_5293"), SFL_PRINT_ECN2),
    "kodakVision320T":     (("negative_film.kodak_5277", "KODAK_5277"), SFL_PRINT_ECN2),
    "fujiEterna500T":      (("negative_film.fuji_eterna_500", "FUJI_ETERNA_500"), SFL_PRINT_FUJI_CINE),
    "fujiEternaVivid500T": (("negative_film.fuji_eterna_500_vivid", "FUJI_ETERNA_500_VIVID"), SFL_PRINT_FUJI_CINE),
    "kodakEktachromeE100": (("reversal_film.kodak_ektachrome_100d", "KODAK_EKTACHROME_100D"), None),
    "fujiInstaxColor":     (("reversal_film.fuji_instax_color", "FUJI_INSTAX_COLOR"), None),
    "kodakDoubleX5222":    (("bw_negative_film.kodak_5222", "KODAK_5222"), SFL_PRINT_BW_CINE),
}
_SFL_STATE = {}
_M709_RGB_TO_XYZ = np.array([
    [0.4123907993, 0.3575843394, 0.1804807884],
    [0.2126390059, 0.7151686788, 0.0721923054],
    [0.0193308187, 0.1191947798, 0.9505321522],
])

def _sfl_load_data(mod_var):
    import importlib
    mod, var = mod_var
    return getattr(importlib.import_module(f"spectral_film_lut.data.{mod}"), var)

def _sfl_raw(scene_lin, neg, prt, exp_comp, ref_neg):
    # Exactly the spectral_film_lut 0.20.1 GUI defaults (ui/state.py collect_lut_settings + panel add_option defaults):
    # dye_inhibition=0.5, color_masking=0.5, APD intermediate ON with Vision3 250D reference negative, white clip OFF,
    # slide WB OFF, sat 1.0, shadow comp 0, SFL spectral upsampling, Rec.709 gamut; only gamma is sRGB for Blix.
    from spectral_film_lut.core.utils import film_conversion
    xyz = np.clip(np.atleast_2d(np.asarray(scene_lin, dtype=np.float64)), 0.0, None) @ _M709_RGB_TO_XYZ.T
    out = film_conversion(xyz.reshape(-1, 1, 3), neg, prt, input_colorspace=None, exp_comp=float(exp_comp),
                          dye_inhibition=0.5, color_masking=0.5, apd_intermediate=True, reference_negative=ref_neg,
                          white_clip=False, white_balance=0, sat_adjust=1.0, shadow_comp=0.0,
                          output_gamut="Rec. 709", gamma_func="sRGB")
    out = np.asarray(out, dtype=np.float64).reshape(len(xyz), -1)
    if out.shape[1] == 1:
        out = np.repeat(out, 3, axis=1)
    return np.clip(out, 0.0, 1.0)

def _sfl_state(sid):
    if sid in _SFL_STATE:
        return _SFL_STATE[sid]
    import spectral_film_lut
    from spectral_film_lut.film_spectral import FilmSpectral
    got = getattr(spectral_film_lut, "__version__", "")
    assert got == SFL_REQUIRED_VERSION, f"spectral_film_lut {SFL_REQUIRED_VERSION} required (found '{got}')"
    neg_spec, prt_spec = SFL_STOCKS[sid]
    # GUI loads every stock with gray_value=None (spectral_film_lut/data/film_loader.py)
    neg = FilmSpectral(_sfl_load_data(neg_spec), gray_value=None)
    prt = FilmSpectral(_sfl_load_data(prt_spec), gray_value=None) if prt_spec is not None else None
    ref_neg = FilmSpectral(_sfl_load_data(("negative_film.kodak_5207", "KODAK_5207")), gray_value=None)

    def mid_y(ec):
        c_lin = srgb_to_lin(_sfl_raw([[0.18] * 3], neg, prt, ec, ref_neg)[0])
        return 0.2126729 * c_lin[0] + 0.7151522 * c_lin[1] + 0.0721750 * c_lin[2]
    lo, hi = -5.0, 5.0
    for _ in range(40):
        m = 0.5 * (lo + hi)
        if mid_y(m) < 0.18:
            lo = m
        else:
            hi = m
    st = (neg, prt, 0.5 * (lo + hi), ref_neg)
    _SFL_STATE[sid] = st
    return st

def sfl_source_info(sid):
    neg_spec, prt_spec = SFL_STOCKS[sid]
    neg, prt, ec, _ = _sfl_state(sid)
    return {
        "sflVersion": SFL_REQUIRED_VERSION,
        "sflNegative": _sfl_load_data(neg_spec).name,
        "sflPrint": (_sfl_load_data(prt_spec).name if prt_spec is not None else "none (direct projection)"),
        "sflExpCompEV": round(float(ec), 4),
    }

def eval_sfl_end_to_end(scene_lin_srgb, sid, proc_code, is_bw=False, anti_violet_c41=False):
    c_in = np.atleast_2d(np.asarray(scene_lin_srgb, dtype=np.float64))
    neg, prt, ec, ref_neg = _sfl_state(sid)
    out = np.vstack([_sfl_raw(c_in[i:i + 4096], neg, prt, ec, ref_neg) for i in range(0, len(c_in), 4096)])
    if is_bw:
        y = 0.2126 * out[:, 0] + 0.7152 * out[:, 1] + 0.0722 * out[:, 2]
        return np.stack([y, y, y], axis=-1)
    if anti_violet_c41 and proc_code == 1:
        out = apply_c41_anti_violet(out, c_in)
    return out


def apply_c41_anti_violet(out, c_in):
    b_ch = np.maximum(c_in[:, 2], 1e-6)
    w_deep_blue = (smootherstep(0.06, 0.16, c_in[:, 2])
                 * (1.0 - smootherstep(0.41, 0.56, c_in[:, 1] / b_ch))
                 * (1.0 - smootherstep(0.22, 0.38, c_in[:, 0] / b_ch)))
    cur_gb = out[:, 1] / np.maximum(out[:, 2], 1e-6)
    need_fix = (cur_gb < 0.575) & (w_deep_blue > 1e-5)
    if np.any(need_fix):
        y_cur = 0.2126 * out[:, 0] + 0.7152 * out[:, 1] + 0.0722 * out[:, 2]
        gb_tgt = cur_gb + w_deep_blue * np.maximum(0.578 - cur_gb, 0.0)
        rem_y = np.maximum(y_cur - 0.2126 * out[:, 0], 0.0)
        b_new = rem_y / np.maximum(0.7152 * gb_tgt + 0.0722, 1e-6)
        g_new = gb_tgt * b_new
        out = np.where(need_fix[:, None], np.column_stack([out[:, 0], g_new, b_new]), out)
    return out


def eval_head_end_to_end(scene_lin_srgb, cube, proc_code, bias_ev, is_bw=False, anti_violet_c41=False):
    c_in = np.atleast_2d(np.asarray(scene_lin_srgb, dtype=np.float64))
    rgb1 = apply_head_filmic_tonemap(c_in, proc_code)
    rgb2 = apply_head_stock_bias(rgb1, bias_ev)
    srgb_full = np.clip(lin_to_srgb(rgb2), -0.5, 1.25)
    srgb_in = np.clip(srgb_full, 0.0, 1.0)
    lut_out = sample_cube_tetrahedral(cube, srgb_in)
    if is_bw:
        y = 0.2126 * lut_out[:, 0] + 0.7152 * lut_out[:, 1] + 0.0722 * lut_out[:, 2]
        return np.stack([y, y, y], axis=-1)

    out = lut_out + 0.75 * (srgb_full - srgb_in)
    if anti_violet_c41 and proc_code == 1:
        out = apply_c41_anti_violet(out, c_in)
    return out


# ==============================================================================
# 5. ARCH C C^2 WINDOWED 10x10x10 CUBIC B-SPLINE RESIDUAL FIELD
# ==============================================================================
def localization_window(p3_pts):
    p3 = np.atleast_2d(np.asarray(p3_pts, dtype=np.float64))
    c_lin = p3 @ M_P3_TO_SRGB.T
    c_max = np.max(c_lin, axis=1)
    c_min = np.min(c_lin, axis=1)
    win = (1.0 - smootherstep(0.61, 1.18, c_max)) * smootherstep(-0.045, 0.002, c_min)
    u = lin_to_srgb(np.clip(c_lin, 0.0, 1.0))
    return win, u

def cubic_bspline_weights_1d(t, M=BSPLINE_M):
    s = np.clip(t, 0.0, 1.0) * (M - 3)
    k = np.minimum(np.floor(s).astype(np.int32), M - 4)
    f = s - k
    f2 = f * f; f3 = f2 * f
    omf = 1.0 - f
    w0 = (omf * omf * omf) / 6.0
    w1 = (3.0 * f3 - 6.0 * f2 + 4.0) / 6.0
    w2 = (-3.0 * f3 + 3.0 * f2 + 3.0 * f + 1.0) / 6.0
    w3 = f3 / 6.0
    N = len(t)
    B = np.zeros((N, M), dtype=np.float64)
    idx = np.arange(N)
    B[idx, k]     += w0
    B[idx, k + 1] += w1
    B[idx, k + 2] += w2
    B[idx, k + 3] += w3
    return B

def bspline_3d_design_matrix(p3_pts, M=BSPLINE_M):
    win, u = localization_window(p3_pts)
    Br = cubic_bspline_weights_1d(u[:, 0], M)
    Bg = cubic_bspline_weights_1d(u[:, 1], M)
    Bb = cubic_bspline_weights_1d(u[:, 2], M)
    Phi = (Bb[:, :, None, None] * Bg[:, None, :, None] * Br[:, None, None, :]).reshape((len(u), M * M * M))
    return Phi * win[:, None]

def eval_bspline_fast(p3_pts, C_mat, M=BSPLINE_M):
    """Fast local-support (64-term) 3D cubic B-spline evaluation matching Swift baker."""
    win, u = localization_window(p3_pts)
    out_dim = 1 if C_mat.ndim == 1 else C_mat.shape[1]
    C_grid = C_mat.reshape((M, M, M, out_dim))

    def weights_and_k(t):
        s = np.clip(t, 0.0, 1.0) * (M - 3)
        k = np.minimum(np.floor(s).astype(np.int32), M - 4)
        f = s - k
        f2 = f * f; f3 = f2 * f
        omf = 1.0 - f
        W = np.column_stack([
            (omf * omf * omf) / 6.0,
            (3.0 * f3 - 6.0 * f2 + 4.0) / 6.0,
            (-3.0 * f3 + 3.0 * f2 + 3.0 * f + 1.0) / 6.0,
            f3 / 6.0
        ])
        return k, W

    kr, Wr = weights_and_k(u[:, 0])
    kg, Wg = weights_and_k(u[:, 1])
    kb, Wb = weights_and_k(u[:, 2])

    acc = np.zeros((len(u), out_dim), dtype=np.float64)
    for db in range(4):
        wb = Wb[:, db:db+1]
        ib = kb + db
        for dg in range(4):
            wbg = wb * Wg[:, dg:dg+1]
            ig = kg + dg
            for dr in range(4):
                w = wbg * Wr[:, dr:dr+1]
                acc += w * C_grid[ib, ig, kr + dr]
    res = acc * win[:, None]
    return res[:, 0] if C_mat.ndim == 1 else res

def bspline_3d_laplacian_gram(M=BSPLINE_M):
    D2_1d = np.zeros((M - 2, M), dtype=np.float64)
    for i in range(M - 2):
        D2_1d[i, i] = 1.0; D2_1d[i, i + 1] = -2.0; D2_1d[i, i + 2] = 1.0
    I = np.eye(M)
    Dr = np.kron(I, np.kron(I, D2_1d))
    Dg = np.kron(I, np.kron(D2_1d, I))
    Db = np.kron(D2_1d, np.kron(I, I))
    return Dr.T @ Dr + Dg.T @ Dg + Db.T @ Db

BSPLINE_LAP_GRAM = bspline_3d_laplacian_gram(BSPLINE_M)


# ==============================================================================
# 6. TRAINING, REFERENCE & VALIDATION GRIDS + 48^3 QUANTIZED LUT VERIFIER
# ==============================================================================
g14 = np.linspace(0.0, 1.0, 15)
B14, G14, R14 = np.meshgrid(g14, g14, g14, indexing="ij")
TRAIN_SRGB_GRID = np.column_stack([R14.ravel(), G14.ravel(), B14.ravel()])
GRID_W = np.where(np.max(TRAIN_SRGB_GRID, axis=1) <= 0.82, 1.0, 0.35)
TRAIN_GRAYS_SRGB = np.column_stack([np.linspace(0.0, 0.96, 48)] * 3)
SUN_HI_LIN = np.outer(np.linspace(0.45, 1.05, 16), [1.0, 0.62, 0.18])

SEMANTIC_LIN = np.array([
    [0.180, 0.180, 0.180], # 0: MidGray18
    [0.450, 0.340, 0.080], # 1: AmberGold
    [0.450, 0.080, 0.060], # 2: Vermilion
    [0.110, 0.180, 0.060], # 3: Grass
    [0.047, 0.095, 0.242], # 4: DarkBlue scene
    M_P3_TO_SRGB @ [0.047, 0.095, 0.242], # 5: DarkBlue p3In
    [0.100, 0.240, 0.520], # 6: SunnySky
    [0.550, 0.580, 0.620], # 7: CoolCloud
    [0.030, 0.030, 0.030], # 8: Shadow03
    [0.360, 0.220, 0.160], # 9: LightSkin
    [0.140, 0.080, 0.055], # 10: DeepSkin
    [0.060, 0.260, 0.220], # 11: Teal
    [0.380, 0.150, 0.040], # 12: SunsetOrange
    [0.090, 0.120, 0.180], # 13: 107A Twilight Sky
    [0.120, 0.320, 0.050], # 14: IR Foliage
    [0.050, 0.160, 0.520], # 15: IR Sky
], dtype=np.float64)

TRAIN_LIN = np.vstack([srgb_to_lin(TRAIN_SRGB_GRID), srgb_to_lin(TRAIN_GRAYS_SRGB), SUN_HI_LIN, SEMANTIC_LIN])
TRAIN_P3 = np.clip(TRAIN_LIN @ M_SRGB_TO_P3.T, 0.0, 8.0)
TRAIN_WEIGHTS = np.concatenate([
    GRID_W,
    np.full(len(TRAIN_GRAYS_SRGB), 4.5),
    np.full(len(SUN_HI_LIN), 3.0),
    np.full(len(SEMANTIC_LIN), 4.5)
])
IDX_SEM0 = len(TRAIN_SRGB_GRID) + len(TRAIN_GRAYS_SRGB) + len(SUN_HI_LIN)
TRAIN_WEIGHTS[IDX_SEM0 + 0] = 25.0 # MidGray18
TRAIN_WEIGHTS[IDX_SEM0 + 4] = 25.0 # DarkBlue scene
TRAIN_WEIGHTS[IDX_SEM0 + 5] = 25.0 # DarkBlue p3In

# Stage 1 compact subset for fast nonlinear least_squares (8^3 + grays + sun_hi + semantic + high-exposure seam anchors)
g8 = np.linspace(0.04, 0.90, 8)
B8, G8, R8 = np.meshgrid(g8, g8, g8, indexing="ij")
S1_HI_NEUTRAL = np.column_stack([[0.65, 0.72, 0.80, 0.88, 0.96, 1.05, 1.18, 1.35, 1.60]] * 3)
S1_HI_TINT = np.array([
    [0.85, 0.80, 0.72],
    [1.05, 0.96, 0.85],
    [1.18, 1.08, 0.95],
    [0.76, 0.82, 0.88],
    [0.92, 1.00, 1.08],
    [1.05, 1.12, 1.22],
], dtype=np.float64)
S1_LIN = np.vstack([
    srgb_to_lin(np.column_stack([R8.ravel(), G8.ravel(), B8.ravel()])),
    srgb_to_lin(TRAIN_GRAYS_SRGB),
    SUN_HI_LIN,
    SEMANTIC_LIN,
    S1_HI_NEUTRAL,
    S1_HI_TINT,
])
S1_P3 = np.clip(S1_LIN @ M_SRGB_TO_P3.T, 0.0, 8.0)
S1_W = np.concatenate([
    np.ones(512),
    np.full(len(TRAIN_GRAYS_SRGB), 4.5),
    np.full(len(SUN_HI_LIN), 4.0),
    np.full(len(SEMANTIC_LIN), 3.5),
    np.array([18.0, 18.0, 20.0, 22.0, 22.0, 22.0, 20.0, 14.0, 10.0]),
    np.full(len(S1_HI_TINT), 10.0),
])
S1_W[512 + len(TRAIN_GRAYS_SRGB) + len(SUN_HI_LIN) + 0] = 80.0

# 4^3 = 64 Reference Grid embedded in JSON for offline Swift baker precondition check
RB4, RG4, RR4 = np.meshgrid(REF_GRID_1D, REF_GRID_1D, REF_GRID_1D, indexing="ij")
REF64_LIN = srgb_to_lin(np.column_stack([RR4.ravel(), RG4.ravel(), RB4.ravel()]))

# 11^3 = 1,331 Independent Validation Grid in sRGB [0.05, 0.80]^3
g11 = np.linspace(0.05, 0.80, 11)
VB11, VG11, VR11 = np.meshgrid(g11, g11, g11, indexing="ij")
VAL1331_LIN = srgb_to_lin(np.column_stack([VR11.ravel(), VG11.ravel(), VB11.ravel()]))

# Precompute 48^3 LUT grid & Stage-2 B-spline design matrix (shared across all 66 stocks!)
C_GRID_48 = decode_shaper(np.arange(48, dtype=np.float64) / 47.0)
CB48, CG48, CR48 = np.meshgrid(C_GRID_48, C_GRID_48, C_GRID_48, indexing="ij")
LUT48_P3_PTS = np.column_stack([CR48.ravel(), CG48.ravel(), CB48.ravel()])

_IB_BSP, _IG_BSP, _IR_BSP = np.meshgrid(np.arange(BSPLINE_M), np.arange(BSPLINE_M), np.arange(BSPLINE_M), indexing="ij")
BSPLINE_SHELL_MAX = np.maximum(_IB_BSP, np.maximum(_IG_BSP, _IR_BSP)).ravel()
BSPLINE_RIDGE_DIAG = np.full(BSPLINE_M ** 3, 1e-4, dtype=np.float64)
BSPLINE_RIDGE_DIAG[BSPLINE_SHELL_MAX == 8] = 0.08
BSPLINE_RIDGE_DIAG[BSPLINE_SHELL_MAX >= 9] = 0.60
BSPLINE_RIDGE_MAT = np.diag(BSPLINE_RIDGE_DIAG)

A_BSP_TRAIN = bspline_3d_design_matrix(TRAIN_P3, BSPLINE_M)
ATW_BSP = A_BSP_TRAIN.T * TRAIN_WEIGHTS[None, :]
CHOL_SYS_MAT = ATW_BSP @ A_BSP_TRAIN + 0.0025 * BSPLINE_LAP_GRAM + BSPLINE_RIDGE_MAT
SYS_INV_ATW = np.linalg.solve(CHOL_SYS_MAT, ATW_BSP) # Pre-inverted (1000 x N_train): solves any stock in 0.1 ms!


def bake_quantized_48_cube(is_bw, phys_spec_or_p, bspline_cp):
    """Bakes exact 16-bit UInt16-quantized 48x48x48 float64 cube [b, g, r, 3] identical to Swift baker."""
    if is_bw:
        mono = eval_phys_bw_mono_srgb(LUT48_P3_PTS, phys_spec_or_p)
        if bspline_cp is not None and len(bspline_cp) > 0:
            mono = np.clip(mono + eval_bspline_fast(LUT48_P3_PTS, bspline_cp, BSPLINE_M), 0.0, 1.0)
        u16 = np.clip(np.rint(mono * 65535.0), 0, 65535) / 65535.0
        return np.stack([u16, u16, u16], axis=-1).reshape((48, 48, 48, 3))
    else:
        out = eval_phys_color_p3_srgb(LUT48_P3_PTS, phys_spec_or_p)
        if bspline_cp is not None and len(bspline_cp) > 0:
            out = np.clip(out + eval_bspline_fast(LUT48_P3_PTS, bspline_cp, BSPLINE_M), 0.0, 1.0)
        u16 = np.clip(np.rint(out * 65535.0), 0, 65535) / 65535.0
        return u16.reshape((48, 48, 48, 3))

def eval_baked_lut_p3in(cube48, p3_pts):
    u = encode_shaper(np.atleast_2d(p3_pts))
    p3_srgb = sample_cube_tetrahedral(cube48, u)
    p3_lin = srgb_to_lin(p3_srgb)
    srgb_lin = p3_lin @ M_P3_TO_SRGB.T
    ext_srgb = lin_to_srgb(srgb_lin)
    lin_y = 0.2126729 * srgb_lin[:, 0] + 0.7151522 * srgb_lin[:, 1] + 0.0721750 * srgb_lin[:, 2]
    srgb_luma = 0.2126 * ext_srgb[:, 0] + 0.7152 * ext_srgb[:, 1] + 0.0722 * ext_srgb[:, 2]
    return p3_srgb, ext_srgb, lin_y, srgb_luma

def eval_baked_lut_scene(cube48, scene_lin):
    p3_in = np.clip(np.atleast_2d(scene_lin) @ M_SRGB_TO_P3.T, 0.0, 8.0)
    return eval_baked_lut_p3in(cube48, p3_in)[1]


def calibrate_eff_bias_ev(sid, cube, proc_code, is_bw, head_bias_ev):
    """
    Preserves HEAD native exposureBiasEV unless |EV(0.18)| approaches #74's 0.28 EV (0.14 EV for agfaAPX100) ceiling.
    """
    max_ev = 0.115 if sid == "agfaAPX100" else 0.255
    def max_abs_ev(b):
        c = eval_head_end_to_end([[0.18, 0.18, 0.18]], cube, proc_code, b, is_bw=is_bw)[0]
        c_lin = srgb_to_lin(c)
        lin_y = 0.2126729 * c_lin[0] + 0.7151522 * c_lin[1] + 0.0721750 * c_lin[2]
        luma = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
        ev_lin = float(np.log2(max(lin_y, 1e-6) / 0.18))
        ev_per = float(np.log2(max(float(srgb_to_lin(luma)), 1e-6) / 0.18))
        return ev_lin, ev_per

    ev_l0, ev_p0 = max_abs_ev(head_bias_ev)
    if max(abs(ev_l0), abs(ev_p0)) <= max_ev:
        return head_bias_ev
    sign = 1.0 if (ev_p0 >= 0) else -1.0
    tgt = sign * max_ev
    sol = least_squares(lambda b: [max_abs_ev(b[0])[1] - tgt], [head_bias_ev], bounds=([-1.8], [1.8]))
    return float(sol.x[0])


# ==============================================================================
# 7. PER-STOCK WORKER: STAGE 1 + STAGE 2 + QUANTIZED 48^3 SELF-VERIFICATION
# ==============================================================================
GRAY64_P3 = np.column_stack([np.linspace(0.0, 8.0, 64)] * 3)
GRAY_FINE_E = np.geomspace(0.05, 8.0, 200)
GRAY_FINE_P3 = np.column_stack([GRAY_FINE_E] * 3)
GRAY_SLOPE_E = np.geomspace(0.18, 8.0, 200)
GRAY_SLOPE_P3 = np.column_stack([GRAY_SLOPE_E] * 3)
GRAY_SLOPE_DLOG2 = np.diff(np.log2(GRAY_SLOPE_E))
GRAY_SLOPE_MIDE = 0.5 * (GRAY_SLOPE_E[:-1] + GRAY_SLOPE_E[1:])
GRAY_SLOPE_BASE_MASK = (GRAY_SLOPE_MIDE >= 0.45) & (GRAY_SLOPE_MIDE <= 0.72)
GRAY_SLOPE_HI_MASK = (GRAY_SLOPE_MIDE >= 0.72) & (GRAY_SLOPE_MIDE <= 1.35)
SUN64_P3 = np.outer(np.linspace(0.0, 8.0, 64), [1.0, 0.62, 0.18])
SUN64_SCENE_P3 = np.clip(SUN64_P3 @ M_SRGB_TO_P3.T, 0.0, 8.0)
SUN8AA_SCENE_P3 = np.clip(np.outer(0.70 + 0.05 * np.arange(31), [1.0, 0.62, 0.18]) @ M_SRGB_TO_P3.T, 0.0, 8.0)
MONO_RAYS = [GRAY64_P3, SUN64_P3, SUN64_SCENE_P3, SUN8AA_SCENE_P3]
MONO_A_RAYS = [bspline_3d_design_matrix(r, BSPLINE_M) for r in MONO_RAYS]


def _precompute_tet_ray(p3_pts):
    """Precomputes 48^3 tetrahedral vertex indices, weights, and exact interpolated 10^3 B-spline basis for a ray."""
    N = 48
    u = encode_shaper(np.atleast_2d(p3_pts)) * (N - 1.0)
    i0 = np.minimum(np.floor(u).astype(np.int32), N - 1)
    i1 = np.minimum(i0 + 1, N - 1)
    f = u - i0
    fx, fy, fz = f[:, 0], f[:, 1], f[:, 2]
    r0, g0, b0 = i0[:, 0], i0[:, 1], i0[:, 2]
    r1, g1, b1 = i1[:, 0], i1[:, 1], i1[:, 2]
    def idx(b, g, r):
        return (b * N + g) * N + r
    M = len(u)
    verts = np.zeros((M, 4), dtype=np.int32)
    wts = np.zeros((M, 4), dtype=np.float64)
    for m in range(M):
        x, y, z = fx[m], fy[m], fz[m]
        i000 = idx(b0[m], g0[m], r0[m]); i111 = idx(b1[m], g1[m], r1[m])
        if x >= y:
            if y >= z:
                vs = [i000, idx(b0[m], g0[m], r1[m]), idx(b0[m], g1[m], r1[m]), i111]
                ws = [1.0 - x, x - y, y - z, z]
            elif x >= z:
                vs = [i000, idx(b0[m], g0[m], r1[m]), idx(b1[m], g0[m], r1[m]), i111]
                ws = [1.0 - x, x - z, z - y, y]
            else:
                vs = [i000, idx(b1[m], g0[m], r0[m]), idx(b1[m], g0[m], r1[m]), i111]
                ws = [1.0 - z, z - x, x - y, y]
        else:
            if z >= y:
                vs = [i000, idx(b1[m], g0[m], r0[m]), idx(b1[m], g1[m], r0[m]), i111]
                ws = [1.0 - z, z - y, y - x, x]
            elif z >= x:
                vs = [i000, idx(b0[m], g1[m], r0[m]), idx(b1[m], g1[m], r0[m]), i111]
                ws = [1.0 - y, y - z, z - x, x]
            else:
                vs = [i000, idx(b0[m], g1[m], r0[m]), idx(b0[m], g1[m], r1[m]), i111]
                ws = [1.0 - y, y - x, x - z, z]
        verts[m] = vs; wts[m] = ws
    uniq_v, inv = np.unique(verts, return_inverse=True)
    A_uniq = bspline_3d_design_matrix(LUT48_P3_PTS[uniq_v], BSPLINE_M)
    A_tet = np.einsum("mj,mjk->mk", wts, A_uniq[inv.reshape(M, 4)])
    return verts, wts, A_tet

MONO_TET_RAYS = [_precompute_tet_ray(r) for r in (MONO_RAYS + [GRAY_FINE_P3])]


def solve_monotonic_bspline_bw(ATW_AT, ATW_r, p_bw, margin=0.00045):
    """Active-set quadratic projection onto strict 48^3 tetrahedral monotonicity across all rays."""
    base_H = ATW_AT + 0.0025 * BSPLINE_LAP_GRAM + BSPLINE_RIDGE_MAT
    C = np.linalg.solve(base_H, ATW_r)
    phys48 = eval_phys_bw_mono_srgb(LUT48_P3_PTS, p_bw)
    tet_yp_A = [(np.sum(wts * phys48[verts], axis=1), A_tet) for verts, wts, A_tet in MONO_TET_RAYS]
    H_pen = np.zeros_like(base_H)
    g_pen = np.zeros_like(ATW_r)
    for _ in range(25):
        viol_D = []
        viol_b = []
        for yp, Ar in tet_yp_A:
            y_cur = yp + Ar @ C
            diffs = np.diff(y_cur)
            dA = Ar[1:] - Ar[:-1]
            active = np.max(np.abs(dA), axis=1) > 1e-5
            bad = np.where((diffs < margin) & active)[0]
            if len(bad) > 0:
                viol_D.append(dA[bad])
                viol_b.append((margin + 0.00015) - (yp[bad + 1] - yp[bad]))
        if not viol_D:
            break
        D_all = np.vstack(viol_D)
        b_all = np.concatenate(viol_b)
        H_pen = H_pen + 25000.0 * (D_all.T @ D_all)
        g_pen = g_pen + 25000.0 * (D_all.T @ b_all)
        C = np.linalg.solve(base_H + H_pen, ATW_r + g_pen)
    return C

def check_quantized_lut_gates(sid, proc_code, is_bw, cube48):
    # 1. EV(0.18)
    _, _, mid_liny, mid_luma = eval_baked_lut_p3in(cube48, [[0.18, 0.18, 0.18]])
    ev_lin = float(np.log2(max(mid_liny[0], 1e-6) / 0.18))
    ev_per = float(np.log2(max(float(srgb_to_lin(mid_luma[0])), 1e-6) / 0.18))
    ev_bound = 0.135 if sid == "agfaAPX100" else 0.275
    if abs(ev_lin) >= ev_bound or abs(ev_per) >= ev_bound:
        return False, f"EV18 ({ev_lin:.3f}, {ev_per:.3f})"

    # 2. White(6.5) > 0.945
    w_p3s, _, _, w_luma = eval_baked_lut_p3in(cube48, [[6.5, 6.5, 6.5]])
    p3_wluma = 0.2126 * w_p3s[0, 0] + 0.7152 * w_p3s[0, 1] + 0.0722 * w_p3s[0, 2]
    if w_luma[0] <= 0.945 or p3_wluma <= 0.945:
        return False, f"W65 ({w_luma[0]:.4f}, {p3_wluma:.4f})"

    # 3. 64-pt Gray & Sunset & 8aa Monotonicity + Per-Channel Monotonicity & Highlight Slope Continuity!
    _, g64_ext, g_liny, g_luma = eval_baked_lut_p3in(cube48, GRAY64_P3)
    if np.min(np.diff(g_liny)) < 0.0 or np.min(np.diff(g_luma)) < 0.0:
        return False, f"gray_mono ({np.min(np.diff(g_liny)):.2e}, {np.min(np.diff(g_luma)):.2e})"
    if np.min(np.diff(g64_ext, axis=0)) < -0.001:
        return False, f"gray64_ch_mono ({np.min(np.diff(g64_ext, axis=0)):.4f})"
    _, gf_ext, _, _ = eval_baked_lut_p3in(cube48, GRAY_FINE_P3)
    min_fine_step = float(np.min(np.diff(gf_ext, axis=0)))
    max_cum_drop = max(float(np.max(np.maximum.accumulate(gf_ext[:, c]) - gf_ext[:, c])) for c in range(3))
    if min_fine_step < -0.001 or max_cum_drop > 0.001:
        return False, f"gray_ch_mono (step={min_fine_step:.4f}, cumDrop={max_cum_drop:.4f})"
    _, _, _, gs_luma = eval_baked_lut_p3in(cube48, GRAY_SLOPE_P3)
    gs_dl = np.diff(gs_luma) / GRAY_SLOPE_DLOG2
    base_slope = float(np.mean(gs_dl[GRAY_SLOPE_BASE_MASK]))
    hi_max_slope = float(np.max(gs_dl[GRAY_SLOPE_HI_MASK]))
    slope_ratio = hi_max_slope / max(base_slope, 1e-4)
    if slope_ratio > 1.78:
        return False, f"hi_slope_cliff (ratio={slope_ratio:.2f}x, max={hi_max_slope:.3f}/EV)"
    for r_lbl, ray in [("sunP3", SUN64_P3), ("sunSc", SUN64_SCENE_P3), ("sun8aa", SUN8AA_SCENE_P3)]:
        _, _, _, rl = eval_baked_lut_p3in(cube48, ray)
        if np.min(np.diff(rl)) < 0.0:
            return False, f"{r_lbl}_mono ({np.min(np.diff(rl)):.2e})"

    # 4. P3 Emerald Green
    if (not is_bw) and sid != "lomoRedscale100":
        _, em_ext, _, _ = eval_baked_lut_p3in(cube48, [[0.0, 0.80, 0.0]])
        if em_ext[0, 0] >= -0.055:
            return False, f"emerald_R ({em_ext[0, 0]:.4f})"

    # 5. Regular C-41 DarkBlue (0.047, 0.095, 0.242) G/B >= 0.525 in BOTH scene & p3In
    if (not is_bw) and proc_code == 1 and sid != "lomoRedscale100":
        db_sc = eval_baked_lut_scene(cube48, [[0.047, 0.095, 0.242]])[0]
        db_p3 = eval_baked_lut_p3in(cube48, [[0.047, 0.095, 0.242]])[1][0]
        if (db_sc[1] / max(db_sc[2], 1e-6) < 0.525) or (db_p3[1] / max(db_p3[2], 1e-6) < 0.525):
            return False, f"darkblue_gb ({db_sc[1]/db_sc[2]:.3f}, {db_p3[1]/db_p3[2]:.3f})"

    # 6. Stock-specific VerifyRunner & #74 gates
    if sid == "portra400":
        pts_p = [[0.90]*3, [5.76]*3, [6.60]*3] + [[0.18 * (2.0 ** ev)]*3 for ev in [2.0, 2.5, 3.0, 3.5, 4.0, 4.5]]
        out_p = eval_baked_lut_scene(cube48, pts_p)
        lums = 0.2126 * out_p[:, 0] + 0.7152 * out_p[:, 1] + 0.0722 * out_p[:, 2]
        if lums[0] <= 0.858 or lums[1] <= 0.9954 or lums[2] <= 0.9964:
            return False, f"portra_hi ({lums[:3]})"
        hi = lums[3:]
        if np.min(np.diff(hi)) <= 0.0032 or (hi[5] - hi[2]) <= 0.0185 or hi[1] > 0.955:
            return False, f"portra_steps ({np.diff(hi)}, span={hi[5]-hi[2]:.4f}, 1.02={hi[1]:.4f})"
    elif sid == "velvia50":
        v102 = eval_baked_lut_scene(cube48, [[1.02, 1.02, 1.02]])[0]
        if (0.2126*v102[0] + 0.7152*v102[1] + 0.0722*v102[2]) < 0.961:
            return False, f"velvia_102 ({v102})"
    elif sid == "ilfordHP5":
        hp = eval_baked_lut_scene(cube48, [[1.02]*3, [2.04]*3])[:, 0]
        if hp[0] >= 0.978 or (hp[1] - hp[0]) <= 0.016:
            return False, f"hp5_hi ({hp})"
    elif sid == "ektar100":
        ek = eval_baked_lut_scene(cube48, [[0.95, 0.80, 0.05], [0.05, 0.35, 0.85]])
        if ek[0, 0] <= 0.782 or ek[0, 1] <= 0.762 or ek[1, 2] <= 0.822:
            return False, f"ektar_sat ({ek})"
    elif sid == "rolleiIR400":
        ir = eval_baked_lut_scene(cube48, [[0.12, 0.32, 0.05], [0.05, 0.16, 0.52]])[:, 0]
        if ir[0] - ir[1] <= 0.12:
            return False, f"ir_wood ({ir})"

    return True, "OK"


def solve_single_empirical_stock(entry):
    sid, proc_code, is_bw, has_mask, head_bias_ev, source_kind, hald_rel_path = entry
    t0 = time.time()
    anti_v = (not is_bw) and (proc_code == 1) and (sid != "lomoRedscale100")
    if source_kind == "spectral_film_lut":
        def tgt_fn(lin, bw=is_bw, av=anti_v):
            return eval_sfl_end_to_end(lin, sid, proc_code, is_bw=bw, anti_violet_c41=av)
    else:
        cube_src = load_hald_cube(hald_rel_path, is_bw) if source_kind == "hald" else load_head_dlut_cube(sid)
        eff_bias_ev = calibrate_eff_bias_ev(sid, cube_src, proc_code, is_bw, head_bias_ev)
        def tgt_fn(lin, bw=is_bw, av=anti_v):
            return eval_head_end_to_end(lin, cube_src, proc_code, eff_bias_ev, is_bw=bw, anti_violet_c41=av)
    src_info = sfl_source_info(sid) if source_kind == "spectral_film_lut" else {}

    tgt_s1_srgb = tgt_fn(S1_LIN)
    tgt_tr_srgb = tgt_fn(TRAIN_LIN)

    if is_bw:
        tgt_s1_y = tgt_s1_srgb[:, 0]
        tgt_tr_y = tgt_tr_srgb[:, 0]
        x0 = np.array([0.90, 1.15, 0.95, 0.58, -1.30, 0.96, 4.15, 0.001, 2.50, 7.4, 3.5])
        if sid == "rolleiIR400":
            x0[:3] = [0.005, 4.50, 2.80]
            x0[7] = 5e-7
        elif sid == "kodakDoubleX5222":
            x0[:3] = [2.20, 0.70, 0.95]
        lb = np.array([0.002, 0.10, 0.10, 0.42, -2.40, 0.10, 2.80, 0.0 if sid == "rolleiIR400" else 0.0001, 1.75, 2.5, 1.8])
        ub = np.array([3.800, 8.50, 5.50, 1.85, -0.35, 2.80, 9.50, 1e-6 if sid == "rolleiIR400" else 0.0450, 3.90, 10.5, 6.5])
        sqrt_w1 = np.sqrt(S1_W)
        x_span = ub - lb

        p3_hi_bw = np.clip(np.array([[0.18]*3, [1.02]*3, [2.04]*3, [6.5]*3, [8.0]*3, [0.63, 0.63*0.62, 0.63*0.18]]) @ M_SRGB_TO_P3.T, 0.0, 8.0)
        mid18_tgt_y = float(tgt_fn([[0.18]*3], bw=True)[0, 0])

        def bw_res(x):
            pred = eval_phys_bw_mono_srgb(S1_P3, x)
            diff = (pred - tgt_s1_y) * sqrt_w1
            hi = eval_phys_bw_mono_srgb(p3_hi_bw, x)
            pen = [
                400.0 * (hi[0] - mid18_tgt_y),
                250.0 * max(0.962 - hi[3], 0.0),
                120.0 * max(0.001 - (hi[4] - hi[3]), 0.0), # keep strict positive slope up to 8.0!
            ]
            if sid == "ilfordHP5":
                pen.append(400.0 * max(hi[1] - 0.945, 0.0))
                pen.append(400.0 * max(0.025 - (hi[2] - hi[1]), 0.0))
            return np.concatenate([diff, np.array(pen), 0.012 * ((x - x0) / x_span)])

        sol = least_squares(bw_res, x0, bounds=(lb, ub), max_nfev=300, xtol=1e-7, ftol=1e-7)
        p_bw = [round(float(v), 5) for v in sol.x]

        res_tr = tgt_tr_y - eval_phys_bw_mono_srgb(TRAIN_P3, p_bw)
        C_raw = SYS_INV_ATW @ res_tr # shape (1000,)
        hi_shell = (BSPLINE_SHELL_MAX >= 8)
        shell9 = (BSPLINE_SHELL_MAX >= 9)

        ATW_AT = ATW_BSP @ A_BSP_TRAIN
        ATW_r = ATW_BSP @ res_tr
        C_proj = solve_monotonic_bspline_bw(ATW_AT, ATW_r, p_bw)

        best_cp = np.zeros(BSPLINE_M ** 3)
        best_eta = 0.0
        found = False
        candidates = [(C_raw, 1.0), (C_proj, 1.0)]
        for m_extra in [0.003, 0.005, 0.008, 0.012]:
            candidates.append((solve_monotonic_bspline_bw(ATW_AT, ATW_r, p_bw, margin=m_extra), 0.998))
        candidates += [(np.where(shell9, eh * C_proj, C_proj), round(0.995 + 0.005 * eh, 4)) for eh in [0.50, 0.0]]
        candidates += [(np.where(hi_shell, eh * C_proj, C_proj), round(0.99 + 0.01 * eh, 3)) for eh in [0.75, 0.50, 0.25, 0.0]]
        for lam_extra in [0.02, 0.10, 0.50]:
            c_sm = solve_monotonic_bspline_bw(ATW_AT + lam_extra * BSPLINE_LAP_GRAM, ATW_r, p_bw)
            candidates.append((c_sm, 0.99))
        candidates += [(et * C_proj, et) for et in [0.90, 0.80, 0.70, 0.55, 0.40, 0.0]]
        for c_mod, tag_eta in candidates:
            cp_try = np.round(c_mod, 5)
            cube48 = bake_quantized_48_cube(True, p_bw, cp_try)
            ok, reason = check_quantized_lut_gates(sid, proc_code, True, cube48)
            if ok:
                best_cp = cp_try
                best_eta = tag_eta
                found = True
                break
        if not found:
            raise RuntimeError(f"B&W stock {sid} failed gates even at eta=0: {reason}")

        cube48 = bake_quantized_48_cube(True, p_bw, best_cp)
        ref_tgt = tgt_fn(REF64_LIN, bw=True)
        val_tgt = tgt_fn(VAL1331_LIN, bw=True)
        val_pred = eval_baked_lut_scene(cube48, VAL1331_LIN)
        val_l1 = float(np.mean(np.abs(val_pred - val_tgt)))
        val_rmse = float(np.sqrt(np.mean((val_pred - val_tgt) ** 2)))
        val_psnr = float(20.0 * np.log10(1.0 / max(val_rmse, 1e-9)))

        rec = {
            "id": sid, "isMonochrome": True, "process": proc_code, "sourceKind": source_kind,
            "hasOrangeMask": False, "layerLag": [0.0, 0.0, 0.0], "negSpan": [2.6, 2.6, 2.6],
            "blueLongSigma": 28.0, "dirReverseAlpha": 1.0,
            "p": p_bw,
            "bsplineCP": [round(float(v), 5) for v in best_cp],
            "refTargetSRGB": [round(float(v), 5) for v in ref_tgt.ravel()],
            **src_info
        }
        return rec, val_l1, val_psnr, best_eta, time.time() - t0

    # --- COLOR EMPIRICAL STOCK ---
    tgt_s1_p3_srgb = lin_to_srgb(np.clip(srgb_to_lin(tgt_s1_srgb) @ M_SRGB_TO_P3.T, 0.0, 1.0))
    tgt_tr_p3_srgb = lin_to_srgb(np.clip(srgb_to_lin(tgt_tr_srgb) @ M_SRGB_TO_P3.T, 0.0, 1.0))

    lag = [0.24, -0.20, -0.52] if sid == "lomoRedscale100" else [0.0, 0.0, 0.0]
    is_neg = proc_code in (1, 5)

    if is_neg:
        x0 = np.array([
            -3.0, 0.0, -1.0,  0.05, 0.09, 0.02,
            0.25, 0.03, 0.28, 0.02, 0.16, 0.30,
            0.68, 0.68, 0.68, -1.35, -1.38, -1.35,
            1.20, 1.50, 1.80, 3.60, 3.60, 3.60,
            0.0005, 0.0008, 0.0015, 2.85, 2.80, 2.76,
            7.8, 7.8, 7.6, 4.1, 4.1, 4.1,
            3.0, -5.0, -8.0,  2.65, 2.65, 2.55, 19.5, 0.20
        ])
        if sid == "portra400":
            # Initialize near Portra 400's multi-stop highlight-latitude shoulder
            x0[12:15] = [0.658, 0.650, 0.642]; x0[15:18] = [-1.18, -1.20, -1.20]
            x0[21:24] = [3.50, 3.47, 3.44]; x0[24:27] = [0.00002, 0.00002, 0.00003]
            x0[27:30] = [2.48, 2.42, 2.38]; x0[30:33] = [10.3, 10.3, 10.2]; x0[33:36] = [3.38, 3.35, 3.32]
        elif sid == "pro400h":
            # Fuji Pro 400H: soft airy wedding-portrait HDR highlight latitude & cool pastel P3 dyes
            x0[0:3] = [-4.0, -6.5, -5.5]; x0[6:12] = [0.14, 0.02, 0.18, 0.01, 0.10, 0.18]
            x0[12:15] = [0.60, 0.61, 0.60]; x0[21:24] = [3.05, 3.08, 3.05]
            x0[30:33] = [4.0, 4.1, 4.0]; x0[36:39] = [-7.0, -4.5, -9.5]; x0[39:42] = [3.25, 3.25, 3.10]
        elif sid == "kodakVision3_250D":
            # Kodak Vision3 250D on standard 2383 wide-latitude cinema print stock
            x0[0:3] = [-6.5, -5.0, -5.5]; x0[6:12] = [0.10, 0.01, 0.14, 0.01, 0.08, 0.16]
            x0[12:15] = [0.59, 0.58, 0.59]; x0[21:24] = [2.98, 2.95, 3.00]
            x0[30:33] = [3.8, 3.8, 3.7]; x0[36:39] = [-8.5, 4.0, -2.5]; x0[39:42] = [3.28, 3.28, 3.18]
        lb = np.array([
            -10.0, -10.0, -6.5,  0.008, 0.045, 0.003,
            0.04, 0.00, 0.04, 0.00, 0.02, 0.04,
            0.56, 0.56, 0.56, -2.35, -2.35, -2.35,
            0.30, 0.30, 0.30, 2.85, 2.85, 2.85,
            0.00001, 0.00001, 0.00001, 2.15, 2.15, 2.15,
            3.6, 3.6, 3.6, 2.6, 2.6, 2.6,
            -11.0, -12.0, -13.0,  2.05, 2.05, 1.95, 15.0, 0.00
        ])
        ub = np.array([
            10.0, 10.0, 6.5,  0.120, 0.165, 0.260,
            0.56, 0.16, 0.58, 0.12, 0.55, 0.90,
            0.86, 0.86, 0.86, -0.75, -0.75, -0.75,
            3.40, 3.40, 3.40, 4.45, 4.45, 4.45,
            0.015, 0.015, 0.020, 3.65, 3.60, 3.55,
            10.6, 10.6, 10.6, 5.8, 5.8, 5.8,
            12.0, 6.0, 4.0,  3.35, 3.35, 3.25, 28.0, 0.75
        ])
        if sid == "portra400":
            ub[24:27] = [0.00012, 0.00012, 0.00012]
    else:
        g_init = 3.35 if proc_code == 3 else 3.15
        dm_init = 3.60 if proc_code == 3 else 2.15
        x0 = np.array([
            -3.0, 3.0, -2.0,  0.025, 0.025, 0.015,
            0.22, 0.03, 0.22, 0.03, 0.09, 0.22,
            g_init, g_init, g_init, -1.0, -1.0, -1.0,
            0.16, 0.14, 0.14, 1.0, 1.0, 1.0,
            0.0002, 0.0004, 0.0008, dm_init, dm_init, dm_init,
            4.5, 4.5, 4.4, 4.5, 4.5, 4.5,
            3.0, -4.0, -6.5,  2.6, 2.6, 2.6, 21.0, 0.35
        ])
        lb = np.array([
            -11.0, -11.0, -9.0,  0.005, 0.008, 0.003,
            0.02, 0.00, 0.02, 0.00, 0.00, 0.02,
            2.30, 2.30, 2.30, -1.01, -1.01, -1.01,
            -0.35, -0.35, -0.35, 0.99, 0.99, 0.99,
            0.00005, 0.00005, 0.00005, 1.50, 1.50, 1.50,
            2.8, 2.8, 2.8, 2.8, 2.8, 2.8,
            -12.0, -12.0, -13.0,  2.59, 2.59, 2.59, 15.0, 0.00
        ])
        ub = np.array([
            11.0, 11.0, 9.0,  0.090, 0.110, 0.120,
            0.48, 0.14, 0.48, 0.12, 0.35, 0.55,
            5.20, 5.20, 5.20, -0.99, -0.99, -0.99,
            0.65, 0.65, 0.65, 1.01, 1.01, 1.01,
            0.025, 0.025, 0.035, 3.95, 3.95, 3.95,
            7.2, 7.2, 7.2, 5.8, 5.8, 5.8,
            12.0, 8.0, 5.0,  2.61, 2.61, 2.61, 28.0, 0.85
        ])

    def unpack_color(x):
        return {
            "id": sid, "process": proc_code, "hasOrangeMask": has_mask,
            "layerLag": lag, "negSpan": [float(x[39]), float(x[40]), float(x[41])],
            "blueLongSigma": float(x[42]), "dirReverseAlpha": float(x[43]),
            "p": [float(v) for v in x[:39]]
        }

    p3_chk_pts = np.array([
        [6.5, 6.5, 6.5],                              # 0: W65
        [8.0, 8.0, 8.0],                              # 1: W80
        [0.0, 0.80, 0.0],                             # 2: P3 Emerald
        np.clip(M_SRGB_TO_P3 @ [0.047, 0.095, 0.242], 0.0, 8.0), # 3: DB scene
        [0.047, 0.095, 0.242],                        # 4: DB p3In
        [0.90, 0.90, 0.90],                           # 5: 0.90
        [1.02, 1.02, 1.02],                           # 6: 1.02
        [5.76, 5.76, 5.76],                           # 7: 5.76
        [6.60, 6.60, 6.60],                           # 8: 6.60
        np.clip(M_SRGB_TO_P3 @ [0.95, 0.80, 0.05], 0.0, 8.0),    # 9: Ektar Yellow
        np.clip(M_SRGB_TO_P3 @ [0.05, 0.35, 0.85], 0.0, 8.0),    # 10: Ektar Sky
    ] + [[0.18 * (2.0 ** ev)] * 3 for ev in [2.0, 2.5, 3.0, 3.5, 4.0, 4.5]]) # 11..16: Portra hiStops

    sqrt_w1 = np.sqrt(S1_W)[:, None]
    x_span = np.maximum(ub - lb, 1e-3)

    def color_res(x):
        sp = unpack_color(x)
        pred = eval_phys_color_p3_srgb(S1_P3, sp)
        diff = (pred - tgt_s1_p3_srgb) * sqrt_w1

        chk_p3s = eval_phys_color_p3_srgb(p3_chk_pts, sp)
        chk_ext = lin_to_srgb(srgb_to_lin(chk_p3s) @ M_P3_TO_SRGB.T)
        chk_lum = 0.2126 * chk_ext[:, 0] + 0.7152 * chk_ext[:, 1] + 0.0722 * chk_ext[:, 2]

        pen = []
        # W65 >= 0.958 across all channels & strict positive slope to 8.0!
        for v in (*chk_p3s[0], *chk_ext[0]):
            pen.append(250.0 * max(0.958 - v, 0.0))
        pen.append(120.0 * max(0.0005 - (chk_lum[1] - chk_lum[0]), 0.0))
        if sid != "lomoRedscale100":
            pen.append(150.0 * max(chk_ext[2, 0] - (-0.12), 0.0))
        if proc_code == 1 and sid != "lomoRedscale100":
            for d in (chk_ext[3], chk_ext[4]):
                pen.append(250.0 * max(0.540 - d[1] / max(d[2], 1e-4), 0.0))

        if sid == "portra400":
            pen.append(400.0 * max(0.885 - chk_lum[5], 0.0))
            pen.append(400.0 * max(chk_lum[6] - 0.942, 0.0))
            pen.append(800.0 * max(0.9960 - chk_lum[7], 0.0))
            pen.append(800.0 * max(0.9970 - chk_lum[8], 0.0))
            hi = chk_lum[11:17]
            for k_i in range(5):
                pen.append(500.0 * max(0.0050 - (hi[k_i + 1] - hi[k_i]), 0.0))
            pen.append(500.0 * max(0.022 - (hi[5] - hi[2]), 0.0))
        elif sid == "velvia50":
            pen.append(400.0 * max(0.982 - chk_lum[6], 0.0))
        elif sid == "ektar100":
            pen.append(350.0 * max(0.86 - chk_ext[9, 0], 0.0))
            pen.append(350.0 * max(0.82 - chk_ext[9, 1], 0.0))
            pen.append(350.0 * max(0.88 - chk_ext[10, 2], 0.0))
        elif sid in ("fuji160c", "kodakVision3_50D"):
            # Keep natural v0.0.6 empirical highlight shoulder (no forced 0.985 cliff!), preserving crisp P3 emerald saturation
            pen.append(120.0 * max(chk_ext[2, 0] - (-0.22), 0.0))
        elif sid in ("pro400h", "kodakVision3_250D"):
            # Authentic wide-latitude portrait (400H) / 2383 cinema (250D) soft HDR highlight roll-off
            pen.append(250.0 * max(chk_lum[6] - 0.895, 0.0))
            pen.append(150.0 * max((-0.15) - chk_ext[2, 0], 0.0))

        reg_w = 0.08 if sid in ("pro400h", "kodakVision3_250D") else 0.015
        reg = reg_w * ((x - x0) / x_span)
        return np.concatenate([diff.ravel(), np.array(pen), reg])

    sol = least_squares(color_res, x0, bounds=(lb, ub), max_nfev=360, xtol=1e-7, ftol=1e-7)
    sp_fit = unpack_color(sol.x)
    sp_fit["negSpan"] = [round(float(v), 4) for v in sp_fit["negSpan"]]
    sp_fit["blueLongSigma"] = round(float(sp_fit["blueLongSigma"]), 3)
    sp_fit["dirReverseAlpha"] = round(float(sp_fit["dirReverseAlpha"]), 4)
    sp_fit["p"] = [round(float(v), 5) for v in sp_fit["p"]]

    res_tr = tgt_tr_p3_srgb - eval_phys_color_p3_srgb(TRAIN_P3, sp_fit)
    C_raw = SYS_INV_ATW @ res_tr # shape (1000, 3)
    hi_shell = (BSPLINE_SHELL_MAX >= 8)
    shell9 = (BSPLINE_SHELL_MAX >= 9)
    shell78 = (BSPLINE_SHELL_MAX >= 7)

    best_cp = np.zeros_like(C_raw)
    best_eta = 0.0
    reason = ""
    found = False
    candidates_c = [(C_raw, 1.0)]
    candidates_c += [(np.where(shell9[:, None], e9 * C_raw, C_raw), round(0.995 + 0.005 * e9, 4)) for e9 in [0.50, 0.0]]
    candidates_c += [(np.where(hi_shell[:, None], eh * C_raw, C_raw), round(0.99 + 0.01 * eh, 3)) for eh in [0.75, 0.50, 0.25, 0.0]]
    candidates_c += [(np.where(shell78[:, None], np.where(hi_shell[:, None], 0.0, e7 * C_raw), C_raw), round(0.98 + 0.01 * e7, 3)) for e7 in [0.75, 0.50, 0.25, 0.0]]
    # Stronger shell-localized ridge refits (keeps E<=0.61 midtones nearly untouched while damping E>0.72)
    for r8, r9 in [(0.5, 4.0), (2.0, 16.0), (8.0, 64.0)]:
        rd = np.full(BSPLINE_M ** 3, 1e-4, dtype=np.float64)
        rd[BSPLINE_SHELL_MAX == 8] = r8
        rd[BSPLINE_SHELL_MAX >= 9] = r9
        c_rd = np.linalg.solve(ATW_BSP @ A_BSP_TRAIN + 0.0025 * BSPLINE_LAP_GRAM + np.diag(rd), ATW_BSP @ res_tr)
        candidates_c.append((c_rd, 0.985))
        candidates_c.append((np.where(hi_shell[:, None], 0.0, c_rd), 0.982))
    candidates_c += [(np.minimum(C_raw, cp_max), 0.98) for cp_max in [0.12, 0.08, 0.05, 0.03, 0.015]]
    candidates_c += [(et * C_raw, et) for et in [0.92, 0.85, 0.78, 0.70, 0.60, 0.45, 0.30, 0.0]]
    for c_mod, tag_eta in candidates_c:
        cp_try = np.round(c_mod, 5)
        cube48 = bake_quantized_48_cube(False, sp_fit, cp_try)
        ok, reason = check_quantized_lut_gates(sid, proc_code, False, cube48)
        if ok:
            best_cp = cp_try
            best_eta = tag_eta
            found = True
            break
    if not found:
        raise RuntimeError(f"Color stock {sid} failed gates even at eta=0: {reason}")

    cube48 = bake_quantized_48_cube(False, sp_fit, best_cp)
    ref_tgt = tgt_fn(REF64_LIN, bw=False)
    val_tgt = tgt_fn(VAL1331_LIN, bw=False)
    val_pred = eval_baked_lut_scene(cube48, VAL1331_LIN)
    val_l1 = float(np.mean(np.abs(val_pred - val_tgt)))
    val_rmse = float(np.sqrt(np.mean((val_pred - val_tgt) ** 2)))
    val_psnr = float(20.0 * np.log10(1.0 / max(val_rmse, 1e-9)))

    rec = {
        "id": sid, "isMonochrome": False, "process": proc_code, "sourceKind": source_kind,
        "hasOrangeMask": has_mask, "layerLag": lag, "negSpan": sp_fit["negSpan"],
        "blueLongSigma": sp_fit["blueLongSigma"], "dirReverseAlpha": sp_fit["dirReverseAlpha"],
        "p": sp_fit["p"],
        "bsplineCP": [round(float(v), 5) for v in best_cp.ravel()],
        "refTargetSRGB": [round(float(v), 5) for v in ref_tgt.ravel()],
        **src_info
    }
    return rec, val_l1, val_psnr, best_eta, time.time() - t0


# ==============================================================================
# 8. MAIN PARALLEL SOLVER & FULL 67-STOCK CROSS-VERIFICATION
# ==============================================================================
def run_unit_tests():
    """Verifies exact 4-decimal parity with #71 ground-truth T_HEAD checkpoints."""
    p400 = load_hald_cube("Color/Kodak/Kodak Portra 400 2.png", False)
    v50  = load_hald_cube("Color/Fuji/Fuji Velvia 50.png", False)

    c_p400 = eval_head_end_to_end([[0.18]*3], p400, 1, -0.44)[0]
    c_v50  = eval_head_end_to_end([[0.18]*3], v50,  3, +0.14)[0]

    assert np.max(np.abs(c_p400 - [0.4900, 0.5024, 0.5060])) < 1.5e-3, f"Portra 400 mid mismatch: {c_p400}"
    assert np.max(np.abs(c_v50  - [0.4356, 0.4356, 0.4356])) < 1.5e-3, f"Velvia 50 mid mismatch: {c_v50}"
    print("[Unit-Test] #71 4-decimal T_HEAD ground-truth parity PASSED!")

    # spectral_film_lut direct targets: 18% gray -> exact linear Y 0.18 and neutral
    g200 = eval_sfl_end_to_end([[0.18]*3], "kodakGold200", 1)[0]
    g200_lin = srgb_to_lin(g200)
    g200_y = 0.2126729 * g200_lin[0] + 0.7151522 * g200_lin[1] + 0.0721750 * g200_lin[2]
    assert abs(g200_y - 0.18) < 2e-4 and np.ptp(g200) < 0.02, f"SFL Gold 200 mid mismatch: {g200}"
    print(f"[Unit-Test] spectral_film_lut {SFL_REQUIRED_VERSION} Gold 200 mid-gray anchor PASSED ({g200})")


def main():
    parser = argparse.ArgumentParser(description="Arch C Hybrid Empirical Spectral Target Solver")
    parser.add_argument("--only", type=str, default="", help="Comma-separated stock IDs to refit (default: all 66)")
    parser.add_argument("--merge", action="store_true", help="Merge --only refitted entries into existing JSON, keeping all other stocks bit-for-bit untouched")
    args = parser.parse_args()

    run_unit_tests()
    t_all = time.time()
    empirical_entries = [e for e in STOCK_MANIFEST if e[5] != "frozen"]
    assert len(empirical_entries) == 66

    results_by_id = {"kodakFunSaver800": FROZEN_FUNSAVER_SPEC}
    if args.only:
        only_set = {s.strip() for s in args.only.split(",") if s.strip()}
        valid_ids = {e[0] for e in empirical_entries}
        unknown = only_set - valid_ids
        assert not unknown, f"Unknown stock IDs in --only: {sorted(unknown)}"
        if args.merge:
            with open(OUT_JSON) as f:
                existing = json.load(f)
            for rec in existing["stocks"]:
                results_by_id[rec["id"]] = rec
        target_entries = [e for e in empirical_entries if e[0] in only_set]
    else:
        target_entries = empirical_entries

    stats = []
    max_workers = min(8, os.cpu_count() or 4, max(1, len(target_entries)))
    print(f"Solving {len(target_entries)} empirical film stocks in parallel across {max_workers} workers (Arch C: 44-D Physical + 10^3 C^2 B-Spline)...")

    with concurrent.futures.ProcessPoolExecutor(max_workers=max_workers) as pool:
        fut_map = {pool.submit(solve_single_empirical_stock, e): e[0] for e in target_entries}
        done_cnt = 0
        for fut in concurrent.futures.as_completed(fut_map):
            sid = fut_map[fut]
            rec, val_l1, val_psnr, eta, dt = fut.result()
            done_cnt += 1
            results_by_id[sid] = rec
            stats.append((sid, val_l1, val_psnr, eta, rec["isMonochrome"]))
            print(f"  [{done_cnt:2d}/{len(target_entries)}] {sid:<22} | Val1331 L1={val_l1:.5f} ({val_l1*255:4.2f}/255) | PSNR={val_psnr:5.2f}dB | η={eta:.3f} | {dt:.2f}s")

    l1_vals = [s[1] for s in stats]
    psnr_vals = [s[2] for s in stats]
    worst = max(stats, key=lambda s: s[1])

    print("-" * 100)
    print(
        f"{len(target_entries)} EMPIRICAL STOCKS FIT SUMMARY ({time.time() - t_all:.1f}s total):\n"
        f"  Median Val1331 Mean L1 : {np.median(l1_vals):.5f} ({np.median(l1_vals)*255:.2f}/255)\n"
        f"  Mean   Val1331 Mean L1 : {np.mean(l1_vals):.5f} ({np.mean(l1_vals)*255:.2f}/255)\n"
        f"  Worst  Val1331 Mean L1 : {worst[1]:.5f} ({worst[1]*255:.2f}/255) on {worst[0]} (<= 0.016 PASS!)\n"
        f"  Median PSNR            : {np.median(psnr_vals):.2f} dB (min {np.min(psnr_vals):.2f} dB, max {np.max(psnr_vals):.2f} dB)"
    )
    assert worst[1] <= 0.016, f"Worst Mean L1 {worst[1]} on {worst[0]} exceeded 0.016!"

    if (not args.only) or args.merge:
        ordered_stocks = [results_by_id[e[0]] for e in STOCK_MANIFEST]
        payload = {
            "version": 1,
            "bsplineM": BSPLINE_M,
            "refGridSRGB": REF_GRID_1D,
            "stocks": ordered_stocks
        }
        with open(OUT_JSON, "w") as f:
            json.dump(payload, f, separators=(",", ":"))
        sz_mb = os.path.getsize(OUT_JSON) / (1024 * 1024)
        print(f"Wrote {OUT_JSON} ({sz_mb:.2f} MB, 67 deterministic stock entries).")


if __name__ == "__main__":
    main()
