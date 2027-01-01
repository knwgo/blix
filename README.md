<div align="center">
  <img src="Sources/blix/Resources/AppIcon.png" width="112" height="112" alt="Blix icon" />
  <h1>Blix</h1>
  <p><strong>简体中文</strong> ｜ <a href="README_EN.md">English</a></p>
  <p>原生 macOS 胶片暗房应用——专为相机 RAW 原片打造的选片、胶片调色与暗房冲印体验。</p>
  <p>
    <code>macOS 14.0+ (Apple 芯片 &amp; Intel)</code> · <code>Swift &amp; Metal 原生</code> · <code>70 款内置胶片</code> · <code>免费开源 MIT</code>
  </p>
  <p>
    <a href="https://blixfilm.app"><strong>官方网站（blixfilm.app）</strong></a>
    &nbsp;｜&nbsp;
    <a href="https://cnb.cool/kaynw/blix/-/releases/latest/download/Blix-macos-universal.dmg"><strong>国内高速直链下载（.dmg）</strong></a>
    &nbsp;｜&nbsp;
    <a href="https://github.com/knwgo/blix/releases/latest"><strong>GitHub Releases</strong></a>
  </p>
  <br />
  <img src="docs/screenshots/blix.jpg" width="860" alt="Blix 暗房主界面" />
</div>

---

## 下载与安装

### 方式一：安装包下载（推荐）

1. 前往官网 [**blixfilm.app**](https://blixfilm.app)，或直接点击下载最新安装包：[**国内高速直链（CNB .dmg）**](https://cnb.cool/kaynw/blix/-/releases/latest/download/Blix-macos-universal.dmg) ｜ [**海外直链（GitHub .dmg）**](https://github.com/knwgo/blix/releases/latest/download/Blix-macos-universal.dmg)（历史版本与校验码见 [CNB Releases](https://cnb.cool/kaynw/blix/-/releases) / [GitHub Releases](https://github.com/knwgo/blix/releases/latest)）。
2. 双击打开 `Blix-macos-universal.dmg`，将 `Blix` 拖入右侧「Applications（应用程序）」文件夹。

> [!IMPORTANT]
> **首次打开必看**：应用免费开源、暂未购买 Apple 开发者公证，首次打开时 macOS 可能会提示<strong>「已损坏，无法打开」</strong>或<strong>「无法验证开发者」</strong>。可双击安装包内的 `首次打不开点我.html` 查看指引并一键复制修复命令，或打开系统自带的<strong>「终端（Terminal）」</strong>，复制粘贴下面这行命令并按回车，即可自动解除限制并启动 Blix：
> ```bash
> xattr -cr /Applications/Blix.app && open /Applications/Blix.app
> ```

### 方式二：终端一行命令自动安装 / 更新（免手动解压与解锁）

打开系统「终端（Terminal）」，复制粘贴以下任一命令回车，自动从国内高速源下载安装至「应用程序」并直接启动：

```bash
curl -fsSL https://blixfilm.app/install.sh | bash
```

*(纯国内备用脚本源：`curl -fsSL https://cnb.cool/kaynw/blix/-/git/raw/main/site/install.sh | bash`)*

---

## 产品特色

### 5000K 观片台与光学观片镜
导入相机 RAW 文件夹后，默认进入低眩光 5000K 背光观片台。每张底片以带透光齿孔、胶片品牌边码与拍摄日期的单帧 35mm 反转片呈现，竖构图自动旋转为竖向底片；支持随时开关灯箱背光、一键对照暗房成片与原片。

在观片台与暗房画布中均可呼出 **`2× / 4× / 8×` 圆形光学观片镜**（支持触控板双指捏合与鼠标滚轮切换倍率），在不丢失整张构图全貌的前提下，随光标实时检视合焦锐度、高光光晕与银盐颗粒。

<p align="center">
  <img src="docs/screenshots/light-table.jpg" width="820" alt="5000K 反转片观片台与光学观片镜" />
</p>

---

### 70 款内置胶片与暗房光学
面向主流相机 RAW 格式（NEF、ARW、CR2/CR3、RAF、DNG、ORF、RW2、RWL、3FR/FFF 等；默认使用 macOS 原生 RAW 解码，遇到旧版系统暂不支持的新机身 RAW 时自动无缝切换内置 **LibRaw 0.22** 线性解码引擎兜底），围绕真实的胶片色彩与光学质感打造：
- **70 款内置胶片风格**：包含 3 款保留原始色彩、仅赋予胶片高光滚降与减色法密度的 Blix 中性标准卷（`Neutral 100` / `Print 200` / `Slide 50`），以及 Kodak、Fuji、Ilford、Agfa、Polaroid、Rollei、Lomography 七个品牌共 67 款经典一次性胶卷（`Kodak FunSaver 800`）、静态负片、电影胶片（`Vision3 50D / 250D / 500T`、`Verita 200D`、`Eastman 5247 II`、`Double-X 5222`、`Fuji Eterna 500T` 等）、反转片、一次成像与纯银盐黑白卷，支持收藏筛选与胶片浓度调节。
- **胶片氛围**：内置**黑柔氛围**柔光晕染、**胶片灰雾**柔和抬升暗部，以及**高光光晕**（红橙光晕 / 原色柔光 / 黑白银盐自动适配）。
- **暗房显影与镜头质感**：提供暗房 CMY 滤色头与色温/色调双模式、曝光、对比度、保留局部细节的 HDR 高光与阴影恢复、暗部通透、RGB 影调曲线、高光暗部染色、镜头曲球差、光学暗角与银盐浸润，并配备实时直方图与死黑/死白画布提示（按 `J` 键或点击直方图顶角开关）。

<p align="center">
  <img src="docs/screenshots/darkroom-optics.jpg" width="820" alt="胶片乳剂与暗房光学实机对照：高光光晕、黑柔氛围与胶片灰雾" /><br />
  <sub>Nikon Z7 II RAW 实机显影对照 · 高光光晕（Kodak Vision3 500T）/ 黑柔氛围（Kodak Portra 400）/ 胶片灰雾（Blix Print 200）</sub>
</p>

---

### 多维物理胶片颗粒
基于离散银盐晶粒结构与 5 档感光度分级（`ISO 100 / 200 / 400 / 800 / 1600`，自动随彩色与黑白胶卷匹配乳剂特性），随所选胶卷自动匹配对应颗粒质感，主滑块掌控强度并可按需展开微调尺寸、离散与彩噪（调节颗粒尺寸时原地平滑形变，不放大缩放画面）；并在偏好设置中开放四项独立的物理仿真控制——红绿蓝分层彩色颗粒、亮暗部真实颗粒分布、胶片光学微柔化（MTF），以及提亮暗部增强颗粒。

<p align="center">
  <img src="docs/screenshots/grain-showcase.jpg" width="820" alt="物理银盐颗粒在亮部高光、平滑中灰、冷调阴影与静谧暗部下的 3× 细节对比" /><br />
  <sub>Nikon Z7 II RAW · Kodak Gold 200 · Classic 400 银盐颗粒 · 亮部高光 / 平滑中灰 / 冷调阴影 / 静谧暗部 3× 局部对比</sub>
</p>

---

### 银盐浸润（三段耦合乳剂与相纸光学）
取代传统数码「清晰度」与高斯模糊，专为消解高像素无低通 CMOS 传感器的干涩 1 像素锐边与「颗粒浮于画面之上」的分离感而设计。单枚无级滑块驱动三段物理耦合管线，并按 35mm 画幅尺度锚定（从预览到 45MP 导出完全一致）：
- **乳剂线性光学漫射（Frieser PSF）**：在线性光强空间模拟银盐乳剂直射核心与米氏散射拖尾，让雪面、瓷釉等高光柔和漫入邻近暗缝，全程零白边光晕与反相断层；
- **银盐晶粒咬边融合**：与静止银盐晶格锁相联动，将生硬的数码细毛与轮廓随机打散为多像素染料云，让边缘与银盐颗粒真正融为一体；
- **晶粒柔化与相纸漫反射**：柔化晶粒多边形硬角，并以 Yule-Nielsen 反射相纸模型还原暗部染料在纸基纤维中的微漫射；全部 70 款胶片均按官方技术手册的工艺层级、ISO 与晶体形态预设独立默认值（Blix 中性卷 `0%`，经典乳剂 `6%–44%`）。

<p align="center">
  <img src="docs/screenshots/silver-diffusion.jpg" width="820" alt="银盐浸润前后对比：晶粒咬边融合、乳剂线性漫射与零光晕经典锐度" /><br />
  <sub>Nikon Z7 II 45MP RAW 实机局部对照 · 关闭 (0%) 与银盐浸润 (25%) · Fuji Superia 1600 / Fuji Eterna Vivid 500T / Kodak Vericolor III 160</sub>
</p>

---

### 模拟真实冲印与物理暗房显影盘
导出时可开启<strong>「模拟真实冲印」</strong>——无实时预览，且每一次冲印都不可复刻。导出瞬间会随机结合物理漏光、微尘、微纤维、显影不均与过片划痕，并为每张成片写入专属冲印编号与 EXIF 记录。

依托实时 Metal 光学密度着色器，每张成片都会在约 40–45 秒的暗房显影盘中按真实物理化学规律缓缓析出，并根据所用胶片自动匹配五套独立工艺：
- **B&W 银盐放相**：深红安全灯下，最深暗部先从空白纤维相纸中如银盐墨迹般渗出，经停显定影后点亮 5000K 审片灯；
- **C-41 彩色暗房**：三层偶合染料错峰发色并伴随未漂白金属银雾，进入漂白除银（Bleach-Fix）后画面逐渐通透鲜活；
- **ECN-2 电影暗房**：专为彩色电影卷打造，先经碱性预浴溶洗哑黑防光晕碳层（Remjet）露出琥珀电影乳剂基底，再经 CD-3 显影与漂白定影点亮 5000K 电影审片灯；模拟冲印还偶发边缘碳粉残迹与精密电影片门过片划痕；
- **E-6 反转冲印**：先经首次显影析出反相黑白负像，再由柔和暖光完成化学反转曝光，最终点亮底部 5000K 观片灯箱背光；
- **Instant 一次成像**：滚轴自下而上推开标志性的青灰乳浊药膜，在安静的化学扩散中由朦胧冷青缓慢透出完整色彩。

整个过程配合克制的暗房液面微荡、审片灯开关、过片棘轮等程序化机械微音效与触控板触觉反馈（均可在偏好设置中独立开关）；未定影前中止冲印不会在目标目录生成新文件。

<p align="center">
  <img src="docs/screenshots/developing-tray.gif" width="540" alt="C-41 彩色暗房物理显影盘实录（加速展示）" /><br />
  <sub>C-41 彩色暗房显影实录（约 5× 加速展示 · 真实暗房完整过程约 42 秒 · Edition #0216）</sub>
</p>

<p align="center">
  <img src="docs/screenshots/sample-print.jpg" width="820" alt="Blix 冲印样片 Edition #0077" /><br />
  <sub>冲印样片 · Nikon Z7 II RAW · Kodak Portra 800 · Edition #0077（后盖密封条漏光 · 微尘）</sub>
</p>

---

### 轻量选片与导出
- **按次建卷，用完即走**：专为旅行、扫街、单次外拍这类实际场景设计——拖入一个照片文件夹就是一卷批次，自动记住选片和调色进度；归档后随时移出工作台，不建大型图库，保持轻量无负担。
- **顺手选片，误删兜底**：支持精选、星级以及「未标记 / 待冲印 / 已冲印」筛选；批量清理废片前会弹出缩略图复核，误标的片子可以随时捞回，确认后也只移入 macOS 废纸篓，不直接永久删除。
- **构图与社交分享导出**：内置经典与自定义画幅裁剪（支持按回车确认、Esc 取消）、90° 旋转与水平校准九宫格；暗房底片条缩略图随调色实时同步更新；导出全尺寸成片存档的同时，支持默认目录、同名策略与画质优先体积上限（MB），并可开启「同时附带导出」一份适合社交媒体高清分享的小尺寸副本（`_4k` / `_2048px` / `_1200px`），避免发图时被平台二次压糊。

---

## 技术栈与从源码构建

使用 **Swift**、**SwiftUI**、**Metal** 与 **Core Image** 原生构建（搭配按需动态加载的 **LibRaw 0.22** 新机身 RAW 兜底库，构建时由 Apple Command Line Tools 自动编译，无需 Homebrew），支持 macOS 14.0+（Apple 芯片与 Intel 通用二进制）。

```bash
git clone https://cnb.cool/kaynw/blix.git
# 或 GitHub：git clone https://github.com/knwgo/blix.git
cd blix
./scripts/build-app.sh
open Blix.app
```

---

## 开源协议与致谢

- **软件源码**：[MIT License](LICENSE)（全部 Swift / Metal / C++ 应用程序源码）
- **内置胶片风格数据（70 款 16-bit Display P3 HDR 配置）**：46 款基于 **RawTherapee Film Simulation Collection (2015-09-20)** 未截断中间调实测色彩反向拟合升级的 `.dlut` 数据文件采用 **CC BY-SA 4.0** 授权（署名 Pat David, Pavlov Dmitry, Michael Ezra）；20 款基于实测光谱 Datasheet 标定升级的 `.dlut` 源自 **[spectral_film_lut](https://github.com/JanLohse/spectral_film_lut)**（**MIT License**，Copyright © 2026 Jan Lohse）；4 款 Blix 原创预设（`Kodak FunSaver 800` + 3 款 `Blix` 中性基准卷）采用 **MIT License** 开源。完整授权边界与商标说明见 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)。
- **新机身 RAW 兜底解码**：动态链接未修改的 **[LibRaw](https://github.com/LibRaw/LibRaw)** (`0.22.3`，**LGPL 2.1 / CDDL 1.0**，Copyright © 2008–2025 LibRaw LLC)，详见 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)。
