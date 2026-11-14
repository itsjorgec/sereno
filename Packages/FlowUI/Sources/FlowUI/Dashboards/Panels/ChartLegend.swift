// ChartLegend — the legend row under a line or bar plot with several series (D-120): one item per series (swatch +
// name, `fs.sm` `textSecondary`), wrapping, in series order; hidden with one series. A click toggles the series for
// the life of the card (dimmed swatch, `textTertiary` name; never stored). `ChartLegend` is the pure part.

import SwiftUI

enum ChartLegend {
    struct Item: Equatable, Identifiable {
        var name: String
        /// The palette slot: the series' place in the legend, hidden or not, so colours never shift.
        var colorIndex: Int
        var isHidden: Bool

        var id: String {
            name
        }
    }

    /// One series has no legend.
    static func isShown(seriesCount: Int) -> Bool {
        seriesCount > 1
    }

    static func items(_ names: [String], hidden: Set<String>) -> [Item] {
        names.enumerated().map { Item(name: $1, colorIndex: $0, isHidden: hidden.contains($1)) }
    }

    static func toggled(_ hidden: Set<String>, _ name: String) -> Set<String> {
        hidden.symmetricDifference([name])
    }

    /// The series still drawn; the line itself is left untouched.
    static func visible(_ line: PanelData.Line, hidden: Set<String>) -> [PanelData.Line.Series] {
        hidden.isEmpty ? line.series : line.series.filter { !hidden.contains($0.name) }
    }

    /// The bars still drawn.
    static func visible(_ bar: PanelData.Bar, hidden: Set<String>) -> [PanelData.Bar.Point] {
        hidden.isEmpty ? bar.points : bar.points.filter { !hidden.contains($0.series) }
    }
}

struct ChartLegendView: View {
    let names: [String]
    @Binding var hidden: Set<String>

    var body: some View {
        if ChartLegend.isShown(seriesCount: names.count) {
            WrappingLayout(spacing: DesignTokens.Spacing.sp3) {
                ForEach(ChartLegend.items(names, hidden: hidden)) { item in
                    Button {
                        hidden = ChartLegend.toggled(hidden, item.name)
                    } label: {
                        HStack(spacing: DesignTokens.Spacing.sp1) {
                            ChartSwatch(colorIndex: item.colorIndex, isDimmed: item.isHidden)
                            Text(item.name)
                                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                                .foregroundStyle(item.isHidden ? DesignTokens.Colors.textTertiary
                                    : DesignTokens.Colors.textSecondary)
                                .lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.name)
                    .accessibilityValue(item.isHidden ? "Hidden" : "Shown")
                    .accessibilityHint("Shows or hides this series")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                #if DEBUG
                    ChartLegendProbe.Recorder(count: names.count)
                #endif
            }
        }
    }
}

#if DEBUG
    /// How many items the last legend drew, for the hosted tests.
    @MainActor
    enum ChartLegendProbe {
        static var counts: [Int] = []

        static func reset() {
            counts = []
        }

        struct Recorder: View {
            let count: Int

            var body: some View {
                Color.clear
                    .frame(width: 0, height: 0)
                    .onAppear { ChartLegendProbe.counts.append(count) }
                    .onChange(of: count) { ChartLegendProbe.counts.append(count) }
            }
        }
    }
#endif

#Preview("Legend") {
    @Previewable @State var hidden: Set = ["Kitchen"]
    ControlPreviewPair {
        ChartLegendView(names: ["Bathroom", "Bedroom", "Kitchen", "Living room"], hidden: $hidden)
            .frame(width: 240)
    }
}
