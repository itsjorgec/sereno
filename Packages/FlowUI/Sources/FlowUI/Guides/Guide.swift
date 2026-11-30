// Guide — the data of a numbered "Show me how" guide (D-147; onboarding PRD "Guides look and behaviour"): a title,
// a preface, steps and closing paragraphs. Step text is inline Markdown: `**bold**` is a vendor's page or button name
// (drawn semibold), `` `code` `` is monospace. Values may hold `{host}` and `{port}`, filled by `GuideValues`. Pure
// data and logic, no SwiftUI; the view is `GuideView`.

import FlowStore
import Foundation

struct Guide: Sendable, Hashable, Identifiable {
    let slug: String
    let title: String
    let preface: String
    let steps: [GuideStep]
    /// Paragraphs after the last step ("To stop: …").
    let closing: [String]

    var id: String {
        slug
    }

    /// The line under the preface (D-147).
    static let asOfLine = "As of November 2026. Wording on these sites changes; if a button reads slightly "
        + "differently, take the one that means the same."
}

struct GuideStep: Sendable, Hashable {
    /// The step's first paragraph.
    let text: String
    /// Further paragraphs under the step's controls.
    let notes: [String]
    /// "Open <page>" buttons, each a fixed https address.
    let opens: [GuideLink]
    /// Copy buttons (D-129).
    let copies: [GuideCopy]
    /// The secret paste field with "Save as credential".
    let credential: GuideCredential?
    /// The editor fields this step fills ("Fill in <field>").
    let fields: [GuideField]
    /// Gates the steps after it until ticked.
    let required: Bool

    init(
        text: String,
        notes: [String] = [],
        opens: [GuideLink] = [],
        copies: [GuideCopy] = [],
        credential: GuideCredential? = nil,
        fields: [GuideField] = [],
        required: Bool = false
    ) {
        self.text = text
        self.notes = notes
        self.opens = opens
        self.copies = copies
        self.credential = credential
        self.fields = fields
        self.required = required
    }
}

struct GuideLink: Sendable, Hashable {
    /// The vendor page's name; the button reads "Open <title>".
    let title: String
    let url: String

    var buttonTitle: String {
        "Open " + title
    }
}

struct GuideCopy: Sendable, Hashable {
    let label: String
    /// May hold `{host}` and `{port}`.
    let value: String

    /// Whether the value needs the Public URL.
    var needsHost: Bool {
        value.contains(GuideValues.hostToken)
    }

    /// A multi-line value (the Slack manifest) shows only its button, "Copy app manifest".
    var isMultiline: Bool {
        value.contains("\n")
    }

    var buttonTitle: String {
        guard isMultiline, let first = label.first else { return "Copy" }
        return "Copy " + first.lowercased() + label.dropFirst()
    }
}

struct GuideCredential: Sendable, Hashable {
    /// The preset name (editable in the step).
    let name: String
    let kind: CredentialKind
}

/// A channel editor or Public URL field a step can focus ("Fill in Channel ID").
enum GuideField: String, Sendable, Hashable, CaseIterable {
    case publicURL = "Public URL"
    case channelID = "Channel ID"
    case whoCanAnswer = "Who can answer"
    case publicKey = "Public key"
    case appID = "App ID"
    case tenantID = "Tenant ID"

    var title: String {
        rawValue
    }

    var buttonTitle: String {
        "Fill in " + rawValue
    }
}

/// The pane's values a guide fills in: the Public URL (without `https://`) and the listener port.
struct GuideValues: Sendable, Hashable {
    static let hostToken = "{host}"
    static let portToken = "{port}"
    /// What a value that needs the Public URL shows while none is set (D-147).
    static let missingHost = "Set a public URL first"

    /// `host[:port]` of the stored Public URL, or `nil`.
    var host: String?
    var port: UInt16

    init(publicURL: String?, port: UInt16) {
        host = publicURL.map { url in
            url.hasPrefix("https://") ? String(url.dropFirst("https://".count)) : url
        }
        self.port = port
    }

    /// `text` with `{port}` filled, and `{host}` when a Public URL is set; `nil` when it needs a host and has none.
    func fill(_ text: String) -> String? {
        let ported = text.replacingOccurrences(of: Self.portToken, with: String(port))
        guard ported.contains(Self.hostToken) else { return ported }
        guard let host else { return nil }
        return ported.replacingOccurrences(of: Self.hostToken, with: host)
    }
}

/// Which steps are ticked, and which are locked behind an unticked required step (D-147).
struct GuideProgress: Sendable, Hashable {
    /// Ticked step indexes (zero-based).
    var done: Set<Int> = []

    func isDone(_ index: Int) -> Bool {
        done.contains(index)
    }

    /// A step is locked while any earlier required step is not ticked.
    func isLocked(_ index: Int, in guide: Guide) -> Bool {
        guide.steps.indices.contains { $0 < index && guide.steps[$0].required && !done.contains($0) }
    }

    /// Ticks or unticks `index`; a locked step does not change. Unticking a required step leaves later ticks as they
    /// are (they show locked again until it is ticked).
    mutating func toggle(_ index: Int, in guide: Guide) {
        guard guide.steps.indices.contains(index), !isLocked(index, in: guide) else { return }
        if done.contains(index) {
            done.remove(index)
        } else {
            done.insert(index)
        }
    }

    /// Ticks `index` (a saved credential, D-147) unless it is locked.
    mutating func tick(_ index: Int, in guide: Guide) {
        guard guide.steps.indices.contains(index), !isLocked(index, in: guide) else { return }
        done.insert(index)
    }
}

/// Ticks persist per Mac under `ui.guides.<slug>.done` (D-147).
struct GuideProgressStore {
    let defaults: UserDefaults

    static func key(_ slug: String) -> String {
        "ui.guides.\(slug).done"
    }

    func load(_ slug: String) -> GuideProgress {
        let stored = defaults.array(forKey: Self.key(slug)) as? [Int] ?? []
        return GuideProgress(done: Set(stored))
    }

    func save(_ progress: GuideProgress, for slug: String) {
        defaults.set(progress.done.sorted(), forKey: Self.key(slug))
    }
}
