// DesignTokensTests — table-driven checks that `DesignTokens` matches docs/DESIGN.md §2 and that every
// `Colors` token has exactly one matching colorset in Sources/FlowUI/Resources/Colors.xcassets (and vice
// versa: no orphan colorsets).

@testable import FlowEngine
import FlowUI
import Foundation
import SwiftUI
import Testing

@Suite("DesignTokens")
struct DesignTokensTests {
    // MARK: Asset catalog fixture

    /// Every `DesignTokens.Colors` token name, exactly as it must appear as a `<name>.colorset` directory.
    static let tokenNames: [String] = [
        "surface", "surfaceRaised", "surfaceSunken", "surfaceHover", "surfaceActive",
        "border", "borderStrong",
        "textPrimary", "textSecondary", "textTertiary", "textOnAccent",
        "accent", "accentSoft",
        "danger", "dangerSoft", "warning", "warningSoft", "success", "successSoft", "info", "infoSoft",
        "scrim",
        "catTrigger", "catDevice", "catLogic", "catData", "catIO",
        "gridDot", "edge",
        "jsonKey", "jsonString", "jsonNumber", "jsonBool", "jsonNull",
    ]

    /// Locates `Sources/FlowUI/Resources/Colors.xcassets` relative to this test file, via `#filePath`, so the
    /// test does not depend on `Bundle.module` (which requires a full SwiftPM resource build).
    static let colorsCatalogURL: URL = {
        let testFile = URL(fileURLWithPath: #filePath)
        let packageRoot = testFile
            .deletingLastPathComponent() // DesignTokensTests.swift -> FlowUITests/
            .deletingLastPathComponent() // FlowUITests/ -> Tests/
            .deletingLastPathComponent() // Tests/ -> Packages/FlowUI/
        return packageRoot.appendingPathComponent("Sources/FlowUI/Resources/Colors.xcassets")
    }()

    static func colorsetJSON(named name: String) throws -> [String: Any] {
        let url = colorsCatalogURL.appendingPathComponent("\(name).colorset/Contents.json")
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data)
        return (object as? [String: Any]) ?? [:]
    }

    static func hex(from colorEntry: [String: Any]) -> String {
        guard let color = colorEntry["color"] as? [String: Any],
              let components = color["components"] as? [String: String]
        else {
            return ""
        }
        func byte(_ key: String) -> String {
            let raw = components[key] ?? "0x00"
            return String(raw.dropFirst(2)).uppercased()
        }
        return "#\(byte("red"))\(byte("green"))\(byte("blue"))"
    }

    // MARK: Catalog completeness (no missing / no orphan colorsets)

    @Test(arguments: tokenNames)
    func everyTokenHasATwoAppearanceColorset(name: String) throws {
        let json = try Self.colorsetJSON(named: name)
        let colors = json["colors"] as? [[String: Any]] ?? []
        #expect(colors.count == 2, "\(name).colorset should declare exactly two appearances (light + dark)")

        let dark = colors.filter { entry in
            let appearances = entry["appearances"] as? [[String: String]] ?? []
            return appearances.contains { $0["value"] == "dark" }
        }
        #expect(dark.count == 1, "\(name).colorset should have exactly one dark appearance")
    }

    @Test func noOrphanColorsets() throws {
        let entries = try FileManager.default.contentsOfDirectory(atPath: Self.colorsCatalogURL.path)
        let colorsetNames = entries
            .filter { $0.hasSuffix(".colorset") }
            .map { String($0.dropLast(".colorset".count)) }
        #expect(Set(colorsetNames) == Set(Self.tokenNames))
    }

    // MARK: Hex spot checks (DESIGN.md §2.4)

    /// One DESIGN.md §2.4 hex spot-check fixture (a struct, not a tuple, to stay under SwiftLint's
    /// `large_tuple` limit).
    struct HexFixture {
        let name: String
        let light: String
        let dark: String
    }

    @Test(
        arguments: [
            HexFixture(name: "surface", light: "#FFFFFF", dark: "#1E1E20"),
            HexFixture(name: "danger", light: "#FF3B30", dark: "#FF453A"),
            HexFixture(name: "catLogic", light: "#AF52DE", dark: "#BF5AF2"),
        ]
    )
    func hexValuesMatchDesignSpec(fixture: HexFixture) throws {
        let json = try Self.colorsetJSON(named: fixture.name)
        let colors = json["colors"] as? [[String: Any]] ?? []
        #expect(colors.count == 2)
        #expect(Self.hex(from: colors[0]) == fixture.light)
        #expect(Self.hex(from: colors[1]) == fixture.dark)
    }

    // MARK: Spacing / Metrics / PaneLimits spot checks (DESIGN.md §2.2)

    @Test func spacingMatchesDesignSpec() {
        #expect(DesignTokens.Spacing.sp1 == 4)
        #expect(DesignTokens.Spacing.sp2 == 8)
        #expect(DesignTokens.Spacing.sp3 == 12)
        #expect(DesignTokens.Spacing.sp4 == 16)
        #expect(DesignTokens.Spacing.sp5 == 20)
        #expect(DesignTokens.Spacing.sp6 == 24)
        #expect(DesignTokens.Spacing.sp7 == 32)
        #expect(DesignTokens.Spacing.sp8 == 40)
    }

    @Test func metricsMatchDesignSpec() {
        #expect(DesignTokens.Metrics.nodeWidth == 280)
        #expect(DesignTokens.Metrics.nodeMinHeight == 56)
        #expect(DesignTokens.Metrics.nodeStripeWidth == 4)
        #expect(DesignTokens.Metrics.portSize == 10)
        #expect(DesignTokens.Metrics.portHitSize == 24)
        #expect(DesignTokens.Metrics.edgeWidth == 2)
        #expect(DesignTokens.Metrics.gridSnap == 8)
        #expect(DesignTokens.Metrics.gridDot == 24)
        #expect(DesignTokens.Metrics.zoomMin == 0.10)
        #expect(DesignTokens.Metrics.zoomMax == 3.00)
        #expect(DesignTokens.Metrics.toolbarHeight == 44)
        #expect(DesignTokens.Metrics.sidebarWidth == 240)
        #expect(DesignTokens.Metrics.inspectorWidth == 380)
        #expect(DesignTokens.Metrics.drawerHeight == 260)
        #expect(DesignTokens.Metrics.minimapSize == CGSize(width: 180, height: 120))
        #expect(DesignTokens.Metrics.rowHeight == 28)
        #expect(DesignTokens.Metrics.detailPanelWidth == 380)
        #expect(DesignTokens.Metrics.sheetWidth == 440)
        #expect(DesignTokens.Metrics.settingsNavWidth == 190)
        #expect(DesignTokens.Metrics.paletteWidth == 560)
        #expect(DesignTokens.Metrics.paletteTopFraction == 0.16)
        #expect(DesignTokens.Metrics.minimumWindow == CGSize(width: 900, height: 600))
        #expect(DesignTokens.Metrics.denseControlHeight == 22)
        #expect(DesignTokens.Metrics.dotSize == DesignTokens.Spacing.sp2)
        #expect(DesignTokens.Metrics.hairline == 1)
        #expect(DesignTokens.Metrics.dashboardRowHeight == 60)
        #expect(DesignTokens.Metrics.dashboardEditorWidth == 960)
        #expect(DesignTokens.Metrics.dashboardEditorHeight == 720)
    }

    @Test func paneLimitsMatchDesignSpec() {
        #expect(DesignTokens.Metrics.PaneLimits.sidebar == 200 ... 360)
        #expect(DesignTokens.Metrics.PaneLimits.inspector == 300 ... 560)
        #expect(DesignTokens.Metrics.PaneLimits.drawerMin == 160)
        #expect(DesignTokens.Metrics.PaneLimits.drawerMaxFraction == 0.6)
    }

    // MARK: Motion (DESIGN.md §2.3)

    @Test func reduceMotionCollapsesToOneMillisecond() {
        let animation = DesignTokens.Motion.animation(DesignTokens.Motion.base, reduceMotion: true)
        let expected = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.001)
        #expect(animation == expected)
    }

    @Test func fullMotionKeepsRequestedDuration() {
        let animation = DesignTokens.Motion.animation(DesignTokens.Motion.slow, reduceMotion: false)
        let expected = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: DesignTokens.Motion.slow)
        #expect(animation == expected)
    }

    // MARK: ThemePreference (DESIGN.md §10)

    @Test func themePreferenceColorSchemeMapping() {
        #expect(ThemePreference.system.colorScheme == nil)
        #expect(ThemePreference.light.colorScheme == .light)
        #expect(ThemePreference.dark.colorScheme == .dark)
    }

    // MARK: Colors.category (DESIGN.md §2.4, §3)

    @Test func typedCategoryOverloadMatchesStringMapping() {
        for category in ActionCategory.allCases {
            #expect(DesignTokens.Colors.category(category) == DesignTokens.Colors.category(category.rawValue))
        }
    }

    /// The system table look the Data grid draws by hand (D-102), measured from the Devices table.
    @Test func tableLookMatchesTheSystemTable() {
        typealias Look = DesignTokens.Metrics.TableLook
        #expect(Look.headerHeight == 40)
        #expect(Look.rowHeight == DesignTokens.Metrics.rowHeight)
        #expect(Look.leadingInset == 34)
        #expect(Look.separatorInset == Look.leadingInset)
        #expect(Look.rowInset == DesignTokens.Spacing.sp4)
        #expect(Look.rowInset < Look.leadingInset)
        #expect(Look.headerTitleOffset == DesignTokens.Spacing.sp1)
        #expect(Look.chevronSize == 9)
    }

    @Test func categoryFallsBackForUnknownNames() {
        #expect(DesignTokens.Colors.category("nonsense") == DesignTokens.Colors.textTertiary)
    }
}
