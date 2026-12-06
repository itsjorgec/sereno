// CommandsModelTests — the state behind Settings › Commands (D-163 to D-165, ADR 0042 §7): loading and the empty
// and bridge-missing states, owner authentication before every approval (a refusal changes nothing), the hash the
// sheet showed is the one approved, "file changed while reviewing", Review changes against the approved copy, Revoke
// without a prompt, Test run with and without the parameter sheet, and reloads on `commandsChanged`.

import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

enum CommandsFixtures {
    static let helloText = CommandsPreview.helloText
    static let shaA = String(repeating: "a", count: 64)
    static let shaB = String(repeating: "b", count: 64)

    static func dec5(_ hour: Int, _ minute: Int) -> Date {
        var components = DateComponents(year: 2026, month: 12, day: 5, hour: hour, minute: minute)
        components.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: components) ?? UITest.t0
    }

    static func listing(_ slug: String, status: CommandStatus) -> CommandListing {
        CommandListing(
            slug: slug,
            file: CommandsPreview.file(slug, helloText, sha: shaA),
            spec: CommandHeader.parse(Data(helloText.utf8)).spec,
            status: status,
            approval: nil
        )
    }

    static func snapshot(files: [ScriptFile], approvals: [CommandApprovalRecord] = []) -> CommandCatalogSnapshot {
        CommandCatalogSnapshot.make(
            folder: CommandsPreview.folder, folderExists: true, files: files, approvals: approvals,
            approvalIsValid: { _ in true }
        )
    }

    static let paramsText = """
    #!/bin/zsh
    # sereno: name = Living Room Lamp report
    # sereno: output = json
    # sereno: param samples = integer, min 1, flag --samples=
    # sereno: param mode = enum(fast|full), optional
    # sereno: param verbose = boolean, optional, flag --verbose
    exec /opt/homebrew/bin/lampctl "$@"
    """
}

/// Records every call; answers from settable values.
actor FakeCommandsService: CommandsService {
    var snapshot: CommandCatalogSnapshot
    var outcome: CommandApprovalOutcome?
    var approveError = false
    var approvedContent: Data?
    var testResult = CommandTestRunResult(event: ["exit_code": 0, "duration_ms": 1200, "output": "hi"])
    private(set) var catalogCalls = 0
    private(set) var approvals: [(slug: String, sha: String)] = []
    private(set) var revoked: [String] = []
    private(set) var testRuns: [(slug: String, params: [String: JSONValue])] = []
    private(set) var revealed: [String] = []
    private(set) var openedFolder = 0

    init(_ snapshot: CommandCatalogSnapshot) {
        self.snapshot = snapshot
    }

    func set(snapshot: CommandCatalogSnapshot) {
        self.snapshot = snapshot
    }

    func set(outcome: CommandApprovalOutcome?, error: Bool = false) {
        self.outcome = outcome
        approveError = error
    }

    func set(approvedContent: Data?) {
        self.approvedContent = approvedContent
    }

    func set(testResult: CommandTestRunResult) {
        self.testResult = testResult
    }

    func commandCatalog() async -> CommandCatalogSnapshot {
        catalogCalls += 1
        return snapshot
    }

    func approveCommand(slug: String, sha256: String) async throws -> CommandApprovalOutcome {
        approvals.append((slug, sha256))
        if approveError {
            throw AppRuntimeError.notRunning
        }
        return outcome ?? .notFound
    }

    func revokeCommandApproval(slug: String) async throws {
        revoked.append(slug)
    }

    func approvedCommandContent(slug _: String) async -> Data? {
        approvedContent
    }

    func testRunCommand(slug: String, params: [String: JSONValue]) async -> CommandTestRunResult {
        testRuns.append((slug, params))
        return testResult
    }

    func revealCommand(slug: String) async {
        revealed.append(slug)
    }

    func openScriptsFolder() async {
        openedFolder += 1
    }
}

@MainActor
final class CommandsHarness {
    let service: FakeCommandsService
    let model: CommandsModel
    var authAnswer = true
    private(set) var reasons: [String] = []
    private(set) var toasts: [String] = []
    private(set) var copied: [String] = []
    var canAuthenticate = true

    init(_ snapshot: CommandCatalogSnapshot, flows: [Flow] = []) {
        let service = FakeCommandsService(snapshot)
        self.service = service
        var authenticate: (@MainActor (String) async -> Bool)!
        var announce: (@MainActor (String) -> Void)!
        var copy: (@MainActor (String) -> Void)!
        var can: (@MainActor () -> Bool)!
        model = CommandsModel(
            service: service,
            authenticate: { await authenticate($0) },
            canAuthenticate: { can() },
            announce: { announce($0) },
            copy: { copy($0) },
            flowSource: { flows },
            now: { UITest.t0 }
        )
        authenticate = { [unowned self] reason in
            reasons.append(reason)
            return authAnswer
        }
        announce = { [unowned self] in toasts.append($0) }
        copy = { [unowned self] in copied.append($0) }
        can = { [unowned self] in canAuthenticate }
    }
}

@MainActor
struct CommandsModelTests {
    private static let hello = CommandsPreview.file("hello", CommandsFixtures.helloText, sha: CommandsFixtures.shaA)

    private func harness(
        approved: String? = nil, files: [ScriptFile] = [hello], flows: [Flow] = []
    ) async -> CommandsHarness {
        let approvals = approved.map { [CommandsPreview.approval("hello", sha: $0)] } ?? []
        let harness = CommandsHarness(CommandsFixtures.snapshot(files: files, approvals: approvals), flows: flows)
        await harness.model.refresh()
        return harness
    }

    @Test func loadsTheCatalog() async {
        let harness = await harness()
        let model = harness.model
        #expect(model.commands.map(\.slug) == ["hello"])
        #expect(model.commands.first?.status == .needsApproval)
        #expect(model.isAvailable)
        #expect(!model.isEmpty)
        #expect(model.folderPath == "~/Library/Application Scripts/com.example.sereno")
        #expect(model.exampleSetup?.contains("'/Users/someone/Library/Application Scripts/com.example.sereno/hello'")
            == true)
    }

    @Test func emptyAndUnavailable() async {
        let empty = CommandsHarness(CommandsFixtures.snapshot(files: [
            ScriptFile(name: ".DS_Store", kind: .regular, ownerExecutable: false, size: 6),
        ]))
        #expect(!empty.model.isEmpty, "nothing loaded yet: no empty state")
        await empty.model.refresh()
        #expect(empty.model.isEmpty, "only hidden files")

        let other = CommandsHarness(CommandsFixtures.snapshot(files: [
            ScriptFile(name: "speedtest.sh", kind: .regular, ownerExecutable: true, size: 5),
        ]))
        await other.model.refresh()
        #expect(!other.model.isEmpty, "an Other file is not the empty state")
        #expect(other.model.otherFiles.first?.reason.message
            == "Names can't have an extension. Rename it to speedtest.")

        let missing = CommandsHarness(.unavailable)
        await missing.model.refresh()
        #expect(!missing.model.isAvailable)
        #expect(missing.model.folderPath == nil)
    }

    @Test func approvalAsksTheOwnerThenApprovesTheShownHash() async throws {
        let harness = await harness()
        let model = harness.model
        let ready = CommandListing.make(file: Self.hello, approval: CommandsPreview.approval(
            "hello", sha: CommandsFixtures.shaA
        ), approvalIsValid: true)
        await harness.service.set(outcome: .approved(ready))
        await model.perform(.approve, on: "hello")
        let review = try #require(model.review)
        #expect(review.title == "Approve “Hello”?")
        #expect(review.sha256 == CommandsFixtures.shaA)
        #expect(review.text == CommandsFixtures.helloText)
        #expect(review.execPaths == ["/bin/date"])
        #expect(!review.isChange)
        #expect(harness.reasons.isEmpty, "opening the sheet asks nothing")

        await harness.service.set(snapshot: CommandsFixtures.snapshot(
            files: [Self.hello], approvals: [CommandsPreview.approval("hello", sha: CommandsFixtures.shaA)]
        ))
        await model.confirmApproval()
        #expect(harness.reasons == ["approve the script “hello” so Flows can run it"])
        let approvals = await harness.service.approvals
        #expect(approvals.map(\.slug) == ["hello"])
        #expect(approvals.map(\.sha) == [CommandsFixtures.shaA])
        #expect(model.review == nil)
        #expect(harness.toasts == ["Approved “Hello”"])
        #expect(model.commands.first?.status == .ready, "reloaded after approving")
    }

    @Test func aRefusedPromptChangesNothing() async {
        let harness = await harness()
        harness.authAnswer = false
        await harness.model.beginApproval("hello")
        await harness.model.confirmApproval()
        #expect(harness.reasons.count == 1)
        #expect(await harness.service.approvals.isEmpty)
        #expect(harness.model.review != nil, "the sheet stays for Cancel or another try")
        #expect(harness.toasts.isEmpty)
        #expect(harness.model.rowWarnings.isEmpty)
    }

    @Test func noApprovalWhenTheMacCannotAuthenticate() async {
        let harness = await harness()
        harness.canAuthenticate = false
        #expect(!harness.model.canApprove)
        await harness.model.perform(.approve, on: "hello")
        #expect(harness.model.review == nil)
    }

    @Test func fileChangedWhileReviewing() async {
        let harness = await harness()
        await harness.service.set(outcome: .fileChanged)
        await harness.model.beginApproval("hello")
        await harness.model.confirmApproval()
        #expect(harness.model.review == nil, "the sheet closes")
        #expect(harness.model.rowWarnings["hello"]
            == "The file changed while you were reviewing it. Review it again.")
        #expect(harness.toasts.isEmpty)
    }

    @Test func aFailedApprovalSaysSo() async {
        let harness = await harness()
        await harness.service.set(outcome: nil, error: true)
        await harness.model.beginApproval("hello")
        await harness.model.confirmApproval()
        #expect(harness.model.review == nil)
        #expect(harness.model.errorMessage == "Could not approve the script.")
    }

    @Test func reviewChangesDiffsAgainstTheApprovedCopy() async throws {
        let harness = await harness(approved: CommandsFixtures.shaB)
        #expect(harness.model.commands.first?.status == .changedSinceApproval)
        let old = CommandsFixtures.helloText.replacingOccurrences(of: "name = Hello", with: "name = Hi")
        await harness.service.set(approvedContent: Data(old.utf8))
        await harness.model.perform(.reviewChanges, on: "hello")
        let review = try #require(harness.model.review)
        #expect(review.title == "Approve the new “Hello”?")
        let diff = try #require(review.diff)
        #expect(diff.contains(CommandDiffLine(kind: .removed, text: "# sereno: name = Hi")))
        #expect(diff.contains(CommandDiffLine(kind: .added, text: "# sereno: name = Hello")))
    }

    @Test func revokeNeedsNoPrompt() async {
        let harness = await harness(approved: CommandsFixtures.shaA)
        await harness.model.revoke("hello")
        #expect(await harness.service.revoked == ["hello"])
        #expect(harness.reasons.isEmpty)
        #expect(harness.toasts == ["Approval revoked for “Hello”"])
    }

    @Test func runWithoutRequiredParamsRunsAtOnce() async {
        let harness = await harness(approved: CommandsFixtures.shaA)
        await harness.model.perform(.testRun, on: "hello")
        let runs = await harness.service.testRuns
        #expect(runs.map(\.slug) == ["hello"])
        #expect(runs.first?.params.isEmpty == true)
        #expect(harness.model.testRequest == nil)
        #expect(harness.model.selectedSlug == "hello")
        #expect(harness.model.testResults["hello"].flatMap(CommandsText.testRunLine) == "Exit 0 · 1.2 s")
        #expect(!harness.model.isTesting("hello"))
    }

    @Test func runIsReadyOnly() async {
        let harness = await harness()
        await harness.model.beginTestRun("hello")
        #expect(await harness.service.testRuns.isEmpty)
    }

    @Test func runAsksForRequiredParams() async throws {
        let lamp = CommandsPreview.file("lamp", CommandsFixtures.paramsText, sha: CommandsFixtures.shaA)
        let harness = CommandsHarness(CommandsFixtures.snapshot(
            files: [lamp], approvals: [CommandsPreview.approval("lamp", sha: CommandsFixtures.shaA)]
        ))
        await harness.model.refresh()
        await harness.model.perform(.testRun, on: "lamp")
        var request = try #require(harness.model.testRequest)
        #expect(request.drafts.map(\.label) == ["samples", "mode", "verbose"])
        #expect(request.drafts[0].problem == "Required by the script.")
        #expect(!request.canRun)
        request.drafts[0].text = "-3"
        #expect(request.drafts[0].problem == "Can't start with “-”.")
        request.drafts[0].text = "2.5"
        #expect(request.drafts[0].problem == "Must be a whole number.")
        request.drafts[1].text = "slow"
        #expect(request.drafts[1].problem == "Must be one of fast, full.")
        request.drafts[0].text = "3"
        request.drafts[1].text = ""
        request.drafts[2].flag = true
        #expect(request.canRun)
        #expect(request.params == ["samples": 3, "verbose": true])
        harness.model.testRequest = request
        await harness.model.confirmTestRun()
        let runs = await harness.service.testRuns
        #expect(runs.first?.params == ["samples": 3, "verbose": true])
        #expect(harness.model.testRequest == nil)
    }

    @Test func folderActionsAndCopy() async {
        let harness = await harness()
        await harness.model.openFolder()
        await harness.model.reveal("hello")
        harness.model.copyText("hello")
        #expect(await harness.service.openedFolder == 1)
        #expect(await harness.service.revealed == ["hello"])
        #expect(harness.copied == ["hello"])
        let listing = harness.model.commands[0]
        #expect(harness.model.chmodCommand(listing)
            == "chmod +x '/Users/someone/Library/Application Scripts/com.example.sereno/hello'")
    }

    @Test func aRemovedFileClearsSelectionAndWarnings() async {
        let harness = await harness()
        await harness.service.set(outcome: .fileChanged)
        await harness.model.beginApproval("hello")
        await harness.model.confirmApproval()
        harness.model.selectedSlug = "hello"
        await harness.service.set(snapshot: CommandsFixtures.snapshot(files: []))
        await harness.model.refresh()
        #expect(harness.model.selectedSlug == nil)
        #expect(harness.model.rowWarnings.isEmpty)
    }

    @Test func usedByListsFlowsNamingTheSlug() async {
        let flow = Flow(slug: "night", name: "Night check", actions: [
            Action(slug: "run", type: .runCommand, name: "Run", config: ["command": "hello"]),
        ])
        let harness = await harness(flows: [flow])
        #expect(harness.model.usedBy("hello").map(\.name) == ["Night check"])
        #expect(harness.model.usedBy("other").isEmpty)
    }

    @Test func reloadsOnCommandsChanged() async throws {
        let harness = await harness()
        let (events, continuation) = AsyncStream<RuntimeEvent>.makeStream()
        await harness.model.start(events: events)
        let before = await harness.service.catalogCalls
        await harness.service.set(snapshot: CommandsFixtures.snapshot(files: []))
        continuation.yield(.approvalsChanged)
        continuation.yield(.commandsChanged)
        let deadline = ContinuousClock.now + testWaitLimit
        while harness.model.commands.isEmpty == false, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.model.commands.isEmpty)
        #expect(await harness.service.catalogCalls == before + 1, "only commandsChanged reloads")
        harness.model.stop()
        continuation.finish()
    }
}
