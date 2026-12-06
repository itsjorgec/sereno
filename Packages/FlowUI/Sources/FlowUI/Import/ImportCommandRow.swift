// ImportCommandRow — one row of the import sheet's "Commands" section (D-168): the slug, its status words on this
// Mac and the parameter mismatches of the steps that run it, read from FlowFormat's `FlowCommandUse`. Nothing here
// blocks an import. Pure and UIKit-free; tested in `ImportCommandsTests`.

import FlowEngine
import FlowFormat

public struct ImportCommandRow: Sendable, Hashable, Identifiable {
    public var slug: String
    /// Ready (`success`) or anything else (`warning`); `false` too when the catalog could not be read.
    public var isReady: Bool
    /// "Ready", or the D-168 sentence ("Needs your approval in Settings › Commands."); empty without a catalog.
    public var statusText: String
    /// One `warning` line per mismatch, every step's together, duplicates dropped.
    public var mismatches: [String]

    public var id: String {
        slug
    }

    public init(_ use: FlowCommandUse) {
        slug = use.command
        isReady = use.status == .ready
        statusText = use.status == .ready ? CommandStatus.ready.word : FlowCommands.statusSentence(use.status) ?? ""
        var lines: [String] = []
        for step in use.steps {
            lines += step.undeclaredParams.map { "Sets “\($0)”, which the script doesn't declare. It is ignored." }
            lines += step.missingParams.map { "Doesn't set “\($0)”, which the script requires." }
            lines += step.invalidValues.map { "\($0.parameter): \($0.message)" }
        }
        var seen = Set<String>()
        mismatches = lines.filter { seen.insert($0).inserted }
    }
}
