// InspectorRedesignTests — mockup 09 as built (D-137, D-138): the HTTP tab map, unticked rows, the Auth helper, the
// key/value section's empty and filled states, the problems pill and the field-less top line.

import FlowEngine
@testable import FlowUI
import Testing

@Suite("Inspector redesign: the HTTP tab map (D-138)")
struct HTTPTabMapTests {
    @Test("every HTTP Request field has exactly one place: the request bar or one tab")
    func everyFieldOnce() {
        let fields = ActionSchemas.fields(for: .httpRequest)
        #expect(fields.allSatisfy { $0.httpPlacement != nil })
        var placed: [String] = []
        let config: [[String: JSONValue]] = [["content_type": "json"], ["content_type": "raw"]]
        for config in config {
            placed += HTTPRequestLayout.barFields(config: config).map(\.id)
            for tab in HTTPTab.allCases {
                placed += HTTPRequestLayout.fields(in: tab, config: config).map(\.id)
            }
        }
        #expect(Set(placed) == Set(fields.map(\.id)), "every field shows somewhere")
        let raw: [String: JSONValue] = ["content_type": "raw"]
        let once = HTTPRequestLayout.barFields(config: raw).map(\.id)
            + HTTPTab.allCases.flatMap { HTTPRequestLayout.fields(in: $0, config: raw).map(\.id) }
        #expect(once.count == Set(once).count, "no field shows twice for one config")
        #expect(Set(fields.flatMap(\.writtenKeys)) == SchemaFixtures.configKeys[.httpRequest])
    }

    @Test("the bar holds Method then URL; Settings holds the common keys; no other type has a place")
    func placements() {
        #expect(HTTPRequestLayout.barFields(config: [:]).map(\.key) == ["url", "method"])
        #expect(HTTPRequestLayout.keys(in: .settings).isSuperset(of: ActionSchemas.commonKeys))
        #expect(HTTPRequestLayout.placement(ofKey: "timeout_seconds") == .tab(.settings))
        #expect(HTTPRequestLayout.placement(ofKey: "headers") == .tab(.headers))
        #expect(HTTPRequestLayout.placement(ofKey: "url") == .requestBar)
        #expect(HTTPRequestLayout.fields(in: .auth, config: [:]).isEmpty)
        for type in ActionType.allCases where type != .httpRequest {
            #expect(ActionSchemas.fields(for: type).allSatisfy { $0.httpPlacement == nil }, "\(type)")
        }
    }

    @Test("tab titles carry counts, unticked rows included; the keys wrap")
    func titlesAndKeys() {
        let config: [String: JSONValue] = ["headers": ["Accept": "application/json", "X": "1"]]
        #expect(HTTPRequestLayout.title(of: .headers, config: config) == "Headers (2)")
        #expect(HTTPRequestLayout.title(of: .params, config: config) == "Params")
        #expect(HTTPRequestLayout.title(of: .params, config: config, unticked: 1) == "Params (1)")
        #expect(HTTPRequestLayout.title(of: .auth, config: config) == "Auth")
        #expect(HTTPRequestLayout.tab(after: .settings, step: 1) == .params)
        #expect(HTTPRequestLayout.tab(after: .params, step: -1) == .settings)
        #expect(HTTPRequestLayout.tab(after: .headers, step: 1) == .body)
    }
}

@Suite("Inspector redesign: key/value rows (D-137, D-138)")
@MainActor
struct KeyValueRowsTests {
    @Test("an unticked row stays in the editor and never reaches config")
    func untickedNeverReachesConfig() throws {
        let action = Action(slug: "web", type: .httpRequest, name: "Web", config: [
            "url": "https://example.com", "headers": ["Accept": "application/json", "X-Debug": "1"],
        ])
        let document = EditorDocument(
            flow: Flow(slug: "f", name: "F", actions: [action]), runtime: nil, clipboard: MemoryClipboard(),
            autosaveDelay: nil
        )
        let state = InspectorViewState()
        let rows = state.rows(for: action.id, field: "headers", stored: action.config["headers"])
        let debug = try #require(rows.rows.first { $0.key == "X-Debug" })
        state.edit(action.id, field: "headers", in: document) { $0.setEnabled(debug.id, false) }
        #expect(document.action(id: action.id)?.config["headers"] == ["Accept": "application/json"])
        let kept = state.rows(
            for: action.id,
            field: "headers",
            stored: document.action(id: action.id)?.config["headers"]
        )
        #expect(kept.rows.map(\.key) == ["Accept", "X-Debug"], "the unticked row is still listed")
        #expect(kept.untickedCount == 1)
        // A new key typed on an unticked row is still not sent.
        state.edit(action.id, field: "headers", in: document) { $0.setKey(debug.id, "X-Trace") }
        #expect(document.action(id: action.id)?.config["headers"] == ["Accept": "application/json"])
        // Ticking it again sends it.
        state.edit(action.id, field: "headers", in: document) { $0.setEnabled(debug.id, true) }
        #expect(document.action(id: action.id)?.config["headers"] == ["Accept": "application/json", "X-Trace": "1"])
        // Unticking the last sent row removes the key: an empty object is not stored.
        state.edit(action.id, field: "headers", in: document) { rows in
            for row in rows.rows {
                rows.setEnabled(row.id, false)
            }
        }
        #expect(document.flow.actions[0].config.keys.sorted() == ["url"], "no empty or null headers are stored")
    }

    @Test("an edit elsewhere (undo, Auth, Raw JSON) is followed; unticked and half-typed rows stay")
    func followsTheStore() {
        var rows = KeyValueRows(["a": "1", "b": "2"])
        let b = rows.rows[1].id
        rows.setEnabled(b, false)
        rows.add()
        rows.follow(["a": "9", "c": "3"])
        #expect(rows.rows.map(\.key) == ["a", "b", "", "c"])
        #expect(rows.object == ["a": "9", "c": "3"])
        rows.follow(nil)
        #expect(rows.rows.map(\.key) == ["b", ""])
    }

    @Test("an empty section is one line; a flat object is rows; a nested one keeps the JSON editor")
    func emptyAndFilled() {
        #expect(KeyValueRows(nil).isEmpty)
        #expect(KeyValueRows(.object([:])).isEmpty)
        #expect(KeyValueRows.isFlat(nil) && KeyValueRows.isFlat(.object([:])))
        let filled = KeyValueRows(["q": "{{ trigger.city }}", "units": "metric", "hours": 6])
        #expect(filled.rows.map(\.key) == ["hours", "q", "units"])
        #expect(filled.rows.map(\.text) == ["6", "{{ trigger.city }}", "metric"])
        #expect(KeyValueRows.isFlat(["q": "x", "n": 1, "on": true, "none": .null]))
        #expect(!KeyValueRows.isFlat(["location": ["city": "x"]]))
        #expect(!KeyValueRows.isFlat(["a", "b"]))
    }

    @Test("a value keeps its kind: text stays text, a number typed over a number stays a number")
    func valueKinds() {
        var rows = KeyValueRows(["n": 6, "s": "6"])
        rows.setText(rows.rows[0].id, "7")
        rows.setText(rows.rows[1].id, "7")
        #expect(rows.object == ["n": 7, "s": "7"])
        rows.setText(rows.rows[0].id, "seven")
        #expect(rows.object == ["n": "seven", "s": "7"])
    }

    @Test("↩ in the last row's value starts a row (its key is focused next); ↩ in another row changes nothing")
    func returnInLastValue() throws {
        var rows = KeyValueRows(["a": "1", "b": "2"])
        let first = rows.rows[0].id
        let last = rows.rows[1].id
        #expect(rows.returnInValue(of: first) == nil)
        #expect(rows.rows.count == 2)
        let returned = rows.returnInValue(of: last)
        let added = try #require(returned)
        #expect(rows.rows.map(\.key) == ["a", "b", ""])
        #expect(rows.rows.last?.id == added)
        #expect(rows.object == ["a": "1", "b": "2"], "the new row has no key yet, so nothing is written")
        #expect(rows.returnInValue(of: last) == nil, "b is no longer the last row")
    }

    @Test("the ghost row's placeholder names what it adds")
    func ghostTitles() {
        #expect(HTTPRequestLayout.ghostTitle(forKey: "query") == "Add a parameter\u{2026}")
        #expect(HTTPRequestLayout.ghostTitle(forKey: "headers") == "Add a header\u{2026}")
    }
}

@Suite("Inspector redesign: the Auth helper (D-138)")
struct HTTPAuthTests {
    @Test("Bearer and Basic write the Authorization header and read it back")
    func headerRoundTrip() {
        for style in [HTTPAuth.Style.bearer, .basic] {
            var config: [String: JSONValue] = ["headers": ["Accept": "application/json"]]
            let state = HTTPAuth.State.credential(name: "forecast_api", style: style, queryKey: nil)
            InspectorFieldCoding.apply(HTTPAuth.edits(setting: state, in: config), to: &config)
            let prefix = style == .bearer ? "Bearer " : "Basic "
            #expect(config["headers"]?
                .objectValue?["Authorization"] == .string(prefix + "{{ credentials.forecast_api }}"))
            #expect(config["headers"]?.objectValue?["Accept"] == "application/json")
            #expect(HTTPAuth.state(in: config) == state)
        }
    }

    @Test("a query parameter writes `?key=` and reads it back; switching to a header removes it")
    func queryRoundTrip() {
        var config: [String: JSONValue] = [:]
        let query = HTTPAuth.State.credential(name: "weather", style: .query, queryKey: "appid")
        InspectorFieldCoding.apply(HTTPAuth.edits(setting: query, in: config), to: &config)
        #expect(config["query"] == ["appid": "{{ credentials.weather }}"])
        #expect(!config.keys.contains("headers"))
        #expect(HTTPAuth.state(in: config) == query)
        let bearer = HTTPAuth.State.credential(name: "weather", style: .bearer, queryKey: nil)
        InspectorFieldCoding.apply(HTTPAuth.edits(setting: bearer, in: config), to: &config)
        #expect(!config.keys.contains("query"))
        #expect(HTTPAuth.state(in: config) == bearer)
        InspectorFieldCoding.apply(HTTPAuth.edits(setting: .none, in: config), to: &config)
        #expect(config.isEmpty)
        #expect(HTTPAuth.state(in: config) == .none)
    }

    @Test("Basic says what the credential must hold; Bearer and query do not")
    @MainActor
    func basicNote() {
        let note = "The credential holds the base64 of user:password; Sereno sends it as-is."
        #expect(HTTPAuthPanel.note(for: .credential(name: "a", style: .basic, queryKey: nil)) == note)
        #expect(HTTPAuthPanel.note(for: .credential(name: "a", style: .bearer, queryKey: nil)) != note)
        #expect(HTTPAuthPanel.note(for: .credential(name: "a", style: .query, queryKey: "key")) != note)
    }

    @Test("a header it cannot parse reads Custom; any case of the header name is read")
    func custom() {
        #expect(HTTPAuth.state(in: ["headers": ["Authorization": "Token abc"]]) == .custom)
        #expect(HTTPAuth.state(in: ["headers": ["Authorization": "Bearer {{ credentials.a }} x"]]) == .custom)
        #expect(HTTPAuth.state(in: ["headers": ["authorization": "Bearer {{credentials.a}}"]])
            == .credential(name: "a", style: .bearer, queryKey: nil))
        #expect(HTTPAuth.state(in: ["headers": ["Accept": "x"]]) == .none)
        var config: [String: JSONValue] = ["headers": ["authorization": "Token abc"]]
        let bearer = HTTPAuth.State.credential(name: "b", style: .bearer, queryKey: nil)
        InspectorFieldCoding.apply(HTTPAuth.edits(setting: bearer, in: config), to: &config)
        #expect(config["headers"] == ["Authorization": "Bearer {{ credentials.b }}"], "the custom header is replaced")
    }
}

@Suite("Inspector redesign: problems pill and top line (D-137, D-138)")
struct InspectorProblemsPlacementTests {
    /// A webhook trigger and an HTTP Request with no URL and no edge into it: one field problem, one field-less.
    static var flow: Flow {
        Flow(slug: "f", name: "F", actions: [
            Action(slug: "start", type: .webhook, name: "Hook", config: ["path": "x"]),
            Action(slug: "web", type: .httpRequest, name: "Web"),
        ])
    }

    static func problems(_ flow: Flow = flow, _ slug: Slug = "web") -> InspectorProblems {
        let action = flow.actions.first { $0.slug == slug }
        return InspectorProblems(
            issues: flow.validate(), action: slug, type: action?.type ?? .httpRequest, config: action?.config ?? [:]
        )
    }

    @Test("the pill counts exactly the problems")
    func pillCount() {
        let problems = Self.problems()
        #expect(problems.count == problems.problems.count)
        #expect(problems.count == problems.onFields.count + problems.fieldless.count)
        #expect(problems.pillTitle == "\(problems.count) problems")
        #expect(problems.problems.map(\.text).contains("Request URL is required."))
        #expect(problems.problems.map(\.text).contains("Not reachable from any trigger."))
        #expect(problems.hasError)
    }

    @Test("the top line holds only the problems without a field")
    func fieldlessOnly() throws {
        let problems = Self.problems()
        #expect(problems.fieldless.map(\.text) == ["Not reachable from any trigger."])
        #expect(problems.fieldless.allSatisfy { $0.fieldKey == nil && $0.showsOnCanvas })
        #expect(!problems.fieldless.contains { $0.text == "Request URL is required." })
        var reachable = Self.flow
        reachable.edges.append(Edge(from: "start", to: "web"))
        #expect(Self.problems(reachable).fieldless.isEmpty)
        let url = try #require(problems.messages(forKeys: ["url"]).first)
        #expect(url.text == "Request URL is required.")
    }

    @Test("a tab with a problem is flagged; a problem is listed once")
    func tabDotAndOnce() {
        let flow = Flow(slug: "f", name: "F", actions: [Action(
            slug: "web", type: .httpRequest, name: "Web",
            config: ["url": "https://x", "headers": ["X": "{{ nope.value }}"], "insecure_tls": "yes"]
        )])
        let problems = Self.problems(flow)
        #expect(problems.hasProblem(inKeys: HTTPRequestLayout.keys(in: .headers)))
        #expect(problems.hasProblem(inKeys: HTTPRequestLayout.keys(in: .settings)), "\(problems.problems)")
        #expect(!problems.hasProblem(inKeys: HTTPRequestLayout.keys(in: .params)))
        #expect(problems.problems.count == Set(problems.problems.map(\.id)).count)
        let texts = problems.problems.map(\.text)
        #expect(texts.count == Set(texts).count)
    }
}
