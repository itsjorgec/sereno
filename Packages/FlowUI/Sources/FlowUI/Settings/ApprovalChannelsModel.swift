// ApprovalChannelsModel — the state behind Settings › Approval channels (D-146) and its guides (D-147): the channel
// list with status and open counts, the selected channel's editor (saves on commit), Public URL, port, the
// reachability result (kept until the pane is left; nothing is checked on appear or on a timer), and the open guide
// with its ticks. Talks to the runtime only through `ApprovalChannelsService`.

import FlowServices
import FlowStore
import Foundation
import Observation

/// What the editor or the Public URL group should focus next ("Fill in <field>", Rename).
enum ApprovalFocus: Hashable, Sendable {
    case name
    case field(GuideField)
}

@MainActor
@Observable
final class ApprovalChannelsModel {
    struct Row: Identifiable, Hashable {
        var record: ApprovalChannelRecord
        var status: ApprovalChannelStatus
        var openCount: Int

        var id: UUID {
            record.id
        }
    }

    /// A line under the Public URL field.
    enum PublicURLLine: Hashable {
        case note(String)
        case error(String)
    }

    /// "New credential…" from a credential popup: the preset, and which editor field takes the saved name.
    struct NewCredentialRequest: Identifiable, Hashable {
        enum Target: Hashable { case token, signingSecret }

        let preset: GuideCredential
        let target: Target

        var id: String {
            preset.name
        }
    }

    private(set) var rows: [Row] = []
    private(set) var isLoaded = false
    private(set) var selectedID: UUID?
    /// The selected channel's fields; edits commit through ``commitDraft()``.
    var draft: ApprovalChannelDraft?
    /// The text field beside the responder chips.
    var responderText = ""
    private(set) var credentialNames: [String] = []

    private(set) var publicURL: String?
    var publicURLText = ""
    private(set) var publicURLLine: PublicURLLine?
    private(set) var port: UInt16 = ApprovalServerConfiguration.defaultPort
    var portText = String(ApprovalServerConfiguration.defaultPort)
    private(set) var portNote: String?

    private(set) var reachability: ReachabilityResult?
    private(set) var checking = false
    /// A one-line, secret-free error from the last change.
    private(set) var errorMessage: String?

    private(set) var openGuide: Guide?
    private(set) var guideProgress = GuideProgress()
    /// The channel whose editor opened the guide (its "Fill in" buttons return there).
    private(set) var guideChannelID: UUID?
    var focusRequest: ApprovalFocus?
    var pendingDelete: Row?
    var newCredential: NewCredentialRequest?

    @ObservationIgnored private let service: any ApprovalChannelsService
    @ObservationIgnored private let progressStore: GuideProgressStore
    @ObservationIgnored private let wording: ApprovalWording

    init(
        service: any ApprovalChannelsService,
        defaults: UserDefaults = .standard,
        wording: ApprovalWording = ApprovalWording()
    ) {
        self.service = service
        progressStore = GuideProgressStore(defaults: defaults)
        self.wording = wording
    }

    // MARK: - Derived

    var selectedRow: Row? {
        rows.first { $0.id == selectedID }
    }

    /// Whether an enabled Slack, Discord or Teams channel exists (the listener runs only then).
    var remoteChannelOn: Bool {
        rows.contains { $0.record.kind.isRemote && $0.record.enabled }
    }

    var forwardAddress: String {
        AppRuntime.approvalsForwardAddress(port: port)
    }

    /// `https://<host>/approvals/<kind>`, or `nil` without a Public URL.
    func vendorURL(_ kind: ApprovalChannelRecord.Kind) -> String? {
        AppRuntime.approvalsVendorURL(publicURL: publicURL, kind: kind)
    }

    var reachabilityBlocker: String? {
        ApprovalChannelsText.reachabilityBlocker(publicURL: publicURL, remoteChannelOn: remoteChannelOn)
    }

    var consentLine: String? {
        publicURL.map { ApprovalChannelsText.consent(host: ApprovalChannelsText.host(of: $0)) }
    }

    /// The result line under "Check reachability" (D-146), or "Checking…".
    var reachabilityLine: String? {
        if checking {
            return "Checking…"
        }
        return reachability?.sentence(wording: wording, port: port)
    }

    var reachabilityPassed: Bool {
        if case .reachable = reachability {
            return true
        }
        return false
    }

    var portMessage: String? {
        Self.parsePort(portText) == nil ? "Port must be a whole number from 1 to 65535." : nil
    }

    var guideValues: GuideValues {
        GuideValues(publicURL: publicURL, port: port)
    }

    /// The slug Flows use for the selected channel, as the draft's name would make it.
    var draftSlug: String? {
        guard let row = selectedRow, let draft else { return nil }
        return slug(for: row.record, name: draft.name)
    }

    static func parsePort(_ text: String) -> UInt16? {
        guard let value = UInt16(text.trimmingCharacters(in: .whitespaces)), value >= 1 else { return nil }
        return value
    }

    // MARK: - Loading

    /// Reads channels, statuses, credential names, the Public URL and the port. Never checks reachability.
    func load() async {
        port = await service.port()
        portText = String(port)
        publicURL = await service.publicURL()
        publicURLText = publicURL ?? ""
        await reloadChannels()
        isLoaded = true
    }

    /// Re-reads the list after an `approvalsChanged` event; the editor keeps what is being typed.
    func reloadChannels() async {
        do {
            let records = try await service.channels()
            var built: [Row] = []
            for record in records {
                let readiness = await service.readiness(record)
                let open = await service.openCount(channelID: record.id)
                built.append(Row(record: record, status: ApprovalChannelStatus(readiness), openCount: open))
            }
            rows = built
        } catch {
            errorMessage = "Could not load the approval channels."
        }
        credentialNames = await service.credentialNames()
        if selectedID.map({ id in !rows.contains { $0.id == id } }) ?? true {
            select(rows.first?.id)
        } else if draft == nil, let row = selectedRow {
            draft = ApprovalChannelDraft(row.record)
        }
    }

    // MARK: - Channels

    func select(_ id: UUID?) {
        guard id != selectedID || draft == nil else { return }
        selectedID = id
        draft = selectedRow.map { ApprovalChannelDraft($0.record) }
        responderText = ""
    }

    /// Saves the editor's values to the selected channel (D-146 "saves on commit").
    func commitDraft() async {
        guard let row = selectedRow, var draft else { return }
        if !responderText.allSatisfy(\.isWhitespace) {
            draft.addResponders(from: responderText)
            responderText = ""
            self.draft = draft
        }
        var record = draft.applied(to: row.record)
        record.slug = slug(for: row.record, name: draft.name)
        guard record != row.record else { return }
        await persist(record)
    }

    func removeResponder(_ id: String) async {
        draft?.responders.removeAll { $0 == id }
        await commitDraft()
    }

    /// Turns a channel on or off; off is refused while it has open questions (the switch is disabled then too).
    func setEnabled(_ enabled: Bool, for id: UUID) async {
        guard let row = rows.first(where: { $0.id == id }), row.record.enabled != enabled else { return }
        if !enabled, row.openCount > 0 {
            errorMessage = ApprovalChannelStatus.openQuestionsTooltip(row.openCount)
            return
        }
        var record = row.record
        record.enabled = enabled
        await persist(record)
    }

    /// "Add channel" › kind: a new channel, off until the user turns it on, selected with its name focused.
    func add(_ kind: ApprovalChannelRecord.Kind) async {
        guard kind.isRemote else { return }
        let name = kind.word
        let taken = Set(rows.map(\.record.slug))
        let record = ApprovalChannelRecord(
            slug: ApprovalChannelSlug.derive(from: name, kind: kind, taken: taken),
            kind: kind, name: name, enabled: false,
            config: ApprovalChannelDraft(ApprovalChannelRecord(slug: "x", kind: kind, name: name))
                .applied(to: ApprovalChannelRecord(slug: "x", kind: kind, name: name)).config
        )
        if let saved = await persist(record) {
            select(saved.id)
            focusRequest = .name
        }
    }

    func rename(_ id: UUID) {
        select(id)
        focusRequest = .name
    }

    func requestDelete(_ id: UUID) {
        guard let row = rows.first(where: { $0.id == id }), !row.record.isBuiltIn, row.openCount == 0 else { return }
        pendingDelete = row
    }

    func confirmDelete() async {
        guard let row = pendingDelete else { return }
        pendingDelete = nil
        do {
            try await service.delete(id: row.id)
            errorMessage = nil
        } catch let error as ApprovalRuntimeError {
            errorMessage = error.description
        } catch {
            errorMessage = "Could not delete the channel."
        }
        if selectedID == row.id {
            selectedID = nil
            draft = nil
        }
        await reloadChannels()
    }

    @discardableResult
    private func persist(_ record: ApprovalChannelRecord) async -> ApprovalChannelRecord? {
        do {
            let saved = try await service.save(record)
            errorMessage = nil
            await reloadChannels()
            if saved.id == selectedID, var draft {
                // Keep what is being typed, take what was stored (a trimmed name).
                draft.name = saved.name
                self.draft = draft
            }
            return saved
        } catch let error as ApprovalRuntimeError {
            errorMessage = error.description
        } catch {
            errorMessage = "Could not save the channel."
        }
        await reloadChannels()
        return nil
    }

    /// The slug follows the name until a Flow names the channel (D-146); the built-in channel keeps `mac`.
    private func slug(for record: ApprovalChannelRecord, name: String) -> String {
        guard !record.isBuiltIn, !service.slugsInUse().contains(record.slug) else { return record.slug }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return record.slug }
        let taken = Set(rows.filter { $0.id != record.id }.map(\.record.slug))
        return ApprovalChannelSlug.derive(from: trimmed, kind: record.kind, taken: taken)
    }

    // MARK: - Public URL, port, reachability

    /// Commits the Public URL field (D-146): refuses `http://` and this Mac's own addresses, notes a dropped path.
    func commitPublicURL() async {
        let check = PublicURLCheck.evaluate(publicURLText)
        let text: String
        switch check {
        case let .refuse(message):
            publicURLLine = .error(message)
            return
        case .clear:
            guard publicURL != nil else {
                publicURLLine = nil
                return
            }
            text = ""
        case let .save(typed, _):
            text = typed
        }
        do {
            let stored = try await service.setPublicURL(text)
            if publicURL != stored {
                reachability = nil
            }
            publicURL = stored
            publicURLText = stored ?? ""
            if case .save(_, true) = check, let stored {
                publicURLLine = .note(PublicURLCheck.droppedPathNote(stored: stored))
            } else {
                publicURLLine = nil
            }
            await reloadChannels()
        } catch {
            publicURLLine = .error("Could not save the public URL.")
        }
    }

    func applyPort() async {
        guard let value = Self.parsePort(portText) else { return }
        do {
            try await service.setPort(Int(value))
            port = value
            portNote = "Applied."
        } catch let error as ApprovalRuntimeError {
            portNote = error.description
        } catch {
            portNote = "Could not apply the port."
        }
    }

    /// "Check reachability": one request, on this click only.
    func checkReachability() async {
        guard reachabilityBlocker == nil, !checking else { return }
        checking = true
        reachability = await service.checkReachability()
        checking = false
    }

    // MARK: - Guides

    /// Shows `guide` in place of the pane's content; `channelID` is the editor it came from.
    func showGuide(_ guide: Guide, from channelID: UUID? = nil) {
        guideProgress = progressStore.load(guide.slug)
        guideChannelID = channelID
        openGuide = guide
    }

    func closeGuide() {
        openGuide = nil
    }

    func toggleStep(_ index: Int) {
        guard let guide = openGuide else { return }
        guideProgress.toggle(index, in: guide)
        progressStore.save(guideProgress, for: guide.slug)
    }

    /// "Fill in <field>": back to the pane, with the channel the guide is about selected and the field focused.
    func fill(_ field: GuideField) async {
        let guide = openGuide
        closeGuide()
        if field != .publicURL, let kind = guide.flatMap(Self.kind(of:)) {
            if let id = guideChannelID, rows.contains(where: { $0.id == id }) {
                select(id)
            } else if let first = rows.first(where: { $0.record.kind == kind }) {
                select(first.id)
            } else {
                await add(kind)
            }
        }
        focusRequest = .field(field)
    }

    /// A guide step's "Save as credential" (D-147): the value goes to the secret store and is dropped. On success
    /// the step is ticked and, when the guide is about the selected channel's kind, the editor names the credential.
    func saveCredential(step index: Int, name: String, kind: CredentialKind, secret: String) async
        -> ApprovalCredentialSave
    {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let result = await service.saveCredential(name: trimmed, kind: kind, secret: secret)
        guard result == .saved else { return result }
        credentialNames = await service.credentialNames()
        if let guide = openGuide {
            guideProgress.tick(index, in: guide)
            progressStore.save(guideProgress, for: guide.slug)
            if let preset = guide.steps[safe: index]?.credential, let guideKind = Self.kind(of: guide) {
                await adopt(credential: trimmed, preset: preset, kind: guideKind)
            }
        }
        return result
    }

    /// "New credential…" from a popup: saves, then picks the new name in that popup.
    func saveNewCredential(_ request: NewCredentialRequest, name: String, secret: String) async
        -> ApprovalCredentialSave
    {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let result = await service.saveCredential(name: trimmed, kind: request.preset.kind, secret: secret)
        guard result == .saved else { return result }
        newCredential = nil
        credentialNames = await service.credentialNames()
        switch request.target {
        case .token: draft?.token = trimmed
        case .signingSecret: draft?.signingSecret = trimmed
        }
        await commitDraft()
        return result
    }

    private func adopt(credential name: String, preset: GuideCredential, kind: ApprovalChannelRecord.Kind) async {
        let id = guideChannelID ?? rows.first { $0.record.kind == kind }?.id
        guard let id, let row = rows.first(where: { $0.id == id }), row.record.kind == kind else { return }
        select(id)
        if preset.name == ApprovalChannelDraft.Preset.slackSigning {
            draft?.signingSecret = name
        } else {
            draft?.token = name
        }
        await commitDraft()
    }

    static func kind(of guide: Guide) -> ApprovalChannelRecord.Kind? {
        switch guide.slug {
        case ApprovalGuides.slackApprovals.slug: .slack
        case ApprovalGuides.discordApprovals.slug: .discord
        case ApprovalGuides.teamsApprovals.slug: .teams
        default: nil
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
