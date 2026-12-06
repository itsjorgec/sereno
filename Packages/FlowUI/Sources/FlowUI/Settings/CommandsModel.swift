// CommandsModel — the state behind Settings › Commands (D-163 to D-165, ADR 0042 §7, §10): the catalog snapshot, the
// selected row, the approval sheet (Touch ID first through `HostServices.authenticateOwner`; a refusal changes
// nothing), "Review changes…" against the approved copy, Revoke approval, Test run with its parameter sheet and
// result, Reveal in Finder and Open Scripts Folder. It reaches the runtime only through `CommandsService`
// (`AppRuntime` conforms), reloads on `RuntimeEvent.commandsChanged` and when the pane appears or the app becomes
// active. Parameter values and script output stay in memory for the result view; nothing here logs.

import FlowEngine
import FlowServices
import Foundation
import Observation

/// What the D-165 sheet shows: the file as scanned, its hash, and for "Review changes…" the diff to the approved copy.
struct CommandApprovalReview: Identifiable, Hashable {
    let slug: String
    let name: String
    /// The hash the sheet displays and `approveCommand(slug:sha256:)` is called with.
    let sha256: String
    let text: String
    let execPaths: [String]
    /// `nil` for a first approval; the unified diff for "Review changes…".
    let diff: [CommandDiffLine]?

    var id: String {
        slug + "@" + sha256
    }

    var isChange: Bool {
        diff != nil
    }

    var title: String {
        CommandsText.approveTitle(name, isChange: isChange)
    }

    var message: String {
        CommandsText.approveMessage(execPaths: execPaths)
    }
}

/// One parameter's literal in the Test run sheet (D-164: the D-166 controls, literals only).
struct CommandParamDraft: Identifiable, Hashable {
    let param: CommandParam
    var text: String
    var flag: Bool

    var id: String {
        param.id
    }

    init(_ param: CommandParam) {
        self.param = param
        switch param.defaultValue {
        case let .string(value)?: text = value
        case let .number(value)?: text = CommandsText.number(value)
        default: text = ""
        }
        flag = param.defaultValue == .bool(true)
        if text.isEmpty, case let .enumeration(members) = param.type, param.isRequired {
            text = members.first ?? ""
        }
    }

    /// The label: the id with `_` shown as spaces (D-166).
    var label: String {
        param.id.replacingOccurrences(of: "_", with: " ")
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespaces)
    }

    /// The value passed, or `nil` when an optional field is left empty or the text does not parse.
    var value: JSONValue? {
        switch param.type {
        case .boolean: return .bool(flag)
        case .integer:
            guard let number = Int(trimmed) else { return nil }
            return .number(Double(number))
        case .number:
            guard let number = Double(trimmed), number.isFinite else { return nil }
            return .number(number)
        case .string, .enumeration:
            return trimmed.isEmpty ? nil : .string(text)
        }
    }

    /// The field's error (D-166 words), or `nil`. The runtime checks the rest and answers `command_param_invalid`.
    var problem: String? {
        if case .boolean = param.type {
            return nil
        }
        if trimmed.isEmpty {
            return param.isRequired && param.defaultValue == nil ? "Required by the script." : nil
        }
        if trimmed.hasPrefix("-") {
            return "Can't start with “-”."
        }
        switch param.type {
        case .integer where Int(trimmed) == nil: return "Must be a whole number."
        case .number where value == nil: return "Must be a number."
        case let .enumeration(members) where !members.contains(trimmed):
            return "Must be one of \(members.joined(separator: ", "))."
        default: return nil
        }
    }
}

/// The Test run sheet for one script (D-164).
struct CommandTestRequest: Identifiable, Hashable {
    let slug: String
    let name: String
    var drafts: [CommandParamDraft]

    var id: String {
        slug
    }

    var canRun: Bool {
        drafts.allSatisfy { $0.problem == nil }
    }

    var params: [String: JSONValue] {
        var values: [String: JSONValue] = [:]
        for draft in drafts {
            if let value = draft.value {
                values[draft.param.id] = value
            }
        }
        return values
    }
}

@MainActor
@Observable
final class CommandsModel {
    private(set) var snapshot: CommandCatalogSnapshot?
    var selectedSlug: String?
    var review: CommandApprovalReview?
    var testRequest: CommandTestRequest?
    var otherFilesExpanded = false
    var showingGuide = false
    private(set) var approving = false
    /// The D-165 "The file changed while you were reviewing it." line, per row, until the row is approved.
    private(set) var rowWarnings: [String: String] = [:]
    /// The last Settings test run per script (kept until the pane goes).
    private(set) var testResults: [String: CommandTestRunResult] = [:]
    private(set) var testing: Set<String> = []
    private(set) var errorMessage: String?

    @ObservationIgnored private let service: any CommandsService
    @ObservationIgnored private let authenticate: @MainActor (String) async -> Bool
    @ObservationIgnored private let canAuthenticate: @MainActor () -> Bool
    @ObservationIgnored private let announce: @MainActor (String) -> Void
    @ObservationIgnored private let copyToClipboard: @MainActor (String) -> Void
    @ObservationIgnored private let flowSource: @MainActor () -> [Flow]
    @ObservationIgnored let openFlow: @MainActor (FlowID) -> Void
    @ObservationIgnored let now: @MainActor () -> Date
    @ObservationIgnored private var eventTask: Task<Void, Never>?

    init(
        service: any CommandsService,
        authenticate: @escaping @MainActor (String) async -> Bool,
        canAuthenticate: @escaping @MainActor () -> Bool,
        announce: @escaping @MainActor (String) -> Void = { _ in },
        copy: @escaping @MainActor (String) -> Void = { CopyJSON.copyToPasteboard($0) },
        flowSource: @escaping @MainActor () -> [Flow] = { [] },
        openFlow: @escaping @MainActor (FlowID) -> Void = { _ in },
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.service = service
        self.authenticate = authenticate
        self.canAuthenticate = canAuthenticate
        self.announce = announce
        copyToClipboard = copy
        self.flowSource = flowSource
        self.openFlow = openFlow
        self.now = now
    }

    /// The app's model: `AppRuntime` as the service, the host's owner authentication, toasts on `AppModel.message`.
    static func live(app: AppModel) -> CommandsModel {
        CommandsModel(
            service: app.runtime,
            authenticate: { [weak app] reason in
                guard let app else { return false }
                return await app.hostServices.authenticateOwner(reason: reason)
            },
            canAuthenticate: { [weak app] in app?.hostStatus.sensitiveConfirmation != .unavailable },
            announce: { [weak app] in app?.message = $0 },
            flowSource: { [weak app] in app?.currentFlows ?? [] },
            openFlow: { [weak app] in app?.open($0) }
        )
    }

    // MARK: - Lifecycle

    /// Reloads now and on every `commandsChanged` from `events`; safe to call again after `stop()`.
    func start(events: AsyncStream<RuntimeEvent>?) async {
        if let events, eventTask == nil {
            eventTask = Task { [weak self] in
                for await event in events where event == .commandsChanged {
                    await self?.refresh()
                }
            }
        }
        await refresh()
    }

    func stop() {
        eventTask?.cancel()
        eventTask = nil
    }

    /// Rescans the folder (D-163: on appear, on app activation, after every change).
    func refresh() async {
        let loaded = await service.commandCatalog()
        snapshot = loaded
        if let selectedSlug, loaded.command(selectedSlug) == nil {
            self.selectedSlug = nil
        }
        for slug in rowWarnings.keys where loaded.command(slug) == nil {
            rowWarnings[slug] = nil
        }
    }

    // MARK: - Derived

    var commands: [CommandListing] {
        snapshot?.commands ?? []
    }

    var otherFiles: [OtherScriptFile] {
        snapshot?.otherFiles ?? []
    }

    var isAvailable: Bool {
        snapshot?.available ?? true
    }

    /// No command and no other file: the D-163 empty state replaces the Scripts group.
    var isEmpty: Bool {
        snapshot != nil && commands.isEmpty && otherFiles.isEmpty
    }

    /// The folder path with the home folder as `~` (D-163).
    var folderPath: String? {
        snapshot?.folder.map { CommandsText.shortened($0.path) }
    }

    var folderExists: Bool {
        snapshot?.folderExists ?? false
    }

    /// The D-163 step 2 block with the real folder path.
    var exampleSetup: String? {
        snapshot?.folder.map { CommandsText.exampleSetup(folder: $0.path) }
    }

    var canApprove: Bool {
        canAuthenticate()
    }

    var selected: CommandListing? {
        selectedSlug.flatMap { snapshot?.command($0) }
    }

    func usedBy(_ slug: String) -> [Flow] {
        CommandsText.flows(using: slug, in: flowSource())
    }

    func chmodCommand(_ listing: CommandListing) -> String? {
        snapshot?.folder.map { CommandsText.chmodCommand(path: $0.appendingPathComponent(listing.slug).path) }
    }

    func isTesting(_ slug: String) -> Bool {
        testing.contains(slug)
    }

    // MARK: - Row actions

    func perform(_ action: CommandRowAction, on slug: String) async {
        selectedSlug = slug
        switch action {
        case .testRun: await beginTestRun(slug)
        case .approve, .reviewChanges: await beginApproval(slug)
        }
    }

    /// Opens the D-165 sheet over the file as last scanned; "Review changes…" adds the diff to the approved copy.
    func beginApproval(_ slug: String) async {
        guard canApprove, let listing = snapshot?.command(slug), let sha = listing.file.sha256,
              let contents = listing.file.contents, let text = String(bytes: contents, encoding: .utf8) else { return }
        var diff: [CommandDiffLine]?
        if listing.status == .changedSinceApproval, let approved = await service.approvedCommandContent(slug: slug) {
            diff = CommandLineDiff.unified(
                old: CommandLineDiff.lines(approved), new: CommandLineDiff.lines(contents)
            )
        }
        review = CommandApprovalReview(
            slug: slug,
            name: listing.displayName,
            sha256: sha,
            text: text,
            execPaths: CommandLint.execPaths(contents),
            diff: diff
        )
    }

    func cancelApproval() {
        review = nil
    }

    /// The sheet's primary button: owner authentication every time, then the approval at the hash the sheet showed.
    /// A cancelled or failed prompt leaves everything as it was, with no toast.
    func confirmApproval() async {
        guard let review, !approving else { return }
        approving = true
        defer { approving = false }
        guard await authenticate(CommandsText.approveReason(slug: review.slug)) else { return }
        do {
            let outcome = try await service.approveCommand(slug: review.slug, sha256: review.sha256)
            self.review = nil
            switch outcome {
            case .approved:
                rowWarnings[review.slug] = nil
                announce(CommandsText.approvedToast(review.name))
            case .fileChanged:
                rowWarnings[review.slug] = CommandsText.fileChangedWhileReviewing
            case .notFound, .notApprovable:
                break
            }
            errorMessage = nil
        } catch {
            self.review = nil
            errorMessage = CommandsText.approveFailed
        }
        await refresh()
    }

    /// Revoke approval (row menu): no prompt, it removes power (ADR 0042 §7).
    func revoke(_ slug: String) async {
        let name = snapshot?.command(slug)?.displayName ?? slug
        do {
            try await service.revokeCommandApproval(slug: slug)
            announce(CommandsText.revokedToast(name))
            errorMessage = nil
        } catch {
            errorMessage = CommandsText.revokeFailed
        }
        await refresh()
    }

    func reveal(_ slug: String) async {
        await service.revealCommand(slug: slug)
    }

    func openFolder() async {
        await service.openScriptsFolder()
    }

    /// Copy name (row menu) and the D-163 / D-164 copy buttons.
    func copyText(_ text: String) {
        copyToClipboard(text)
    }

    // MARK: - Test run

    /// Ready only. A script with required parameters asks for them first; otherwise it runs at once.
    func beginTestRun(_ slug: String) async {
        guard let listing = snapshot?.command(slug), listing.status.isReady, !testing.contains(slug) else { return }
        let params = listing.spec?.params ?? []
        if params.contains(where: \.isRequired) {
            testRequest = CommandTestRequest(
                slug: slug, name: listing.displayName, drafts: params.map(CommandParamDraft.init)
            )
            return
        }
        await runTest(slug, params: [:])
    }

    func cancelTestRun() {
        testRequest = nil
    }

    /// The parameter sheet's Run.
    func confirmTestRun() async {
        guard let request = testRequest, request.canRun else { return }
        testRequest = nil
        await runTest(request.slug, params: request.params)
    }

    private func runTest(_ slug: String, params: [String: JSONValue]) async {
        selectedSlug = slug
        testing.insert(slug)
        let result = await service.testRunCommand(slug: slug, params: params)
        testing.remove(slug)
        testResults[slug] = result
        await refresh()
    }
}
