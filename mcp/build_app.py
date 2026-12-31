#!/usr/bin/env python3
"""Bundles @modelcontextprotocol/ext-apps SDK, logo.svg, styles, and UI logic into a single CSP-clean mcp/app.html."""

import base64
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXT_APPS_PATH = os.path.join(ROOT, "mcp", "vendor", "ext-apps.mjs")
LOGO_PATH = os.path.join(ROOT, "assets", "logo.svg")
STYLES_PATH = os.path.join(ROOT, "sidecars", "studio", "styles.css")
BENCH_JS_PATH = os.path.join(ROOT, "sidecars", "studio", "bench.js")
OUT_HTML = os.path.join(ROOT, "mcp", "app.html")

with open(EXT_APPS_PATH, "r", encoding="utf-8") as f:
    sdk_js = f.read()

m = re.search(r"export\s*\{([^}]+)\}\s*;?\s*$", sdk_js)
assert m, "Could not locate export block in ext-apps.mjs"
exports_map = {}
for item in m.group(1).split(","):
    parts = item.strip().split(" as ")
    if len(parts) == 2:
        exports_map[parts[1].strip()] = parts[0].strip()
    elif len(parts) == 1 and parts[0]:
        exports_map[parts[0].strip()] = parts[0].strip()

assert "App" in exports_map, "App export missing in ext-apps.mjs"
app_ident = exports_map["App"]
sdk_inline = sdk_js[: m.start()] + "\nconst McpAppClass = " + app_ident + ";\n"
sdk_inline = sdk_inline.replace("</script>", "<\\/script>")

with open(LOGO_PATH, "rb") as f:
    logo_b64 = "data:image/svg+xml;base64," + base64.b64encode(f.read()).decode("ascii")

with open(STYLES_PATH, "r", encoding="utf-8") as f:
    base_css = f.read()

with open(BENCH_JS_PATH, "r", encoding="utf-8") as f:
    bench_js = f.read().replace("</script>", "<\\/script>")

TEMPLATE = r"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>AmpTailor Studio</title>
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link href="https://fonts.googleapis.com/css2?family=Courier+Prime:wght@400;700&family=EB+Garamond:ital,wght@0,400;0,500;0,600;1,400&family=Inter:wght@400;500;600;700&family=Playfair+Display:ital,wght@0,600;0,700;1,500&display=swap" rel="stylesheet" />
  <style>
__BASE_CSS__
/* AmpTailor-Only 2-Tab Rail (Active / Archived) */
.rail-tabs--two {
  grid-template-columns: repeat(2, 1fr);
}

/* 50/50 Split Inside Full-Screen MCP App (Left 50% Live Conversation / Right 50% Stage) */
.remainder-50-50 {
  flex: 1;
  min-width: 0;
  min-height: 0;
  display: grid;
  grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
}
.conv-half {
  min-width: 0;
  min-height: 0;
  display: flex;
  flex-direction: column;
  background: #160F0B;
  border-right: 1px solid var(--brass-rule);
}
.msgs-scroll {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 16px;
  display: flex;
  flex-direction: column;
  gap: 12px;
}
.m-row { display: flex; flex-direction: column; max-width: 92%; }
.m-row--user { align-self: flex-end; align-items: flex-end; }
.m-row--assistant { align-self: flex-start; align-items: flex-start; max-width: 96%; }
.m-meta { font-family: var(--font-stamp); font-size: 10px; color: var(--cream-faint-dark); margin-bottom: 3px; }
.m-bub { padding: 10px 13px; border-radius: 11px; font-size: 13px; line-height: 1.54; word-break: break-word; }
.m-row--user .m-bub { background: linear-gradient(180deg, #382519 0%, #2B1C12 100%); border: 1px solid rgba(223,186,107,0.36); color: var(--paper-sheet); border-bottom-right-radius: 3px; }
.m-row--assistant .m-bub { background: var(--paper-sheet); border: 1px solid #CBB68E; color: #1F150F; border-bottom-left-radius: 3px; box-shadow: 0 3px 10px rgba(0,0,0,0.24); }
.m-bub p { margin: 0 0 7px; }
.m-bub p:last-child { margin-bottom: 0; }
.m-bub h1, .m-bub h2, .m-bub h3 { font-family: var(--font-display); margin: 8px 0 5px; }
.m-bub h1 { font-size: 16px; } .m-bub h2 { font-size: 14.5px; } .m-bub h3 { font-size: 13.5px; }
.m-bub ul, .m-bub ol { margin: 4px 0 8px 18px; padding: 0; }
.m-bub code { font-family: var(--font-stamp); font-size: 11.5px; padding: 1px 5px; border-radius: 4px; background: rgba(31,21,15,0.1); }
.m-row--user .m-bub code { background: rgba(255,255,255,0.12); color: var(--brass-bright); }
.m-bub pre { margin: 7px 0; padding: 9px 11px; border-radius: 7px; background: #1B130E; color: #F4ECD8; overflow-x: auto; font-family: var(--font-stamp); font-size: 11px; }
.m-bub pre code { background: transparent; padding: 0; color: inherit; }
.m-tools {
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
  margin-top: 5px;
}
.m-tool-pill {
  font-family: var(--font-stamp);
  font-size: 10px;
  padding: 2px 7px;
  border-radius: 999px;
  background: rgba(196, 154, 69, 0.12);
  border: 1px solid rgba(196, 154, 69, 0.28);
  color: var(--cream-muted-dark);
}

/* Live Agent Activity Card */
.activity-card {
  align-self: flex-start;
  width: 96%;
  padding: 10px 13px;
  border-radius: 10px;
  background: rgba(46, 31, 21, 0.78);
  border: 1px solid rgba(245, 158, 11, 0.42);
  display: flex;
  flex-direction: column;
  gap: 7px;
}
.activity-card__head {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 12px;
  font-weight: 600;
  color: #FDE68A;
}
.activity-steps {
  display: flex;
  flex-direction: column;
  gap: 3px;
  padding-left: 4px;
}
.activity-step {
  font-size: 11.5px;
  color: var(--cream-muted-dark);
  display: flex;
  align-items: center;
  gap: 6px;
}
.activity-step--active { color: var(--paper-sheet); font-weight: 600; }
.activity-step--done { color: var(--cream-faint-dark); }

.msgs-history {
  display: flex;
  flex-direction: column;
  gap: 12px;
}
.msgs-slot {
  display: flex;
  flex-direction: column;
}
.msgs-slot:empty,
.msgs-history:empty {
  display: none;
}

.conv-item__preview--waiting {
  color: var(--brass-bright);
  font-weight: 500;
}

/* ==========================================================================
   Interactive Question Card (`ask_question`) & Answered Summary Card
   ========================================================================== */
.q-card {
  align-self: flex-start;
  width: 97%;
  border-radius: 12px;
  background: linear-gradient(180deg, #281B13 0%, #1C130D 100%);
  border: 1px solid rgba(223, 186, 107, 0.52);
  box-shadow: 0 10px 26px rgba(0, 0, 0, 0.44), inset 0 1px 0 rgba(255, 238, 200, 0.1);
  overflow: hidden;
  display: flex;
  flex-direction: column;
}
.q-card__hdr {
  padding: 10px 14px;
  background: rgba(18, 12, 8, 0.46);
  border-bottom: 1px solid var(--brass-rule-faint);
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
}
.q-card__hdr-left {
  display: inline-flex;
  align-items: center;
  gap: 8px;
}
.q-card__eyebrow {
  font-family: var(--font-stamp);
  font-size: 10.5px;
  font-weight: 700;
  letter-spacing: 0.1em;
  text-transform: uppercase;
  color: var(--brass-bright);
}
.q-card__count {
  font-family: var(--font-stamp);
  font-size: 10px;
  padding: 1px 7px;
  border-radius: 999px;
  background: rgba(223, 186, 107, 0.14);
  border: 1px solid rgba(223, 186, 107, 0.34);
  color: var(--cream-muted-dark);
}
.q-card__body {
  display: flex;
  flex-direction: column;
}
.q-sec {
  padding: 13px 14px;
  display: flex;
  flex-direction: column;
  gap: 9px;
}
.q-sec + .q-sec {
  border-top: 1px solid var(--brass-rule-faint);
}
.q-sec.is-skipped .q-opts {
  opacity: 0.46;
}
.q-sec__top {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 10px;
}
.q-sec__title-wrap {
  display: flex;
  flex-direction: column;
  gap: 3px;
  min-width: 0;
}
.q-sec__prompt {
  margin: 0;
  font-size: 13.5px;
  font-weight: 600;
  line-height: 1.44;
  color: var(--paper-sheet);
}
.q-sec__prompt code {
  font-family: var(--font-stamp);
  font-size: 11.5px;
  padding: 1px 5px;
  border-radius: 4px;
  background: rgba(255, 255, 255, 0.1);
  color: var(--brass-bright);
}
.q-sec__num {
  font-family: var(--font-stamp);
  font-size: 11.5px;
  font-weight: 700;
  color: var(--brass-bright);
  margin-right: 5px;
}
.q-sec__sub {
  font-size: 11.5px;
  color: var(--cream-faint-dark);
}
.q-sec__skip-btn {
  flex-shrink: 0;
  padding: 3px 8px;
  border-radius: 999px;
  border: 1px solid rgba(196, 154, 69, 0.28);
  background: rgba(18, 12, 8, 0.42);
  color: var(--cream-faint-dark);
  font-family: var(--font-stamp);
  font-size: 10px;
  cursor: pointer;
  transition: all 0.12s ease;
}
.q-sec__skip-btn:hover {
  border-color: var(--brass-bright);
  color: var(--paper-sheet);
}
.q-sec__skip-btn.active {
  background: rgba(223, 186, 107, 0.18);
  border-color: var(--brass-bright);
  color: var(--brass-bright);
}
.q-opts {
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.q-opt {
  display: flex;
  align-items: center;
  gap: 9px;
  width: 100%;
  padding: 8px 11px;
  border-radius: 8px;
  border: 1px solid rgba(196, 154, 69, 0.24);
  background: rgba(18, 12, 8, 0.52);
  color: var(--cream-on-dark);
  font-family: var(--font-ui);
  font-size: 12.5px;
  line-height: 1.4;
  text-align: left;
  cursor: pointer;
  transition: background 0.12s ease, border-color 0.12s ease, box-shadow 0.12s ease;
}
.q-opt:hover {
  background: rgba(255, 238, 205, 0.065);
  border-color: rgba(223, 186, 107, 0.46);
}
.q-opt.selected {
  background: rgba(223, 186, 107, 0.15);
  border-color: var(--brass-bright);
  box-shadow: inset 0 0 0 1px rgba(223, 186, 107, 0.2);
  color: var(--paper-sheet);
}
.q-ind {
  width: 16px;
  height: 16px;
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  border: 1.5px solid rgba(200, 184, 154, 0.55);
  background: #140D09;
  transition: all 0.12s ease;
}
.q-ind--radio {
  border-radius: 50%;
}
.q-ind--radio::after {
  content: "";
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--brass-bright);
  transform: scale(0);
  transition: transform 0.12s ease;
}
.q-opt.selected .q-ind--radio {
  border-color: var(--brass-bright);
}
.q-opt.selected .q-ind--radio::after {
  transform: scale(1);
}
.q-ind--check {
  border-radius: 4px;
  font-size: 10.5px;
  font-weight: 700;
  color: transparent;
}
.q-opt.selected .q-ind--check {
  border-color: var(--brass-bright);
  background: var(--brass-bright);
  color: #1B120A;
}
.q-opt__idx {
  font-family: var(--font-stamp);
  font-size: 11.5px;
  color: var(--cream-faint-dark);
  min-width: 17px;
  flex-shrink: 0;
}
.q-opt.selected .q-opt__idx {
  color: var(--brass-bright);
}
.q-opt__label-wrap {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 7px;
  min-width: 0;
  flex: 1;
}
.q-opt__label code {
  font-family: var(--font-stamp);
  font-size: 11px;
  padding: 1px 5px;
  border-radius: 4px;
  background: rgba(255, 255, 255, 0.1);
  color: var(--brass-bright);
}
.q-rec-badge {
  font-family: var(--font-stamp);
  font-size: 9.5px;
  font-weight: 700;
  text-transform: uppercase;
  letter-spacing: 0.08em;
  padding: 1.5px 6px;
  border-radius: 4px;
  background: rgba(223, 186, 107, 0.17);
  border: 1px solid rgba(223, 186, 107, 0.48);
  color: var(--brass-bright);
  flex-shrink: 0;
}
.q-other-box {
  padding-left: 26px;
  margin-top: 2px;
}
.q-other-input {
  width: 100%;
  padding: 7px 10px;
  border-radius: 7px;
  border: 1px solid rgba(223, 186, 107, 0.45);
  background: #120C08;
  color: var(--paper-sheet);
  font-family: var(--font-ui);
  font-size: 12.5px;
  line-height: 1.4;
  outline: none;
  transition: border-color 0.12s ease, box-shadow 0.12s ease;
}
.q-other-input::placeholder {
  color: var(--cream-faint-dark);
}
.q-other-input:focus {
  border-color: var(--brass-bright);
  box-shadow: 0 0 0 1px rgba(223, 186, 107, 0.28);
}
.q-card__ftr {
  padding: 10px 14px;
  background: rgba(18, 12, 8, 0.55);
  border-top: 1px solid var(--brass-rule-faint);
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
}
.q-card__ftr-left {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}
.q-ghost-btn {
  background: transparent;
  border: 1px solid rgba(196, 154, 69, 0.25);
  color: var(--cream-muted-dark);
  border-radius: 6px;
  padding: 5px 10px;
  font-family: var(--font-ui);
  font-size: 11.5px;
  font-weight: 600;
  cursor: pointer;
  transition: all 0.12s ease;
}
.q-ghost-btn:hover:not(:disabled) {
  border-color: var(--brass-bright);
  color: var(--paper-sheet);
  background: rgba(255, 238, 205, 0.06);
}
.q-ghost-btn:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}
.q-submit-btn {
  padding: 6px 15px;
  border-radius: 7px;
  background: linear-gradient(180deg, #E3BF73 0%, #B88B38 100%);
  border: 1px solid #F3DA9E;
  box-shadow: 0 2px 6px rgba(0, 0, 0, 0.32), inset 0 1px 0 rgba(255, 255, 255, 0.42);
  color: #1B120A;
  font-family: var(--font-ui);
  font-size: 12px;
  font-weight: 700;
  cursor: pointer;
  transition: filter 0.12s ease, opacity 0.12s ease;
}
.q-submit-btn:hover:not(:disabled) {
  filter: brightness(1.07);
}
.q-submit-btn:disabled {
  opacity: 0.42;
  cursor: not-allowed;
  filter: saturate(0.65);
}

/* Historical Answered Question Summary Card */
.q-summary-card {
  align-self: flex-start;
  width: 96%;
  padding: 9px 13px;
  border-radius: 10px;
  background: rgba(38, 26, 18, 0.72);
  border: 1px solid rgba(196, 154, 69, 0.32);
  border-left: 3px solid var(--brass-leaf);
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.q-summary-card--muted {
  border-left-color: rgba(147, 129, 104, 0.6);
}
.q-summary-card__hdr {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  font-family: var(--font-stamp);
  font-size: 10px;
  color: var(--cream-faint-dark);
}
.q-summary-card__badge {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  color: var(--brass-bright);
  font-weight: 700;
  letter-spacing: 0.06em;
  text-transform: uppercase;
}
.q-summary-card--muted .q-summary-card__badge {
  color: var(--cream-muted-dark);
}
.q-summary-rows {
  display: flex;
  flex-direction: column;
  gap: 5px;
}
.q-summary-row {
  display: flex;
  flex-direction: column;
  gap: 3px;
}
.q-summary-q {
  font-size: 12px;
  color: var(--cream-muted-dark);
  line-height: 1.38;
}
.q-summary-ans-list {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
}
.q-summary-pill {
  font-size: 11.5px;
  font-weight: 600;
  padding: 2px 8px;
  border-radius: 6px;
  background: rgba(223, 186, 107, 0.14);
  border: 1px solid rgba(223, 186, 107, 0.36);
  color: var(--paper-sheet);
}
.q-summary-pill--skipped {
  font-weight: 500;
  font-style: italic;
  background: rgba(255, 255, 255, 0.04);
  border-color: rgba(196, 154, 69, 0.18);
  color: var(--cream-faint-dark);
}

/* Empty / New Session Welcome Card */
.conv-empty-card {
  margin: auto;
  max-width: 380px;
  padding: 24px 20px;
  border-radius: 12px;
  background: rgba(36, 24, 17, 0.72);
  border: 1px solid var(--brass-rule-faint);
  text-align: center;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
}
.conv-empty-card__title {
  font-family: var(--font-display);
  font-size: 17px;
  color: var(--paper-sheet);
  margin: 0;
}
.conv-empty-card__sub {
  font-size: 12.5px;
  line-height: 1.5;
  color: var(--cream-muted-dark);
  margin: 0;
}

/* Inline Rename Input */
.rename-inline-input {
  font-family: var(--font-display);
  font-size: 15px;
  font-weight: 600;
  color: var(--paper-sheet);
  background: var(--walnut-void);
  border: 1px solid var(--brass-bright);
  border-radius: 6px;
  padding: 3px 8px;
  min-width: 180px;
  max-width: 320px;
  outline: none;
}

/* Always-On Native Harness Composer Dock */
.composer-dock {
  padding: 11px 14px;
  border-top: 1px solid var(--brass-rule-faint);
  background: #1B120D;
  flex-shrink: 0;
}
.composer-card {
  border-radius: 10px;
  background: var(--walnut-void);
  border: 1px solid rgba(196, 154, 69, 0.36);
  padding: 9px 11px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  transition: border-color 0.14s ease;
}
.composer-card:focus-within {
  border-color: var(--brass-bright);
  box-shadow: 0 0 0 1px rgba(223, 186, 107, 0.25);
}
.composer-ta {
  width: 100%;
  min-height: 40px;
  max-height: 140px;
  resize: none;
  border: none;
  outline: none;
  background: transparent;
  color: var(--paper-sheet);
  font-family: var(--font-ui);
  font-size: 13px;
  line-height: 1.46;
}
.composer-ta::placeholder {
  color: var(--cream-faint-dark);
}
.composer-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}
.composer-left-controls {
  display: inline-flex;
  align-items: center;
  gap: 10px;
  min-width: 0;
}

/* ==========================================================================
   Model & Thinking-Effort Submenu Picker
   ========================================================================== */
.model-picker {
  position: relative;
  display: inline-flex;
}
.model-picker-btn {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  padding: 4px 9px 4px 8px;
  border-radius: 7px;
  background: var(--walnut-bench);
  border: 1px solid var(--brass-rule);
  color: var(--paper-sheet);
  font-family: var(--font-ui);
  font-size: 11.5px;
  font-weight: 600;
  cursor: pointer;
  transition: border-color 0.12s ease, background 0.12s ease;
}
.model-picker-btn:hover,
.model-picker.open .model-picker-btn {
  border-color: var(--brass-bright);
  background: var(--walnut-panel);
}
.mp-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  flex-shrink: 0;
  background: var(--brass-bright);
}
.mp-dot--gemini { background: #60A5FA; box-shadow: 0 0 5px rgba(96, 165, 250, 0.55); }
.mp-dot--orchestrator { background: var(--brass-bright); box-shadow: 0 0 5px rgba(223, 186, 107, 0.6); }
.mp-dot--claude { background: #E07A5F; box-shadow: 0 0 5px rgba(224, 122, 95, 0.55); }

.mp-btn-family {
  white-space: nowrap;
}
.mp-btn-effort {
  font-family: var(--font-stamp);
  font-size: 10px;
  padding: 1px 6px;
  border-radius: 4px;
  background: rgba(223, 186, 107, 0.15);
  border: 1px solid rgba(223, 186, 107, 0.38);
  color: var(--brass-bright);
  white-space: nowrap;
}
.mp-caret {
  font-size: 9px;
  color: var(--cream-faint-dark);
  margin-left: 1px;
  transition: transform 0.14s ease;
}
.model-picker.open .mp-caret {
  transform: rotate(180deg);
  color: var(--brass-bright);
}

.model-menu {
  position: absolute;
  bottom: calc(100% + 8px);
  left: 0;
  z-index: 80;
  width: 238px;
  padding: 6px;
  border-radius: 10px;
  background: linear-gradient(180deg, #271A12 0%, #1C130D 100%);
  border: 1px solid var(--brass-leaf);
  box-shadow: 0 12px 32px rgba(0, 0, 0, 0.65), inset 0 1px 0 rgba(255, 235, 190, 0.08);
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.model-menu__hdr {
  padding: 4px 8px 6px;
  border-bottom: 1px solid var(--brass-rule-faint);
  margin-bottom: 3px;
  font-family: var(--font-stamp);
  font-size: 10px;
  text-transform: uppercase;
  letter-spacing: 0.11em;
  color: var(--cream-faint-dark);
  display: flex;
  align-items: center;
  justify-content: space-between;
}

.m-fam-row {
  position: relative;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 7px 9px;
  border-radius: 7px;
  cursor: pointer;
  user-select: none;
  transition: background 0.1s ease;
}
.m-fam-row:hover,
.m-fam-row.submenu-open {
  background: rgba(255, 238, 205, 0.08);
}
.m-fam-row.active {
  background: rgba(223, 186, 107, 0.13);
  border: 1px solid rgba(223, 186, 107, 0.34);
  padding: 6px 8px;
}
.m-fam-row__left {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}
.m-fam-row__name {
  font-size: 12px;
  font-weight: 600;
  color: var(--paper-sheet);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.m-fam-tag {
  font-family: var(--font-stamp);
  font-size: 9px;
  text-transform: uppercase;
  letter-spacing: 0.08em;
  padding: 1px 5px;
  border-radius: 3px;
  background: var(--oxblood-deep);
  border: 1px solid rgba(223, 186, 107, 0.4);
  color: var(--brass-bright);
  flex-shrink: 0;
}
.m-fam-row__right {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex-shrink: 0;
}
.m-fam-cur-effort {
  font-family: var(--font-stamp);
  font-size: 10px;
  color: var(--brass-bright);
}
.m-fam-arrow {
  font-size: 11px;
  color: var(--cream-faint-dark);
}
.m-fam-row:hover .m-fam-arrow,
.m-fam-row.submenu-open .m-fam-arrow {
  color: var(--brass-bright);
}

/* Slide-out Effort / Planner Submenu */
.m-effort-submenu {
  display: none;
  position: absolute;
  left: calc(100% + 7px);
  top: -6px;
  z-index: 90;
  width: 188px;
  padding: 6px;
  border-radius: 10px;
  background: linear-gradient(180deg, #2A1C13 0%, #1D130D 100%);
  border: 1px solid var(--brass-bright);
  box-shadow: 0 12px 28px rgba(0, 0, 0, 0.7), inset 0 1px 0 rgba(255, 235, 190, 0.1);
  flex-direction: column;
  gap: 2px;
}
/* Invisible hover bridge across the 7px gap so diagonal mouse moves never close submenu */
.m-effort-submenu::before {
  content: "";
  position: absolute;
  top: -8px;
  bottom: -8px;
  left: -11px;
  width: 12px;
}
.m-fam-row.submenu-open > .m-effort-submenu {
  display: flex;
}
.m-effort-submenu__hdr {
  padding: 3px 8px 5px;
  border-bottom: 1px solid var(--brass-rule-faint);
  margin-bottom: 2px;
  font-family: var(--font-stamp);
  font-size: 9.5px;
  text-transform: uppercase;
  letter-spacing: 0.11em;
  color: var(--brass-bright);
}
.m-effort-submenu__desc {
  padding: 2px 8px 5px;
  font-size: 10.5px;
  line-height: 1.35;
  color: var(--cream-faint-dark);
  border-bottom: 1px solid rgba(196, 154, 69, 0.13);
  margin-bottom: 3px;
}
.m-effort-opt {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  width: 100%;
  padding: 6px 9px;
  border-radius: 6px;
  border: 1px solid transparent;
  background: transparent;
  color: var(--paper-sheet);
  font-family: var(--font-ui);
  font-size: 12px;
  font-weight: 500;
  text-align: left;
  cursor: pointer;
  transition: background 0.1s ease, border-color 0.1s ease;
}
.m-effort-opt:hover {
  background: rgba(255, 238, 205, 0.1);
}
.m-effort-opt.selected {
  background: rgba(223, 186, 107, 0.16);
  border-color: rgba(223, 186, 107, 0.44);
  color: var(--brass-bright);
  font-weight: 700;
}
.m-effort-check {
  font-size: 11px;
  color: var(--brass-bright);
}

.brass-cta-btn:disabled,
.pill-action-btn:disabled {
  opacity: 0.55;
  cursor: wait;
}

@media (max-width: 960px) {
  .remainder-50-50 { grid-template-columns: 1fr; grid-template-rows: 1fr 1fr; }
  .conv-half { border-right: none; border-bottom: 1px solid var(--brass-rule); }
}
  </style>
</head>
<body>
  <div id="app-shell" class="app-shell">
    <header class="topbar">
      <div class="topbar__left">
        <button id="btn-toggle-rail" type="button" class="icon-btn" title="Toggle sidebar" aria-label="Toggle sidebar">
          <svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round">
            <rect x="3" y="4" width="18" height="16" rx="2.5" /><line x1="9" y1="4" x2="9" y2="20" />
          </svg>
        </button>
        <div class="brand-lockup">
          <img src="__LOGO_B64__" alt="AmpTailor Crest" class="brand-lockup__logo" width="34" height="34" />
          <div class="brand-lockup__text">
            <div class="brand-lockup__title-row">
              <span class="brand-lockup__title">AmpTailor</span>
              <span class="brand-lockup__edition">Studio</span>
            </div>
            <span class="brand-lockup__motto">Instrument &bull; Circuit &bull; Ear</span>
          </div>
        </div>
      </div>

      <div class="topbar__right">
        <div id="topbar-guitar-slot" class="topbar-guitar-slot"></div>
        <button id="btn-header-bench" type="button" class="pill-action-btn" title="Toggle Guitar Workbench">
          Workbench
        </button>
        <div id="running-pill" class="running-pill hidden">
          <span class="filament-dot filament-dot--pulse"></span>
          <span id="running-pill-text">Working…</span>
        </div>
      </div>
    </header>

    <div class="workspace-body">
      <aside id="history-rail" class="history-rail" aria-label="Conversations">
        <div class="rail-actions">
          <button id="btn-new-conv" type="button" class="brass-cta-btn">
            <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round">
              <line x1="12" y1="5" x2="12" y2="19" /><line x1="5" y1="12" x2="19" y2="12" />
            </svg>
            <span id="new-btn-label">New Conversation</span>
          </button>

          <div class="rail-search-wrap">
            <svg class="rail-search-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
              <circle cx="11" cy="11" r="7" /><line x1="16.5" y1="16.5" x2="21" y2="21" />
            </svg>
            <input id="rail-search" type="search" class="rail-search" placeholder="Search…" autocomplete="off" />
          </div>

          <div class="rail-tabs rail-tabs--two" role="tablist">
            <button type="button" data-filter="active" class="rail-tab active">
              Active <span id="count-active" class="rail-tab__count">0</span>
            </button>
            <button type="button" data-filter="archived" class="rail-tab">
              Archived <span id="count-archived" class="rail-tab__count">0</span>
            </button>
          </div>
        </div>

        <div id="conv-list" class="conv-list" role="list"></div>
      </aside>

      <div class="remainder-50-50">
        <section class="conv-half" aria-label="Conversation">
          <header id="conv-bar" class="session-bar">
            <div class="session-bar__left">
              <span id="active-dot" class="filament-dot filament-dot--pinned"></span>
              <h2 id="active-title" class="session-bar__title">New Conversation</h2>
              <input id="rename-input" type="text" class="rename-inline-input hidden" maxlength="120" aria-label="Rename conversation" />
              <button id="btn-rename" type="button" class="ghost-icon-btn hidden" title="Rename conversation">&#9998;</button>
              <span id="focus-badge" class="focus-pill hidden"></span>
            </div>
            <div class="session-bar__right">
              <button id="btn-pin" type="button" class="ghost-icon-btn" title="Pin conversation">&#9734;</button>
              <button id="btn-archive" type="button" class="pill-action-btn">Archive</button>
            </div>
          </header>

          <div id="msgs-scroll" class="msgs-scroll">
            <div id="msgs-empty-slot" class="msgs-slot"></div>
            <div id="msgs-history" class="msgs-history"></div>
            <div id="pending-question-slot" class="msgs-slot"></div>
            <div id="msgs-activity-slot" class="msgs-slot"></div>
          </div>

          <form id="composer-dock" class="composer-dock">
            <div class="composer-card">
              <textarea id="composer-ta" class="composer-ta" rows="2" placeholder="Message AmpTailor…"></textarea>
              <div class="composer-row">
                <div class="composer-left-controls">
                  <div id="model-picker" class="model-picker">
                    <button id="model-picker-btn" type="button" class="model-picker-btn" aria-haspopup="true" aria-expanded="false" title="Choose model and thinking effort">
                      <span id="mp-btn-dot" class="mp-dot mp-dot--gemini"></span>
                      <span id="mp-btn-family" class="mp-btn-family">Gemini 4 Neon</span>
                      <span id="mp-btn-effort" class="mp-btn-effort">High</span>
                      <span class="mp-caret">&#9652;</span>
                    </button>
                    <div id="model-menu" class="model-menu hidden" role="menu" aria-label="Model and effort selector"></div>
                  </div>
                </div>
                <button id="btn-send" type="submit" class="pill-action-btn pill-action-btn--gold">Send &#8594;</button>
              </div>
            </div>
          </form>
        </section>

        <section class="stage-column" aria-label="Studio Workspace">
          <div class="stage-pane">
            <div id="stage-frame" class="stage-frame">
              <span class="stage-corner stage-corner--tl" aria-hidden="true">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.4"><path d="M1.5 22.5V1.5H22.5" /><path d="M5.5 16.5V5.5H16.5" /><circle cx="5.5" cy="5.5" r="1.6" fill="currentColor" /></svg>
              </span>
              <span class="stage-corner stage-corner--tr" aria-hidden="true">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.4"><path d="M1.5 22.5V1.5H22.5" /><path d="M5.5 16.5V5.5H16.5" /><circle cx="5.5" cy="5.5" r="1.6" fill="currentColor" /></svg>
              </span>
              <span class="stage-corner stage-corner--bl" aria-hidden="true">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.4"><path d="M1.5 22.5V1.5H22.5" /><path d="M5.5 16.5V5.5H16.5" /><circle cx="5.5" cy="5.5" r="1.6" fill="currentColor" /></svg>
              </span>
              <span class="stage-corner stage-corner--br" aria-hidden="true">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.4"><path d="M1.5 22.5V1.5H22.5" /><path d="M5.5 16.5V5.5H16.5" /><circle cx="5.5" cy="5.5" r="1.6" fill="currentColor" /></svg>
              </span>

              <div id="stage-plaque" class="stage-plaque">
                <img src="__LOGO_B64__" alt="AmpTailor" width="68" height="68" class="stage-plaque__crest" />
                <h2 id="stage-title" class="stage-plaque__title hidden"></h2>

                <div class="stage-launch-card">
                  <span class="stage-launch-card__eyebrow">Universal 1 M&Omega; DI</span>
                  <h3 class="stage-launch-card__title">Guided Guitar Bench Check</h3>
                  <p class="stage-launch-card__desc">
                    Measure neck sustain, dead spots, switch &amp; pot health, hum shielding, string gauge, nut return, and 12th-fret intonation from any 1 M&Omega; guitar input.
                  </p>
                  <button id="btn-launch-bench" type="button" class="brass-cta-btn">
                    <span>Open Guitar Bench Check &rarr;</span>
                  </button>
                </div>
              </div>

              <div id="bench-stage-root" class="bench-root hidden"></div>
            </div>
          </div>
        </section>
      </div>
    </div>

    <div id="toast" class="toast hidden" role="status"></div>
  </div>

  <script type="module">
__SDK_INLINE__
__BENCH_JS__

    const DEFAULT_FALLBACK_FAMILIES = [
      {
        id: 'gemini-4-neon',
        label: 'Gemini 4 Neon',
        provider: 'gemini',
        tagTitle: 'New',
        description: 'For most deep reasoning and complex problems',
        submenuLabel: 'Thinking Effort',
        defaultModelId: 'gemini-4-neon-high',
        efforts: [
          { modelId: 'gemini-4-neon-low', effortKey: 'low', label: 'Low', shortLabel: 'Low', fullLabel: 'Gemini 4 Neon (Low)' },
          { modelId: 'gemini-4-neon-medium', effortKey: 'medium', label: 'Medium', shortLabel: 'Medium', fullLabel: 'Gemini 4 Neon (Medium)' },
          { modelId: 'gemini-4-neon-high', effortKey: 'high', label: 'High', shortLabel: 'High', fullLabel: 'Gemini 4 Neon (High)' },
          { modelId: 'gemini-4-neon-xhigh', effortKey: 'xhigh', label: 'Extra High', shortLabel: 'Extra', fullLabel: 'Gemini 4 Neon (XHigh)' },
        ],
      },
      {
        id: 'gemini-4-carbon',
        label: 'Gemini 4 Carbon',
        provider: 'gemini',
        tagTitle: '',
        description: 'For your hardest, long-horizon tasks',
        submenuLabel: 'Thinking Effort',
        defaultModelId: 'gemini-4-carbon-high',
        efforts: [
          { modelId: 'gemini-4-carbon-low', effortKey: 'low', label: 'Low', shortLabel: 'Low', fullLabel: 'Gemini 4 Carbon (Low)' },
          { modelId: 'gemini-4-carbon-medium', effortKey: 'medium', label: 'Medium', shortLabel: 'Medium', fullLabel: 'Gemini 4 Carbon (Medium)' },
          { modelId: 'gemini-4-carbon-high', effortKey: 'high', label: 'High', shortLabel: 'High', fullLabel: 'Gemini 4 Carbon (High)' },
        ],
      },
      {
        id: 'gemini-4-hydrogen',
        label: 'Gemini 4 Hydrogen',
        provider: 'gemini',
        tagTitle: '',
        description: 'For speed and efficiency in execution tasks',
        submenuLabel: 'Thinking Effort',
        defaultModelId: 'gemini-4-hydrogen-high',
        efforts: [
          { modelId: 'gemini-4-hydrogen-low', effortKey: 'low', label: 'Low', shortLabel: 'Low', fullLabel: 'Gemini 4 Hydrogen (Low)' },
          { modelId: 'gemini-4-hydrogen-medium', effortKey: 'medium', label: 'Medium', shortLabel: 'Medium', fullLabel: 'Gemini 4 Hydrogen (Medium)' },
          { modelId: 'gemini-4-hydrogen-high', effortKey: 'high', label: 'High', shortLabel: 'High', fullLabel: 'Gemini 4 Hydrogen (High)' },
          { modelId: 'gemini-4-hydrogen-xhigh', effortKey: 'xhigh', label: 'Extra High', shortLabel: 'Extra', fullLabel: 'Gemini 4 Hydrogen (XHigh)' },
        ],
      },
      {
        id: 'orchestrator',
        label: 'Orchestrator',
        provider: 'orchestrator',
        tagTitle: 'New',
        description: 'Pairs a planner model with a faster executor model',
        submenuLabel: 'Planner Model',
        defaultModelId: 'gemini-pro-orchestrator-neon',
        efforts: [
          { modelId: 'gemini-pro-orchestrator-neon', effortKey: 'neon', label: 'Neon', shortLabel: 'Neon', fullLabel: 'Orchestrator (Neon)' },
          { modelId: 'gemini-pro-orchestrator', effortKey: 'carbon', label: 'Carbon', shortLabel: 'Carbon', fullLabel: 'Orchestrator (Carbon)' },
        ],
      },
    ];

    const $ = (id) => document.getElementById(id);
    const state = {
      connected: false,
      creating: false,
      sending: false,
      renaming: false,
      pickerOpen: false,
      openSubmenuFamilyId: '',
      model: 'gemini-4-neon-high',
      defaultModelId: 'gemini-4-neon-high',
      modelFamilies: DEFAULT_FALLBACK_FAMILIES,
      modelByConv: {},
      userOverrodeModelForConv: {},
      tab: 'active',
      search: '',
      conversations: [],
      activeId: null,
      activeConv: null,
      messages: [],
      focus: '',
      steps: [],
      activeTools: [],
      pendingQuestion: null,
      knownAskKey: 'none:0',
      waitingForAnswerCount: 0,
      questionDraft: {},
      submittingQuestionKey: '',
      lastHistoryHtml: '',
      lastActivityHtml: '',
      lastRailHtml: '',
      knownMtimeMs: 0,
    };

    function esc(s) {
      return String(s ?? '')
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;');
    }

    function fmtInline(raw) {
      let s = esc(raw);
      const codes = [];
      s = s.replace(/`([^`\n]+)`/g, (_, c) => `\x00C${codes.push(`<code>${c}</code>`) - 1}\x00`);
      s = s.replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, (_, lbl) => `<code>${lbl}</code>`);
      s = s.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
      s = s.replace(/\x00C(\d+)\x00/g, (_, i) => codes[Number(i)] || '');
      return s;
    }

    function renderMd(md) {
      if (!md) return '';
      const lines = String(md).replace(/\r\n/g, '\n').split('\n');
      const out = [];
      let inCode = false, buf = [], list = '';
      const closeL = () => { if (list) { out.push(`</${list}>`); list = ''; } };
      for (const l of lines) {
        if (l.trim().startsWith('```')) {
          closeL();
          if (!inCode) { inCode = true; buf = []; }
          else { out.push(`<pre><code>${esc(buf.join('\n'))}</code></pre>`); inCode = false; }
          continue;
        }
        if (inCode) { buf.push(l); continue; }
        const t = l.trim();
        if (!t) { closeL(); continue; }
        const hm = /^(#{1,3})\s+(.+)$/.exec(t);
        if (hm) { closeL(); out.push(`<h${hm[1].length}>${fmtInline(hm[2])}</h${hm[1].length}>`); continue; }
        const ul = /^[-*]\s+(.+)$/.exec(t);
        if (ul) { if (list !== 'ul') { closeL(); list = 'ul'; out.push('<ul>'); } out.push(`<li>${fmtInline(ul[1])}</li>`); continue; }
        const ol = /^\d+\.\s+(.+)$/.exec(t);
        if (ol) { if (list !== 'ol') { closeL(); list = 'ol'; out.push('<ol>'); } out.push(`<li>${fmtInline(ol[1])}</li>`); continue; }
        closeL();
        out.push(`<p>${fmtInline(t)}</p>`);
      }
      if (inCode) out.push(`<pre><code>${esc(buf.join('\n'))}</code></pre>`);
      closeL();
      return out.join('');
    }

    function relTime(iso) {
      if (!iso) return 'now';
      const t = Date.parse(iso);
      if (Number.isNaN(t)) return '';
      const s = Math.max(0, Math.floor((Date.now() - t) / 1000));
      if (s < 45) return 'now';
      if (s < 3600) return `${Math.floor(s / 60)}m`;
      if (s < 86400) return `${Math.floor(s / 3600)}h`;
      return new Date(t).toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
    }

    let toastT = 0;
    function toast(msg) {
      const el = $('toast');
      el.textContent = msg;
      el.classList.remove('hidden');
      clearTimeout(toastT);
      toastT = setTimeout(() => el.classList.add('hidden'), 3200);
    }

    // -----------------------------------------------------------------------
    // Model & Effort Catalog Lookup + Submenu Picker Logic
    // -----------------------------------------------------------------------

    function resolveModelEntry(modelId) {
      for (const fam of state.modelFamilies) {
        for (const eff of fam.efforts || []) {
          if (eff.modelId === modelId) {
            return { family: fam, effort: eff };
          }
        }
      }
      return null;
    }

    function formatModelShort(modelId) {
      if (!modelId) return '';
      const hit = resolveModelEntry(modelId);
      if (hit) {
        return hit.effort.shortLabel
          ? `${hit.family.label} (${hit.effort.shortLabel})`
          : hit.family.label;
      }
      return modelId;
    }

    function applyModelsCatalog(cat) {
      if (!cat || !Array.isArray(cat.families) || cat.families.length === 0) return;
      state.modelFamilies = cat.families;
      if (cat.defaultModelId) {
        state.defaultModelId = cat.defaultModelId;
      }
      if (!resolveModelEntry(state.model)) {
        state.model = state.defaultModelId || cat.families[0].defaultModelId;
      }
      renderModelPickerButton();
      if (state.pickerOpen) renderModelMenu();
    }

    function selectModelId(modelId, { announce = true } = {}) {
      if (!modelId) return;
      state.model = modelId;
      if (state.activeId) {
        state.modelByConv[state.activeId] = modelId;
        if (announce) {
          state.userOverrodeModelForConv[state.activeId] = true;
        }
      }
      renderModelPickerButton();
      if (state.pickerOpen) {
        closeModelMenu();
      }
      if (announce) {
        const hit = resolveModelEntry(modelId);
        const label = hit
          ? (hit.effort.label && hit.family.efforts.length > 1
              ? `${hit.family.label} • ${hit.effort.label}`
              : hit.family.label)
          : modelId;
        toast(`Model: ${label}`);
      }
    }

    function renderModelPickerButton() {
      const hit = resolveModelEntry(state.model) || resolveModelEntry(state.defaultModelId);
      const famLabel = hit ? hit.family.label : 'Gemini 4 Neon';
      const effShort = hit ? (hit.effort.shortLabel || '') : 'High';
      const provider = hit ? (hit.family.provider || 'gemini') : 'gemini';

      $('mp-btn-dot').className = `mp-dot mp-dot--${provider}`;
      $('mp-btn-family').textContent = famLabel;
      const effEl = $('mp-btn-effort');
      if (effShort) {
        effEl.textContent = effShort;
        effEl.classList.remove('hidden');
      } else {
        effEl.classList.add('hidden');
      }
    }

    function openModelMenu() {
      state.pickerOpen = true;
      const curHit = resolveModelEntry(state.model);
      state.openSubmenuFamilyId = curHit ? curHit.family.id : (state.modelFamilies[0]?.id || '');
      $('model-picker').classList.add('open');
      $('model-picker-btn').setAttribute('aria-expanded', 'true');
      $('model-menu').classList.remove('hidden');
      renderModelMenu();
    }

    function closeModelMenu() {
      if (!state.pickerOpen) return;
      state.pickerOpen = false;
      $('model-picker').classList.remove('open');
      $('model-picker-btn').setAttribute('aria-expanded', 'false');
      $('model-menu').classList.add('hidden');
    }

    function clampSubmenuPosition(rowEl) {
      const sub = rowEl?.querySelector('.m-effort-submenu');
      if (!sub) return;
      sub.style.top = '-6px';
      sub.style.bottom = 'auto';
      sub.style.left = 'calc(100% + 7px)';
      sub.style.right = 'auto';
      const rect = sub.getBoundingClientRect();
      const maxBottom = window.innerHeight - 12;
      if (rect.bottom > maxBottom) {
        const shiftUp = rect.bottom - maxBottom;
        sub.style.top = `${-6 - shiftUp}px`;
      }
      if (rect.right > window.innerWidth - 10) {
        sub.style.left = 'auto';
        sub.style.right = 'calc(100% + 7px)';
      }
    }

    function setOpenSubmenu(famId) {
      state.openSubmenuFamilyId = famId;
      const menu = $('model-menu');
      menu.querySelectorAll('.m-fam-row').forEach((row) => {
        const match = row.getAttribute('data-fam-id') === famId;
        row.classList.toggle('submenu-open', match);
        if (match) clampSubmenuPosition(row);
      });
    }

    function renderModelMenu() {
      const menu = $('model-menu');
      const curHit = resolveModelEntry(state.model);
      const activeFamId = curHit ? curHit.family.id : '';

      const rowsHtml = state.modelFamilies.map((fam) => {
        const isFamActive = fam.id === activeFamId;
        const isSubOpen = fam.id === state.openSubmenuFamilyId;
        const hasSubmenu = Array.isArray(fam.efforts) && fam.efforts.length > 1;
        const activeEff = isFamActive && curHit ? curHit.effort : null;

        const submenuHtml = hasSubmenu
          ? `
            <div class="m-effort-submenu" role="menu" aria-label="${esc(fam.label)} ${esc(fam.submenuLabel || 'Effort')}">
              <div class="m-effort-submenu__hdr">${esc(fam.submenuLabel || 'Thinking Effort')}</div>
              ${fam.description ? `<div class="m-effort-submenu__desc">${esc(fam.description)}</div>` : ''}
              ${fam.efforts.map((eff) => {
                const isSel = eff.modelId === state.model;
                return `
                  <button type="button" class="m-effort-opt ${isSel ? 'selected' : ''}" data-select-model="${esc(eff.modelId)}">
                    <span>${esc(eff.label)}</span>
                    <span class="m-effort-check">${isSel ? '&#10003;' : ''}</span>
                  </button>
                `;
              }).join('')}
            </div>
          `
          : '';

        return `
          <div class="m-fam-row ${isFamActive ? 'active' : ''} ${isSubOpen && hasSubmenu ? 'submenu-open' : ''}" data-fam-id="${esc(fam.id)}" role="menuitem" tabindex="0">
            <div class="m-fam-row__left">
              <span class="mp-dot mp-dot--${esc(fam.provider || 'gemini')}"></span>
              <span class="m-fam-row__name">${esc(fam.label)}</span>
              ${fam.tagTitle ? `<span class="m-fam-tag">${esc(fam.tagTitle)}</span>` : ''}
            </div>
            <div class="m-fam-row__right">
              ${activeEff && activeEff.shortLabel ? `<span class="m-fam-cur-effort">${esc(activeEff.shortLabel)}</span>` : ''}
              ${hasSubmenu ? `<span class="m-fam-arrow">&#9656;</span>` : ''}
            </div>
            ${submenuHtml}
          </div>
        `;
      }).join('');

      menu.innerHTML = `
        <div class="model-menu__hdr">
          <span>Select Model</span>
          <span>Effort &#9656;</span>
        </div>
        ${rowsHtml}
      `;

      menu.querySelectorAll('.m-fam-row').forEach((row) => {
        const famId = row.getAttribute('data-fam-id');
        const fam = state.modelFamilies.find((f) => f.id === famId);
        if (!fam) return;

        row.addEventListener('mouseenter', () => {
          setOpenSubmenu(famId);
        });

        row.addEventListener('click', (e) => {
          const effBtn = e.target.closest('[data-select-model]');
          if (effBtn) {
            e.stopPropagation();
            selectModelId(effBtn.getAttribute('data-select-model'));
            return;
          }
          // Clicking a single-option family selects it immediately;
          // clicking a multi-effort family opens its submenu if closed, or selects its active/default effort if already open.
          if (!fam.efforts || fam.efforts.length <= 1) {
            selectModelId(fam.defaultModelId || fam.efforts?.[0]?.modelId);
          } else if (state.openSubmenuFamilyId !== famId) {
            setOpenSubmenu(famId);
          } else {
            const curInFam = fam.efforts.find((x) => x.modelId === state.model);
            selectModelId(curInFam ? curInFam.modelId : fam.defaultModelId);
          }
        });
      });

      const initiallyOpen = menu.querySelector('.m-fam-row.submenu-open');
      if (initiallyOpen) clampSubmenuPosition(initiallyOpen);
    }

    $('model-picker-btn').addEventListener('click', (e) => {
      e.stopPropagation();
      if (state.pickerOpen) closeModelMenu();
      else openModelMenu();
    });

    document.addEventListener('click', (e) => {
      if (state.pickerOpen && !e.target.closest('#model-picker')) {
        closeModelMenu();
      }
    });

    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape' && state.pickerOpen) {
        e.preventDefault();
        closeModelMenu();
      }
    });

    // -----------------------------------------------------------------------
    // MCP App Connection & AmpTailor-Only Session State
    // -----------------------------------------------------------------------

    let benchStage = null;
    const app = new McpAppClass({ name: 'AmpTailor', version: '0.3.0' }, {});

    async function refreshModels() {
      if (!state.connected) return;
      try {
        const res = await app.callServerTool({ name: 'list_models', arguments: {} });
        if (res?.structuredContent?.ok) {
          applyModelsCatalog(res.structuredContent);
        }
      } catch (e) {
        console.error('list_models error:', e);
      }
    }

    function syncModelForConversation(convId, transcriptLastModel) {
      if (!convId) return;
      if (state.userOverrodeModelForConv[convId] && state.modelByConv[convId]) {
        state.model = state.modelByConv[convId];
      } else if (transcriptLastModel && resolveModelEntry(transcriptLastModel)) {
        state.modelByConv[convId] = transcriptLastModel;
        state.model = transcriptLastModel;
      } else if (state.modelByConv[convId]) {
        state.model = state.modelByConv[convId];
      } else {
        state.model = state.defaultModelId || state.model;
      }
      renderModelPickerButton();
    }

    function applyInitial(sc) {
      if (!sc || typeof sc !== 'object') return;
      if (sc.ok === false && sc.error) {
        toast(sc.error);
      }
      if (sc.modelsCatalog) {
        applyModelsCatalog(sc.modelsCatalog);
      }
      state.conversations = sc.conversations || [];
      state.waitingForAnswerCount = sc.waitingForAnswerCount || 0;
      $('count-active').textContent = String(sc.ampTailorActiveCount ?? 0);
      $('count-archived').textContent = String(sc.ampTailorArchivedCount ?? 0);
      updateRunningBadge(sc.runningCount || 0, state.waitingForAnswerCount);

      if (sc.active && sc.active.ok !== false && sc.active.conversation) {
        state.activeId = sc.active.conversation.id;
        state.activeConv = sc.active.conversation;
        state.messages = sc.active.messages || [];
        state.focus = sc.active.focus || '';
        state.steps = sc.active.steps || [];
        state.activeTools = sc.active.activeTools || [];
        state.pendingQuestion = sc.active.pendingQuestion || null;
        state.knownAskKey = sc.active.askStateKey || 'none:0';
        state.knownMtimeMs = sc.active.mtimeMs || 0;
        syncModelForConversation(state.activeId, sc.active.lastModel);
        if (benchStage && typeof benchStage.syncForConversation === 'function') {
          benchStage.syncForConversation(state.activeConv);
        }
      } else if (state.conversations.length > 0) {
        if (!state.activeId || !state.conversations.some((c) => c.id === state.activeId)) {
          state.activeId = state.conversations[0].id;
          state.activeConv = state.conversations[0];
          state.messages = [];
          state.focus = '';
          state.steps = [];
          state.activeTools = [];
          state.pendingQuestion = null;
          state.knownAskKey = 'none:0';
          state.knownMtimeMs = 0;
        }
      } else {
        state.activeId = null;
        state.activeConv = null;
        state.messages = [];
        state.focus = '';
        state.steps = [];
        state.activeTools = [];
        state.pendingQuestion = null;
        state.knownAskKey = 'none:0';
        state.knownMtimeMs = 0;
      }
      renderAll(true);
    }

    function updateRunningBadge(n, waitingCount = 0) {
      const p = $('running-pill');
      const activeWaiting = Boolean(state.pendingQuestion || state.activeConv?.waitingForAnswer);
      if (n > 0 || activeWaiting) {
        p.classList.remove('hidden');
        if ((n <= 1 && activeWaiting) || (n === 1 && waitingCount === 1)) {
          $('running-pill-text').textContent = 'Waiting for your answer…';
        } else {
          $('running-pill-text').textContent = n <= 1 ? 'Working…' : `${n} conversations working…`;
        }
      } else {
        p.classList.add('hidden');
      }
    }

    async function refreshList() {
      if (!state.connected) return;
      try {
        const res = await app.callServerTool({
          name: 'list_sessions',
          arguments: {
            includeArchived: state.tab === 'archived',
          },
        });
        const sc = res?.structuredContent;
        if (!sc?.ok) return;
        state.conversations = sc.conversations || [];
        state.waitingForAnswerCount = sc.waitingForAnswerCount || 0;
        $('count-active').textContent = String(sc.ampTailorActiveCount ?? 0);
        $('count-archived').textContent = String(sc.ampTailorArchivedCount ?? 0);
        updateRunningBadge(sc.runningCount || 0, state.waitingForAnswerCount);
        if (state.activeId) {
          const updatedActive = state.conversations.find((c) => c.id === state.activeId);
          if (updatedActive && state.activeConv && !state.renaming) {
            state.activeConv = { ...state.activeConv, ...updatedActive };
            renderConvHeader();
          }
        }
        renderRail();
      } catch (e) {
        console.error('list_sessions error:', e);
      }
    }

    function getQuestionKey(pq) {
      if (!pq || !pq.trajectoryId || typeof pq.stepIndex !== 'number') return '';
      return `${pq.trajectoryId}:${pq.stepIndex}`;
    }

    async function loadSession(convId, force = false) {
      if (!convId || !state.connected) return;
      const switching = state.activeId !== convId;
      state.activeId = convId;
      const cached = state.conversations.find((c) => c.id === convId);
      if (cached) state.activeConv = cached;
      if (switching) {
        cancelInlineRename();
        state.pendingQuestion = null;
        state.knownAskKey = 'none:0';
        state.submittingQuestionKey = '';
        if (state.modelByConv[convId]) {
          state.model = state.modelByConv[convId];
          renderModelPickerButton();
        }
        renderRail();
        renderConvHeader();
      }
      try {
        const res = await app.callServerTool({
          name: 'get_session',
          arguments: {
            conversationId: convId,
            knownMtimeMs: force ? 0 : state.knownMtimeMs,
            knownRunState: force ? '' : (state.activeConv?.runState || ''),
            knownAskKey: force ? 'none:0' : state.knownAskKey,
          },
        });
        const sc = res?.structuredContent;
        if (state.activeId !== convId) return;
        if (!sc?.ok) {
          if (sc?.notAmpTailor) {
            state.activeId = null;
            state.activeConv = null;
            state.messages = [];
            state.focus = '';
            state.steps = [];
            state.activeTools = [];
            state.pendingQuestion = null;
            state.knownAskKey = 'none:0';
            state.knownMtimeMs = 0;
            renderAll(false);
          }
          return;
        }
        if (typeof sc.askStateKey === 'string') {
          state.knownAskKey = sc.askStateKey;
        }
        if (sc.unchanged) {
          const prevQKey = getQuestionKey(state.pendingQuestion);
          const nextQKey = getQuestionKey(sc.pendingQuestion);
          const prevState = state.activeConv?.runState || '';
          const prevWaiting = Boolean(state.activeConv?.waitingForAnswer);
          if (sc.conversation) {
            state.activeConv = sc.conversation;
          }
          if (sc.pendingQuestion !== undefined) {
            state.pendingQuestion = sc.pendingQuestion || null;
          }
          if (
            prevState !== (state.activeConv?.runState || '') ||
            prevWaiting !== Boolean(state.activeConv?.waitingForAnswer) ||
            prevQKey !== nextQKey
          ) {
            renderConvHeader();
            renderRail();
            renderMessages(prevQKey !== nextQKey);
          }
          return;
        }
        const prevCount = state.messages.length;
        const prevRunState = state.activeConv?.runState || '';
        const prevQKey = getQuestionKey(state.pendingQuestion);
        state.activeConv = sc.conversation;
        state.pendingQuestion = sc.pendingQuestion || null;
        const nextQKey = getQuestionKey(state.pendingQuestion);
        if (state.pendingQuestion) {
          state.sending = false;
        }
        // Keep left-rail list entry in sync immediately with active waitingForAnswer state
        const railEntry = state.conversations.find((c) => c.id === convId);
        if (railEntry && sc.conversation) {
          railEntry.runState = sc.conversation.runState;
          railEntry.waitingForAnswer = Boolean(sc.conversation.waitingForAnswer);
        }
        const incoming = sc.messages || [];
        if (state.sending && incoming.length < prevCount) {
          // Wait one more poll tick for transcript flush
        } else {
          state.messages = incoming;
          if (incoming.length > 0 && state.activeConv?.runState !== 'RUN_STATE_RUNNING') {
            state.sending = false;
          }
        }
        state.focus = sc.focus || '';
        state.steps = sc.steps || [];
        state.activeTools = sc.activeTools || [];
        state.knownMtimeMs = sc.mtimeMs || 0;
        syncModelForConversation(convId, sc.lastModel);
        if (switching && benchStage && typeof benchStage.syncForConversation === 'function') {
          benchStage.syncForConversation(state.activeConv);
        }
        renderConvHeader();
        renderRail();
        updateRunningBadge(
          state.conversations.filter((c) => !c.archived && c.runState === 'RUN_STATE_RUNNING').length,
          state.conversations.filter((c) => !c.archived && c.waitingForAnswer).length
        );
        const shouldSnap =
          switching ||
          force ||
          prevQKey !== nextQKey ||
          state.messages.length !== prevCount ||
          prevRunState !== state.activeConv?.runState;
        renderMessages(shouldSnap);
      } catch (e) {
        console.error('get_session error:', e);
      }
    }

    async function patchSession(convId, patch, msg) {
      if (!state.connected || !convId) return;
      try {
        const res = await app.callServerTool({
          name: 'update_session',
          arguments: { conversationId: convId, ...patch },
        });
        const sc = res?.structuredContent;
        if (sc?.ok === false) {
          throw new Error(sc.error || 'Update rejected');
        }
        await refreshList();
        const movedOutOfTab =
          typeof patch.archived === 'boolean' &&
          ((state.tab === 'active' && patch.archived === true) ||
            (state.tab === 'archived' && patch.archived === false));
        if (state.activeId === convId) {
          if (movedOutOfTab) {
            if (state.conversations.length > 0) {
              await loadSession(state.conversations[0].id, true);
            } else {
              state.activeId = null;
              state.activeConv = null;
              state.messages = [];
              state.focus = '';
              state.steps = [];
              state.activeTools = [];
              state.pendingQuestion = null;
              state.knownAskKey = 'none:0';
              state.knownMtimeMs = 0;
              renderAll(false);
            }
          } else {
            await loadSession(convId, true);
          }
        }
        if (msg) toast(msg);
      } catch (e) {
        toast(`Update failed: ${e.message}`);
      }
    }

    // -----------------------------------------------------------------------
    // Inline Rename (Zero window.prompt)
    // -----------------------------------------------------------------------

    function startInlineRename(targetId = '') {
      const id = targetId || state.activeId;
      if (!id) return;
      if (id !== state.activeId) {
        loadSession(id, true).then(() => openRenameBox());
      } else {
        openRenameBox();
      }
    }

    function openRenameBox() {
      if (!state.activeConv) return;
      state.renaming = true;
      const inp = $('rename-input');
      inp.value = state.activeConv.title === 'New Conversation' ? '' : state.activeConv.title;
      inp.placeholder = 'Conversation title…';
      $('active-title').classList.add('hidden');
      $('btn-rename').classList.add('hidden');
      inp.classList.remove('hidden');
      inp.focus();
      inp.select();
    }

    function cancelInlineRename() {
      if (!state.renaming) return;
      state.renaming = false;
      $('rename-input').classList.add('hidden');
      $('active-title').classList.remove('hidden');
      $('btn-rename').classList.remove('hidden');
    }

    async function commitInlineRename() {
      if (!state.renaming) return;
      const nextTitle = $('rename-input').value.trim();
      const conv = state.activeConv;
      cancelInlineRename();
      if (!conv || !nextTitle || nextTitle === conv.title) return;
      conv.title = nextTitle;
      renderConvHeader();
      renderRail();
      await patchSession(conv.id, { title: nextTitle }, 'Renamed conversation');
    }

    $('rename-input').addEventListener('keydown', (e) => {
      if (e.key === 'Enter') {
        e.preventDefault();
        commitInlineRename();
      } else if (e.key === 'Escape') {
        e.preventDefault();
        cancelInlineRename();
      }
    });
    $('rename-input').addEventListener('blur', () => commitInlineRename());

    // -----------------------------------------------------------------------
    // 1-Click + New Conversation & Native Harness Send Message
    // -----------------------------------------------------------------------

    async function createNewConversation(initialMessage = '') {
      if (!state.connected || state.creating) return null;
      state.creating = true;
      const btn = $('btn-new-conv');
      const lbl = $('new-btn-label');
      btn.disabled = true;
      lbl.textContent = 'Starting…';
      try {
        if (state.tab === 'archived') {
          state.tab = 'active';
          document.querySelectorAll('.rail-tab').forEach((b) =>
            b.classList.toggle('active', b.getAttribute('data-filter') === 'active')
          );
        }
        const chosenModel = state.model || state.defaultModelId;
        const activeGuitarId = benchStage?.getState?.()?.activeGuitarId || '';
        const res = await app.callServerTool({
          name: 'create_session',
          arguments: {
            initialMessage,
            model: chosenModel,
            ...(activeGuitarId ? { sideData: { guitarId: activeGuitarId } } : {}),
          },
        });
        const sc = res?.structuredContent;
        if (!sc?.ok || !sc.conversation?.id) {
          throw new Error(sc?.error || 'Could not create conversation');
        }
        const newConv = sc.conversation;
        state.activeId = newConv.id;
        state.activeConv = newConv;
        state.modelByConv[newConv.id] = chosenModel;
        state.userOverrodeModelForConv[newConv.id] = true;
        state.messages = initialMessage
          ? [{ id: 'opt-0', role: 'user', text: initialMessage, createdAt: new Date().toISOString() }]
          : (sc.messages || []);
        state.focus = initialMessage ? 'Thinking…' : '';
        state.steps = [];
        state.activeTools = [];
        state.pendingQuestion = null;
        state.knownAskKey = 'none:0';
        state.knownMtimeMs = 0;
        if (initialMessage) {
          state.sending = true;
          state.activeConv.runState = 'RUN_STATE_RUNNING';
        }
        state.conversations = [newConv, ...state.conversations.filter((c) => c.id !== newConv.id)];
        renderAll(true);
        await refreshList();
        $('composer-ta').focus();
        return newConv;
      } catch (err) {
        toast(`Could not create conversation: ${err.message}`);
        return null;
      } finally {
        state.creating = false;
        btn.disabled = false;
        lbl.textContent = 'New Conversation';
      }
    }

    async function sendComposerMessage() {
      const ta = $('composer-ta');
      const txt = ta.value.trim();
      if (!txt) return;
      if (!state.connected) {
        toast('Connecting…');
        return;
      }

      ta.value = '';
      autoSizeTextarea();

      if (!state.activeId) {
        await createNewConversation(txt);
        return;
      }

      const targetId = state.activeId;
      const chosenModel = state.model || state.defaultModelId;
      state.modelByConv[targetId] = chosenModel;
      state.sending = true;
      state.messages = [
        ...state.messages,
        { id: `opt-${Date.now()}`, role: 'user', text: txt, createdAt: new Date().toISOString() },
      ];
      if (state.activeConv) {
        state.activeConv.runState = 'RUN_STATE_RUNNING';
        state.activeConv.waitingForAnswer = false;
      }
      state.pendingQuestion = null;
      state.focus = 'Thinking…';
      renderConvHeader();
      renderRail();
      renderMessages(true);
      ta.focus();

      try {
        const res = await app.callServerTool({
          name: 'send_message',
          arguments: {
            conversationId: targetId,
            message: txt,
            model: chosenModel,
          },
        });
        const sc = res?.structuredContent;
        if (sc?.ok === false) {
          throw new Error(sc.error || 'Failed to dispatch message');
        }
        setTimeout(() => {
          refreshList();
          if (state.activeId === targetId) loadSession(targetId, true);
        }, 550);
      } catch (err) {
        state.sending = false;
        if (state.activeConv) state.activeConv.runState = 'RUN_STATE_IDLE';
        renderConvHeader();
        renderMessages(false);
        toast(`Send failed: ${err.message}`);
      }
    }

    // -----------------------------------------------------------------------
    // Renderers
    // -----------------------------------------------------------------------

    function renderRail() {
      const box = $('conv-list');
      const q = state.search.trim().toLowerCase();
      const items = state.conversations.filter((c) =>
        !q || c.title.toLowerCase().includes(q) || (c.summary && c.summary.toLowerCase().includes(q))
      );

      if (items.length === 0) {
        const emptyHtml = state.tab === 'active'
          ? `<div class="rail-empty">No conversations yet.</div>`
          : `<div class="rail-empty">No archived conversations.</div>`;
        if (emptyHtml !== state.lastRailHtml) {
          box.innerHTML = emptyHtml;
          state.lastRailHtml = emptyHtml;
        }
        return;
      }

      const nextRailHtml = items.map((c) => {
        const active = c.id === state.activeId;
        const waiting = Boolean(c.waitingForAnswer || (active && state.pendingQuestion));
        const working = waiting || c.runState === 'RUN_STATE_RUNNING' || (active && state.sending);
        const dot = working ? 'filament-dot filament-dot--pulse' : (c.pinned ? 'filament-dot filament-dot--pinned' : 'filament-dot');
        const preview = waiting
          ? 'Waiting for your answer…'
          : working
            ? (active && state.focus ? state.focus : 'Working…')
            : (c.summary || 'No messages yet');
        return `
          <div class="conv-item ${active ? 'active' : ''}" data-id="${esc(c.id)}">
            <div class="conv-item__top">
              <div class="conv-item__title-wrap">
                <span class="${dot}"></span>
                <span class="conv-item__title">${c.pinned ? '&#9733; ' : ''}${esc(c.title)}</span>
              </div>
              <span class="conv-item__time">${esc(relTime(c.updateTime))}</span>
            </div>
            <div class="conv-item__preview ${waiting ? 'conv-item__preview--waiting' : ''}">${esc(preview)}</div>
            <div class="conv-item__actions">
              <button type="button" class="mini-act-btn" title="${c.pinned ? 'Unpin' : 'Pin'}" data-act="pin" data-id="${esc(c.id)}">${c.pinned ? '&#9733;' : '&#9734;'}</button>
              <button type="button" class="mini-act-btn" title="Rename" data-act="rename" data-id="${esc(c.id)}">&#9998;</button>
              <button type="button" class="mini-act-btn" title="${c.archived ? 'Restore' : 'Archive'}" data-act="archive" data-id="${esc(c.id)}">${c.archived ? '&#8617;' : '&#128451;'}</button>
            </div>
          </div>
        `;
      }).join('');

      if (nextRailHtml === state.lastRailHtml) return;
      state.lastRailHtml = nextRailHtml;
      box.innerHTML = nextRailHtml;

      box.querySelectorAll('.conv-item').forEach((row) => {
        row.addEventListener('click', (e) => {
          const b = e.target.closest('[data-act]');
          if (b) {
            e.stopPropagation();
            const id = b.getAttribute('data-id');
            const act = b.getAttribute('data-act');
            const c = state.conversations.find((x) => x.id === id);
            if (!c) return;
            if (act === 'pin') patchSession(id, { pinned: !c.pinned }, c.pinned ? 'Unpinned' : 'Pinned');
            else if (act === 'rename') startInlineRename(id);
            else if (act === 'archive') patchSession(id, { archived: !c.archived }, c.archived ? 'Restored' : 'Archived');
            return;
          }
          const nextId = row.getAttribute('data-id');
          if (nextId !== state.activeId) {
            state.knownMtimeMs = 0;
            state.sending = false;
            loadSession(nextId, true);
          }
        });
      });
    }

    function renderConvHeader() {
      const c = state.activeConv;
      if (!c) {
        $('active-title').textContent = 'New Conversation';
        $('active-title').removeAttribute('title');
        $('active-title').style.cursor = 'default';
        $('stage-title').textContent = '';
        $('stage-title').classList.add('hidden');
        $('focus-badge').classList.add('hidden');
        $('btn-rename').classList.add('hidden');
        $('btn-pin').classList.add('hidden');
        $('btn-archive').classList.add('hidden');
        return;
      }
      if (!state.renaming) {
        $('btn-rename').classList.remove('hidden');
      }
      $('btn-pin').classList.remove('hidden');
      $('btn-archive').classList.remove('hidden');

      const waiting = Boolean(state.pendingQuestion || c.waitingForAnswer);
      const working = waiting || c.runState === 'RUN_STATE_RUNNING' || state.sending;
      $('active-dot').className = working ? 'filament-dot filament-dot--pulse' : 'filament-dot filament-dot--pinned';
      $('active-title').textContent = c.title;
      $('active-title').title = 'Click to rename';
      $('active-title').style.cursor = 'pointer';
      $('stage-title').textContent = c.title;
      $('stage-title').classList.remove('hidden');

      const fb = $('focus-badge');
      if (waiting) {
        fb.textContent = 'Waiting for your answer…';
        fb.classList.remove('hidden');
      } else if (working && state.focus) {
        fb.textContent = state.focus;
        fb.classList.remove('hidden');
      } else {
        fb.classList.add('hidden');
      }

      $('btn-pin').innerHTML = c.pinned ? '&#9733;' : '&#9734;';
      $('btn-archive').textContent = c.archived ? 'Restore' : 'Archive';
    }

    // -----------------------------------------------------------------------
    // Interactive Question Card (`ask_question`) Helpers & Event Delegation
    // -----------------------------------------------------------------------

    function parseOptionDisplay(rawText) {
      const s = String(rawText ?? '').trim();
      const lead = /^\(\s*Recommended\s*\)\s*(.+)$/i.exec(s);
      if (lead) return { label: lead[1].trim(), recommended: true };
      const trail = /^(.+?)\s*\(\s*Recommended\s*\)$/i.exec(s);
      if (trail) return { label: trail[1].trim(), recommended: true };
      return { label: s, recommended: false };
    }

    function ensureQuestionDraft(pq) {
      const qKey = getQuestionKey(pq);
      if (!qKey) return null;
      const questions = Array.isArray(pq.questions) ? pq.questions : [];
      if (!state.questionDraft[qKey] || state.questionDraft[qKey].items.length !== questions.length) {
        state.questionDraft[qKey] = {
          items: questions.map(() => ({
            selectedIds: [],
            otherSelected: false,
            writeIn: '',
            skipped: false,
          })),
        };
      }
      return state.questionDraft[qKey];
    }

    function isQuestionItemReady(qSpec, qDraft) {
      if (!qDraft) return false;
      if (qDraft.skipped) return true;
      if (qSpec.isMultiSelect) {
        if (qDraft.otherSelected && !qDraft.writeIn.trim()) return false;
        return qDraft.selectedIds.length > 0 || (qDraft.otherSelected && qDraft.writeIn.trim().length > 0);
      }
      if (qDraft.otherSelected) {
        return qDraft.writeIn.trim().length > 0;
      }
      return qDraft.selectedIds.length === 1;
    }

    function canSubmitQuestionDraft(pq, draft) {
      if (!pq || !draft) return false;
      const questions = Array.isArray(pq.questions) ? pq.questions : [];
      if (questions.length === 0) return false;
      return questions.every((qSpec, idx) => isQuestionItemReady(qSpec, draft.items[idx]));
    }

    function syncQuestionCardDomState(cardEl, pq, draft, { focusOtherIdx = -1 } = {}) {
      if (!cardEl || !pq || !draft) return;
      const qKey = getQuestionKey(pq);
      const isSubmitting = state.submittingQuestionKey === qKey;
      const questions = Array.isArray(pq.questions) ? pq.questions : [];

      questions.forEach((qSpec, qIdx) => {
        const item = draft.items[qIdx];
        const secEl = cardEl.querySelector(`.q-sec[data-q-idx="${qIdx}"]`);
        if (!secEl || !item) return;
        secEl.classList.toggle('is-skipped', Boolean(item.skipped));

        const skipBtn = secEl.querySelector('[data-q-act="toggle-skip"]');
        if (skipBtn) {
          skipBtn.classList.toggle('active', Boolean(item.skipped));
          skipBtn.textContent = item.skipped ? 'Skipped' : 'Skip';
          skipBtn.disabled = isSubmitting;
        }

        secEl.querySelectorAll('.q-opt[data-opt-id]').forEach((optBtn) => {
          const optId = optBtn.getAttribute('data-opt-id');
          const sel = !item.skipped && item.selectedIds.includes(optId);
          optBtn.classList.toggle('selected', sel);
          optBtn.setAttribute('aria-pressed', sel ? 'true' : 'false');
          optBtn.disabled = isSubmitting;
        });

        const otherBtn = secEl.querySelector('.q-opt[data-q-act="toggle-other"]');
        const otherSel = !item.skipped && Boolean(item.otherSelected);
        if (otherBtn) {
          otherBtn.classList.toggle('selected', otherSel);
          otherBtn.setAttribute('aria-pressed', otherSel ? 'true' : 'false');
          otherBtn.disabled = isSubmitting;
        }

        const otherBox = secEl.querySelector('.q-other-box');
        const otherInput = secEl.querySelector('.q-other-input');
        if (otherBox) {
          otherBox.classList.toggle('hidden', !otherSel);
        }
        if (otherInput) {
          otherInput.disabled = isSubmitting;
          if (document.activeElement !== otherInput && otherInput.value !== item.writeIn) {
            otherInput.value = item.writeIn;
          }
          if (focusOtherIdx === qIdx && otherSel && !isSubmitting) {
            otherInput.focus();
          }
        }
      });

      const submitBtn = cardEl.querySelector('#btn-q-submit');
      const skipAllBtn = cardEl.querySelector('#btn-q-skip');
      const dismissBtn = cardEl.querySelector('#btn-q-dismiss');
      if (submitBtn) {
        submitBtn.disabled = isSubmitting || !canSubmitQuestionDraft(pq, draft);
        submitBtn.textContent = isSubmitting ? 'Submitting…' : 'Submit';
      }
      if (skipAllBtn) skipAllBtn.disabled = isSubmitting;
      if (dismissBtn) dismissBtn.disabled = isSubmitting;
    }

    async function submitPendingQuestion({ mode = 'submit' } = {}) {
      const pq = state.pendingQuestion;
      const targetId = state.activeId;
      const qKey = getQuestionKey(pq);
      if (!pq || !targetId || !qKey || state.submittingQuestionKey === qKey) return;

      const draft = ensureQuestionDraft(pq);
      const questions = Array.isArray(pq.questions) ? pq.questions : [];
      const cancelled = mode === 'dismiss';
      const responses = cancelled
        ? []
        : questions.map((qSpec, idx) => {
            const item = draft.items[idx] || { selectedIds: [], otherSelected: false, writeIn: '', skipped: false };
            if (mode === 'skip-all' || item.skipped) {
              return {
                question: qSpec.question,
                isMultiSelect: Boolean(qSpec.isMultiSelect),
                options: qSpec.options || [],
                selectedOptionIds: [],
                writeInResponse: '',
                skipped: true,
              };
            }
            return {
              question: qSpec.question,
              isMultiSelect: Boolean(qSpec.isMultiSelect),
              options: qSpec.options || [],
              selectedOptionIds: qSpec.isMultiSelect
                ? [...item.selectedIds]
                : (item.otherSelected ? [] : [...item.selectedIds]),
              writeInResponse: item.otherSelected ? item.writeIn.trim() : '',
              skipped: false,
            };
          });

      state.submittingQuestionKey = qKey;
      const cardEl = $('pending-question-card');
      if (cardEl) syncQuestionCardDomState(cardEl, pq, draft);

      try {
        const res = await app.callServerTool({
          name: 'answer_question',
          arguments: {
            conversationId: targetId,
            trajectoryId: pq.trajectoryId,
            stepIndex: pq.stepIndex,
            cancelled,
            responses,
          },
        });
        const sc = res?.structuredContent;
        if (sc?.ok === false) {
          throw new Error(sc.error || 'Could not submit response');
        }
        delete state.questionDraft[qKey];
        state.submittingQuestionKey = '';
        state.pendingQuestion = null;
        state.sending = !cancelled;
        state.focus = cancelled ? '' : 'Thinking…';
        if (state.activeConv) {
          state.activeConv.waitingForAnswer = false;
          if (!cancelled) state.activeConv.runState = 'RUN_STATE_RUNNING';
        }
        const railEntry = state.conversations.find((c) => c.id === targetId);
        if (railEntry) {
          railEntry.waitingForAnswer = false;
        }
        renderConvHeader();
        renderRail();
        renderMessages(true);
        loadSession(targetId, true);
        setTimeout(() => {
          refreshList();
          if (state.activeId === targetId) loadSession(targetId, true);
        }, 550);
      } catch (err) {
        state.submittingQuestionKey = '';
        const liveCard = $('pending-question-card');
        if (liveCard && state.pendingQuestion) {
          syncQuestionCardDomState(liveCard, state.pendingQuestion, ensureQuestionDraft(state.pendingQuestion));
        }
        toast(`Could not submit answer: ${err.message}`);
      }
    }

    function renderPendingQuestionSlot() {
      const slot = $('pending-question-slot');
      const pq = state.pendingQuestion;
      const qKey = getQuestionKey(pq);
      if (!pq || !qKey || !Array.isArray(pq.questions) || pq.questions.length === 0) {
        if (slot.innerHTML !== '') slot.innerHTML = '';
        return;
      }

      // Guardrail: never recreate or touch DOM if the exact same trajectoryId:stepIndex card is already mounted
      const existingCard = $('pending-question-card');
      if (existingCard && existingCard.getAttribute('data-qkey') === qKey) {
        return;
      }

      const draft = ensureQuestionDraft(pq);
      const questions = pq.questions;
      const multiQ = questions.length > 1;

      const sectionsHtml = questions.map((qSpec, qIdx) => {
        const item = draft.items[qIdx];
        const indClass = qSpec.isMultiSelect ? 'q-ind q-ind--check' : 'q-ind q-ind--radio';
        const indInner = qSpec.isMultiSelect ? '&#10003;' : '';
        const opts = Array.isArray(qSpec.options) ? qSpec.options : [];

        const presetHtml = opts.map((opt, oIdx) => {
          const parsed = parseOptionDisplay(opt.text);
          const isSel = !item.skipped && item.selectedIds.includes(opt.id);
          return `
            <button type="button" class="q-opt ${isSel ? 'selected' : ''}" data-q-idx="${qIdx}" data-opt-id="${esc(opt.id)}" aria-pressed="${isSel ? 'true' : 'false'}">
              <span class="${indClass}">${indInner}</span>
              <span class="q-opt__idx">${oIdx + 1}.</span>
              <span class="q-opt__label-wrap">
                <span class="q-opt__label">${fmtInline(parsed.label)}</span>
                ${parsed.recommended ? '<span class="q-rec-badge">Recommended</span>' : ''}
              </span>
            </button>
          `;
        }).join('');

        const otherNum = opts.length + 1;
        const otherSel = !item.skipped && Boolean(item.otherSelected);
        const otherHtml = `
          <button type="button" class="q-opt ${otherSel ? 'selected' : ''}" data-q-idx="${qIdx}" data-q-act="toggle-other" aria-pressed="${otherSel ? 'true' : 'false'}">
            <span class="${indClass}">${indInner}</span>
            <span class="q-opt__idx">${otherNum}.</span>
            <span class="q-opt__label-wrap">
              <span class="q-opt__label">Other</span>
            </span>
          </button>
          <div class="q-other-box ${otherSel ? '' : 'hidden'}">
            <input type="text" class="q-other-input" data-q-idx="${qIdx}" value="${esc(item.writeIn)}" placeholder="Type your answer…" autocomplete="off" />
          </div>
        `;

        return `
          <div class="q-sec ${item.skipped ? 'is-skipped' : ''}" data-q-idx="${qIdx}">
            <div class="q-sec__top">
              <div class="q-sec__title-wrap">
                <p class="q-sec__prompt">${multiQ ? `<span class="q-sec__num">${qIdx + 1}.</span>` : ''}${fmtInline(qSpec.question)}</p>
                ${qSpec.isMultiSelect ? '<span class="q-sec__sub">Select all that apply</span>' : ''}
              </div>
              ${multiQ ? `<button type="button" class="q-sec__skip-btn ${item.skipped ? 'active' : ''}" data-q-idx="${qIdx}" data-q-act="toggle-skip">${item.skipped ? 'Skipped' : 'Skip'}</button>` : ''}
            </div>
            <div class="q-opts">
              ${presetHtml}
              ${otherHtml}
            </div>
          </div>
        `;
      }).join('');

      slot.innerHTML = `
        <div id="pending-question-card" class="q-card" data-qkey="${esc(qKey)}">
          <div class="q-card__hdr">
            <div class="q-card__hdr-left">
              <span class="filament-dot filament-dot--pulse"></span>
              <span class="q-card__eyebrow">${multiQ ? 'Questions from AmpTailor' : 'Question from AmpTailor'}</span>
            </div>
            ${multiQ ? `<span class="q-card__count">${questions.length} questions</span>` : ''}
          </div>
          <div class="q-card__body">
            ${sectionsHtml}
          </div>
          <div class="q-card__ftr">
            <div class="q-card__ftr-left">
              <button id="btn-q-dismiss" type="button" class="q-ghost-btn" data-q-act="dismiss">Dismiss</button>
              <button id="btn-q-skip" type="button" class="q-ghost-btn" data-q-act="skip-all">${multiQ ? 'Skip All' : 'Skip'}</button>
            </div>
            <button id="btn-q-submit" type="button" class="q-submit-btn" data-q-act="submit">Submit</button>
          </div>
        </div>
      `;

      const cardEl = $('pending-question-card');
      syncQuestionCardDomState(cardEl, pq, draft);

      cardEl.addEventListener('click', (e) => {
        const curPq = state.pendingQuestion;
        if (!curPq || getQuestionKey(curPq) !== qKey) return;
        const curDraft = ensureQuestionDraft(curPq);

        const optBtn = e.target.closest('.q-opt[data-opt-id]');
        if (optBtn) {
          const qIdx = Number(optBtn.getAttribute('data-q-idx'));
          const optId = optBtn.getAttribute('data-opt-id');
          const qSpec = curPq.questions[qIdx];
          const item = curDraft.items[qIdx];
          if (!qSpec || !item) return;
          item.skipped = false;
          if (qSpec.isMultiSelect) {
            if (item.selectedIds.includes(optId)) {
              item.selectedIds = item.selectedIds.filter((x) => x !== optId);
            } else {
              item.selectedIds = [...item.selectedIds, optId];
            }
          } else {
            item.selectedIds = [optId];
            item.otherSelected = false;
          }
          syncQuestionCardDomState(cardEl, curPq, curDraft);
          return;
        }

        const actBtn = e.target.closest('[data-q-act]');
        if (!actBtn) return;
        const act = actBtn.getAttribute('data-q-act');

        if (act === 'toggle-other') {
          const qIdx = Number(actBtn.getAttribute('data-q-idx'));
          const qSpec = curPq.questions[qIdx];
          const item = curDraft.items[qIdx];
          if (!qSpec || !item) return;
          item.skipped = false;
          if (qSpec.isMultiSelect) {
            item.otherSelected = !item.otherSelected;
          } else {
            item.otherSelected = true;
            item.selectedIds = [];
          }
          syncQuestionCardDomState(cardEl, curPq, curDraft, {
            focusOtherIdx: item.otherSelected ? qIdx : -1,
          });
          return;
        }

        if (act === 'toggle-skip') {
          const qIdx = Number(actBtn.getAttribute('data-q-idx'));
          const item = curDraft.items[qIdx];
          if (!item) return;
          item.skipped = !item.skipped;
          syncQuestionCardDomState(cardEl, curPq, curDraft);
          return;
        }

        if (act === 'submit') {
          submitPendingQuestion({ mode: 'submit' });
        } else if (act === 'skip-all') {
          submitPendingQuestion({ mode: 'skip-all' });
        } else if (act === 'dismiss') {
          submitPendingQuestion({ mode: 'dismiss' });
        }
      });

      cardEl.addEventListener('input', (e) => {
        const inp = e.target.closest('.q-other-input');
        if (!inp) return;
        const curPq = state.pendingQuestion;
        if (!curPq || getQuestionKey(curPq) !== qKey) return;
        const curDraft = ensureQuestionDraft(curPq);
        const qIdx = Number(inp.getAttribute('data-q-idx'));
        const item = curDraft.items[qIdx];
        if (!item) return;
        item.writeIn = inp.value;
        item.skipped = false;
        const submitBtn = cardEl.querySelector('#btn-q-submit');
        if (submitBtn) {
          submitBtn.disabled =
            state.submittingQuestionKey === qKey || !canSubmitQuestionDraft(curPq, curDraft);
        }
      });

      cardEl.addEventListener('keydown', (e) => {
        const inp = e.target.closest('.q-other-input');
        if (!inp) return;
        if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) {
          e.preventDefault();
          const curPq = state.pendingQuestion;
          if (!curPq || getQuestionKey(curPq) !== qKey) return;
          const curDraft = ensureQuestionDraft(curPq);
          if (canSubmitQuestionDraft(curPq, curDraft)) {
            submitPendingQuestion({ mode: 'submit' });
          }
        }
      });
    }

    function renderQuestionSummaryBubble(m) {
      const questions = Array.isArray(m.questions) ? m.questions : [];
      const allSkipped = !m.cancelled && questions.length > 0 && questions.every((q) => q.skipped);
      const muted = Boolean(m.cancelled || allSkipped);
      const badgeLabel = m.cancelled ? 'Dismissed' : (allSkipped ? 'Skipped' : 'Answered');
      const badgeIcon = m.cancelled ? '&#10005;' : (allSkipped ? '&#8594;' : '&#10003;');

      const rowsHtml = questions.map((q) => {
        const pills = [];
        if (m.cancelled) {
          pills.push('<span class="q-summary-pill q-summary-pill--skipped">Dismissed</span>');
        } else if (q.skipped) {
          pills.push('<span class="q-summary-pill q-summary-pill--skipped">Skipped</span>');
        } else {
          for (const rawAns of q.selectedAnswers || []) {
            const parsed = parseOptionDisplay(rawAns);
            pills.push(`<span class="q-summary-pill">${esc(parsed.label)}</span>`);
          }
          if (q.writeInResponse) {
            pills.push(`<span class="q-summary-pill">${esc(q.writeInResponse)}</span>`);
          }
          if (pills.length === 0) {
            pills.push('<span class="q-summary-pill q-summary-pill--skipped">Skipped</span>');
          }
        }
        return `
          <div class="q-summary-row">
            <div class="q-summary-q">${fmtInline(q.question)}</div>
            <div class="q-summary-ans-list">${pills.join('')}</div>
          </div>
        `;
      }).join('');

      return `
        <div class="q-summary-card ${muted ? 'q-summary-card--muted' : ''}">
          <div class="q-summary-card__hdr">
            <span class="q-summary-card__badge"><span>${badgeIcon}</span><span>${badgeLabel}</span></span>
            <span>${m.createdAt ? esc(relTime(m.createdAt)) : ''}</span>
          </div>
          <div class="q-summary-rows">${rowsHtml}</div>
        </div>
      `;
    }

    function renderMessages(snapToBottom = false) {
      const sc = $('msgs-scroll');
      const emptySlot = $('msgs-empty-slot');
      const historyEl = $('msgs-history');
      const activitySlot = $('msgs-activity-slot');
      const wasNearBottom = sc.scrollHeight - sc.scrollTop - sc.clientHeight < 95;
      const hasPendingQ = Boolean(
        state.pendingQuestion &&
          Array.isArray(state.pendingQuestion.questions) &&
          state.pendingQuestion.questions.length > 0
      );
      const working = state.activeConv?.runState === 'RUN_STATE_RUNNING' || state.sending;

      if (!state.messages.length && !working && !hasPendingQ) {
        const title = state.activeConv ? 'New Conversation' : 'AmpTailor';
        const sub = state.activeConv
          ? 'Send a message below to get started.'
          : 'Select a conversation or send a message below to begin.';
        emptySlot.innerHTML = `
          <div class="conv-empty-card">
            <img src="__LOGO_B64__" alt="" width="44" height="44" style="opacity:0.92;" />
            <h3 class="conv-empty-card__title">${esc(title)}</h3>
            <p class="conv-empty-card__sub">${esc(sub)}</p>
          </div>
        `;
        if (historyEl.innerHTML !== '') {
          historyEl.innerHTML = '';
          state.lastHistoryHtml = '';
        }
        renderPendingQuestionSlot();
        if (activitySlot.innerHTML !== '') {
          activitySlot.innerHTML = '';
          state.lastActivityHtml = '';
        }
        return;
      }

      if (emptySlot.innerHTML !== '') {
        emptySlot.innerHTML = '';
      }

      const bubblesHtml = state.messages.map((m) => {
        if (m.role === 'question_summary') {
          return renderQuestionSummaryBubble(m);
        }
        const u = m.role === 'user';
        const modelLabel = !u && m.model ? ` &bull; ${esc(formatModelShort(m.model))}` : '';
        const toolsHtml = !u && Array.isArray(m.toolsUsed) && m.toolsUsed.length > 0
          ? `<div class="m-tools">${m.toolsUsed.map((t) => `<span class="m-tool-pill">${esc(t)}</span>`).join('')}</div>`
          : '';
        return `
          <div class="m-row ${u ? 'm-row--user' : 'm-row--assistant'}">
            <div class="m-meta">${u ? 'You' : 'AmpTailor'}${modelLabel}${m.createdAt ? ' &bull; ' + esc(relTime(m.createdAt)) : ''}</div>
            <div class="m-bub">${renderMd(m.text)}</div>
            ${toolsHtml}
          </div>
        `;
      }).join('');

      if (bubblesHtml !== state.lastHistoryHtml) {
        historyEl.innerHTML = bubblesHtml;
        state.lastHistoryHtml = bubblesHtml;
      }

      renderPendingQuestionSlot();

      let activityHtml = '';
      if (working && !hasPendingQ) {
        const stepsList = Array.isArray(state.steps) && state.steps.length > 0
          ? `<div class="activity-steps">${state.steps.slice(0, 6).map((st) => {
              const icon = st.status === 'done' ? '&#10003;' : (st.status === 'in_progress' ? '&#9679;' : '&#9675;');
              const cls = st.status === 'in_progress' ? 'activity-step--active' : (st.status === 'done' ? 'activity-step--done' : '');
              return `<div class="activity-step ${cls}"><span>${icon}</span><span>${esc(st.title)}</span></div>`;
            }).join('')}</div>`
          : '';
        const toolsPills = Array.isArray(state.activeTools) && state.activeTools.length > 0
          ? `<div class="m-tools">${state.activeTools.map((t) => `<span class="m-tool-pill">${esc(t)}</span>`).join('')}</div>`
          : '';
        activityHtml = `
          <div class="activity-card">
            <div class="activity-card__head">
              <span class="filament-dot filament-dot--pulse"></span>
              <span>${esc(state.focus || 'Thinking…')}</span>
            </div>
            ${stepsList}
            ${toolsPills}
          </div>
        `;
      }

      if (activityHtml !== state.lastActivityHtml) {
        activitySlot.innerHTML = activityHtml;
        state.lastActivityHtml = activityHtml;
      }

      if (snapToBottom || wasNearBottom) {
        sc.scrollTop = sc.scrollHeight;
      }
    }

    function renderAll(snap = false) {
      renderModelPickerButton();
      renderRail();
      renderConvHeader();
      renderMessages(snap);
    }

    function switchTab(t) {
      state.tab = t;
      document.querySelectorAll('.rail-tab').forEach((b) => b.classList.toggle('active', b.getAttribute('data-filter') === t));
      refreshList();
    }

    function autoSizeTextarea() {
      const ta = $('composer-ta');
      ta.style.height = 'auto';
      ta.style.height = Math.min(140, Math.max(40, ta.scrollHeight)) + 'px';
    }

    // -----------------------------------------------------------------------
    // Event Listeners
    // -----------------------------------------------------------------------

    $('btn-toggle-rail').addEventListener('click', () => $('history-rail').classList.toggle('collapsed'));
    $('rail-search').addEventListener('input', (e) => { state.search = e.target.value; renderRail(); });
    document.querySelectorAll('.rail-tab').forEach((b) => b.addEventListener('click', () => switchTab(b.getAttribute('data-filter'))));

    $('active-title').addEventListener('click', () => startInlineRename());
    $('btn-rename').addEventListener('click', () => startInlineRename());
    $('btn-pin').addEventListener('click', () => state.activeConv && patchSession(state.activeConv.id, { pinned: !state.activeConv.pinned }, state.activeConv.pinned ? 'Unpinned' : 'Pinned'));
    $('btn-archive').addEventListener('click', () => state.activeConv && patchSession(state.activeConv.id, { archived: !state.activeConv.archived }, state.activeConv.archived ? 'Restored' : 'Archived'));

    $('btn-new-conv').addEventListener('click', () => createNewConversation(''));

    $('composer-ta').addEventListener('input', autoSizeTextarea);
    $('composer-ta').addEventListener('keydown', (e) => {
      if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) {
        e.preventDefault();
        sendComposerMessage();
      }
    });

    $('composer-dock').addEventListener('submit', (e) => {
      e.preventDefault();
      sendComposerMessage();
    });

    // -----------------------------------------------------------------------
    // Universal 1 MΩ Guitar Bench Stage Integration (Right-Hand 50% Stage)
    // -----------------------------------------------------------------------

    async function callMcpBenchApi(action, payload = {}) {
      if (window.parent === window) {
        // Standalone QA preview mode fallback
        if (action === 'bootstrap') {
          return {
            ok: true,
            defaultDeviceId: 136,
            defaultChannel: 5,
            devices: [
              {
                id: 136,
                name: 'FM9',
                sampleRate: 48000,
                inputChannels: 8,
                suggestedChannel: 5,
                suggestedChannelLabel: 'Channel 5 (Raw 1 MΩ Guitar DI)',
                isBuiltInMic: false,
              },
              {
                id: 131,
                name: 'Scarlett 18i20 4th Gen',
                sampleRate: 48000,
                inputChannels: 26,
                suggestedChannel: 1,
                suggestedChannelLabel: 'Channel 1 (1 MΩ Hi-Z DI)',
                isBuiltInMic: false,
              },
            ],
            steps: [],
            recentRuns: [],
          };
        }
        return { ok: true };
      }
      const res = await app.callServerTool({
        name: 'bench_action',
        arguments: { action, payload },
      });
      return res?.structuredContent || { ok: false, error: 'No response from bench engine' };
    }

    async function sendScorecardToMcpChat(markdownText) {
      const ta = $('composer-ta');
      ta.value = markdownText;
      autoSizeTextarea();
      await sendComposerMessage();
      toast('Sent to AmpTailor chat');
    }

    benchStage = window.createGuitarBenchStage({
      stageFrameEl: $('stage-frame'),
      plaqueEl: $('stage-plaque'),
      rootEl: $('bench-stage-root'),
      launchBtnEl: $('btn-launch-bench'),
      topbarGuitarSlotEl: $('topbar-guitar-slot'),
      getActiveConversationId: () => state.activeId,
      callBenchApi: callMcpBenchApi,
      onSendScorecardToChat: sendScorecardToMcpChat,
      showToast: toast,
    });

    $('btn-header-bench').addEventListener('click', () => {
      if (benchStage.getState().open) {
        benchStage.closeBenchToOverview();
      } else {
        benchStage.openBench();
      }
    });

    app.ontoolresult = (result) => {
      if (result?.structuredContent) applyInitial(result.structuredContent);
    };

    if (window.parent !== window) {
      app.connect().then(() => {
        state.connected = true;
        Promise.all([refreshModels(), refreshList()]).then(() => {
          if (state.activeId) loadSession(state.activeId, true);
        });
        let lastListPoll = 0;
        setInterval(() => {
          if (document.hidden) return;
          const busy = state.activeConv?.runState === 'RUN_STATE_RUNNING' || state.sending;
          const now = Date.now();
          if (state.activeId) {
            loadSession(state.activeId, false);
          }
          if (busy || now - lastListPoll >= 2800) {
            lastListPoll = now;
            refreshList();
          }
        }, 1300);
      }).catch((err) => {
        console.error('Connect error:', err);
        toast(`Connection error: ${err.message}`);
      });
    } else {
      // Standalone QA preview mode (supports ?openPicker=1 for visual verification)
      state.connected = true;
      applyInitial({
        ok: true,
        ampTailorActiveCount: 0,
        ampTailorArchivedCount: 0,
        runningCount: 0,
        modelsCatalog: {
          ok: true,
          defaultModelId: 'gemini-4-neon-high',
          families: [
            ...DEFAULT_FALLBACK_FAMILIES,
            {
              id: 'claude-opus-5-5',
              label: 'Claude Opus 5.5',
              provider: 'claude',
              tagTitle: '',
              description: '',
              submenuLabel: 'Thinking Effort',
              defaultModelId: 'claude-opus-5-5-high',
              efforts: [
                { modelId: 'claude-opus-5-5-low', effortKey: 'low', label: 'Low', shortLabel: 'Low', fullLabel: 'Claude Opus 5.5 (Low)' },
                { modelId: 'claude-opus-5-5-medium', effortKey: 'medium', label: 'Medium', shortLabel: 'Medium', fullLabel: 'Claude Opus 5.5 (Medium)' },
                { modelId: 'claude-opus-5-5-high', effortKey: 'high', label: 'High', shortLabel: 'High', fullLabel: 'Claude Opus 5.5 (High)' },
              ],
            },
            {
              id: 'claude-sonnet-5-5',
              label: 'Claude Sonnet 5.5',
              provider: 'claude',
              tagTitle: '',
              description: '',
              submenuLabel: 'Thinking Effort',
              defaultModelId: 'claude-sonnet-5-5-high',
              efforts: [
                { modelId: 'claude-sonnet-5-5-low', effortKey: 'low', label: 'Low', shortLabel: 'Low', fullLabel: 'Claude Sonnet 5.5 (Low)' },
                { modelId: 'claude-sonnet-5-5-medium', effortKey: 'medium', label: 'Medium', shortLabel: 'Medium', fullLabel: 'Claude Sonnet 5.5 (Medium)' },
                { modelId: 'claude-sonnet-5-5-high', effortKey: 'high', label: 'High', shortLabel: 'High', fullLabel: 'Claude Sonnet 5.5 (High)' },
              ],
            },
          ],
        },
        conversations: [],
        active: null,
      });
      const qp = new URLSearchParams(window.location.search);
      if (qp.get('demoQuestion') === '1') {
        const demoConv = {
          id: 'demo-session-59-tele',
          title: "'59 Telecaster Studio Fit",
          summary: 'Dialing in Deluxe Tweed scenes for vintage single-coils',
          runState: 'RUN_STATE_RUNNING',
          waitingForAnswer: true,
          updateTime: new Date().toISOString(),
          pinned: true,
          archived: false,
        };
        const demoPending = {
          trajectoryId: 'demo-traj-1',
          stepIndex: 4,
          questions: [
            {
              question: 'Which pickup position are we voicing first?',
              isMultiSelect: false,
              options: [
                { id: '1', text: '(Recommended) Bridge single-coil' },
                { id: '2', text: 'Middle (both pickups in parallel)' },
                { id: '3', text: 'Neck rhythm pickup' },
              ],
            },
            {
              question: 'Which scenes should we prepare in this preset?',
              isMultiSelect: true,
              options: [
                { id: '1', text: '(Recommended) Edge-of-Breakup Clean' },
                { id: '2', text: 'Pushed Tweed Crunch' },
                { id: '3', text: 'Octave Fuzz Lead' },
              ],
            },
          ],
        };
        state.questionDraft['demo-traj-1:4'] = {
          items: [
            {
              selectedIds: [],
              otherSelected: true,
              writeIn: 'Bridge + Neck series mod (4-way switch)',
              skipped: false,
            },
            {
              selectedIds: ['1', '2'],
              otherSelected: false,
              writeIn: '',
              skipped: false,
            },
          ],
        };
        applyInitial({
          ok: true,
          ampTailorActiveCount: 1,
          ampTailorArchivedCount: 0,
          runningCount: 1,
          waitingForAnswerCount: 1,
          conversations: [demoConv],
          active: {
            ok: true,
            conversation: demoConv,
            messages: [
              {
                id: 'step-0',
                role: 'user',
                text: "Let's voice a three-scene studio preset for my '59 Telecaster.",
                createdAt: new Date(Date.now() - 120000).toISOString(),
              },
              {
                id: 'ask-step-2',
                role: 'question_summary',
                stepIndex: 2,
                cancelled: false,
                createdAt: new Date(Date.now() - 60000).toISOString(),
                questions: [
                  {
                    question: 'Target monitoring output?',
                    isMultiSelect: false,
                    skipped: false,
                    selectedAnswers: ['(Recommended) Studio Monitors (FRFR)'],
                    writeInResponse: '',
                  },
                ],
              },
            ],
            pendingQuestion: demoPending,
            askStateKey: 'demo-traj-1:4:1',
            mtimeMs: Date.now(),
          },
        });
      }
      if (qp.get('openPicker') === '1') {
        openModelMenu();
      }
    }
  </script>
</body>
</html>
"""

html_doc = (
    TEMPLATE
    .replace("__BASE_CSS__", base_css)
    .replace("__LOGO_B64__", logo_b64)
    .replace("__SDK_INLINE__", sdk_inline)
    .replace("__BENCH_JS__", bench_js)
)

with open(OUT_HTML, "w", encoding="utf-8") as f:
    f.write(html_doc)

print("Built", OUT_HTML, len(html_doc), "bytes")
