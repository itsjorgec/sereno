# 0022. Template language: grammar, evaluation semantics, and the edit-time validation API

- Status: Accepted (2026-09-30; `FlowEngine/Template` merged, 100% line coverage)
- Date: 2026-09-30
- Deciders: orchestrator (Claude Fable 5.1); Jorge on the open points listed at the end
- PRD: §6.1, §7.2 A3/A4, §8, §10, §11.6–11.7; DESIGN §8; D-17; ADR 0003, 0004

## Context

PRD §8 fixes the surface of the template language (delimiters, paths, literals, operators, the filter list,
typed whole-field values, `null` for unknown paths, `template_error` with a position) and D-17 fixes the
comparison semantics the inspector mockup validated. Neither pins down precedence, truthiness, what a filter
does with `null`, what `map:`/`filter:` expressions may reference, or the API the inspector pills, the
autocomplete, the importer and slug rename need. This ADR fixes those so the hand-written lexer/parser/evaluator
in `Packages/FlowEngine/Sources/FlowEngine/Template/` can be implemented and covered to 100% without further
questions, and so later slices (runner, Condition, Transform, TemplateEditor) build on one contract.

## Decision

### 1. Grammar

```
template       := ( text | "{{" expression "}}" )*          text is everything outside delimiters, verbatim
expression     := or
or             := and ( "||" and )*
and            := equality ( "&&" equality )*
equality       := comparison ( ( "==" | "!=" ) comparison )*
comparison     := additive ( ( ">" | ">=" | "<" | "<=" ) additive )*
additive       := multiplicative ( ( "+" | "-" ) multiplicative )*
multiplicative := unary ( ( "*" | "/" ) unary )*
unary          := ( "!" | "-" ) unary | filtered
filtered       := postfix ( "|" identifier ( ":" argument ( "," argument )* )? )*
postfix        := primary ( "." identifier | "[" expression "]" )*
primary        := literal | identifier | "(" expression ")"
argument       := postfix | "-" number
literal        := string | number | "true" | "false" | "null"
identifier     := [A-Za-z_] [A-Za-z0-9_]*
number         := digit+ ( "." digit+ )? ( ( "e" | "E" ) ( "+" | "-" )? digit+ )?
string         := "'" ( char | escape )* "'" | '"' ( char | escape )* '"'      escape := \\ \' \" \n \r \t
```

- Whitespace inside `{{ }}` is insignificant. A `}}` outside an expression is literal text. There is no escape
  for a literal `{{` in text; write `{{ '{{' }}`.
- Filters bind tighter than every binary operator: `{{ items | count > 3 }}` is `(items | count) > 3`. A filter
  argument is a `postfix` (path, literal, parenthesised expression) or a negative number literal, never a
  filtered or binary expression, so `x | default: a | upper` applies `upper` to the result of `default`.
- Bracket keys take any expression: `slug["content-type"]`, `list[0]`, `list[i]`, `obj[key | lower]`.
- Nesting of `(`, `[` and `map:`/`filter:` inner expressions deeper than 32 is a syntax error
  (`nestingTooDeep`); so is any expression tree deeper than 128 levels (long `a + a + …`, `a | f | f | …` or
  `a.b.c…` chains), which bounds recursion in evaluation, hashing and deallocation of imported documents.
  Prefix operators are gathered iteratively. Source length is unbounded; the lexer and parser are linear.
- Filter names and arities are checked at parse time (`unknownFilter`, `filterArity`). The string argument of
  `map:` and `filter:` must be a string literal and is parsed at parse time as an `expression`, so its syntax
  errors are edit-time errors positioned on the outer literal.

### 2. Values and rendering

- Values are `JSONValue`. A template whose source is exactly one `{{ expression }}` (no surrounding text, not
  even whitespace) renders to the expression's typed value (PRD §8). Any other template renders to a string:
  `null` → empty, booleans → `true`/`false`, numbers → `JSONValue.description` (integers without `.0`),
  strings verbatim, arrays and objects → compact JSON with sorted keys (`JSONValue.description`).
- `Template.renderValue` walks a whole config value (`JSONValue`), rendering every string that contains `{{`
  and leaving every other value untouched. This is how Transform `build`, Store `row` and every templated
  config field are rendered (PRD §7.2).

### 3. Evaluation

- **Roots.** An identifier at the start of a path is looked up in the context (`[String: JSONValue]`: upstream
  slugs, `trigger`, `flow`, `now`, `env`, `credentials`, PRD §6.1). A missing root, a missing key, an index out of
  range, or a key applied to a non-object all yield `null` — never an error (PRD §8). A bracket expression must
  evaluate to a string (key) or an integral number (index); anything else is `typeMismatch`. Negative indexes
  yield `null`.
- **Truthiness.** Only `null` and `false` are falsy (Liquid/node-graph automation semantics, which the target user knows).
  `0`, `""`, `[]`, `{}` are truthy. `!`, `&&`, `||` return booleans; `&&`/`||` short-circuit, so an error in an
  unevaluated right operand is not raised.
- **Equality (D-17).** `==`/`!=` compare numerically when both operands are numeric — a number, or a string
  whose trimmed text parses as a JSON number (`60 == "60"`). Otherwise they are deep `JSONValue` equality
  (`"on" == "on"`, `null == null`, arrays and objects element-wise).
- **Ordering (D-17).** `< <= > >=` compare numerically when both operands are numeric as above; when both are
  strings they compare by Unicode scalar order (`"18:51" >= "18:49"`); when either side is `null` the result is
  `false`; any other combination (booleans, arrays, objects) is `incomparable`.
- **Arithmetic.** `+` adds two numbers or concatenates two strings; every other combination is `typeMismatch`
  (use `to_string` / `to_number`). `- * /` and unary `-` take numbers only. Division by zero and any non-finite
  result are errors (`divisionByZero`, `notFinite`).
- **Errors.** `TemplateError` carries a code, a message and a `SourceRange` (UTF-16 offsets into the template
  source, the unit `NSRange` and the TextKit-based pill editor use). Parse-time codes: `unexpectedCharacter`,
  `unterminatedString`, `unterminatedExpression`, `unexpectedToken`, `unexpectedEnd`, `unknownFilter`,
  `filterArity`, `nestingTooDeep`. Run-time codes: `typeMismatch`, `incomparable`, `divisionByZero`,
  `notFinite`, `invalidDate`, `invalidJSON`. The runner (slice 3) turns a run-time `TemplateError` into the action
  error event `{ "code": "template_error", "message", "position": { "start", "end" } }`.

### 4. Filters (PRD §8, complete)

Arity is exact. Every filter given `null` returns `null`, except `default`, `json` (`"null"`) and `to_string`
(`""`). Wrong input type is `typeMismatch`.

| Filter | Args | Input → output |
|---|---|---|
| `default: x` | 1 | `x` when the input is `null`, `""`, `[]` or `{}`; otherwise the input |
| `round: n` | 0–1 | number → rounded half-away-from-zero to `n` decimals (`n` an integer ≥ 0, default 0) |
| `format_date: fmt` | 1 | ISO-8601 date-time string with a `Z` or `±hh:mm` zone (fractional seconds optional; date-only or zone-less text is `invalidDate`; parsed with `Date.ISO8601FormatStyle`) or number (Unix seconds) → text in Unicode date pattern `fmt` (`DateFormatter`, `en_US_POSIX`), in the zone `env.timezone` names (IANA id) when the outer context has it — also inside `map:`/`filter:` — else the current zone; unparseable → `invalidDate` |
| `to_number` | 0 | number → itself; numeric string → number; `true`/`false` → 1/0 |
| `to_string` | 0 | scalar → its rendered text (§2); array/object → compact JSON |
| `upper`, `lower`, `trim` | 0 | string → string |
| `json` | 0 | any → compact JSON string (sorted keys) |
| `parse_json` | 0 | string → value; malformed → `invalidJSON` |
| `count` | 0 | array → element count; object → member count; string → `Character` count |
| `first`, `last` | 0 | array → element, or `null` when empty |
| `join: sep` | 1 | array of scalars → their rendered texts joined by `sep`; an array/object element is `typeMismatch` |
| `map: "expr"` | 1 | array → array of `expr` evaluated per element (§5) |
| `filter: "expr"` | 1 | array → elements for which `expr` is truthy (§5) |
| `sum` | 0 | array of numbers → sum (`0` when empty) |
| `avg`, `min`, `max` | 0 | array of numbers → number, `null` when empty |
| `keys` | 0 | object → array of keys, sorted ascending |
| `values` | 0 | object → array of values in sorted-key order |

> **Note (2026-10-02, D-44, slice 7b.1):** `format_date` arity is now 0–1. With no argument it formats with
> `Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()` — no year, to keep notification text
> short — in the current locale (the user's language, region and 12/24-hour settings) and the same zone rule as
> the pattern form (`env.timezone`, else the current zone) — e.g. "Oct 2 at 11:31 PM" in en_US. The pattern form is unchanged (`en_US_POSIX`). Inputs and
> errors are unchanged. The default form is for people-facing text; its output depends on the Mac's settings.

### 5. `map:` / `filter:` element scope

Inside the inner expression the element is the root: when the element is an object its keys are roots
(`filter: "state == 'on'"`); the identifier `item` is always the element itself (`filter: "item > 3"` on a list
of numbers, `map: "item.name"`). The outer context is **not** visible from the inner expression; an outer value
must be folded in before the filter (Transform `build` first). This keeps the scope static, so validation and
rename never have to guess which context an identifier belongs to.

### 6. Edit-time API (DESIGN §8 pills and banner, PRD §10 import, D-12 rename)

```
Template.parse(_:)              String → TemplateProgram              throws TemplateError (syntax)
Template.render(_:context:)     TemplateProgram → JSONValue           throws TemplateError (run-time)
Template.renderValue(_:context:) JSONValue → JSONValue                 every "{{" string rendered
Template.references(in:)        TemplateProgram → [TemplateReference] root + static path prefix + range
Template.validate(_:scope:)     TemplateProgram → [TemplateIssue]     see below
Template.renaming(_:root:to:)   String → String                       rewrites root identifiers in place
```

- A `TemplateReference` is every path whose root is an identifier: the root name, the static prefix of the path
  (`.key` and literal `[...]` segments up to the first dynamic bracket), and the range of the whole path in the
  source. Inner `map:`/`filter:` paths are not references (their roots are elements).
- `TemplateScope` names the slugs on the action's upstream path, every other slug in the Flow, and the
  built-in roots (`trigger`, `flow`, `now`, `env`, `credentials`); optionally the last-known shape per root.
  `validate` returns, per reference: `unresolvedRoot` (warning) when the root is neither a built-in nor a slug,
  `offPathReference` (warning) when it is a slug that is not upstream (DESIGN §8: "branch did not execute,
  resolves to null"), and `unknownPath` (warning) when a shape is known for the root and the static path is
  missing from it; a parse failure is one `syntax` issue (error). Warnings never block; syntax errors do.
- `Flow.validate()` (FlowEngine) runs `validate` for every `"{{"` string anywhere in every action's config, with
  the scope derived from `FlowGraph.ancestors`, and reports `FlowIssue`s with the new codes `templateSyntax`
  (error), `unresolvedReference` and `offPathReference` (warnings), each carrying the config field path and the
  source range. `FlowValidator` (FlowFormat) inherits this, which gives PRD §10's "import validates template
  syntax"; `FlowImporter` rejects a document on errors only, so a Flow with off-path warnings still imports and
  the mapping sheet shows the warnings.
- **Reserved slugs.** `true`, `false` and `null` are keywords, so an action with one of those slugs could never
  be referenced; `Slug` treats them (and `item`, the element root of §5) as reserved: `Slug.derive` appends
  `_action` to them and `Flow.validate()` reports `reservedSlug` as an error.
- `Flow.renamingAction` rewrites references through `Template.renaming`, which replaces only identifier tokens
  in root position whose text equals the old slug, preserving all other bytes of the source. Strings without
  `{{` are never parsed; a string that fails to parse is left unchanged. The pre-parser scanner in
  `Flow+Editing.swift` is deleted.

### 7. Coverage and security

- Every file under `Sources/FlowEngine/Template/` has 100% line coverage, enforced in CI by
  `scripts/coverage-gate.sh` over `swift test --enable-code-coverage` + `llvm-cov` (PRD §16 Phase 1.2).
- The evaluator performs no I/O, never logs values, and has no access to anything but the context it is
  handed; the nesting cap bounds recursion on imported documents; `parse_json` goes through `JSONDecoder`
  into `JSONValue`; `format_date` uses `DateFormatter`/`ISO8601DateFormatter` with a user-supplied pattern,
  which cannot be turned into a format-string attack. How the runner materialises `credentials` (PRD §6.1
  "opaque; resolved at send time") is decided with the HTTP action in slice 5; the evaluator treats it as an
  ordinary root.

## Consequences

### Positive
- One written contract for the parser, the inspector pills, the autocomplete filter list, import validation
  and rename; the coverage gate keeps the contract executable.
- Liquid-shaped truthiness and D-17's loose equality match what the mockup validated with Jorge.

### Negative / risks
- No outer-context access inside `map:`/`filter:` is a real limitation (documented; Transform `build` works
  around it). Revisit if dogfooding needs it.
- `&&`/`||` returning booleans rather than operands means `{{ a || 'fallback' }}` is not a coalesce; `default:`
  is. Documented in the language reference.

## Alternatives considered

- **Liquid-compatible filters-apply-to-the-whole-expression precedence** — rejected: Liquid has no binary
  operators in output tags, so its precedence gives no guidance; filters-bind-tight reads naturally with the
  Condition rule editor.
- **JS-style falsy values (`0`, `""`)** — rejected: surprising for HomeKit values (`brightness == 0` is a
  legitimate value), and node-graph automation users expect Liquid.
- **Errors instead of `null` for unknown paths** — rejected by PRD §8.

## Decisions taken on the open points (Jorge, 2026-09-30, checkpoint (c))

Both defaults were confirmed. They are recorded here with the alternatives so they can be revisited without
re-deriving the trade-off; changing either is a small, local change.

| Point | Decided | Alternatives considered | To change it |
|---|---|---|---|
| `default:` replaces `null`, `""`, `[]` and `{}` (Liquid behaviour) | Keep | `null` only — stricter, but `{{ trigger.name \| default: 'unnamed' }}` would pass an empty string through | `Filters.isEmpty` in `Filters.swift`, its tests, `docs/TEMPLATE.md` §6 (≈ 20 min) |
| `map:`/`filter:` inner expressions see only the element (`item` and its keys), never the outer context | Keep for MVP | (b) fall back to outer roots when the element lacks the key — makes validation and rename guess, and a key present in some elements only would switch meaning silently; (c) an explicit `outer.` prefix inside inner expressions | Preferred path is (c): add an `outer` root to `Filters.scope(of:)` bound to the enclosing context, teach `ReferenceCollector` to collect `outer.<slug>` paths as references, extend `Template.renaming`, document in `docs/TEMPLATE.md` §6. Trigger: a dogfooded Flow that must compare every element of a list of unknown length against an outer value (the Transform `build` workaround only covers fixed-size lists) |

## Related

- 0003 (the language this ADR pins down), 0004 (autocomplete consumes `references(in:)`), D-17 (comparison
  semantics), `docs/TEMPLATE.md` (user-facing reference, written from this ADR)
