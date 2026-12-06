# Template language reference (copy for the sereno-flows skill)

<!-- A copy of docs/guides/templates.md in the Sereno repository, made so the skill works when only this folder is
     copied to ~/.claude/skills/. Regenerate it from docs/guides/templates.md whenever that file changes (ADR 0036):
     drop that file's front matter (the first block between --- lines) and its "# Template language reference"
     heading, then paste the rest under this header. The body is identical to the guide's body; its links already
     use absolute https addresses, so they resolve from a copied skill. -->


How to read values from earlier actions and compute with them in a Flow. The language is deliberately small:
paths, literals, operators and a fixed list of filters. There is no scripting, no loops and no variables.

Specs behind this page: [PRD §6.1 and §8](https://github.com/itsjorgec/sereno/blob/main/docs/PRD.md),
[ADR 0022](https://github.com/itsjorgec/sereno/blob/main/docs/adr/0022-template-language-grammar-and-semantics.md),
[ADR 0003](https://github.com/itsjorgec/sereno/blob/main/docs/adr/0003-json-event-model-and-template-syntax.md),
[D-17](https://github.com/itsjorgec/sereno/blob/main/docs/DECISIONS.md). Every example below was run
through the engine; the result shown is the real result.

Examples use this sample context:

| Root | Value |
|---|---|
| `trigger` | `{ "device": { "name": "Desk lamp", "room": "Office" }, "capability": "brightness", "value": 72, "previous_value": 40, "state": "on", "changed_at": "2026-09-30T18:51:00Z", "tags": ["a", "b"] }` |
| `weather` | `{ "status": 200, "body": { "main": { "temp": 18.44, "humidity": 60 }, "weather": [{ "description": "clear" }], "content-type": "json" } }` |
| `lamps` | `{ "body": { "devices": [ { "name": "Desk", "state": "on", "level": 72 }, { "name": "Shelf", "state": "off", "level": 0 }, { "name": "Floor", "state": "on", "level": 35 } ] } }` |
| `readings` | `{ "body": { "temps": [18.4, 21.2, 19.9] } }` |
| `env` | `{ "timezone": "Europe/Madrid", "sunrise": "07:42", "sunset": "18:51" }` |
| `now` | `"2026-09-30T18:40:00Z"` |

## 1. What a template is

A template is text with `{{ expression }}` holes. Everything outside the braces is kept as written. Any config
field of any action can be a template: URLs, headers, message text, a Device Action value, a Condition side.
Strings without `{{` are never parsed.

Whitespace inside `{{ }}` does not matter. `{{trigger.value}}` and `{{  trigger.value  }}` are the same.
A `}}` outside an expression is plain text. There is no escape for a literal `{{`; write `{{ '{{' }}`.

### Text fields and typed fields

The result depends on what surrounds the expression.

| Field value | Result | Type |
|---|---|---|
| `Brightness is {{ trigger.value }}%` | `"Brightness is 72%"` | string |
| `{{ trigger.value }}` | `72` | number |
| `{{ trigger.value }} ` (trailing space) | `"72 "` | string |
| `{{ trigger.device }}` | `{ "name": "Desk lamp", "room": "Office" }` | object |

Rule: if the field is exactly one `{{ }}` with nothing around it, not even a space, you get the typed
value: number, boolean, object, array, or `null`. Otherwise you get a string.

Inside a string: `null` is empty, booleans are `true`/`false`, numbers have no `.0` (`72`, `18.44`), strings are
as is, arrays and objects are compact JSON with sorted keys. `Missing: [{{ trigger.missing }}]` renders `"Missing: []"`.

Use a typed field when the next action needs a number or a boolean. Use text for messages.

## 2. The context

Every action sees these roots (PRD §6.1):

| Root | What it holds |
|---|---|
| `trigger` | The event that started the Run (alias of the trigger action's slug). |
| `<slug>` | The output event of every upstream action on the executed path, by its slug. |
| `flow` | `name`, `slug`, `home`, `home_id`, `run_id`, `started_at`. |
| `now` | The current time, ISO-8601. |
| `env` | `timezone`, `sunrise`, `sunset`; `sunrise` and `sunset` use the Flow's home's location, else the one in Settings › General. |
| `credentials` | Named credentials. Resolved at send time; treat as opaque. |

### The home

Every Flow belongs to one HomeKit home (ADR 0041). Three paths name it:

| Expression | Result | What it is |
|---|---|---|
| `{{ flow.home }}` | `"Beach House"` | The name of the Flow's home. |
| `{{ flow.home_id }}` | `"6A1C…"` | The home's stable id. Names change and can repeat; the id does not. |
| `{{ trigger.device.home }}` | `"Beach House"` | The name of the device's home, on a Device Event or Device Action event. |

All three are `null` on a Flow with no home (HomeKit not connected yet, or no homes). A device's home is always the
Flow's home, so there is no `trigger.device.home_id`; use `flow.home_id`. Write `{{ flow.home_id }}` into a Store row
when you want to keep rows per home and filter them later (`WHERE home_id = :home` in a dashboard panel). A home's
name leaves the Mac only in a field you send, like any other value. A Flow document whose templates read any of
the three declares `requires.app_min_version: "0.4.0"`.

### `null`

Unknown things are `null`, never an error:

| Expression | Result |
|---|---|
| `{{ trigger.missing }}` | `null` (key not there) |
| `{{ nope.x.y }}` | `null` (unknown root) |
| `{{ trigger.value.x }}` | `null` (key on a non-object) |
| `{{ lamps.body.devices[5] }}` | `null` (index out of range) |
| `{{ lamps.body.devices[-1] }}` | `null` (negative index) |

A slug whose action did not run in this Run is also `null`. Only actions on the executed path are
addressable, so after a Condition the other branch's slugs are `null`.

The cost of this rule: a typo in a path gives `null` instead of a failure. The inspector catches most of
these before you run (DESIGN §8):

- A reference to an unknown slug, path or filter shows its pill in amber (warning) and counts in the banner
  "N unresolved references".
- A reference to a real action that is not upstream shows a muted grey pill, "branch did not execute, resolves
  to null", and counts on a second, quieter line.

Warnings never block saving. Syntax errors do (section 8).

## 3. Paths

| Form | Example | Result |
|---|---|---|
| Dot | `{{ weather.body.main.temp }}` | `18.44` |
| Index | `{{ weather.body.weather[0].description }}` | `"clear"` |
| Bracket key | `{{ weather.body["content-type"] }}` | `"json"` |
| Dynamic index | `{{ lamps.body.devices[i].name }}` with `i = 1` | `"Shelf"` |
| Dynamic key | `obj[key \| lower]` | looks up the lowercased value of `key` |

- Dot keys must be identifiers. For keys with `-`, spaces or a leading digit, use brackets.
  `{{ a.1 }}` is a syntax error.
- A bracket holds any expression. It must give a string (a key) or a whole number (an index).
  Anything else is `type_mismatch`: `{{ lamps.body.devices[1.5] }}`, `{{ trigger.tags[true] }}`.

## 4. Literals

| Kind | Examples |
|---|---|
| String | `'text'`, `"text"`, `'it\'s'`, `"say \"hi\""`, `'a\nb'` |
| Number | `72`, `1.5`, `1.5e3` (= 1500), `2E-2`, `3e+1` |
| Boolean | `true`, `false` |
| Null | `null` |

String escapes: `\\ \' \" \n \r \t`. Any other escape is `unexpected_character`. Numbers are unsigned in
the source; a leading `-` is the negation operator. There are no array or object literals: `{{ [] }}` is a
syntax error. Build structures with Transform `build`.

`true`, `false` and `null` are keywords, so `{{ true }}` is the boolean, never a slug.

## 5. Operators

Loosest to tightest:

| # | Operators | Notes |
|---|---|---|
| 1 | `\|\|` | short-circuits; returns a boolean |
| 2 | `&&` | short-circuits; returns a boolean |
| 3 | `==` `!=` | loose, see below |
| 4 | `>` `>=` `<` `<=` | numbers or strings |
| 5 | `+` `-` | left to right |
| 6 | `*` `/` | left to right |
| 7 | `!` `-` (prefix) | `!!x` is allowed |
| 8 | `\| filter` | tightest binary-like step |
| 9 | `.key` `[expr]` `( )` | paths and grouping |

Filters bind tighter than every operator, so `{{ lamps.body.devices | count > 2 }}` is
`(lamps.body.devices | count) > 2`, which is `true`. Prefix operators bind looser than filters:
`-x | round` is `-(x | round)`.

The trap: `{{ weather.body.main.temp * 9 / 5 + 32 | round: 1 }}` rounds only the `32` and gives
`65.19200000000001`. Write `{{ (weather.body.main.temp * 9 / 5 + 32) | round: 1 }}`, which gives `65.2`.

### Truthiness

Only `null` and `false` are falsy. `0`, `""`, `[]` and `{}` are truthy, because `brightness == 0` is a real
reading. `!`, `&&` and `||` always return a boolean, never one of the operands.

| Expression | Result |
|---|---|
| `{{ 0 && true }}` | `true` |
| `{{ !0 }}` | `false` |
| `{{ !null }}` | `true` |
| `{{ null \|\| 'x' }}` | `true` (not `'x'`) |

`||` is not a fallback operator. Use `default` for that.

Short-circuiting skips the right side when the left decides the answer, so errors there never fire:
`{{ true || 1 / 0 }}` is `true`, and `{{ false || missing.x && 1 / 0 }}` is `false`.

### Equality (D-17)

`==` and `!=` compare as numbers when both sides are numeric. A side is numeric if it is a number or a
string whose trimmed text is a valid JSON number. Otherwise they compare by deep equality.

| Expression | Result | Why |
|---|---|---|
| `{{ 60 == "60" }}` | `true` | string read as a number |
| `{{ " 60 " == 60 }}` | `true` | trimmed first |
| `{{ "0x10" == 16 }}` | `false` | not a JSON number |
| `{{ "on" == "on" }}` | `true` | strings, exact match |
| `{{ null == null }}` | `true` | |

### Ordering (D-17)

`>` `>=` `<` `<=` work like this, in order:

1. Both sides numeric (as above): compare as numbers.
2. Both strings: compare by Unicode scalar order, character by character.
3. Either side `null`: the result is `false`.
4. Anything else (booleans, arrays, objects): error `incomparable`.

| Expression | Result |
|---|---|
| `{{ "18:51" >= "18:49" }}` | `true` |
| `{{ null > 3 }}` | `false` |
| `{{ 10 > "9" }}` | `true` (numbers) |
| `{{ "10" > "9" }}` | `true` (both numeric, so numbers, not text) |
| `{{ true > 1 }}` | error `incomparable` |

Time strings compare correctly only when zero-padded (`"09:05"`, not `"9:05"`).

### Arithmetic

| Operator | Accepts | Notes |
|---|---|---|
| `+` | two numbers, or two strings | `'a' + 'b'` is `"ab"` |
| `-` `*` `/` | numbers only | |
| unary `-` | a number | `{{ -trigger.value }}` is `-72` |

Everything else is `type_mismatch`: `{{ 'a' + 1 }}`, `{{ '5' + 1 }}`, `{{ null + 1 }}`, `{{ -'x' }}`. There is no
automatic conversion; convert first: `{{ '5' | to_number + 1 }}` is `6`. Note `null + 1` fails even though
`null > 1` is just `false`.

Division by zero is `division_by_zero` (`{{ 1 / 0 }}`). A result that is infinite or not a number is
`not_finite` (`{{ 10 * 1e308 }}`).

## 6. Filters

`value | name` or `value | name: arg1, arg2`. Filters chain left to right. An argument is a path, a literal, a
parenthesised expression or a negative number, never a bare operator expression. `default: a + b` is
`(x | default: a) + b`; write `default: (a + b)` for the sum. `x | default: a | upper` applies `upper` to the
result of `default`.

Argument counts are exact and checked when you save. Unknown names are `unknown_filter`.

Given `null`, every filter returns `null`, except `default`, `json` (gives `"null"`) and `to_string` (gives
`""`). A wrong input type is `type_mismatch`.

| Filter | Args | Input to output | Example and result |
|---|---|---|---|
| `default` | 1 | `null`, `""`, `[]`, `{}` become the argument | `trigger.missing \| default: 'n/a'` gives `"n/a"` |
| `round` | 0-1 | number to number, half away from zero | `weather.body.main.temp \| round: 1` gives `18.4` |
| `format_date` | 0-1 | ISO-8601 string or Unix seconds to text; no pattern gives the local month, day and time | `trigger.changed_at \| format_date: "HH:mm"` gives `"20:51"`; `trigger.changed_at \| format_date` gives `"Sep 30 at 8:51 PM"` |
| `to_number` | 0 | number, numeric string or boolean to number | `"60" \| to_number` gives `60` |
| `to_string` | 0 | anything to text | `60 \| to_string` gives `"60"` |
| `upper` | 0 | string to string | `trigger.device.room \| upper` gives `"OFFICE"` |
| `lower` | 0 | string to string | `trigger.device.room \| lower` gives `"office"` |
| `trim` | 0 | string without outer whitespace | `"  Hello  " \| trim` gives `"Hello"` |
| `json` | 0 | any value to compact JSON text | `trigger.device \| json` gives `"{\"name\":\"Desk lamp\",\"room\":\"Office\"}"` |
| `parse_json` | 0 | JSON text to a value | `'{"a":[1,2]}' \| parse_json \| count` gives `1` |
| `count` | 0 | array or object size, string length | `lamps.body.devices \| count` gives `3` |
| `first` | 0 | first element, `null` if empty | `trigger.tags \| first` gives `"a"` |
| `last` | 0 | last element, `null` if empty | `trigger.tags \| last` gives `"b"` |
| `join` | 1 | array of scalars to text | `trigger.tags \| join: ", "` gives `"a, b"` |
| `map` | 1 | array to array of an expression | `lamps.body.devices \| map: "name"` gives `["Desk","Shelf","Floor"]` |
| `filter` | 1 | array to the elements where an expression is truthy | `readings.body.temps \| filter: "item > 19"` gives `[21.2,19.9]` |
| `sum` | 0 | array of numbers to total, `0` if empty | `lamps.body.devices \| map: "level" \| sum` gives `107` |
| `avg` | 0 | array of numbers to mean, `null` if empty | `readings.body.temps \| avg \| round: 1` gives `19.8` |
| `min` | 0 | array of numbers to smallest, `null` if empty | `readings.body.temps \| min` gives `18.4` |
| `max` | 0 | array of numbers to largest, `null` if empty | `readings.body.temps \| max` gives `21.2` |
| `keys` | 0 | object to array of keys, sorted | `weather.body \| keys` gives `["content-type","main","weather"]` |
| `values` | 0 | object to array of values, in key order | `{{ obj \| values }}` with `obj = {"b": 2, "a": 1}` gives `[1,2]` |

Details the table cannot hold:

- `count` counts characters, not bytes: `"héllo" | count` is `5`. It fails on numbers and booleans.
- `to_string` renders like a string template (section 1). `join` does the same per element; an array or object
  element is `type_mismatch`.
- `sum`, `avg`, `min`, `max` need every element to be a number; `{{ trigger.tags | sum }}` is `type_mismatch`.
  Floating point shows: `readings.body.temps | sum` gives `59.49999999999999`. Chain `round`.
- `to_number` accepts `true` (1) and `false` (0); `"abc" | to_number` is `type_mismatch`.

### `default`

`default` is the only way to supply a fallback. It replaces four things: `null`, `""`, `[]` and `{}`. It does
not replace `0` or `false`, so `{{ 0 | default: 5 }}` is `0` and `{{ false | default: 5 }}` is `false`.

- `{{ "" | default: 'x' }}` gives `"x"`.
- `{{ trigger.missing | default: weather.body.main.temp }}` gives `18.44`. The argument can be a path.

### `format_date`

Input is an ISO-8601 string with time, or a number of Unix seconds. The pattern is optional.

Without a pattern, `{{ trigger.changed_at | format_date }}` gives the short month, day and time, with no
year, written the way the Mac's language and region settings write them: `"Sep 30 at 8:51 PM"` in US
English, `"30 Sep at 20:51"` in UK English, and a 24-hour clock if the Mac is set to one. Use this form for
text people read, such as notifications. The same Flow can give different text on Macs with different
settings.

With a pattern, the pattern is a
[Unicode date pattern](https://unicode.org/reports/tr35/tr35-dates.html#Date_Field_Symbol_Table) and output
is always English (`en_US`), whatever the Mac's settings. Use this form when the text must not change, such
as a value you compare or store.

| Letters | Meaning | Example |
|---|---|---|
| `yyyy`, `yy` | year | `2026`, `26` |
| `MM`, `MMM`, `MMMM` | month | `09`, `Sep`, `September` |
| `dd`, `d` | day of month | `30`, `30` |
| `EEE`, `EEEE` | weekday | `Wed`, `Wednesday` |
| `HH` | hour 00-23 | `20` |
| `hh`, `h` with `a` | hour 1-12 with AM/PM | `8:51 PM` for `h:mm a` |
| `mm`, `ss`, `SSS` | minute, second, milliseconds | `51`, `00`, `500` |
| `'T'` | quoted literal text | `"yyyy-MM-dd'T'HH:mm"` gives `2026-09-30T20:51` |

Time zone rule, for both forms: the output is shown in the zone named by `env.timezone` (an IANA id such as
`Europe/Madrid`). If `env.timezone` is missing or not a valid id, the Mac's current zone is used. The zone
of the input does not matter; the instant is converted.

| Expression | Result |
|---|---|
| `{{ "2026-09-30T18:51:00Z" \| format_date: "HH:mm" }}` | `"20:51"` (Madrid is UTC+2) |
| `{{ "2026-09-30T23:30:00Z" \| format_date: "EEEE, MMMM d" }}` | `"Thursday, October 1"` |
| `{{ "2026-09-30T18:51:00.500+02:00" \| format_date: "HH:mm:ss.SSS" }}` | `"18:51:00.500"` |
| `{{ 1790000000 \| format_date: "yyyy-MM-dd" }}` | `"2026-09-21"` |
| `{{ "2026-09-30T18:51:00Z" \| format_date }}` | `"Sep 30 at 8:51 PM"` (US English, Madrid) |

The input must carry a time and an offset. These fail with `invalid_date`: `"2026-09-30"` (date only),
`"2026-09-30T18:51:00"` (no `Z` or offset) and `"yesterday"`. A boolean input is `type_mismatch`.

### `map` and `filter`

The argument is a string literal holding an expression, evaluated once per element. Its scope is the element:

- If the element is an object, its keys are roots: `filter: "state == 'on'"`.
- `item` is always the element itself: `filter: "item > 19"` on numbers, `map: "item.name"`.
- The outer context is not visible. Not `trigger`, not other slugs, not `env`.

| Expression | Result |
|---|---|
| `{{ lamps.body.devices \| filter: "state == 'on' && level > 50" \| map: "name" }}` | `["Desk"]` |
| `{{ readings.body.temps \| map: "item * 2" }}` | `[36.8,42.4,39.8]` |
| `{{ lamps.body.devices \| map: "name \| upper" }}` | `["DESK","SHELF","FLOOR"]` |
| `{{ lamps.body.devices \| map: "env.timezone" }}` | `[null,null,null]` (no outer context) |

Use the other quote style inside: `filter: "state == 'on'"`. The inner expression is parsed when you save, so
a typo is a syntax error with a position on the argument. Run-time errors inside the argument still fail
the action: `map: "name + trigger.value"` is `type_mismatch`, because `trigger.value` is `null` there.

Workaround for outer values: put them into each element with a Transform `build` first. With `limit = 50`,
`a = 72`, `b = 35`, this `build` document

```json
{ "rows": [ { "level": "{{ a }}", "limit": "{{ limit }}" },
            { "level": "{{ b }}", "limit": "{{ limit }}" } ] }
```

produces `{"rows":[{"level":72,"limit":50},{"level":35,"limit":50}]}`, and then
`{{ build.rows | filter: 'level > limit' | count }}` gives `1`. This works for lists whose size you know.
For a list of unknown size there is no way to compare each element to an outer value yet; write the constant
into the expression.

### `item` in a Store row

When a Store action has "For each" (`each`) set, its Row is rendered once per element of the array that `each`
renders to, with `item` bound to that element: `{{ item.value }}`, `{{ item.device.name }}`. Unlike `map` and
`filter`, the Row also sees the rest of the Flow's values (`trigger`, other slugs, `env`). `item` exists only inside
that Row and is not visible to later actions. A `each` that is not an array fails with `each_not_array`, one with
more than 1 000 elements with `each_too_long`; nothing is written in either case.

### Trigger thresholds

A Device Event trigger's threshold (or value) can be a template, but it is worked out once, when Sereno starts
watching the device, before any event exists. It cannot refer to `trigger`, to another action's slug or to anything
else that has a value only during a Run: that renders `null` and the trigger never fires. Validation warns with
`trigger_value_reference`. Only constants, literals and filters of them (`{{ 50 + 10 }}`) are useful there.

### Number filters

`round` takes 0 or 1 argument: the number of decimals, a whole number of at least 0. It rounds half away from
zero, in decimal, so what you see is what you get.

| Expression | Result |
|---|---|
| `{{ trigger.value \| round }}` | `72` |
| `{{ 2.5 \| round }}` | `3` |
| `{{ price \| round: 2 }}` with `price = 2.675` | `2.68` |
| `{{ 7.4 \| round: -1 }}` | error `type_mismatch` |

`to_number` is the bridge from text: HTTP bodies and device values sometimes arrive as strings.
`{{ '5' | to_number + 1 }}` is `6`. `sum`, `avg`, `min` and `max` are covered above; they never skip or convert
elements.

## 7. Errors

Two kinds, caught at different times.

| Kind | When | Effect |
|---|---|---|
| Parse-time (syntax) | While you edit, and when a Flow is imported | Blocks save and import. Shown in the field. |
| Run-time | While a Run evaluates the field | The action fails with the action error `template_error`. |

A run-time error follows the action's `on_error` policy like any other failure. The error event is
`{ "code": "template_error", "message": ..., "position": { "start", "end" } }`. The message names types,
filters and operators, never values from the context, so secrets do not leak into run logs.

`position` is a range in the template text, counted in UTF-16 code units from 0, the unit macOS text
views use. Characters outside the Basic Multilingual Plane, like emoji, count as 2. In
`{{ 'é😀' + 1 }}` the error for `+` covers `3-12`. Errors inside a `map:`/`filter:` argument point at the
whole argument string.

### Parse-time codes

| Code | Meaning | Example |
|---|---|---|
| `unexpected_character` | A character the language does not use, or a bad escape | `{{ a @ b }}`, `{{ a = b }}`, `{{ 'a\x' }}` |
| `unterminated_string` | A quote is never closed | `{{ 'abc }}` |
| `unterminated_expression` | `{{` without `}}` | `{{ a` |
| `unexpected_token` | A token in the wrong place | `{{ a b }}`, `{{ a.1 }}`, `{{ x \| map: 5 }}` |
| `unexpected_end` | The expression stops early | `{{ }}`, `{{ a + }}`, `{{ a \| }}` |
| `unknown_filter` | No filter with that name | `{{ x \| bogus }}` |
| `filter_arity` | Wrong number of arguments | `{{ x \| round: 1, 2 }}`, `{{ x \| default }}` |
| `nesting_too_deep` | See limits | 33 nested parentheses |

### Run-time codes

| Code | Meaning | Example |
|---|---|---|
| `type_mismatch` | Wrong type for an operator, filter or bracket | `{{ 'a' + 1 }}`, `{{ 5 \| upper }}` |
| `incomparable` | `<`, `>`, `<=`, `>=` on booleans, arrays or objects | `{{ true > 1 }}` |
| `division_by_zero` | `/` with a zero divisor | `{{ 1 / 0 }}` |
| `not_finite` | Infinite or not-a-number result | `{{ 10 * 1e308 }}` |
| `invalid_date` | `format_date` input is not ISO-8601 with time | `{{ "2026-09-30" \| format_date: "yyyy" }}` |
| `invalid_json` | `parse_json` input is not JSON | `{{ "nope" \| parse_json }}` |

## 8. Limits

| Limit | Value | Code |
|---|---|---|
| Nesting of `(`, `[` and `map:`/`filter:` arguments | 32 | `nesting_too_deep` |
| Depth of the whole expression tree | 128 | `nesting_too_deep` |

Thirty-two nested parentheses parse; 33 fail. The tree limit catches very long chains such as
`a + a + a + ...` (hundreds of terms) or a path with hundreds of segments. Real Flows never get near either.

Reserved slugs: `true`, `false`, `null` and `item` cannot be used as an action slug, because they would never
resolve as a root (keywords, and the element root inside `map:`/`filter:`). A name that derives to one of
them gets `_action` appended (`true` becomes `true_action`).

## 9. Recipes

Each assumes the sample context at the top.

| Goal | Template | Result |
|---|---|---|
| Brightness crossed 70 (Condition side, typed) | `{{ trigger.value >= 70 && trigger.previous_value < 70 }}` | `true` |
| Only after sunset | `{{ now \| format_date: "HH:mm" >= env.sunset }}` | `true` |
| One field from an HTTP body | `{{ weather.body.weather[0].description }}` | `"clear"` |
| Whole object from an HTTP body | `{{ weather.body.weather \| first }}` | `{"description":"clear"}` |
| Rounded temperature in a message | `{{ weather.body.main.temp \| round }}°C` | `"18°C"` |
| Celsius to Fahrenheit | `{{ (weather.body.main.temp * 9 / 5 + 32) \| round: 1 }}` | `65.2` |
| Lamps on, as a message | `{{ lamps.body.devices \| count }} lamps, {{ lamps.body.devices \| filter: "state == 'on'" \| count }} on` | `"3 lamps, 2 on"` |
| At least two lamps on (Condition side) | `{{ lamps.body.devices \| filter: "state == 'on'" \| count >= 2 }}` | `true` |
| Names of the lamps that are on | `{{ lamps.body.devices \| filter: "state == 'on'" \| map: "name" \| join: ", " }}` | `"Desk, Floor"` |
| Average level of lamps that are on | `{{ lamps.body.devices \| filter: "state == 'on'" \| map: "level" \| avg }}` | `53.5` |
| Fallback for a missing value | `{{ trigger.missing \| default: 'unknown' }}` | `"unknown"` |
| Date in a notification | `Lights on in {{ trigger.device.room \| lower }} at {{ trigger.changed_at \| format_date: "HH:mm" }}` | `"Lights on in office at 20:51"` |
| Flow name and start time | `{{ flow.name }} ran at {{ flow.started_at \| format_date: "HH:mm" }}` | `"Evening lights ran at 20:51"` |

Notes:

- The sunset recipe compares zero-padded `HH:mm` text, so string ordering works. `now` is shown in
  `env.timezone` (Madrid, `"20:40"`), and `env.sunset` is local time in that zone.
- To dump an object into text, use `{{ trigger.device | json }}`.
