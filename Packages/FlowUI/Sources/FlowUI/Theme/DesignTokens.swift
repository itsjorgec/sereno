// DesignTokens — semantic design tokens mirroring docs/DESIGN.md §2 (DESIGN.md §12 component 26
// "Theme / DesignTokens").
//
// Design notes:
// - Every token here has a matching entry in `docs/DESIGN.md` §2. Color tokens additionally have a colorset
//   in `Sources/FlowUI/Resources/Colors.xcassets` with an explicit light + dark appearance (docs/PRD.md §11.10
//   "defined once in an Asset Catalog and mirrored in DESIGN.md").
// - `mockups/shared/tokens.css` is the Phase 0 mirror of the same tokens. Where the two disagree, DESIGN.md
//   wins (its own header note says so); the FlowUI Phase 1 report lists every place they differ.
// - SwiftUI only, no UIKit/AppKit import, so this file compiles identically for `swift build` (macOS) and the
//   Catalyst app target.

import FlowEngine
import SwiftUI

/// Namespace for the app's semantic design tokens (DESIGN.md §2; component 26 "Theme / DesignTokens").
public enum DesignTokens {}

// MARK: - Typography (DESIGN.md §2.1)

public extension DesignTokens {
    /// Font sizes, line heights, weights, and font-construction helpers (DESIGN.md §2.1).
    enum Typography {
        /// `fs.xs` — port labels, badges (DESIGN.md §2.1).
        public static let fsXS: CGFloat = 10
        /// `fs.sm` — subtitles, meta, section headers, inspector labels (DESIGN.md §2.1).
        public static let fsSM: CGFloat = 11
        /// `fs.md` — body, node names, controls (DESIGN.md §2.1).
        public static let fsMD: CGFloat = 13
        /// `fs.lg` — panel titles (DESIGN.md §2.1).
        public static let fsLG: CGFloat = 15
        /// `fs.xl` — Flow title (DESIGN.md §2.1).
        public static let fsXL: CGFloat = 17

        /// `lh.tight` — tight line-height multiplier (DESIGN.md §2.1).
        public static let lineHeightTight: CGFloat = 1.2
        /// `lh.normal` — normal line-height multiplier (DESIGN.md §2.1).
        public static let lineHeightNormal: CGFloat = 1.45

        /// `fw.regular` (DESIGN.md §2.1).
        public static let weightRegular: Font.Weight = .regular
        /// `fw.medium` (DESIGN.md §2.1).
        public static let weightMedium: Font.Weight = .medium
        /// `fw.semibold` (DESIGN.md §2.1).
        public static let weightSemibold: Font.Weight = .semibold
        /// `fw.bold` (DESIGN.md §2.1).
        public static let weightBold: Font.Weight = .bold

        /// `font.ui` — the system font (DESIGN.md §2.1 "everything") at `size`/`weight`.
        public static func ui(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
            .system(size: size, weight: weight)
        }

        /// `font.mono` — the system monospaced font (DESIGN.md §2.1 "templates, JSON, slugs, IDs") at `size`.
        public static func mono(_ size: CGFloat) -> Font {
            .system(size: size, design: .monospaced)
        }

        /// Body text: `fs.md` regular (DESIGN.md §2.1).
        public static let body: Font = ui(fsMD)
        /// Node/inspector subtitle text: `fs.sm` regular (DESIGN.md §2.1, §3 node subtitle).
        public static let subtitle: Font = ui(fsSM)
        /// Panel title: `fs.lg` semibold (DESIGN.md §2.1; §8 inspector header name).
        public static let panelTitle: Font = ui(fsLG, weight: weightSemibold)
        /// Flow title: `fs.xl` semibold (DESIGN.md §2.1).
        public static let flowTitle: Font = ui(fsXL, weight: weightSemibold)
        /// Port label: `fs.xs` medium (DESIGN.md §2.1; §3 port labels).
        public static let portLabel: Font = ui(fsXS, weight: weightMedium)
        /// Template editor text: mono 12 pt (DESIGN.md §8 "Template editor: monospace 12 pt").
        public static let template: Font = mono(12)
    }
}

// MARK: - Spacing (DESIGN.md §2.2)

public extension DesignTokens {
    /// Spacing scale on the 4 pt grid.
    ///
    /// DESIGN.md §2.2 labels this row `sp.1…10` but only lists eight values (4, 8, 12, 16, 20, 24, 32, 40);
    /// `mockups/shared/tokens.css` names them non-sequentially too (`--sp-1`…`--sp-6`, then `--sp-8`, `--sp-10`,
    /// skipping 7 and 9). Neither source has ten distinct values, so this enum names them sequentially
    /// `sp1`…`sp8` instead of preserving either numbering — see the Phase 1 FlowUI report for the flag.
    enum Spacing {
        /// `sp.1` = 4 (DESIGN.md §2.2).
        public static let sp1: CGFloat = 4
        /// `sp.2` = 8 (DESIGN.md §2.2).
        public static let sp2: CGFloat = 8
        /// `sp.3` = 12 (DESIGN.md §2.2).
        public static let sp3: CGFloat = 12
        /// `sp.4` = 16 (DESIGN.md §2.2).
        public static let sp4: CGFloat = 16
        /// `sp.5` = 20 (DESIGN.md §2.2).
        public static let sp5: CGFloat = 20
        /// `sp.6` = 24 (DESIGN.md §2.2).
        public static let sp6: CGFloat = 24
        /// Seventh spacing step = 32 (DESIGN.md §2.2 table, unlabeled between `sp.6` and the last value).
        public static let sp7: CGFloat = 32
        /// Eighth (last) spacing step = 40 (DESIGN.md §2.2 table).
        public static let sp8: CGFloat = 40
    }
}

// MARK: - Radius (DESIGN.md §2.2)

public extension DesignTokens {
    /// Corner radii (DESIGN.md §2.2).
    enum Radius {
        /// `r.node` — node cards (DESIGN.md §2.2, §3).
        public static let node: CGFloat = 10
        /// `r.panel` — panels, popovers, menus (DESIGN.md §2.2).
        public static let panel: CGFloat = 8
        /// `r.control` — controls (DESIGN.md §2.2).
        public static let control: CGFloat = 6
        /// `r.pill` — pills (DESIGN.md §2.2).
        public static let pill: CGFloat = 4
    }
}

// MARK: - Metrics (DESIGN.md §2.2)

public extension DesignTokens {
    /// Canvas, chrome, and pane metrics (DESIGN.md §2.2; pane limits per DESIGN.md §2.2 "Pane limits" and D-19).
    enum Metrics {
        /// `node.w` (DESIGN.md §2.2).
        public static let nodeWidth: CGFloat = 280
        /// `node.minH` (DESIGN.md §2.2).
        public static let nodeMinHeight: CGFloat = 56
        /// `node.stripeW` (DESIGN.md §2.2, §3).
        public static let nodeStripeWidth: CGFloat = 4
        /// `port.size` — visual port ring diameter (DESIGN.md §2.2, §3).
        public static let portSize: CGFloat = 10
        /// `port.hit` — port hit-target diameter (DESIGN.md §2.2, §3).
        public static let portHitSize: CGFloat = 24
        /// `edge.w` (DESIGN.md §2.2, §4).
        public static let edgeWidth: CGFloat = 2
        /// `grid.snap` — snap-to-grid step (DESIGN.md §2.2, §5).
        public static let gridSnap: CGFloat = 8
        /// `grid.dot` — visual dot-grid pitch at 100% zoom (DESIGN.md §2.2).
        public static let gridDot: CGFloat = 24
        /// `zoom.min` (DESIGN.md §2.2, §5).
        public static let zoomMin: CGFloat = 0.10
        /// `zoom.max` (DESIGN.md §2.2, §5).
        public static let zoomMax: CGFloat = 3.00
        /// `toolbar.h` (DESIGN.md §2.2).
        public static let toolbarHeight: CGFloat = 44
        /// The search field's width in every section list-page header (D-78).
        public static let sectionSearchWidth: CGFloat = 200
        /// The colour swatch that stands for a Color reading in the Devices table (D-80).
        public static let readingSwatchSize: CGFloat = 12
        /// Below this table width the Devices table drops its Type column and the "N unreachable" chip shortens to
        /// the glyph and N (D-82; mockup 05 "Narrow window").
        public static let devicesNarrowWidth: CGFloat = 1100

        /// Devices table column widths (D-80; mockup 05 option A at 1 400 pt). `min` keeps the header readable;
        /// Controls fits a light's four readings at `ideal`; Readings takes what is left.
        public enum DeviceColumns {
            public static let nameMin: CGFloat = 140
            public static let nameIdeal: CGFloat = 212
            public static let roomMin: CGFloat = 90
            public static let roomIdeal: CGFloat = 116
            public static let typeMin: CGFloat = 80
            public static let typeIdeal: CGFloat = 128
            public static let controlsMin: CGFloat = 120
            public static let controlsIdeal: CGFloat = 240
            public static let readingsMin: CGFloat = 160
            public static let readingsIdeal: CGFloat = 360
            public static let lastSeenMin: CGFloat = 100
            public static let lastSeenIdeal: CGFloat = 184
        }

        /// `sidebar.w` default width (DESIGN.md §2.2, §10).
        public static let sidebarWidth: CGFloat = 240
        /// `inspector.w` default width (DESIGN.md §2.2, §8).
        public static let inspectorWidth: CGFloat = 380
        /// `drawer.h` default height (DESIGN.md §2.2, §9).
        public static let drawerHeight: CGFloat = 260
        /// `minimap.w` × `minimap.h` (DESIGN.md §2.2, §5).
        public static let minimapSize = CGSize(width: 180, height: 120)
        /// `row.h` — inspector and source-list row height (DESIGN.md §2.2).
        public static let rowHeight: CGFloat = 28
        /// `detailPanel.w` — device detail slide-in (DESIGN.md §2.2, §10).
        public static let detailPanelWidth: CGFloat = 380
        /// `sheet.w` — centered modal sheet (DESIGN.md §2.2, §10).
        public static let sheetWidth: CGFloat = 440
        /// `settingsNav.w` (DESIGN.md §2.2, §10).
        public static let settingsNavWidth: CGFloat = 190
        /// Resize-handle hit strip width (DESIGN.md §2.5 "a 6 pt transparent strip").
        public static let resizeHandleHitSize: CGFloat = 6
        /// Command palette width, 560 pt (DESIGN.md §2.5, §5).
        public static let paletteWidth: CGFloat = 560
        /// Command palette top offset as a fraction of the window height, 16 % (DESIGN.md §2.5).
        public static let paletteTopFraction: CGFloat = 0.16
        /// Minimum window size, 900 × 600 pt (DESIGN.md §2.2).
        public static let minimumWindow = CGSize(width: 900, height: 600)
        /// Height of a dense control inside panels, 22 pt (DESIGN.md §2.5).
        public static let denseControlHeight: CGFloat = 22
        /// Status dot diameter, `sp2` (DESIGN.md §2.5).
        public static let dotSize: CGFloat = Spacing.sp2
        /// Hairline width, 1 pt (DESIGN.md §2.5).
        public static let hairline: CGFloat = 1
        /// Arrow-key nudge step for a focused resize handle (DESIGN.md §2.5 "arrow keys nudge 10 pt").
        public static let resizeNudge: CGFloat = 10
        /// `dashboard.rowH` — height of one dashboard grid row, 60 pt (ADR 0031 §5; D-64).
        public static let dashboardRowHeight: CGFloat = 60
        /// `dashboard.editorW` — width of the panel editor sheet, 960 pt (ADR 0031 §5; D-66).
        public static let dashboardEditorWidth: CGFloat = 960
        /// `dashboard.editorH` — preferred height of the panel editor sheet, 720 pt; clamped to the window (D-66).
        public static let dashboardEditorHeight: CGFloat = 720
        /// `dashboard.sqlRows` — the panel editor's SQL editor height in `rowHeight` rows (D-66).
        public static let dashboardSQLEditorRows = 10
        /// `dashboard.previewRows` — minimum height of the panel editor's preview, in `rowHeight` rows (D-66).
        public static let dashboardPreviewMinRows = 8

        /// Per-pane resizable size limits (DESIGN.md §2.2 "Pane limits"; D-19).
        public enum PaneLimits {
            /// Sidebar width range, 200–360 pt (DESIGN.md §2.2; D-19).
            public static let sidebar: ClosedRange<CGFloat> = 200 ... 360
            /// Inspector width range, 300–560 pt (DESIGN.md §2.2; D-19).
            public static let inspector: ClosedRange<CGFloat> = 300 ... 560
            /// Runs drawer minimum height, 160 pt (DESIGN.md §2.2; D-19). Paired with `drawerMaxFraction`
            /// because the drawer's maximum is expressed as a fraction of the window height, not a fixed pt.
            public static let drawerMin: CGFloat = 160
            /// Runs drawer maximum height as a fraction of the window height, 60% (DESIGN.md §2.2; D-19).
            public static let drawerMaxFraction: CGFloat = 0.6
        }

        /// The device page (D-85; mockup 05 "Chosen design", `.pg-*`): the capability card's columns at full width
        /// and below `devicesNarrowWidth` (`…Mid`), the side column, and the reading-click highlight.
        public enum DevicePage {
            /// Glyph column of a capability row.
            public static let glyphColumn: CGFloat = 18
            public static let nameColumn: CGFloat = 184
            public static let nameColumnMid: CGFloat = 178
            /// "Changed" column: the change time, or Writing… / Verifying… / the write's outcome.
            public static let changedColumn: CGFloat = 136
            public static let changedColumnMid: CGFloat = 116
            /// "Used in" column ("2 Flows").
            public static let usedColumn: CGFloat = 72
            public static let usedColumnMid: CGFloat = 56
            /// The row's menu button.
            public static let menuColumn: CGFloat = 24
            /// A capability row's minimum height.
            public static let rowMinHeight: CGFloat = 44
            /// The card's column header row.
            public static let headerRowHeight: CGFloat = 28
            /// Used in Flows and Details beside the card at full width.
            public static let sideColumnWidth: CGFloat = 312
            /// Details' label column ("Device ID").
            public static let detailsLabelWidth: CGFloat = 76
            /// The type glyph's tile before the device's type and room.
            public static let identityTileSize: CGFloat = 32
            /// A colour swatch in the glyph column.
            public static let swatchSize: CGFloat = 14
            /// The opacity of a control that is off (unreachable device, HomeKit not connected).
            public static let disabledControlOpacity: Double = 0.5
            /// How long a capability opened from a table reading stays highlighted (D-81).
            public static let focusHighlight: Duration = .seconds(2)
        }

        /// The device picker and the closed Device field (D-87, D-88; mockup 06 "Tokens").
        public enum DevicePicker {
            /// `devicePickerWidth` — the popover's width; it does not shrink with the inspector.
            public static let width: CGFloat = 360
            /// `devicePickerHeight` — the popover's tallest height; a shorter list takes less.
            public static let height: CGFloat = 440
            /// `pickerRowTall` — a device row with its readings line.
            public static let rowTall: CGFloat = 44
            /// The search strip at the top of the popover.
            public static let searchHeight: CGFloat = 40
            /// The keyboard-hint and count strip at the bottom of the popover.
            public static let footerHeight: CGFloat = 28
            /// The column for the tick and for the type glyph in a row and in the closed field.
            public static let glyphColumn: CGFloat = 14
            /// `controlHeight` — the closed Device field's height.
            public static let fieldHeight: CGFloat = 24
        }

        /// The Device Action's "Set to" controls and the form's number fields (D-91, D-92; mockup 06 "Tokens"
        /// and `.sl`, `.seg`, `.swatch`, `.tplbtn`, `.num`).
        public enum ValueControls {
            /// `controlHeight` — segments, the `{{ }}` button, the swatch and the slider's hit area.
            public static let controlHeight: CGFloat = 24
            /// `numberFieldWidth` — every number field of the form (was 76 written into the control).
            public static let numberFieldWidth: CGFloat = 56
            /// The slider's track.
            public static let trackHeight: CGFloat = 4
            /// The hue strip, a thicker track that is the colour itself.
            public static let hueTrackHeight: CGFloat = 8
            /// The slider's knob.
            public static let knobSize: CGFloat = 16
            /// The current-value mark: a thin bar across the track with a dot on top.
            public static let markWidth: CGFloat = 2
            public static let markHeight: CGFloat = 18
            public static let markDot: CGFloat = 6
            /// The slider's narrowest width before the row wraps.
            public static let sliderMinWidth: CGFloat = 40
            /// Horizontal padding inside a segment and inside the `{{ }}` button.
            public static let segmentPadding: CGFloat = 12
            public static let templateButtonPadding: CGFloat = 6
        }

        /// The capability list and the "Now" line (D-89, D-90; mockup 06 "Tokens").
        public enum CapabilityPicker {
            /// `capabilityPickerWidth` — the list's width; it does not shrink with the inspector.
            public static let width: CGFloat = 300
            /// The list's tallest height; a shorter list takes less.
            public static let height: CGFloat = 400
            /// The "Now" line's "changed … ago" is re-read this often while it shows.
            public static let nowRefresh: TimeInterval = 30
        }

        /// The toolbar's Back and Forward arrows (D-101, DESIGN §2.2).
        public enum NavigationArrows {
            /// `navArrowSpacing` — the gap between Back and Forward; they read as one pair.
            public static let spacing: CGFloat = 2
        }

        /// A row of the sidebar Flows list (DESIGN.md §10, D-179).
        public enum FlowRow {
            /// The opacity of a disabled Flow's name and relative time.
            public static let disabledTextOpacity: Double = 0.5
            /// The width of the status dot's ring, 1.5 pt; a hollow dot (never run, or any disabled Flow) is the
            /// ring alone.
            public static let dotRing: CGFloat = 1.5
        }

        /// The look of the system `Table` (the Devices table) that the Data grid and the dashboard table panel draw
        /// by hand (D-102). Measured from the Devices table as Catalyst draws it (UI pass 2026-11-06).
        public enum TableLook {
            /// From the bar above the table to the first row; the header has no fill and no rule under it.
            public static let headerHeight: CGFloat = 40
            /// One row, compact density; the Comfortable density adds `Spacing.sp2`.
            public static let rowHeight: CGFloat = 28
            /// From the table's leading edge to the first column's text.
            public static let leadingInset: CGFloat = 34
            /// From the table's leading edge to where a row separator starts (under the first column's text).
            public static let separatorInset: CGFloat = 34
            /// From the table's edge to a row's edge: where the selection highlight starts.
            public static let rowInset: CGFloat = 16
            /// A header title sits this much further in than the column's cell text.
            public static let headerTitleOffset: CGFloat = 4
            /// The sort chevron after the sorted column's title.
            public static let chevronSize: CGFloat = 9
        }

        /// Step ticks under a device-page slider (D-115): drawn when the device reports a step and the track holds
        /// at most `SliderScale.maxMarkedSteps` of them.
        public enum SliderSteps {
            /// One tick's width and height.
            public static let tickWidth: CGFloat = 1
            public static let tickHeight: CGFloat = 4
            /// From the slider's edge to the knob's centre at either end of the system slider on Catalyst, so the
            /// first and last ticks sit under the knob there.
            public static let trackInset: CGFloat = 10
            /// How far below the slider's bottom edge the ticks sit (positive is down).
            public static let tickOffset: CGFloat = 2
        }
    }
}

// MARK: - Motion (DESIGN.md §2.3)

public extension DesignTokens {
    /// Durations and easing curves (DESIGN.md §2.3).
    enum Motion {
        /// `t.fast` — hover, press, badge changes (DESIGN.md §2.3).
        public static let fast: TimeInterval = 0.120
        /// `t.base` — panels, popovers, selection ring (DESIGN.md §2.3).
        public static let base: TimeInterval = 0.180
        /// `t.slow` — fit-to-screen, auto-layout, drawer (DESIGN.md §2.3).
        public static let slow: TimeInterval = 0.240

        /// `t.fast` as a `Duration` (DESIGN.md §2.3).
        public static let fastDuration: Duration = .milliseconds(120)
        /// `t.base` as a `Duration` (DESIGN.md §2.3).
        public static let baseDuration: Duration = .milliseconds(180)
        /// `t.slow` as a `Duration` (DESIGN.md §2.3).
        public static let slowDuration: Duration = .milliseconds(240)
        /// The shortest gap between two writes of one continuous control while it is dragged (D-96): at most ten
        /// writes a second per device and capability, latest value wins.
        public static let continuousWriteInterval: Duration = .milliseconds(100)
        /// How long a copy button shows its green check and "Copied" before the label returns (D-129).
        public static let copyConfirmation: TimeInterval = 2
        /// ``copyConfirmation`` as a `Duration` (D-129).
        public static let copyConfirmationDuration: Duration = .seconds(2)
        /// How often an elapsed-seconds label counts up ("Running… 12 s" on a Run Command test, D-166).
        public static let elapsedTick: TimeInterval = 1

        /// Cubic-bezier control points for a `.timingCurve` animation (DESIGN.md §2.3).
        public struct EasingCurve: Sendable, Equatable {
            public let x1: CGFloat
            public let y1: CGFloat
            public let x2: CGFloat
            public let y2: CGFloat

            public init(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
                self.x1 = x1
                self.y1 = y1
                self.x2 = x2
                self.y2 = y2
            }
        }

        /// `ease` — cubic-bezier(0.2, 0.8, 0.2, 1), the default easing curve (DESIGN.md §2.3).
        public static let ease = EasingCurve(0.2, 0.8, 0.2, 1)
        /// `ease.in` — cubic-bezier(0.4, 0, 1, 1), used for dismissals (DESIGN.md §2.3).
        public static let easeIn = EasingCurve(0.4, 0, 1, 1)

        /// A `.timingCurve` animation of `duration` using `ease`. When `reduceMotion` is true, the duration
        /// collapses to 1 ms (DESIGN.md §2.3 "Reduce Motion: all durations collapse to 1 ms").
        public static func animation(_ duration: TimeInterval, reduceMotion: Bool) -> Animation {
            let effective = reduceMotion ? 0.001 : duration
            return .timingCurve(ease.x1, ease.y1, ease.x2, ease.y2, duration: effective)
        }
    }
}

public extension View {
    /// Animates changes to `value` over `duration` — pass `DesignTokens.Motion.fast` / `.base` / `.slow` —
    /// honoring Reduce Motion via `@Environment(\.accessibilityReduceMotion)` (DESIGN.md §2.3).
    func tokenAnimation(_ duration: TimeInterval, value: some Equatable) -> some View {
        modifier(TokenAnimationModifier(duration: duration, value: value))
    }
}

private struct TokenAnimationModifier<Value: Equatable>: ViewModifier {
    let duration: TimeInterval
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(DesignTokens.Motion.animation(duration, reduceMotion: reduceMotion), value: value)
    }
}

// MARK: - Colors (DESIGN.md §2.4)

public extension DesignTokens {
    /// Semantic color tokens (DESIGN.md §2.4), each backed by a colorset in
    /// `Sources/FlowUI/Resources/Colors.xcassets` with an explicit light + dark appearance, except `accent`
    /// (follows the system accent color) and `accentSoft` (derived from it).
    enum Colors {
        /// `surface` — panels, inspector, drawer (DESIGN.md §2.4).
        public static let surface = Color("surface", bundle: .module)
        /// `surfaceRaised` — node cards, popovers, menus (DESIGN.md §2.4).
        public static let surfaceRaised = Color("surfaceRaised", bundle: .module)
        /// `surfaceSunken` — canvas background, sidebar (DESIGN.md §2.4).
        public static let surfaceSunken = Color("surfaceSunken", bundle: .module)
        /// `surfaceHover` (DESIGN.md §2.4).
        public static let surfaceHover = Color("surfaceHover", bundle: .module)
        /// `surfaceActive` (DESIGN.md §2.4).
        public static let surfaceActive = Color("surfaceActive", bundle: .module)
        /// `border` (DESIGN.md §2.4).
        public static let border = Color("border", bundle: .module)
        /// `borderStrong` — port rings, "never run" badge (DESIGN.md §2.4).
        public static let borderStrong = Color("borderStrong", bundle: .module)
        /// `textPrimary` (DESIGN.md §2.4).
        public static let textPrimary = Color("textPrimary", bundle: .module)
        /// `textSecondary` (DESIGN.md §2.4).
        public static let textSecondary = Color("textSecondary", bundle: .module)
        /// `textTertiary` — non-executed-branch pills (DESIGN.md §2.4).
        public static let textTertiary = Color("textTertiary", bundle: .module)
        /// `textOnAccent` (DESIGN.md §2.4).
        public static let textOnAccent = Color("textOnAccent", bundle: .module)
        /// `danger` — errors, error port (DESIGN.md §2.4).
        public static let danger = Color("danger", bundle: .module)
        /// `dangerSoft` — error panels (DESIGN.md §2.4).
        public static let dangerSoft = Color("dangerSoft", bundle: .module)
        /// `warning` — unresolved references (DESIGN.md §2.4).
        public static let warning = Color("warning", bundle: .module)
        /// `warningSoft` — unresolved pill fill, validation banner (DESIGN.md §2.4).
        public static let warningSoft = Color("warningSoft", bundle: .module)
        /// `success` — ok badge (DESIGN.md §2.4).
        public static let success = Color("success", bundle: .module)
        /// `successSoft` — test-result panel (DESIGN.md §2.4).
        public static let successSoft = Color("successSoft", bundle: .module)
        /// `info` (DESIGN.md §2.4).
        public static let info = Color("info", bundle: .module)
        /// `infoSoft`: info 16% / 22%, the fill of a Docs `[!NOTE]` callout (D-177).
        public static let infoSoft = Color("infoSoft", bundle: .module)
        /// `scrim` — behind sheets / modal popovers (DESIGN.md §2.4).
        public static let scrim = Color("scrim", bundle: .module)
        /// `cat.trigger` — device_event, schedule, webhook (DESIGN.md §2.4, §3).
        public static let catTrigger = Color("catTrigger", bundle: .module)
        /// `cat.device` — device_action (DESIGN.md §2.4, §3).
        public static let catDevice = Color("catDevice", bundle: .module)
        /// `cat.logic` — condition, delay, send_to_flow (DESIGN.md §2.4, §3).
        public static let catLogic = Color("catLogic", bundle: .module)
        /// `cat.data` — transform, store (DESIGN.md §2.4, §3).
        public static let catData = Color("catData", bundle: .module)
        /// `cat.io` — http_request, notify (DESIGN.md §2.4, §3).
        public static let catIO = Color("catIO", bundle: .module)
        /// `gridDot` (DESIGN.md §2.4).
        public static let gridDot = Color("gridDot", bundle: .module)
        /// `edge` (DESIGN.md §2.4, §4).
        public static let edge = Color("edge", bundle: .module)
        /// `json.key` (DESIGN.md §2.4, §8).
        public static let jsonKey = Color("jsonKey", bundle: .module)
        /// `json.string` (DESIGN.md §2.4, §8).
        public static let jsonString = Color("jsonString", bundle: .module)
        /// `json.number` (DESIGN.md §2.4, §8).
        public static let jsonNumber = Color("jsonNumber", bundle: .module)
        /// `json.bool` (DESIGN.md §2.4, §8).
        public static let jsonBool = Color("jsonBool", bundle: .module)
        /// `json.null` (DESIGN.md §2.4, §8).
        public static let jsonNull = Color("jsonNull", bundle: .module)

        /// `accent` — follows the system accent color (DESIGN.md §2.4 "follows system accent in the app";
        /// PRD §11.10 "Accent follows system accent color by default"), not the asset catalog. The catalog
        /// still carries an `accent` colorset (#007AFF light / #0A84FF dark) as a fallback for previews and
        /// tests that render outside of a live, system-accent-aware context.
        public static let accent = Color.accentColor

        /// `accentSoft` — `accent` at 12% (light) / 20% (dark) opacity (DESIGN.md §2.4). A function rather
        /// than a stored color, because the correct opacity depends on the active color scheme; call it with
        /// the color scheme you are rendering into (e.g. `@Environment(\.colorScheme)`).
        public static func accentSoft(for colorScheme: ColorScheme) -> Color {
            accent.opacity(colorScheme == .dark ? 0.20 : 0.12)
        }

        /// The `cat.*` color of an action category (DESIGN.md §2.4, §3).
        public static func category(_ category: ActionCategory) -> Color {
            self.category(category.rawValue)
        }

        /// Maps a category name to its `cat.*` color (DESIGN.md §2.4, §3). Unknown names fall back to
        /// `textTertiary` so an unmapped category never renders as an unstyled system color.
        public static func category(_ name: String) -> Color {
            switch name {
            case "trigger": catTrigger
            case "device": catDevice
            case "logic": catLogic
            case "data": catData
            case "io": catIO
            default: textTertiary
            }
        }
    }
}

// MARK: - Shadows (DESIGN.md §2.4 "Shadows")

public extension DesignTokens {
    /// Drop-shadow recipes (DESIGN.md §2.4 "Shadows").
    enum Shadows {
        /// One drop-shadow layer: color, blur radius, and x/y offset (DESIGN.md §2.4 "Shadows").
        public struct ShadowSpec: Sendable, Equatable {
            public let color: Color
            public let radius: CGFloat
            public let x: CGFloat
            public let y: CGFloat

            public init(color: Color, radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) {
                self.color = color
                self.radius = radius
                self.x = x
                self.y = y
            }
        }

        /// Names a shadow recipe for `.tokenShadow(_:)` (DESIGN.md §2.4 "Shadows").
        public enum Token: Sendable, CaseIterable {
            /// `shadow.node` — node cards (DESIGN.md §2.4, §3).
            case node
            /// `shadow.popover` — popovers and menus (DESIGN.md §2.4).
            case popover
            /// `shadow.drag` — dragging a node (DESIGN.md §2.4, §3).
            case drag
        }

        /// The (always two, second may be a no-op) layers for `token` in `colorScheme` (DESIGN.md §2.4).
        ///
        /// `shadow.popover`'s "1px hairline" is approximated as a zero-radius, zero-offset shadow layer
        /// (SwiftUI's `.shadow()` has no dedicated hairline primitive); a future popover component may prefer
        /// an explicit `.overlay(strokeBorder:)` instead.
        public static func layers(for token: Token, in colorScheme: ColorScheme) -> [ShadowSpec] {
            let dark = colorScheme == .dark
            let none = ShadowSpec(color: .clear, radius: 0)
            return switch token {
            case .node:
                [
                    ShadowSpec(color: .black.opacity(dark ? 0.40 : 0.06), radius: 2, y: 1),
                    ShadowSpec(color: .black.opacity(dark ? 0.30 : 0.06), radius: 8, y: 2),
                ]
            case .popover:
                [
                    ShadowSpec(color: .black.opacity(dark ? 0.50 : 0.14), radius: 24, y: 8),
                    ShadowSpec(color: dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06), radius: 0),
                ]
            case .drag:
                [
                    ShadowSpec(color: .black.opacity(dark ? 0.60 : 0.18), radius: 24, y: 8),
                    none,
                ]
            }
        }
    }
}

public extension View {
    /// Applies `token`'s DESIGN.md §2.4 shadow recipe, picking the light/dark variant from the environment's
    /// color scheme.
    func tokenShadow(_ token: DesignTokens.Shadows.Token) -> some View {
        modifier(TokenShadowModifier(token: token))
    }
}

private struct TokenShadowModifier: ViewModifier {
    let token: DesignTokens.Shadows.Token
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let layers = DesignTokens.Shadows.layers(for: token, in: colorScheme)
        let first = layers[0]
        let second = layers.count > 1 ? layers[1] : DesignTokens.Shadows.ShadowSpec(color: .clear, radius: 0)
        return content
            .shadow(color: first.color, radius: first.radius, x: first.x, y: first.y)
            .shadow(color: second.color, radius: second.radius, x: second.x, y: second.y)
    }
}

// MARK: - Chart hover, legend and table cap (D-120, DESIGN.md §2.2, §14.7)

public extension DesignTokens.Metrics {
    /// `chart.dot` — diameter of the hover dot on each line at the guide's x, 7 pt (D-120).
    static let chartHoverDot: CGFloat = 7
    /// `chart.swatch` — the series colour dot in the legend and the hover callout, 8 pt (D-120).
    static let chartSwatch: CGFloat = 8
    /// The opacity of a hidden series' legend swatch (D-120).
    static let chartHiddenSeriesOpacity: Double = 0.35
    /// The opacity of the other categories' bars while the pointer is over one; at rest every bar is at 1 (D-120).
    static let chartBarDimmedOpacity: Double = 0.85
    /// `dashboard.tableRows` — the most rows a table panel and the editor's Rows grid draw, 200 (D-120).
    static let dashboardTableRows = 200
}

// MARK: - Date-time picker and the custom range sheet (D-121, DESIGN.md §2.2, §12, §14.10)

public extension DesignTokens.Metrics {
    /// `calendar.cell` — one day cell of the date-time picker's month grid, 28 pt square (D-121).
    static let calendarCell: CGFloat = 28
    /// `calendar.gridW` — the month grid's width: seven cells and six `sp.1` gaps, 220 pt (D-121).
    static let calendarGridWidth: CGFloat = 7 * calendarCell + 6 * DesignTokens.Spacing.sp1
    /// `calendar.timeFieldW` — the least width of the popover's hour and minute fields, 32 pt; the fields are sized
    /// from their font and never narrower than this (D-121).
    static let calendarTimeFieldWidth: CGFloat = 32
    /// `dashboard.customRangeW` — the Custom time range sheet's width, 420 pt (D-121).
    static let dashboardCustomRangeWidth: CGFloat = 420
}

public extension DesignTokens.Motion {
    /// `t.errorBeat` — how long a field that refused its text keeps its `danger` border, 800 ms (D-121).
    static let fieldErrorBeat: Duration = .milliseconds(800)
}

// MARK: - Dashboard device-log refresh (D-119 note 2026-11-14, DESIGN.md §14.10)

public extension DesignTokens.Motion {
    /// `t.deviceLogRefresh` — a panel reading the device log re-runs at most once per this window after a
    /// device-log write, at the window's end, 10 s (D-119 note 2026-11-14).
    static let dashboardDeviceLogRefresh: Duration = .seconds(10)
}

// MARK: - Panel card menu (D-123, DESIGN.md §14.5)

public extension DesignTokens.Metrics {
    /// `dashboard.panelMenuW` — the width of a panel card's "…" menu (Edit…, Duplicate, Delete… and their keys),
    /// 180 pt (D-123).
    static let dashboardPanelMenuWidth: CGFloat = 180
}

// MARK: - Popup height (DESIGN.md §2.5 "Popups")

public extension DesignTokens.Metrics {
    /// `popup.fieldH` — a closed `PopupButton` in a form, sheet or pane, 24 pt (the height every popup had as a
    /// literal). A toolbar popup passes `ControlDensity.regular` instead, to match the 28 pt buttons beside it.
    static let popupFieldHeight: CGFloat = 24
}

// CA.5a
// MARK: - Settings › Custom capabilities and the custom capability sheet (D-130, D-131, ADR 0037 §8)

public extension DesignTokens.Metrics {
    /// The Custom capabilities pane's columns: Name · Characteristic · Devices · Last value · Kind · Treat as ·
    /// Writable (D-130; mockup 08 section 1).
    enum CustomCapabilityColumns {
        public static let nameMin: CGFloat = 160
        public static let nameIdeal: CGFloat = 220
        public static let characteristicMin: CGFloat = 120
        public static let characteristicIdeal: CGFloat = 190
        public static let devicesMin: CGFloat = 60
        public static let devicesIdeal: CGFloat = 72
        public static let lastValueMin: CGFloat = 90
        public static let lastValueIdeal: CGFloat = 116
        public static let kindMin: CGFloat = 70
        public static let kindIdeal: CGFloat = 80
        public static let treatAsMin: CGFloat = 90
        public static let treatAsIdeal: CGFloat = 120
        public static let writableMin: CGFloat = 70
        public static let writableIdeal: CGFloat = 76
    }

    /// `capability.unnamedDot` — the accent dot before an unnamed row's placeholder name, 6 pt (D-130).
    static let customCapabilityUnnamedDot: CGFloat = 6
    /// `capability.miniSwitchW` / `H` — the read-only Writable switch in the pane's table, 26 × 15 pt (D-130).
    static let customCapabilityMiniSwitchWidth: CGFloat = 26
    static let customCapabilityMiniSwitchHeight: CGFloat = 15
    /// `capability.sheetW` — the custom capability sheet, 440 pt (D-131).
    static let customCapabilitySheetWidth: CGFloat = 440
    /// `capability.labelW` — the sheet's right-aligned row labels, 96 pt (D-131).
    static let customCapabilityLabelWidth: CGFloat = 96
    /// `capability.unitW` — the Unit field, also the Range, Step and list Value fields, 76 pt (D-131).
    static let customCapabilityUnitWidth: CGFloat = 76
    /// `capability.valuesH` — one row of the List Values table, 26 pt; the table's height is rows × this (D-131).
    static let customCapabilityValueRowHeight: CGFloat = 26
    /// `capability.valuesMaxRows` — the Values table scrolls past this many rows (D-131).
    static let customCapabilityValuesMaxRows = 6
    /// `capability.pasteW` — the one-line paste sheet's width, 420 pt (D-130).
    static let customCapabilityPasteWidth: CGFloat = 420
}

// ca-usage
// MARK: - Custom capabilities: a row's device table (D-135)

public extension DesignTokens.Metrics {
    /// The nested device table under an open Custom capabilities row: Device 200 pt, Room 140 pt, Value takes the rest
    /// (at least 120 pt), after one chevron gutter (`SectionGridLook.disclosureWidth`) (D-135).
    enum CustomCapabilityDeviceColumns {
        public static let device: CGFloat = 200
        public static let room: CGFloat = 140
        public static let valueMin: CGFloat = 120
    }
}

// inspector
// MARK: - The inspector redesign: cleaned-up form and the HTTP Request body (D-137, D-138, mockup 09)

public extension DesignTokens.Metrics {
    /// `insp.methodW` — the Method popup inside the HTTP request bar, 84 pt (D-138).
    static let inspectorMethodWidth: CGFloat = 84
    /// `insp.tabH` — the HTTP tab strip's height, the same as a row, 28 pt (D-138).
    static let inspectorTabHeight: CGFloat = 28
    /// `insp.tabDot` — the red dot on a tab that holds a problem, 6 pt (D-138).
    static let inspectorTabDot: CGFloat = 6
    /// `insp.kvCheckW` — the tick box column of the key/value grid, 22 pt (D-138).
    static let inspectorKeyValueCheckWidth: CGFloat = 22
    /// `insp.kvKeyW` — the key column of the key/value grid and the compact rows at most, 150 pt (D-137, D-138).
    static let inspectorKeyValueKeyWidth: CGFloat = 150
    /// `insp.kvRowH` — one row of the key/value grid, dense, 26 pt (the inspector row is 28) (D-138).
    static let inspectorKeyValueRowHeight: CGFloat = 26
    /// `insp.rawMinH` — the least height of a section's Raw JSON editor, 120 pt (D-137).
    static let inspectorRawJSONMinHeight: CGFloat = 120
    /// `insp.problemsW` — the problems pill's list, 300 pt (D-138).
    static let inspectorProblemsWidth: CGFloat = 300
    /// The opacity of a grid row kept unticked (not sent), 0.5 (D-138).
    static let inspectorUntickedOpacity: Double = 0.5
}

// MARK: - Docs (D-177, D-178, ADR 0043 §4, §9; DESIGN.md §2.2)

public extension DesignTokens.Metrics {
    enum Docs {
        /// `docs.readingW`: the reading column's widest (D-177).
        public static let readingWidth: CGFloat = 720
        /// A block quote's leading bar (D-177).
        public static let quoteBar: CGFloat = 3
        /// The callout symbol's column (mockup 12 `.callout`).
        public static let calloutSymbolColumn: CGFloat = 16
        /// The not-found page's symbol and its top inset (mockup 12 `.nf`).
        public static let notFoundSymbol: CGFloat = 32
        public static let notFoundTopInset: CGFloat = 120
        /// The example card's icon tile (D-178, mockup 12 `.ex-ic`).
        public static let exampleIconTile: CGFloat = 26
        /// An example's JSON shows this many lines until "Show all" (D-178).
        public static let exampleCollapsedLines = 12
        /// The largest image side that loads, in pixels (ADR 0043 §9).
        public static let imageMaxPixels = 4096
        /// Search results the page list shows, and the ⌘K palette's Docs group (D-173).
        public static let searchResultLimit = 20
        public static let paletteResultLimit = 3
    }
}

public extension DesignTokens.Motion {
    /// A Learn more target heading keeps its `accentSoft` tint this long, then fades over `slow` (D-174); with
    /// Reduce Motion it holds `docsHighlightHoldReduced` and disappears without a fade.
    static let docsHighlightHold: Duration = .seconds(1)
    static let docsHighlightHoldReduced: Duration = .seconds(2)
}
