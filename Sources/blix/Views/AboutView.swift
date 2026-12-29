import SwiftUI
import AppKit

/// Flat-modern 35mm film-box-back technical data sheet for the standalone About window (§3.9).
struct AboutView: View {
    @ObservedObject var settings: AppSettings

    private static let appIconImage: NSImage? = AppResources.appIconImage()

    private var lotCode: String {
        let shortVer = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let shortVer, !shortVer.isEmpty {
            return "v\(shortVer)"
        }
        return "DEV"
    }

    private var buildNumber: String? {
        let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let build, !build.isEmpty, build != lotCode.replacingOccurrences(of: "v", with: "") else {
            return nil
        }
        return build
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top film-carton identity header (flat Top Plate + single vermilion registration bar)
            HStack(alignment: .center, spacing: 14) {
                HStack(spacing: 10) {
                    Rectangle()
                        .fill(BlixTheme.vermilion)
                        .frame(width: 3, height: 42)

                    if let icon = Self.appIconImage {
                        Image(nsImage: icon)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 40, height: 40)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        Text("BLIX LAB")
                            .blixEngraving(size: 15, tracking: 1.5, uppercase: true)
                            .foregroundStyle(BlixTheme.paperIvory)

                        Text(settings.t(.aboutExpBadge))
                            .blixEngraving(size: 10, tracking: 0.6)
                            .foregroundStyle(BlixTheme.rebateInk)
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .frame(height: 18)
                            .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusTight))
                            .overlay(
                                RoundedRectangle(cornerRadius: BlixTheme.radiusTight)
                                    .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
                            )
                    }

                    Text(settings.t(.aboutEngineSubtitle))
                        .font(BlixType.body)
                        .foregroundStyle(BlixTheme.silverInk)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .blixTopPlate()

            BlixHairline()

            // Film-Box-Back Technical Data Sheet
            VStack(alignment: .leading, spacing: 14) {
                // Spec strip: LOT / ISO / 36 EXP + flat monochrome DX matrix
                HStack(spacing: 8) {
                    specBox(
                        label: settings.t(.aboutLotLabel),
                        value: lotCode,
                        valueColor: BlixTheme.paperIvory
                    )
                    specBox(
                        label: settings.t(.aboutIsoLabel),
                        value: "50–3200",
                        valueColor: BlixTheme.rebateInk
                    )
                    dxMatrixBlock
                }

                // Hairline technical specification grid
                VStack(spacing: 0) {
                    dataSheetRow(
                        label: settings.t(.aboutLotLabel),
                        value: buildNumber.map { "\(lotCode) (\($0))" } ?? lotCode,
                        valueColor: BlixTheme.paperIvory
                    )
                    BlixHairline()
                    dataSheetRow(
                        label: settings.t(.aboutFormatLabel),
                        value: "35MM · \(settings.t(.aboutExpBadge))",
                        valueColor: BlixTheme.silverInk
                    )
                    BlixHairline()
                    dataSheetRow(
                        label: settings.t(.aboutProcessLabel),
                        value: "C-41 · ECN-2 · E-6 · B&W",
                        valueColor: BlixTheme.silverInk
                    )
                    BlixHairline()
                    dataSheetRow(
                        label: settings.t(.aboutEngineLabel),
                        value: "METAL 48³ HDR · P3",
                        valueColor: BlixTheme.silverInk
                    )
                }
                .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
                .overlay(
                    RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                        .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
                )

                Text(settings.t(.aboutDesignPrinciple))
                    .font(BlixType.bodySmall.weight(.medium))
                    .foregroundStyle(BlixTheme.paperIvory.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)

                BlixHairline()

                HStack(alignment: .center, spacing: 8) {
                    Text(settings.t(.aboutFooterNote))
                        .font(BlixType.caption)
                        .foregroundStyle(BlixTheme.warmStone)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 8)

                    Text("© 2026 BLIX")
                        .blixEngraving(size: 10, tracking: 0.5)
                        .foregroundStyle(BlixTheme.mutedStone)
                        .fixedSize()
                }
            }
            .padding(20)
            .background(BlixTheme.panelBg)
        }
        .frame(width: 380)
        .background(BlixTheme.panelBg)
        .preferredColorScheme(.dark)
    }

    private func specBox(label: String, value: String, valueColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Group {
                if label.containsCJK {
                    Text(label)
                        .font(BlixType.caption.weight(.semibold))
                        .tracking(0.5)
                } else {
                    Text(label)
                        .blixEngraving(size: 10, tracking: 0.6, uppercase: true)
                }
            }
            .foregroundStyle(BlixTheme.warmStone)

            Text(value)
                .blixEngraving(size: 13, tracking: 0.4)
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
        )
    }

    /// Flat monochrome 6x2 DX cassette coding matrix (pure geometric flat squares, zero textures).
    private var dxMatrixBlock: some View {
        let cells: [Bool] = [
            true,  false, true,  true,  false, true,
            true,  true,  false, true,  true,  false
        ]
        return VStack(spacing: 3) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(0..<6, id: \.self) { col in
                        let active = cells[row * 6 + col]
                        RoundedRectangle(cornerRadius: 1)
                            .fill(active ? BlixTheme.silverInk.opacity(0.65) : BlixTheme.obsidianBg)
                            .frame(width: 9, height: 11)
                            .overlay(
                                RoundedRectangle(cornerRadius: 1)
                                    .stroke(BlixTheme.hairline, lineWidth: 0.5)
                            )
                    }
                }
            }
        }
        .padding(7)
        .background(BlixTheme.recessBg, in: RoundedRectangle(cornerRadius: BlixTheme.radiusControl))
        .overlay(
            RoundedRectangle(cornerRadius: BlixTheme.radiusControl)
                .stroke(BlixTheme.subtleBorder, lineWidth: 0.75)
        )
        .accessibilityHidden(true)
    }

    private func dataSheetRow(label: String, value: String, valueColor: Color) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Group {
                if label.containsCJK {
                    Text(label)
                        .font(BlixType.caption.weight(.semibold))
                        .tracking(0.4)
                } else {
                    Text(label)
                        .blixEngraving(size: 10, tracking: 0.5, uppercase: true)
                }
            }
            .foregroundStyle(BlixTheme.warmStone)
            .frame(width: 76, alignment: .leading)

            BlixHairline(axis: .vertical)
                .frame(height: 14)

            Text(value)
                .blixEngraving(size: 11, tracking: 0.35)
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 30)
    }
}
