#!/usr/bin/env python3
"""Bundles @modelcontextprotocol/ext-apps SDK, logo.svg, styles, and UI logic into a single CSP-clean mcp/app.html."""

import base64
import os
import re

ROOT = "/Users/danielcolchete/.gemini/antigravity/scratch/amptailor"
EXT_APPS_PATH = os.path.join(ROOT, "mcp", "vendor", "ext-apps.mjs")
LOGO_PATH = os.path.join(ROOT, "assets", "logo.svg")
STYLES_PATH = os.path.join(ROOT, "sidecars", "studio", "styles.css")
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
  gap: 8px;
}
.model-select {
  background: var(--walnut-bench);
  border: 1px solid var(--brass-rule);
  border-radius: 6px;
  color: var(--cream-muted-dark);
  font-family: var(--font-stamp);
  font-size: 11px;
  padding: 3px 8px;
  outline: none;
  cursor: pointer;
}
.model-select:focus {
  border-color: var(--brass-bright);
  color: var(--paper-sheet);
}
.composer-hint {
  font-family: var(--font-stamp);
  font-size: 10.5px;
  color: var(--cream-faint-dark);
}
.brass-cta-btn:disabled,
.pill-action-btn:disabled {
  opacity: 0.55;
  cursor: wait;
}

@media (max-width: 960px) {
  .remainder-50-50 { grid-template-columns: 1fr; grid-template-rows: 1fr 1fr; }
  .conv-half { border-right: none; border-bottom: 1px solid var(--brass-rule); }
  .composer-hint { display: none; }
}
  </style>
</head>
<body>
  <div id="app-shell" class="app-shell">
    <header class="topbar">
      <div class="topbar__left">
        <button id="btn-toggle-rail" type="button" class="icon-btn" title="Toggle conversation history rail">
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
        <div id="running-pill" class="running-pill hidden">
          <span class="filament-dot filament-dot--pulse"></span>
          <span id="running-pill-text">1 session working…</span>
        </div>
        <div class="conn-badge">
          <span id="conn-dot" class="conn-badge__dot"></span>
          <span id="surface-badge-text">Antigravity Harness</span>
        </div>
      </div>
    </header>

    <div class="workspace-body">
      <aside id="history-rail" class="history-rail" aria-label="Conversation history">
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
            <input id="rail-search" type="search" class="rail-search" placeholder="Filter sessions..." autocomplete="off" />
          </div>

          <div class="rail-tabs" role="tablist">
            <button type="button" data-filter="amptailor" class="rail-tab active">
              AmpTailor <span id="count-amptailor" class="rail-tab__count">0</span>
            </button>
            <button type="button" data-filter="all" class="rail-tab">
              All Chats <span id="count-all" class="rail-tab__count">0</span>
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
              <h2 id="active-title" class="session-bar__title" title="Click to rename">Select a Session</h2>
              <input id="rename-input" type="text" class="rename-inline-input hidden" maxlength="120" aria-label="Rename conversation" />
              <button id="btn-rename" type="button" class="ghost-icon-btn" title="Rename conversation">&#9998;</button>
              <span id="focus-badge" class="focus-pill hidden"></span>
            </div>
            <div class="session-bar__right">
              <button id="btn-tag" type="button" class="pill-action-btn pill-action-btn--accent hidden">+ Tag AmpTailor</button>
              <button id="btn-pin" type="button" class="ghost-icon-btn" title="Pin conversation">&#9734;</button>
              <button id="btn-archive" type="button" class="pill-action-btn">Archive</button>
            </div>
          </header>

          <div id="msgs-scroll" class="msgs-scroll"></div>

          <form id="composer-dock" class="composer-dock">
            <div class="composer-card">
              <textarea id="composer-ta" class="composer-ta" rows="2" placeholder="Message AmpTailor (runs natively on Antigravity)…"></textarea>
              <div class="composer-row">
                <div class="composer-left-controls">
                  <select id="model-select" class="model-select" title="Antigravity model tier">
                    <option value="pro" selected>Model: Pro</option>
                    <option value="flash">Model: Flash</option>
                  </select>
                  <span class="composer-hint">Enter to send &bull; Shift+Enter for newline</span>
                </div>
                <button id="btn-send" type="submit" class="pill-action-btn pill-action-btn--gold">Send &#8594;</button>
              </div>
            </div>
          </form>
        </section>

        <section class="stage-column" aria-label="AmpTailor Workbench Stage">
          <div class="stage-pane">
            <div class="stage-frame">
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

              <div class="stage-plaque">
                <div class="stage-plaque__ledger">50% Workbench Stage &bull; Studio Canvas</div>
                <img src="__LOGO_B64__" alt="AmpTailor Crest" width="66" height="66" class="stage-plaque__crest" />
                <h2 id="stage-title" class="stage-plaque__title">AmpTailor Workbench Stage</h2>
                <p class="stage-plaque__desc">
                  Reserved 50% studio canvas paired to the selected Antigravity conversation on the left—ready for the rig controls, signal analysis, and tone-fitting panels we add next.
                </p>
                <div id="stage-meta" class="stage-binding">Waiting for session selection…</div>
              </div>
            </div>
          </div>
        </section>
      </div>
    </div>

    <div id="toast" class="toast hidden" role="status"></div>
  </div>

  <script type="module">
__SDK_INLINE__

    const $ = (id) => document.getElementById(id);
    const state = {
      connected: false,
      creating: false,
      sending: false,
      renaming: false,
      model: 'pro',
      tab: 'amptailor',
      search: '',
      conversations: [],
      activeId: '',
      activeConv: null,
      messages: [],
      focus: '',
      steps: [],
      activeTools: [],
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
      toastT = setTimeout(() => el.classList.add('hidden'), 3400);
    }

    const app = new McpAppClass({ name: 'AmpTailor', version: '0.1.0' }, {});

    function applyInitial(sc) {
      if (!sc || typeof sc !== 'object') return;
      if (sc.ok === false && sc.error) {
        toast(sc.error);
      }
      state.conversations = sc.conversations || [];
      $('count-amptailor').textContent = String(sc.ampTailorActiveCount ?? 0);
      $('count-all').textContent = String(sc.totalJetskiCount ?? 0);
      $('count-archived').textContent = String(sc.ampTailorArchivedCount ?? 0);
      updateRunningBadge(sc.runningCount || 0);

      if (sc.active && sc.active.conversation) {
        state.activeId = sc.active.conversation.id;
        state.activeConv = sc.active.conversation;
        state.messages = sc.active.messages || [];
        state.focus = sc.active.focus || '';
        state.steps = sc.active.steps || [];
        state.activeTools = sc.active.activeTools || [];
        state.knownMtimeMs = sc.active.mtimeMs || 0;
      } else if (!state.activeId && state.conversations.length > 0) {
        state.activeId = state.conversations[0].id;
        state.activeConv = state.conversations[0];
      }
      renderAll(true);
    }

    function updateRunningBadge(n) {
      const p = $('running-pill');
      if (n > 0) {
        p.classList.remove('hidden');
        $('running-pill-text').textContent = n === 1 ? '1 session working…' : `${n} sessions working…`;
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
            filterMode: state.tab === 'all' ? 'all' : 'amptailor',
            includeArchived: state.tab === 'archived',
          },
        });
        const sc = res?.structuredContent;
        if (!sc?.ok) return;
        state.conversations = sc.conversations || [];
        $('count-amptailor').textContent = String(sc.ampTailorActiveCount ?? 0);
        $('count-all').textContent = String(sc.totalJetskiCount ?? 0);
        $('count-archived').textContent = String(sc.ampTailorArchivedCount ?? 0);
        updateRunningBadge(sc.runningCount || 0);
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

    async function loadSession(convId, force = false) {
      if (!convId || !state.connected) return;
      const switching = state.activeId !== convId;
      state.activeId = convId;
      const cached = state.conversations.find((c) => c.id === convId);
      if (cached) state.activeConv = cached;
      if (switching) {
        cancelInlineRename();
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
          },
        });
        const sc = res?.structuredContent;
        if (!sc?.ok || state.activeId !== convId) return;
        if (sc.unchanged) {
          if (sc.conversation && state.activeConv) {
            const prevState = state.activeConv.runState;
            state.activeConv = sc.conversation;
            if (prevState !== sc.conversation.runState) {
              renderConvHeader();
              renderMessages(false);
            }
          }
          return;
        }
        const prevCount = state.messages.length;
        const prevRunState = state.activeConv?.runState || '';
        state.activeConv = sc.conversation;
        const incoming = sc.messages || [];
        // Keep optimistic user message until transcript.jsonl writes USER_INPUT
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
        renderConvHeader();
        const shouldSnap = switching || force || state.messages.length !== prevCount || prevRunState !== state.activeConv?.runState;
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
        if (state.activeId === convId) await loadSession(convId, true);
        if (msg) toast(msg);
      } catch (e) {
        toast(`Update failed: ${e.message}`);
      }
    }

    // -----------------------------------------------------------------------
    // Inline Rename (Zero window.prompt — Works Inside Sandboxed Iframes!)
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
          state.tab = 'amptailor';
          document.querySelectorAll('.rail-tab').forEach((b) =>
            b.classList.toggle('active', b.getAttribute('data-filter') === 'amptailor')
          );
        }
        const res = await app.callServerTool({
          name: 'create_session',
          arguments: {
            initialMessage,
            model: state.model,
          },
        });
        const sc = res?.structuredContent;
        if (!sc?.ok || !sc.conversation?.id) {
          throw new Error(sc?.error || 'Could not create conversation');
        }
        const newConv = sc.conversation;
        state.activeId = newConv.id;
        state.activeConv = newConv;
        state.messages = initialMessage
          ? [{ id: 'opt-0', role: 'user', text: initialMessage, createdAt: new Date().toISOString() }]
          : (sc.messages || []);
        state.focus = initialMessage ? 'Starting Antigravity turn…' : '';
        state.steps = [];
        state.activeTools = [];
        state.knownMtimeMs = 0;
        if (initialMessage) {
          state.sending = true;
          state.activeConv.runState = 'RUN_STATE_RUNNING';
        }
        state.conversations = [newConv, ...state.conversations.filter((c) => c.id !== newConv.id)];
        renderAll(true);
        await refreshList();
        $('composer-ta').focus();
        if (!initialMessage) {
          toast('New AmpTailor conversation ready');
        }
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
        toast('Connecting to Antigravity harness…');
        return;
      }

      ta.value = '';
      autoSizeTextarea();

      if (!state.activeId) {
        await createNewConversation(txt);
        return;
      }

      const targetId = state.activeId;
      state.sending = true;
      state.messages = [
        ...state.messages,
        { id: `opt-${Date.now()}`, role: 'user', text: txt, createdAt: new Date().toISOString() },
      ];
      if (state.activeConv) {
        state.activeConv.runState = 'RUN_STATE_RUNNING';
      }
      state.focus = 'Sending to Antigravity harness…';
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
            model: state.model,
          },
        });
        const sc = res?.structuredContent;
        if (sc?.ok === false) {
          throw new Error(sc.error || 'Failed to dispatch message');
        }
        state.focus = 'AmpTailor is thinking…';
        renderConvHeader();
        renderMessages(true);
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
        box.innerHTML = state.tab === 'amptailor'
          ? `<div class="rail-empty"><div>No AmpTailor sessions yet. Click <b>+ New Conversation</b> above or adopt an existing chat.</div><button type="button" id="btn-see-all" class="rail-empty__btn">Browse All Antigravity Chats</button></div>`
          : `<div class="rail-empty">No matching sessions.</div>`;
        $('btn-see-all')?.addEventListener('click', () => switchTab('all'));
        return;
      }

      box.innerHTML = items.map((c) => {
        const active = c.id === state.activeId;
        const working = c.runState === 'RUN_STATE_RUNNING' || (active && state.sending);
        const dot = working ? 'filament-dot filament-dot--pulse' : (c.pinned ? 'filament-dot filament-dot--pinned' : 'filament-dot');
        const preview = working
          ? (active && state.focus ? state.focus : 'Tailor is working…')
          : (c.summary || 'Ready for message…');
        return `
          <div class="conv-item ${active ? 'active' : ''}" data-id="${esc(c.id)}">
            <div class="conv-item__top">
              <div class="conv-item__title-wrap">
                <span class="${dot}"></span>
                <span class="conv-item__title">${c.pinned ? '&#9733; ' : ''}${esc(c.title)}</span>
              </div>
              <span class="conv-item__time">${esc(relTime(c.updateTime))}</span>
            </div>
            <div class="conv-item__preview">${esc(preview)}</div>
            <div class="conv-item__actions">
              ${!c.isAmpTailor ? `<button type="button" class="mini-act-btn" title="Tag as AmpTailor" data-act="tag" data-id="${esc(c.id)}">+Tag</button>` : ''}
              <button type="button" class="mini-act-btn" title="${c.pinned ? 'Unpin' : 'Pin'}" data-act="pin" data-id="${esc(c.id)}">${c.pinned ? '&#9733;' : '&#9734;'}</button>
              <button type="button" class="mini-act-btn" title="Rename" data-act="rename" data-id="${esc(c.id)}">&#9998;</button>
              <button type="button" class="mini-act-btn" title="${c.archived ? 'Restore' : 'Archive'}" data-act="archive" data-id="${esc(c.id)}">${c.archived ? '&#8617;' : '&#128451;'}</button>
            </div>
          </div>
        `;
      }).join('');

      box.querySelectorAll('.conv-item').forEach((row) => {
        row.addEventListener('click', (e) => {
          const b = e.target.closest('[data-act]');
          if (b) {
            e.stopPropagation();
            const id = b.getAttribute('data-id');
            const act = b.getAttribute('data-act');
            const c = state.conversations.find((x) => x.id === id);
            if (!c) return;
            if (act === 'tag') patchSession(id, { linkToAmpTailor: true }, 'Tagged as AmpTailor session');
            else if (act === 'pin') patchSession(id, { pinned: !c.pinned }, c.pinned ? 'Unpinned' : 'Pinned');
            else if (act === 'rename') startInlineRename(id);
            else if (act === 'archive') patchSession(id, { archived: !c.archived, linkToAmpTailor: true }, c.archived ? 'Restored' : 'Archived');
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
        $('stage-title').textContent = 'AmpTailor Workbench Stage';
        $('stage-meta').textContent = 'Type a message on the left or click + New Conversation';
        $('btn-rename').classList.add('hidden');
        $('btn-pin').classList.add('hidden');
        $('btn-archive').classList.add('hidden');
        $('btn-tag').classList.add('hidden');
        return;
      }
      if (!state.renaming) {
        $('btn-rename').classList.remove('hidden');
      }
      $('btn-pin').classList.remove('hidden');
      $('btn-archive').classList.remove('hidden');

      const working = c.runState === 'RUN_STATE_RUNNING' || state.sending;
      $('active-dot').className = working ? 'filament-dot filament-dot--pulse' : 'filament-dot filament-dot--pinned';
      $('active-title').textContent = c.title;
      $('stage-title').textContent = c.title;
      $('stage-meta').textContent = `Session ${c.id.slice(0, 8)} • ${working ? 'Working' : 'Idle'}${c.isAmpTailor ? ' • AmpTailor' : ''}`;

      const fb = $('focus-badge');
      if (working && state.focus) { fb.textContent = state.focus; fb.classList.remove('hidden'); }
      else { fb.classList.add('hidden'); }

      $('btn-tag').classList.toggle('hidden', Boolean(c.isAmpTailor));
      $('btn-pin').innerHTML = c.pinned ? '&#9733;' : '&#9734;';
      $('btn-archive').textContent = c.archived ? 'Restore' : 'Archive';
    }

    function renderMessages(snapToBottom = false) {
      const sc = $('msgs-scroll');
      const wasNearBottom = sc.scrollHeight - sc.scrollTop - sc.clientHeight < 95;
      const working = state.activeConv?.runState === 'RUN_STATE_RUNNING' || state.sending;

      if (!state.messages.length && !working) {
        const title = state.activeConv ? 'New AmpTailor Session Ready' : 'Start an AmpTailor Session';
        const sub = state.activeConv
          ? 'This conversation runs directly on your Antigravity agent harness. Send your first message below to begin.'
          : 'Click + New Conversation or type below to start a native Antigravity session right inside AmpTailor.';
        sc.innerHTML = `
          <div class="conv-empty-card">
            <img src="__LOGO_B64__" alt="" width="44" height="44" style="opacity:0.92;" />
            <h3 class="conv-empty-card__title">${esc(title)}</h3>
            <p class="conv-empty-card__sub">${esc(sub)}</p>
          </div>
        `;
        return;
      }

      const bubblesHtml = state.messages.map((m) => {
        const u = m.role === 'user';
        const toolsHtml = !u && Array.isArray(m.toolsUsed) && m.toolsUsed.length > 0
          ? `<div class="m-tools">${m.toolsUsed.map((t) => `<span class="m-tool-pill">${esc(t)}</span>`).join('')}</div>`
          : '';
        return `
          <div class="m-row ${u ? 'm-row--user' : 'm-row--assistant'}">
            <div class="m-meta">${u ? 'You' : 'AmpTailor'}${m.createdAt ? ' &bull; ' + esc(relTime(m.createdAt)) : ''}</div>
            <div class="m-bub">${renderMd(m.text)}</div>
            ${toolsHtml}
          </div>
        `;
      }).join('');

      let activityHtml = '';
      if (working) {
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
              <span>${esc(state.focus || 'AmpTailor is working…')}</span>
            </div>
            ${stepsList}
            ${toolsPills}
          </div>
        `;
      }

      sc.innerHTML = bubblesHtml + activityHtml;
      if (snapToBottom || wasNearBottom) {
        sc.scrollTop = sc.scrollHeight;
      }
    }

    function renderAll(snap = false) {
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
    $('btn-tag').addEventListener('click', () => state.activeConv && patchSession(state.activeConv.id, { linkToAmpTailor: true }, 'Tagged as AmpTailor'));
    $('btn-pin').addEventListener('click', () => state.activeConv && patchSession(state.activeConv.id, { pinned: !state.activeConv.pinned }, state.activeConv.pinned ? 'Unpinned' : 'Pinned'));
    $('btn-archive').addEventListener('click', () => state.activeConv && patchSession(state.activeConv.id, { archived: !state.activeConv.archived, linkToAmpTailor: true }, state.activeConv.archived ? 'Restored' : 'Archived'));

    $('btn-new-conv').addEventListener('click', () => createNewConversation(''));

    $('model-select').addEventListener('change', (e) => {
      state.model = e.target.value || 'pro';
    });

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

    app.ontoolresult = (result) => {
      if (result?.structuredContent) applyInitial(result.structuredContent);
    };

    if (window.parent !== window) {
      app.connect().then(() => {
        state.connected = true;
        $('surface-badge-text').textContent = 'Antigravity Harness • Live';
        refreshList().then(() => {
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
        console.error('MCP App connect error:', err);
        toast(`Connection error: ${err.message}`);
      });
    } else {
      // Standalone QA preview mode
      state.connected = true;
      applyInitial({
        ok: true,
        ampTailorActiveCount: 2,
        totalJetskiCount: 10,
        ampTailorArchivedCount: 0,
        runningCount: 1,
        conversations: [
          {
            id: '5e18cb49-0c50-4ec3-9fc9-8d19e3628c99',
            title: 'FM9 Edit and Guitar Tones',
            summary: 'Sweet Child O’ Mine Scene 4 (#36 Brit AFS100 2) fitted to Epiphone Les Paul Antiquity PAFs',
            runState: 'RUN_STATE_RUNNING',
            updateTime: new Date().toISOString(),
            isAmpTailor: true,
            pinned: true,
            archived: false,
          },
          {
            id: 'a91c4200-1122-4f90-88bc-112233445566',
            title: 'November Rain Neck PAF (#34)',
            summary: 'Scene 2 neck pickup warm singing sustain setup',
            runState: 'RUN_STATE_IDLE',
            updateTime: new Date(Date.now() - 1800000).toISOString(),
            isAmpTailor: true,
            pinned: false,
            archived: false,
          },
        ],
        active: {
          conversation: {
            id: '5e18cb49-0c50-4ec3-9fc9-8d19e3628c99',
            title: 'FM9 Edit and Guitar Tones',
            runState: 'RUN_STATE_RUNNING',
            isAmpTailor: true,
            pinned: true,
            archived: false,
          },
          focus: 'Verifying full-screen AmpTailor conversation bridge',
          steps: [
            { title: 'Update MCP App UI for full-screen conversation control', status: 'done' },
            { title: 'Restart studio sidecar and refresh MCP server', status: 'in_progress' },
          ],
          activeTools: ['ConversationService', 'agentapi --as-user'],
          messages: [
            { role: 'user', text: 'Read my latest Google Docs on guitar tones and help me match Sweet Child O’ Mine on Scene 4.', createdAt: new Date(Date.now() - 3600000).toISOString() },
            { role: 'assistant', text: 'Loaded **Preset #119 (`My Guns v6.0`)** on Scene 4 (`Brit AFS100 2` + `4x12 Silver Jubilee`). Balloon/pick grit is down to **`-15.43 dB`** (`0.7 dB` cleaner than Slash’s studio stem) and verified in permanent FM9 Flash.', createdAt: new Date().toISOString(), toolsUsed: ['FM9 SysEx', 'Spectral Grit Meter'] },
          ],
        },
      });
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
)

with open(OUT_HTML, "w", encoding="utf-8") as f:
    f.write(html_doc)

print("Built", OUT_HTML, len(html_doc), "bytes")
