<div align="center">
  <img src="Sources/blix/Resources/AppIcon.png" width="112" height="112" alt="Blix icon" />
  <h1>Blix</h1>
  <p><a href="README.md">简体中文</a> ｜ <strong>English</strong></p>
  <p>A native macOS film darkroom for camera RAW photography — combining lightweight culling, film color &amp; optical developing, and analog-inspired JPEG printing.</p>
  <p>
    <code>macOS 14.0+ (Apple silicon &amp; Intel)</code> · <code>Native Swift &amp; Metal</code> · <code>70 Film Stocks</code> · <code>Open Source (MIT)</code>
  </p>
  <p>
    <a href="https://blixfilm.app"><strong>Official Website (blixfilm.app)</strong></a>
    &nbsp;｜&nbsp;
    <a href="https://github.com/knwgo/blix/releases/latest/download/Blix-macos-universal.dmg"><strong>Direct Download (.dmg)</strong></a>
    &nbsp;｜&nbsp;
    <a href="https://cnb.cool/kaynw/blix/-/releases/latest/download/Blix-macos-universal.dmg"><strong>China Mirror (CNB)</strong></a>
  </p>
  <br />
  <img src="docs/screenshots/blix.jpg" width="860" alt="Blix darkroom workspace" />
</div>

---

## Download & Install

### Option 1: Download `.dmg` Installer (Recommended)

1. Visit [**blixfilm.app**](https://blixfilm.app), or download the latest installer directly: [**Direct Download (GitHub .dmg)**](https://github.com/knwgo/blix/releases/latest/download/Blix-macos-universal.dmg) ｜ [**China Mirror (CNB .dmg)**](https://cnb.cool/kaynw/blix/-/releases/latest/download/Blix-macos-universal.dmg) (historical releases & SHA-256 checksums: [GitHub Releases](https://github.com/knwgo/blix/releases/latest) / [CNB Releases](https://cnb.cool/kaynw/blix/-/releases)).
2. Open `Blix-macos-universal.dmg` and drag `Blix` into the `Applications` folder on the right.

> [!IMPORTANT]
> **First-Time Launch on macOS**: Because Blix is free and open-source without paid Apple Developer notarization yet, macOS may say `"Blix is damaged and can’t be opened"` or `"Apple could not verify Blix"`. Double-click `首次打不开点我.html` inside the DMG (includes an English toggle and one-click copy), or open **Terminal**, paste the command below, and press **Return** to unlock and launch Blix automatically:
> ```bash
> xattr -cr /Applications/Blix.app && open /Applications/Blix.app
> ```

### Option 2: One-Line Terminal Install / Update (Auto-Unlock)

Open **Terminal**, paste the command below, and press **Return** to automatically download, install into `/Applications`, clear Gatekeeper quarantine, and launch Blix:

```bash
curl -fsSL https://blixfilm.app/install.sh | bash
```

*(China mirror script source: `curl -fsSL https://cnb.cool/kaynw/blix/-/git/raw/main/site/install.sh | bash`)*

---

## Highlights

### 5000K Light Table & Optical Loupe
Importing a RAW folder opens straight into a low-glare 5000K backlit Light Table. Every frame is mounted inside a perforated 35mm slide frame with brand-accurate edge numbering and quartz capture date, automatically rotating for portrait shots, with one-click backlight toggle and Developed / Original preview.

Both the Light Table and Darkroom canvas include a movable **`2× / 4× / 8×` circular Optical Loupe** (with trackpad pinch and scroll-wheel magnification) so you can inspect focus, halation, and silver halide grain without losing sight of the full frame.

<p align="center">
  <img src="docs/screenshots/light-table.jpg" width="820" alt="5000K 35mm Light Table with Optical Loupe" />
</p>

---

### 70 Built-In Film Stocks & Darkroom Optics
Built for camera RAW files (`NEF`, `ARW`, `CR2/CR3`, `RAF`, `DNG`, `ORF`, `RW2`, `RWL`, `3FR/FFF`, etc. — uses macOS native RAW decoding first and seamlessly falls back to bundled **LibRaw 0.22** for newer camera bodies not yet supported by older macOS versions), crafted around authentic analog color and optics:
- **70 Curated Film Stocks**: Includes 3 neutral-gray-axis Blix standard stocks (`Neutral 100` / `Print 200` / `Slide 50`) alongside 67 disposable (`Kodak FunSaver 800`), color negative, motion-picture cinema (`Vision3 50D / 250D / 500T`, `Verita 200D`, `Eastman 5247 II`, `Double-X 5222`, `Fuji Eterna 500T`, etc.), slide, instant, and monochrome stocks across Kodak, Fuji, Ilford, Agfa, Polaroid, Rollei, and Lomography, with favorites filtering and adjustable film strength.
- **Film Atmosphere**: Built-in **Black Mist** optical veil, **Film Fade** shadow toe lift, and **Highlight Halation** (Red Glow / Soft Bloom / automatic B&W Silver).
- **Darkroom Developing & Lens Character**: CMY Dichroic Color Head & Temp/Tint modes, Exposure, Contrast, detail-preserving HDR Highlights & Shadows recovery, Shadow Lift, RGB Tone Curves, Split Toning, Field Curvature (Meniscus Lens Aberration), Lens Vignette, and Silver Diffusion, plus a real-time gamut-aware histogram with shadow/highlight clipping overlays (click corner indicators or press `J`).

<p align="center">
  <img src="docs/screenshots/darkroom-optics.jpg" width="820" alt="Film stocks and darkroom optics OFF vs. ON comparison: Halation, Black Mist, and Film Fade" /><br />
  <sub>Nikon Z7 II RAW · OFF vs. ON — Halation (Kodak Vision3 500T) · Black Mist (Kodak Portra 400) · Film Fade (Blix Print 200)</sub>
</p>

---

### Physical Silver Halide Grain
Discrete crystal-cluster grain across 5 ISO tiers (`100 / 200 / 400 / 800 / 1600`, automatically adapting to color or monochrome emulsions) — matched automatically to each selected film stock, with a primary intensity slider plus collapsible fine-tuning for size, roughness, and color grain (stationary spectral morphing with zero pattern zoom), alongside four independently toggleable physical simulations in Settings: multi-layer RGB color dye clouds, natural tone-density grain distribution, optical micro-softening (MTF), and shadow-lift grain boost.

<p align="center">
  <img src="docs/screenshots/grain-showcase.jpg" width="820" alt="3× detail comparison of physical silver halide grain across Highlights, Midtones, Shadows, and Deep Shadows" /><br />
  <sub>Nikon Z7 II RAW · Kodak Gold 200 · Classic 400 Silver Halide Grain · 3× OFF vs. GRAIN across Highlights, Midtones, Shadows &amp; Deep Shadows</sub>
</p>

---

### Silver Diffusion (Three-Stage Coupled Emulsion & Paper Optics)
Built to replace digital Clarity and Gaussian blur on high-megapixel OLPF-less CMOS sensors — dissolving clinical 1-pixel digital edges that slice straight through film grain while preserving crisp macroscopic focus, anchored to 35mm frame scale identically from preview to 45MP export:
- **Linear Emulsion Spread (Frieser PSF)**: Models direct-core and exponential Mie turbidity in linear irradiance so snow and specular highlights gently bloom into adjacent dark crevices with zero halo ringing or solarization;
- **Stochastic Grain-Edge Coalescence**: Phase-locked to the stationary silver-halide lattice, stochastically breaking sharp hairs and contours into multi-pixel dye clouds so grain no longer floats above the image;
- **Enlarger Facet Softening & Paper Dot Gain**: Softens polygonal crystal facets and applies Yule-Nielsen reflective paper scatter, aligning grain and image resolution; all 70 film stocks carry datasheet-calibrated defaults (`0%` on Blix Neutral, `6%–44%` across classic emulsions).

<p align="center">
  <img src="docs/screenshots/silver-diffusion.jpg" width="820" alt="Silver Diffusion OFF vs ON comparison: Grain-Edge Coalescence, Frieser Emulsion Spread, and Classic Emulsion Acutance" /><br />
  <sub>Nikon Z7 II 45MP RAW · OFF (0%) vs. Silver Diffusion (25%) — Fuji Superia 1600 · Fuji Eterna Vivid 500T · Kodak Vericolor III 160</sub>
</p>

---

### Analog Lab Print & Physical Developing Tray
An optional, unrepeatable export mode with no live preview. On export, each print randomly combines physical light leaks, microscopic dust, organic fibers, uneven development, and transport scratches, stamping its unique edition number and print notes directly into EXIF.

Powered by a real-time 60fps Metal optical-density shader, your finished print slowly emerges in a physical darkroom tray (~38–45s) following the chemistry of the selected film stock across five distinct processes:
- **B&W Silver Gelatin**: Under a deep ruby safelight, the deepest shadows break through the induction period first out of blank fiber paper, followed by stop/fix and a 5000K viewing lamp;
- **C-41 / RA-4 Color Darkroom**: Staggered C/M/Y dye couplers emerge alongside an unbleached metallic silver veil that visibly clears during Bleach-Fix before the 5000K viewing lamp turns on;
- **ECN-2 Cinema Lab**: Tailored for motion-picture color negatives — opens with an alkaline pre-bath dissolving the matte carbon Remjet backing into the warm amber emulsion base, followed by CD-3 color development, Bleach-Fix, and a 5000K cinema light, with rare outer-edge Remjet residue and cinema gate transport scratches during Analog Lab Print;
- **E-6 Slide Reversal**: True inverted B&W negative first development, followed by a warm chemical reversal exposure sweep, positive color dye emergence, and a 5000K backlit light table;
- **Instant Diffusion**: Roller-spread teal-grey opacifier paste slowly clears as dyes diffuse in staggered order into a classic instant print frame.

Paired with subtle procedural mechanical audio (bath agitation, viewing lamp switch, film advance, edition stamp) and trackpad haptics — all independently toggleable in Settings alongside the developing tray animation itself. Aborting mid-development leaves zero files written to your export folder.

<p align="center">
  <img src="docs/screenshots/developing-tray.gif" width="540" alt="C-41 physical darkroom developing tray reveal (sped up)" /><br />
  <sub>C-41 Color Darkroom Tray Reveal (~5× sped up · full physical cycle ~42s · Edition #0216)</sub>
</p>

<p align="center">
  <img src="docs/screenshots/sample-print.jpg" width="820" alt="Blix sample print Edition #0077" /><br />
  <sub>Sample Print · Nikon Z7 II RAW · Kodak Portra 800 · Edition #0077 (Door Seal Leak + Dust)</sub>
</p>

---

### Lightweight Culling & Export
- **One Folder, One Roll**: Designed for real shoots like a trip or street walk — drop in a folder to start a working roll that remembers your culling and edits, then remove it once archived, without maintaining a large catalog library.
- **Fast Culling with a Safety Net**: Filter by Picks, Stars, and `Untagged / Ready to Print / Printed` status. Before clearing rejects, review them in a thumbnail sheet and rescue any keeper in one click — confirmed rejects go strictly to the macOS Trash, never permanently deleted.
- **Framing & Social-Ready Export**: Classic & custom aspect-ratio crops (press Return to apply, Esc to cancel), 90° rotation, 3×3 straighten grid, and live developed filmstrip thumbnails. Export your full-resolution master archive with default folder, filename conflict rules, and quality-first MB size limits, and optionally save a companion copy (`_4k` / `_2048px` / `_1200px`) alongside it — sized for crisp social media sharing without heavy platform re-compression.

---

## Tech Stack & Build from Source

Built natively for macOS 14.0+ (Apple silicon & Intel Universal) with **Swift**, **SwiftUI**, **Metal**, and **Core Image**, plus a dynamically loaded **LibRaw 0.22** fallback library (built automatically using Apple Command Line Tools — no Homebrew required).

```bash
git clone https://github.com/knwgo/blix.git
cd blix
./scripts/build-app.sh
open Blix.app
```

---

## License & Credits

- **Source Code**: [MIT License](LICENSE) (all Swift / Metal / C++ application source code)
- **Bundled Film Profiles (70 16-bit Display P3 HDR profiles)**: 46 empirical-calibrated `.dlut` data files inverse-fitted from unclipped midtone measurements of the **RawTherapee Film Simulation Collection (2015-09-20)** are licensed under **CC BY-SA 4.0** (Pat David, Pavlov Dmitry, Michael Ezra); 20 datasheet-calibrated spectral `.dlut` files derived via **[spectral_film_lut](https://github.com/JanLohse/spectral_film_lut)** are licensed under the **MIT License** (Copyright © 2026 Jan Lohse); and 4 original Blix presets (`Kodak FunSaver 800` + 3 procedural `Blix` neutral reference stocks) are licensed under the **MIT License**. See [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) for full license boundaries, notices, and trademark disclaimer.
- **Fallback RAW Decoder**: Dynamically loads unmodified **[LibRaw](https://github.com/LibRaw/LibRaw)** (`0.22.3`, **LGPL 2.1 / CDDL 1.0**, Copyright © 2008–2025 LibRaw LLC) from `Contents/Frameworks/libraw_r.dylib`. See [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
