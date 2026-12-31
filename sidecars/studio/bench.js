/**
 * AmpTailor Studio — Guitar Pane & Live Guided Bench Check Controller
 */

(function () {
  function esc(s) {
    return String(s ?? '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function dbToMeterPct(db) {
    if (typeof db !== 'number' || !Number.isFinite(db)) return 1.5;
    const norm = ((db + 112) / 108) * 100;
    return Math.max(1.5, Math.min(100, norm));
  }

  function fmtShortDate(iso) {
    if (!iso) return '';
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return '';
    return d.toLocaleString(undefined, {
      month: 'short',
      day: 'numeric',
      hour: 'numeric',
      minute: '2-digit',
    });
  }

  function playSoftFlipBlip() {
    try {
      const Ctx = window.AudioContext || window.webkitAudioContext;
      if (!Ctx) return;
      const ctx = new Ctx();
      const osc = ctx.createOscillator();
      const gain = ctx.createGain();
      osc.type = 'sine';
      osc.frequency.setValueAtTime(784, ctx.currentTime);
      gain.gain.setValueAtTime(0.06, ctx.currentTime);
      gain.gain.exponentialRampToValueAtTime(0.0001, ctx.currentTime + 0.055);
      osc.connect(gain);
      gain.connect(ctx.destination);
      osc.start();
      osc.stop(ctx.currentTime + 0.06);
      setTimeout(() => ctx.close().catch(() => {}), 140);
    } catch {}
  }

  // -------------------------------------------------------------------------
  // Instant Client-Side Guitar Model Spec Resolver (Mirrors Backend Lookup)
  // -------------------------------------------------------------------------

  function formatSpecsLine(specs = {}) {
    const sc = Number(specs.scaleLengthInches || 25.5);
    const scStr = Math.abs(sc - 24.594) < 0.005 ? '24.594"' : `${Number(sc.toFixed(2))}"`;
    const selMap = {
      '3way_lp': 'Rhythm/Treble 3-Way',
      '3way_std': 'Bridge/Neck 3-Way',
      '5way_strat': '5-Way Blade',
      single_pickup: 'Single Pickup',
    };
    const knobMap = {
      '2v2t': '2 Vol, 2 Tone',
      '1v1t': '1 Vol, 1 Tone',
      '1v2t_strat_vintage': '1 Vol, 2 Tone (Neck/Mid)',
      '1v2t_strat_modern': '1 Vol, 2 Tone (Bridge Wired)',
      '1v0t': '1 Volume Only',
    };
    const frets = Number(specs.fretCount || 22);
    return `${scStr} scale • ${selMap[specs.pickupSelector] || 'Bridge/Neck 3-Way'} • ${knobMap[specs.knobLayout] || '1 Vol, 1 Tone'} • ${frets} frets`;
  }

  function lookupGuitarSpecsClient(rawName = '') {
    const q = String(rawName || '')
      .toLowerCase()
      .replace(/['’`]/g, "'")
      .replace(/\s+/g, ' ')
      .trim();

    const finish = (matched, scaleLengthInches, pickupSelector, knobLayout, fretCount) => {
      const specs = { scaleLengthInches, pickupSelector, knobLayout, fretCount };
      return {
        matched,
        ...specs,
        summaryLine: formatSpecsLine(specs),
      };
    };

    if (!q) return finish(false, 25.5, '3way_std', '1v1t', 22);

    if (
      /\b(frankenstrat|frankenstein|baretta|kramer 1984|tom delonge|delonge)\b/.test(q) ||
      (/\bevh\b/.test(q) && /\b(striped|5150|franken)\b/.test(q))
    ) {
      return finish(true, 25.5, 'single_pickup', '1v0t', 22);
    }
    if (/\b(esquire)\b/.test(q)) {
      return finish(true, 25.5, 'single_pickup', '1v1t', 21);
    }
    if (
      /\b(les paul junior|les paul jr|lp junior|lp jr|melody maker)\b/.test(q) &&
      !/\b(double|2 pickup|special)\b/.test(q)
    ) {
      return finish(true, 24.75, 'single_pickup', '1v1t', 22);
    }

    if (/\b(silver sky)\b/.test(q)) {
      return finish(true, 25.5, '5way_strat', '1v2t_strat_modern', 22);
    }
    if (/\b(594|mccarty 594|singlecut 594|sc 594)\b/.test(q)) {
      return finish(true, 24.594, '3way_lp', '2v2t', 22);
    }
    if (/\b(prs)\b/.test(q) && /\b(santana)\b/.test(q)) {
      return finish(true, 24.5, '3way_std', '1v1t', 24);
    }
    if (
      /\b(custom 24|ce 24|se 24|standard 24|holcomb)\b/.test(q) ||
      (/\bprs\b/.test(q) && /\b24\b/.test(q))
    ) {
      return finish(true, 25.0, '5way_strat', '1v1t', 24);
    }
    if (/\b(custom 22|ce 22|mccarty|dgt|vela|mira|pauls guitar|paul's guitar|prs)\b/.test(q)) {
      return finish(true, 25.0, '3way_std', '1v1t', 22);
    }

    if (/\b(eclipse|ec-1000|ec1000|ec-256|ec256)\b/.test(q)) {
      return finish(true, 24.75, '3way_lp', '2v2t', /\b24\b/.test(q) ? 24 : 22);
    }
    if (
      /\b(les paul|slash|lp standard|lp custom|lp studio|lp classic|lp tribute|h-150|h-535|\bsg\b|es-335|es335|es-339|es339|es-345|es-355|sheraton|casino|riviera)\b/.test(
        q
      )
    ) {
      return finish(true, 24.75, '3way_lp', '2v2t', 22);
    }
    if (/\b(flying v|explorer|firebird)\b/.test(q)) {
      return finish(true, 24.75, '3way_std', '1v1t', 22);
    }

    if (/\b(stratocaster|strat|g&l legacy|s-500)\b/.test(q)) {
      const isModernWired =
        /\b(american pro|am pro|pro ii|american ultra|ultra|player|deluxe|elite|plus|modern|performer|contemporary|hss|g&l|s-500)\b/.test(
          q
        );
      if (isModernWired) {
        return finish(true, 25.5, '5way_strat', '1v2t_strat_modern', 22);
      }
      return finish(true, 25.5, '5way_strat', '1v2t_strat_vintage', /\b22\b/.test(q) ? 22 : 21);
    }

    if (/\b(telecaster|tele|broadcaster|nocaster|asat)\b/.test(q)) {
      if (/\b(deluxe|custom|72|'72|troublemaker)\b/.test(q)) {
        return finish(true, 25.5, '3way_lp', '2v2t', 21);
      }
      if (/\b(nashville)\b/.test(q)) {
        return finish(true, 25.5, '5way_strat', '1v1t', 22);
      }
      const frets = /\b(american pro|am pro|ultra|player|modern|22)\b/.test(q) ? 22 : 21;
      return finish(true, 25.5, '3way_std', '1v1t', frets);
    }

    if (/\b(jaguar|mustang|duo-sonic|duo sonic|jag-stang)\b/.test(q)) {
      return finish(true, 24.0, '3way_std', '1v1t', 22);
    }
    if (/\b(jazzmaster)\b/.test(q)) {
      const frets = /\b(ultra|pro|player|modern|22)\b/.test(q) ? 22 : 21;
      return finish(true, 25.5, '3way_std', '1v1t', frets);
    }

    if (/\b(gretsch|white falcon|duo jet|6120|electromatic|streamliner|penguin)\b/.test(q)) {
      return finish(true, 24.6, '3way_std', '1v1t', 22);
    }
    if (/\b(rickenbacker|330|360|620)\b/.test(q)) {
      return finish(true, 24.75, '3way_std', '2v2t', 24);
    }

    if (/\b(wolfgang|axis)\b/.test(q)) {
      return finish(true, 25.5, '3way_std', '1v1t', 22);
    }
    if (/\b(pacifica|ibanez az|suhr classic|cutlass|anderson classic)\b/.test(q)) {
      return finish(true, 25.5, '5way_strat', '1v1t', 22);
    }
    if (
      /\b(ibanez|\brg\b|jem|pia|\bjs\b|jackson|soloist|dinky|rhoads|charvel|dk24|so-cal|san dimas|esp|ltd|horizon|schecter|hellraiser|suhr|music man|majesty|jp6|jp15|evh|strandberg|boden)\b/.test(
        q
      )
    ) {
      const frets = /\b22\b/.test(q) || /\b(evh|so-cal|san dimas)\b/.test(q) ? 22 : 24;
      return finish(true, 25.5, '5way_strat', '1v1t', frets);
    }

    return finish(false, 25.5, '3way_std', '1v1t', 22);
  }

  function cleanChannelDisplay(lbl) {
    return String(lbl || '').replace(/1\s*M[Ω\u03A9]\s*/gi, '').replace(/\s+/g, ' ').trim();
  }

  function formatScorecardForChat(sc, runMeta, guitar) {
    const gName = guitar?.name || sc.guitarName || 'my guitar';
    const runTag = runMeta?.runNumber ? ` (Run #${runMeta.runNumber})` : '';
    const lines = [];
    lines.push(
      `Here is my latest **Guitar Bench Check Scorecard${runTag}** for **${gName}** (\`${Number(sc.scaleLengthInches || 25.5).toFixed(2)}"\` scale, \`${sc.detectedTuning || 'Standard'}\`, \`${sc.detectedStringSet || 'detected set'}\` — **${sc.healthyCount} of ${sc.metrics?.length || 13} healthy**):`
    );
    lines.push('');
    for (const grp of [
      'Neck & Wood Resonance',
      'Electronics & Contact Health',
      'Strings, Nut & Setup',
    ]) {
      lines.push(`### ${grp}`);
      for (const m of sc.metrics || []) {
        if (m.group !== grp) continue;
        lines.push(`- **${m.number}. ${m.title}:** \`${m.measuredValue}\` (*${m.status}*)`);
      }
      lines.push('');
    }
    lines.push(
      'Walk me through what stands out on this guitar—any setup tweaks worth doing, and how we should tailor my amp and preset settings around these measurements.'
    );
    return lines.join('\n');
  }

  function formatDriftDialogueForChat(guitar, latestRun, driftReport, sc) {
    const gName = guitar?.name || sc?.guitarName || 'my guitar';
    const prevNum = driftReport?.comparedAgainstRunNumber || (latestRun?.runNumber || 2) - 1;
    const curNum = latestRun?.runNumber || 2;
    const lines = [];
    lines.push(
      `I just ran **Run #${curNum}** on **${gName}**, and it detected changes compared to **Run #${prevNum}**:`
    );
    lines.push('');
    for (const item of driftReport?.driftItems || []) {
      const tag = item.presetImpact === 'setup_only' ? 'Setup Only' : 'Affects Presets';
      lines.push(`- **${item.title}** (*${tag}*): \`${item.prevDisplay}\` → \`${item.newDisplay}\``);
    }
    lines.push('');
    lines.push(
      `Help me tell whether this looks like a slip during the test (so I should re-test that step) or a real change on the guitar—and whether my presets need any adjustment.`
    );
    return lines.join('\n');
  }

  function createGuitarBenchStage({
    stageFrameEl,
    rootEl,
    topbarGuitarSlotEl,
    getActiveConversationId,
    callBenchApi,
    onSendScorecardToChat,
    showToast,
  }) {
    const st = {
      open: true,
      view: 'guitar', // 'guitar' | 'running'
      tab: 'scorecard', // 'scorecard' | 'history'
      settingsOpen: false,
      loading: false,
      scoring: false,

      // Topbar Guitar Picker & Add-Guitar Form
      guitarMenuOpen: false,
      showAddGuitarForm: false,
      addCustomizeOpen: false,
      lookupPending: false,
      addDraft: {
        name: '',
        matched: false,
        matchedLabel: '',
        lookupDone: false,
        lookedUpQuery: '',
        userCustomized: false,
        scaleMode: '25.5',
        customScaleInches: '25.50',
        pickupSelector: '3way_std',
        knobLayout: '1v1t',
        fretCount: 22,
      },

      // Guitar State
      activeGuitarId: '',
      guitars: [],
      activeGuitar: null,
      latestRun: null,
      latestScorecard: null,
      latestDriftReport: null,
      varianceMatrix: { runCount: 0, columns: [], rows: [] },

      // Optional historical run viewer
      viewingHistoricalRunId: '',
      viewingRunMeta: null,
      viewingScorecard: null,
      viewingDriftReport: null,

      // Guitar-changed note box
      showConfirmChangeBox: false,
      confirmChangeNote: '',

      // Edit-Guitar Draft (inside Settings drawer)
      editDraftGuitarId: '',
      editDraft: {
        name: '',
        scaleMode: '25.5',
        customScaleInches: '25.50',
        pickupSelector: '3way_std',
        knobLayout: '1v1t',
        fretCount: 22,
        knownStringSet: 'auto',
        notes: '',
      },

      // CoreAudio Hardware & Voice Guide
      devices: [],
      selectedDeviceId: '',
      selectedChannel: 1,
      voiceTalkback: true,

      // Steps & Guided Execution State
      steps: [],
      activeRunSteps: [],
      isPartialRetest: false,
      runId: '',
      stepIdx: 0,
      attempt: 1,
      paused: false,

      // Live Telemetry State
      execPhase: 'idle',
      countdownSec: 0,
      retryCountdownSec: 0,
      liveSubPhase: '',
      liveCheckedSlots: [],
      s1FlipBlipPlayed: false,
      finishingEarly: false,
      liveTriggered: false,
      liveRmsDb: -118.0,
      livePeakDb: -118.0,
      liveElapsedSec: 0,
      liveTargetSec: 0,
      lastResult: null,
      errorText: '',

      // Scorecard expansion state (click any card to expand/collapse)
      expandedMetrics: {},
    };

    let statusPollTimer = 0;
    let countdownTimer = 0;
    let lookupDebounceTimer = 0;
    let lookupReqToken = 0;
    let seqToken = 0;

    function notify(msg) {
      if (typeof showToast === 'function') showToast(msg);
    }

    function clearTimers() {
      if (statusPollTimer) {
        clearInterval(statusPollTimer);
        statusPollTimer = 0;
      }
      if (countdownTimer) {
        clearInterval(countdownTimer);
        countdownTimer = 0;
      }
    }

    function scaleToDraftFields(scaleInches) {
      const n = Number(scaleInches || 25.5);
      if (Math.abs(n - 24.75) < 0.015) return { scaleMode: '24.75', customScaleInches: '24.75' };
      if (Math.abs(n - 25.5) < 0.015) return { scaleMode: '25.5', customScaleInches: '25.50' };
      if (Math.abs(n - 25.0) < 0.015) return { scaleMode: '25.0', customScaleInches: '25.00' };
      if (Math.abs(n - 24.0) < 0.015) return { scaleMode: '24.0', customScaleInches: '24.00' };
      return { scaleMode: 'custom', customScaleInches: String(Number(n.toFixed(3))) };
    }

    function draftToScaleInches(draft) {
      if (draft.scaleMode === '24.75') return 24.75;
      if (draft.scaleMode === '25.5') return 25.5;
      if (draft.scaleMode === '25.0') return 25.0;
      if (draft.scaleMode === '24.0') return 24.0;
      const parsed = parseFloat(draft.customScaleInches);
      return Number.isFinite(parsed) && parsed >= 18 && parsed <= 32 ? parsed : 25.5;
    }

    function syncEditDraftFromGuitar(g) {
      if (!g) return;
      const scFields = scaleToDraftFields(g.scaleLengthInches);
      st.editDraftGuitarId = g.id;
      st.editDraft = {
        name: g.name || '',
        scaleMode: scFields.scaleMode,
        customScaleInches: scFields.customScaleInches,
        pickupSelector: g.pickupSelector || (g.controlStyle === 'les_paul' ? '3way_lp' : '3way_std'),
        knobLayout: g.knobLayout || (g.controlStyle === 'les_paul' ? '2v2t' : '1v1t'),
        fretCount: Number(g.fretCount || 22),
        knownStringSet: g.knownStringSet || 'auto',
        notes: g.notes || '',
      };
    }

    function applyLockerPayload(locker, { resetHistorical = true } = {}) {
      if (!locker || typeof locker !== 'object') return;
      st.activeGuitarId = locker.activeGuitarId || locker.guitar?.id || '';
      st.guitars = Array.isArray(locker.guitars) ? locker.guitars : [];
      st.activeGuitar = locker.guitar || null;
      st.latestRun = locker.latestRun || null;
      st.latestScorecard = locker.latestScorecard || null;
      st.latestDriftReport = locker.latestDriftReport || null;
      st.varianceMatrix = locker.varianceMatrix || { runCount: 0, columns: [], rows: [] };

      if (resetHistorical) {
        st.viewingHistoricalRunId = '';
        st.viewingRunMeta = null;
        st.viewingScorecard = null;
        st.viewingDriftReport = null;
        st.showConfirmChangeBox = false;
        st.confirmChangeNote = '';
      }

      if (st.activeGuitar && st.editDraftGuitarId !== st.activeGuitar.id) {
        syncEditDraftFromGuitar(st.activeGuitar);
      }

      if (st.activeGuitar && st.devices.length) {
        if (st.activeGuitar.preferredDeviceUid) {
          const prefDev = st.devices.find((d) => d.uid === st.activeGuitar.preferredDeviceUid);
          if (prefDev) st.selectedDeviceId = String(prefDev.id);
        }
        const curDev = getSelectedDevice();
        if (
          curDev &&
          st.activeGuitar.preferredChannel >= 1 &&
          st.activeGuitar.preferredChannel <= curDev.inputChannels
        ) {
          st.selectedChannel = st.activeGuitar.preferredChannel;
        }
      }

      if (st.latestScorecard) {
        autoExpandAttentionMetrics(st.latestScorecard);
      }
      renderTopbarGuitarPicker();
    }

    function getSelectedDevice() {
      return (
        st.devices.find((d) => String(d.id) === String(st.selectedDeviceId)) ||
        st.devices[0] ||
        null
      );
    }

    function currentStepSpec() {
      return st.activeRunSteps[st.stepIdx] || null;
    }

    async function bootstrapBench({ silent = true } = {}) {
      st.loading = true;
      render();
      try {
        const data = await callBenchApi('bootstrap', {});
        if (!data || data.ok === false) {
          throw new Error(data?.error || 'Could not load audio devices');
        }
        st.devices = Array.isArray(data.devices) ? data.devices : [];
        st.steps = Array.isArray(data.steps) ? data.steps : st.steps;

        if (
          !st.selectedDeviceId ||
          !st.devices.some((d) => String(d.id) === String(st.selectedDeviceId))
        ) {
          const defDev =
            st.devices.find((d) => d.id === data.defaultDeviceId) || st.devices[0] || null;
          st.selectedDeviceId = defDev ? String(defDev.id) : '';
          st.selectedChannel = defDev ? defDev.suggestedChannel || 1 : 1;
        }

        if (data.locker) {
          applyLockerPayload(data.locker, { resetHistorical: false });
        }
      } catch (err) {
        if (!silent) notify(`Audio setup: ${err.message}`);
      } finally {
        st.loading = false;
        renderTopbarGuitarPicker();
        render();
      }
    }

    function openBench({ tab = '' } = {}) {
      st.open = true;
      if (tab) st.tab = tab;
      if (stageFrameEl) stageFrameEl.classList.add('stage-frame--bench');
      rootEl.classList.remove('hidden');
      if (!st.devices.length && !st.loading) {
        bootstrapBench({ silent: true });
      } else {
        render();
      }
    }

    async function syncForConversation(conv) {
      if (!conv || !conv.id) return;
      const convGuitarId = conv.guitarId || conv.sideData?.guitarId || '';
      if (
        convGuitarId &&
        convGuitarId !== st.activeGuitarId &&
        st.guitars.some((g) => g.id === convGuitarId)
      ) {
        try {
          const res = await callBenchApi('select_guitar', {
            guitarId: convGuitarId,
            conversationId: conv.id,
          });
          if (res?.steps) st.steps = res.steps;
          if (res?.locker) {
            applyLockerPayload(res.locker);
            render();
          }
        } catch {}
      } else if (!convGuitarId && st.activeGuitarId) {
        callBenchApi('bind_conversation_guitar', {
          conversationId: conv.id,
          guitarId: st.activeGuitarId,
        }).catch(() => {});
      }
    }

    // -----------------------------------------------------------------------
    // Guitar Creation, Selection & Editing
    // -----------------------------------------------------------------------

    async function runLiveModelLookup(rawName) {
      const q = String(rawName || '').trim();
      if (q.length < 3 || st.addDraft.userCustomized) return null;
      const myLookupToken = ++lookupReqToken;
      st.lookupPending = true;
      updateAddGuitarPreviewInPlace();
      const lookBtn = rootEl.querySelector('#bench-lookup-btn');
      if (lookBtn) {
        lookBtn.disabled = true;
        lookBtn.textContent = 'Looking up…';
      }
      try {
        const res = await callBenchApi('lookup_specs', { name: q });
        if (myLookupToken !== lookupReqToken) return null;
        if (st.addDraft.name.trim().toLowerCase() !== q.toLowerCase()) return null;
        st.addDraft.lookupDone = true;
        st.addDraft.lookedUpQuery = q.toLowerCase();
        if (!st.addDraft.userCustomized && res && res.ok !== false) {
          const scFields = scaleToDraftFields(res.scaleLengthInches);
          st.addDraft.matched = Boolean(res.matched);
          st.addDraft.matchedLabel = res.matchedLabel || '';
          st.addDraft.scaleMode = scFields.scaleMode;
          st.addDraft.customScaleInches = scFields.customScaleInches;
          st.addDraft.pickupSelector = res.pickupSelector || '3way_std';
          st.addDraft.knobLayout = res.knobLayout || '1v1t';
          st.addDraft.fretCount = Number(res.fretCount || 22);
          st.addCustomizeOpen = !res.matched;
        }
        return res;
      } catch {
        if (myLookupToken === lookupReqToken && !st.addDraft.userCustomized) {
          const res = lookupGuitarSpecsClient(q);
          const scFields = scaleToDraftFields(res.scaleLengthInches);
          st.addDraft.lookupDone = true;
          st.addDraft.lookedUpQuery = q.toLowerCase();
          st.addDraft.matched = res.matched;
          st.addDraft.matchedLabel = '';
          st.addDraft.scaleMode = scFields.scaleMode;
          st.addDraft.customScaleInches = scFields.customScaleInches;
          st.addDraft.pickupSelector = res.pickupSelector;
          st.addDraft.knobLayout = res.knobLayout;
          st.addDraft.fretCount = res.fretCount;
          st.addCustomizeOpen = !res.matched;
        }
        return null;
      } finally {
        if (myLookupToken === lookupReqToken) {
          st.lookupPending = false;
          updateAddGuitarPreviewInPlace();
          const btn = rootEl.querySelector('#bench-lookup-btn');
          if (btn) {
            btn.disabled = false;
            btn.textContent = 'Look Up';
          }
        }
      }
    }

    function applyAutoLookupToAddDraft(rawName) {
      st.addDraft.name = rawName;
      if (lookupDebounceTimer) {
        clearTimeout(lookupDebounceTimer);
        lookupDebounceTimer = 0;
      }
      lookupReqToken++;
      st.lookupPending = false;
      const trimmed = rawName.trim();
      if (!trimmed) {
        st.addDraft.matched = false;
        st.addDraft.matchedLabel = '';
        st.addDraft.lookupDone = false;
        st.addDraft.lookedUpQuery = '';
        if (!st.addDraft.userCustomized) st.addCustomizeOpen = false;
        return;
      }
      if (st.addDraft.userCustomized) return;
      if (st.addDraft.lookedUpQuery !== trimmed.toLowerCase()) {
        st.addDraft.lookupDone = false;
        st.addDraft.matched = false;
        st.addDraft.matchedLabel = '';
      }
      if (trimmed.length >= 4) {
        lookupDebounceTimer = setTimeout(() => {
          lookupDebounceTimer = 0;
          runLiveModelLookup(trimmed);
        }, 780);
      }
    }

    async function handleSelectGuitar(guitarId) {
      st.guitarMenuOpen = false;
      renderTopbarGuitarPicker();
      if (!guitarId) return;
      if (st.view === 'running') {
        notify('Exit or finish the current check before switching guitars.');
        return;
      }
      st.loading = true;
      render();
      try {
        const convId =
          typeof getActiveConversationId === 'function' ? getActiveConversationId() || '' : '';
        const res = await callBenchApi('select_guitar', {
          guitarId,
          ...(convId ? { conversationId: convId } : {}),
        });
        if (!res || res.ok === false) throw new Error(res?.error || 'Could not select guitar');
        if (Array.isArray(res.steps)) st.steps = res.steps;
        applyLockerPayload(res.locker);
        syncEditDraftFromGuitar(st.activeGuitar);
        st.showAddGuitarForm = false;
        st.settingsOpen = false;
      } catch (err) {
        notify(`Could not switch guitar: ${err.message}`);
      } finally {
        st.loading = false;
        render();
      }
    }

    async function handleCreateNewGuitar() {
      const name = st.addDraft.name.trim();
      if (!name) {
        notify('Enter your guitar make & model.');
        const inp = rootEl.querySelector('#bench-add-name');
        if (inp) inp.focus();
        return;
      }
      if (lookupDebounceTimer) {
        clearTimeout(lookupDebounceTimer);
        lookupDebounceTimer = 0;
      }
      // Ensure live Gemini spec lookup runs if not yet completed for this typed name
      if (
        !st.addDraft.userCustomized &&
        (!st.addDraft.lookupDone || st.addDraft.lookedUpQuery !== name.toLowerCase())
      ) {
        await runLiveModelLookup(name);
        // If Gemini could not identify a real production model, let the user confirm custom specs first
        if (!st.addDraft.matched && !st.addDraft.userCustomized) {
          st.addDraft.userCustomized = true;
          st.addCustomizeOpen = true;
          render();
          notify('Confirm your guitar controls below, then click Add Guitar.');
          return;
        }
      }
      st.loading = true;
      render();
      try {
        const curDev = getSelectedDevice();
        const convId =
          typeof getActiveConversationId === 'function' ? getActiveConversationId() || '' : '';
        const res = await callBenchApi('create_guitar', {
          name,
          scaleLengthInches: draftToScaleInches(st.addDraft),
          pickupSelector: st.addDraft.pickupSelector,
          knobLayout: st.addDraft.knobLayout,
          fretCount: st.addDraft.fretCount,
          preferredDeviceUid: curDev?.uid || '',
          preferredChannel: st.selectedChannel || 5,
          ...(convId ? { conversationId: convId } : {}),
        });
        if (!res || res.ok === false) throw new Error(res?.error || 'Could not add guitar');
        if (Array.isArray(res.steps)) st.steps = res.steps;
        applyLockerPayload(res.locker);
        syncEditDraftFromGuitar(st.activeGuitar);
        st.showAddGuitarForm = false;
        st.addCustomizeOpen = false;
        st.settingsOpen = false;
        st.addDraft = {
          name: '',
          matched: false,
          matchedLabel: '',
          lookupDone: false,
          lookedUpQuery: '',
          userCustomized: false,
          scaleMode: '25.5',
          customScaleInches: '25.50',
          pickupSelector: '3way_std',
          knobLayout: '1v1t',
          fretCount: 22,
        };
        st.tab = 'scorecard';
        notify(`Added ${st.activeGuitar?.name}`);
      } catch (err) {
        notify(`Could not add guitar: ${err.message}`);
      } finally {
        st.loading = false;
        render();
      }
    }

    async function handleSaveGuitarProfile() {
      if (!st.activeGuitarId) return;
      const name = st.editDraft.name.trim();
      if (!name) {
        notify('Guitar name cannot be empty.');
        return;
      }
      st.loading = true;
      render();
      try {
        const curDev = getSelectedDevice();
        const res = await callBenchApi('update_guitar', {
          guitarId: st.activeGuitarId,
          name,
          scaleLengthInches: draftToScaleInches(st.editDraft),
          pickupSelector: st.editDraft.pickupSelector,
          knobLayout: st.editDraft.knobLayout,
          fretCount: st.editDraft.fretCount,
          knownStringSet: st.editDraft.knownStringSet,
          notes: st.editDraft.notes.trim(),
          preferredDeviceUid: curDev?.uid || '',
          preferredChannel: st.selectedChannel,
        });
        if (!res || res.ok === false) throw new Error(res?.error || 'Update failed');
        if (Array.isArray(res.steps)) st.steps = res.steps;
        applyLockerPayload(res.locker, { resetHistorical: false });
        syncEditDraftFromGuitar(st.activeGuitar);
        st.settingsOpen = false;
        notify('Saved guitar settings');
      } catch (err) {
        notify(`Update failed: ${err.message}`);
      } finally {
        st.loading = false;
        render();
      }
    }

    // -----------------------------------------------------------------------
    // Guided Bench Run & Targeted Step Re-Test
    // -----------------------------------------------------------------------

    async function startNewBenchRun() {
      await bootstrapBench({ silent: true });
      if (!st.devices.length) {
        notify('No audio interface detected. Connect your guitar interface and try again.');
        return;
      }
      if (!st.activeGuitarId) {
        st.showAddGuitarForm = true;
        render();
        return;
      }
      st.loading = true;
      render();
      try {
        const curDev = getSelectedDevice();
        const res = await callBenchApi('create_session', {
          guitarId: st.activeGuitarId,
          preferredDeviceUid: curDev?.uid || '',
          preferredChannel: st.selectedChannel,
        });
        if (!res || res.ok === false || !res.runId) {
          throw new Error(res?.error || 'Could not start bench run');
        }
        st.runId = res.runId;
        st.activeRunSteps = [...st.steps];
        st.isPartialRetest = false;
        st.stepIdx = 0;
        st.attempt = 1;
        st.paused = false;
        st.lastResult = null;
        st.errorText = '';
        st.settingsOpen = false;
        st.view = 'running';
        st.loading = false;
        render();
        runCurrentStepAttempt({ isRetry: false });
      } catch (err) {
        st.loading = false;
        render();
        notify(`Could not start check: ${err.message}`);
      }
    }

    async function startPartialStepRetest(runId, stepIds) {
      if (!st.activeGuitarId || !runId || !Array.isArray(stepIds) || !stepIds.length) return;
      if (!st.steps.length) {
        await bootstrapBench({ silent: true });
      }
      const subset = st.steps.filter((s) => stepIds.includes(s.id));
      if (!subset.length) {
        notify('Could not locate step to re-test.');
        return;
      }
      st.loading = true;
      render();
      try {
        const prep = await callBenchApi('prepare_retest', {
          guitarId: st.activeGuitarId,
          runId,
          stepIds: subset.map((s) => s.id),
        });
        if (!prep || prep.ok === false) {
          throw new Error(prep?.error || 'Could not start step re-test');
        }
        st.runId = runId;
        st.activeRunSteps = subset;
        st.isPartialRetest = true;
        st.stepIdx = 0;
        st.attempt = 1;
        st.paused = false;
        st.lastResult = null;
        st.errorText = '';
        st.settingsOpen = false;
        st.view = 'running';
        st.loading = false;
        render();
        runCurrentStepAttempt({ isRetry: false });
      } catch (err) {
        st.loading = false;
        render();
        notify(`Re-test failed: ${err.message}`);
      }
    }

    async function runCurrentStepAttempt({ isRetry = false } = {}) {
      const myToken = ++seqToken;
      clearTimers();

      const spec = currentStepSpec();
      if (!spec) {
        await finishAndScoreSession();
        return;
      }

      st.paused = false;
      st.finishingEarly = false;
      st.s1FlipBlipPlayed = false;
      st.liveSubPhase = spec.id === 's1_shielding_safety' ? 'hands_off' : '';
      st.liveCheckedSlots = [];
      st.errorText = '';
      if (!isRetry) st.lastResult = null;
      st.liveTriggered = spec.triggerMode === 'fixed';
      st.liveRmsDb = -118.0;
      st.liveElapsedSec = 0;
      st.liveTargetSec = spec.durationSec || 6.0;

      const stepPrompt = spec.prompt || spec.standardPrompt || spec.lesPaulPrompt || '';

      if (!isRetry && st.voiceTalkback) {
        st.execPhase = 'speaking';
        render();
        try {
          await callBenchApi('speak', {
            text: `Step ${st.stepIdx + 1}. ${stepPrompt}`,
            rate: 166,
          });
        } catch {}
        if (myToken !== seqToken || st.paused) return;
      }

      if (spec.triggerMode === 'fixed') {
        st.execPhase = 'countdown';
        st.countdownSec = 3;
        render();

        await new Promise((resolve) => {
          countdownTimer = setInterval(() => {
            if (myToken !== seqToken || st.paused) {
              clearInterval(countdownTimer);
              countdownTimer = 0;
              resolve();
              return;
            }
            st.countdownSec -= 1;
            if (st.countdownSec <= 0) {
              clearInterval(countdownTimer);
              countdownTimer = 0;
              resolve();
            } else {
              renderMeterAndBannerOnly();
            }
          }, 880);
        });
        if (myToken !== seqToken || st.paused) return;
      }

      st.execPhase = 'capturing';
      st.lastResult = null;
      render();

      let captureId = '';
      try {
        const g = st.activeGuitar;
        const startRes = await callBenchApi('capture_start', {
          guitarId: st.activeGuitarId,
          runId: st.runId,
          stepId: spec.id,
          attempt: st.attempt,
          deviceId: st.selectedDeviceId,
          channel: st.selectedChannel,
          controlStyle: g?.controlStyle || 'standard',
          pickupSelector: g?.pickupSelector || '3way_std',
          knobLayout: g?.knobLayout || '1v1t',
          fretCount: g?.fretCount || 22,
          scaleLengthInches: Number(g?.scaleLengthInches || 25.5),
          knownStringSet: g?.knownStringSet || 'auto',
        });
        if (!startRes || startRes.ok === false) {
          throw new Error(startRes?.error || 'Could not start audio capture');
        }
        captureId = startRes.captureId || '';
      } catch (err) {
        if (myToken !== seqToken) return;
        st.execPhase = 'error';
        st.errorText = err.message;
        render();
        return;
      }

      statusPollTimer = setInterval(async () => {
        if (myToken !== seqToken || st.paused) {
          clearTimers();
          return;
        }
        try {
          const poll = await callBenchApi('capture_status', {});
          if (myToken !== seqToken || st.paused) return;
          const cap = poll?.capture;
          if (!cap || (captureId && cap.captureId && cap.captureId !== captureId)) return;

          if (typeof cap.rmsDb === 'number') st.liveRmsDb = cap.rmsDb;
          if (typeof cap.peakDb === 'number') st.livePeakDb = cap.peakDb;
          st.liveTriggered = Boolean(cap.triggered);
          st.liveElapsedSec = cap.elapsedSec || 0;
          st.liveTargetSec = cap.targetSec || spec.durationSec || 6.0;
          if (typeof cap.subPhase === 'string') {
            if (
              spec.id === 's1_shielding_safety' &&
              cap.subPhase === 'touch_strings' &&
              !st.s1FlipBlipPlayed
            ) {
              st.s1FlipBlipPlayed = true;
              if (st.voiceTalkback) playSoftFlipBlip();
            }
            st.liveSubPhase = cap.subPhase;
          }
          if (Array.isArray(cap.checkedSlots)) {
            st.liveCheckedSlots = cap.checkedSlots;
          }

          if (cap.running) {
            renderMeterAndBannerOnly();
            return;
          }

          clearTimers();

          if (cap.phase === 'cancelled') {
            st.execPhase = 'paused';
            render();
            return;
          }

          if (cap.phase === 'error' || !cap.result) {
            st.execPhase = 'error';
            st.errorText = cap.error || 'Audio capture encountered an issue.';
            render();
            return;
          }

          await handleStepValidationVerdict(cap.result, myToken);
        } catch (err) {
          console.error('Telemetry poll error:', err);
        }
      }, 140);
    }

    async function finishCurrentCaptureEarly() {
      if (st.execPhase !== 'capturing' || st.finishingEarly) return;
      st.finishingEarly = true;
      renderMeterAndBannerOnly();
      try {
        await callBenchApi('capture_finish', {});
      } catch {}
    }

    async function handleStepValidationVerdict(result, myToken) {
      if (myToken !== seqToken) return;
      st.finishingEarly = false;
      st.lastResult = result;

      if (result.valid) {
        const spec = currentStepSpec();
        if (spec && Array.isArray(spec.slotLabels)) {
          st.liveCheckedSlots = spec.slotLabels.map((_, idx) => idx);
        }
        st.execPhase = 'passed';
        render();
        if (st.voiceTalkback) {
          callBenchApi('speak', { text: 'Captured.', rate: 178 }).catch(() => {});
        }
        setTimeout(() => {
          if (myToken !== seqToken || st.paused) return;
          advanceToNextStep();
        }, 1250);
        return;
      }

      if (st.attempt < 3) {
        const nextTry = st.attempt + 1;
        st.execPhase = 'retry_wait';
        st.retryCountdownSec = 3;
        render();

        if (st.voiceTalkback && result.retryPrompt) {
          try {
            await callBenchApi('speak', {
              text: result.retryPrompt,
              rate: 166,
            });
          } catch {}
          if (myToken !== seqToken || st.paused) return;
        }

        countdownTimer = setInterval(() => {
          if (myToken !== seqToken || st.paused) {
            clearInterval(countdownTimer);
            countdownTimer = 0;
            return;
          }
          st.retryCountdownSec -= 1;
          if (st.retryCountdownSec <= 0) {
            clearInterval(countdownTimer);
            countdownTimer = 0;
            st.attempt = nextTry;
            runCurrentStepAttempt({ isRetry: true });
          } else {
            renderMeterAndBannerOnly();
          }
        }, 1000);
      } else {
        st.execPhase = 'retry_exhausted';
        render();
        if (st.voiceTalkback) {
          callBenchApi('speak', {
            text: 'Moving to the next step.',
            rate: 170,
          }).catch(() => {});
        }
        setTimeout(() => {
          if (myToken !== seqToken || st.paused) return;
          advanceToNextStep();
        }, 1800);
      }
    }

    function advanceToNextStep() {
      seqToken++;
      clearTimers();
      if (st.stepIdx + 1 < st.activeRunSteps.length) {
        st.stepIdx += 1;
        st.attempt = 1;
        st.lastResult = null;
        runCurrentStepAttempt({ isRetry: false });
      } else {
        finishAndScoreSession();
      }
    }

    async function pauseOrResumeStep() {
      if (!st.paused) {
        seqToken++;
        clearTimers();
        st.paused = true;
        st.execPhase = 'paused';
        render();
        try {
          await callBenchApi('capture_cancel', {});
        } catch {}
      } else {
        st.paused = false;
        runCurrentStepAttempt({ isRetry: st.attempt > 1 && Boolean(st.lastResult) });
      }
    }

    async function redoCurrentStep() {
      seqToken++;
      clearTimers();
      try {
        await callBenchApi('capture_cancel', {});
      } catch {}
      st.attempt = 1;
      st.lastResult = null;
      st.paused = false;
      runCurrentStepAttempt({ isRetry: false });
    }

    async function finishAndScoreSession() {
      seqToken++;
      clearTimers();
      try {
        await callBenchApi('capture_cancel', {});
      } catch {}
      if (!st.runId) return;

      st.scoring = true;
      render();
      try {
        const g = st.activeGuitar;
        const res = await callBenchApi('score', {
          guitarId: st.activeGuitarId,
          runId: st.runId,
          guitarName: g?.name || 'Electric Guitar',
          controlStyle: g?.controlStyle || 'standard',
          pickupSelector: g?.pickupSelector || '3way_std',
          knobLayout: g?.knobLayout || '1v1t',
          fretCount: g?.fretCount || 22,
          scaleLengthInches: Number(g?.scaleLengthInches || 25.5),
          knownStringSet: g?.knownStringSet || 'auto',
        });
        if (!res || res.ok === false || !res.scorecard) {
          throw new Error(res?.error || 'Could not score bench check');
        }
        if (res.locker) {
          applyLockerPayload(res.locker);
        } else {
          st.latestScorecard = res.scorecard;
        }
        st.isPartialRetest = false;
        st.view = 'guitar';
        st.tab = 'scorecard';
      } catch (err) {
        notify(`Scoring failed: ${err.message}`);
      } finally {
        st.scoring = false;
        render();
      }
    }

    async function handleResolveRun(runId, resolutionAction, changeNote = '') {
      if (!st.activeGuitarId || !runId) return;
      st.loading = true;
      render();
      try {
        const res = await callBenchApi('resolve_run', {
          guitarId: st.activeGuitarId,
          runId,
          resolutionAction,
          changeNote,
        });
        if (!res || res.ok === false) throw new Error(res?.error || 'Could not update run');
        applyLockerPayload(res.locker);
        if (resolutionAction === 'discard') {
          notify('Run discarded');
        } else if (resolutionAction === 'confirm_change') {
          notify('Saved guitar change');
        } else if (resolutionAction === 'restore') {
          notify('Run restored');
        }
      } catch (err) {
        notify(`Update failed: ${err.message}`);
      } finally {
        st.loading = false;
        render();
      }
    }

    async function loadSpecificRunView(runId) {
      if (!runId || !st.activeGuitarId) return;
      if (runId === st.latestRun?.runId) {
        st.viewingHistoricalRunId = '';
        st.viewingRunMeta = null;
        st.viewingScorecard = null;
        st.viewingDriftReport = null;
        st.tab = 'scorecard';
        render();
        return;
      }
      st.loading = true;
      render();
      try {
        const res = await callBenchApi('load', {
          guitarId: st.activeGuitarId,
          runId,
        });
        if (!res || res.ok === false || !res.scorecard) {
          throw new Error(res?.error || 'Could not load run');
        }
        st.viewingHistoricalRunId = runId;
        st.viewingRunMeta = res.runMeta || null;
        st.viewingScorecard = res.scorecard;
        st.viewingDriftReport = res.driftReport || null;
        autoExpandAttentionMetrics(res.scorecard);
        st.tab = 'scorecard';
      } catch (err) {
        notify(`Load failed: ${err.message}`);
      } finally {
        st.loading = false;
        render();
      }
    }

    function autoExpandAttentionMetrics(sc) {
      const next = {};
      for (const m of sc?.metrics || []) {
        if (m.status === 'Attention') next[m.number] = true;
      }
      st.expandedMetrics = next;
    }

    // -----------------------------------------------------------------------
    // Topbar Guitar Selector
    // -----------------------------------------------------------------------

    function renderTopbarGuitarPicker() {
      if (!topbarGuitarSlotEl) return;

      if (!st.guitars.length && !st.activeGuitar) {
        topbarGuitarSlotEl.innerHTML = '';
        return;
      }

      const gSummary =
        st.guitars.find((g) => g.id === st.activeGuitarId) ||
        (st.activeGuitar
          ? {
              id: st.activeGuitar.id,
              name: st.activeGuitar.name,
              scaleLengthInches: st.activeGuitar.scaleLengthInches,
              latestRunNumber: st.latestRun?.runNumber || 0,
              pendingDriftReview: Boolean(
                st.latestRun?.hasMeaningfulDrift && st.latestRun?.resolution === 'needs_review'
              ),
            }
          : null);

      const dotCls = !gSummary?.latestRunNumber
        ? 'guitar-picker-btn__dot guitar-picker-btn__dot--empty'
        : gSummary.pendingDriftReview
          ? 'guitar-picker-btn__dot guitar-picker-btn__dot--drift'
          : 'guitar-picker-btn__dot';

      const runPillHtml =
        gSummary && gSummary.latestRunNumber > 0
          ? `<span class="guitar-picker-btn__run">Run #${gSummary.latestRunNumber}</span>`
          : '';

      const itemsHtml = st.guitars
        .map((g) => {
          const isAct = g.id === st.activeGuitarId;
          const runTxt = g.latestRunNumber > 0 ? `Run #${g.latestRunNumber}` : 'Not measured yet';
          return `
            <button type="button" class="guitar-picker-item ${isAct ? 'active' : ''}" data-gp-select="${esc(g.id)}">
              <div>
                <div class="guitar-picker-item__name">${esc(g.name)}</div>
                <div class="guitar-picker-item__meta">${Number(g.scaleLengthInches || 25.5).toFixed(2)}&Prime; &bull; ${runTxt}</div>
              </div>
              <span style="color:var(--brass-bright);font-weight:700;">${isAct ? '&#10003;' : ''}</span>
            </button>
          `;
        })
        .join('');

      topbarGuitarSlotEl.innerHTML = `
        <button type="button" class="guitar-picker-btn" data-gp-toggle="1">
          <span class="${dotCls}"></span>
          <span>${esc(gSummary?.name || 'Select Guitar')}</span>
          ${runPillHtml}
          <span style="font-size:10px;color:var(--cream-faint-dark);">&#9662;</span>
        </button>
        ${
          st.guitarMenuOpen
            ? `
              <div class="guitar-picker-menu" role="menu">
                ${itemsHtml}
                <button type="button" class="guitar-picker-add-btn" data-gp-add="1">
                  + Add Guitar…
                </button>
              </div>
            `
            : ''
        }
      `;
    }

    if (topbarGuitarSlotEl) {
      topbarGuitarSlotEl.addEventListener('click', (e) => {
        e.stopPropagation();
        if (e.target.closest('[data-gp-focus-add]')) {
          st.showAddGuitarForm = true;
          st.view = 'guitar';
          render();
          const inp = rootEl.querySelector('#bench-add-name');
          if (inp) inp.focus();
          return;
        }
        if (e.target.closest('[data-gp-toggle]')) {
          st.guitarMenuOpen = !st.guitarMenuOpen;
          renderTopbarGuitarPicker();
          return;
        }
        const sel = e.target.closest('[data-gp-select]');
        if (sel) {
          handleSelectGuitar(sel.getAttribute('data-gp-select'));
          return;
        }
        if (e.target.closest('[data-gp-add]')) {
          st.guitarMenuOpen = false;
          st.showAddGuitarForm = true;
          st.settingsOpen = false;
          st.view = 'guitar';
          renderTopbarGuitarPicker();
          render();
          const inp = rootEl.querySelector('#bench-add-name');
          if (inp) inp.focus();
        }
      });

      document.addEventListener('click', (e) => {
        if (st.guitarMenuOpen && !topbarGuitarSlotEl.contains(e.target)) {
          st.guitarMenuOpen = false;
          renderTopbarGuitarPicker();
        }
      });
    }

    // -----------------------------------------------------------------------
    // Live Meter & Slot Check-Off Partial DOM Updater
    // -----------------------------------------------------------------------

    function buildPhaseStatusLabel(spec) {
      if (st.scoring) return 'Building scorecard…';
      if (st.finishingEarly) return 'Checking captured notes…';
      if (st.paused || st.execPhase === 'paused') return 'Paused — click Resume when ready';
      if (st.execPhase === 'speaking') return 'Voice guide…';
      if (st.execPhase === 'countdown') return `Starting in ${st.countdownSec}…`;
      if (st.execPhase === 'capturing') {
        if (
          (spec?.triggerMode === 'onset' || spec?.triggerMode === 'event_notes') &&
          !st.liveTriggered
        ) {
          return 'Waiting for first note…';
        }
        if (spec?.triggerMode === 'event_notes') {
          const doneCnt = st.liveCheckedSlots.length;
          const totCnt = Array.isArray(spec.slotLabels) ? spec.slotLabels.length : 0;
          return `Listening — ${doneCnt} of ${totCnt} checked`;
        }
        return `Listening • ${st.liveElapsedSec.toFixed(1)}s / ${st.liveTargetSec.toFixed(1)}s`;
      }
      if (st.execPhase === 'passed') return 'Step complete';
      if (st.execPhase === 'retry_wait') {
        return `Try ${st.attempt + 1} of 3 starts in ${st.retryCountdownSec}s…`;
      }
      if (st.execPhase === 'retry_exhausted') return 'Advancing to next step…';
      if (st.execPhase === 'error') return 'Audio input issue';
      return 'Ready';
    }

    function renderSlotsPillsInnerHtml(spec) {
      const labels = Array.isArray(spec?.slotLabels) ? spec.slotLabels : [];
      if (!labels.length) return '';
      const checkedSet = new Set(st.liveCheckedSlots || []);
      let nextUncheckedAssigned = false;
      return labels
        .map((lbl, idx) => {
          const isChecked = checkedSet.has(idx);
          let cls = 'bench-slot-pill';
          let icon = '';
          if (isChecked) {
            cls += ' bench-slot-pill--checked';
            icon = '<span>&#10003;</span>';
          } else if (!nextUncheckedAssigned && spec.triggerMode === 'event_notes') {
            nextUncheckedAssigned = true;
            cls += ' bench-slot-pill--next';
            icon = '<span>&#9679;</span>';
          }
          return `<span class="${cls}">${icon}<span>${esc(lbl)}</span></span>`;
        })
        .join('');
    }

    function renderMeterAndBannerOnly() {
      const spec = currentStepSpec();
      const phaseEl = rootEl.querySelector('#bench-phase-lbl');
      const vuEl = rootEl.querySelector('#bench-vu-fill');
      const retryCdEl = rootEl.querySelector('#bench-retry-cd');
      const slotsGridEl = rootEl.querySelector('#bench-slots-grid');
      const slotsCountEl = rootEl.querySelector('#bench-slots-count');
      const s1CueEl = rootEl.querySelector('#bench-s1-cue');
      const finishBtnEl = rootEl.querySelector('#bench-finish-early-btn');

      if (phaseEl) phaseEl.textContent = buildPhaseStatusLabel(spec);
      if (vuEl) vuEl.style.width = `${dbToMeterPct(st.liveRmsDb).toFixed(1)}%`;
      if (retryCdEl) {
        retryCdEl.textContent = `Try ${st.attempt + 1} in ${st.retryCountdownSec}s`;
      }
      if (slotsGridEl && spec) {
        slotsGridEl.innerHTML = renderSlotsPillsInnerHtml(spec);
      }
      if (slotsCountEl && spec && Array.isArray(spec.slotLabels)) {
        slotsCountEl.textContent = `${st.liveCheckedSlots.length} of ${spec.slotLabels.length}`;
      }
      if (s1CueEl && spec?.id === 's1_shielding_safety') {
        const isTouch = st.liveSubPhase === 'touch_strings';
        s1CueEl.className = isTouch ? 'bench-s1-cue bench-s1-cue--touch' : 'bench-s1-cue';
        s1CueEl.textContent = isTouch
          ? 'NOW REST PALM FLAT ON ALL 6 STRINGS'
          : 'KEEP BOTH HANDS OFF THE GUITAR (0 – 3.5s)';
      }
      if (finishBtnEl) {
        const showFinish =
          st.execPhase === 'capturing' &&
          st.liveTriggered &&
          (spec?.triggerMode === 'event_notes' || spec?.triggerMode === 'onset');
        finishBtnEl.classList.toggle('hidden', !showFinish);
        finishBtnEl.disabled = st.finishingEarly;
        finishBtnEl.textContent = st.finishingEarly ? 'Checking…' : 'Done \u2713';
      }
    }

    // -----------------------------------------------------------------------
    // Compact Single-Line Audio Strip & Spec Selectors
    // -----------------------------------------------------------------------

    function renderCompactAudioStripHtml() {
      const curDev = getSelectedDevice();
      const maxCh = curDev ? Math.max(1, curDev.inputChannels || 1) : 2;
      const chOptions = [];
      for (let ch = 1; ch <= maxCh; ch++) {
        const isSug = curDev && ch === curDev.suggestedChannel;
        const lbl = isSug
          ? cleanChannelDisplay(curDev.suggestedChannelLabel) || `Channel ${ch} (Guitar DI)`
          : `Channel ${ch}`;
        chOptions.push(
          `<option value="${ch}" ${ch === st.selectedChannel ? 'selected' : ''}>${esc(lbl)}</option>`
        );
      }

      const devOptions = st.devices.length
        ? st.devices
            .map(
              (d) =>
                `<option value="${esc(d.id)}" ${String(d.id) === String(st.selectedDeviceId) ? 'selected' : ''}>${esc(d.name)}</option>`
            )
            .join('')
        : `<option value="">${st.loading ? 'Scanning audio inputs…' : 'No audio input found'}</option>`;

      const builtInWarn =
        curDev && curDev.isBuiltInMic
          ? `<div class="bench-warn-note" style="margin-top:6px;">Selected input looks like a microphone. Choose your guitar interface input for accurate pickup &amp; control measurements.</div>`
          : '';

      return `
        <div>
          <div class="bench-audio-strip">
            <span class="bench-audio-strip__lbl">Input</span>
            <select id="bench-dev-sel" class="bench-select" aria-label="Audio interface" ${st.loading ? 'disabled' : ''}>
              ${devOptions}
            </select>
            <select id="bench-ch-sel" class="bench-select" aria-label="Input channel" ${st.loading ? 'disabled' : ''}>
              ${chOptions.join('')}
            </select>
            <button type="button" class="pill-action-btn ${st.voiceTalkback ? 'pill-action-btn--gold' : ''}" data-bench-act="toggle-voice-quick">
              ${st.voiceTalkback ? '\uD83D\uDD0A Voice Guide' : '\uD83D\uDD07 Silent'}
            </button>
          </div>
          ${builtInWarn}
        </div>
      `;
    }

    function renderHardwareSelectorsHtml(prefix, draft) {
      return `
        <div style="display:flex;flex-direction:column;gap:10px;padding-top:4px;">
          <div class="bench-field">
            <span class="bench-label">Scale Length</span>
            <div class="bench-seg">
              <button type="button" class="bench-seg-btn ${draft.scaleMode === '24.75' ? 'active' : ''}" data-bench-act="${prefix}-set-scale" data-val="24.75">24.75&Prime;</button>
              <button type="button" class="bench-seg-btn ${draft.scaleMode === '25.5' ? 'active' : ''}" data-bench-act="${prefix}-set-scale" data-val="25.5">25.5&Prime;</button>
              <button type="button" class="bench-seg-btn ${draft.scaleMode === '25.0' ? 'active' : ''}" data-bench-act="${prefix}-set-scale" data-val="25.0">25.0&Prime;</button>
              <button type="button" class="bench-seg-btn ${draft.scaleMode === '24.0' ? 'active' : ''}" data-bench-act="${prefix}-set-scale" data-val="24.0">24.0&Prime;</button>
              <button type="button" class="bench-seg-btn ${draft.scaleMode === 'custom' ? 'active' : ''}" data-bench-act="${prefix}-set-scale" data-val="custom">Custom</button>
            </div>
            ${
              draft.scaleMode === 'custom'
                ? `<input id="bench-${prefix}-custom-scale" type="number" step="0.01" min="20" max="30" class="bench-input" value="${esc(draft.customScaleInches)}" placeholder="Inches (e.g. 24.594)" style="margin-top:5px;" />`
                : ''
            }
          </div>

          <div class="bench-field">
            <span class="bench-label">Pickup Switch</span>
            <div class="bench-seg" style="flex-wrap:wrap;">
              <button type="button" class="bench-seg-btn ${draft.pickupSelector === '3way_lp' ? 'active' : ''}" data-bench-act="${prefix}-set-sel" data-val="3way_lp">Rhythm / Treble</button>
              <button type="button" class="bench-seg-btn ${draft.pickupSelector === '3way_std' ? 'active' : ''}" data-bench-act="${prefix}-set-sel" data-val="3way_std">Bridge / Neck 3-Way</button>
              <button type="button" class="bench-seg-btn ${draft.pickupSelector === '5way_strat' ? 'active' : ''}" data-bench-act="${prefix}-set-sel" data-val="5way_strat">5-Way Blade</button>
              <button type="button" class="bench-seg-btn ${draft.pickupSelector === 'single_pickup' ? 'active' : ''}" data-bench-act="${prefix}-set-sel" data-val="single_pickup">Single Pickup</button>
            </div>
          </div>

          <div class="bench-field">
            <span class="bench-label">Controls</span>
            <div class="bench-seg" style="flex-wrap:wrap;">
              <button type="button" class="bench-seg-btn ${draft.knobLayout === '2v2t' ? 'active' : ''}" data-bench-act="${prefix}-set-knobs" data-val="2v2t">2 Vol, 2 Tone</button>
              <button type="button" class="bench-seg-btn ${draft.knobLayout === '1v1t' ? 'active' : ''}" data-bench-act="${prefix}-set-knobs" data-val="1v1t">1 Vol, 1 Tone</button>
              <button type="button" class="bench-seg-btn ${draft.knobLayout === '1v2t_strat_vintage' ? 'active' : ''}" data-bench-act="${prefix}-set-knobs" data-val="1v2t_strat_vintage">Strat (Neck/Mid Tone)</button>
              <button type="button" class="bench-seg-btn ${draft.knobLayout === '1v2t_strat_modern' ? 'active' : ''}" data-bench-act="${prefix}-set-knobs" data-val="1v2t_strat_modern">Strat (Bridge Tone)</button>
              <button type="button" class="bench-seg-btn ${draft.knobLayout === '1v0t' ? 'active' : ''}" data-bench-act="${prefix}-set-knobs" data-val="1v0t">1 Vol Only</button>
            </div>
          </div>

          <div class="bench-field">
            <span class="bench-label">Frets</span>
            <div class="bench-seg">
              <button type="button" class="bench-seg-btn ${Number(draft.fretCount) === 20 ? 'active' : ''}" data-bench-act="${prefix}-set-frets" data-val="20">20</button>
              <button type="button" class="bench-seg-btn ${Number(draft.fretCount) === 21 ? 'active' : ''}" data-bench-act="${prefix}-set-frets" data-val="21">21</button>
              <button type="button" class="bench-seg-btn ${Number(draft.fretCount) === 22 ? 'active' : ''}" data-bench-act="${prefix}-set-frets" data-val="22">22</button>
              <button type="button" class="bench-seg-btn ${Number(draft.fretCount) === 24 ? 'active' : ''}" data-bench-act="${prefix}-set-frets" data-val="24">24</button>
            </div>
          </div>
        </div>
      `;
    }

    function buildAddSpecBarInnerHtml() {
      const d = st.addDraft;
      if (st.lookupPending) {
        return `
          <span style="display:inline-flex;align-items:center;gap:7px;">
            <span class="filament-dot filament-dot--pulse"></span>
            <span>Looking up specs for <strong>${esc(d.name.trim())}</strong>…</span>
          </span>
          <button type="button" class="bench-link-btn" data-bench-act="toggle-add-customize">
            ${st.addCustomizeOpen ? 'Hide' : 'Customize'}
          </button>
        `;
      }
      const summary = formatSpecsLine({
        scaleLengthInches: draftToScaleInches(d),
        pickupSelector: d.pickupSelector,
        knobLayout: d.knobLayout,
        fretCount: d.fretCount,
      });
      if (d.lookupDone && !d.matched && !d.userCustomized) {
        return `
          <span>Model not found &mdash; choose your guitar's specs below:</span>
          <button type="button" class="bench-link-btn" data-bench-act="toggle-add-customize">
            ${st.addCustomizeOpen ? 'Hide' : 'Customize'}
          </button>
        `;
      }
      const prefix = d.userCustomized
        ? 'Custom specs:'
        : d.matchedLabel
          ? `${d.matchedLabel}:`
          : 'Specs:';
      return `
        <span>${esc(prefix)} <strong>${esc(summary)}</strong></span>
        <button type="button" class="bench-link-btn" data-bench-act="toggle-add-customize">
          ${st.addCustomizeOpen ? 'Hide' : 'Customize'}
        </button>
      `;
    }

    function addSpecBarClass() {
      const d = st.addDraft;
      if (st.lookupPending) return 'bench-spec-line';
      if (!st.addCustomizeOpen && (!d.name.trim() || (!d.lookupDone && !d.userCustomized))) {
        return 'bench-spec-line hidden';
      }
      return d.matched && !d.userCustomized
        ? 'bench-spec-line bench-spec-line--matched'
        : 'bench-spec-line';
    }

    function updateAddGuitarPreviewInPlace() {
      const barEl = rootEl.querySelector('#bench-add-spec-bar');
      const wrapEl = rootEl.querySelector('#bench-add-customizer-wrap');
      if (barEl) {
        barEl.className = addSpecBarClass();
        barEl.innerHTML = buildAddSpecBarInnerHtml();
      }
      if (wrapEl) {
        wrapEl.innerHTML = st.addCustomizeOpen ? renderHardwareSelectorsHtml('add', st.addDraft) : '';
      }
    }

    function renderAddGuitarView() {
      const d = st.addDraft;
      const specBarCls = addSpecBarClass();

      return `
        <div class="bench-scroll">
          <div class="bench-modal-card">
            <div class="bench-controls-row" style="padding-top:0;">
              <div>
                <h3 style="margin:0;font-family:var(--font-display);font-size:20px;color:var(--paper-sheet);">
                  Add Your Guitar
                </h3>
                <div style="font-size:12.5px;color:var(--cream-muted-dark);margin-top:3px;">
                  Enter your make &amp; model—AmpTailor adapts every test step to your guitar's controls.
                </div>
              </div>
              ${
                st.activeGuitar
                  ? `<button type="button" class="pill-action-btn" data-bench-act="cancel-add-guitar">Cancel</button>`
                  : ''
              }
            </div>

            <div class="bench-field">
              <label class="bench-label" for="bench-add-name"><span>Guitar Make &amp; Model</span></label>
              <div style="display:flex;gap:8px;align-items:center;">
                <input
                  id="bench-add-name"
                  type="text"
                  class="bench-input"
                  style="flex:1;"
                  maxlength="80"
                  value="${esc(d.name)}"
                  placeholder="e.g. Epiphone Slash Les Paul, Fender Stratocaster, PRS Custom 24"
                  autocomplete="off"
                />
                <button
                  id="bench-lookup-btn"
                  type="button"
                  class="pill-action-btn"
                  data-bench-act="trigger-lookup"
                  ${st.lookupPending || st.loading ? 'disabled' : ''}
                >
                  ${st.lookupPending ? 'Looking up…' : 'Look Up'}
                </button>
              </div>
            </div>

            <div id="bench-add-spec-bar" class="${specBarCls}">
              ${buildAddSpecBarInnerHtml()}
            </div>

            <div id="bench-add-customizer-wrap">
              ${st.addCustomizeOpen ? renderHardwareSelectorsHtml('add', d) : ''}
            </div>

            <button type="button" class="brass-cta-btn" data-bench-act="submit-add-guitar" ${st.loading ? 'disabled' : ''}>
              <span>Add Guitar</span>
            </button>
          </div>
        </div>
      `;
    }

    function renderSettingsDrawerHtml() {
      if (!st.settingsOpen || !st.activeGuitar) return '';
      const d = st.editDraft;
      return `
        <div class="bench-settings-drawer">
          <div class="bench-controls-row" style="padding-top:0;">
            <span class="bench-label">Audio Input &amp; Guitar Settings</span>
            <div class="bench-controls-group">
              <button type="button" class="pill-action-btn" data-bench-act="open-add-guitar">
                + Add Another Guitar…
              </button>
              <button type="button" class="pill-action-btn" data-bench-act="toggle-settings">
                Close
              </button>
            </div>
          </div>

          ${renderCompactAudioStripHtml()}

          <div class="bench-field-grid">
            <div class="bench-field">
              <label class="bench-label" for="bench-edit-name"><span>Guitar Make &amp; Model</span></label>
              <input id="bench-edit-name" type="text" class="bench-input" maxlength="80" value="${esc(d.name)}" autocomplete="off" />
            </div>
            <div class="bench-field">
              <span class="bench-label">Known String Gauge</span>
              <div class="bench-seg">
                <button type="button" class="bench-seg-btn ${d.knownStringSet === 'auto' ? 'active' : ''}" data-bench-act="edit-set-gauge" data-val="auto">Auto</button>
                <button type="button" class="bench-seg-btn ${d.knownStringSet === '009' ? 'active' : ''}" data-bench-act="edit-set-gauge" data-val="009">.009</button>
                <button type="button" class="bench-seg-btn ${d.knownStringSet === '010' ? 'active' : ''}" data-bench-act="edit-set-gauge" data-val="010">.010</button>
                <button type="button" class="bench-seg-btn ${d.knownStringSet === '011' ? 'active' : ''}" data-bench-act="edit-set-gauge" data-val="011">.011</button>
              </div>
            </div>
          </div>

          ${renderHardwareSelectorsHtml('edit', d)}

          <div class="bench-field">
            <label class="bench-label" for="bench-edit-notes"><span>Notes (Optional)</span></label>
            <input id="bench-edit-notes" type="text" class="bench-input" maxlength="240" value="${esc(d.notes)}" placeholder="Pickups, setup, or string notes…" autocomplete="off" />
          </div>

          <div class="bench-controls-row" style="padding-top:2px;">
            <button type="button" class="pill-action-btn pill-action-btn--gold" data-bench-act="save-guitar-profile" ${st.loading ? 'disabled' : ''}>
              Save Settings
            </button>
          </div>
        </div>
      `;
    }

    function renderChangesBannerHtml(runMeta, driftReport) {
      if (!runMeta || !driftReport) return '';
      const prevNum = driftReport.comparedAgainstRunNumber || Math.max(1, (runMeta.runNumber || 2) - 1);

      if (driftReport.hasMeaningfulDrift && runMeta.resolution === 'needs_review') {
        const flagged = Array.isArray(driftReport.flaggedStepIds) ? driftReport.flaggedStepIds : [];
        const itemsHtml = (driftReport.driftItems || [])
          .map((item) => {
            const isSetup = item.presetImpact === 'setup_only';
            const tagCls = isSetup
              ? 'bench-impact-pill bench-impact-pill--setup_only'
              : 'bench-impact-pill bench-impact-pill--medium';
            const tagText = isSetup ? 'Setup Only' : 'Affects Presets';
            return `
              <div class="bench-drift-item">
                <div class="bench-drift-item__top">
                  <span class="bench-drift-item__title">${esc(item.title)}</span>
                  <span class="${tagCls}">${tagText}</span>
                </div>
                <div class="bench-drift-item__vals">
                  Run #${prevNum}: ${esc(item.prevDisplay)} &rarr; Run #${runMeta.runNumber}: ${esc(item.newDisplay)}
                </div>
              </div>
            `;
          })
          .join('');

        const confirmBoxHtml = st.showConfirmChangeBox
          ? `
            <div class="bench-confirm-box">
              <input
                id="bench-confirm-note"
                type="text"
                class="bench-input"
                maxlength="200"
                value="${esc(st.confirmChangeNote)}"
                placeholder="What changed? (e.g. fresh strings, '50s wiring, adjusted saddles)"
              />
              <div class="bench-controls-group">
                <button type="button" class="pill-action-btn pill-action-btn--gold" data-bench-act="submit-confirm-change" data-run-id="${esc(runMeta.runId)}">
                  Save
                </button>
                <button type="button" class="pill-action-btn" data-bench-act="toggle-confirm-box">
                  Cancel
                </button>
              </div>
            </div>
          `
          : '';

        return `
          <div class="bench-drift-card">
            <div>
              <h4 class="bench-drift-card__title">Changes Detected Since Run #${prevNum}</h4>
              <p class="bench-drift-card__lead">
                Did something change on the guitar, or was there a slip during the test?
              </p>
            </div>

            <div class="bench-drift-list">${itemsHtml}</div>

            ${confirmBoxHtml}

            <div class="bench-drift-actions">
              <button type="button" class="pill-action-btn pill-action-btn--gold" data-bench-act="discuss-drift-chat">
                Ask AmpTailor
              </button>
              ${
                flagged.length > 0
                  ? `<button type="button" class="pill-action-btn pill-action-btn--accent" data-bench-act="retest-flagged" data-run-id="${esc(runMeta.runId)}">
                      Re-Test Step (${flagged.length})
                    </button>`
                  : ''
              }
              <button type="button" class="pill-action-btn" data-bench-act="toggle-confirm-box">
                Guitar Changed
              </button>
            </div>
          </div>
        `;
      }

      if (runMeta.resolution === 'change_confirmed' && runMeta.changeNote) {
        return `
          <div class="bench-note-bar">
            <span><strong>Guitar update:</strong> ${esc(runMeta.changeNote)}</span>
          </div>
        `;
      }

      return '';
    }

    function renderZeroRunsBodyHtml() {
      const stepCnt = st.steps.length || 11;
      return `
        <div class="bench-scroll">
          <div class="bench-panel" style="padding:18px;gap:14px;">
            ${renderCompactAudioStripHtml()}
            <div style="font-size:13px;line-height:1.54;color:var(--cream-muted-dark);">
              Guided ~2-minute check (${stepCnt} steps) measuring neck sustain, dead spots, controls, pickup resonance, string gauge, nut return, and intonation.
            </div>
            <button
              type="button"
              class="brass-cta-btn"
              data-bench-act="begin-run"
              ${st.loading || !st.devices.length ? 'disabled' : ''}
            >
              <span>${st.loading ? 'Preparing…' : 'Run Bench Check (~2 min)'}</span>
            </button>
          </div>
        </div>
      `;
    }

    function renderScorecardTabHtml() {
      const isHistorical =
        Boolean(st.viewingHistoricalRunId) &&
        st.viewingHistoricalRunId !== (st.latestRun?.runId || '');
      const sc = isHistorical ? st.viewingScorecard : st.latestScorecard;
      const runMeta = isHistorical ? st.viewingRunMeta : st.latestRun;
      const driftRep = isHistorical ? st.viewingDriftReport : st.latestDriftReport;

      if (!sc) {
        return renderZeroRunsBodyHtml();
      }

      const groups = [
        'Neck & Wood Resonance',
        'Electronics & Contact Health',
        'Strings, Nut & Setup',
      ];

      const groupsHtml = groups
        .map((grp) => {
          const items = (sc.metrics || []).filter((m) => m.group === grp);
          if (!items.length) return '';
          const cards = items
            .map((m) => {
              const statusKey = String(m.status || 'Inconclusive').toLowerCase();
              const statusBadgeHtml =
                statusKey === 'attention'
                  ? `<span class="bench-badge bench-badge--attention">Attention</span>`
                  : statusKey === 'inconclusive'
                    ? `<span class="bench-badge bench-badge--inconclusive">Inconclusive</span>`
                    : '';
              const pinCls =
                statusKey === 'healthy'
                  ? 'bench-range-pin--healthy'
                  : statusKey === 'attention'
                    ? 'bench-range-pin--attention'
                    : '';
              const sweetLeft = Math.max(0, Math.min(95, Number(m.sweetSpotStartPct || 40)));
              const sweetWidth = Math.max(
                4,
                Math.min(100 - sweetLeft, Number(m.sweetSpotEndPct || 90) - sweetLeft)
              );
              const pinPos = Math.max(3, Math.min(97, Number(m.barPercent || 50)));
              const isOpen = Boolean(st.expandedMetrics[m.number]);

              return `
                <div class="bench-metric-card" data-bench-act="toggle-metric" data-metric-num="${m.number}">
                  <div class="bench-metric-card__top">
                    <span class="bench-metric-card__name">
                      <span class="bench-metric-card__num">${m.number}.</span>${esc(m.title)}
                    </span>
                    ${statusBadgeHtml}
                  </div>
                  <div class="bench-metric-card__val">${esc(m.measuredValue)}</div>
                  <div class="bench-range-wrap">
                    <div class="bench-range-bar">
                      <div class="bench-range-sweet" style="left:${sweetLeft}%;width:${sweetWidth}%;"></div>
                      <div class="bench-range-pin ${pinCls}" style="left:${pinPos}%;"></div>
                    </div>
                    <div class="bench-range-caption">
                      <span>${esc(m.typicalRangeLabel)}</span>
                    </div>
                  </div>
                  ${isOpen ? `<p class="bench-metric-explain">${esc(m.explanation)}</p>` : ''}
                </div>
              `;
            })
            .join('');

          return `
            <div class="bench-group-sec">
              <h4 class="bench-group-title">${esc(grp)}</h4>
              ${cards}
            </div>
          `;
        })
        .join('');

      const totalCount = Array.isArray(sc.metrics) ? sc.metrics.length : 13;
      const topNoticeHtml = isHistorical
        ? `
          <div class="bench-note-bar">
            <span>Viewing <strong>Run #${runMeta?.runNumber || '?'}</strong> (${esc(runMeta?.status === 'discarded' ? 'Discarded' : fmtShortDate(runMeta?.createdAt))})</span>
            <button type="button" class="pill-action-btn pill-action-btn--gold" data-bench-act="back-to-latest">
              &larr; Back to Run #${st.latestRun?.runNumber || 1}
            </button>
          </div>
        `
        : renderChangesBannerHtml(runMeta, driftRep);

      const healthSummary = `${sc.healthyCount ?? 0} of ${totalCount} healthy${
        (sc.attentionCount ?? 0) > 0 ? ` • ${sc.attentionCount} need attention` : ''
      }`;

      return `
        <div class="bench-scroll">
          ${topNoticeHtml}

          <div class="bench-score-subbar">
            <span><strong>${esc(healthSummary)}</strong> &bull; Used automatically by AmpTailor for tones &amp; presets</span>
            <button type="button" class="pill-action-btn" data-bench-act="send-to-chat">
              Send to Chat
            </button>
          </div>

          ${groupsHtml}
        </div>
      `;
    }

    function renderHistoryTabHtml() {
      const vm = st.varianceMatrix || { runCount: 0, columns: [], rows: [] };
      const cols = Array.isArray(vm.columns) ? vm.columns : [];
      const rows = Array.isArray(vm.rows) ? vm.rows : [];
      const allRuns = [...(st.activeGuitar?.runs || [])].sort(
        (a, b) => (b.runNumber || 0) - (a.runNumber || 0)
      );

      let matrixHtml = '';
      if (cols.length >= 2 && rows.length > 0) {
        const colHeaders = cols.map((c) => `<th>Run #${c.runNumber}</th>`).join('');
        const bodyRows = rows
          .map((r) => {
            const valCells = r.values
              .map((v) => `<td class="bench-var-mono">${esc(v.formatted)}</td>`)
              .join('');
            return `
              <tr>
                <td class="bench-var-metric">${esc(r.label)}</td>
                ${valCells}
                <td class="bench-var-mono">${esc(r.formattedMean)}</td>
                <td class="bench-var-mono">${esc(r.formattedAbsDelta)}</td>
                <td class="bench-var-mono">${esc(r.formattedCv)}</td>
              </tr>
            `;
          })
          .join('');

        matrixHtml = `
          <div class="bench-panel">
            <div class="bench-label">
              <span>Repeatability Across Runs</span>
              <span>${cols.length} runs</span>
            </div>
            <div class="bench-table-wrap">
              <table class="bench-var-table">
                <thead>
                  <tr>
                    <th>Metric</th>
                    ${colHeaders}
                    <th>Mean</th>
                    <th>Diff</th>
                    <th>CV%</th>
                  </tr>
                </thead>
                <tbody>
                  ${bodyRows}
                </tbody>
              </table>
            </div>
          </div>
        `;
      }

      const runsListHtml = allRuns
        .map((r) => {
          const isLatest = r.runId === st.latestRun?.runId && r.status === 'active';
          const isDisc = r.status === 'discarded';
          const statusTxt = isDisc
            ? 'Discarded'
            : isLatest
              ? 'Latest'
              : 'Saved';

          return `
            <div class="bench-run-row ${isLatest ? 'bench-run-row--latest' : ''} ${isDisc ? 'bench-run-row--discarded' : ''}">
              <div>
                <div class="bench-run-row__title">
                  <span>Run #${r.runNumber}</span>
                  <span style="font-family:var(--font-stamp);font-size:11px;font-weight:400;color:var(--cream-muted-dark);">
                    &bull; ${esc(fmtShortDate(r.createdAt))} &bull; ${statusTxt}
                  </span>
                </div>
                <div class="bench-run-row__meta">
                  ${r.healthyCount ?? 0} of 13 healthy${r.detectedTuning ? ` &bull; ${esc(r.detectedTuning)}` : ''}${r.detectedStringSet ? ` &bull; ${esc(r.detectedStringSet)}` : ''}
                </div>
                ${r.changeNote ? `<div class="bench-run-row__note">${esc(r.changeNote)}</div>` : ''}
              </div>
              <div class="bench-controls-group">
                <button type="button" class="pill-action-btn" data-bench-act="view-run" data-run-id="${esc(r.runId)}">
                  View
                </button>
                ${
                  isDisc
                    ? `<button type="button" class="pill-action-btn" data-bench-act="restore-run" data-run-id="${esc(r.runId)}">
                        Restore
                      </button>`
                    : `<button type="button" class="pill-action-btn" data-bench-act="discard-run" data-run-id="${esc(r.runId)}">
                        Discard
                      </button>`
                }
              </div>
            </div>
          `;
        })
        .join('');

      return `
        <div class="bench-scroll">
          ${matrixHtml}
          <div class="bench-panel">
            <div class="bench-label">
              <span>Runs</span>
              <span>${allRuns.length}</span>
            </div>
            <div style="display:flex;flex-direction:column;gap:8px;">
              ${runsListHtml}
            </div>
          </div>
        </div>
      `;
    }

    function renderRunningView() {
      const spec = currentStepSpec();
      if (!spec) return '';
      const total = st.activeRunSteps.length || 11;
      const progPct = (
        ((st.stepIdx + (st.execPhase === 'passed' ? 1 : 0.25)) / total) *
        100
      ).toFixed(1);
      const badge = spec.badge || spec.standardBadge || spec.lesPaulBadge || '';
      const prompt = spec.prompt || spec.standardPrompt || spec.lesPaulPrompt || '';
      const isRetryPill = st.attempt > 1;

      const s1CueHtml =
        spec.id === 's1_shielding_safety'
          ? `
            <div id="bench-s1-cue" class="${st.liveSubPhase === 'touch_strings' ? 'bench-s1-cue bench-s1-cue--touch' : 'bench-s1-cue'}">
              ${
                st.liveSubPhase === 'touch_strings'
                  ? 'NOW REST PALM FLAT ON ALL 6 STRINGS'
                  : 'KEEP BOTH HANDS OFF THE GUITAR (0 – 3.5s)'
              }
            </div>
          `
          : '';

      const hasSlots = Array.isArray(spec.slotLabels) && spec.slotLabels.length > 0;
      const slotsHtml = hasSlots
        ? `
          <div class="bench-slots-wrap">
            <div class="bench-slots-caption">
              <span>${spec.triggerMode === 'event_notes' ? 'Notes check off automatically as each rings out' : 'Sequence'}</span>
              <span id="bench-slots-count">${st.liveCheckedSlots.length} of ${spec.slotLabels.length}</span>
            </div>
            <div id="bench-slots-grid" class="bench-slots-grid">
              ${renderSlotsPillsInnerHtml(spec)}
            </div>
          </div>
        `
        : '';

      let bannerHtml = '';
      if (st.execPhase === 'passed' && st.lastResult) {
        bannerHtml = `
          <div class="bench-banner bench-banner--pass">
            <div>&#10003; ${esc(st.lastResult.summaryText || 'Captured.')}</div>
          </div>
        `;
      } else if (
        (st.execPhase === 'retry_wait' || st.execPhase === 'retry_exhausted') &&
        st.lastResult &&
        !st.lastResult.valid
      ) {
        const hdrRight =
          st.execPhase === 'retry_wait'
            ? `<span id="bench-retry-cd">Try ${st.attempt + 1} in ${st.retryCountdownSec}s</span>`
            : `Try 3 of 3`;
        bannerHtml = `
          <div class="bench-banner bench-banner--retry">
            <div class="bench-banner__hdr">
              <span>Try Again</span>
              ${hdrRight}
            </div>
            <div>${esc(st.lastResult.retryPrompt || st.lastResult.summaryText || 'Let us retry this step.')}</div>
          </div>
        `;
      } else if (st.execPhase === 'error' && st.errorText) {
        bannerHtml = `
          <div class="bench-banner bench-banner--retry">
            <div>${esc(st.errorText)}</div>
          </div>
        `;
      }

      const timerPct =
        spec.triggerMode === 'event_notes' && hasSlots
          ? Math.min(100, (st.liveCheckedSlots.length / spec.slotLabels.length) * 100)
          : st.liveTargetSec > 0
            ? Math.min(100, Math.max(0, (st.liveElapsedSec / st.liveTargetSec) * 100))
            : 0;

      const showFinishEarly =
        st.execPhase === 'capturing' &&
        st.liveTriggered &&
        (spec.triggerMode === 'event_notes' || spec.triggerMode === 'onset');

      const stepHeading = st.isPartialRetest
        ? `Re-Test ${st.stepIdx + 1} of ${total}`
        : `Step ${st.stepIdx + 1} of ${total}`;

      return `
        <div class="bench-prog-hdr">
          <div class="bench-prog-top">
            <span class="bench-step-counter">${esc(stepHeading)}</span>
            <div class="bench-controls-group">
              <span class="bench-attempt-pill ${isRetryPill ? 'bench-attempt-pill--retry' : ''}">
                Try ${st.attempt} of 3
              </span>
              <button type="button" class="pill-action-btn" data-bench-act="toggle-voice-live" title="Toggle spoken voice guide">
                ${st.voiceTalkback ? '\uD83D\uDD0A Voice: On' : '\uD83D\uDD07 Voice: Off'}
              </button>
              <button type="button" class="pill-action-btn" data-bench-act="abort-run">
                Exit
              </button>
            </div>
          </div>
          <div class="bench-prog-track">
            <div class="bench-prog-fill" style="width:${progPct}%;"></div>
          </div>
        </div>

        <div class="bench-scroll">
          <div class="bench-step-card">
            <div class="bench-knob-badge">${esc(badge)}</div>
            <h3 class="bench-step-title">${esc(spec.title)}</h3>
            <p class="bench-step-prompt">${esc(prompt)}</p>

            ${s1CueHtml}
            ${slotsHtml}

            <div class="bench-meter-box">
              <div class="bench-meter-head">
                <span class="bench-phase-text">
                  <span class="filament-dot ${st.execPhase === 'capturing' || st.execPhase === 'countdown' ? 'filament-dot--pulse' : 'filament-dot--pinned'}"></span>
                  <span id="bench-phase-lbl">${esc(buildPhaseStatusLabel(spec))}</span>
                </span>
              </div>
              <div class="bench-vu-track">
                <div id="bench-vu-fill" class="bench-vu-fill" style="width:${dbToMeterPct(st.liveRmsDb).toFixed(1)}%;"></div>
              </div>
            </div>

            ${bannerHtml}

            <div class="bench-controls-row">
              <div class="bench-controls-group">
                <button type="button" class="pill-action-btn ${st.paused ? 'pill-action-btn--gold' : ''}" data-bench-act="pause-resume" ${st.scoring ? 'disabled' : ''}>
                  ${st.paused ? 'Resume' : 'Pause'}
                </button>
                <button type="button" class="pill-action-btn" data-bench-act="redo-step" ${st.scoring ? 'disabled' : ''}>
                  Retry Step
                </button>
              </div>
              <div class="bench-controls-group">
                <button
                  id="bench-finish-early-btn"
                  type="button"
                  class="pill-action-btn pill-action-btn--gold ${showFinishEarly ? '' : 'hidden'}"
                  data-bench-act="finish-step"
                  ${st.finishingEarly ? 'disabled' : ''}
                >
                  ${st.finishingEarly ? 'Checking…' : 'Done \u2713'}
                </button>
              </div>
            </div>
          </div>
        </div>
      `;
    }

    function renderGuitarHeaderHtml() {
      const g = st.activeGuitar;
      if (!g) return '';
      const totalRunsCnt = (g.runs || []).length;
      const activeRunsCnt = (g.runs || []).filter((r) => r.status === 'active').length;
      const hasRuns = totalRunsCnt > 0;

      const subText =
        st.latestScorecard && st.latestRun
          ? `${Number(g.scaleLengthInches || 25.5).toFixed(2)}" • ${st.latestScorecard.detectedTuning || 'Standard'} • ${st.latestScorecard.detectedStringSet || ''} • Run #${st.latestRun.runNumber}`
          : formatSpecsLine(g);

      return `
        <div class="bench-wb-header">
          <div class="bench-wb-header__top">
            <div>
              <h2 class="bench-wb-title">${esc(g.name)}</h2>
              <div class="bench-wb-sub">${esc(subText)}</div>
            </div>
            <div class="bench-controls-group">
              ${
                st.latestScorecard
                  ? `<button type="button" class="pill-action-btn pill-action-btn--gold" data-bench-act="begin-run" ${st.loading ? 'disabled' : ''}>
                      New Run
                    </button>`
                  : ''
              }
              <button
                type="button"
                class="pill-action-btn ${st.settingsOpen ? 'pill-action-btn--accent' : ''}"
                data-bench-act="toggle-settings"
                title="Audio Input &amp; Guitar Settings"
              >
                &#9881;
              </button>
            </div>
          </div>

          ${
            hasRuns
              ? `
                <div class="bench-wb-tabs" role="tablist">
                  <button type="button" class="bench-wb-tab ${st.tab === 'scorecard' ? 'active' : ''}" data-bench-act="switch-tab" data-tab="scorecard">
                    <span>Scorecard</span>
                  </button>
                  <button type="button" class="bench-wb-tab ${st.tab === 'history' ? 'active' : ''}" data-bench-act="switch-tab" data-tab="history">
                    <span>History (${activeRunsCnt})</span>
                  </button>
                </div>
              `
              : ''
          }
        </div>
      `;
    }

    function render() {
      renderTopbarGuitarPicker();
      if (!st.open) return;

      if (st.view === 'running') {
        rootEl.innerHTML = renderRunningView();
        return;
      }

      if (st.showAddGuitarForm || !st.activeGuitar) {
        rootEl.innerHTML = renderAddGuitarView();
        return;
      }

      const hasAnyRuns = (st.activeGuitar.runs || []).length > 0;
      const bodyHtml =
        hasAnyRuns && st.tab === 'history' ? renderHistoryTabHtml() : renderScorecardTabHtml();

      rootEl.innerHTML = `
        ${renderGuitarHeaderHtml()}
        ${renderSettingsDrawerHtml()}
        ${bodyHtml}
      `;
    }

    // -----------------------------------------------------------------------
    // Event Listeners
    // -----------------------------------------------------------------------

    rootEl.addEventListener('change', (e) => {
      if (e.target.id === 'bench-dev-sel') {
        st.selectedDeviceId = e.target.value;
        const dev = getSelectedDevice();
        st.selectedChannel = dev ? dev.suggestedChannel || 1 : 1;
        if (st.activeGuitarId && dev?.uid) {
          callBenchApi('update_guitar', {
            guitarId: st.activeGuitarId,
            preferredDeviceUid: dev.uid,
            preferredChannel: st.selectedChannel,
          }).catch(() => {});
        }
        render();
      } else if (e.target.id === 'bench-ch-sel') {
        st.selectedChannel = Math.max(1, parseInt(e.target.value, 10) || 1);
        if (st.activeGuitarId) {
          const dev = getSelectedDevice();
          callBenchApi('update_guitar', {
            guitarId: st.activeGuitarId,
            preferredDeviceUid: dev?.uid || '',
            preferredChannel: st.selectedChannel,
          }).catch(() => {});
        }
      }
    });

    rootEl.addEventListener('input', (e) => {
      const id = e.target.id;
      if (id === 'bench-add-name') {
        applyAutoLookupToAddDraft(e.target.value);
        updateAddGuitarPreviewInPlace();
      } else if (id === 'bench-add-custom-scale') {
        st.addDraft.userCustomized = true;
        st.addDraft.customScaleInches = e.target.value;
        const barEl = rootEl.querySelector('#bench-add-spec-bar');
        if (barEl) barEl.innerHTML = buildAddSpecBarInnerHtml();
      } else if (id === 'bench-edit-name') {
        st.editDraft.name = e.target.value;
      } else if (id === 'bench-edit-custom-scale') {
        st.editDraft.customScaleInches = e.target.value;
      } else if (id === 'bench-edit-notes') {
        st.editDraft.notes = e.target.value;
      } else if (id === 'bench-confirm-note') {
        st.confirmChangeNote = e.target.value;
      }
    });

    rootEl.addEventListener('keydown', (e) => {
      if (e.key === 'Enter' && e.target.id === 'bench-add-name') {
        e.preventDefault();
        handleCreateNewGuitar();
      }
    });

    rootEl.addEventListener('click', async (e) => {
      const target = e.target.closest('[data-bench-act]');
      if (!target) return;
      const act = target.getAttribute('data-bench-act');

      if (act === 'switch-tab') {
        st.tab = target.getAttribute('data-tab') || 'scorecard';
        render();
      } else if (act === 'toggle-settings') {
        st.settingsOpen = !st.settingsOpen;
        if (st.settingsOpen) {
          syncEditDraftFromGuitar(st.activeGuitar);
          bootstrapBench({ silent: true });
        } else {
          render();
        }
      } else if (act === 'open-add-guitar') {
        st.settingsOpen = false;
        st.showAddGuitarForm = true;
        render();
        const inp = rootEl.querySelector('#bench-add-name');
        if (inp) inp.focus();
      } else if (act === 'cancel-add-guitar') {
        st.showAddGuitarForm = false;
        render();
      } else if (act === 'trigger-lookup') {
        const name = st.addDraft.name.trim();
        if (!name) {
          const inp = rootEl.querySelector('#bench-add-name');
          if (inp) inp.focus();
          return;
        }
        st.addDraft.userCustomized = false;
        await runLiveModelLookup(name);
      } else if (act === 'toggle-add-customize') {
        st.addCustomizeOpen = !st.addCustomizeOpen;
        render();
      } else if (act === 'add-set-scale') {
        st.addDraft.userCustomized = true;
        st.addDraft.scaleMode = target.getAttribute('data-val') || '25.5';
        render();
      } else if (act === 'add-set-sel') {
        st.addDraft.userCustomized = true;
        st.addDraft.pickupSelector = target.getAttribute('data-val') || '3way_std';
        render();
      } else if (act === 'add-set-knobs') {
        st.addDraft.userCustomized = true;
        st.addDraft.knobLayout = target.getAttribute('data-val') || '1v1t';
        render();
      } else if (act === 'add-set-frets') {
        st.addDraft.userCustomized = true;
        st.addDraft.fretCount = parseInt(target.getAttribute('data-val') || '22', 10) || 22;
        render();
      } else if (act === 'submit-add-guitar') {
        await handleCreateNewGuitar();
      } else if (act === 'edit-set-scale') {
        st.editDraft.scaleMode = target.getAttribute('data-val') || '25.5';
        render();
      } else if (act === 'edit-set-sel') {
        st.editDraft.pickupSelector = target.getAttribute('data-val') || '3way_std';
        render();
      } else if (act === 'edit-set-knobs') {
        st.editDraft.knobLayout = target.getAttribute('data-val') || '1v1t';
        render();
      } else if (act === 'edit-set-frets') {
        st.editDraft.fretCount = parseInt(target.getAttribute('data-val') || '22', 10) || 22;
        render();
      } else if (act === 'edit-set-gauge') {
        st.editDraft.knownStringSet = target.getAttribute('data-val') || 'auto';
        render();
      } else if (act === 'save-guitar-profile') {
        await handleSaveGuitarProfile();
      } else if (act === 'toggle-voice-quick' || act === 'toggle-voice-live') {
        st.voiceTalkback = !st.voiceTalkback;
        if (!st.voiceTalkback && st.execPhase === 'speaking') {
          callBenchApi('capture_cancel', {}).catch(() => {});
        }
        render();
      } else if (act === 'begin-run') {
        await startNewBenchRun();
      } else if (act === 'abort-run') {
        seqToken++;
        clearTimers();
        try {
          await callBenchApi('capture_cancel', {});
        } catch {}
        st.isPartialRetest = false;
        st.view = 'guitar';
        render();
      } else if (act === 'retest-flagged') {
        const rId = target.getAttribute('data-run-id') || st.latestRun?.runId;
        const rMeta = (st.activeGuitar?.runs || []).find((x) => x.runId === rId) || st.latestRun;
        const flagged = rMeta?.flaggedStepIds?.length
          ? rMeta.flaggedStepIds
          : st.latestDriftReport?.flaggedStepIds || [];
        await startPartialStepRetest(rId, flagged);
      } else if (act === 'toggle-confirm-box') {
        st.showConfirmChangeBox = !st.showConfirmChangeBox;
        render();
      } else if (act === 'submit-confirm-change') {
        const rId = target.getAttribute('data-run-id') || st.latestRun?.runId;
        await handleResolveRun(rId, 'confirm_change', st.confirmChangeNote);
      } else if (act === 'discard-run') {
        const rId = target.getAttribute('data-run-id');
        await handleResolveRun(rId, 'discard');
      } else if (act === 'restore-run') {
        const rId = target.getAttribute('data-run-id');
        await handleResolveRun(rId, 'restore');
      } else if (act === 'view-run') {
        await loadSpecificRunView(target.getAttribute('data-run-id'));
      } else if (act === 'back-to-latest') {
        st.viewingHistoricalRunId = '';
        st.viewingRunMeta = null;
        st.viewingScorecard = null;
        st.viewingDriftReport = null;
        render();
      } else if (act === 'discuss-drift-chat') {
        if (!st.latestScorecard || !st.latestDriftReport) return;
        const md = formatDriftDialogueForChat(
          st.activeGuitar,
          st.latestRun,
          st.latestDriftReport,
          st.latestScorecard
        );
        if (typeof onSendScorecardToChat === 'function') {
          await onSendScorecardToChat(md, st.activeGuitar?.name || 'Guitar');
        }
      } else if (act === 'pause-resume') {
        await pauseOrResumeStep();
      } else if (act === 'redo-step') {
        await redoCurrentStep();
      } else if (act === 'finish-step') {
        await finishCurrentCaptureEarly();
      } else if (act === 'toggle-metric') {
        const num = Number(target.getAttribute('data-metric-num'));
        st.expandedMetrics[num] = !st.expandedMetrics[num];
        render();
      } else if (act === 'send-to-chat') {
        const sc = st.viewingScorecard || st.latestScorecard;
        const rMeta = st.viewingRunMeta || st.latestRun;
        if (!sc) return;
        const md = formatScorecardForChat(sc, rMeta, st.activeGuitar);
        if (typeof onSendScorecardToChat === 'function') {
          await onSendScorecardToChat(md, st.activeGuitar?.name || sc.guitarName || 'Guitar');
        }
      }
    });

    openBench({ tab: 'scorecard' });

    return {
      openBench,
      syncForConversation,
      bootstrapBench,
      getState: () => st,
    };
  }

  window.createGuitarBenchStage = createGuitarBenchStage;
})();
