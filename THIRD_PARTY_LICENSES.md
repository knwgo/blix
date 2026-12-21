# Third-Party Licenses & Notices

While the **Blix** source code (Swift / Metal / scripts) is licensed under the **MIT License** (see [LICENSE](LICENSE)), the bundled film simulation LUT assets come from two open-source / open-content upstream sources as detailed below.

---

## 1. RawTherapee Film Simulation LUTs (46 `.dlut` files)

- **Origin**: Resampled to 48×48×48 16-bit binary `.dlut` format (with monochromatic luminance enforcement for Black-and-White stocks) from the **RawTherapee Film Simulation Collection (version 2015-09-20)**.
- **License**: **Creative Commons Attribution-ShareAlike 4.0 International (CC BY-SA 4.0)**
  https://creativecommons.org/licenses/by-sa/4.0/
- **Credits**:
  - Pat David
  - Pavlov Dmitry
  - Michael Ezra
- **Modifications**: Each selected Hald CLUT PNG was trilinearly resampled into a compact 48³ 16-bit `.dlut` table using `scripts/bake-dluts.swift` so that `Blix` has zero runtime dependency on external PNG archives. Under CC BY-SA 4.0, those 46 `.dlut` files (and any modified derivatives of them) remain licensed under **CC BY-SA 4.0**.

---

## 2. Spectral Film Simulation LUTs (20 `.dlut` files)

- **Origin**: Generated from official film & print-paper spectrophotometric datasheets via **[JanLohse/spectral_film_lut](https://github.com/JanLohse/spectral_film_lut)** (physical spectral dye & characteristic-curve simulation), inverted against Blix's process-aware H&D Filmic curve into 48×48×48 16-bit binary `.dlut` format.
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

## 3. LibRaw (0.22.3) — Dynamic Fallback RAW Decoder

- **Origin**: **[LibRaw/LibRaw](https://github.com/LibRaw/LibRaw)** (version `0.22.3`), built unmodified from upstream source via `scripts/build-libraw.sh` as a standalone dynamic library (`Contents/Frameworks/libraw_r.dylib`).
- **Usage**: Loaded dynamically at runtime (`dlopen`) via Blix's MIT-licensed C bridge (`Contents/Frameworks/libblix_libraw.dylib`) strictly as an automatic fallback when the host macOS version's `CIRAWFilter` does not support a camera body or RAW format. Users may independently rebuild and replace `Contents/Frameworks/libraw_r.dylib` with any binary-compatible LibRaw build.
- **License**: Dual-licensed under **GNU Lesser General Public License version 2.1 (LGPL 2.1)** or **Common Development and Distribution License version 1.0 (CDDL 1.0)** — Copyright © 2008–2025 LibRaw LLC (`info@libraw.org`). Full copies of `LICENSE.LGPL` and `LICENSE.CDDL` are bundled in `Blix.app/Contents/Resources/Licenses/LibRaw/`.

---

### Trademark Disclaimer

The trademarked names appearing in film stock titles (e.g., Kodak, Gold, UltraMax, Portra, Ektar, Vision3, Verita, Eastman, Double-X, Tri-X, Ektachrome, Fuji, Eterna, Natura, Velvia, Provia, Acros, Instax, Ilford, Agfa, Polaroid, Rollei, Lomography) are used strictly for informational purposes to indicate which classic film stock each LUT profile is designed to approximate. `Blix` is not affiliated with, sponsored by, or endorsed by any of those trademark owners.
