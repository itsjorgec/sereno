# Capability aliases: naming a vendor characteristic

A HomeKit characteristic outside the 49 standard capabilities (an Eve plug's consumption, a status light, a display
mode) has the slug `custom(<UUID>)`. Sereno lets the user give it a name once, per characteristic type UUID (not per
device), in Settings › Custom capabilities. The name shows everywhere the user reads it (device page, Devices table,
pickers, canvas, Device events). **Slugs never change**: a Flow, a log row or a dashboard query says
`custom(<UUID>)` before and after an alias exists.

## Using aliases in a Flow

- A Flow may name `custom(<UUID>)` only when the user pasted a device listing or an alias file that shows that UUID.
  Never invent, guess or "complete" a UUID.
- A plain alias is addressed by its `custom(<UUID>)` slug.
- An alias **treated as** a standard capability is used by its standard slug (`temperature`); the device then
  answers to both slugs.
- A Device Action `set` on a custom needs the alias's **Writable** switch on in the app (and HomeKit not marking it
  read only). A file can never turn it on. A read (`get`, Device Event) needs nothing.
- Dashboard and Data SQL filter on the stored slug, so a query over a treated alias says `custom(<UUID>)`, not
  `temperature`.

## The document (`sereno.capability_aliases`, `format_version` 1)

```json
{
  "format": "sereno.capability_aliases",
  "format_version": 1,
  "aliases": [
    {
      "characteristic": "A0000001-0000-4000-8000-00000000AA01",
      "name": "Consumption",
      "unit": "W",
      "kind": { "number": { "min": 0, "step": 0.1 } },
      "treat_as": null,
      "writable": false,
      "hidden": false
    }
  ]
}
```

Every key (unknown keys are an error):

| Key | Meaning |
|---|---|
| `format`, `format_version` | `"sereno.capability_aliases"` and `1`; required |
| `aliases` | array; required; may be empty |
| `characteristic` | the type UUID (the text inside `custom(…)`); required; a valid UUID, read upper-cased; unique in the file |
| `name` | 1 to 64 characters; required; unique ignoring case; never a standard capability's display name ("Temperature") unless `treat_as` is that capability |
| `unit` | optional text, at most 8 characters ("W", "ppm", "kWh"); display only |
| `kind` | required; an object with exactly one key, below |
| `treat_as` | a standard slug from `actions.md`, or `null`; written even when null |
| `writable` | always `false` in a file; a reader ignores the value and turns writes off |
| `hidden` | optional bool, default `false`; hides it from device pages, the table and pickers (the log still records it) |

Kinds (exactly one key):

- `{ "toggle": {} }`: on/off.
- `{ "number": { "min": 0, "max": 100, "step": 0.5 } }`: each of `min`, `max`, `step` optional (`{}` is fine);
  `min` not above `max`; `step` above 0.
- `{ "text": {} }`: free text.
- `{ "list": { "0": "Auto", "1": "Always on" } }`: raw value to label; 1 to 256 entries; a label may be empty
  (the raw value shows then) and is at most 64 characters; a raw value is at most 64 characters; a document holds at
  most 1,000 aliases. The device log and Flow events keep the raw value; only what people read shows the label. JSON objects
  have no order, so the app lists them numerically when every raw value is a number, else as text.

Treat-as rules: a **number** alias may be treated as a standard number capability whose unit is exactly the alias's
`unit` (`temperature` is "°C", `humidity` is "%"); a **toggle** alias as a standard boolean capability (`on_off`,
`motion`, …); **text** and **list** aliases cannot be treated as anything. Treating as a writable standard
capability ("Controls") needs Writable on in the app before it controls anything.

Example (validates clean, byte for byte what the app exports): `examples/eve-energy.capability_aliases.json`.
Check a file with `swift run --package-path Packages/FlowFormat sereno-validate <file>`.

## How the user gets it into the app

Copy the JSON block, open Sereno, go to Settings (⌘,) › **Custom capabilities** and press **⌘V**. A small sheet says
how many are new and how many are already named ("3 new, 1 already named here") with Replace or Keep mine per row
(Keep mine is the default). Pasted aliases arrive with Writable off, so the user turns it on in the row's sheet
(under "Writes reach the real accessory.") only if they want writes. The pane's ⋯ menu and ⌘C copy the user's own
aliases as the same document; it carries names, units, kinds and labels, never device names or values. The row's
sheet shows the name, unit, kind, the Treat-as popup (only matching capabilities), Writable and Hidden.

## Writing alias files

Writing alias files from the chat is allowed only when the user asks for one; prefer naming what they pasted.
(owner decision pending, ADR 0037 §12). When asked: ask for the UUIDs (from the device page's "Copy characteristic
id" or a listing they paste), never invent one, always write `"writable": false`, validate, and give the block in one
JSON code block.

## With the Sereno MCP server

When `list_capability_aliases` and `create_or_update_capability_alias` are listed (SKILL.md §11 rule 12, ADR 0044),
read `list_capability_aliases` first: its `unnamed` list gives the UUIDs the user's devices report, with HomeKit's
name when there is one, so you never ask for or invent a UUID. Save one alias per call with
`create_or_update_capability_alias` (`alias`: one entry as above). It is checked like a pasted file, saved with
Writable off whatever you send, and refused when an enabled Flow uses the alias or the alias is Writable (the user
changes those in Settings › Custom capabilities). Nothing is deleted over MCP.
