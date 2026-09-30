// FlowValidationContext — what validation needs to know from outside the Flow (slice 6, task 6.6).

import Foundation

/// The facts `Flow.validate(context:)` checks the Flow against but cannot derive from the Flow itself: whether
/// the location settings are filled in (solar schedules, ADR 0024), which credentials exist (PRD §7.1 T3,
/// ADR 0026 §5) and which other Flows exist (`send_to_flow`, PRD §7.2 A8).
public struct FlowValidationContext: Sendable, Hashable {
    /// Whether a latitude and longitude are stored in Settings › General.
    public var hasLocation: Bool
    /// The names of the stored credentials (never their values).
    public var credentialNames: Set<String>
    /// The slugs of the other Flows in the library; this Flow's own slug is always accepted as a target.
    public var flowSlugs: Set<Slug>
    /// Whether the context carries real knowledge; `false` only for ``unknown``.
    public let isKnown: Bool

    /// A context that knows the given facts; every context-dependent check runs.
    public init(hasLocation: Bool, credentialNames: Set<String> = [], flowSlugs: Set<Slug> = []) {
        self.hasLocation = hasLocation
        self.credentialNames = credentialNames
        self.flowSlugs = flowSlugs
        isKnown = true
    }

    private init() {
        hasLocation = false
        credentialNames = []
        flowSlugs = []
        isKnown = false
    }

    /// Knows nothing, so ``Flow/validate(context:)`` skips the `location_required`, `unknown_credential`
    /// and `unknown_flow` checks. What ``Flow/validate()`` uses.
    public static let unknown = FlowValidationContext()
}

/// Finds credential references in a config string. FlowEngine cannot import FlowStore, so this re-implements
/// the matcher `CredentialRepository.usesCredential` and `CredentialPlaceholderScanner` use: a name runs to the
/// first character outside `[A-Za-z0-9_.-]`; `$credential:<name>` counts anywhere; `credentials.<name>` counts
/// only inside a `{{ … }}` string and not when preceded by a name character (`mycredentials.x`). Keep the three
/// in step.
enum CredentialReferenceScanner {
    struct Reference: Equatable {
        var name: String
        var range: SourceRange
    }

    static func references(in text: String) -> [Reference] {
        var found = references(in: text, marker: "$credential:", boundaryBefore: false)
        if Template.containsExpression(text) {
            found += references(in: text, marker: "credentials.", boundaryBefore: true)
        }
        return found.sorted { $0.range.start < $1.range.start }
    }

    private static func references(in text: String, marker: String, boundaryBefore: Bool) -> [Reference] {
        var result: [Reference] = []
        var searchFrom = text.startIndex
        while let hit = text.range(of: marker, range: searchFrom ..< text.endIndex) {
            let end = text[hit.upperBound...].firstIndex { !isNameCharacter($0) } ?? text.endIndex
            searchFrom = end
            let precededByName = hit.lowerBound > text.startIndex
                && isNameCharacter(text[text.index(before: hit.lowerBound)])
            guard end > hit.upperBound, !(boundaryBefore && precededByName) else { continue }
            result.append(Reference(
                name: String(text[hit.upperBound ..< end]),
                range: SourceRange(
                    start: text.utf16.distance(from: text.startIndex, to: hit.lowerBound),
                    end: text.utf16.distance(from: text.startIndex, to: end)
                )
            ))
        }
        return result
    }

    private static func isNameCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "." || character == "-"
    }
}
