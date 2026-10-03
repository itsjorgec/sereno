# Configuration forms audit, all 11 action types (task 7b.4, D-47)

2026-10-02 · branch `p1/polish-forms` · unverified on screen (no app launch by agents).

Every inspector CONFIGURATION form is generated from `ActionSchemas` (one `FieldSchema` list per `ActionType`)
and rendered by `InspectorFieldRow`. This audit applies the D-47 checklist to every row: sentence-case labels in
plain words, a one-line help where the meaning or unit is not obvious, placeholders that are examples, units and
ranges on numbers, select options as names with the raw value as secondary text, the order a user fills a form
(device → capability → value/condition → timing → advanced), visibility rules, and messages that read as
sentences. No config key, JSON type or engine rule changed; `ActionSchemasTests` still checks that each form's
keys are exactly the keys its typed config reads.

## Changes that apply to every form

- **Option names.** `FieldKind.Option` now carries `value` (written) and `title` (shown). `SelectControl` shows the
  title in the popup and, when the raw value differs from the title beyond case and `_`, the raw value as muted
  monospace text beside the popup (`Right away (202 Accepted)` · `202 immediately`).
- **Row messages as sentences.** `InspectorFieldMessages` turns the engine's `invalid_config` findings into
  sentences: a predicate takes the row label as subject ("Request URL is required."), an engine clause is
  capitalised ("Expected an http or https URL, got "ftp://x"."), a full engine sentence is kept (cron errors),
  nested paths name what they point at ("Rule 2 right side is required.", "Header "X-Key"", "Key fields, item 1").
  Before: `<label or raw path> <engine text>` ("rules[1].right is required.").
- **Numbers.** `FieldSchema.range` (from the typed config) feeds `NumberFieldControl(range:)`, which keeps the
  value and shows a warning sentence when it is outside ("Enter a number of at least 0 ms.").
- **Placeholders** now reach number, duration and chip fields (before, only text and template fields used them).
- **Device Action value** is a new field kind `.capabilityValue` rendered by `CapabilityValueField` (below).

## T1 Device Event

| Key | Label before → after | Control before → after | Help / placeholder after | Notes |
|---|---|---|---|---|
| `device_id` | Device → Device | device picker | — | unchanged; "Unreachable since …" help kept |
| `capability` | Capability → Capability | capability popup | — | names and slugs are 7b.3's (PickerFields) |
| `condition` | Condition → **Fires when** | popup of raw values → popup of names | It changes · It becomes equal to · It is greater than · It is less than · It is between · It crosses above · It crosses below | raw value secondary (`greater_than`) |
| `value` | Value → Value | template | help "Compared with the new value. For "is between", enter [low, high]." · placeholder `30` | hidden for `changed` (unchanged) |
| `debounce_ms` | Debounce → Debounce | number ms → number ms, range ≥ 0 | help "Waits this long for the value to settle before firing; 0 fires at once." · placeholder `0` | stays a number: the engine reads whole milliseconds (see open items) |
| `only_if_changed` | Only if changed → Only if changed | switch | help "Ignores a report that repeats the current value." | |

## T2 Schedule

| Key | Label before → after | Control before → after | Help / placeholder after | Notes |
|---|---|---|---|---|
| `mode` | Mode → **Repeat** | popup of raw values → names | On a cron schedule · Every interval · Every day at a time · At sunrise · At sunset | |
| `expression` (daily_at) | Expression → **Time** | text | help "24-hour time, HH:mm." · placeholder `07:30` · **summary** | one row per mode now (variants), each with its own label and example |
| `expression` (interval) | Expression → **Every** | text | help "30s, 5m, 2h or 1h30m; at least 5 seconds." · placeholder `15m` · summary | kept a text field: the engine requires a string here, the duration control writes bare seconds as a number |
| `expression` (cron) | Expression → **Cron expression** | text (mono) | help "Five fields: minute, hour, day of month, month, day of week." · placeholder `0 7 * * 1-5` · summary | invalid cron shows the engine's message as the row error |
| `offset_minutes` | Offset → Offset | number min | help "Minutes after the sun event; negative for before. Uses the location in Settings." · placeholder `0` · summary | solar modes only (unchanged) |
| `days_of_week` | Days → Days | day chips | help "None selected runs every day." | moved before time zone |
| `timezone` | Time zone → Time zone | text | help "An IANA name such as Europe/Madrid; System uses this Mac's." · placeholder `Europe/Madrid` | default still `System` |
| `catch_up` | Catch up one missed run → **Catch up** | switch | help "After the Mac slept or Sereno was closed, runs the most recent missed time once." | |

**Summary line** (`ScheduleSummary.make`, pure, 28 parameterised cases plus invalid and empty ones): "Every day at 07:30", "Weekdays at 07:00",
"Mon, Wed at 06:00", "Every 5 minutes", "Every hour, on the hour", "Every 2 hours", "Monthly on day 1 at 09:00",
"At sunset, 15 min after", "At sunset, weekdays only", "… (Europe/Madrid)"; any other cron reads "On a custom cron
schedule". It shows under the timing row in secondary text; when the engine rejects the timing fields no summary
shows and the row carries the engine's message instead.

## T3 Webhook

| Key | Label before → after | Control before → after | Help / placeholder after | Notes |
|---|---|---|---|---|
| `path` | Path → Path | text (mono) | help "Called at http://127.0.0.1:8642/hooks/<path> (port in Settings)." · placeholder `front-door` (was `my_hook`) | the real base URL from Settings is out of scope (open items) |
| `methods` | Methods → Methods | method chips | help "Only requests with these methods start the Flow." | moved before the secret |
| `secret` | Secret → Secret | credential popup | help "Callers send it as the X-Sereno-Secret header or ?secret=. None lets anyone call it." | |
| `respond_with` | Respond → Respond | popup of raw values → names | Right away (202 Accepted) · With the Flow's result · help "Waiting answers with the Flow's return value, or times out after 30 s." | raw values (`202 immediately`) shown secondary |

## A1 HTTP Request

| Key | Label before → after | Control before → after | Help / placeholder after | Notes |
|---|---|---|---|---|
| `url` | URL → **Request URL** | template | placeholder `https://api.example.com/v1/…` (was `https://`) | moved first |
| `method` | Method → Method | popup | GET … HEAD | moved second |
| `query` | Query → **Query parameters** | JSON editor | help "Added to the URL as ?name=value." | |
| `headers` | Headers → Headers | JSON editor | help "Reference a saved credential as {{ credentials.name }}, e.g. Bearer {{ credentials.api_token }}." | the credential help D-47 asks for: credentials are referenced in headers (D-18), there is no `credential` key |
| `content_type` | Content type → **Body type** | popup of raw values → names | JSON · Form (URL-encoded) · Raw text | moved before the body it controls |
| `body` (json/form) | Body → Body | JSON editor | help "Any string may contain {{ }}." | |
| `body` (raw) | Body → Body | multi-line template | placeholder `temperature={{ trigger.value }}` | |
| `follow_redirects` | Follow redirects → Follow redirects | switch | — | |
| `fail_on_status` | Fail on status → Fail on status | text (mono) | help "Status classes or codes that count as a failure, such as 4xx,5xx or 404. Empty never fails." · placeholder `4xx,5xx` | |
| `insecure_tls` | Allow insecure TLS → Allow insecure TLS | switch + "not recommended" chip | help "Accepts invalid and self-signed certificates. Only for devices on your own network." | last |

Timeout and retries are the footer's `timeout_seconds` / `on_error` (D-11), so the requested order "… →
credential → timeout → insecure TLS" maps to: headers (credential help) in the form, timeout in the footer.

## A2 Device Action

| Key | Label before → after | Control before → after | Help / placeholder after | Notes |
|---|---|---|---|---|
| `device_id` / `device_ids` | Device → Device | multi-device picker | — | unchanged |
| `capability` | Capability → Capability | writable capability popup | — | 7b.3 owns the popup's names |
| `value` | Value → Value | template → **`CapabilityValueField`** | help from the capability (range, HSB ranges, template hint) · placeholder `{{ trigger.value }}` | see below |
| `transition_ms` | Transition → Transition | number ms → number ms, range ≥ 0 | help "Fade time, for capabilities that support one." · placeholder `0` | moved before Verify |
| `verify` | Verify after write → Verify after write | switch | help "Reads the device back within 5 s and reports whether the value took." | last |

**`CapabilityValueField`** (`Controls/Fields/CapabilityValueField.swift`, pure model `CapabilityValueModel`):
the control follows the selected capability's `valueKind` — boolean → accent switch worded by the capability
("On"/"Off"); number → number field with the unit and the range as help and warning (brightness 0–100%, colour
temperature ≥ 0 K); enumeration → popup of names with the raw value secondary (lock offers Secured/Unsecured only,
as the Devices panel); object → H/S/B number fields with a swatch; event/any → typed-literal text. A `{{ }}` value,
an unknown or missing capability, or the user's choice falls back to the template editor. "Use a template" /
"Use a value" switch modes; leaving the template starts from a valid value (on, the low end of the range, the
first option, white) or clears the key. Writes the same `value` key with the JSON the engine expects: bool,
number, string, `{ "h", "s", "b" }`, or a typed literal / template string (D-17) — tested against
`DeviceActionConfig` decoding and `Capability.validate`.

## A3 Condition

| Key | Label before → after | Control before → after | Help / placeholder after | Notes |
|---|---|---|---|---|
| `match` | Match → **Passes when** | popup `all`/`any` → names | All rules pass · Any rule passes | |
| `rules` | Rules → Rules | rules editor | help "Sides take {{ references }} or values; true, false, null and numbers are typed, "quoted" is text." | |
| `rules[i].operator` | raw operator in a 96 pt popup → names in a 132 pt popup | | is equal to · is not equal to · is greater than · is at least · is less than · is at most · contains · starts with · ends with · matches regex · is null · is not null · is one of | raw operator secondary beside the popup when it differs (`<`, `>=`, `in`); D-16 unchanged |

Verdict line: "Against the sample event: incomplete rules" → "… some rules are incomplete"; "· match all" →
"· all rules must pass" / "· any rule is enough".

## A4 Transform

| Key | Label before → after | Control before → after | Help / placeholder after | Notes |
|---|---|---|---|---|
| `mode` | Mode → **Output** | popup of raw values → names | Build JSON · Extract one value · Pick paths | |
| `template` (build) | Template → Template | JSON editor (unchanged) | help "The JSON to emit; any string may contain {{ }}." | |
| `template` (extract) | Expression → Expression | template | help unchanged · placeholder `{{ fetch_weather.body.main.temp }}` | |
| `template` (pick) | Paths → Paths | chips | help "Each path is copied into the output." · placeholder `weather.body.main.temp` | example moved from help to placeholder |

## A5 Delay

| Key | Label before → after | Control before → after | Help / placeholder after | Notes |
|---|---|---|---|---|
| `duration` | Duration → Duration | duration control (shows "= 1m30s") | help "30s, 5m, 2h, 1h30m or seconds, or a {{ template }}. Leave empty to wait until a time." · placeholder `5m` | |
| `until` | Until → Until | template | help "An ISO-8601 time to wait for instead of a duration." · placeholder `2026-10-02T18:30:00Z` | |

## A6 Store

| Key | Label before → after | Control before → after | Help / placeholder after | Notes |
|---|---|---|---|---|
| `table` | Table → Table | text (mono) | help "Lower-case letters, digits and _; created on first write." · placeholder `living_room_readings` (was `readings`) | |
| `row` | Row → Row | JSON editor | help "The fields written; any string may contain {{ }}." | moved before mode |
| `mode` | Mode → **Write mode** | popup of raw values → names | Add a new row · Update or add (upsert) · help "Update replaces the row whose key fields match, or adds one." | |
| `key_fields` | Key fields → Key fields | chips | help unchanged · placeholder `room` | upsert only (unchanged) |

## A7 Notify

| Key | Label before → after | Control before → after | Help / placeholder after | Notes |
|---|---|---|---|---|
| `title` | Title → Title | template | placeholder `{{ trigger.device.name }} is now {{ trigger.value_text }}` | the `*_text` keys arrive with 7b.1; placeholders are text, no compile dependency |
| `body` | Body → Body | multi-line template | placeholder `Was {{ trigger.previous_value_text }} · {{ trigger.changed_at \| format_date }}` | |
| `sound` | Sound → Sound | popup | Default · None · Glass · Ping · Submarine | |
| `actions` | Buttons → Buttons | chips | help "Button labels; clicking them does nothing yet." · placeholder `Snooze` | |
| `channel` | Channel → Channel | popup `macos` → "macOS notification" | — | moved last: one choice in the MVP |

## A8 Send to Flow

| Key | Label before → after | Control before → after | Help / placeholder after | Notes |
|---|---|---|---|---|
| `target_flow` | Target Flow → **Flow** | Flow picker | help "Runs this Flow with the payload as its trigger event." | |
| `mode` | Mode → **Wait for result** | popup of raw values → names | Wait for its result · Don't wait · help "Waiting emits the Flow's return value, up to the timeout below; calls nest at most 8 deep." | the timeout is the footer's `timeout_seconds` (D-32) |
| `payload` | Payload → Payload | JSON editor | help "Becomes the Flow's trigger event; any string may contain {{ }}." | |

## Could not fix in this task's files

- **Popup secondary text inside the menu.** `PopupButton` / `PopupItem` (7b.3's files) have a title only, so the
  raw value shows beside the closed popup, not in each menu row. Wish: `PopupItem(value, title:, subtitle:)`
  rendered as a second line (or trailing muted text) in the menu; `SelectControl.popupItems` is the one place to
  switch over.
- **Validation banner wording.** `InspectorBanner` (not in this task) still prints the raw key ("url: is
  required."). It can call `InspectorFieldMessages.text(path:message:field:)` with
  `ActionSchemas.field(_:of:)` to read "Request URL is required.".
- **Capability names in the picker** (`CapabilityPickerControl`) are 7b.3's.
- **Debounce / transition as durations.** `debounce_ms` and `transition_ms` are whole milliseconds in the engine;
  the duration control writes seconds or `30s`-style strings. They stay number fields with `ms` and a range;
  a millisecond-aware duration control would need an engine or coding change.
- **Schedule interval as a duration control.** The engine requires `expression` to be a string; the duration
  control stores bare seconds as a number. Kept a text field with the grammar in help.
- **HTTP credential and timeout rows.** There is no `credential` key (credentials are `{{ credentials.name }}`
  references, D-18) and the timeout is the footer's (D-11); covered by the headers help.
- **Webhook base URL** from Settings (host, port, LAN binding) is out of scope; the help shows the default
  `127.0.0.1:8642` and points at Settings.
- **Retention, `on_error`, timeout help** live in Flow settings and the inspector footer (`InspectorFooter`,
  `FlowSettingsView`), not in the generated form.
- **Device Event comparison value** could reuse `CapabilityValueField` for `equals`/`greater_than` (it is a
  template today because `between` takes `[low, high]`); left for a follow-up.
