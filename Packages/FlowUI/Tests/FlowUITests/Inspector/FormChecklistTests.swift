// FormChecklistTests — the D-47 checklist applied to every generated CONFIGURATION form (task 7b.4): labels, help,
// placeholders, units, option names, field order, and the row messages.

import FlowEngine
@testable import FlowUI
import Testing

@Suite("Inspector — form checklist (D-47)")
struct FormChecklistTests {
    /// Words that keep their capitals inside a sentence-case label.
    /// Acronyms, and "Flows", the product's own noun (D-144 "Ignore changes made by Flows").
    static let acronyms: Set<String> = ["URL", "TLS", "JSON", "HTTP", "Flows"]

    static func field(_ type: ActionType, _ key: String, variant: String = "") throws -> FieldSchema {
        try #require(ActionSchemas.fields(for: type).first { $0.key == key && $0.variant == variant })
    }

    @Test("every type has at least one field", arguments: ActionType.allCases)
    func everyTypeHasFields(type: ActionType) {
        #expect(!ActionSchemas.fields(for: type).isEmpty)
    }

    @Test("every label is non-empty sentence case in plain words", arguments: ActionType.allCases)
    func sentenceCaseLabels(type: ActionType) {
        for field in ActionSchemas.fields(for: type) {
            let words = field.label.split(separator: " ").map(String.init)
            #expect(words.first?.first?.isUppercase == true, "\(type.rawValue).\(field.key): \(field.label)")
            for word in words.dropFirst() where !Self.acronyms.contains(word) {
                #expect(word == word.lowercased(), "\(type.rawValue).\(field.key): \(field.label)")
            }
            #expect(!field.label.contains("_"), "\(type.rawValue).\(field.key) shows a raw key")
        }
    }

    @Test("every select option has a title, values are unique", arguments: ActionType.allCases)
    func optionTitles(type: ActionType) {
        for field in ActionSchemas.fields(for: type) {
            let options = field.kind.options + field.listOptions
            for option in options {
                #expect(!option.title.isEmpty, "\(type.rawValue).\(field.key).\(option.value)")
                #expect(!option.title.contains("_"), "\(type.rawValue).\(field.key): \(option.title)")
            }
            #expect(Set(options.map(\.value)).count == options.count)
        }
    }

    @Test("fields whose meaning or unit is not obvious carry a help line")
    func helpWhereNeeded() throws {
        let needed: [ActionType: [String]] = [
            .deviceEvent: ["debounce_ms", "only_if_changed", "value"],
            .schedule: [
                "catch_up",
                "offset_minutes",
                "days_of_week",
                "expression:cron",
                "expression:interval",
                "timezone",
            ],
            .webhook: ["respond_with", "secret", "path"],
            .httpRequest: ["insecure_tls", "headers", "fail_on_status"],
            .deviceAction: ["transition_ms", "verify"],
            .condition: ["rules"],
            .transform: ["template:build", "template:extract"],
            .delay: ["duration", "until"],
            .store: ["mode", "table", "key_fields"],
            .notify: ["actions"],
            .sendToFlow: ["mode", "payload"],
        ]
        for (type, ids) in needed {
            for id in ids {
                let help = try #require(ActionSchemas.fields(for: type).first { $0.id == id }).help ?? ""
                #expect(!help.isEmpty, "\(type.rawValue).\(id)")
                #expect(help.first?.isLowercase == false && help.hasSuffix("."), "\(type.rawValue).\(id): \(help)")
            }
        }
    }

    @Test("the credential reference is explained where secrets go")
    func credentialHelp() throws {
        #expect(try Self.field(.httpRequest, "headers").help?.contains("{{ credentials.") == true)
        #expect(try Self.field(.webhook, "secret").help?.contains("X-Sereno-Secret") == true)
    }

    @Test("placeholders are examples, never the key name", arguments: ActionType.allCases)
    func placeholdersAreExamples(type: ActionType) {
        for field in ActionSchemas.fields(for: type) {
            guard let placeholder = field.placeholder else { continue }
            #expect(placeholder != field.key && placeholder != field.label, "\(type.rawValue).\(field.key)")
        }
    }

    @Test("example placeholders on the fields users type first")
    func examplePlaceholders() throws {
        #expect(try Self.field(.httpRequest, "url").placeholder == "https://api.example.com/v1/\u{2026}")
        #expect(try Self.field(.schedule, "expression", variant: "cron").placeholder == "0 7 * * 1-5")
        #expect(try Self.field(.deviceAction, "value").placeholder == "{{ trigger.value }}")
        #expect(try Self.field(.notify, "title").placeholder
            == "{{ trigger.device.name }} is now {{ trigger.value_text }}")
        #expect(try Self.field(.notify, "body").placeholder
            == "Was {{ trigger.previous_value_text }} \u{00B7} {{ trigger.changed_at | format_date }}")
        #expect(try Self.field(.store, "table").placeholder == "living_room_readings")
    }

    @Test("every number carries a unit", arguments: ActionType.allCases)
    func numbersHaveUnits(type: ActionType) {
        for field in ActionSchemas.fields(for: type) {
            guard case let .number(unit) = field.kind else { continue }
            #expect(!(unit ?? "").isEmpty, "\(type.rawValue).\(field.key)")
        }
    }

    @Test("ranges come from the typed configs: whole milliseconds are at least 0")
    func numberRanges() throws {
        #expect(try Self.field(.deviceEvent, "debounce_ms").range == .atLeast(0))
        #expect(try Self.field(.deviceAction, "transition_ms").range == .atLeast(0))
    }

    @Test("field order: what a user fills first")
    func fieldOrder() {
        func keys(_ type: ActionType) -> [String] {
            var seen: [String] = []
            for field in ActionSchemas.fields(for: type) where !seen.contains(field.key) {
                seen.append(field.key)
            }
            return seen
        }
        #expect(keys(.deviceEvent) == [
            "device_id",
            "capability",
            "condition",
            "value",
            "debounce_ms",
            "held_for",
            "only_if_changed",
            "ignore_flow_writes",
        ])
        #expect(keys(.deviceAction) == ["mode", "device_id", "capability", "value", "transition_ms", "verify"])
        #expect(keys(.store) == ["table", "each", "row", "mode", "key_fields"])
        #expect(keys(.httpRequest) == [
            "url",
            "method",
            "query",
            "headers",
            "content_type",
            "body",
            "follow_redirects",
            "fail_on_status",
            "insecure_tls",
        ])
        #expect(keys(.sendToFlow) == ["target_flow", "mode", "payload"])
        #expect(keys(.schedule).prefix(2) == ["mode", "expression"])
        #expect(keys(.notify).last == "channel")
    }

    @Test("Device Action edits its value with the capability value control")
    func deviceActionValueKind() throws {
        let value = try Self.field(.deviceAction, "value")
        #expect(value.kind == .capabilityValue)
        #expect(value.coding == .typedLiteral)
        #expect(value.label == "Set to", "D-91: the row is labelled Set to, not Value")
        #expect(
            InspectorFieldRow.Layout.for(kind: value.kind) == .stacked,
            "D-48, D-91: it can become a template, so it is stacked"
        )
    }

    @Test("schedule timing rows show one label per mode and carry the summary")
    func scheduleTimingRows() {
        for (mode, label) in [("daily_at", "Time"), ("interval", "Every"), ("cron", "Cron expression")] {
            let rows = ActionSchemas.visibleFields(for: .schedule, config: ["mode": .string(mode)])
                .filter { $0.key == "expression" }
            #expect(rows.map(\.label) == [label])
            #expect(rows.first?.summary == .schedule)
        }
        let solar = ActionSchemas.visibleFields(for: .schedule, config: ["mode": "sunset"])
        #expect(solar.first { $0.key == "offset_minutes" }?.summary == .schedule)
    }

    @Test("select titles name the choice; raw values show as secondary only when different")
    func optionSecondary() throws {
        let respond = try Self.field(.webhook, "respond_with").kind.options
        #expect(respond.first?.title == "Right away (202 Accepted)")
        #expect(respond.first?.secondary == "202 immediately")
        let sound = try Self.field(.notify, "sound").kind.options
        #expect(sound.first?.secondary == nil, "Default / default differ only in case")
        #expect(FieldKind.Option(value: "starts_with", title: "starts with").secondary == nil)
        #expect(FieldKind.Option(value: "<", title: "is less than").secondary == "<")
    }
}

@Suite("Inspector — condition operators")
struct ConditionOperatorTests {
    @Test("every operator has a name; symbols and `in` keep the raw value as secondary")
    func names() {
        #expect(RulesModel.operatorOptions.count == ConditionConfig.Operator.allCases.count)
        #expect(RulesModel.operatorOptions.map(\.value) == RulesModel.operators)
        let titles = Dictionary(uniqueKeysWithValues: RulesModel.operatorOptions.map { ($0.value, $0) })
        #expect(titles["=="]?.title == "is equal to")
        #expect(titles["<"]?.title == "is less than")
        #expect(titles["<"]?.secondary == "<")
        #expect(titles["contains"]?.title == "contains")
        #expect(titles["contains"]?.secondary == nil)
        #expect(titles["is_null"]?.title == "is null")
        #expect(titles["is_null"]?.secondary == nil)
        #expect(titles["in"]?.secondary == "in")
        #expect(RulesModel.title(ofRaw: "~=") == "~=")
    }

    @Test("D-16 still holds: is_null and is_not_null hide the right side")
    func nullHidesRight() {
        #expect(!RuleRow(operator: "is_null").showsRightSide)
        #expect(!RuleRow(operator: "is_not_null").showsRightSide)
        #expect(RuleRow(operator: "<").showsRightSide)
    }

    @Test("the verdict note says how rules combine")
    func matchNote() async {
        let verdict = await RulesModel.verdict(config: ["match": "any", "rules": []], context: [:])
        #expect(verdict.matchNote == "any rule is enough")
    }
}

@Suite("Inspector — row messages read as sentences")
struct FieldMessageSentenceTests {
    static let url = FieldSchema("url", "Request URL", .template, required: true)
    static let rules = FieldSchema("rules", "Rules", .rules)
    static let headers = FieldSchema("headers", "Headers", .json)
    static let keys = FieldSchema("key_fields", "Key fields", .list)

    @Test("a predicate takes the label as its subject")
    func predicates() {
        #expect(InspectorFieldMessages.text(path: "url", message: "is required.", field: Self.url)
            == "Request URL is required.")
        #expect(InspectorFieldMessages.text(path: "url", message: "must not be empty.", field: Self.url)
            == "Request URL must not be empty.")
    }

    @Test("an engine clause is capitalised; a full engine sentence is kept")
    func clauses() {
        #expect(InspectorFieldMessages.text(
            path: "url", message: "expected an http or https URL, got \"x\".", field: Self.url
        ) == "Expected an http or https URL, got \"x\".")
        let cron = "A cron expression has 5 fields (minute hour day-of-month month day-of-week); found 2."
        #expect(InspectorFieldMessages.sentence(subject: "Cron expression", message: cron) == cron)
        #expect(InspectorFieldMessages.sentence(subject: "X", message: "") == "X is not valid.")
    }

    @Test("nested paths name the rule side, the member or the list item")
    func nested() {
        #expect(InspectorFieldMessages.text(path: "rules[1].right", message: "is required.", field: Self.rules)
            == "Rule 2 right side is required.")
        #expect(InspectorFieldMessages.text(
            path: "headers[\"X-Key\"]", message: "expected a string, got number.", field: Self.headers
        ) == "Expected a string, got number.")
        #expect(InspectorFieldMessages.subject(of: "headers[\"X-Key\"]", in: Self.headers)
            == "Header \u{201C}X-Key\u{201D}")
        #expect(InspectorFieldMessages.text(path: "key_fields[0]", message: "must not be empty.", field: Self.keys)
            == "Key fields, item 1 must not be empty.")
    }

    @Test("the engine's own issue on an action reads as a sentence")
    func fromEngine() throws {
        let action = Action(slug: "web", type: .httpRequest, name: "Web", config: ["url": "ftp://x"])
        let issue = try #require(ActionConfigs.issues(for: action).first { $0.field == "url" })
        let field = try #require(ActionSchemas.field("url", of: action))
        #expect(InspectorFieldMessages.text(path: issue.field, message: issue.message, field: field)
            == "Expected an http or https URL, got \"ftp://x\".")
    }
}

@Suite("Controls — number ranges")
struct NumberRangeTests {
    @Test("ranges read as words with their unit")
    func text() {
        #expect(NumberRange(minimum: 0, maximum: 100).text(unit: "%") == "From 0 to 100%")
        #expect(NumberRange.atLeast(0).text(unit: "ms") == "0 ms or more")
        #expect(NumberRange(maximum: 5).text(unit: nil) == "Up to 5")
        #expect(NumberRange().text(unit: "K") == nil)
    }

    @Test("an out-of-range number gets a sentence; one inside gets none")
    func problems() {
        let percent = NumberRange(minimum: 0, maximum: 100)
        #expect(percent.problem(for: 50, unit: "%") == nil)
        #expect(percent.problem(for: 120, unit: "%") == "Enter a number from 0 to 100%.")
        #expect(NumberRange.atLeast(0).problem(for: -1, unit: "ms") == "Enter a number of at least 0 ms.")
        #expect(NumberFieldControl.message(for: .invalid, range: nil, unit: nil) == .error("Enter a number."))
        #expect(NumberFieldControl.message(for: .value(-5), range: .atLeast(0), unit: "ms")
            == .warning("Enter a number of at least 0 ms."))
        #expect(NumberFieldControl.message(for: .empty, range: .atLeast(0), unit: "ms") == nil)
    }
}

/// The D-47 checklist on the custom capability sheet (D-131): sentence-case labels in plain words, help lines that
/// read as sentences, placeholders that are examples and not the label.
@Suite("Settings — custom capability sheet checklist (D-47, D-131)")
struct CustomCapabilitySheetChecklistTests {
    @Test("every row label is sentence case in plain words, in the D-131 order")
    func labels() {
        #expect(CustomCapabilitySheetText.labels
            == ["Name", "Unit", "Kind", "Range", "Step", "Values", "Treat as", "Writable", "Hidden"])
        for label in CustomCapabilitySheetText.labels {
            let words = label.split(separator: " ").map(String.init)
            #expect(words.first?.first?.isUppercase == true, "\(label)")
            #expect(words.dropFirst().allSatisfy { $0 == $0.lowercased() }, "\(label)")
            #expect(!label.contains("_"))
        }
    }

    @Test("help and warning lines read as sentences")
    func helpLines() {
        let draft = CustomCapabilityDraft(row: CustomCapabilityRow(
            id: "E9A1C40D-27B3-4F18-9C61-3D7B0A55F21C", alias: nil, homeKitName: nil, devices: [], lastValue: nil,
            metadata: nil, isReadOnly: false
        ))
        for line in [
            draft.nameHelp, draft.treatAsHelp, CustomCapabilitySheetText.writableWarning,
            CustomCapabilitySheetText.hiddenHelp, CustomCapabilityText.menuHint, CustomCapabilityText.footer,
        ] {
            #expect(line.first?.isUppercase == true && line.hasSuffix("."), "\(line)")
        }
    }

    @Test("placeholders are examples, never the label")
    func placeholders() {
        #expect(CustomCapabilitySheetText.unitPlaceholder == "none")
        #expect(CustomCapabilitySheetText.unitHint == "free text: W, ppm, kWh…")
        #expect(!CustomCapabilitySheetText.labels.contains(CustomCapabilitySheetText.unitPlaceholder))
        #expect(CustomCapabilitySheetText.noneTreatAs == "— none —")
    }
}
