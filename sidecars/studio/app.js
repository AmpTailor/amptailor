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
    tab: 'active', // 'active' | 'archived'
    search: '',
    conversations: [],
    activeId: null,
    activeConv: null,
    splitOpenId: '',
    focus: '',
    knownMtime: 0,
    knownRunState: '',
    knownAskKey: 'none:0',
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
      if (forceToggle || state.splitOpenId !== convId) {
        window.sidecar.ui.toggleConversation(convId);
        state.splitOpenId = convId;
      }
    }
    renderStageState();
  }

  function closeNativeChatSplit() {
    if (window.sidecar?.ui?.closeConversation) {
      window.sidecar.ui.closeConversation();
    }
    state.splitOpenId = '';
    renderStageState();
  }

  // -------------------------------------------------------------------------
  // ConversationService Synchronization
  // -------------------------------------------------------------------------

  async function refreshConversationList() {
    const archived = state.tab === 'archived' ? '1' : '0';
    try {
      const res = await apiFetch(`/api/conversations?archived=${archived}`);
      const data = await res.json();
      if (!data.ok) throw new Error(data.error || 'Failed to load conversations');

      state.conversations = data.conversations || [];
      $('count-active').textContent = String(data.ampTailorActiveCount ?? 0);
      $('count-archived').textContent = String(data.ampTailorArchivedCount ?? 0);

      const runningPill = $('running-pill');
      if (data.runningCount > 0) {
        runningPill.classList.remove('hidden');
        $('running-pill-text').textContent =
          data.waitingForAnswerCount > 0 && data.runningCount === 1
            ? 'Waiting for your answer…'
            : data.runningCount === 1
              ? 'Working…'
              : `${data.runningCount} conversations working…`;
      } else {
        runningPill.classList.add('hidden');
      }

      renderSidebarList();
    } catch (err) {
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
      knownAskKey: force ? 'none:0' : state.knownAskKey,
    });
    try {
      const res = await apiFetch(`/api/conversation?${qs.toString()}`);
      const data = await res.json();
      if (state.activeId !== reqId) return;
      if (!data.ok) {
        if (data.notAmpTailor) {
          state.activeId = null;
          state.activeConv = null;
          renderSidebarList();
          renderStageState();
        }
        return;
      }

      state.activeConv = data.conversation;
      if (benchStage && typeof benchStage.syncForConversation === 'function') {
        benchStage.syncForConversation(data.conversation);
      }
      state.knownRunState = data.conversation.runState || 'RUN_STATE_IDLE';
      if (typeof data.askStateKey === 'string') {
        state.knownAskKey = data.askStateKey;
      }
      if (!data.unchanged) {
        state.knownMtime = data.mtimeMs || 0;
        state.focus = data.focus || '';
      }
      renderSidebarList();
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
    state.knownAskKey = 'none:0';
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
      const activeGuitarId = benchStage?.getState?.()?.activeGuitarId || '';
      const res = await apiFetch('/api/conversations/create', {
        method: 'POST',
        body: JSON.stringify({
          title: 'New Conversation',
          ...(activeGuitarId ? { sideData: { guitarId: activeGuitarId } } : {}),
        }),
      });
      const data = await res.json();
      if (!data.ok) throw new Error(data.error || 'Could not create conversation');

      if (state.tab !== 'active') {
        setTab('active');
      }
      state.activeId = data.conversation.id;
      state.activeConv = data.conversation;
      if (benchStage && typeof benchStage.syncForConversation === 'function') {
        benchStage.syncForConversation(data.conversation);
      }
      state.focus = '';
      state.knownMtime = 0;

      await refreshConversationList();
      renderStageState();
      openNativeChatSplit(data.conversation.id, { forceToggle: true });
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
      if (benchStage && typeof benchStage.syncForConversation === 'function') {
        benchStage.syncForConversation(data.conversation);
      }
        if (patch.archived === true && state.tab !== 'archived') {
          closeNativeChatSplit();
          state.activeId = null;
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

  let renamingConvId = '';
  function promptRename(conv) {
    if (!conv) return;
    if (conv.id !== state.activeId) {
      selectConversation(conv.id, { openSplit: false });
    }
    const inp = $('active-rename-input');
    const titleEl = $('active-conv-title');
    const btnEl = $('btn-rename-active');
    if (!inp || !titleEl) return;
    renamingConvId = conv.id;
    inp.value = conv.title === 'New Conversation' ? '' : (conv.title || '');
    inp.placeholder = 'Conversation title…';
    titleEl.classList.add('hidden');
    if (btnEl) btnEl.classList.add('hidden');
    inp.classList.remove('hidden');
    inp.focus();
    inp.select();
  }

  function finishInlineRename(commit = true) {
    if (!renamingConvId) return;
    const targetId = renamingConvId;
    renamingConvId = '';
    const inp = $('active-rename-input');
    const titleEl = $('active-conv-title');
    const btnEl = $('btn-rename-active');
    if (!inp || !titleEl) return;
    const next = inp.value.trim();
    inp.classList.add('hidden');
    titleEl.classList.remove('hidden');
    if (btnEl) btnEl.classList.remove('hidden');
    const conv = state.conversations.find((c) => c.id === targetId) || state.activeConv;
    if (commit && conv && next && next !== conv.title) {
      updateConv(conv.id, { title: next }, 'Conversation renamed');
    }
  }

  if ($('active-rename-input')) {
    $('active-rename-input').addEventListener('keydown', (e) => {
      if (e.key === 'Enter') {
        e.preventDefault();
        finishInlineRename(true);
      } else if (e.key === 'Escape') {
        e.preventDefault();
        finishInlineRename(false);
      }
    });
    $('active-rename-input').addEventListener('blur', () => finishInlineRename(true));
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
      if (state.tab === 'active') {
        box.innerHTML = `<div class="rail-empty">No conversations yet.</div>`;
      } else {
        box.innerHTML = `<div class="rail-empty">No archived conversations.</div>`;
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
        const preview = c.waitingForAnswer
          ? 'Waiting for your answer…'
          : isRunning
            ? 'Working…'
            : c.summary
              ? escHtml(c.summary.slice(0, 84))
              : 'No messages yet';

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
          if (act === 'pin') {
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
      return;
    }

    $('active-session-bar').classList.remove('hidden');

    const isRunning = c.runState === 'RUN_STATE_RUNNING';
    $('active-status-dot').className = isRunning
      ? 'filament-dot filament-dot--pulse'
      : 'filament-dot filament-dot--pinned';
    $('active-conv-title').textContent = c.title;

    const focusPill = $('active-focus-pill');
    if (c.waitingForAnswer) {
      focusPill.classList.remove('hidden');
      focusPill.textContent = 'Waiting for your answer…';
    } else if (isRunning) {
      focusPill.classList.remove('hidden');
      focusPill.textContent = state.focus || 'Working…';
    } else {
      focusPill.classList.add('hidden');
    }

    $('btn-pin-active').innerHTML = c.pinned ? '&#9733;' : '&#9734;';
    $('btn-archive-active').textContent = c.archived ? 'Restore' : 'Archive';
    const isSplitOpen = state.splitOpenId === c.id;
    $('btn-open-chat').classList.toggle('hidden', isSplitOpen);
    $('btn-close-chat').classList.toggle('hidden', !isSplitOpen);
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

  $('rail-search').addEventListener('input', (e) => {
    state.search = e.target.value;
    renderSidebarList();
  });

  document.querySelectorAll('.rail-tab').forEach((btn) => {
    btn.addEventListener('click', () => setTab(btn.getAttribute('data-filter')));
  });

  $('active-conv-title').addEventListener('click', () => promptRename(state.activeConv));
  $('btn-rename-active').addEventListener('click', () => promptRename(state.activeConv));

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

  // -------------------------------------------------------------------------
  // Universal 1 MΩ Guitar Bench Stage Integration
  // -------------------------------------------------------------------------

  async function callSidecarBenchApi(action, payload = {}) {
    let url = '/api/bench/bootstrap';
    let method = 'GET';
    if (action === 'bootstrap') {
      url = '/api/bench/bootstrap';
      method = 'GET';
    } else if (action === 'lookup_specs') {
      url = '/api/guitars/lookup-specs';
      method = 'POST';
    } else if (action === 'create_guitar') {
      url = '/api/guitars/create';
      method = 'POST';
    } else if (action === 'update_guitar') {
      url = '/api/guitars/update';
      method = 'POST';
    } else if (action === 'delete_guitar') {
      url = '/api/guitars/delete';
      method = 'POST';
    } else if (action === 'select_guitar') {
      url = '/api/guitars/select';
      method = 'POST';
    } else if (action === 'guitar_detail') {
      const qs = new URLSearchParams({ guitarId: String(payload.guitarId || '') });
      url = `/api/guitars/detail?${qs.toString()}`;
      method = 'GET';
    } else if (action === 'bind_conversation_guitar') {
      url = '/api/conversations/guitar';
      method = 'POST';
    } else if (action === 'create_session') {
      url = '/api/bench/session/create';
      method = 'POST';
    } else if (action === 'prepare_retest') {
      url = '/api/bench/run/prepare-retest';
      method = 'POST';
    } else if (action === 'resolve_run') {
      url = '/api/bench/run/resolve';
      method = 'POST';
    } else if (action === 'speak') {
      url = '/api/bench/speak';
      method = 'POST';
    } else if (action === 'capture_start') {
      url = '/api/bench/capture/start';
      method = 'POST';
    } else if (action === 'capture_status') {
      url = '/api/bench/capture/status';
      method = 'GET';
    } else if (action === 'capture_cancel') {
      url = '/api/bench/capture/cancel';
      method = 'POST';
    } else if (action === 'capture_finish') {
      url = '/api/bench/capture/finish';
      method = 'POST';
    } else if (action === 'score') {
      url = '/api/bench/score';
      method = 'POST';
    } else if (action === 'load') {
      const qs = new URLSearchParams({
        runId: String(payload.runId || ''),
        ...(payload.guitarId ? { guitarId: String(payload.guitarId) } : {}),
      });
      url = `/api/bench/load?${qs.toString()}`;
      method = 'GET';
    }
    const res = await apiFetch(
      url,
      method === 'POST' ? { method: 'POST', body: JSON.stringify(payload) } : { method: 'GET' }
    );
    return res.json();
  }

  async function sendScorecardToConversation(markdownText, guitarName) {
    try {
      if (!state.activeId) {
        const activeGuitarId = benchStage?.getState?.()?.activeGuitarId || '';
        const res = await apiFetch('/api/conversations/create', {
          method: 'POST',
          body: JSON.stringify({
            title: `${guitarName || 'Guitar'} — Bench Check`,
            initialMessage: markdownText,
            ...(activeGuitarId ? { sideData: { guitarId: activeGuitarId } } : {}),
          }),
        });
        const data = await res.json();
        if (!data.ok) throw new Error(data.error || 'Could not create conversation');
        if (state.tab !== 'active') setTab('active');
        state.activeId = data.conversation.id;
        state.activeConv = data.conversation;
      if (benchStage && typeof benchStage.syncForConversation === 'function') {
        benchStage.syncForConversation(data.conversation);
      }
        await refreshConversationList();
        renderStageState();
        openNativeChatSplit(data.conversation.id, { forceToggle: true });
        showToast('Sent scorecard to new AmpTailor conversation');
        return;
      }

      const targetId = state.activeId;
      const res = await apiFetch('/api/conversations/send', {
        method: 'POST',
        body: JSON.stringify({
          conversationId: targetId,
          message: markdownText,
        }),
      });
      const data = await res.json();
      if (!data.ok) throw new Error(data.error || 'Failed to send scorecard');
      openNativeChatSplit(targetId);
      showToast('Sent to chat');
      setTimeout(() => refreshActiveMetadata({ force: true }), 500);
    } catch (err) {
      showToast(`Could not send scorecard: ${err.message}`);
    }
  }

  let benchStage = null;
  if (typeof window.createGuitarBenchStage === 'function') {
    benchStage = window.createGuitarBenchStage({
      stageFrameEl: $('stage-frame'),
      rootEl: $('bench-stage-root'),
      topbarGuitarSlotEl: $('topbar-guitar-slot'),
      getActiveConversationId: () => state.activeId,
      callBenchApi: callSidecarBenchApi,
      onSendScorecardToChat: sendScorecardToConversation,
      showToast,
    });
  }

  async function pollLoop() {
    const hidden = document.hidden || window.innerWidth === 0 || window.innerHeight === 0;
    if (!hidden) {
      await Promise.all([refreshConversationList(), refreshActiveMetadata()]);
    }
    const busy = state.activeConv?.runState === 'RUN_STATE_RUNNING';
    state.pollTimer = setTimeout(pollLoop, hidden ? 15000 : busy ? 1500 : 3500);
  }

  refreshConversationList().then(() => {
    // Only auto-bind in aux_pane if the host conversation itself was created through AmpTailor
    const hostConvId = window.sidecar?.conversationId;
    if (hostConvId && state.conversations.some((c) => c.id === hostConvId)) {
      selectConversation(hostConvId, { openSplit: false });
    }
    state.pollTimer = setTimeout(pollLoop, 2500);
  });
})();
