import SwiftUI
import AppKit
import BlixCore

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case darkroom
    case analogPrint
    case export

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .darkroom: return "camera.aperture"
        case .analogPrint: return "photo.artframe"
        case .export: return "square.and.arrow.up"
        }
    }

    var titleKey: L10n.Key {
        switch self {
        case .general: return .settingsTabGeneral
        case .darkroom: return .settingsTabDarkroom
        case .analogPrint: return .settingsTabAnalogPrint
        case .export: return .settingsTabExport
        }
    }

    var subtitleKey: L10n.Key {
        switch self {
        case .general: return .settingsTabGeneralDesc
        case .darkroom: return .settingsTabDarkroomDesc
        case .analogPrint: return .settingsTabAnalogPrintDesc
        case .export: return .settingsTabExportDesc
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var viewModel: EditorViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedTab: SettingsTab = .general
    @State private var cacheClearedNotice = false

    private static let appIconImage: NSImage? = AppResources.appIconImage()

    private var appVersionLabel: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        if let ver, !ver.isEmpty {
            return "BLIX v\(ver)"
        }
        return "BLIX"
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar

            BlixHairline(axis: .vertical)

            detailPane
        }
        .frame(width: 680, height: 530)
        .background(BlixTheme.panelBg)
        .preferredColorScheme(.dark)
        .onChange(of: settings.grainPhysics) { _, _ in
            viewModel.reprocess()
        }
        .onChange(of: settings.darkroomCanvasGamut) { _, _ in
            viewModel.reprocess()
        }
    }

    // MARK: - Left Navigation Sidebar (Standalone Window Chrome)

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let icon = Self.appIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 18, height: 18)
                } else {
                    Image(systemName: "slider.horizontal.3")
                        .font(BlixType.body)
                        .foregroundStyle(BlixTheme.silverInk)
                }
                Text(settings.t(.settingsTitle))
                    .font(BlixType.titleSmall)
                    .foregroundStyle(BlixTheme.paperIvory)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .blixTopPlate()

            BlixHairline()

            VStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    SettingsSidebarRow(
                        title: settings.t(tab.titleKey),
                        icon: tab.icon,
                        isSelected: selectedTab == tab
                    ) {
                        guard selectedTab != tab else { return }
                        withAnimation(BlixMotion.resolve(BlixMotion.detent, reduceMotion: reduceMotion)) {
                            selectedTab = tab
                        }
                        BlixFeedback.shared.dialDetent()
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 12)

            Spacer()

            BlixHairline()

            Text(appVersionLabel)
                .blixEngraving(size: 10, tracking: 1.2)
                .foregroundStyle(BlixTheme.warmStone.opacity(0.60))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .frame(width: 180)
        .frame(maxHeight: .infinity)
        .background(BlixTheme.obsidianBg)
    }

    // MARK: - Right Detail Pane

    private var detailPane: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.t(selectedTab.titleKey))
                        .font(BlixType.title)
                        .foregroundStyle(BlixTheme.paperIvory)
                    Text(settings.t(selectedTab.subtitleKey))
                        .font(BlixType.bodySmall)
                        .foregroundStyle(BlixTheme.warmStone)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(height: 52)
            .blixTopPlate()

            BlixHairline()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 16) {
                    switch selectedTab {
                    case .general:
                        generalTabContent
                    case .darkroom:
                        darkroomTabContent
                    case .analogPrint:
                        analogPrintTabContent
                    case .export:
                        exportTabContent
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BlixTheme.panelBg)
    }

    // MARK: - Tab 1: General

    private var generalTabContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsGroup(title: settings.t(.appearanceSection)) {
                SettingsRow(title: settings.t(.languageLabel)) {
                    ModeDial(
                        selection: $settings.language,
                        items: AppLanguage.allCases.map {
                            ModeDialItem(id: $0, title: $0.displayName)
                        },
                        style: .topBar
                    )
                }

                SettingsRowDivider()

                SettingsToggleRow(
                    title: settings.t(.showFilmstripLabel),
                    subtitle: settings.t(.showFilmstripDesc),
                    isOn: $settings.showFilmstrip
                )
            }

            SettingsGroup(title: settings.t(.feedbackSection)) {
                SettingsToggleRow(
                    title: settings.t(.enableSoundEffectsLabel),
                    subtitle: settings.t(.enableSoundEffectsDesc),
                    isOn: $settings.enableSoundEffects
                )
                .onChange(of: settings.enableSoundEffects) { _, enabled in
                    if enabled {
                        BlixFeedback.shared.play(.lightSwitch)
                    }
                }

                SettingsRowDivider()

                SettingsToggleRow(
                    title: settings.t(.enableHapticsLabel),
                    subtitle: settings.t(.enableHapticsDesc),
                    isOn: $settings.enableHaptics
                )
                .onChange(of: settings.enableHaptics) { _, enabled in
                    if enabled {
                        BlixFeedback.shared.play(.loupeClick)
                    }
                }
            }

            SettingsGroup(title: settings.t(.catalogSection)) {
                SettingsRow(
                    title: settings.t(.clearCatalogCache),
                    subtitle: settings.t(.clearCatalogCacheDesc)
                ) {
                    HStack(spacing: 8) {
                        if cacheClearedNotice {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(BlixType.bodySmall)
                                Text(settings.t(.cacheClearedMsg))
                                    .font(BlixType.bodySmall.weight(.medium))
                            }
                            .foregroundStyle(BlixTheme.pickEmerald)
                            .transition(.opacity)
                        }

                        BlixPillButton(
                            settings.t(.clearCacheBtn),
                            style: .destructive,
                            compact: true
                        ) {
                            viewModel.clearCatalogCache()
                            withAnimation(BlixMotion.resolve(BlixMotion.panel, reduceMotion: reduceMotion)) {
                                cacheClearedNotice = true
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Darkroom Engine (Live Gamut Switching Behind Standalone Window)

    private var darkroomTabContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsGroup(title: settings.t(.canvasDisplaySection)) {
                SettingsRow(
                    title: settings.t(.darkroomCanvasGamutLabel),
                    subtitle: settings.t(.darkroomCanvasGamutDesc)
                ) {
                    ModeDial(
                        selection: $settings.darkroomCanvasGamut,
                        items: DarkroomCanvasGamut.allCases.map {
                            ModeDialItem(id: $0, title: $0.displayName)
                        },
                        style: .topBar
                    )
                }
            }

            SettingsGroup(title: settings.t(.rawDecodingSection)) {
                SettingsToggleRow(
                    title: settings.t(.enableLibRawFallbackLabel),
                    subtitle: settings.t(.enableLibRawFallbackDesc),
                    isOn: $settings.enableLibRawFallback
                )

                SettingsRowDivider()

                SettingsRow(title: settings.t(.librawEngineStatusLabel)) {
                    let available = LibRawDecoder.shared.isAvailable
                    let label = available
                        ? "LibRaw \(LibRawDecoder.shared.versionString ?? "0.22")"
                        : settings.t(.librawEngineUnavailable)
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(
                                !available
                                    ? BlixTheme.mutedStone
                                    : (settings.enableLibRawFallback ? BlixTheme.pickEmerald : BlixTheme.warmStone)
                            )
                            .frame(width: 5, height: 5)
                        Text(label)
                            .blixEngraving(size: 10, tracking: 0.4)
                            .foregroundStyle(
                                available && settings.enableLibRawFallback
                                    ? BlixTheme.paperIvory.opacity(0.92)
                                    : BlixTheme.warmStone
                            )
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                    .overlay(
                        RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                            .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
                    )
                }
            }

            SettingsGroup(title: settings.t(.grainPhysicsSection)) {
                SettingsToggleRow(
                    title: settings.t(.physicsNPS),
                    subtitle: settings.t(.physicsNPSDesc),
                    isOn: $settings.enableMultiLayerNPS
                )

                SettingsRowDivider()

                SettingsToggleRow(
                    title: settings.t(.physicsCrowded),
                    subtitle: settings.t(.physicsCrowdedDesc),
                    isOn: $settings.enableCrowdedEmulsions
                )

                SettingsRowDivider()

                SettingsToggleRow(
                    title: settings.t(.physicsMTF),
                    subtitle: settings.t(.physicsMTFDesc),
                    isOn: $settings.enableEmulsionMTF
                )

                SettingsRowDivider()

                SettingsToggleRow(
                    title: settings.t(.physicsPush),
                    subtitle: settings.t(.physicsPushDesc),
                    isOn: $settings.enableExposureCoupling
                )
            }
        }
    }

    // MARK: - Tab 3: Analog Print & Metadata

    private var analogPrintTabContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsGroup(title: settings.t(.oneOfOneToggle)) {
                SettingsToggleRow(
                    title: settings.t(.defaultOneOfOneLabel),
                    subtitle: settings.t(.defaultOneOfOneDesc),
                    isOn: $settings.defaultOneOfOnePrint
                )

                SettingsRowDivider()

                SettingsToggleRow(
                    title: settings.t(.enableDevelopingTrayAnimationLabel),
                    subtitle: settings.t(.enableDevelopingTrayAnimationDesc),
                    isOn: $settings.enableDevelopingTrayAnimation
                )
            }

            SettingsGroup(title: settings.t(.settingsMetadataSection)) {
                SettingsToggleRow(
                    title: settings.t(.preserveEXIF),
                    subtitle: settings.t(.preserveEXIFDesc),
                    isOn: $settings.defaultPreserveEXIF
                )

                if settings.defaultPreserveEXIF {
                    SettingsRowDivider()

                    SettingsToggleRow(
                        title: settings.t(.stripGPS),
                        subtitle: settings.t(.stripGPSDesc),
                        isOn: $settings.defaultStripGPS
                    )
                }
            }
        }
    }

    // MARK: - Tab 4: Default Export

    private var exportTabContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsGroup(title: settings.t(.settingsDestSection)) {
                SettingsRow(title: settings.t(.defaultExportFolderLabel)) {
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: settings.defaultExportFolderPath.isEmpty ? "folder" : "folder.fill")
                                .font(BlixType.caption)
                                .foregroundStyle(
                                    settings.defaultExportFolderPath.isEmpty
                                        ? BlixTheme.warmStone
                                        : BlixTheme.paperIvory
                                )
                            Text(
                                settings.defaultExportFolderPath.isEmpty
                                    ? settings.t(.askEveryTime)
                                    : URL(fileURLWithPath: settings.defaultExportFolderPath).lastPathComponent
                            )
                            .font(BlixType.bodySmall.weight(.medium))
                            .foregroundStyle(
                                settings.defaultExportFolderPath.isEmpty
                                    ? BlixTheme.warmStone
                                    : BlixTheme.paperIvory.opacity(0.9)
                            )
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 150, alignment: .leading)

                            if !settings.defaultExportFolderPath.isEmpty {
                                Button {
                                    settings.defaultExportFolderPath = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(BlixType.caption)
                                        .foregroundStyle(BlixTheme.warmStone.opacity(0.8))
                                }
                                .buttonStyle(.plain)
                                .blixCursor(.pointingHand)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                        .overlay(
                            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                                .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
                        )

                        BlixPillButton(
                            settings.t(.chooseFolderBtn),
                            style: .subtle,
                            compact: true
                        ) {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.canCreateDirectories = true
                            if panel.runModal() == .OK, let url = panel.url {
                                settings.defaultExportFolderPath = url.path
                            }
                        }
                    }
                }

                SettingsRowDivider()

                SettingsRow(title: settings.t(.conflictPolicyLabel)) {
                    BlixSegmentedControl(
                        selection: $settings.defaultConflictPolicy,
                        options: [
                            BlixSegmentOption(value: ExportConflictPolicy.appendSuffix, title: settings.t(.conflictAppendSuffix)),
                            BlixSegmentOption(value: ExportConflictPolicy.overwrite, title: settings.t(.conflictOverwrite))
                        ],
                        accentColor: BlixTheme.paperIvory,
                        compact: true
                    )
                    .frame(width: 224)
                }
            }

            SettingsGroup(title: settings.t(.settingsFormatSection)) {
                SettingsRow(title: settings.t(.defaultResolutionLabel)) {
                    Menu {
                        ForEach(ExportResolutionOption.allCases) { opt in
                            Button {
                                settings.defaultResolutionPreset = opt
                            } label: {
                                if settings.defaultResolutionPreset == opt {
                                    Label(settings.t(opt.l10nKey), systemImage: "checkmark")
                                } else {
                                    Text(settings.t(opt.l10nKey))
                                }
                            }
                        }
                    } label: {
                        BlixMenuLabel(
                            title: settings.t(settings.defaultResolutionPreset.l10nKey),
                            isActive: settings.defaultResolutionPreset != .webHD
                        )
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }

                if settings.defaultResolutionPreset == .custom {
                    SettingsRowDivider()

                    SettingsRow(title: settings.t(.customLongEdgeLabel)) {
                        SettingsIntField(value: $settings.defaultCustomLongEdge, unit: "px")
                    }
                }

                SettingsRowDivider()

                SettingsRow(title: settings.t(.defaultColorSpaceLabel)) {
                    Menu {
                        ForEach(OutputColorSpace.allCases) { cs in
                            Button {
                                settings.defaultExportColorSpace = cs
                            } label: {
                                if settings.defaultExportColorSpace == cs {
                                    Label(cs.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(cs.rawValue)
                                }
                            }
                        }
                    } label: {
                        BlixMenuLabel(
                            title: settings.defaultExportColorSpace.rawValue,
                            isActive: settings.defaultExportColorSpace != .sRGB
                        )
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }

                SettingsRowDivider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(settings.t(.defaultQualityLabel))
                            .font(BlixType.body)
                            .foregroundStyle(BlixTheme.paperIvory.opacity(0.94))
                        Spacer()
                        Text("\(Int((settings.defaultJPEGQuality * 100).rounded()))%")
                            .blixEngraving(size: 11, tracking: 0.6)
                            .contentTransition(.numericText(value: settings.defaultJPEGQuality))
                            .foregroundStyle(BlixTheme.paperIvory)
                    }

                    BlixMiniSlider(
                        value: Binding(
                            get: { CGFloat(settings.defaultJPEGQuality) },
                            set: { settings.defaultJPEGQuality = Double($0) }
                        ),
                        range: 0.5...1.0
                    )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                SettingsRowDivider()

                SettingsToggleRow(
                    title: settings.t(.limitFileSizeLabel),
                    isOn: $settings.defaultLimitFileSize
                )

                if settings.defaultLimitFileSize {
                    SettingsRowDivider()

                    SettingsRow(title: settings.t(.maxFileSizeMBLabel)) {
                        SettingsDoubleField(value: $settings.defaultMaxFileSizeMB, unit: "MB")
                    }
                }
            }

            SettingsGroup(title: settings.t(.settingsCompanionSection)) {
                SettingsToggleRow(
                    title: settings.t(.companionExportToggle),
                    subtitle: settings.t(.companionExportDesc),
                    isOn: $settings.defaultEnableCompanionExport
                )

                if settings.defaultEnableCompanionExport {
                    SettingsRowDivider()

                    SettingsRow(title: settings.t(.companionResolutionLabel)) {
                        let companionOptions = ExportResolutionOption.allCases.filter { $0 != .custom && $0 != .original }
                        Menu {
                            ForEach(companionOptions) { opt in
                                Button {
                                    settings.defaultCompanionResolution = opt
                                } label: {
                                    if settings.defaultCompanionResolution == opt {
                                        Label(settings.t(opt.l10nKey), systemImage: "checkmark")
                                    } else {
                                        Text(settings.t(opt.l10nKey))
                                    }
                                }
                            }
                        } label: {
                            BlixMenuLabel(
                                title: settings.t(settings.defaultCompanionResolution.l10nKey),
                                isActive: true
                            )
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }

                    SettingsRowDivider()

                    SettingsToggleRow(
                        title: settings.t(.companionLimitSizeLabel),
                        isOn: $settings.defaultCompanionLimitFileSize
                    )

                    if settings.defaultCompanionLimitFileSize {
                        SettingsRowDivider()

                        SettingsRow(title: settings.t(.maxFileSizeMBLabel)) {
                            SettingsDoubleField(value: $settings.defaultCompanionMaxFileSizeMB, unit: "MB")
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Settings Design Primitives (Flat Mechanical Styling, Zero Excess Vermilion)

private struct SettingsSidebarRow: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(isSelected ? BlixTheme.paperIvory : Color.clear)
                    .frame(width: 2, height: 14)

                Image(systemName: icon)
                    .font(BlixType.body.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? BlixTheme.paperIvory : BlixTheme.warmStone)
                    .frame(width: 16)

                Text(title)
                    .font(BlixType.body.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(
                        isSelected
                            ? BlixTheme.paperIvory
                            : (isHovered ? BlixTheme.paperIvory.opacity(0.9) : BlixTheme.warmStone)
                    )
                    .lineLimit(1)

                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(
                isSelected
                    ? BlixTheme.elevatedBg
                    : (isHovered ? BlixTheme.hoverFill : Color.clear),
                in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
            )
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                    .stroke(isSelected ? BlixTheme.strongBorder : Color.clear, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        }
        .buttonStyle(.plain)
        .blixCursor(.pointingHand)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            withAnimation(BlixMotion.resolve(.easeOut(duration: 0.10), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .blixEngraving(size: 10, tracking: 0.9, uppercase: true)
                .foregroundStyle(BlixTheme.warmStone)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content()
            }
            .background(BlixTheme.cardBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusPanel))
            .overlay(
                RoundedRectangle(cornerRadius: BlixTheme.radiusPanel)
                    .stroke(BlixTheme.hairline, lineWidth: 0.75)
            )
        }
    }
}

private struct SettingsRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(BlixType.body)
                    .foregroundStyle(BlixTheme.paperIvory.opacity(0.94))

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(BlixType.bodySmall)
                        .foregroundStyle(BlixTheme.warmStone)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 10)

            control()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

private struct SettingsToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            SettingsMechanicalToggle(isOn: $isOn, accessibilityLabel: title)
        }
    }
}

private struct SettingsMechanicalToggle: View {
    @Binding var isOn: Bool
    let accessibilityLabel: String

    var body: some View {
        Toggle(accessibilityLabel, isOn: $isOn)
            .labelsHidden()
            .toggleStyle(SettingsMechanicalToggleStyle())
            .accessibilityLabel(accessibilityLabel)
    }
}

private struct SettingsMechanicalToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        ToggleBody(isOn: configuration.$isOn)
    }

    private struct ToggleBody: View {
        @Binding var isOn: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false

        var body: some View {
            Button {
                withAnimation(BlixMotion.resolve(BlixMotion.lever, reduceMotion: reduceMotion)) {
                    isOn.toggle()
                }
                BlixFeedback.shared.dialDetent()
            } label: {
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(isOn ? BlixTheme.paperIvory.opacity(0.24) : BlixTheme.recessBg)
                        .overlay(
                            Capsule()
                                .stroke(
                                    isOn
                                        ? BlixTheme.paperIvory.opacity(0.55)
                                        : (isHovered ? BlixTheme.strongBorder : BlixTheme.subtleBorder),
                                    lineWidth: 0.75
                                )
                        )

                    Circle()
                        .fill(isOn ? BlixTheme.paperBright : BlixTheme.silverInk.opacity(0.72))
                        .frame(width: 12, height: 12)
                        .padding(3)
                }
                .frame(width: 32, height: 18)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .blixCursor(.pointingHand)
            .onHover { hovering in
                isHovered = hovering
            }
        }
    }
}

private struct SettingsRowDivider: View {
    var body: some View {
        BlixHairline()
            .padding(.horizontal, 12)
    }
}

private struct SettingsIntField: View {
    @Binding var value: Int
    let unit: String

    var body: some View {
        HStack(spacing: 5) {
            TextField("", value: $value, format: .number.grouping(.never))
                .textFieldStyle(.plain)
                .labelsHidden()
                .blixEngraving(size: 11, tracking: 0.5)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(BlixTheme.paperIvory)
                .frame(width: 64)

            Text(unit)
                .blixEngraving(size: 10, tracking: 0.5)
                .foregroundStyle(BlixTheme.warmStone)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
        )
    }
}

private struct SettingsDoubleField: View {
    @Binding var value: Double
    let unit: String

    var body: some View {
        HStack(spacing: 5) {
            TextField("", value: $value, format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.plain)
                .labelsHidden()
                .blixEngraving(size: 11, tracking: 0.5)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(BlixTheme.paperIvory)
                .frame(width: 56)

            Text(unit)
                .blixEngraving(size: 10, tracking: 0.5)
                .foregroundStyle(BlixTheme.warmStone)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
        )
    }
}
