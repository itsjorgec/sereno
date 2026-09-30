// RootView — Phase 1 checkpoint (b) token gallery placeholder (DESIGN.md §12 component 26; PRD §11.10).

import DeviceKit
import FlowFormat
import FlowStore
import SimulatedBackend
import SwiftUI

/// A placeholder root view shown at Phase 1 checkpoint (b): a gallery that exercises every `DesignTokens`
/// value (typography, spacing, color, shadows) plus a `ThemePreference` picker and a footer confirming the
/// five local packages link.
///
/// This is **temporary**. Phase 1 step 6 (DESIGN.md §12 components 12–13, `Toolbar`/`Sidebar`/`Inspector`)
/// replaces this view with the real app shell.
public struct RootView: View {
    @State private var preference: ThemePreference = .system
    #if canImport(UIKit)
        @State private var canvasRendererID = LayerTreeRenderer.identifier
    #endif

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp6) {
                header
                themePicker
                typographySection
                spacingSection
                colorSection
                categoryNodeSection
                #if canImport(UIKit)
                    canvasPrototypeSection
                #endif
                footer
            }
            .padding(DesignTokens.Spacing.sp6)
        }
        .frame(minWidth: 760, minHeight: 480)
        .background(DesignTokens.Colors.surfaceSunken)
        .preferredColorScheme(preference.colorScheme)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text("Sereno")
                .font(DesignTokens.Typography.flowTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text("Phase 1 skeleton — checkpoint (b)")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
    }

    private var themePicker: some View {
        Picker("Default theme", selection: $preference) {
            ForEach(ThemePreference.allCases, id: \.self) { candidate in
                Text(candidate.rawValue.capitalized).tag(candidate)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 320)
        .accessibilityLabel("Default theme")
    }

    // MARK: Typography (DESIGN.md §2.1)

    private var typographySection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            sectionTitle("Typography — fs.xs … fs.xl")
            ForEach(Self.typographySamples, id: \.label) { sample in
                Text("\(sample.label) — The quick brown fox jumps")
                    .font(sample.font)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
        }
    }

    private static let typographySamples: [(label: String, font: Font)] = [
        ("fs.xs (10)", DesignTokens.Typography.ui(DesignTokens.Typography.fsXS)),
        ("fs.sm (11)", DesignTokens.Typography.ui(DesignTokens.Typography.fsSM)),
        ("fs.md (13)", DesignTokens.Typography.ui(DesignTokens.Typography.fsMD)),
        ("fs.lg (15)", DesignTokens.Typography.ui(DesignTokens.Typography.fsLG)),
        ("fs.xl (17)", DesignTokens.Typography.ui(DesignTokens.Typography.fsXL)),
    ]

    // MARK: Spacing (DESIGN.md §2.2)

    private var spacingSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            sectionTitle("Spacing — sp1 … sp8")
            ForEach(Self.spacingSamples, id: \.label) { sample in
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    Text(sample.label)
                        .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .frame(width: 48, alignment: .leading)
                    Rectangle()
                        .fill(DesignTokens.Colors.accent)
                        .frame(width: sample.value, height: 8)
                    Text("\(Int(sample.value)) pt")
                        .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
        }
    }

    private static let spacingSamples: [(label: String, value: CGFloat)] = [
        ("sp1", DesignTokens.Spacing.sp1),
        ("sp2", DesignTokens.Spacing.sp2),
        ("sp3", DesignTokens.Spacing.sp3),
        ("sp4", DesignTokens.Spacing.sp4),
        ("sp5", DesignTokens.Spacing.sp5),
        ("sp6", DesignTokens.Spacing.sp6),
        ("sp7", DesignTokens.Spacing.sp7),
        ("sp8", DesignTokens.Spacing.sp8),
    ]

    // MARK: Color (DESIGN.md §2.4)

    private var colorSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            sectionTitle("Color — light / dark")
            HStack(alignment: .top, spacing: DesignTokens.Spacing.sp6) {
                themedColorColumn(.light)
                themedColorColumn(.dark)
            }
        }
    }

    private func themedColorColumn(_ scheme: ColorScheme) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text(scheme == .dark ? "Dark" : "Light")
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsSM,
                    weight: DesignTokens.Typography.weightSemibold
                ))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            ForEach(Self.colorSwatches) { swatch in
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                        .fill(swatch.color(scheme))
                        .frame(width: 20, height: 20)
                        .overlay(
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                                .strokeBorder(DesignTokens.Colors.border)
                        )
                    Text(swatch.name)
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Spacer(minLength: DesignTokens.Spacing.sp4)
                    Text(scheme == .dark ? swatch.dark : swatch.light)
                        .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
        }
        .padding(DesignTokens.Spacing.sp3)
        .frame(width: 320, alignment: .leading)
        .background(DesignTokens.Colors.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .environment(\.colorScheme, scheme)
    }

    private struct ColorSwatch: Identifiable {
        let id: String
        let name: String
        let light: String
        let dark: String
        let color: (ColorScheme) -> Color
    }

    private static let colorSwatches: [ColorSwatch] = [
        .init(id: "surface", name: "surface", light: "#FFFFFF", dark: "#1E1E20") { _ in DesignTokens.Colors.surface },
        .init(id: "surfaceRaised", name: "surfaceRaised", light: "#FFFFFF", dark: "#2A2A2D") { _ in
            DesignTokens.Colors.surfaceRaised
        },
        .init(id: "surfaceSunken", name: "surfaceSunken", light: "#F2F2F7", dark: "#161618") { _ in
            DesignTokens.Colors.surfaceSunken
        },
        .init(id: "surfaceHover", name: "surfaceHover", light: "black 4%", dark: "white 6%") { _ in
            DesignTokens.Colors.surfaceHover
        },
        .init(id: "surfaceActive", name: "surfaceActive", light: "black 8%", dark: "white 10%") { _ in
            DesignTokens.Colors.surfaceActive
        },
        .init(id: "border", name: "border", light: "black 10%", dark: "white 10%") { _ in DesignTokens.Colors.border },
        .init(id: "borderStrong", name: "borderStrong", light: "black 22%", dark: "white 24%") { _ in
            DesignTokens.Colors.borderStrong
        },
        .init(id: "textPrimary", name: "textPrimary", light: "#1D1D1F", dark: "#F5F5F7") { _ in
            DesignTokens.Colors.textPrimary
        },
        .init(id: "textSecondary", name: "textSecondary", light: "(60,60,67) 60%", dark: "(235,235,245) 60%") { _ in
            DesignTokens.Colors.textSecondary
        },
        .init(id: "textTertiary", name: "textTertiary", light: "(60,60,67) 30%", dark: "(235,235,245) 30%") { _ in
            DesignTokens.Colors.textTertiary
        },
        .init(id: "textOnAccent", name: "textOnAccent", light: "#FFFFFF", dark: "#FFFFFF") { _ in
            DesignTokens.Colors.textOnAccent
        },
        .init(id: "accent", name: "accent", light: "#007AFF", dark: "#0A84FF") { _ in DesignTokens.Colors.accent },
        .init(id: "accentSoft", name: "accentSoft", light: "accent 12%", dark: "accent 20%") { scheme in
            DesignTokens.Colors.accentSoft(for: scheme)
        },
        .init(id: "danger", name: "danger", light: "#FF3B30", dark: "#FF453A") { _ in DesignTokens.Colors.danger },
        .init(id: "dangerSoft", name: "dangerSoft", light: "danger 12%", dark: "danger 20%") { _ in
            DesignTokens.Colors.dangerSoft
        },
        .init(id: "warning", name: "warning", light: "#FF9500", dark: "#FF9F0A") { _ in DesignTokens.Colors.warning },
        .init(id: "warningSoft", name: "warningSoft", light: "warning 14%", dark: "warning 22%") { _ in
            DesignTokens.Colors.warningSoft
        },
        .init(id: "success", name: "success", light: "#34C759", dark: "#30D158") { _ in DesignTokens.Colors.success },
        .init(id: "successSoft", name: "successSoft", light: "success 14%", dark: "success 20%") { _ in
            DesignTokens.Colors.successSoft
        },
        .init(id: "info", name: "info", light: "#5AC8FA", dark: "#64D2FF") { _ in DesignTokens.Colors.info },
        .init(id: "scrim", name: "scrim", light: "black 28%", dark: "black 50%") { _ in DesignTokens.Colors.scrim },
        .init(id: "catTrigger", name: "cat.trigger", light: "#FF9500", dark: "#FF9F0A") { _ in
            DesignTokens.Colors.catTrigger
        },
        .init(id: "catDevice", name: "cat.device", light: "#34C759", dark: "#30D158") { _ in
            DesignTokens.Colors.catDevice
        },
        .init(id: "catLogic", name: "cat.logic", light: "#AF52DE", dark: "#BF5AF2") { _ in
            DesignTokens.Colors.catLogic
        },
        .init(id: "catData", name: "cat.data", light: "#5856D6", dark: "#5E5CE6") { _ in DesignTokens.Colors.catData },
        .init(id: "catIO", name: "cat.io", light: "#32ADE6", dark: "#64D2FF") { _ in DesignTokens.Colors.catIO },
        .init(id: "gridDot", name: "gridDot", light: "black 10%", dark: "white 8%") { _ in
            DesignTokens.Colors.gridDot
        },
        .init(id: "edge", name: "edge", light: "black 28%", dark: "white 28%") { _ in DesignTokens.Colors.edge },
        .init(id: "jsonKey", name: "json.key", light: "#7A3E9D", dark: "#D0A8FF") { _ in DesignTokens.Colors.jsonKey },
        .init(id: "jsonString", name: "json.string", light: "#C41A16", dark: "#FF8170") { _ in
            DesignTokens.Colors.jsonString
        },
        .init(id: "jsonNumber", name: "json.number", light: "#1C00CF", dark: "#D9C97C") { _ in
            DesignTokens.Colors.jsonNumber
        },
        .init(id: "jsonBool", name: "json.bool", light: "#AA0D91", dark: "#FF7AB2") { _ in
            DesignTokens.Colors.jsonBool
        },
        .init(id: "jsonNull", name: "json.null", light: "#8E8E93", dark: "#98989D") { _ in
            DesignTokens.Colors.jsonNull
        },
    ]

    // MARK: Node anatomy by category (DESIGN.md §3)

    private var categoryNodeSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            sectionTitle("Node anatomy (§3) by category")
            ForEach(Self.categorySamples, id: \.name) { sample in
                categoryNodeCard(name: sample.name, subtitle: sample.subtitle)
            }
        }
    }

    private static let categorySamples: [(name: String, subtitle: String)] = [
        ("trigger", "device_event, schedule, webhook"),
        ("device", "device_action"),
        ("logic", "condition, delay, send_to_flow"),
        ("data", "transform, store"),
        ("io", "http_request, notify"),
    ]

    private func categoryNodeCard(name: String, subtitle: String) -> some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(DesignTokens.Colors.category(name))
                .frame(width: DesignTokens.Metrics.nodeStripeWidth)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                Text(name.capitalized)
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsMD,
                        weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(subtitle)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
            }
            .padding(DesignTokens.Spacing.sp3)
            Spacer(minLength: 0)
        }
        .frame(width: DesignTokens.Metrics.nodeWidth, height: DesignTokens.Metrics.nodeMinHeight)
        .background(DesignTokens.Colors.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.node))
        .tokenShadow(.node)
    }

    // MARK: Canvas prototype (ADR 0015)

    #if canImport(UIKit)
        private var canvasPrototypeSection: some View {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                sectionTitle("Canvas prototype")
                if let fixture = Self.canvasFixture {
                    Picker("Renderer", selection: $canvasRendererID) {
                        ForEach(CanvasRenderers.all.map { ($0.identifier, $0.displayName) }, id: \.0) { entry in
                            Text(entry.1).tag(entry.0)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 420)
                    CanvasHarnessRepresentable(.interactive(rendererID: canvasRendererID, fixture: fixture))
                        .frame(height: 600)
                } else {
                    Text("Launch with scripts/perf-canvas.sh --interactive to try the canvas prototypes.")
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
        }

        private static var canvasFixture: URL? {
            PerfCanvasLaunch.parse(CommandLine.arguments, environment: ProcessInfo.processInfo.environment).fixture
        }
    #endif

    // MARK: Footer — linked modules

    private var footer: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            sectionTitle("Linked modules")
            Text("FlowUI.moduleName = \(FlowUI.moduleName)")
            Text("FlowFormat.formatIdentifier = \(FlowFormat.formatIdentifier)")
            Text("FlowStore.schemaVersion = \(FlowStore.schemaVersion)")
            Text("DeviceKit.homeKitBackendID = \(DeviceKit.homeKitBackendID)")
            Text("SimulatedBackend.defaultID = \(SimulatedBackend.defaultID)")
        }
        .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .padding(.bottom, DesignTokens.Spacing.sp6)
    }

    // MARK: Shared

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(DesignTokens.Typography.ui(
                DesignTokens.Typography.fsSM,
                weight: DesignTokens.Typography.weightSemibold
            ))
            .foregroundStyle(DesignTokens.Colors.textSecondary)
    }
}

#Preview {
    RootView()
}
