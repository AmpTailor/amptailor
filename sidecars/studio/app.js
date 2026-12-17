/**
 * AmpTailor Studio — Option A Native Antigravity Conversation Split Controller
 *
 * Manages native Antigravity conversations (`product.v1.ConversationService`)
 * and opens Jetski's own real native conversation pane beside the 50% AmpTailor
 * Workbench Stage via `window.sidecar.ui.toggleConversation(conversationId)`.
 */

(() => {
  const apiFetch = (url, opts = {}) =>
    window.sidecar && typeof window.sidecar.fetch === 'function'
      ? window.sidecar.fetch(url, opts)
      : window.fetch(url, {
          ...opts,
          headers: { 'Content-Type': 'application/json', ...(opts.headers || {}) },
        });

  const $ = (id) => document.getElementById(id);

  const state = {
    tab: 'amptailor', // 'amptailor' | 'all' | 'archived'
    search: '',
    conversations: [],
    activeId: '',
    activeConv: null,
    splitOpenId: '',
    focus: '',
    knownMtime: 0,
    knownRunState: '',
    pollTimer: 0,
  };

  function escHtml(s) {
    return String(s ?? '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function relativeTime(iso) {
    if (!iso) return '';
    const t = Date.parse(iso);
    if (Number.isNaN(t)) return '';
    const diffSec = Math.max(0, Math.floor((Date.now() - t) / 1000));
    if (diffSec < 45) return 'now';
    if (diffSec < 3600) return `${Math.floor(diffSec / 60)}m`;
    if (diffSec < 86400) return `${Math.floor(diffSec / 3600)}h`;
    const d = new Date(t);
    return d.toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
  }

  let toastTimer = 0;
  function showToast(msg) {
    const el = $('toast');
    el.textContent = msg;
    el.classList.remove('hidden');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => el.classList.add('hidden'), 3200);
  }

  // -------------------------------------------------------------------------
  // Native Host Split Conversation Control (`window.sidecar.ui`)
  // -------------------------------------------------------------------------

  function openNativeChatSplit(convId, { forceToggle = false } = {}) {
    if (!convId) return;
    if (window.sidecar?.ui?.toggleConversation) {
      // Avoid accidentally toggling closed when clicking an already-open session
      if (forceToggle || state.splitOpenId !== convId) {
        window.sidecar.ui.toggleConversation(convId);
        state.splitOpenId = convId;
      }
    }
  }

  function closeNativeChatSplit() {
    if (window.sidecar?.ui?.closeConversation) {
      window.sidecar.ui.closeConversation();
    }
    state.splitOpenId = '';
  }

  // -------------------------------------------------------------------------
  // ConversationService Synchronization
  // -------------------------------------------------------------------------

  async function refreshConversationList() {
    const filter = state.tab === 'all' ? 'all' : 'amptailor';
    const archived = state.tab === 'archived' ? '1' : '0';
    try {
      const res = await apiFetch(`/api/conversations?filter=${filter}&archived=${archived}`);
      const data = await res.json();
      if (!data.ok) throw new Error(data.error || 'Failed to load sessions');

      state.conversations = data.conversations || [];
      $('count-amptailor').textContent = String(data.ampTailorActiveCount ?? 0);
      $('count-all').textContent = String(data.totalJetskiCount ?? 0);
      $('count-archived').textContent = String(data.ampTailorArchivedCount ?? 0);

      const runningPill = $('running-pill');
      if (data.runningCount > 0) {
        runningPill.classList.remove('hidden');
        $('running-pill-text').textContent =
          data.runningCount === 1
            ? '1 session working…'
            : `${data.runningCount} sessions working…`;
      } else {
        runningPill.classList.add('hidden');
      }

      $('conn-badge-text').textContent = 'Antigravity Harness';
      renderSidebarList();
    } catch (err) {
      $('conn-badge-text').textContent = 'Offline';
      console.error('List conversations failed:', err);
    }
  }

  async function refreshActiveMetadata({ force = false } = {}) {
    if (!state.activeId) return;
    const reqId = state.activeId;
    const qs = new URLSearchParams({
      id: reqId,
      knownMtime: force ? '0' : String(state.knownMtime),
      knownRunState: force ? '' : state.knownRunState,
    });
    try {
      const res = await apiFetch(`/api/conversation?${qs.toString()}`);
      const data = await res.json();
      if (!data.ok || state.activeId !== reqId) return;

      state.activeConv = data.conversation;
      state.knownRunState = data.conversation.runState || 'RUN_STATE_IDLE';
      if (!data.unchanged) {
        state.knownMtime = data.mtimeMs || 0;
        state.focus = data.focus || '';
      }
      renderStageState();
    } catch (err) {
      console.error('Active metadata poll failed:', err);
    }
  }

  function selectConversation(convId, { openSplit = true } = {}) {
    if (!convId) return;
    state.activeId = convId;
    state.knownMtime = 0;
    state.knownRunState = '';
    state.focus = '';

    const cached = state.conversations.find((c) => c.id === convId);
    if (cached) {
      state.activeConv = cached;
    }

    renderSidebarList();
    renderStageState();
    refreshActiveMetadata({ force: true });

    if (openSplit) {
      openNativeChatSplit(convId);
    }
  }

  // -------------------------------------------------------------------------
  // Session Lifecycle Actions (New, Rename, Pin, Archive, Tag)
  // -------------------------------------------------------------------------

  async function createNewSession() {
    try {
      const res = await apiFetch('/api/conversations/create', {
        method: 'POST',
        body: JSON.stringify({ title: 'New AmpTailor Session' }),
      });
      const data = await res.json();
      if (!data.ok) throw new Error(data.error || 'Could not create conversation');

      if (state.tab === 'archived') {
        setTab('amptailor');
      }
      state.activeId = data.conversation.id;
      state.activeConv = data.conversation;
      state.focus = '';
      state.knownMtime = 0;

      await refreshConversationList();
      renderStageState();
      openNativeChatSplit(data.conversation.id, { forceToggle: true });
      showToast('Started new AmpTailor conversation');
    } catch (err) {
      showToast(`Error creating conversation: ${err.message}`);
    }
  }

  async function updateConv(convId, patch, toastText) {
    try {
      const res = await apiFetch('/api/conversations/update', {
        method: 'POST',
        body: JSON.stringify({ conversationId: convId, ...patch }),
      });
      const data = await res.json();
      if (!data.ok) throw new Error(data.error || 'Update failed');

      if (state.activeId === convId) {
        state.activeConv = data.conversation;
        if (patch.archived === true && state.tab !== 'archived') {
          closeNativeChatSplit();
          state.activeId = '';
          state.activeConv = null;
        }
        renderStageState();
      }
      await refreshConversationList();
      if (toastText) showToast(toastText);
    } catch (err) {
      showToast(`Update failed: ${err.message}`);
    }
  }

  function promptRename(conv) {
    if (!conv) return;
    const next = window.prompt('Rename conversation:', conv.title || '');
    if (next !== null && next.trim() && next.trim() !== conv.title) {
      updateConv(conv.id, { title: next.trim() }, 'Conversation renamed');
    }
  }

  // -------------------------------------------------------------------------
  // Renderers
  // -------------------------------------------------------------------------

  function renderSidebarList() {
    const box = $('conv-list');
    const q = state.search.trim().toLowerCase();
    const items = state.conversations.filter((c) => {
      if (!q) return true;
      return (
        c.title.toLowerCase().includes(q) ||
        (c.summary && c.summary.toLowerCase().includes(q))
      );
    });

    if (items.length === 0) {
      if (state.tab === 'amptailor') {
        box.innerHTML = `
          <div class="rail-empty">
            <div>No AmpTailor-tagged conversations yet.</div>
            <div style="margin-top:5px;opacity:0.82">Click <b>New Conversation</b> above, or switch to <b>All Chats</b> to tag any existing Antigravity session.</div>
            <button type="button" id="btn-rail-all" class="rail-empty__btn">Browse All Chats</button>
          </div>
        `;
        $('btn-rail-all')?.addEventListener('click', () => setTab('all'));
      } else if (state.tab === 'archived') {
        box.innerHTML = `<div class="rail-empty">No archived AmpTailor conversations.</div>`;
      } else {
        box.innerHTML = `<div class="rail-empty">No matching conversations found.</div>`;
      }
      return;
    }

    box.innerHTML = items
      .map((c) => {
        const isActive = c.id === state.activeId;
        const isRunning = c.runState === 'RUN_STATE_RUNNING';
        const dotClass = isRunning
          ? 'filament-dot filament-dot--pulse'
          : c.pinned
          ? 'filament-dot filament-dot--pinned'
          : 'filament-dot';
        const preview = isRunning
          ? 'Tailor is working…'
          : c.summary
          ? escHtml(c.summary.slice(0, 84))
          : c.isAmpTailor
          ? 'AmpTailor session'
          : 'Untagged Antigravity chat';

        return `
          <div class="conv-item ${isActive ? 'active' : ''}" data-id="${escHtml(c.id)}" role="listitem">
            <div class="conv-item__top">
              <div class="conv-item__title-wrap">
                <span class="${dotClass}"></span>
                <span class="conv-item__title">${c.pinned ? '&#9733; ' : ''}${escHtml(c.title)}</span>
              </div>
              <span class="conv-item__time">${escHtml(relativeTime(c.updateTime))}</span>
            </div>
            <div class="conv-item__preview">${preview}</div>
            <div class="conv-item__actions">
              ${
                !c.isAmpTailor
                  ? `<button type="button" class="mini-act-btn" data-act="tag" data-id="${escHtml(c.id)}" title="Tag as AmpTailor">+Tag</button>`
                  : ''
              }
              <button type="button" class="mini-act-btn" data-act="pin" data-id="${escHtml(c.id)}" title="${c.pinned ? 'Unpin' : 'Pin'}">
                ${c.pinned ? '&#9733;' : '&#9734;'}
              </button>
              <button type="button" class="mini-act-btn" data-act="rename" data-id="${escHtml(c.id)}" title="Rename">
                &#9998;
              </button>
              <button type="button" class="mini-act-btn" data-act="archive" data-id="${escHtml(c.id)}" title="${c.archived ? 'Restore' : 'Archive'}">
                ${c.archived ? '&#8617;' : '&#128451;'}
              </button>
            </div>
          </div>
        `;
      })
      .join('');

    box.querySelectorAll('.conv-item').forEach((row) => {
      row.addEventListener('click', (e) => {
        const btn = e.target.closest('[data-act]');
        if (btn) {
          e.stopPropagation();
          const id = btn.getAttribute('data-id');
          const act = btn.getAttribute('data-act');
          const conv = state.conversations.find((x) => x.id === id);
          if (!conv) return;
          if (act === 'tag') {
            updateConv(id, { linkToAmpTailor: true }, 'Tagged as an AmpTailor session');
          } else if (act === 'pin') {
            updateConv(id, { pinned: !conv.pinned }, conv.pinned ? 'Unpinned' : 'Pinned');
          } else if (act === 'rename') {
            promptRename(conv);
          } else if (act === 'archive') {
            updateConv(
              id,
              { archived: !conv.archived },
              conv.archived ? 'Restored from archive' : 'Archived conversation'
            );
          }
          return;
        }
        selectConversation(row.getAttribute('data-id'), { openSplit: true });
      });
    });
  }

  function renderStageState() {
    const c = state.activeConv;
    if (!c) {
      $('active-session-bar').classList.add('hidden');
      $('stage-welcome').classList.remove('hidden');
      $('stage-bound').classList.add('hidden');
      return;
    }

    $('active-session-bar').classList.remove('hidden');
    $('stage-welcome').classList.add('hidden');
    $('stage-bound').classList.remove('hidden');

    const isRunning = c.runState === 'RUN_STATE_RUNNING';
    $('active-status-dot').className = isRunning
      ? 'filament-dot filament-dot--pulse'
      : 'filament-dot filament-dot--pinned';
    $('active-conv-title').textContent = c.title;
    $('stage-bound-title').textContent = c.title;

    const focusPill = $('active-focus-pill');
    if (isRunning) {
      focusPill.classList.remove('hidden');
      focusPill.textContent = state.focus || 'Working…';
    } else {
      focusPill.classList.add('hidden');
    }

    const tagBtn = $('btn-tag-active');
    if (!c.isAmpTailor) {
      tagBtn.classList.remove('hidden');
    } else {
      tagBtn.classList.add('hidden');
    }

    $('btn-pin-active').innerHTML = c.pinned ? '&#9733;' : '&#9734;';
    $('btn-archive-active').textContent = c.archived ? 'Restore' : 'Archive';

    $('stage-session-meta').textContent =
      `Conversation ID: ${c.id} • Status: ${isRunning ? 'Working' : 'Idle'}` +
      (c.isAmpTailor ? ' • Tagged: amptailor' : '');
  }

  function setTab(nextTab) {
    state.tab = nextTab;
    document.querySelectorAll('.rail-tab').forEach((btn) => {
      btn.classList.toggle('active', btn.getAttribute('data-filter') === nextTab);
    });
    refreshConversationList();
  }

  // -------------------------------------------------------------------------
  // Event Listeners & Polling
  // -------------------------------------------------------------------------

  $('btn-toggle-rail').addEventListener('click', () => {
    $('history-rail').classList.toggle('collapsed');
  });

  $('btn-new-conv').addEventListener('click', createNewSession);
  $('btn-stage-new').addEventListener('click', createNewSession);
  $('btn-stage-browse-all').addEventListener('click', () => setTab('all'));

  $('rail-search').addEventListener('input', (e) => {
    state.search = e.target.value;
    renderSidebarList();
  });

  document.querySelectorAll('.rail-tab').forEach((btn) => {
    btn.addEventListener('click', () => setTab(btn.getAttribute('data-filter')));
  });

  $('active-conv-title').addEventListener('click', () => promptRename(state.activeConv));
  $('btn-rename-active').addEventListener('click', () => promptRename(state.activeConv));

  $('btn-tag-active').addEventListener('click', () => {
    if (state.activeConv) {
      updateConv(state.activeConv.id, { linkToAmpTailor: true }, 'Tagged as an AmpTailor session');
    }
  });

  $('btn-pin-active').addEventListener('click', () => {
    if (state.activeConv) {
      updateConv(
        state.activeConv.id,
        { pinned: !state.activeConv.pinned },
        state.activeConv.pinned ? 'Unpinned' : 'Pinned'
      );
    }
  });

  $('btn-archive-active').addEventListener('click', () => {
    if (state.activeConv) {
      const nextArch = !state.activeConv.archived;
      updateConv(
        state.activeConv.id,
        { archived: nextArch },
        nextArch ? 'Archived conversation' : 'Restored conversation'
      );
    }
  });

  $('btn-open-chat').addEventListener('click', () => {
    if (state.activeId) {
      openNativeChatSplit(state.activeId, { forceToggle: true });
    }
  });

  $('btn-close-chat').addEventListener('click', () => {
    closeNativeChatSplit();
  });

  async function pollLoop() {
    const hidden = document.hidden || window.innerWidth === 0 || window.innerHeight === 0;
    if (!hidden) {
      await Promise.all([refreshConversationList(), refreshActiveMetadata()]);
    }
    const busy = state.activeConv?.runState === 'RUN_STATE_RUNNING';
    state.pollTimer = setTimeout(pollLoop, hidden ? 15000 : busy ? 1500 : 3500);
  }

  refreshConversationList().then(() => {
    // If embedded inside an aux_pane attached to a specific conversation, auto-bind to it
    if (window.sidecar?.conversationId) {
      selectConversation(window.sidecar.conversationId, { openSplit: false });
    }
    state.pollTimer = setTimeout(pollLoop, 2500);
  });
})();
