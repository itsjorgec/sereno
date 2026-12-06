#!/usr/bin/env python3
"""flow-fixtures.py — generate and structurally validate `.flow.json` fixtures.

Two subcommands:
  gen   — generate a synthetic, valid `.flow.json` perf fixture (PRD §11.11).
  check — structurally validate one or more `.flow.json` files, independent of
          (but optionally in addition to) the published JSON Schema.

Python 3 standard library only. See Fixtures/README.md for usage examples.
"""
from __future__ import annotations

import argparse
import json
import random
import re
import sys
from pathlib import Path

FORMAT_IDENTIFIER = "sereno.flow"
FORMAT_VERSION = 1

SLUG_RE = re.compile(r"^[a-z][a-z0-9_]*$")

TRIGGER_TYPES = ["device_event", "schedule", "webhook"]
NON_TRIGGER_TYPES = [
    "http_request",
    "device_action",
    "transform",
    "delay",
    "store",
    "notify",
    "send_to_flow",
]
ALL_ACTION_TYPES = [
    "device_event",
    "schedule",
    "webhook",
    "http_request",
    "device_action",
    "condition",
    "transform",
    "delay",
    "store",
    "notify",
    "send_to_flow",
    "approval",  # ADR 0040 §2: ports approved, denied, error
    "run_command",  # ADR 0042 §2: ports input, default, error
]

LAYER_SIZE = 12
COLUMN_PITCH = 340  # DESIGN.md §5 auto-layout pitch
ROW_PITCH = 140
COMMON_CONFIG = {"on_error": "stop", "timeout_seconds": 30}


# --------------------------------------------------------------------------- gen

class Node:
    __slots__ = ("index", "slug", "name", "type", "layer", "column")

    def __init__(self, index, slug, name, type_, layer, column):
        self.index = index
        self.slug = slug
        self.name = name
        self.type = type_
        self.layer = layer
        self.column = column

    @property
    def is_trigger(self):
        return self.type in TRIGGER_TYPES


def slug_width(nodes):
    return max(4, len(str(nodes)))


def build_nodes(nodes_count):
    width = slug_width(nodes_count)
    num_triggers = max(1, round(nodes_count * 0.02))
    num_triggers = min(num_triggers, nodes_count)
    non_trigger_count = nodes_count - num_triggers

    nodes = []

    # Layer 0: triggers, cycling device_event / schedule / webhook.
    for i in range(num_triggers):
        idx = i + 1
        slug = f"n{idx:0{width}d}"
        name = f"Node {idx}"
        type_ = TRIGGER_TYPES[i % len(TRIGGER_TYPES)]
        nodes.append(Node(idx, slug, name, type_, layer=0, column=i))

    # Later layers: ~LAYER_SIZE nodes each. ~20% condition, rest spread evenly
    # over the seven other action types.
    for i in range(non_trigger_count):
        idx = num_triggers + i + 1
        slug = f"n{idx:0{width}d}"
        name = f"Node {idx}"
        if i % 5 == 0:
            type_ = "condition"
        else:
            # 0-based position of this node among non-condition slots so far.
            other_i = i - (i // 5)
            type_ = NON_TRIGGER_TYPES[other_i % len(NON_TRIGGER_TYPES)]
        layer = 1 + (i // LAYER_SIZE)
        column = i % LAYER_SIZE
        nodes.append(Node(idx, slug, name, type_, layer=layer, column=column))

    return nodes


def build_config(node, dev_ref_for):
    """Plausible minimal config per type (PRD §7 field keys) + common fields."""
    t = node.type
    if t == "device_event":
        ref = dev_ref_for(node)
        cfg = {
            "device_id": f"$device.{ref}",
            "capability": "on_off",
            "condition": "changed",
            "debounce_ms": 0,
            "only_if_changed": True,
        }
    elif t == "schedule":
        cfg = {"mode": "interval", "expression": "15m"}
    elif t == "webhook":
        cfg = {"path": node.slug, "methods": ["POST"], "respond_with": "202 immediately"}
    elif t == "http_request":
        cfg = {
            "method": "GET",
            "url": f"https://example.invalid/{node.slug}",
            "content_type": "json",
            "follow_redirects": True,
        }
    elif t == "device_action":
        ref = dev_ref_for(node)
        cfg = {
            "device_id": f"$device.{ref}",
            "capability": "on_off",
            "value": True,
            "verify": True,
        }
    elif t == "condition":
        cfg = {
            "match": "all",
            "rules": [{"left": "{{ trigger.value }}", "operator": "==", "right": "true"}],
        }
    elif t == "transform":
        cfg = {"mode": "build", "template": {"v": "{{ trigger.value }}"}}
    elif t == "delay":
        cfg = {"duration": "1s"}
    elif t == "store":
        cfg = {"table": "perf", "mode": "insert", "row": "{{ trigger }}"}
    elif t == "notify":
        cfg = {"channel": "macos", "title": node.name, "body": ""}
    elif t == "send_to_flow":
        cfg = {"target_flow": "perf_target", "mode": "fire_and_forget", "payload": {}}
    else:  # pragma: no cover - exhaustive above
        raise SystemExit(f"internal error: unknown action type {t!r}")
    cfg.update(COMMON_CONFIG)
    return cfg


def ports_for_type(type_):
    if type_ in TRIGGER_TYPES:
        return ["default"]
    if type_ == "condition":
        return ["true", "false", "error"]
    if type_ == "approval":
        return ["approved", "denied", "error"]
    return ["default", "error"]


def mandatory_port(rng, source):
    if source.type == "condition":
        return rng.choice(["true", "false"])
    return "default"


def extra_port(rng, source):
    if source.is_trigger:
        return "default"
    if source.type == "condition":
        if rng.random() < 0.02:
            return "error"
        return rng.choice(["true", "false"])
    if rng.random() < 0.02:
        return "error"
    return "default"


def build_edges(nodes, edges_requested, rng):
    by_layer = {}
    for n in nodes:
        by_layer.setdefault(n.layer, []).append(n)
    sorted_layers = sorted(by_layer)

    master = []
    layer_start = {}
    for layer in sorted_layers:
        layer_start[layer] = len(master)
        master.extend(by_layer[layer])
    prefix_lists = {layer: master[: layer_start[layer]] for layer in sorted_layers}

    non_trigger_nodes = [n for n in nodes if not n.is_trigger]

    edges = []
    edge_set = set()

    # 1. Every non-trigger node gets one mandatory incoming edge.
    for target in non_trigger_nodes:
        candidates = prefix_lists[target.layer]
        if not candidates:
            raise SystemExit(
                f"impossible fixture: node {target.slug!r} in layer {target.layer} "
                "has no earlier layer to draw a mandatory edge from"
            )
        source = rng.choice(candidates)
        port = mandatory_port(rng, source)
        key = (source.slug, port, target.slug)
        edge_set.add(key)
        edges.append({"from": source.slug, "port": port, "to": target.slug})

    mandatory_count = len(edges)

    # Feasibility: compute the maximum number of distinct (from, port, to)
    # triples respecting layer ordering and port validity.
    suffix_after = {}
    for layer in sorted_layers:
        suffix_after[layer] = sum(len(by_layer[l2]) for l2 in sorted_layers if l2 > layer)
    max_possible = 0
    for n in nodes:
        p = 1 if n.is_trigger else (3 if n.type == "condition" else 2)
        max_possible += p * suffix_after[n.layer]

    if edges_requested < mandatory_count:
        raise SystemExit(
            f"impossible fixture: --edges {edges_requested} is below the minimum "
            f"{mandatory_count} required (every non-trigger node needs >=1 incoming edge)"
        )
    if edges_requested > max_possible:
        raise SystemExit(
            f"impossible fixture: --edges {edges_requested} exceeds the maximum "
            f"{max_possible} distinct (from, port, to) triples possible for this "
            "layering (source layer < target layer, no duplicates, no edges into triggers)"
        )

    remaining = edges_requested - mandatory_count

    attempts = 0
    max_attempts = max(200_000, remaining * 500)
    while remaining > 0 and attempts < max_attempts:
        attempts += 1
        target = rng.choice(non_trigger_nodes)
        candidates = prefix_lists[target.layer]
        if not candidates:
            continue
        source = rng.choice(candidates)
        port = extra_port(rng, source)
        key = (source.slug, port, target.slug)
        if key in edge_set:
            continue
        edge_set.add(key)
        edges.append({"from": source.slug, "port": port, "to": target.slug})
        remaining -= 1

    if remaining > 0:
        # Deterministic fallback sweep: enumerate all still-available triples.
        remaining_combos = []
        for target in non_trigger_nodes:
            for source in prefix_lists[target.layer]:
                for port in ports_for_type(source.type):
                    key = (source.slug, port, target.slug)
                    if key not in edge_set:
                        remaining_combos.append(key)
        rng.shuffle(remaining_combos)
        for key in remaining_combos:
            if remaining <= 0:
                break
            if key in edge_set:
                continue
            edge_set.add(key)
            edges.append({"from": key[0], "port": key[1], "to": key[2]})
            remaining -= 1

    if remaining > 0:  # pragma: no cover - feasibility check above should prevent this
        raise SystemExit(
            "impossible fixture: could not place the requested number of edges "
            "even after an exhaustive sweep (internal inconsistency)"
        )

    return edges


def cmd_gen(args):
    if args.nodes < 1:
        raise SystemExit("--nodes must be >= 1")
    if args.edges < 0:
        raise SystemExit("--edges must be >= 0")

    rng = random.Random(args.seed)
    nodes = build_nodes(args.nodes)

    dev_ref_counter = {"n": 0}
    device_refs = {}

    def dev_ref_for(node):
        dev_ref_counter["n"] += 1
        n = dev_ref_counter["n"]
        ref = f"perf_light_{n}"
        device_refs[ref] = {
            "type": "light",
            "capabilities": ["on_off", "brightness"],
            "hint": f"Perf Light {n}",
        }
        return ref

    actions = []
    for node in nodes:
        actions.append(
            {
                "slug": node.slug,
                "type": node.type,
                "name": node.name,
                "config": build_config(node, dev_ref_for),
                "position": {"x": node.column * COLUMN_PITCH, "y": node.layer * ROW_PITCH},
            }
        )

    edges = build_edges(nodes, args.edges, rng)

    doc = {
        "format": FORMAT_IDENTIFIER,
        "format_version": FORMAT_VERSION,
        "flow": {
            "slug": f"perf_{args.nodes}x{args.edges}",
            "name": f"Perf fixture {args.nodes} nodes / {args.edges} edges",
            "tags": ["perf"],
        },
        "actions": actions,
        "edges": edges,
        "device_refs": device_refs,
        "credential_refs": [],
        "requires": {"app_min_version": "0.1.0", "backends": ["homekit"]},
    }

    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("w", encoding="utf-8") as f:
        json.dump(doc, f, indent=2, ensure_ascii=False)
        f.write("\n")

    print(f"wrote {out_path} ({len(actions)} actions, {len(edges)} edges)")


# --------------------------------------------------------------------------- check

def type_of_source(action_by_slug, slug):
    return action_by_slug[slug]["type"]


def check_file(path: Path):
    errors = []
    raw_text = path.read_text(encoding="utf-8")

    try:
        data = json.loads(raw_text)
    except json.JSONDecodeError as e:
        print(f"{path}: FAIL")
        print(f"  - invalid JSON: {e}")
        return False

    def fail(msg):
        errors.append(msg)

    if not isinstance(data, dict):
        fail("top level document must be a JSON object")
        print(f"{path}: FAIL")
        for e in errors:
            print(f"  - {e}")
        return False

    if data.get("format") != FORMAT_IDENTIFIER:
        fail(f"format must be {FORMAT_IDENTIFIER!r}, got {data.get('format')!r}")
    if data.get("format_version") != FORMAT_VERSION:
        fail(f"format_version must be {FORMAT_VERSION!r}, got {data.get('format_version')!r}")

    flow = data.get("flow") or {}
    flow_slug = flow.get("slug")
    if not isinstance(flow_slug, str) or not SLUG_RE.match(flow_slug):
        fail(f"flow.slug {flow_slug!r} does not match {SLUG_RE.pattern}")

    actions = data.get("actions")
    if not isinstance(actions, list) or not actions:
        fail("actions must be a non-empty array")
        actions = actions if isinstance(actions, list) else []

    action_by_slug = {}
    type_counts = {}
    for a in actions:
        if not isinstance(a, dict):
            fail(f"action entry is not an object: {a!r}")
            continue
        slug = a.get("slug")
        if not isinstance(slug, str) or not SLUG_RE.match(slug):
            fail(f"action slug {slug!r} does not match {SLUG_RE.pattern}")
        elif slug in action_by_slug:
            fail(f"duplicate action slug: {slug!r}")
        else:
            action_by_slug[slug] = a
        t = a.get("type")
        if t not in ALL_ACTION_TYPES:
            fail(f"action {slug!r} has unknown type {t!r}")
        type_counts[t] = type_counts.get(t, 0) + 1

    device_refs = data.get("device_refs") or {}
    if not isinstance(device_refs, dict):
        fail("device_refs must be an object")
        device_refs = {}
    for key in device_refs:
        if not SLUG_RE.match(key):
            fail(f"device_refs key {key!r} does not match {SLUG_RE.pattern}")

    credential_refs = data.get("credential_refs") or []
    if not isinstance(credential_refs, list):
        fail("credential_refs must be an array")
        credential_refs = []
    for cred in credential_refs:
        if not isinstance(cred, str) or not SLUG_RE.match(cred):
            fail(f"credential_refs entry {cred!r} does not match {SLUG_RE.pattern}")

    edges = data.get("edges")
    if not isinstance(edges, list):
        fail("edges must be an array")
        edges = []

    edge_set = set()
    port_counts = {}
    edge_pairs = []  # (from, to) for DAG check, de-duplicated
    for e in edges:
        if not isinstance(e, dict):
            fail(f"edge entry is not an object: {e!r}")
            continue
        src, port, dst = e.get("from"), e.get("port"), e.get("to")
        if src not in action_by_slug:
            fail(f"edge references unknown source action {src!r}")
            continue
        if dst not in action_by_slug:
            fail(f"edge references unknown target action {dst!r}")
            continue
        if src == dst:
            fail(f"self-edge on {src!r}")
        src_type = type_of_source(action_by_slug, src)
        dst_type = type_of_source(action_by_slug, dst)
        valid_ports = ports_for_type(src_type)
        if port not in valid_ports:
            fail(f"edge {src!r} -> {dst!r} uses invalid port {port!r} for source type {src_type!r} (valid: {valid_ports})")
        if dst_type in TRIGGER_TYPES:
            fail(f"edge {src!r} -> {dst!r} targets a trigger ({dst_type!r}); triggers have no input port")
        key = (src, port, dst)
        if key in edge_set:
            fail(f"duplicate edge: {key}")
        else:
            edge_set.add(key)
            port_counts[port] = port_counts.get(port, 0) + 1
            if src != dst:
                edge_pairs.append((src, dst))

    return_action = flow.get("return_action")
    if return_action is not None and return_action not in action_by_slug:
        fail(f"flow.return_action {return_action!r} does not name an existing action")

    if "homekit:" in raw_text:
        fail("raw device ID substring 'homekit:' found in export; exports must use symbolic $device.<ref> only")

    # DAG check: Kahn's algorithm topological sort over unique (from, to) pairs.
    adjacency = {}
    indegree = {slug: 0 for slug in action_by_slug}
    seen_pairs = set()
    for src, dst in edge_pairs:
        if (src, dst) in seen_pairs:
            continue
        seen_pairs.add((src, dst))
        adjacency.setdefault(src, []).append(dst)
        indegree[dst] = indegree.get(dst, 0) + 1

    queue = [s for s, d in indegree.items() if d == 0]
    order = []
    indegree_work = dict(indegree)
    qi = 0
    queue = list(queue)
    while qi < len(queue):
        n = queue[qi]
        qi += 1
        order.append(n)
        for m in adjacency.get(n, []):
            indegree_work[m] -= 1
            if indegree_work[m] == 0:
                queue.append(m)

    layer_of = {}
    if len(order) != len(action_by_slug):
        cyclic = sorted(s for s in action_by_slug if s not in order)
        fail(f"cycle detected; actions not reachable in topological order: {cyclic}")
    else:
        # Longest-path layering for the "layers" count.
        for slug in order:
            preds_layers = [layer_of[p] for p, d in edge_pairs if d == slug and p in layer_of]
            layer_of[slug] = 0 if not preds_layers else 1 + max(preds_layers)

    print(f"{path}: {'FAIL' if errors else 'PASS'}")
    print(f"  actions: {len(action_by_slug)}  by type: {dict(sorted(type_counts.items()))}")
    print(f"  edges: {sum(port_counts.values())}  by port: {dict(sorted(port_counts.items()))}")
    if layer_of:
        print(f"  layers: {max(layer_of.values()) + 1}")
    else:
        print("  layers: n/a (cycle or empty graph)")

    schema_path = Path(__file__).resolve().parent.parent / "Packages/FlowFormat/Sources/FlowFormat/Schema/flow.v1.schema.json"
    try:
        import jsonschema  # type: ignore
    except ImportError:
        print("  schema validation: skipped (jsonschema not installed)")
    else:
        try:
            schema = json.loads(schema_path.read_text(encoding="utf-8"))
            jsonschema.validate(instance=data, schema=schema)
            print(f"  schema validation: PASS ({schema_path.name})")
        except jsonschema.ValidationError as e:  # type: ignore[attr-defined]
            fail(f"schema validation failed: {e.message}")
            print(f"  schema validation: FAIL — {e.message}")

    if errors:
        for e in errors:
            print(f"  - {e}")
        return False
    return True


def cmd_check(args):
    ok = True
    for f in args.files:
        if not check_file(Path(f)):
            ok = False
    return ok


# --------------------------------------------------------------------------- main

def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    p_gen = sub.add_parser("gen", help="generate a synthetic perf fixture")
    p_gen.add_argument("--nodes", type=int, required=True)
    p_gen.add_argument("--edges", type=int, required=True)
    p_gen.add_argument("--seed", type=int, required=True)
    p_gen.add_argument("--out", type=str, required=True)
    p_gen.set_defaults(func=cmd_gen)

    p_check = sub.add_parser("check", help="structurally validate .flow.json files")
    p_check.add_argument("files", nargs="+")
    p_check.set_defaults(func=cmd_check)

    args = parser.parse_args(argv)
    if args.command == "gen":
        cmd_gen(args)
        sys.exit(0)
    else:
        ok = cmd_check(args)
        sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
