import Foundation

enum L10n {
    enum Key {
        case contactSheet, darkroom, openFolder, openRAW, printExport, settings
        case before, after, reset, filmstrip
        case zoomFit, zoomIn, zoomOut, zoomReset
        case emptyTitle, emptySubtitle, emptyDropActiveTitle, openFolderBtn, openSingleRAWBtn
        case filterAll, filterPicked, filterUnflagged, filterRejected
        case minRatingAll, searchFilename, gridView, loupeView
        case pickAction, rejectAction, unflagAction, openInDarkroom, editedBadge, printedBadge
        case noMatchingFrames, cullingShortcutsHint
        case quickCullBtn, exitQuickCullBtn, autoAdvanceLabel, compareBtn, exitCompareBtn, addToCompareBtn, undoCullBtn
        case undoCullTooltip, undoCullTooltipDetailFmt, undoLastCullSummaryBtn
        case cullUndoPrefix, cullRedoPrefix, cullRestoreUnflagged, cullRestorePicked, cullRestoreRejected
        case cullRestoreRatingFmt, cullRestoreRatingCleared, cullRatingLabelFmt, cullNoRatingLabel
        case focusCullingHint, compareModeHint, cullingDoneTitle, cullingDoneSubtitle, openPickedInDarkroom, backToLightTable
        case stageEmulsion, stageDevelop, stageTone, stageColor, stageOptics, stageEasel
        case filmStock, naturalRAW, naturalRAWDesc, importLUT, developerStrength, inputSpace
        case blixBuiltInBadge, stockTagNeutral, stockTagPrint, stockTagSlide, stockTagDisposable, stockTagCinema, stockTagBW
        case scannerTone, lensCharacter, resetStockRecipe, developAndScanSection, lensAndAtmosphereSection
        case exposureAndLatitudeSection, lensAndGlowSection
        case haldCategoryAll, haldCategoryColor, haldCategoryBW, favoritesFilter
        case halation, halationAmount, halationThreshold, halationRadius, halationModeClassic, halationModeBloom, filmAtmosphere, histogram
        case silverGrain, grainAmount, grainSize, grainRoughness, grainChroma
        case exposure, contrast, highlights, shadows, temperature, tint, saturation, doubleClickResetHint
        case opticsSection, silverDiffusion, blackMist, vignette, filmFade, colorBalanceSection
        case colorBalanceModeCMY, colorBalanceModeTempTint, filterC, filterM, filterY
        case toneCurves, curveHint, splitToning, shadowTint, highlightTint, hue, balance
        case rotateCCW, rotateCW, straighten, filmFormat, cropFrame, doneCrop, doneCropHint
        case customAspectSection, addCustomAspect, addAction, aspectWidthPlaceholder, aspectHeightPlaceholder
        case customAspectInvalid, customAspectOutOfRange, customAspectDuplicate, deleteCustomAspectHelp
        case printOrderTitle, resolution, outputDimensions, colorSpace, jpegQuality
        case preserveEXIF, stripGPS, cancel, exportAction, exportingProgress, done
        case oneOfOneToggle, oneOfOneSubtitle, bathDeveloping, bathStop, bathFixing, bathReady, showInFinder, editionStamp, abortPrint
        case enableDevelopingTrayAnimationLabel
        case trayPreparingBath, trayPreparingInstant
        case processBadgeBW, processBadgeC41, processBadgeECN2, processBadgeE6, processBadgeInstant
        case bwPhase1, bwPhase2, bwPhase3, bwPhase4
        case c41Phase1, c41Phase2, c41Phase3, c41Phase4
        case ecn2Phase1, ecn2Phase2, ecn2Phase3, ecn2Phase4
        case e6Phase1, e6Phase2, e6Phase3, e6Phase4
        case instantPhase1, instantPhase2, instantPhase3, instantPhase4
        case grainPhysicsSection, physicsNPS, physicsCrowded, physicsMTF, physicsPush
        case settingsTitle, languageLabel, appearanceSection
        case settingsTabGeneral, settingsTabDarkroom, settingsTabAnalogPrint, settingsTabExport
        case settingsTabGeneralDesc, settingsTabDarkroomDesc, settingsTabAnalogPrintDesc, settingsTabExportDesc
        case settingsDestSection, settingsFormatSection, settingsCompanionSection, settingsMetadataSection
        case canvasDisplaySection, darkroomCanvasGamutLabel, darkroomCanvasGamutDesc
        case rawDecodingSection, enableLibRawFallbackLabel, enableLibRawFallbackDesc
        case librawEngineStatusLabel, librawEngineUnavailable
        case showFilmstripDesc, enableSoundEffectsDesc, enableHapticsDesc
        case physicsNPSDesc, physicsCrowdedDesc, physicsMTFDesc, physicsPushDesc
        case defaultOneOfOneDesc, enableDevelopingTrayAnimationDesc
        case preserveEXIFDesc, stripGPSDesc, companionExportDesc, clearCatalogCacheDesc, clearCacheBtn
        case feedbackSection, enableSoundEffectsLabel, enableHapticsLabel
        case showFilmstripLabel, exportDefaultsSection, defaultColorSpaceLabel, defaultQualityLabel
        case resOriginal, res4K, resWebHD, resCompact, resCustom, customLongEdgeLabel, defaultResolutionLabel, defaultOneOfOneLabel
        case exportFolderLabel, defaultExportFolderLabel, askEveryTime, chooseFolderBtn
        case conflictPolicyLabel, conflictAppendSuffix, conflictOverwrite
        case limitFileSizeLabel, maxFileSizeMBLabel
        case companionExportToggle, companionResolutionLabel, companionLimitSizeLabel
        case catalogSection, clearCatalogCache, cacheClearedMsg
        case grainNone, grainFine100, grainWarm200, grainClassic400, grainCoarse800, grainNight1600, grainMono100, grainMono400, grainMono1600, grainFineTune, grainCustom
        case aspectOriginal, aspectFree, aspect3x2, aspect4x3, aspect1x1, aspect4x5, aspect16x9
        case menuWorkspace, menuDarkroom, toggleLoupeZoom, opticalLoupe, opticalLoupeHint, toggleClippingWarnings
        case shadowClippingTitle, shadowClippingNone, highlightClippingTitle, highlightChannelOverflowTitle, highlightClippingNone
        case clippingToggleHint, clippingActiveHint
        case lightTableBacklight, lightTableBacklightHint, lightTableShowDeveloped, lightTableShowOriginal
        case activeRollsTitle, addRoll, rescanRoll, renameRoll, finishRoll, rollOffline, rollOfflineHint, renameRollPrompt
        case cleanRejectedBtn, rejectReviewTitle, rejectReviewNotice, rescuePhoto, moveToTrashAction, confirmTrashTitle, confirmTrashBtn, allRejectedRescued, toggleSidebar
        case notice, ok, decodingRAW, noRAWsFoundInDrop

        // Undo / Redo (P0-3)
        case undoAction, redoAction, undoDarkroomTooltip, redoDarkroomTooltip

        // Print Bench (§3.6)
        case printBenchTitle, printAdvancedSection, printChangeBtn, printDevelopsInTrayHint
        case printPreviewLabel, printAction
        case numberedPrintToggle, numberedPrintSubtitle
        case printAskEveryTimeShort, printResOriginalShort

        // Empty State (§3.9)
        case emptyLoadFirstRollBtn, emptyCameraBackSubtitle, emptyCameraBackBadge

        // About Film Box Data Sheet (§3.9)
        case aboutTitle, aboutLotLabel, aboutExpBadge, aboutIsoLabel
        case aboutEngineSubtitle, aboutDesignPrinciple
        case aboutProcessLabel, aboutEngineLabel, aboutFormatLabel

        // Rolls Sidebar Metadata & Darkroom Roll Progress / Filter Hub (§3.8)
        case rollFrameCountFmt, rollPickedCountFmt, rollRejectedCountFmt, rollCanisterProgressLabel
        case rollProgressTooltipFmt, rollProgressTooltipWithRejectedFmt
        case darkroomFilterUnedited, darkroomFilterStatusTitle, darkroomFilterFlagTitle, darkroomFilterRatingTitle
        case darkroomFilterAvailableFmt, darkroomFilterMatchedFmt, darkroomFilterEmpty, darkroomFilterNoMatchShort
        case darkroomFilterTooltip, darkroomFilterClearOneClick

        // Frame Counter & Culling (§2.3, §3.2, §3.4)
        case cullPickedLabel, cullRejectedLabel, frameCounterFormat, frameCounterAccessibility

        // ASA Grain Dial (§2.2, §3.5)
        case grainDialOff, grainDialLabel, grainDialAccessibility

        // Compact Toolbar, Darkroom Instruments & Accessibility Labels (P0-1, §2, §3)
        case toolbarSearchToggle, toolbarRatingFilter, toolbarViewModeToggle, toolbarGridSizeLabel
        case loadedFilmWindowLabel, loadedFilmEmptyLabel
        case easelTopBladeLabel, easelBottomBladeLabel, easelLeftBladeLabel, easelRightBladeLabel, easelCropRegionLabel
        case meterLedShadowLabel, meterLedHighlightLabel
        case shutterPrintTooltip
        case modeDialWorkspaceLabel, modeDialInspectorLabel, slideMountLabel

        // Light Table Filmstrip Toggle, Shortcuts Overlay & Dock
        case toggleLightTableFilmstrip, shortcutsHelpTitle, shortcutsOverlayTitle, shortcutsHelpTooltip
        case modeCompareBadge, modeQuickCullBadge
        case shortcutGroupCulling, shortcutGroupBrowse, shortcutGroupModes, shortcutGroupWorkspace
        case shortcutGroupQuickCull, shortcutGroupQuickNav
        case shortcutGroupCompareSelect, shortcutGroupCompareTools
        case shortcutGroupDarkroomBrowse, shortcutGroupDarkroomZoom, shortcutGroupDarkroomEdit, shortcutGroupDarkroomFlag
        case shortcutFooterLoupeTip, shortcutFooterToggleHint, shortcutFooterCloseHint
        case shortcutPickFrame, shortcutRejectFrame, shortcutClearFlag, shortcutSetRating, shortcutClearRating
        case shortcutNavigateFrames, shortcutSearchFilename, shortcutOpticalLoupe, shortcutToggleFilmstrip
        case shortcutEnterQuickCull, shortcutCompareFrames, shortcutOpenDarkroom, shortcutOpenFolder, shortcutSwitchToDarkroom, shortcutBackToLightTable, shortcutOpenSettings
        case shortcutFocusPickAdvance, shortcutFocusRejectAdvance, shortcutFocusUndoLast, shortcutFocusRedoLast, shortcutFocusSkipNav, shortcutFocusCompareBurst, shortcutFocusExit
        case shortcutCompareSelect, shortcutCompareFocusNav, shortcutComparePick, shortcutCompareEliminate, shortcutCompareSyncedLoupe, shortcutCompareAddNext, shortcutCompareExit
        case shortcutDarkroomSwitchFrame, shortcutDarkroomSwitchFilm, shortcutDarkroomBeforeAfter, shortcutDarkroomClipping
        case shortcutDarkroomZoomIn, shortcutDarkroomZoomOut, shortcutDarkroomZoomReset
        case shortcutDarkroomUndo, shortcutDarkroomRedo, shortcutDarkroomResetAll, shortcutDarkroomPrint
        // Quick Cull & Compare Persistent Bottom Dock Short Labels
        case dockPick, dockReject, dockSkip, dockUndo, dockCompare, dockLoupe, dockDarkroom, dockExit
        case dockSelectSlot, dockEliminate, dockSyncedLoupe, dockAddNext, dockBack
        // Light Table Integrated Search Bar
        case searchShortLabel, searchPlaceholder, searchMatchCountFmt, searchNoMatches
        case searchScopeAllFmt, searchScopeFilteredFmt, searchInAllAction, searchInAllWithCountFmt
        case searchBrowseHint, searchCloseHint, clearSearchBtn, resetFiltersBtn, noMatchingSearchFmt
    }

    static func text(_ key: Key, lang: AppLanguage) -> String {
        let pair = translations[key] ?? ("", "")
        return lang == .zhHans ? pair.0 : pair.1
    }

    static func formatFrameCount(_ count: Int, lang: AppLanguage) -> String {
        if lang == .en && count == 1 {
            return "1 frame"
        }
        return String(format: text(.rollFrameCountFmt, lang: lang), count)
    }

    static func formatPickedCount(_ count: Int, lang: AppLanguage) -> String {
        String(format: text(.rollPickedCountFmt, lang: lang), count)
    }

    static func formatRejectedCount(_ count: Int, lang: AppLanguage) -> String {
        String(format: text(.rollRejectedCountFmt, lang: lang), count)
    }

    static func formatFramePosition(current: Int, total: Int, lang: AppLanguage) -> String {
        String(format: text(.frameCounterFormat, lang: lang), current, total)
    }

    private static let translations: [Key: (String, String)] = [
        .contactSheet: ("观片台", "Light Table"),
        .darkroom: ("暗房冲洗", "Darkroom"),
        .openFolder: ("打开文件夹...", "Open Folder..."),
        .openRAW: ("打开 RAW...", "Open RAW..."),
        .printExport: ("冲印导出", "Print & Export"),
        .settings: ("设置", "Settings"),
        .before: ("原片", "Original"),
        .after: ("成片", "Developed"),
        .reset: ("重置", "Reset"),
        .filmstrip: ("底片条", "Filmstrip"),
        .menuWorkspace: ("工作区", "Workspace"),
        .menuDarkroom: ("暗房", "Darkroom"),
        .toggleLoupeZoom: ("开关光学观片镜", "Toggle Optical Loupe"),
        .opticalLoupe: ("观片镜", "Optical Loupe"),
        .opticalLoupeHint: ("按 Z 开关观片镜，滚轮切换倍率", "Press Z to toggle Loupe, scroll to change magnification"),
        .toggleClippingWarnings: ("开关死黑 / 死白提示", "Toggle Clipping Warnings"),
        .shadowClippingTitle: ("阴影死黑", "Shadow Clipping"),
        .shadowClippingNone: ("无阴影死黑", "No Shadow Clipping"),
        .highlightClippingTitle: ("高光死白", "Highlight Clipping"),
        .highlightChannelOverflowTitle: ("高光通道溢出", "Highlight Channel Clipping"),
        .highlightClippingNone: ("无高光死白", "No Highlight Clipping"),
        .clippingToggleHint: ("点击或按 J 显示画布提示", "Click or press J to show canvas overlay"),
        .clippingActiveHint: ("点击或按 J 关闭画布提示", "Click or press J to hide canvas overlay"),
        .lightTableBacklight: ("灯箱", "Light Table"),
        .lightTableBacklightHint: ("开关 5000K 灯箱背光", "Toggle 5000K Light Table Backlight"),
        .lightTableShowDeveloped: ("成片", "Developed"),
        .lightTableShowOriginal: ("原片", "Original"),
        .activeRollsTitle: ("进行中批次", "Active Rolls"),
        .addRoll: ("导入新批次", "Add Roll"),
        .rescanRoll: ("重新扫描文件夹", "Rescan Folder"),
        .renameRoll: ("重命名批次...", "Rename Roll..."),
        .finishRoll: ("结案并移出工作台", "Finish & Remove from Bench"),
        .rollOffline: ("原文件夹已移走", "Folder Moved / Offline"),
        .rollOfflineHint: ("该批次的原始文件夹已不在原路径（可能已归档或拔出外置硬盘）。", "This folder is no longer at its original path (it may have been archived or disconnected)."),
        .renameRollPrompt: ("仅修改暗房内的批次名称，不会改动磁盘文件夹名。", "Only changes the label in Blix; your folder on disk is untouched."),
        .cleanRejectedBtn: ("清理废片", "Clean Rejected"),
        .rejectReviewTitle: ("废片清理复核", "Review Rejected RAWs"),
        .rejectReviewNotice: ("以下 RAW 原片将移入 macOS 系统废纸篓，不会永久抹除，仍可在访达废纸篓中找回。", "These RAW originals will be moved to the macOS Trash (not permanently erased) and can still be restored from Finder."),
        .rescuePhoto: ("捞回", "Keep"),
        .moveToTrashAction: ("移入系统废纸篓", "Move to Trash"),
        .confirmTrashTitle: ("确认将废片移入废纸篓？", "Move Rejected RAWs to Trash?"),
        .confirmTrashBtn: ("确认移入废纸篓", "Move to Trash"),
        .allRejectedRescued: ("没有待清理的废片了", "No rejected photos remaining"),
        .toggleSidebar: ("显示/隐藏批次侧边栏", "Toggle Rolls Sidebar"),
        .zoomFit: ("适应", "Fit"),
        .zoomIn: ("放大", "Zoom In"),
        .zoomOut: ("缩小", "Zoom Out"),
        .zoomReset: ("重置缩放", "Reset Zoom"),

        .emptyTitle: ("放入一卷底片，开始暗房冲洗", "Load a Roll. Enter the Darkroom."),
        .emptySubtitle: (
            "拖入相机 RAW 文件夹或单张原片即可开始。",
            "Drop a folder of camera RAWs or a single frame to begin."
        ),
        .emptyDropActiveTitle: ("松开即刻上卷", "Release to Load Roll"),
        .openFolderBtn: ("导入底片文件夹", "Open RAW Folder"),
        .openSingleRAWBtn: ("打开单张原片", "Open Single RAW"),

        .filterAll: ("全部", "All"),
        .filterPicked: ("精选", "Picked"),
        .filterUnflagged: ("未标记", "Unflagged"),
        .filterRejected: ("废片", "Rejected"),
        .minRatingAll: ("全部星级", "All Stars"),
        .searchFilename: ("搜索文件名...", "Search filename..."),
        .gridView: ("网格", "Grid"),
        .loupeView: ("灯箱", "Slide"),
        .pickAction: ("精选 (P)", "Pick (P)"),
        .rejectAction: ("废片 (X)", "Reject (X)"),
        .unflagAction: ("取消标记 (U)", "Unflag (U)"),
        .openInDarkroom: ("进入暗房", "Open in Darkroom"),
        .editedBadge: ("待冲印", "Ready to Print"),
        .printedBadge: ("已冲印", "Printed"),
        .noMatchingFrames: ("当前筛选条件下没有照片", "No photos match the current filter"),
        .cullingShortcutsHint: (
            "快捷键：←/→ 切换  •  P 精选  •  X 废片  •  U 清除  •  1-5 星级  •  C 并排对比  •  F 快速选片",
            "Shortcuts: ←/→ Navigate  •  P Pick  •  X Reject  •  U Unflag  •  1-5 Stars  •  C Compare  •  F Quick Cull"
        ),
        .quickCullBtn: ("快速选片", "Quick Cull"),
        .exitQuickCullBtn: ("退出选片", "Exit Cull"),
        .autoAdvanceLabel: ("自动过片", "Auto-Advance"),
        .compareBtn: ("并排对比", "Compare"),
        .exitCompareBtn: ("退出对比", "Done Compare"),
        .addToCompareBtn: ("加入下一张", "Add Next"),
        .undoCullBtn: ("撤回", "Undo"),
        .undoCullTooltip: ("撤回上一个选片动作 (⌘Z / ⌫)", "Undo Last Cull Action (⌘Z / ⌫)"),
        .undoCullTooltipDetailFmt: ("撤回：%@ (⌘Z / ⌫)", "Undo: %@ (⌘Z / ⌫)"),
        .undoLastCullSummaryBtn: ("撤回上一步 (⌘Z / ⌫)", "Undo Last (⌘Z / ⌫)"),
        .cullUndoPrefix: ("已撤回", "Undone"),
        .cullRedoPrefix: ("已重做", "Redone"),
        .cullRestoreUnflagged: ("恢复未标记", "Unflagged"),
        .cullRestorePicked: ("恢复精选", "Picked"),
        .cullRestoreRejected: ("恢复废片", "Rejected"),
        .cullRestoreRatingFmt: ("恢复 %d★", "%d★"),
        .cullRestoreRatingCleared: ("清除星级", "Rating Cleared"),
        .cullRatingLabelFmt: ("%d★", "%d★"),
        .cullNoRatingLabel: ("无星级", "No Rating"),
        .focusCullingHint: (
            "P / ↑ 精选并过片  •  X / ↓ 废片并过片  •  → 跳过  •  C 连拍并排对比  •  Z 观片镜  •  Esc 退出",
            "P / ↑ Pick & Next  •  X / ↓ Reject & Next  •  → Skip  •  C Compare Burst  •  Z Loupe  •  Esc Exit"
        ),
        .compareModeHint: (
            "1-4 选中底片  •  X 淘汰废片  •  P 收入精选  •  Z 同步观片镜  •  + 加入下一张  •  C / Esc 返回",
            "1-4 Select  •  X Eliminate  •  P Pick  •  Z Synced Loupe  •  + Add Next  •  C / Esc Exit"
        ),
        .cullingDoneTitle: ("本轮过片完成", "Culling Pass Complete"),
        .cullingDoneSubtitle: ("你可以直接复核清理废片，或进入暗房冲洗精选底片。", "Review and trash rejects, or jump straight into the darkroom with your picks."),
        .openPickedInDarkroom: ("冲洗精选底片", "Develop Picks"),
        .backToLightTable: ("返回观片台", "Back to Light Table"),

        .stageEmulsion: ("胶片", "Film"),
        .stageDevelop: ("显影", "Develop"),
        .stageTone: ("影调", "Tone"),
        .stageColor: ("色彩", "Color"),
        .stageOptics: ("质感", "Optics"),
        .stageEasel: ("构图", "Crop"),

        .filmStock: ("胶片风格", "Film Stock"),
        .naturalRAW: ("原片直出", "Original RAW"),
        .blixBuiltInBadge: ("内置标准", "BUILT-IN"),
        .stockTagNeutral: ("中性", "NEUTRAL"),
        .stockTagPrint: ("相纸", "PRINT"),
        .stockTagSlide: ("反转", "SLIDE"),
        .stockTagDisposable: ("一次性", "FUN"),
        .stockTagCinema: ("电影", "CINE"),
        .stockTagBW: ("黑白", "B&W"),
        .scannerTone: ("暗部通透", "Shadow Lift"),
        .lensCharacter: ("镜头曲球差", "Field Curvature"),
        .resetStockRecipe: ("恢复胶卷默认", "Reset Film Default"),
        .developAndScanSection: ("显影与扫描", "Develop & Scan"),
        .lensAndAtmosphereSection: ("镜头与胶片光学", "Lens & Film Optics"),
        .exposureAndLatitudeSection: ("曝光与宽容度", "Exposure & Latitude"),
        .lensAndGlowSection: ("镜头与光晕", "Lens & Glow"),
        .naturalRAWDesc: ("不套用胶片滤镜", "No film look"),
        .importLUT: ("导入 .cube / .3dl / HaldCLUT", "Import .cube / .3dl / HaldCLUT"),
        .developerStrength: ("胶片浓度", "Film Strength"),
        .inputSpace: ("输入色彩空间", "Input Space"),
        .haldCategoryAll: ("全部", "All"),
        .haldCategoryColor: ("彩色", "Color"),
        .haldCategoryBW: ("黑白", "B&W"),
        .favoritesFilter: ("收藏", "Favorites"),
        .halation: ("高光光晕", "Halation"),
        .halationAmount: ("高光光晕", "Halation"),
        .halationThreshold: ("触发亮度", "Threshold"),
        .halationRadius: ("光晕范围", "Spread"),
        .halationModeClassic: ("红橙光晕", "Red Glow"),
        .halationModeBloom: ("原色柔光", "Soft Bloom"),
        .filmAtmosphere: ("胶片氛围", "Film Atmosphere"),
        .histogram: ("直方图", "Histogram"),
        .silverGrain: ("胶片颗粒", "Film Grain"),
        .grainAmount: ("颗粒强度", "Amount"),
        .grainSize: ("颗粒大小", "Size"),
        .grainRoughness: ("粗糙感", "Roughness"),
        .grainChroma: ("彩色颗粒", "Color Grain"),
        .grainNone: ("关闭", "Off"),
        .grainFine100: ("细腻 ISO 50–100", "Fine ISO 50–100"),
        .grainWarm200: ("日常 ISO 200", "Everyday ISO 200"),
        .grainClassic400: ("经典 ISO 400", "Classic ISO 400"),
        .grainCoarse800: ("高感 ISO 800", "High ISO 800"),
        .grainNight1600: ("夜拍 ISO 1600", "Night ISO 1600"),
        .grainMono100: ("黑白 ISO 50–100", "B&W ISO 50–100"),
        .grainMono400: ("黑白 ISO 400", "B&W ISO 400"),
        .grainMono1600: ("黑白 ISO 1600–3200", "B&W ISO 1600–3200"),
        .grainFineTune: ("微调", "Fine-tune"),
        .grainCustom: ("自定义", "Custom"),

        .exposure: ("曝光", "Exposure"),
        .contrast: ("对比度", "Contrast"),
        .highlights: ("高光", "Highlights"),
        .shadows: ("阴影", "Shadows"),
        .temperature: ("色温", "Temperature"),
        .tint: ("色调", "Tint"),
        .saturation: ("饱和度", "Saturation"),
        .opticsSection: ("镜头与质感", "Optics & Texture"),
        .silverDiffusion: ("银盐浸润", "Silver Diffusion"),
        .blackMist: ("黑柔氛围", "Black Mist"),
        .vignette: ("光学暗角", "Lens Vignette"),
        .filmFade: ("胶片灰雾", "Film Fade"),
        .colorBalanceSection: ("色彩平衡", "Color Balance"),
        .doubleClickResetHint: ("双击参数名可恢复默认", "Double-click label to reset"),
        .colorBalanceModeCMY: ("暗房滤色 (CMY)", "Darkroom CMY"),
        .colorBalanceModeTempTint: ("色温 / 色调", "Temp / Tint"),
        .filterC: ("红 ↔ 青 (C)", "Red ↔ Cyan (C)"),
        .filterM: ("绿 ↔ 品红 (M)", "Green ↔ Magenta (M)"),
        .filterY: ("蓝 ↔ 黄 (Y)", "Blue ↔ Yellow (Y)"),

        .toneCurves: ("影调曲线", "Tone Curve"),
        .curveHint: ("点击/拖拽调整曲线，双击控制点删除", "Click/drag to shape, double-click point to remove"),
        .splitToning: ("高光暗部染色", "Split Toning"),
        .shadowTint: ("暗部染色", "Shadows"),
        .highlightTint: ("高光染色", "Highlights"),
        .hue: ("色相", "Hue"),
        .balance: ("过渡平衡", "Balance"),

        .rotateCCW: ("左转 90°", "Rotate Left"),
        .rotateCW: ("右转 90°", "Rotate Right"),
        .straighten: ("旋转微调", "Straighten"),
        .filmFormat: ("画幅比例", "Aspect Ratio"),
        .cropFrame: ("裁剪画面", "Crop"),
        .doneCrop: ("完成裁剪", "Done"),
        .doneCropHint: ("按回车完成裁剪，Esc 取消", "Press Return to apply crop, Esc to cancel"),
        .customAspectSection: ("自定义比例", "Custom"),
        .addCustomAspect: ("添加自定义比例", "Add Custom Ratio"),
        .addAction: ("添加", "Add"),
        .aspectWidthPlaceholder: ("宽", "W"),
        .aspectHeightPlaceholder: ("高", "H"),
        .customAspectInvalid: ("请输入有效的正数宽高", "Enter valid positive numbers"),
        .customAspectOutOfRange: ("比例需在 1:10 至 10:1 之间", "Ratio must be between 1:10 and 10:1"),
        .customAspectDuplicate: ("该画幅比例已存在", "This aspect ratio already exists"),
        .deleteCustomAspectHelp: ("删除此自定义比例", "Remove custom ratio"),
        .aspectOriginal: ("原图比例", "Original"),
        .aspectFree: ("自由裁剪", "Free"),
        .aspect3x2: ("3:2 · 经典胶片", "3:2 · 35mm"),
        .aspect4x3: ("4:3 · 中画幅", "4:3 · 645"),
        .aspect1x1: ("1:1 · 方形", "1:1 · Square"),
        .aspect4x5: ("4:5 · 人像", "4:5 · Portrait"),
        .aspect16x9: ("16:9 · 宽画幅", "16:9 · Wide"),

        .printOrderTitle: ("冲印导出", "Print & Export"),
        .resolution: ("导出尺寸", "Resolution"),
        .outputDimensions: ("预计分辨率", "Output Size"),
        .colorSpace: ("色彩空间", "Color Space"),
        .jpegQuality: ("图片画质", "JPEG Quality"),
        .preserveEXIF: ("保留拍摄参数 (EXIF)", "Keep Camera Info (EXIF)"),
        .stripGPS: ("清除拍摄地点 (GPS)", "Remove Location (GPS)"),
        .cancel: ("取消", "Cancel"),
        .exportAction: ("导出照片...", "Export JPEG..."),
        .exportingProgress: ("正在冲印导出...", "Developing & exporting..."),
        .done: ("完成", "Done"),
        .oneOfOneToggle: ("模拟真实冲印", "Analog Lab Print"),
        .oneOfOneSubtitle: (
            "模拟暗房手工冲洗的随机漏光、微尘、划痕与显影不均，无预览、每张独一无二",
            "Simulates analog lab light leaks, dust, scratches & uneven bath — no preview, one of a kind"
        ),
        .bathDeveloping: ("正在显影...", "Developing..."),
        .bathStop: ("正在停显...", "Stop Bath..."),
        .bathFixing: ("正在定影...", "Fixing..."),
        .bathReady: ("冲印完成", "Print Ready"),
        .showInFinder: ("在访达中显示", "Show in Finder"),
        .editionStamp: ("编号", "EDITION"),
        .abortPrint: ("中止冲印", "Abort Print"),
        .enableDevelopingTrayAnimationLabel: ("暗房显影盘浮现动效", "Developing Tray Reveal Animation"),
        .trayPreparingBath: ("暗房曝光，准备入盘...", "Exposing Print, Preparing Bath..."),
        .trayPreparingInstant: ("快门曝光，准备出片...", "Exposing Film, Ejecting Print..."),
        .processBadgeBW: ("B&W · 银盐放相", "B&W · SILVER GELATIN"),
        .processBadgeC41: ("C-41 · 彩色暗房", "C-41 · RA-4 COLOR"),
        .processBadgeECN2: ("ECN-2 · 电影暗房", "ECN-2 · CINEMA LAB"),
        .processBadgeE6: ("E-6 · 反转冲印", "E-6 · REVERSAL"),
        .processBadgeInstant: ("INSTANT · 乳剂显影", "INSTANT · DIFFUSION"),
        .bwPhase1: ("浸入银盐显影液...", "Immersing in Silver Developer..."),
        .bwPhase2: ("暗部潜影正在析出...", "Latent Silver Emerging..."),
        .bwPhase3: ("酸性停显与海波定影中...", "Stop Bath & Hypo Fixing..."),
        .bwPhase4: ("水洗完成，5000K 审片灯亮起", "Washed, 5000K Viewing Light On"),
        .c41Phase1: ("浸入 C-41 彩色显影液...", "Immersing in Color Developer..."),
        .c41Phase2: ("三层乳剂发色偶合中...", "Coupler Dye Development..."),
        .c41Phase3: ("漂白除银与定影（Bleach-Fix）...", "Bleach-Fix Clearing Silver..."),
        .c41Phase4: ("水洗稳定，5000K 审片灯亮起", "Stabilized, 5000K Viewing Light On"),
        .ecn2Phase1: ("正在溶解防光晕碳层（Remjet）...", "Dissolving Remjet Carbon Backing..."),
        .ecn2Phase2: ("CD-3 电影显影液发色偶合中...", "CD-3 Cinema Coupler Development..."),
        .ecn2Phase3: ("停显与漂白定影（Bleach-Fix）...", "Stop Bath & Bleach-Fix Clearing..."),
        .ecn2Phase4: ("水洗稳定，5000K 电影审片灯亮起", "Stabilized, 5000K Cinema Light On"),
        .e6Phase1: ("E-6 首次显影（黑白负像）...", "E-6 First Developer (B&W)..."),
        .e6Phase2: ("化学反转曝光（Reversal）...", "Chemical Reversal Exposure..."),
        .e6Phase3: ("E-6 彩色显影与漂白定影...", "Color Developer & Bleach-Fix..."),
        .e6Phase4: ("5000K 观片灯箱背光点亮", "5000K Light Table Backlit"),
        .instantPhase1: ("滚轴正在涂布显影药膜...", "Spreading Developer Paste..."),
        .instantPhase2: ("乳浊层自显影，潜影浮现中...", "Emulsion Diffusion Developing..."),
        .instantPhase3: ("乳浊雾消散，色彩趋于稳定...", "Opacifier Clearing, Colors Settling..."),
        .instantPhase4: ("显影完成，正在编号落印", "Print Developed, Stamping Edition"),
        .grainPhysicsSection: ("胶片颗粒物理仿真", "Film Grain Physics"),
        .physicsNPS: ("红绿蓝分层彩色颗粒", "Multi-Layer Color Grain"),
        .physicsCrowded: ("亮暗部真实颗粒分布", "Natural Tone Grain Curve"),
        .physicsMTF: ("胶片光学微柔化 (MTF)", "Optical Micro-Softening (MTF)"),
        .physicsPush: ("提亮暗部增强颗粒", "Shadow & Push Grain Boost"),

        .settingsTitle: ("偏好设置", "Settings"),
        .settingsTabGeneral: ("通用", "General"),
        .settingsTabDarkroom: ("暗房引擎", "Darkroom"),
        .settingsTabAnalogPrint: ("暗房冲印", "Analog Print"),
        .settingsTabExport: ("默认导出", "Export"),
        .settingsTabGeneralDesc: ("语言、界面显示、反馈音效与本地缓存", "Language, interface, tactile feedback & local cache"),
        .settingsTabDarkroomDesc: ("暗房画布色域、RAW 解码兼容性与物理胶片颗粒模型", "Darkroom canvas color gamut, RAW decoding & film grain physics"),
        .settingsTabAnalogPrintDesc: ("模拟手工冲印、显影盘动效与 EXIF 隐私", "Analog lab print defaults, developing tray & EXIF privacy"),
        .settingsTabExportDesc: ("默认导出目录、尺寸画质与社交分享副本", "Default destination, resolution, quality & companion copy"),
        .settingsDestSection: ("输出路径与命名", "Destination & Naming"),
        .settingsFormatSection: ("画质与尺寸", "Format & Quality"),
        .settingsCompanionSection: ("社交分享副本", "Social Companion Copy"),
        .settingsMetadataSection: ("元数据与隐私", "Metadata & Privacy"),
        .canvasDisplaySection: ("画布色彩显示", "Canvas Color Display"),
        .darkroomCanvasGamutLabel: ("暗房主画布色域", "Darkroom Canvas Gamut"),
        .darkroomCanvasGamutDesc: (
            "默认使用标准 sRGB（与观片台及默认导出一致）；切换为 Display P3 可在广色域屏幕上实时预览更浓郁的胶片原色",
            "Defaults to standard sRGB (matching Light Table & default export); switch to Display P3 to preview wide-gamut film colors"
        ),
        .rawDecodingSection: ("RAW 解码引擎", "RAW Decoding"),
        .enableLibRawFallbackLabel: ("缺失支持时自动切换 LibRaw 解码", "Fallback to LibRaw for Unsupported RAWs"),
        .enableLibRawFallbackDesc: (
            "优先使用 macOS 原生 RAW 解码；当当前系统不支持某些新机身或压缩格式时自动使用 LibRaw 兜底。关闭则仅使用系统原生解码。",
            "Uses macOS native RAW decoding first and automatically falls back to LibRaw for newer camera bodies not supported by this macOS version. Turn off to strictly use macOS native decoding."
        ),
        .librawEngineStatusLabel: ("内置兜底引擎", "Bundled Fallback Engine"),
        .librawEngineUnavailable: ("未加载", "Unavailable"),
        .showFilmstripDesc: ("在暗房画布底部展示当前批次底片缩略图", "Show the current roll's thumbnails beneath the darkroom canvas"),
        .enableSoundEffectsDesc: ("过片棘轮、灯箱开关、显影液轻荡与编号落印微音效", "Subtle film advance, light switch, tray agitation & edition stamp sounds"),
        .enableHapticsDesc: ("参数归零、过片与标记时的触控板细微刻度反馈", "Subtle trackpad detents when advancing frames, flagging or resetting controls"),
        .physicsNPSDesc: ("模拟彩色胶片红/绿/蓝三层染料云独立颗粒结构", "Simulate independent R/G/B dye-cloud grain layers on color stocks"),
        .physicsCrowdedDesc: ("高光与极暗部自然衰减，颗粒集中在中间调呈现", "Concentrate visible grain in midtones with clean highlights and deep blacks"),
        .physicsMTFDesc: ("模拟胶片乳剂层的自然光学微扩散，柔和数码锐度", "Emulate natural emulsion micro-softening to remove harsh digital edge"),
        .physicsPushDesc: ("模拟暗房迫冲与提亮欠曝暗部时的银盐颗粒增强", "Boost grain organically when lifting shadows or pushing exposure"),
        .defaultOneOfOneDesc: ("打开冲印导出时默认开启无预览手工冲印与随机物理质感", "Enable unrepeatable analog lab print mode by default in the export dialog"),
        .enableDevelopingTrayAnimationDesc: ("冲印时播放五工艺物理显影盘实时析出过程；关闭则后台静默完成", "Show the real-time 5-process physical developing tray; turn off to export immediately"),
        .preserveEXIFDesc: ("保留机身、镜头、光圈、快门、ISO 与拍摄时间信息", "Keep camera, lens, aperture, shutter, ISO & capture timestamp in exported JPEGs"),
        .stripGPSDesc: ("导出前自动清除经纬度定位坐标，保护拍摄位置隐私", "Automatically strip GPS coordinates before saving exported JPEGs"),
        .companionExportDesc: ("存档主图的同时额外导出一份轻量高清副本，防止社交平台压糊", "Save a lightweight high-clarity copy alongside your archive print for social sharing"),
        .clearCatalogCacheDesc: ("仅清除本地缩略图与修图缓存记录，不会修改磁盘上的原始 RAW 文件", "Clears local thumbnails and edit records only; original RAW files on disk are never touched"),
        .clearCacheBtn: ("清空缓存", "Clear Cache"),
        .languageLabel: ("界面语言", "Language"),
        .appearanceSection: ("外观与语言", "Appearance & Language"),
        .feedbackSection: ("暗房反馈", "Darkroom Feedback"),
        .enableSoundEffectsLabel: ("机械与暗房微音效", "Subtle Mechanical Sounds"),
        .enableHapticsLabel: ("触控板触觉反馈", "Trackpad Haptic Feedback"),
        .showFilmstripLabel: ("底部显示胶片预览条", "Show Bottom Filmstrip"),
        .exportDefaultsSection: ("默认冲印导出", "Default Export"),
        .defaultColorSpaceLabel: ("默认色彩空间", "Default Color Space"),
        .defaultQualityLabel: ("默认图片画质", "Default JPEG Quality"),
        .resOriginal: ("原始尺寸", "Original Size"),
        .res4K: ("4K 高清 (3840px)", "4K (3840px)"),
        .resWebHD: ("网络高清 (2048px)", "Web HD (2048px)"),
        .resCompact: ("轻量分享 (1200px)", "Compact (1200px)"),
        .resCustom: ("自定义尺寸", "Custom Size"),
        .customLongEdgeLabel: ("长边像素 (px)", "Long Edge (px)"),
        .defaultResolutionLabel: ("默认导出尺寸", "Default Resolution"),
        .defaultOneOfOneLabel: ("默认开启模拟真实冲印", "Default Analog Lab Print"),
        .exportFolderLabel: ("导出文件夹", "Export Folder"),
        .defaultExportFolderLabel: ("默认导出文件夹", "Default Export Folder"),
        .askEveryTime: ("每次导出时选择", "Ask Every Time"),
        .chooseFolderBtn: ("选择...", "Choose..."),
        .conflictPolicyLabel: ("同名文件处理", "If File Exists"),
        .conflictAppendSuffix: ("自动加后缀保留", "Keep Both (Add Suffix)"),
        .conflictOverwrite: ("替换原文件", "Replace Existing"),
        .limitFileSizeLabel: ("限制图片体积", "Limit File Size"),
        .maxFileSizeMBLabel: ("最大体积 (MB)", "Max Size (MB)"),
        .companionExportToggle: ("同时附带导出", "Also Export Second Copy"),
        .companionResolutionLabel: ("附带导出尺寸", "Second Copy Size"),
        .companionLimitSizeLabel: ("限制附带文件体积", "Limit Second Copy Size"),
        .catalogSection: ("缓存管理", "Cache"),
        .clearCatalogCache: ("清空本地选片与修图缓存", "Clear Local Cache"),
        .cacheClearedMsg: ("缓存已清空", "Cache cleared."),

        .notice: ("提示", "Notice"),
        .ok: ("好", "OK"),
        .decodingRAW: ("正在读取 RAW 原片...", "Loading RAW photo..."),
        .noRAWsFoundInDrop: (
            "未发现支持的 RAW 照片（支持 NEF / ARW / CR2 / CR3 / RAF / DNG 等）。",
            "No supported RAW photos found (NEF / ARW / CR2 / CR3 / RAF / DNG)."
        ),

        // Undo / Redo (P0-3)
        .undoAction: ("撤销", "Undo"),
        .redoAction: ("重做", "Redo"),
        .undoDarkroomTooltip: ("撤销暗房调整 (⌘Z)", "Undo Darkroom Edit (⌘Z)"),
        .redoDarkroomTooltip: ("重做暗房调整 (⇧⌘Z)", "Redo Darkroom Edit (⇧⌘Z)"),

        // Print Bench (§3.6)
        .printBenchTitle: ("冲印台", "Print Bench"),
        .printAdvancedSection: ("高级", "Advanced"),
        .printChangeBtn: ("更改…", "Change…"),
        .printDevelopsInTrayHint: ("在冲洗盘中显影", "Develops in chemical tray"),
        .printPreviewLabel: ("相纸预览", "Print Preview"),
        .printAction: ("冲印", "Print"),
        .numberedPrintToggle: ("编号相纸", "Numbered Print"),
        .numberedPrintSubtitle: (
            "在导出元数据与显影盘落印中标注独立递增编号",
            "Stamps an archival sequential edition number on this print"
        ),
        .printAskEveryTimeShort: ("每次询问", "Ask"),
        .printResOriginalShort: ("原尺寸", "Original"),

        // Empty State (§3.9)
        .emptyLoadFirstRollBtn: ("装入第一卷胶片", "Load Your First Roll"),
        .emptyCameraBackSubtitle: (
            "打开包含 RAW 或照片的文件夹，开始在 5000K 灯箱上挑片与暗房冲洗",
            "Open a folder of RAW or photo files to cull on the 5000K light table and develop in the darkroom"
        ),
        .emptyCameraBackBadge: ("空片仓", "EMPTY CHAMBER"),

        // About Film Box Data Sheet (§3.9)
        .aboutTitle: ("关于 Blix", "About Blix"),
        .aboutLotLabel: ("批号", "LOT"),
        .aboutExpBadge: ("36 EXP", "36 EXP"),
        .aboutIsoLabel: ("感光度", "ISO"),
        .aboutEngineSubtitle: ("彩色与黑白暗房引擎", "Color & B&W Darkroom Engine"),
        .aboutDesignPrinciple: ("设计原则：扁平机身，机械灵魂", "Flat Body, Mechanical Soul"),
        .aboutProcessLabel: ("冲洗工艺", "PROCESS"),
        .aboutEngineLabel: ("核心引擎", "ENGINE"),
        .aboutFormatLabel: ("片幅规格", "FORMAT"),

        // Rolls Sidebar Metadata & Darkroom Roll Progress / Filter Hub (§3.8)
        .rollFrameCountFmt: ("%d 张", "%d frames"),
        .rollPickedCountFmt: ("%d 精选", "%d picked"),
        .rollRejectedCountFmt: ("%d 废片", "%d rejected"),
        .rollCanisterProgressLabel: ("暗房冲印进度", "Darkroom Progress"),
        .rollProgressTooltipFmt: (
            "%@ · %d 张可用｜已冲印 %d · 待冲印 %d · 未修改 %d",
            "%@ · %d available · %d printed · %d ready to print · %d unedited"
        ),
        .rollProgressTooltipWithRejectedFmt: (
            "%@ · %d 张可用（废片 %d）｜已冲印 %d · 待冲印 %d · 未修改 %d",
            "%@ · %d available (%d rejected) · %d printed · %d ready to print · %d unedited"
        ),
        .darkroomFilterUnedited: ("未修改", "Unedited"),
        .darkroomFilterStatusTitle: ("暗房状态", "Darkroom Status"),
        .darkroomFilterFlagTitle: ("选片标记", "Pick Flag"),
        .darkroomFilterRatingTitle: ("最低星级", "Minimum Rating"),
        .darkroomFilterAvailableFmt: ("%d 张可用", "%d available"),
        .darkroomFilterMatchedFmt: ("匹配 %d / %d 张", "%d of %d matched"),
        .darkroomFilterEmpty: ("当前筛选条件下无匹配底片", "No frames match the current Darkroom filter"),
        .darkroomFilterNoMatchShort: ("无匹配底片", "No matches"),
        .darkroomFilterTooltip: ("查看胶卷暗房进度并按状态筛选底片", "View roll progress and filter Darkroom frames"),
        .darkroomFilterClearOneClick: ("清除暗房筛选", "Clear Darkroom Filter"),

        // Frame Counter & Culling (§2.3, §3.2, §3.4)
        .cullPickedLabel: ("精选", "Picked"),
        .cullRejectedLabel: ("废片", "Rejected"),
        .frameCounterFormat: ("第 %d / %d 帧", "Frame %d of %d"),
        .frameCounterAccessibility: ("当前第 %d 帧，共 %d 帧", "Frame %d of %d"),

        // ASA Grain Dial (§2.2, §3.5)
        .grainDialOff: ("关闭", "OFF"),
        .grainDialLabel: ("经典颗粒", "Grain ISO"),
        .grainDialAccessibility: ("颗粒感光度拨盘", "Grain ISO Detent Dial"),

        // Compact Toolbar, Darkroom Instruments & Accessibility Labels (P0-1, §2, §3)
        .toolbarSearchToggle: ("搜索文件名", "Search Filename"),
        .toolbarRatingFilter: ("按星级筛选", "Filter by Star Rating"),
        .toolbarViewModeToggle: ("切换灯箱与网格视图", "Switch Light Table and Grid View"),
        .toolbarGridSizeLabel: ("网格缩略图尺寸", "Grid Thumbnail Size"),
        .loadedFilmWindowLabel: ("当前装载胶卷", "Loaded Film Stock"),
        .loadedFilmEmptyLabel: ("未装入胶卷", "No Film Loaded"),
        .easelTopBladeLabel: ("放大机上遮边条", "Top Easel Crop Blade"),
        .easelBottomBladeLabel: ("放大机下遮边条", "Bottom Easel Crop Blade"),
        .easelLeftBladeLabel: ("放大机左遮边条", "Left Easel Crop Blade"),
        .easelRightBladeLabel: ("放大机右遮边条", "Right Easel Crop Blade"),
        .easelCropRegionLabel: ("相纸夹取景区域", "Easel Crop Frame"),
        .meterLedShadowLabel: ("阴影死黑测光指示灯", "Shadow Clipping Meter LED"),
        .meterLedHighlightLabel: ("高光死白测光指示灯", "Highlight Clipping Meter LED"),
        .shutterPrintTooltip: ("按下快门进入暗房冲印 (⇧⌘E)", "Release shutter to print (⇧⌘E)"),
        .modeDialWorkspaceLabel: ("工作区模式转盘", "Workspace Mode Dial"),
        .modeDialInspectorLabel: ("暗房参数页签转盘", "Darkroom Stage Mode Dial"),
        .slideMountLabel: ("35mm 幻灯片框", "35mm Slide Mount"),

        // Light Table Filmstrip Toggle, Shortcuts Overlay & Dock
        .toggleLightTableFilmstrip: ("显示/隐藏底部胶片条 (T)", "Toggle Bottom Filmstrip (T)"),
        .shortcutsHelpTitle: ("快捷键", "Shortcuts"),
        .shortcutsOverlayTitle: ("快捷键指南", "Keyboard Shortcuts"),
        .shortcutsHelpTooltip: ("快捷键指南 (?)", "Keyboard Shortcuts (?)"),
        .modeCompareBadge: ("并排对比", "Compare"),
        .modeQuickCullBadge: ("快速选片", "Quick Cull"),

        .shortcutGroupCulling: ("筛选与标记", "CULLING & RATING"),
        .shortcutGroupBrowse: ("浏览与工具", "BROWSE & TOOLS"),
        .shortcutGroupModes: ("进阶模式", "MODES"),
        .shortcutGroupWorkspace: ("工作区", "WORKSPACE"),
        .shortcutGroupQuickCull: ("极速标记", "RAPID CULLING"),
        .shortcutGroupQuickNav: ("导航与检视", "NAVIGATE & INSPECT"),
        .shortcutGroupCompareSelect: ("挑选与淘汰", "SELECT & DECIDE"),
        .shortcutGroupCompareTools: ("对比工具", "COMPARE TOOLS"),
        .shortcutGroupDarkroomBrowse: ("浏览与检视", "BROWSE & INSPECT"),
        .shortcutGroupDarkroomZoom: ("画布缩放", "CANVAS ZOOM"),
        .shortcutGroupDarkroomEdit: ("编辑与冲印", "EDIT & PRINT"),
        .shortcutGroupDarkroomFlag: ("标记与工作区", "FLAG & WORKSPACE"),

        .shortcutFooterLoupeTip: (
            "观片镜开启时，滚轮或双指缩放可切换 2× / 4× / 8× 倍率",
            "Scroll or pinch while Optical Loupe is active to switch 2× / 4× / 8×"
        ),
        .shortcutFooterToggleHint: ("开关面板", "Toggle"),
        .shortcutFooterCloseHint: ("关闭", "Close"),

        .shortcutPickFrame: ("标记为精选", "Pick Frame"),
        .shortcutRejectFrame: ("标记为废片", "Reject Frame"),
        .shortcutClearFlag: ("清除标记", "Clear Flag"),
        .shortcutSetRating: ("星级评定", "Set Star Rating"),
        .shortcutClearRating: ("清除星级", "Clear Rating"),
        .shortcutNavigateFrames: ("切换上一张 / 下一张", "Previous / Next Frame"),
        .shortcutSearchFilename: ("搜索文件名或帧号", "Search Filename or Frame"),
        .shortcutOpticalLoupe: ("开关光学观片镜", "Toggle Optical Loupe"),
        .shortcutToggleFilmstrip: ("收起 / 展开底部胶片条", "Toggle Bottom Filmstrip"),
        .shortcutEnterQuickCull: ("进入快速选片", "Enter Quick Cull"),
        .shortcutCompareFrames: ("连拍并排对比", "Compare Frames"),
        .shortcutOpenDarkroom: ("进入暗房冲洗", "Open in Darkroom"),
        .shortcutOpenFolder: ("导入照片文件夹", "Open RAW Folder"),
        .shortcutSwitchToDarkroom: ("切换至暗房冲洗", "Switch to Darkroom"),
        .shortcutBackToLightTable: ("返回观片台", "Back to Light Table"),
        .shortcutOpenSettings: ("打开偏好设置", "Open Settings"),

        .shortcutFocusPickAdvance: ("精选并自动过片", "Pick & Advance"),
        .shortcutFocusRejectAdvance: ("废片并自动过片", "Reject & Advance"),
        .shortcutFocusUndoLast: ("撤回上一个选片动作", "Undo Last Cull"),
        .shortcutFocusRedoLast: ("重做选片动作", "Redo Cull"),
        .shortcutFocusSkipNav: ("跳过 / 切换底片", "Skip / Navigate"),
        .shortcutFocusCompareBurst: ("连拍并排对比", "Compare Burst"),
        .shortcutFocusExit: ("退出快速选片", "Exit Quick Cull"),

        .shortcutCompareSelect: ("选中第 1–4 张底片", "Select Frame 1–4"),
        .shortcutCompareFocusNav: ("切换焦点底片", "Focus Prev / Next"),
        .shortcutComparePick: ("收入精选", "Pick Focused Frame"),
        .shortcutCompareEliminate: ("淘汰移出对比", "Eliminate Frame"),
        .shortcutCompareSyncedLoupe: ("同步光学观片镜", "Synced Optical Loupe"),
        .shortcutCompareAddNext: ("加入下一张对比", "Add Next Frame"),
        .shortcutCompareExit: ("退出并排对比", "Exit Compare"),

        .shortcutDarkroomSwitchFrame: ("切换上一张 / 下一张底片", "Previous / Next Frame"),
        .shortcutDarkroomSwitchFilm: ("切换上一卷 / 下一卷胶片", "Previous / Next Film Stock"),
        .shortcutDarkroomBeforeAfter: ("原片 / 成片对比", "Original / Developed"),
        .shortcutDarkroomClipping: ("开关死黑 / 死白警示", "Toggle Clipping Overlay"),
        .shortcutDarkroomZoomIn: ("放大画布", "Zoom In"),
        .shortcutDarkroomZoomOut: ("缩小画布", "Zoom Out"),
        .shortcutDarkroomZoomReset: ("适应画布", "Reset Zoom"),
        .shortcutDarkroomUndo: ("撤销调整", "Undo Edit"),
        .shortcutDarkroomRedo: ("重做调整", "Redo Edit"),
        .shortcutDarkroomResetAll: ("重置全部参数", "Reset All Edits"),
        .shortcutDarkroomPrint: ("打开冲印台导出", "Print & Export"),

        // Quick Cull & Compare Persistent Bottom Dock Short Labels
        .dockPick: ("精选", "Pick"),
        .dockReject: ("废片", "Reject"),
        .dockSkip: ("切换", "Skip"),
        .dockUndo: ("撤回", "Undo"),
        .dockCompare: ("并排对比", "Compare"),
        .dockLoupe: ("观片镜", "Loupe"),
        .dockDarkroom: ("进入暗房", "Darkroom"),
        .dockExit: ("退出", "Exit"),
        .dockSelectSlot: ("选中底片", "Select"),
        .dockEliminate: ("淘汰", "Eliminate"),
        .dockSyncedLoupe: ("同步观片镜", "Synced Loupe"),
        .dockAddNext: ("加入下一张", "Add Next"),
        .dockBack: ("返回", "Exit"),

        // Light Table Integrated Search Bar
        .searchShortLabel: ("搜索", "Search"),
        .searchPlaceholder: ("搜索文件名或帧号，如 _GOO、01A…", "Filter by filename or frame code (e.g. 01A)..."),
        .searchMatchCountFmt: ("匹配 %d 张", "%d matches"),
        .searchNoMatches: ("无匹配底片", "No matches"),
        .searchScopeAllFmt: ("在全部 %d 张底片中筛选", "Filtering all %d frames"),
        .searchScopeFilteredFmt: ("当前筛选范围内共 %d 张", "Searching within %d filtered frames"),
        .searchInAllAction: ("搜索全部底片", "Search All Frames"),
        .searchInAllWithCountFmt: ("全部底片中有 %d 张匹配", "%d in All Frames"),
        .searchBrowseHint: ("浏览结果", "Browse"),
        .searchCloseHint: ("关闭", "Close"),
        .clearSearchBtn: ("清除搜索", "Clear Search"),
        .resetFiltersBtn: ("重置全部筛选", "Reset All Filters"),
        .noMatchingSearchFmt: ("未找到匹配「%@」的底片", "No frames matching \"%@\"")
    ]
}
