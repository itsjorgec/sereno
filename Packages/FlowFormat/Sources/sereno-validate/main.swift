// sereno-validate — checks a `sereno.flow` (or `sereno.dashboard`) document the way the app's import does, for an
// assistant writing Flows outside the app (ADR 0036, `.claude/skills/sereno-flows/`).
//
//   swift run --package-path Packages/FlowFormat sereno-validate path/to/flow.json
//   cat flow.json | swift run --package-path Packages/FlowFormat sereno-validate -
//
// Prints one `severity: path: message` line per finding and a summary line (just "Valid." when there are no
// findings). Exits 0 when there are no errors, 1 on errors, 2 when the input cannot be read or is not JSON. No
// colours, no dependencies, no network, no `Process` (PRD §5.4). Everything but reading the bytes and exiting is
// `DocumentReport` in FlowFormat, which the tests cover.
import FlowFormat
import Foundation

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count == 1, let argument = arguments.first, argument != "--help", argument != "-h" else {
    let usage = """
    usage: sereno-validate <path/to/flow.json | ->

    Validates a sereno.flow, sereno.dashboard or sereno.capability_aliases document and prints each finding as
    "severity: path: message", then a summary line. A document with no findings prints "Valid." instead.
    Exit status: 0 no errors, 1 errors, 2 unreadable input.
    """
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(arguments.count == 1 ? 0 : 2)
}

let data: Data? = if argument == "-" {
    FileHandle.standardInput.readDataToEndOfFile()
} else {
    try? Data(contentsOf: URL(fileURLWithPath: argument))
}

guard let data else {
    FileHandle.standardError.write(Data("error: document: Could not read \(argument).\n".utf8))
    exit(DocumentReport.unreadableStatus)
}

let report = DocumentReport(validating: data)
print(report.text)
exit(report.status)
