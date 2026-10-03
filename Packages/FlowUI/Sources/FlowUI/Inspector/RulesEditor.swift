// RulesEditor (#19) — Condition rules: rows of left / operator / right (D-16 hides the right side for
// `is_null` / `is_not_null`), add, remove, reorder, and the live "Against the sample event" line evaluated by
// the engine's ConditionExecutor (DESIGN §8; mockup 02 `buildRules`). `match` is its own select row above.

import FlowEngine
import SwiftUI

struct RulesEditor: View {
    let document: EditorDocument
    let actionID: ActionID
    let environment: InspectorFormEnvironment
    @State private var verdict: RulesModel.Verdict?

    private var config: [String: JSONValue] {
        document.action(id: actionID)?.config ?? [:]
    }

    private var rows: [RuleRow] {
        RulesModel.rows(from: config["rules"])
    }

    var body: some View {
        let rows = rows
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            ForEach(rows.indices, id: \.self) { index in
                ruleCard(index, rows[index], count: rows.count)
            }
            TextButton("+ Add rule") { write(RulesModel.adding(to: rows), path: "rules") }
            if let verdict {
                verdictLine(verdict)
            }
        }
        .task(id: VerdictKey(config: config, context: environment.context.samples)) {
            verdict = await RulesModel.verdict(config: config, context: environment.context.samples)
        }
    }

    private func ruleCard(_ index: Int, _ row: RuleRow, count: Int) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                mark(index)
                side(index, \.left, label: "Rule \(index + 1) left side")
                IconButton(systemImage: "chevron.up", label: "Move rule \(index + 1) up", density: .dense) {
                    write(RulesModel.moving(index, by: -1, in: rows), path: "rules")
                }
                .disabled(index == 0)
                IconButton(systemImage: "chevron.down", label: "Move rule \(index + 1) down", density: .dense) {
                    write(RulesModel.moving(index, by: 1, in: rows), path: "rules")
                }
                .disabled(index == count - 1)
                IconButton(systemImage: "xmark", label: "Remove rule \(index + 1)", density: .dense) {
                    write(RulesModel.removing(index, from: rows), path: "rules")
                }
            }
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Color.clear.frame(width: InspectorMetrics.denseRow, height: 1)
                PopupButton(
                    selection: Binding<String?>(
                        get: { row.operator },
                        set: { value in
                            var next = rows
                            next[index].operator = value ?? ConditionConfig.Operator.equal.rawValue
                            write(next, path: "rules[\(index)].operator")
                        }
                    ),
                    items: SelectControl.popupItems(RulesModel.operatorOptions),
                    accessibilityLabel: "Rule \(index + 1) operator"
                )
                .frame(width: Self.operatorWidth)
                if let raw = RulesModel.operatorOptions.first(where: { $0.value == row.operator })?.secondary {
                    Text(raw)
                        .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize()
                        .accessibilityLabel("Stored as \(raw)")
                }
                if row.showsRightSide {
                    side(index, \.right, label: "Rule \(index + 1) right side")
                } else {
                    Text("—")
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("No right side for \(RulesModel.title(ofRaw: row.operator))")
                }
            }
        }
        .padding(DesignTokens.Spacing.sp2)
        .background(DesignTokens.Colors.surfaceSunken, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rule \(index + 1)")
    }

    /// The ✓ / ✕ per rule, or the rule number while it cannot be evaluated.
    private func mark(_ index: Int) -> some View {
        let passed = verdict.flatMap { $0.rules.indices.contains(index) ? $0.rules[index] : nil }
        return Group {
            switch passed {
            case true?: Image(systemName: "checkmark").foregroundStyle(DesignTokens.Colors.success)
            case false?: Image(systemName: "xmark").foregroundStyle(DesignTokens.Colors.danger)
            case nil: Text("\(index + 1)").foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM, weight: DesignTokens.Typography.weightSemibold))
        .frame(width: InspectorMetrics.denseRow)
        .accessibilityLabel(passed.map { "Rule \(index + 1) is \($0 ? "true" : "false") for the sample event" }
            ?? "Rule \(index + 1)")
    }

    private func side(_ index: Int, _ keyPath: WritableKeyPath<RuleRow, String>, label: String) -> some View {
        let name = keyPath == \RuleRow.left ? "left" : "right"
        let path = "rules[\(index)].\(name)"
        return InspectorTemplateField(
            label: label,
            text: Binding(
                get: { rows.indices.contains(index) ? rows[index][keyPath: keyPath] : "" },
                set: { value in
                    var next = rows
                    guard next.indices.contains(index) else { return }
                    next[index][keyPath: keyPath] = value
                    write(next, path: path)
                }
            ),
            context: environment.context,
            controller: environment.controllers.controller(for: path)
        )
    }

    private func verdictLine(_ verdict: RulesModel.Verdict) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Text(verdict.summary)
                .foregroundStyle(verdict.result == nil ? DesignTokens.Colors.textSecondary
                    : verdict.result == true ? DesignTokens.Colors.success : DesignTokens.Colors.danger)
            if verdict.result != nil {
                Text("· " + verdict.matchNote)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .font(DesignTokens.Typography.subtitle)
        .accessibilityElement(children: .combine)
    }

    /// Wide enough for "is not equal to" in the popup.
    static let operatorWidth: CGFloat = 132

    private func write(_ rows: [RuleRow], path: String) {
        document.setConfig(actionID, field: path, ["rules": RulesModel.value(of: rows)])
    }

    private struct VerdictKey: Hashable {
        var config: [String: JSONValue]
        var context: [String: JSONValue]
    }
}
