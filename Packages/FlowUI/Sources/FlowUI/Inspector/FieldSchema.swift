// FieldSchema — one row of the inspector's generated CONFIGURATION form (DESIGN §8, ADR 0027 §5). UIKit-free and
// SwiftUI-free so `swift test` covers the schemas on macOS.

import FlowEngine

/// One config field of one action type: the key it writes, how it is labelled and which control edits it
/// (DESIGN §8 "Field kinds → controls"; `mockups/shared/sample-flow.js` `ACTION_TYPES[*].fields`).
public struct FieldSchema: Sendable, Hashable, Identifiable {
    /// When the row shows (PRD §7: schedule `expression` only outside solar modes, Store `key_fields` only for
    /// `upsert`, …).
    public enum Visibility: Sendable, Hashable {
        /// Always shown.
        case always
        /// Shown while the select field `key` (or its default when absent) is one of `values`.
        case when(key: String, isOneOf: Set<String>)
    }

    /// How the stored JSON maps to the control's text (see ``InspectorFieldCoding``).
    public enum Coding: Sendable, Hashable {
        /// The value is stored as the control produces it (string, number, bool, array, object).
        case plain
        /// Text that is not a template is stored as a D-17 typed literal (`72` → number, `true` → bool,
        /// `[10, 20]` → array, `"x"` → string); used where the engine compares typed values.
        case typedLiteral
        /// A "Fires when" choice (D-92): the option's value names the stored condition, with the value folded in
        /// for on/off and named states (`equals true`); choosing one writes ``FieldSchema/optionEdits``.
        case deviceCondition
        /// Two numbers typed as "40 to 60", stored as `[40, 60]` (the trigger's "is between").
        case numberPair
        /// The Device Action's Mode (ADR 0033 §5, D-95): segments, Set state · Get state; choosing one is one edit
        /// that also removes what the other mode cannot use (``CapabilityChoice/edits(choosingMode:in:devices:)``).
        case deviceActionMode
    }

    /// A computed line shown under the row in place of a static help line.
    public enum Summary: Sendable, Hashable {
        /// The readable schedule ("Weekdays at 07:00", ``ScheduleSummary``).
        case schedule
        /// When a Device Event starts the Flow, with the device's name and where its reading is now (D-92,
        /// ``DeviceConditionForm/summary(subject:now:)``); it sits under the last row of the "Fires when" group.
        case deviceCondition
    }

    /// The config key written (`url`, `rules`, …).
    public var key: String
    /// The label in the 96 pt column or above a stacked control.
    public var label: String
    /// The control kind (DESIGN §8).
    public var kind: FieldKind
    /// One muted line under the row.
    public var help: String?
    /// The value the engine assumes when the key is absent; shown by the control, never written on its own.
    public var defaultValue: JSONValue?
    /// The engine reports the field as missing when it is absent.
    public var isRequired: Bool
    /// Strings may contain `{{ … }}` references (rendered at run time, ADR 0022 §2).
    public var isTemplateCapable: Bool
    /// A multi-line template (D-15 stacks the label).
    public var isMultiline: Bool
    /// When the row shows.
    public var visibility: Visibility
    /// Toggle chips offered by a `.list` field (`days_of_week`, `methods`); empty for free-form chips.
    public var listOptions: [FieldKind.Option]
    /// How text maps to the stored value.
    public var coding: Coding
    /// A boolean that shows a "not recommended" tag when on (`insecure_tls`).
    public var warnsWhenOn: Bool
    /// A capability field that offers writable capabilities only (Device Action, D-31).
    public var writableOnly: Bool
    /// A device field that accepts several devices (`device_id` or `device_ids[]`, PRD §7.2 A2).
    public var allowsMultiple: Bool
    /// A device field that offers "Any device" first, stored as `"any"` (Device Event, ADR 0032 §2).
    public var allowsAnyDevice: Bool
    /// Other keys the control writes besides `key` (`device_ids` for a multi-device field).
    public var relatedKeys: [String]
    /// Muted text shown while the field is empty.
    public var placeholder: String?
    /// Distinguishes two rows for one key shown in different modes (`body` as JSON or raw text).
    public var variant: String
    /// The accepted range of a `.number` field, from the typed config (`debounce_ms` ≥ 0); shown as a warning.
    public var range: NumberRange?
    /// A computed line under the row (the schedule summary, the Device Event's "Fires when" sentence).
    public var summary: Summary?
    /// The config edits each select option makes, by option value, when choosing it writes more than this row's
    /// key (the "Fires when" choice also sets or clears `value`); empty for plain selects.
    public var optionEdits: [String: [String: JSONValue?]]
    /// The row shows but cannot be edited; its help line says why ("Held for" under Changed or a crossing, D-136).
    public var isDisabled = false
    /// HTTP Request only: the request bar or the tab that shows this field (D-138); `nil` for every other type.
    public var httpPlacement: HTTPPlacement?
    /// A select drawn as segments rather than a popup (the HTTP body type, D-138).
    public var prefersSegments: Bool
    /// A switch whose text follows it on the same line, the label column left empty (D-144).
    public var switchLabelAfter = false
    /// A second help line under the first, in `textSecondary` (D-144's "One miss" line).
    public var secondaryHelp: String?

    public var id: String {
        variant.isEmpty ? key : key + ":" + variant
    }

    public init(
        _ key: String,
        _ label: String,
        _ kind: FieldKind,
        help: String? = nil,
        default defaultValue: JSONValue? = nil,
        required isRequired: Bool = false,
        template isTemplateCapable: Bool = false,
        multiline isMultiline: Bool = false,
        visible visibility: Visibility = .always,
        listOptions: [FieldKind.Option] = [],
        coding: Coding = .plain,
        warnsWhenOn: Bool = false,
        writableOnly: Bool = false,
        allowsMultiple: Bool = false,
        allowsAnyDevice: Bool = false,
        relatedKeys: [String] = [],
        placeholder: String? = nil,
        variant: String = "",
        range: NumberRange? = nil,
        summary: Summary? = nil,
        optionEdits: [String: [String: JSONValue?]] = [:],
        http httpPlacement: HTTPPlacement? = nil,
        segments prefersSegments: Bool = false
    ) {
        self.key = key
        self.label = label
        self.kind = kind
        self.help = help
        self.defaultValue = defaultValue
        self.isRequired = isRequired
        self.isTemplateCapable = isTemplateCapable || kind == .template || kind == .capabilityValue
        self.isMultiline = isMultiline
        self.visibility = visibility
        self.listOptions = listOptions
        self.coding = coding
        self.warnsWhenOn = warnsWhenOn
        self.writableOnly = writableOnly
        self.allowsMultiple = allowsMultiple
        self.allowsAnyDevice = allowsAnyDevice
        self.relatedKeys = relatedKeys
        self.placeholder = placeholder
        self.variant = variant
        self.range = range
        self.summary = summary
        self.optionEdits = optionEdits
        self.httpPlacement = httpPlacement
        self.prefersSegments = prefersSegments
    }

    /// Every key this row writes.
    public var writtenKeys: [String] {
        [key] + relatedKeys
    }
}

/// Where an HTTP Request field sits in its inspector (D-138): the request bar or one of the tabs.
public enum HTTPPlacement: Sendable, Hashable {
    case requestBar
    case tab(HTTPTab)
}

/// The HTTP Request inspector's tabs, in order (D-138). Auth has no field of its own: it writes Headers or Params.
public enum HTTPTab: String, Sendable, Hashable, CaseIterable, Identifiable {
    case params
    case headers
    case body
    case auth
    case settings

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .params: "Params"
        case .headers: "Headers"
        case .body: "Body"
        case .auth: "Auth"
        case .settings: "Settings"
        }
    }
}
