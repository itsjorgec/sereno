// FlowValidationContext — what validation needs to know from outside the Flow (slice 6, task 6.6).

import Foundation

/// The facts `Flow.validate(context:)` checks the Flow against but cannot derive from the Flow itself: whether
/// the location settings are filled in (solar schedules, ADR 0024), which credentials exist (PRD §7.1 T3,
/// ADR 0026 §5), which other Flows of the Flow's home exist (`send_to_flow`, PRD §7.2 A8, ADR 0041 §3), which
/// home each known device is in (`device_in_other_home`, ADR 0041 §4) and which webhook paths other Flows of any
/// home use (`webhook_path_taken`, ADR 0041 §3). ``forFlow(_:among:hasLocation:credentialNames:deviceHomes:)``
/// builds the per-home context from the whole library.
public struct FlowValidationContext: Sendable, Hashable {
    /// Whether a latitude and longitude are stored for the Flow (Settings › General, or its home's own, ADR 0041
    /// open question 1).
    public var hasLocation: Bool
    /// The names of the stored credentials (never their values). Global: credentials belong to no home.
    public var credentialNames: Set<String>
    /// The slugs of the other Flows in the Flow's own home (ADR 0041 §3); this Flow's own slug is always accepted
    /// as a target.
    public var flowSlugs: Set<Slug>
    /// The home of every device the hub knows, by device id (ADR 0041 §4). A device missing here is not judged.
    public var deviceHomes: [String: HomeID]
    /// The webhook paths other Flows' Webhook triggers use, in every home (ADR 0041 §3).
    public var webhookPaths: Set<String>
    /// Whether the context carries real knowledge; `false` only for ``unknown``.
    public let isKnown: Bool

    /// A context that knows the given facts; every context-dependent check runs.
    public init(
        hasLocation: Bool,
        credentialNames: Set<String> = [],
        flowSlugs: Set<Slug> = [],
        deviceHomes: [String: HomeID] = [:],
        webhookPaths: Set<String> = []
    ) {
        self.hasLocation = hasLocation
        self.credentialNames = credentialNames
        self.flowSlugs = flowSlugs
        self.deviceHomes = deviceHomes
        self.webhookPaths = webhookPaths
        isKnown = true
    }

    private init() {
        hasLocation = false
        credentialNames = []
        flowSlugs = []
        deviceHomes = [:]
        webhookPaths = []
        isKnown = false
    }

    /// Knows nothing, so ``Flow/validate(context:)`` skips the `location_required`, `unknown_credential`,
    /// `unknown_flow`, `device_in_other_home` and `webhook_path_taken` checks. What ``Flow/validate()`` uses.
    public static let unknown = FlowValidationContext()

    /// The context for validating `flow` against `library` (every stored Flow, of every home; `flow` itself may be
    /// in it and is skipped by id): `flowSlugs` holds the slugs of the other Flows whose home is `flow`'s (a Flow
    /// with no home sees the other Flows with no home, ADR 0041 §3), `webhookPaths` the Webhook paths of every
    /// other Flow in any home.
    public static func forFlow(
        _ flow: Flow,
        among library: [Flow],
        hasLocation: Bool,
        credentialNames: Set<String> = [],
        deviceHomes: [String: HomeID] = [:]
    ) -> FlowValidationContext {
        let others = library.filter { $0.id != flow.id }
        return FlowValidationContext(
            hasLocation: hasLocation,
            credentialNames: credentialNames,
            flowSlugs: Set(others.filter { $0.homeID == flow.homeID }.map(\.slug)),
            deviceHomes: deviceHomes,
            webhookPaths: Set(others.flatMap(\.webhookPaths))
        )
    }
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
