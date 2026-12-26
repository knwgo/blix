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
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: SettingsTab = .general
    @State private var cacheClearedNotice = false

    private static let appIconImage: NSImage? = AppResources.appIconImage()

    private var appVersionLabel: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        if let ver, !ver.isEmpty {
            return "Blix v\(ver)"
        }
        return "Blix"
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar

            Rectangle()
                .fill(BlixTheme.hairline)
                .frame(width: 1)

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

    // MARK: - Left Navigation Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let icon = Self.appIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 18, height: 18)
                } else {
                    Circle()
                        .fill(BlixTheme.safelightAmber)
                        .frame(width: 8, height: 8)
                }
                Text(settings.t(.settingsTitle))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(BlixTheme.paperIvory)
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 14)

            VStack(spacing: 3) {
                ForEach(SettingsTab.allCases) { tab in
                    SettingsSidebarRow(
                        title: settings.t(tab.titleKey),
                        icon: tab.icon,
                        isSelected: selectedTab == tab
                    ) {
                        withAnimation(.easeOut(duration: 0.14)) {
                            selectedTab = tab
                        }
                    }
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            Text(appVersionLabel)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(BlixTheme.warmStone.opacity(0.48))
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        }
        .frame(width: 176)
        .frame(maxHeight: .infinity)
        .background(BlixTheme.obsidianBg)
    }

    // MARK: - Right Detail Pane

    private var detailPane: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.t(selectedTab.titleKey))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(BlixTheme.paperIvory)
                    Text(settings.t(selectedTab.subtitleKey))
                        .font(.system(size: 11))
                        .foregroundStyle(BlixTheme.warmStone)
                        .lineLimit(1)
                }

                Spacer()

                BlixPillButton(
                    settings.t(.done),
                    style: .subtle,
                    compact: true
                ) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)

            Rectangle()
                .fill(BlixTheme.hairline)
                .frame(height: 1)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 18) {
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
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BlixTheme.panelBg)
    }

    // MARK: - Tab 1: General

    private var generalTabContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(title: settings.t(.appearanceSection)) {
                SettingsRow(title: settings.t(.languageLabel)) {
                    BlixSegmentedControl(
                        selection: $settings.language,
                        options: AppLanguage.allCases.map {
                            BlixSegmentOption(value: $0, title: $0.displayName)
                        },
                        accentColor: BlixTheme.safelightAmber,
                        compact: true
                    )
                    .frame(width: 176)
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
                                    .font(.system(size: 11))
                                Text(settings.t(.cacheClearedMsg))
                                    .font(.system(size: 11, weight: .medium))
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
                            withAnimation(.easeOut(duration: 0.18)) {
                                cacheClearedNotice = true
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Darkroom Engine (Canvas Gamut, RAW Decoding & Grain Physics)

    private var darkroomTabContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(title: settings.t(.canvasDisplaySection)) {
                SettingsRow(
                    title: settings.t(.darkroomCanvasGamutLabel),
                    subtitle: settings.t(.darkroomCanvasGamutDesc)
                ) {
                    BlixSegmentedControl(
                        selection: $settings.darkroomCanvasGamut,
                        options: DarkroomCanvasGamut.allCases.map {
                            BlixSegmentOption(value: $0, title: $0.displayName)
                        },
                        accentColor: BlixTheme.safelightAmber,
                        compact: true
                    )
                    .frame(width: 192)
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
                    HStack(spacing: 6) {
                        Circle()
                            .fill(
                                !available
                                    ? BlixTheme.warmStone.opacity(0.45)
                                    : (settings.enableLibRawFallback ? BlixTheme.pickEmerald : BlixTheme.warmStone.opacity(0.6))
                            )
                            .frame(width: 6, height: 6)
                        Text(label)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(
                                available && settings.enableLibRawFallback
                                    ? BlixTheme.paperIvory.opacity(0.88)
                                    : BlixTheme.warmStone
                            )
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(BlixTheme.recessBg, in: Capsule())
                    .overlay(Capsule().stroke(BlixTheme.subtleBorder, lineWidth: 0.75))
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
        VStack(alignment: .leading, spacing: 18) {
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
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(title: settings.t(.settingsDestSection)) {
                SettingsRow(title: settings.t(.defaultExportFolderLabel)) {
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: settings.defaultExportFolderPath.isEmpty ? "folder" : "folder.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(
                                    settings.defaultExportFolderPath.isEmpty
                                        ? BlixTheme.warmStone
                                        : BlixTheme.safelightAmber
                                )
                            Text(
                                settings.defaultExportFolderPath.isEmpty
                                    ? settings.t(.askEveryTime)
                                    : URL(fileURLWithPath: settings.defaultExportFolderPath).lastPathComponent
                            )
                            .font(.system(size: 11, weight: .medium))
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
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(BlixTheme.warmStone.opacity(0.8))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(BlixTheme.subtleBorder, lineWidth: 0.75))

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
                        accentColor: BlixTheme.safelightAmber,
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
                    .menuStyle(.borderlessButton)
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
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }

                SettingsRowDivider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(settings.t(.defaultQualityLabel))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(BlixTheme.paperIvory.opacity(0.94))
                        Spacer()
                        Text("\(Int((settings.defaultJPEGQuality * 100).rounded()))%")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(BlixTheme.safelightAmber)
                    }

                    BlixMiniSlider(
                        value: Binding(
                            get: { CGFloat(settings.defaultJPEGQuality) },
                            set: { settings.defaultJPEGQuality = Double($0) }
                        ),
                        range: 0.5...1.0
                    )
                }
                .padding(.horizontal, 14)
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
                        .menuStyle(.borderlessButton)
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

// MARK: - Settings Design Primitives

private struct SettingsSidebarRow: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(isSelected ? BlixTheme.safelightAmber : Color.clear)
                    .frame(width: 2.5, height: 14)

                Image(systemName: icon)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? BlixTheme.safelightAmber : BlixTheme.warmStone)
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(
                        isSelected
                            ? BlixTheme.paperIvory
                            : (isHovered ? BlixTheme.paperIvory.opacity(0.9) : BlixTheme.warmStone)
                    )
                    .lineLimit(1)

                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                isSelected
                    ? BlixTheme.elevatedBg
                    : (isHovered ? BlixTheme.hoverFill : Color.clear),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.10)) {
                isHovered = hovering
            }
        }
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(BlixTheme.warmStone)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content()
            }
            .background(BlixTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.white.opacity(0.055), lineWidth: 0.75)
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
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(BlixTheme.paperIvory.opacity(0.94))

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(BlixTheme.warmStone)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 10)

            control()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10.5)
    }
}

private struct SettingsToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(BlixTheme.safelightAmber)
        }
    }
}

private struct SettingsRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(BlixTheme.hairline)
            .frame(height: 1)
            .padding(.horizontal, 14)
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
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .foregroundStyle(BlixTheme.paperIvory)
                .frame(width: 64)

            Text(unit)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(BlixTheme.warmStone)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(BlixTheme.subtleBorder, lineWidth: 0.75))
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
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .foregroundStyle(BlixTheme.paperIvory)
                .frame(width: 56)

            Text(unit)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(BlixTheme.warmStone)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(BlixTheme.subtleBorder, lineWidth: 0.75))
    }
}
