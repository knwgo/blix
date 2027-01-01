# Third-Party Licenses & Notices

While all **Blix** application source code (Swift / Metal / C++ bridge / scripts) and **4 original Blix film presets** (`kodakFunSaver800.dlut` + 3 procedural neutral reference stocks `blixNeutral100`, `blixPrint200`, `blixSlide50` in `BuiltinFilmLUTs.swift`) are licensed under the **MIT License** (see [LICENSE](LICENSE)), the remaining **66 empirical-calibrated `.dlut` film simulation profiles** in `Sources/BlixCore/Resources/FilmLUTs/` combine Blix's 31-band physical spectral & H&D HDR engine with measured reference targets from two open upstream collections, alongside a dynamically loaded fallback RAW library, as detailed below.

---

## 1. RawTherapee-Calibrated Film Simulation LUTs (46 `.dlut` files)

- **Origin**: Empirical unclipped midtone color measurements from the **RawTherapee Film Simulation Collection (version 2015-09-20)**, inverse-fitted to Blix's 31-band (400–700nm) physical spectral sensitometry, H&D highlight shoulder, and $C^2$ smooth residual model to generate `48×48×48` 16-bit Display P3 HDR (`flags=1`, `[0, 8.0]`) `.dlut` tables (with strict Rec.709 monochromatic luminance enforcement for Black-and-White stocks).
- **License**: **Creative Commons Attribution-ShareAlike 4.0 International (CC BY-SA 4.0)**
  https://creativecommons.org/licenses/by-sa/4.0/
- **Credits**:
  - Pat David
  - Pavlov Dmitry
  - Michael Ezra
- **Modifications**: Each selected Hald CLUT PNG's unclipped midtone color response was fitted via `scripts/fit-empirical-targets.py` and baked via `scripts/bake-spectral-dluts.swift` into a smooth 16-bit Display P3 HDR `48×48×48` (`flags=1`) `.dlut` table with physical H&D highlight roll-off and wide-gamut dye extrapolation, so that `Blix` has zero runtime dependency on external PNG archives. Under CC BY-SA 4.0, those 46 `.dlut` data files (and any modified derivatives of them) remain licensed under **CC BY-SA 4.0**; ShareAlike applies strictly to those 46 `.dlut` data files themselves and does not affect Blix's MIT-licensed application source code or MIT-licensed film profiles.

---

## 2. Datasheet Spectral-Calibrated Film Simulation LUTs (20 `.dlut` files)

- **Origin**: Calibrated from official film & print-paper spectrophotometric datasheets via **[JanLohse/spectral_film_lut](https://github.com/JanLohse/spectral_film_lut)** (physical spectral dye & characteristic-curve simulation), inverse-fitted to Blix's 31-band physical spectral, H&D highlight shoulder, and $C^2$ smooth residual model and upgraded into `48×48×48` 16-bit Display P3 HDR (`flags=1`, `[0, 8.0]`) `.dlut` format.
- **Generation (reproducible)**: `scripts/fit-empirical-targets.py` evaluates `spectral_film_lut` `0.20.1` (commit `dd6b3ff`) directly on scene-linear input with the upstream GUI defaults (dye inhibition 0.5, color masking 0.5, APD intermediate with Vision3 250D reference, white clip off) and Rec.709 / sRGB output, 18% gray anchored to linear 0.18. Print materials: C-41 stocks → Kodak Portra Endura Paper; Kodak ECN-2 stocks → Kodak Vision 2383; Fuji Eterna 500T / Eterna Vivid 500T → Fuji Eterna-CP 3513DI; Kodak Double-X 5222 → Kodak 2302; Ektachrome 100D & Instax → direct projection.
- **Included `.dlut` files**:
  - `kodakGold200.dlut`, `kodakUltramax400.dlut`, `kodakAerocolor125.dlut`, `kodakVericolor160.dlut`, `kodakEktachromeE100.dlut`
  - `kodakVision3_50D.dlut`, `kodakVision3_250D.dlut`, `kodakVision3_500T.dlut`, `kodakVerita200D.dlut`, `kodakEastman5247.dlut`, `kodakEXR200T.dlut`, `kodakVision320T.dlut`, `kodakDoubleX5222.dlut`
  - `fujiC200.dlut`, `fujiNatura1600.dlut`, `fujiPro160S.dlut`, `fujiEterna500T.dlut`, `fujiEternaVivid500T.dlut`, `fujiInstaxColor.dlut`
  - `agfaVista100.dlut`
- **License**: **MIT License**
  Copyright (c) 2026 Jan Lohse

  Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

  The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

---

## 3. Blix Original Film Profiles (4 presets)

- **Included profiles**: `kodakFunSaver800.dlut` (in `Sources/BlixCore/Resources/FilmLUTs/`) and the 3 procedural neutral reference stocks `blixNeutral100`, `blixPrint200`, and `blixSlide50` (in `Sources/BlixCore/Color/BuiltinFilmLUTs.swift`).
- **License**: Original clean-room physical sensitometric profiles distributed under the repository's **MIT License** (`Copyright (c) 2026 knwgo`; see [LICENSE](LICENSE)).

---

## 4. LibRaw (0.22.3) — Dynamic Fallback RAW Decoder

- **Origin**: **[LibRaw/LibRaw](https://github.com/LibRaw/LibRaw)** (version `0.22.3`), built unmodified from upstream source via `scripts/build-libraw.sh` as a standalone dynamic library (`Contents/Frameworks/libraw_r.dylib`).
- **Usage**: Loaded dynamically at runtime (`dlopen`) via Blix's MIT-licensed C bridge (`Contents/Frameworks/libblix_libraw.dylib`) strictly as an automatic fallback when the host macOS version's `CIRAWFilter` does not support a camera body or RAW format. Users may independently rebuild and replace `Contents/Frameworks/libraw_r.dylib` with any binary-compatible LibRaw build.
- **License**: Dual-licensed under **GNU Lesser General Public License version 2.1 (LGPL 2.1)** or **Common Development and Distribution License version 1.0 (CDDL 1.0)** — Copyright © 2008–2025 LibRaw LLC (`info@libraw.org`). Full copies of `LICENSE.LGPL` and `LICENSE.CDDL` are bundled in `Blix.app/Contents/Resources/Licenses/LibRaw/`.

---

### Trademark Disclaimer

The trademarked names appearing in film stock titles (e.g., Kodak, FunSaver, Gold, UltraMax, Portra, Ektar, Aerocolor, Vericolor, Vision3, Verita, Eastman, EXR, Double-X, Tri-X, T-Max, Ektachrome, Elite Chrome, Kodachrome, Fuji, Fujifilm, Superia, Reala, Natura, Eterna, Velvia, Provia, Astia, Sensia, Acros, Neopan, Instax, Ilford, HP5, FP4, Delta, Pan F, Agfa, Vista, Precisa, Ultra, APX, Polaroid, Rollei, Retro, Lomography, X-Pro, Redscale) are used strictly for informational purposes to indicate which classic film stock each LUT profile is designed to approximate. `Blix` is not affiliated with, sponsored by, or endorsed by any of those trademark owners.
