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
  gap: 11px;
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
.composer-dock { padding: 10px 14px; border-top: 1px solid var(--brass-rule-faint); background: #1B120D; }
.composer-card { border-radius: 10px; background: var(--walnut-void); border: 1px solid rgba(196,154,69,0.34); padding: 8px 10px; display: flex; flex-direction: column; gap: 7px; }
.composer-ta { width: 100%; min-height: 38px; max-height: 120px; resize: none; border: none; outline: none; background: transparent; color: var(--paper-sheet); font-family: var(--font-ui); font-size: 12.5px; }
.composer-row { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
.global-hint-bar { padding: 10px 14px; border-top: 1px solid var(--brass-rule-faint); background: #1D140E; font-size: 12px; color: var(--cream-muted-dark); display: flex; align-items: center; justify-content: space-between; gap: 8px; }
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
          <span class="conn-badge__dot"></span>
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
              <button id="btn-rename" type="button" class="ghost-icon-btn" title="Rename">&#9998;</button>
              <span id="focus-badge" class="focus-pill hidden"></span>
            </div>
            <div class="session-bar__right">
              <button id="btn-tag" type="button" class="pill-action-btn pill-action-btn--accent hidden">+ Tag AmpTailor</button>
              <button id="btn-pin" type="button" class="ghost-icon-btn" title="Pin">&#9734;</button>
              <button id="btn-archive" type="button" class="pill-action-btn">Archive</button>
            </div>
          </header>

          <div id="msgs-scroll" class="msgs-scroll"></div>

          <form id="composer-dock" class="composer-dock hidden">
            <div class="composer-card">
              <textarea id="composer-ta" class="composer-ta" rows="2" placeholder="Send message through Antigravity harness (or start a new background session)…"></textarea>
              <div class="composer-row">
                <label style="font-size:11px;color:var(--cream-faint-dark);display:inline-flex;align-items:center;gap:6px;">
                  <input id="chk-new-thread" type="checkbox" />
                  <span>Send as brand-new background conversation</span>
                </label>
                <button type="submit" class="pill-action-btn pill-action-btn--gold">Send &#8594;</button>
              </div>
            </div>
          </form>

          <div id="global-hint-bar" class="global-hint-bar">
            <span>Live stream of your Antigravity conversations. Open <b>AmpTailor</b> in any chat’s Side Panel (<b>Overview → Plugins</b>) to send prompts live.</span>
          </div>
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
      canMessage: false,
      tab: 'amptailor',
      search: '',
      conversations: [],
      activeId: '',
      activeConv: null,
      messages: [],
      focus: '',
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
      if (!iso) return '';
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

    const app = new McpAppClass({ name: 'AmpTailor', version: '0.1.0' }, {});

    function applyInitial(sc) {
      if (!sc || typeof sc !== 'object') return;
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
        state.knownMtimeMs = sc.active.mtimeMs || 0;
      } else if (!state.activeId && state.conversations.length > 0) {
        state.activeId = state.conversations[0].id;
        state.activeConv = state.conversations[0];
      }
      renderAll();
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
        renderRail();
      } catch (e) {
        console.error('list_sessions error:', e);
      }
    }

    async function loadSession(convId, force = false) {
      if (!convId || !state.connected) return;
      state.activeId = convId;
      const cached = state.conversations.find((c) => c.id === convId);
      if (cached) state.activeConv = cached;
      renderRail();
      renderConvHeader();
      try {
        const res = await app.callServerTool({
          name: 'get_session',
          arguments: {
            conversationId: convId,
            knownMtimeMs: force ? 0 : state.knownMtimeMs,
          },
        });
        const sc = res?.structuredContent;
        if (!sc?.ok || state.activeId !== convId) return;
        if (sc.unchanged) {
          if (state.activeConv) state.activeConv.runState = sc.runState || state.activeConv.runState;
          state.focus = sc.focus || '';
          renderConvHeader();
          return;
        }
        state.activeConv = sc.conversation;
        state.messages = sc.messages || [];
        state.focus = sc.focus || '';
        state.knownMtimeMs = sc.mtimeMs || 0;
        renderConvHeader();
        renderMessages();
      } catch (e) {
        console.error('get_session error:', e);
      }
    }

    async function patchSession(convId, patch, msg) {
      if (!state.connected || !convId) return;
      try {
        await app.callServerTool({
          name: 'update_session',
          arguments: { conversationId: convId, ...patch },
        });
        await refreshList();
        if (state.activeId === convId) await loadSession(convId, true);
        if (msg) toast(msg);
      } catch (e) {
        toast(`Update failed: ${e.message}`);
      }
    }

    function renderRail() {
      const box = $('conv-list');
      const q = state.search.trim().toLowerCase();
      const items = state.conversations.filter((c) =>
        !q || c.title.toLowerCase().includes(q) || (c.summary && c.summary.toLowerCase().includes(q))
      );

      if (items.length === 0) {
        box.innerHTML = state.tab === 'amptailor'
          ? `<div class="rail-empty"><div>No AmpTailor sessions tagged yet.</div><button type="button" id="btn-see-all" class="rail-empty__btn">Browse All Antigravity Chats</button></div>`
          : `<div class="rail-empty">No matching sessions.</div>`;
        $('btn-see-all')?.addEventListener('click', () => switchTab('all'));
        return;
      }

      box.innerHTML = items.map((c) => {
        const active = c.id === state.activeId;
        const working = c.runState === 'RUN_STATE_RUNNING';
        const dot = working ? 'filament-dot filament-dot--pulse' : (c.pinned ? 'filament-dot filament-dot--pinned' : 'filament-dot');
        return `
          <div class="conv-item ${active ? 'active' : ''}" data-id="${esc(c.id)}">
            <div class="conv-item__top">
              <div class="conv-item__title-wrap">
                <span class="${dot}"></span>
                <span class="conv-item__title">${c.pinned ? '&#9733; ' : ''}${esc(c.title)}</span>
              </div>
              <span class="conv-item__time">${esc(relTime(c.updateTime))}</span>
            </div>
            <div class="conv-item__preview">${working ? esc(c.focus || 'Tailor is working…') : esc(c.summary || 'Session')}</div>
            <div class="conv-item__actions">
              ${!c.isAmpTailor ? `<button type="button" class="mini-act-btn" data-act="tag" data-id="${esc(c.id)}">+Tag</button>` : ''}
              <button type="button" class="mini-act-btn" data-act="pin" data-id="${esc(c.id)}">${c.pinned ? '&#9733;' : '&#9734;'}</button>
              <button type="button" class="mini-act-btn" data-act="rename" data-id="${esc(c.id)}">&#9998;</button>
              <button type="button" class="mini-act-btn" data-act="archive" data-id="${esc(c.id)}">${c.archived ? '&#8617;' : '&#128451;'}</button>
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
            if (act === 'tag') patchSession(id, { isAmpTailor: true }, 'Tagged as AmpTailor session');
            else if (act === 'pin') patchSession(id, { pinned: !c.pinned }, c.pinned ? 'Unpinned' : 'Pinned');
            else if (act === 'rename') {
              const n = window.prompt('Rename session:', c.title);
              if (n && n.trim()) patchSession(id, { title: n.trim() }, 'Renamed');
            } else if (act === 'archive') {
              patchSession(id, { archived: !c.archived, isAmpTailor: true }, c.archived ? 'Restored' : 'Archived');
            }
            return;
          }
          state.knownMtimeMs = 0;
          loadSession(row.getAttribute('data-id'), true);
        });
      });
    }

    function renderConvHeader() {
      const c = state.activeConv;
      if (!c) {
        $('active-title').textContent = 'Select a Conversation';
        $('stage-title').textContent = 'AmpTailor Workbench Stage';
        $('stage-meta').textContent = 'No conversation selected';
        return;
      }
      const working = c.runState === 'RUN_STATE_RUNNING';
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

    function renderMessages() {
      const sc = $('msgs-scroll');
      if (!state.messages.length) {
        sc.innerHTML = `<div class="rail-empty" style="margin:auto;">Select a conversation on the left to view its live Antigravity stream.</div>`;
        return;
      }
      sc.innerHTML = state.messages.map((m) => {
        const u = m.role === 'user';
        return `
          <div class="m-row ${u ? 'm-row--user' : 'm-row--assistant'}">
            <div class="m-meta">${u ? 'You' : 'AmpTailor'}${m.createdAt ? ' &bull; ' + esc(relTime(m.createdAt)) : ''}</div>
            <div class="m-bub">${renderMd(m.text)}</div>
          </div>
        `;
      }).join('');
      sc.scrollTop = sc.scrollHeight;
    }

    function renderAll() {
      renderRail();
      renderConvHeader();
      renderMessages();
    }

    function switchTab(t) {
      state.tab = t;
      document.querySelectorAll('.rail-tab').forEach((b) => b.classList.toggle('active', b.getAttribute('data-filter') === t));
      refreshList();
    }

    $('btn-toggle-rail').addEventListener('click', () => $('history-rail').classList.toggle('collapsed'));
    $('rail-search').addEventListener('input', (e) => { state.search = e.target.value; renderRail(); });
    document.querySelectorAll('.rail-tab').forEach((b) => b.addEventListener('click', () => switchTab(b.getAttribute('data-filter'))));

    $('btn-rename').addEventListener('click', () => {
      if (!state.activeConv) return;
      const n = window.prompt('Rename session:', state.activeConv.title);
      if (n && n.trim()) patchSession(state.activeConv.id, { title: n.trim() }, 'Renamed');
    });
    $('btn-tag').addEventListener('click', () => state.activeConv && patchSession(state.activeConv.id, { isAmpTailor: true }, 'Tagged as AmpTailor'));
    $('btn-pin').addEventListener('click', () => state.activeConv && patchSession(state.activeConv.id, { pinned: !state.activeConv.pinned }, 'Updated pin'));
    $('btn-archive').addEventListener('click', () => state.activeConv && patchSession(state.activeConv.id, { archived: !state.activeConv.archived, isAmpTailor: true }, 'Updated archive state'));

    $('btn-new-conv').addEventListener('click', async () => {
      if (!state.canMessage) {
        toast('In Full-Page view, click + New Conversation in Antigravity’s left rail (or open AmpTailor in a chat Side Panel to spawn background threads directly).');
        return;
      }
      const prompt = window.prompt('First message for your new AmpTailor conversation:');
      if (!prompt || !prompt.trim()) return;
      try {
        const res = await app.sendMessage({
          role: 'user',
          content: [{ type: 'text', text: prompt.trim() }],
          _meta: { 'com.google.antigravity/message': { target: 'new' } },
        });
        const newId = res?._meta?.['com.google.antigravity/message']?.conversationId;
        if (newId) {
          await patchSession(newId, { title: prompt.trim().slice(0, 56), isAmpTailor: true }, 'Started new AmpTailor conversation!');
          loadSession(newId, true);
        } else {
          toast('Started new background conversation!');
        }
      } catch (e) {
        toast(`Could not start conversation: ${e.message}`);
      }
    });

    $('composer-dock').addEventListener('submit', async (e) => {
      e.preventDefault();
      if (!state.canMessage) return;
      const ta = $('composer-ta');
      const txt = ta.value.trim();
      if (!txt) return;
      const isNew = $('chk-new-thread').checked;
      ta.value = '';
      try {
        const payload = {
          role: 'user',
          content: [{ type: 'text', text: txt }],
          ...(isNew ? { _meta: { 'com.google.antigravity/message': { target: 'new' } } } : {}),
        };
        const res = await app.sendMessage(payload);
        const newId = res?._meta?.['com.google.antigravity/message']?.conversationId;
        if (newId) {
          await patchSession(newId, { title: txt.slice(0, 56), isAmpTailor: true }, 'Spawned new AmpTailor session');
          loadSession(newId, true);
        } else {
          toast('Sent to conversation');
        }
      } catch (err) {
        toast(`Send failed: ${err.message}`);
      }
    });

    app.ontoolresult = (result) => {
      if (result?.structuredContent) applyInitial(result.structuredContent);
    };

    if (window.parent !== window) {
      app.connect().then(() => {
        state.connected = true;
        const caps = app.getHostCapabilities() || {};
        state.canMessage = Boolean(caps.message);
        $('composer-dock').classList.toggle('hidden', !state.canMessage);
        $('global-hint-bar').classList.toggle('hidden', state.canMessage);
        $('surface-badge-text').textContent = state.canMessage ? 'Side Panel • Harness Live' : 'Full-Screen Studio';
        refreshList().then(() => {
          if (state.activeId) loadSession(state.activeId, true);
        });
        setInterval(() => {
          if (!document.hidden) {
            refreshList();
            if (state.activeId) loadSession(state.activeId, false);
          }
        }, 2500);
      }).catch((err) => console.error('MCP App connect error:', err));
    } else {
      applyInitial({
        ampTailorActiveCount: 1,
        totalJetskiCount: 10,
        ampTailorArchivedCount: 0,
        runningCount: 1,
        conversations: [{
          id: '5e18cb49-0c50-4ec3-9fc9-8d19e3628c99',
          title: 'FM9 Edit and Guitar Tones',
          summary: 'Sweet Child O’ Mine Scene 4 (#36 Brit AFS100 2) fitted to Epiphone Les Paul Antiquity PAFs',
          runState: 'RUN_STATE_RUNNING',
          focus: 'Connected to Antigravity Harness',
          updateTime: new Date().toISOString(),
          isAmpTailor: true,
          pinned: true,
          archived: false,
        }],
        active: {
          conversation: {
            id: '5e18cb49-0c50-4ec3-9fc9-8d19e3628c99',
            title: 'FM9 Edit and Guitar Tones',
            runState: 'RUN_STATE_RUNNING',
            isAmpTailor: true,
            pinned: true,
            archived: false,
          },
          focus: 'Syncing live Antigravity transcript',
          messages: [
            { role: 'user', text: 'Read my latest Google Docs on guitar tones and help me match Sweet Child O’ Mine on Scene 4.', createdAt: new Date(Date.now()-3600000).toISOString() },
            { role: 'assistant', text: 'Loaded **Preset #119 (`My Guns v6.0`)** on Scene 4 (`Brit AFS100 2` + `4x12 Silver Jubilee`). Balloon/pick grit is down to **`-15.43 dB`** (`0.7 dB` cleaner than Slash’s studio stem) and verified in permanent FM9 Flash.', createdAt: new Date().toISOString() },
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
