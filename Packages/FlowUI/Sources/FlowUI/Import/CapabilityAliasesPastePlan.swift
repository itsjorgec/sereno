// CapabilityAliasesPastePlan — what ⌘V on Settings › Custom capabilities shows for a whole
// `sereno.capability_aliases` document on the clipboard (ADR 0037 §6, D-130 under D-122's conditions): the one-line
// summary "3 new, 1 already named here", one row per pasted alias whose characteristic already has a name here with
// Replace / Keep mine (Keep mine by default, nothing is overwritten unasked), and the reminder that pasted aliases
// arrive with Writable off (the runtime turns it off on every import; the document never carries it). The plan is
// pure; `CapabilityAliasesPasteSheet` draws it. UIKit-free.

import DeviceKit
import FlowFormat
import FlowServices
import Foundation
import SwiftUI

struct CapabilityAliasesPastePlan: Equatable, Sendable {
    /// Per pasted alias whose characteristic already has a name here.
    enum Resolution: String, CaseIterable, Sendable, Hashable {
        case replace
        case keepMine

        var title: String {
            switch self {
            case .replace: "Replace"
            case .keepMine: "Keep mine"
            }
        }
    }

    /// One pasted alias over a characteristic that already has a name here.
    struct Conflict: Identifiable, Equatable, Sendable {
        var id: String {
            characteristic
        }

        let characteristic: String
        let pastedName: String
        let currentName: String
        var resolution: Resolution = .keepMine
    }

    static let writableNote = "Pasted custom capabilities arrive with Writable off."

    /// The validated document as pasted.
    let document: CapabilityAliasesDocument
    /// Characteristics with no name here yet, in document order.
    let newCharacteristics: [String]
    var conflicts: [Conflict]

    /// Whether `data` is a whole aliases document: a JSON object whose `format` is `sereno.capability_aliases`.
    /// Anything else (another format, plain text, an empty clipboard) makes ⌘V do nothing (D-122).
    /// The toast text for clipboard text over ``ImportPlan/maxFileBytes``; refused before any parse.
    static let tooLargeMessage = "That is too large to be a custom capabilities document."

    static func isDocument(_ data: Data) -> Bool {
        guard data.count <= ImportPlan.maxFileBytes,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return root["format"] as? String == CapabilityAliasesDocument.formatIdentifier
    }

    /// - Throws: ``CapabilityAliasesPasteError`` with the validator's first error when the document will not decode or
    ///   breaks a rule (ADR 0037 §6).
    init(data: Data, existing: [CapabilityAlias]) throws {
        guard data.count <= ImportPlan.maxFileBytes else {
            throw CapabilityAliasesPasteError(issues: [
                .init(severity: .error, path: "document", message: Self.tooLargeMessage),
            ])
        }
        let validation = CapabilityAliasesValidator.validate(data: data)
        guard let document = validation.document, validation.isValid else {
            throw CapabilityAliasesPasteError(issues: validation.errors)
        }
        self.init(document: document, existing: existing)
    }

    init(document: CapabilityAliasesDocument, existing: [CapabilityAlias]) {
        self.document = document
        let mine = Dictionary(
            existing.map { ($0.characteristic, $0.name) }, uniquingKeysWith: { first, _ in first }
        )
        var new: [String] = []
        var conflicts: [Conflict] = []
        for alias in document.aliases {
            let id = CapabilityAlias.canonical(alias.characteristic)
            if let current = mine[id] {
                if !conflicts.contains(where: { $0.characteristic == id }) {
                    conflicts.append(Conflict(characteristic: id, pastedName: alias.name, currentName: current))
                }
            } else if !new.contains(id) {
                new.append(id)
            }
        }
        newCharacteristics = new
        self.conflicts = conflicts
    }

    /// "3 new, 1 already named here"; one half alone when the other is zero.
    var summary: String {
        var parts: [String] = []
        if !newCharacteristics.isEmpty || conflicts.isEmpty {
            parts.append("\(newCharacteristics.count) new")
        }
        if !conflicts.isEmpty {
            parts.append("\(conflicts.count) already named here")
        }
        return parts.joined(separator: ", ")
    }

    /// The characteristics whose current name stays (the runtime's `keepingMine`).
    var keepingMine: Set<String> {
        Set(conflicts.filter { $0.resolution == .keepMine }.map(\.characteristic))
    }

    /// Whether Paste would change anything.
    var changesAnything: Bool {
        !newCharacteristics.isEmpty || conflicts.contains { $0.resolution == .replace }
    }

    mutating func resolve(_ characteristic: String, as resolution: Resolution) {
        guard let index = conflicts.firstIndex(where: { $0.characteristic == characteristic }) else { return }
        conflicts[index].resolution = resolution
    }

    /// The toast after a paste: "Pasted custom capabilities: 3 new, 1 replaced, 1 kept".
    static func resultText(_ result: CapabilityAliasImportResult) -> String {
        var parts: [String] = []
        if !result.added.isEmpty {
            parts.append("\(result.added.count) new")
        }
        if !result.replaced.isEmpty {
            parts.append("\(result.replaced.count) replaced")
        }
        if !result.kept.isEmpty {
            parts.append("\(result.kept.count) kept")
        }
        return parts.isEmpty ? "Nothing to paste" : "Pasted custom capabilities: " + parts.joined(separator: ", ")
    }
}

/// The one-line paste sheet the Custom capabilities pane shows (D-130): "3 new, 1 already named here", Replace / Keep
/// mine per row already named, the Writable note, Cancel · Paste.
struct CapabilityAliasesPasteSheet: View {
    @State var plan: CapabilityAliasesPastePlan
    let error: String?
    let onCancel: () -> Void
    let onPaste: (CapabilityAliasesPastePlan) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text("Paste custom capabilities")
                .font(DesignTokens.Typography.flowTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(plan.summary)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            ForEach(plan.conflicts) { conflict in
                conflictRow(conflict)
            }
            Text(CapabilityAliasesPastePlan.writableNote)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            if let error {
                FieldMessageView(message: .error(error))
            }
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Spacer(minLength: 0)
                SecondaryButton("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                PrimaryButton("Paste") { onPaste(plan) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!plan.changesAnything)
            }
        }
        .padding(DesignTokens.Spacing.sp4)
        .frame(width: DesignTokens.Metrics.customCapabilityPasteWidth)
        .background(DesignTokens.Colors.surface)
    }

    private func conflictRow(_ conflict: CapabilityAliasesPastePlan.Conflict) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            VStack(alignment: .leading, spacing: 0) {
                Text("“\(conflict.currentName)” → “\(conflict.pastedName)”")
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                Text(conflict.characteristic)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: DesignTokens.Spacing.sp2)
            SegmentedControl(
                selection: Binding(
                    get: { conflict.resolution },
                    set: { plan.resolve(conflict.characteristic, as: $0) }
                ),
                options: CapabilityAliasesPastePlan.Resolution.allCases,
                accessibilityLabel: "Resolution for \(conflict.currentName)", density: .dense,
                title: \.title
            )
            .fixedSize()
        }
    }
}

/// A pasted aliases document that will not decode or breaks a rule; reads as the validator's first error.
struct CapabilityAliasesPasteError: Error, Equatable, Sendable, CustomStringConvertible {
    let issues: [CapabilityAliasesIssue]

    var description: String {
        guard let first = issues.first else { return "The document could not be read." }
        return first.path == "document" ? first.message : "\(first.path): \(first.message)"
    }
}

#Preview("Paste custom capabilities") {
    ControlPreviewPair {
        CapabilityAliasesPasteSheet(
            plan: CapabilityAliasesPastePlan(
                document: CapabilityAliasesDocument(aliases: [
                    .init(characteristic: "E9A1C40D-27B3-4F18-9C61-3D7B0A55F21C", name: "Power draw", kind: .toggle),
                    .init(characteristic: "4C7F02B8-91D6-4E0A-B35F-8A1E6C9D2704", name: "Shake", kind: .text),
                ]),
                existing: [CapabilityAlias(
                    characteristic: "E9A1C40D-27B3-4F18-9C61-3D7B0A55F21C", name: "Consumption", kind: .toggle
                )]
            ),
            error: nil, onCancel: {}, onPaste: { _ in }
        )
    }
}
