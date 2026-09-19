#!/usr/bin/env python3
"""Lint Phase 0 mockups against mockups/shared/BRIEF.md §1.

Checks each mockups/NN-*.html for: external resources limited to shared/*, no CDN/script src outside shared/,
hard-coded colors outside a /* PROPOSED TOKENS */ block, hard-coded font-family, presence of the theme toggle,
and that inline scripts parse (via `node --check`). Exit 1 on any error.
"""
import re, subprocess, sys, tempfile, pathlib

ROOT = pathlib.Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parent.parent
MOCKUPS = ROOT / "mockups"
HEX = re.compile(r"#(?:[0-9a-fA-F]{3}){1,2}\b")
RGB = re.compile(r"\brgba?\(")
errors, warnings = [], []

def check(path: pathlib.Path):
    html = path.read_text(encoding="utf-8")
    name = path.name
    # 1. external resources
    for m in re.finditer(r'<(?:script|link)\b[^>]*?(?:src|href)="([^"]+)"', html):
        ref = m.group(1)
        if ref.startswith(("http:", "https:", "//")):
            errors.append(f"{name}: external resource {ref}")
        elif not ref.startswith("shared/"):
            errors.append(f"{name}: non-shared local resource {ref}")
    # 2. theme toggle
    if "data-theme-toggle" not in html:
        errors.append(f"{name}: missing data-theme-toggle button")
    # 3. hard-coded colors / fonts in <style> outside PROPOSED TOKENS block
    for sm in re.finditer(r"<style[^>]*>(.*?)</style>", html, re.S):
        css = sm.group(1)
        # Skip the proposed-tokens region: from the marker to the first rule that is not a :root block.
        css_wo = re.sub(r"PROPOSED TOKENS.*?(?=\n(?!:root)[.#\[\w@*])", "", css, flags=re.S)
        css_wo = re.sub(r"/\*.*?\*/", "", css_wo, flags=re.S)
        for line_no, line in enumerate(css_wo.splitlines(), 1):
            if HEX.search(line) or RGB.search(line):
                if "var(--" in line and "color-mix" in line:
                    continue
                warnings.append(f"{name}: hard-coded color in <style> line ~{line_no}: {line.strip()[:80]}")
            if "font-family" in line and "var(--font" not in line:
                warnings.append(f"{name}: hard-coded font-family: {line.strip()[:80]}")
    # 4. inline script syntax
    for i, sm in enumerate(re.finditer(r"<script(?![^>]*\bsrc=)[^>]*>(.*?)</script>", html, re.S), 1):
        with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False) as tf:
            tf.write(sm.group(1)); tmp = tf.name
        r = subprocess.run(["node", "--check", tmp], capture_output=True, text=True)
        if r.returncode != 0:
            errors.append(f"{name}: inline script #{i} fails node --check:\n{r.stderr.strip()[:500]}")
    # 5. size sanity
    kb = len(html) // 1024
    if kb > 600:
        warnings.append(f"{name}: {kb} KB — large for a single-file mockup")

def main():
    targets = sorted(MOCKUPS.glob("0*-*.html"))
    if not targets:
        print("no mockups found"); return 0
    for t in targets:
        check(t)
    # 6. shared/ must be unchanged vs main (only meaningful inside a branch review)
    base = subprocess.run(["git", "-C", str(ROOT), "merge-base", "main", "HEAD"], capture_output=True, text=True).stdout.strip() or "main"
    r = subprocess.run(["git", "-C", str(ROOT), "diff", "--name-only", base, "HEAD", "--", "mockups/shared"], capture_output=True, text=True)
    if r.stdout.strip():
        errors.append("mockups/shared/* modified relative to main:\n  " + r.stdout.strip().replace("\n", "\n  "))
    for w in warnings: print("WARN ", w)
    for e in errors: print("ERROR", e)
    print(f"{len(targets)} mockup(s): {len(errors)} error(s), {len(warnings)} warning(s)")
    return 1 if errors else 0

if __name__ == "__main__":
    sys.exit(main())
