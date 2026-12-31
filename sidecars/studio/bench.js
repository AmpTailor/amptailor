/**
 * AmpTailor Studio — Guitar-Centric Bench Locker, Live Event-Driven 1 MΩ Engine,
 * Targeted Partial Re-Test, and Run-to-Run Variance vs. Drift Workbench (v0.3.0)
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

  function formatScorecardForChat(sc, runMeta, guitar) {
    const gName = guitar?.name || sc.guitarName || 'my guitar';
    const runTag = runMeta?.runNumber ? ` (Run #${runMeta.runNumber})` : '';
    const lines = [];
    lines.push(
      `Here is my latest **1 MΩ Guitar Bench Check Scorecard${runTag}** for **${gName}** (\`${Number(sc.scaleLengthInches || 24.75).toFixed(2)}"\` scale, \`${sc.detectedTuning || 'Standard'}\`, \`${sc.detectedStringSet || 'detected set'}\` — **${sc.healthyCount} Healthy**, **${sc.attentionCount} Attention**, **${sc.inconclusiveCount} Inconclusive**):`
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
      'Walk me through what stands out on this guitar—any setup tweaks worth doing, and how we should tailor my amp/modeler input and EQ around this latest baseline.'
    );
    return lines.join('\n');
  }

  function formatDriftDialogueForChat(guitar, latestRun, driftReport, sc) {
    const gName = guitar?.name || sc?.guitarName || 'my guitar';
    const prevNum = driftReport?.comparedAgainstRunNumber || (latestRun?.runNumber || 2) - 1;
    const curNum = latestRun?.runNumber || 2;
    const lines = [];
    lines.push(
      `I just ran **Bench Check Run #${curNum}** on **${gName}**, and it flagged **${driftReport?.driftItems?.length || 1} meaningful difference(s)** compared to **Run #${prevNum}**:`
    );
    lines.push('');
    for (const item of driftReport?.driftItems || []) {
      lines.push(
        `- **${item.title}** (\`${item.deltaDisplay}\` • Preset Impact: **${item.presetImpactLabel}**)`
      );
      lines.push(`  - Run #${prevNum}: \`${item.prevDisplay}\` → Run #${curNum}: \`${item.newDisplay}\``);
      lines.push(`  - *Likely guitar change:* ${item.likelyChange}`);
      lines.push(`  - *Possible measurement slip:* ${item.possibleSlip}`);
    }
    lines.push('');
    lines.push(
      'Help me figure out whether this looks like a measurement slip (where I should re-test just the flagged step) or a real physical change on the guitar—and if it is real, whether we should re-tailor my presets around this new Run #' +
        curNum +
        ' baseline.'
    );
    return lines.join('\n');
  }

  function createGuitarBenchStage({
    stageFrameEl,
    plaqueEl,
    rootEl,
    launchBtnEl,
    topbarGuitarSlotEl,
    getActiveConversationId,
    callBenchApi,
    onSendScorecardToChat,
    showToast,
  }) {
    const st = {
      open: false,
      view: 'workbench', // 'workbench' | 'running'
      tab: 'scorecard', // 'scorecard' | 'variance' | 'setup'
      loading: false,
      scoring: false,

      // Topbar Guitar Picker & Add-Guitar Form
      guitarMenuOpen: false,
      showAddGuitarForm: false,
      addDraft: {
        name: '',
        controlStyle: 'les_paul',
        scaleMode: '24.75',
        customScaleInches: '25.00',
        knownStringSet: 'auto',
        notes: '',
      },

      // Guitar Locker State
      activeGuitarId: '',
      guitars: [],
      activeGuitar: null,
      latestRun: null,
      latestScorecard: null,
      latestDriftReport: null,
      varianceMatrix: { baselineEpoch: 1, runCount: 0, columns: [], rows: [] },

      // Optional historical run viewer
      viewingHistoricalRunId: '',
      viewingRunMeta: null,
      viewingScorecard: null,
      viewingDriftReport: null,

      // Drift confirmation inline input
      showConfirmChangeBox: false,
      confirmChangeNote: '',

      // Edit-Guitar Draft (Tab 3)
      editDraftGuitarId: '',
      editDraft: {
        name: '',
        controlStyle: 'les_paul',
        scaleMode: '24.75',
        customScaleInches: '25.00',
        knownStringSet: 'auto',
        notes: '',
      },

      // CoreAudio Hardware & Voice Talkback
      devices: [],
      selectedDeviceId: '',
      selectedChannel: 1,
      voiceTalkback: true,

      // Steps & Guided Execution State (full 11-step OR partial re-test subset)
      steps: [],
      activeRunSteps: [],
      isPartialRetest: false,
      runId: '',
      provisionalRunNumber: 1,
      stepIdx: 0,
      attempt: 1,
      paused: false,
      completedStepsCount: 0,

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

      // Scorecard expansion state
      expandedMetrics: { 1: true, 3: true },
      expandAll: false,
    };

    let statusPollTimer = 0;
    let countdownTimer = 0;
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
      const n = Number(scaleInches || 24.75);
      if (Math.abs(n - 24.75) < 0.02) return { scaleMode: '24.75', customScaleInches: '24.75' };
      if (Math.abs(n - 25.5) < 0.02) return { scaleMode: '25.5', customScaleInches: '25.50' };
      return { scaleMode: 'custom', customScaleInches: n.toFixed(2) };
    }

    function draftToScaleInches(draft) {
      if (draft.scaleMode === '24.75') return 24.75;
      if (draft.scaleMode === '25.5') return 25.5;
      const parsed = parseFloat(draft.customScaleInches);
      return Number.isFinite(parsed) && parsed >= 18 && parsed <= 32 ? parsed : 25.0;
    }

    function syncEditDraftFromGuitar(g) {
      if (!g) return;
      const scFields = scaleToDraftFields(g.scaleLengthInches);
      st.editDraftGuitarId = g.id;
      st.editDraft = {
        name: g.name || '',
        controlStyle: g.controlStyle === 'standard' ? 'standard' : 'les_paul',
        scaleMode: scFields.scaleMode,
        customScaleInches: scFields.customScaleInches,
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
      st.varianceMatrix = locker.varianceMatrix || {
        baselineEpoch: 1,
        runCount: 0,
        columns: [],
        rows: [],
      };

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

      // Sync preferred audio device / channel for this guitar when available
      if (st.activeGuitar && st.devices.length) {
        if (st.activeGuitar.preferredDeviceUid) {
          const prefDev = st.devices.find((d) => d.uid === st.activeGuitar.preferredDeviceUid);
          if (prefDev) {
            st.selectedDeviceId = String(prefDev.id);
          }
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

    function activeControlStyle() {
      return st.activeGuitar?.controlStyle === 'standard' ? 'standard' : 'les_paul';
    }

    function activeScaleInches() {
      return Number(st.activeGuitar?.scaleLengthInches || 24.75);
    }

    function activeKnownGauge() {
      return st.activeGuitar?.knownStringSet || 'auto';
    }

    async function bootstrapBench({ silent = false } = {}) {
      st.loading = true;
      render();
      try {
        const data = await callBenchApi('bootstrap', {});
        if (!data || data.ok === false) {
          throw new Error(data?.error || 'Could not bootstrap bench engine');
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
          applyLockerPayload(data.locker);
        }
      } catch (err) {
        if (!silent) notify(`Bench engine: ${err.message}`);
      } finally {
        st.loading = false;
        renderTopbarGuitarPicker();
        render();
      }
    }

    function openBench({ tab = '' } = {}) {
      st.open = true;
      if (tab) st.tab = tab;
      stageFrameEl.classList.add('stage-frame--bench');
      if (plaqueEl) plaqueEl.classList.add('hidden');
      rootEl.classList.remove('hidden');
      if (!st.steps.length && !st.loading) {
        bootstrapBench({ silent: true });
      } else {
        render();
      }
    }

    async function closeBenchToOverview() {
      seqToken++;
      clearTimers();
      if (st.execPhase === 'capturing' || st.execPhase === 'speaking') {
        try {
          await callBenchApi('capture_cancel', {});
        } catch {}
      }
      st.open = false;
      stageFrameEl.classList.remove('stage-frame--bench');
      rootEl.classList.add('hidden');
      if (plaqueEl) plaqueEl.classList.remove('hidden');
    }

    // Synchronize active guitar when user selects/loads a conversation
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
    // Guitar Locker CRUD & Selection
    // -----------------------------------------------------------------------

    async function handleSelectGuitar(guitarId) {
      st.guitarMenuOpen = false;
      renderTopbarGuitarPicker();
      if (!guitarId) return;
      if (st.view === 'running') {
        notify('Finish or pause the active bench capture before switching guitars.');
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
        applyLockerPayload(res.locker);
        syncEditDraftFromGuitar(st.activeGuitar);
        st.showAddGuitarForm = false;
        if (!st.open) openBench();
        notify(`Active guitar: ${st.activeGuitar?.name || 'Selected'}`);
      } catch (err) {
        notify(`Switch guitar failed: ${err.message}`);
      } finally {
        st.loading = false;
        render();
      }
    }

    async function handleCreateNewGuitar() {
      const name = st.addDraft.name.trim();
      if (!name) {
        notify('Enter a name for your guitar.');
        return;
      }
      st.loading = true;
      render();
      try {
        const curDev = getSelectedDevice();
        const convId =
          typeof getActiveConversationId === 'function' ? getActiveConversationId() || '' : '';
        const res = await callBenchApi('create_guitar', {
          name,
          controlStyle: st.addDraft.controlStyle,
          scaleLengthInches: draftToScaleInches(st.addDraft),
          knownStringSet: st.addDraft.knownStringSet,
          notes: st.addDraft.notes.trim(),
          preferredDeviceUid: curDev?.uid || '',
          preferredChannel: st.selectedChannel || 5,
          ...(convId ? { conversationId: convId } : {}),
        });
        if (!res || res.ok === false) throw new Error(res?.error || 'Could not create guitar');
        applyLockerPayload(res.locker);
        syncEditDraftFromGuitar(st.activeGuitar);
        st.showAddGuitarForm = false;
        st.addDraft = {
          name: '',
          controlStyle: 'les_paul',
          scaleMode: '24.75',
          customScaleInches: '25.00',
          knownStringSet: 'auto',
          notes: '',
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
          controlStyle: st.editDraft.controlStyle,
          scaleLengthInches: draftToScaleInches(st.editDraft),
          knownStringSet: st.editDraft.knownStringSet,
          notes: st.editDraft.notes.trim(),
          preferredDeviceUid: curDev?.uid || '',
          preferredChannel: st.selectedChannel,
        });
        if (!res || res.ok === false) throw new Error(res?.error || 'Update failed');
        applyLockerPayload(res.locker, { resetHistorical: false });
        syncEditDraftFromGuitar(st.activeGuitar);
        notify('Saved guitar profile & audio routing');
      } catch (err) {
        notify(`Update failed: ${err.message}`);
      } finally {
        st.loading = false;
        render();
      }
    }

    // -----------------------------------------------------------------------
    // Guided Bench Run & Targeted Partial Step Re-Test
    // -----------------------------------------------------------------------

    async function startNewBenchRun() {
      if (!st.steps.length) {
        await bootstrapBench({ silent: false });
      }
      if (!st.devices.length) {
        notify('No CoreAudio input device detected.');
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
          throw new Error(res?.error || 'Could not start guitar bench run');
        }
        st.runId = res.runId;
        st.provisionalRunNumber = res.provisionalRunNumber || 1;
        st.activeRunSteps = [...st.steps];
        st.isPartialRetest = false;
        st.stepIdx = 0;
        st.attempt = 1;
        st.completedStepsCount = 0;
        st.paused = false;
        st.lastResult = null;
        st.errorText = '';
        st.view = 'running';
        st.loading = false;
        render();
        runCurrentStepAttempt({ isRetry: false });
      } catch (err) {
        st.loading = false;
        render();
        notify(`Could not start bench check: ${err.message}`);
      }
    }

    async function startPartialStepRetest(runId, stepIds) {
      if (!st.activeGuitarId || !runId || !Array.isArray(stepIds) || !stepIds.length) return;
      if (!st.steps.length) {
        await bootstrapBench({ silent: true });
      }
      const subset = st.steps.filter((s) => stepIds.includes(s.id));
      if (!subset.length) {
        notify('Could not resolve steps for partial re-test.');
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
          throw new Error(prep?.error || 'Failed preparing partial re-test');
        }
        st.runId = runId;
        st.activeRunSteps = subset;
        st.isPartialRetest = true;
        st.stepIdx = 0;
        st.attempt = 1;
        st.completedStepsCount = 0;
        st.paused = false;
        st.lastResult = null;
        st.errorText = '';
        st.view = 'running';
        st.loading = false;
        render();
        runCurrentStepAttempt({ isRetry: false });
      } catch (err) {
        st.loading = false;
        render();
        notify(`Partial re-test failed: ${err.message}`);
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

      const cStyle = activeControlStyle();

      if (!isRetry && st.voiceTalkback) {
        st.execPhase = 'speaking';
        render();
        const promptText = cStyle === 'standard' ? spec.standardPrompt : spec.lesPaulPrompt;
        try {
          await callBenchApi('speak', {
            text: `Step ${spec.order}. ${promptText}`,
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
        const startRes = await callBenchApi('capture_start', {
          guitarId: st.activeGuitarId,
          runId: st.runId,
          stepId: spec.id,
          attempt: st.attempt,
          deviceId: st.selectedDeviceId,
          channel: st.selectedChannel,
          controlStyle: cStyle,
          scaleLengthInches: activeScaleInches(),
          knownStringSet: activeKnownGauge(),
        });
        if (!startRes || startRes.ok === false) {
          throw new Error(startRes?.error || 'Failed to start CoreAudio capture');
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
            st.errorText = cap.error || 'Audio capture encountered an error.';
            render();
            return;
          }

          await handleStepValidationVerdict(cap.result, myToken);
        } catch (err) {
          console.error('Bench telemetry poll error:', err);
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
      st.completedStepsCount = Math.max(st.completedStepsCount, st.stepIdx + 1);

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
        }, 1350);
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
            text: 'Three tries recorded. Moving on.',
            rate: 170,
          }).catch(() => {});
        }
        setTimeout(() => {
          if (myToken !== seqToken || st.paused) return;
          advanceToNextStep();
        }, 1900);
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

    async function skipCurrentStep() {
      seqToken++;
      clearTimers();
      try {
        await callBenchApi('capture_cancel', {});
      } catch {}
      advanceToNextStep();
    }

    async function goPrevStep() {
      if (st.stepIdx <= 0) return;
      seqToken++;
      clearTimers();
      try {
        await callBenchApi('capture_cancel', {});
      } catch {}
      st.stepIdx -= 1;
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
        const res = await callBenchApi('score', {
          guitarId: st.activeGuitarId,
          runId: st.runId,
          guitarName: st.activeGuitar?.name || 'Electric Guitar',
          controlStyle: activeControlStyle(),
          scaleLengthInches: activeScaleInches(),
          knownStringSet: activeKnownGauge(),
        });
        if (!res || res.ok === false || !res.scorecard) {
          throw new Error(res?.error || 'Could not score bench session');
        }
        if (res.locker) {
          applyLockerPayload(res.locker);
        } else {
          st.latestScorecard = res.scorecard;
        }
        st.isPartialRetest = false;
        st.view = 'workbench';
        st.tab = 'scorecard';
        if (st.latestDriftReport?.hasMeaningfulDrift) {
          notify('Run scored — review meaningful differences detected vs. previous baseline');
        } else {
          notify(`Run #${st.latestRun?.runNumber || 1} scored and saved to guitar baseline`);
        }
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
        if (!res || res.ok === false) throw new Error(res?.error || 'Could not update run status');
        applyLockerPayload(res.locker);
        if (resolutionAction === 'discard') {
          notify('Run discarded — previous active baseline restored');
        } else if (resolutionAction === 'confirm_change') {
          notify(`Confirmed new guitar baseline (Epoch #${st.activeGuitar?.baselineEpoch || 2})`);
        } else if (resolutionAction === 'restore') {
          notify('Run restored');
        } else {
          notify('Run marked as consistent variance');
        }
      } catch (err) {
        notify(`Action failed: ${err.message}`);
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
          throw new Error(res?.error || 'Could not load run scorecard');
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
      const next = { 1: true, 3: true };
      for (const m of sc?.metrics || []) {
        if (m.status === 'Attention') next[m.number] = true;
      }
      st.expandedMetrics = next;
      st.expandAll = false;
    }

    // -----------------------------------------------------------------------
    // Topbar Guitar Selector Pill & Popover
    // -----------------------------------------------------------------------

    function renderTopbarGuitarPicker() {
      if (!topbarGuitarSlotEl) return;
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

      const btnTitle = gSummary ? gSummary.name : 'Add Guitar';
      const runBadge = gSummary
        ? gSummary.latestRunNumber > 0
          ? gSummary.pendingDriftReview
            ? `Run #${gSummary.latestRunNumber} • Review`
            : `Run #${gSummary.latestRunNumber}`
          : '0 Runs'
        : 'Setup';
      const dotCls = !gSummary || !gSummary.latestRunNumber
        ? 'guitar-picker-btn__dot guitar-picker-btn__dot--empty'
        : gSummary.pendingDriftReview
          ? 'guitar-picker-btn__dot guitar-picker-btn__dot--drift'
          : 'guitar-picker-btn__dot';

      const itemsHtml = st.guitars
        .map((g) => {
          const isAct = g.id === st.activeGuitarId;
          const cShort = g.controlStyle === 'standard' ? 'Standard' : 'Les Paul 4-Knob';
          const runTxt =
            g.latestRunNumber > 0
              ? `Latest: Run #${g.latestRunNumber}${g.pendingDriftReview ? ' (Drift Review)' : ''}`
              : 'No runs yet';
          return `
            <button type="button" class="guitar-picker-item ${isAct ? 'active' : ''}" data-gp-select="${esc(g.id)}">
              <div>
                <div class="guitar-picker-item__name">${esc(g.name)}</div>
                <div class="guitar-picker-item__meta">${Number(g.scaleLengthInches || 24.75).toFixed(2)}&Prime; &bull; ${cShort} &bull; ${runTxt}</div>
              </div>
              <span style="color:var(--brass-bright);font-weight:700;">${isAct ? '&#10003;' : ''}</span>
            </button>
          `;
        })
        .join('');

      topbarGuitarSlotEl.innerHTML = `
        <button type="button" class="guitar-picker-btn" data-gp-toggle="1" title="Active Guitar (Always uses latest Bench Check run)">
          <span class="${dotCls}"></span>
          <span>${esc(btnTitle)}</span>
          <span class="guitar-picker-btn__run">${esc(runBadge)}</span>
          <span style="font-size:10px;color:var(--cream-faint-dark);">&#9662;</span>
        </button>
        ${
          st.guitarMenuOpen
            ? `
              <div class="guitar-picker-menu" role="menu">
                <div class="guitar-picker-menu__hdr">
                  <span>Guitar Locker (memory/)</span>
                  <span>${st.guitars.length}</span>
                </div>
                ${itemsHtml || `<div style="padding:8px;font-size:12px;color:var(--cream-faint-dark);">No guitars registered yet.</div>`}
                <button type="button" class="guitar-picker-add-btn" data-gp-add="1">
                  + Add New Guitar…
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
        const tog = e.target.closest('[data-gp-toggle]');
        if (tog) {
          st.guitarMenuOpen = !st.guitarMenuOpen;
          renderTopbarGuitarPicker();
          return;
        }
        const sel = e.target.closest('[data-gp-select]');
        if (sel) {
          handleSelectGuitar(sel.getAttribute('data-gp-select'));
          return;
        }
        const addBtn = e.target.closest('[data-gp-add]');
        if (addBtn) {
          st.guitarMenuOpen = false;
          st.showAddGuitarForm = true;
          renderTopbarGuitarPicker();
          if (!st.open) openBench({ tab: 'scorecard' });
          else {
            st.view = 'workbench';
            render();
          }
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
      if (st.scoring) return 'Computing Best-of-3 Scorecard & Drift Analysis…';
      if (st.finishingEarly) return 'Validating captured notes (< 150 ms)…';
      if (st.paused || st.execPhase === 'paused') return 'Paused — click Resume when ready';
      if (st.execPhase === 'speaking') return 'Speaking step guidance…';
      if (st.execPhase === 'countdown') return `Get ready — recording in ${st.countdownSec}…`;
      if (st.execPhase === 'capturing') {
        if (
          (spec?.triggerMode === 'onset' || spec?.triggerMode === 'event_notes') &&
          !st.liveTriggered
        ) {
          return 'Waiting for your first pluck…';
        }
        if (spec?.triggerMode === 'event_notes') {
          const doneCnt = st.liveCheckedSlots.length;
          const totCnt = Array.isArray(spec.slotLabels) ? spec.slotLabels.length : 0;
          return `Listening (${doneCnt}/${totCnt} checked) • ${st.liveElapsedSec.toFixed(1)}s — no rush`;
        }
        return `Recording 48 kHz Float32 DI • ${st.liveElapsedSec.toFixed(1)}s / ${st.liveTargetSec.toFixed(1)}s`;
      }
      if (st.execPhase === 'passed') return 'Physics check passed (< 150 ms)';
      if (st.execPhase === 'retry_wait') {
        return `Adjust controls — Attempt ${st.attempt + 1} of 3 starts in ${st.retryCountdownSec}s…`;
      }
      if (st.execPhase === 'retry_exhausted') return '3 attempts logged — advancing…';
      if (st.execPhase === 'error') return 'Audio capture error';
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
      const dbEl = rootEl.querySelector('#bench-db-lbl');
      const vuEl = rootEl.querySelector('#bench-vu-fill');
      const tmEl = rootEl.querySelector('#bench-timer-fill');
      const retryCdEl = rootEl.querySelector('#bench-retry-cd');
      const slotsGridEl = rootEl.querySelector('#bench-slots-grid');
      const slotsCountEl = rootEl.querySelector('#bench-slots-count');
      const s1CueEl = rootEl.querySelector('#bench-s1-cue');
      const finishBtnEl = rootEl.querySelector('#bench-finish-early-btn');

      if (phaseEl) phaseEl.textContent = buildPhaseStatusLabel(spec);
      if (dbEl) {
        dbEl.textContent =
          st.liveRmsDb <= -115 ? 'Floor < -115 dBFS' : `${st.liveRmsDb.toFixed(1)} dBFS`;
      }
      if (vuEl) vuEl.style.width = `${dbToMeterPct(st.liveRmsDb).toFixed(1)}%`;
      if (tmEl) {
        const pct =
          spec?.triggerMode === 'event_notes' &&
          Array.isArray(spec.slotLabels) &&
          spec.slotLabels.length
            ? Math.min(100, (st.liveCheckedSlots.length / spec.slotLabels.length) * 100)
            : st.liveTargetSec > 0
              ? Math.min(100, Math.max(0, (st.liveElapsedSec / st.liveTargetSec) * 100))
              : 0;
        tmEl.style.width = `${pct.toFixed(1)}%`;
      }
      if (retryCdEl) {
        retryCdEl.textContent = `Try ${st.attempt + 1} in ${st.retryCountdownSec}s`;
      }
      if (slotsGridEl && spec) {
        slotsGridEl.innerHTML = renderSlotsPillsInnerHtml(spec);
      }
      if (slotsCountEl && spec && Array.isArray(spec.slotLabels)) {
        slotsCountEl.textContent = `${st.liveCheckedSlots.length}/${spec.slotLabels.length} checked`;
      }
      if (s1CueEl && spec?.id === 's1_shielding_safety') {
        const isTouch = st.liveSubPhase === 'touch_strings';
        s1CueEl.className = isTouch ? 'bench-s1-cue bench-s1-cue--touch' : 'bench-s1-cue';
        s1CueEl.textContent = isTouch
          ? 'NOW REST PALM FLAT ON ALL 6 STRINGS'
          : 'KEEP BOTH HANDS COMPLETELY OFF THE GUITAR (0 – 3.5s)';
      }
      if (finishBtnEl) {
        const showFinish =
          st.execPhase === 'capturing' &&
          st.liveTriggered &&
          (spec?.triggerMode === 'event_notes' || spec?.triggerMode === 'onset');
        finishBtnEl.classList.toggle('hidden', !showFinish);
        finishBtnEl.disabled = st.finishingEarly;
        finishBtnEl.textContent = st.finishingEarly ? 'Checking…' : 'Done / Check Step \u2713';
      }
    }

    // -----------------------------------------------------------------------
    // Renderers: Add Guitar Modal, Audio Selector, Scorecard, Variance, Setup
    // -----------------------------------------------------------------------

    function renderAudioQuickBar() {
      const curDev = getSelectedDevice();
      const maxCh = curDev ? Math.max(1, curDev.inputChannels || 1) : 2;
      const chOptions = [];
      for (let ch = 1; ch <= maxCh; ch++) {
        const isSug = curDev && ch === curDev.suggestedChannel;
        const lbl = isSug
          ? curDev.suggestedChannelLabel || `Channel ${ch} (Suggested DI)`
          : `Channel ${ch}`;
        chOptions.push(
          `<option value="${ch}" ${ch === st.selectedChannel ? 'selected' : ''}>${esc(lbl)}</option>`
        );
      }

      const devOptions = st.devices.length
        ? st.devices
            .map(
              (d) =>
                `<option value="${esc(d.id)}" ${String(d.id) === String(st.selectedDeviceId) ? 'selected' : ''}>${esc(d.name)} (${Math.round((d.sampleRate || 48000) / 1000)} kHz • ${d.inputChannels} in)</option>`
            )
            .join('')
        : `<option value="">${st.loading ? 'Scanning CoreAudio…' : 'No input interfaces found'}</option>`;

      const builtInWarn =
        curDev && curDev.isBuiltInMic
          ? `<div class="bench-warn-note">Selected device looks like a built-in/virtual microphone. Select your <code>1 M&Omega;</code> guitar interface (e.g. FM9 Channel 5 or Hi-Z Channel 1) for true pickup &amp; pot measurements.</div>`
          : '';

      return `
        <div class="bench-panel">
          <div class="bench-field-grid">
            <div class="bench-field">
              <label class="bench-label" for="bench-dev-sel">
                <span>1 M&Omega; Audio Interface</span>
                <button type="button" class="mini-act-btn" data-bench-act="refresh-devices">&#8635; Rescan</button>
              </label>
              <select id="bench-dev-sel" class="bench-select" ${st.loading ? 'disabled' : ''}>
                ${devOptions}
              </select>
            </div>
            <div class="bench-field">
              <label class="bench-label" for="bench-ch-sel">
                <span>DI Input Channel</span>
                <button type="button" class="mini-act-btn" data-bench-act="toggle-voice-quick">
                  Voice Talkback: ${st.voiceTalkback ? 'On' : 'Off'}
                </button>
              </label>
              <select id="bench-ch-sel" class="bench-select" ${st.loading ? 'disabled' : ''}>
                ${chOptions.join('')}
              </select>
            </div>
          </div>
          ${builtInWarn}
        </div>
      `;
    }

    function renderAddGuitarFormCard() {
      const d = st.addDraft;
      return `
        <div class="bench-modal-card">
          <div class="bench-controls-row" style="padding-top:0;">
            <div>
              <span class="bench-stamp-badge">Private memory/guitars/</span>
              <h3 style="margin:5px 0 0;font-family:var(--font-display);font-size:17px;color:var(--paper-sheet);">Add Guitar to Workbench</h3>
            </div>
            ${
              st.activeGuitar
                ? `<button type="button" class="pill-action-btn" data-bench-act="cancel-add-guitar">Cancel</button>`
                : ''
            }
          </div>

          <div class="bench-field">
            <label class="bench-label" for="bench-add-name"><span>Guitar Name</span></label>
            <input id="bench-add-name" type="text" class="bench-input" maxlength="80" value="${esc(d.name)}" placeholder="e.g. Sunburst Single-Cut, '62 Strat…" autocomplete="off" />
          </div>

          <div class="bench-field">
            <span class="bench-label">Control Layout</span>
            <div class="bench-seg">
              <button type="button" class="bench-seg-btn ${d.controlStyle === 'les_paul' ? 'active' : ''}" data-bench-act="add-set-controls" data-val="les_paul">
                Les Paul (Rhythm / Treble &bull; 4 Knobs)
              </button>
              <button type="button" class="bench-seg-btn ${d.controlStyle === 'standard' ? 'active' : ''}" data-bench-act="add-set-controls" data-val="standard">
                Standard (Neck / Bridge)
              </button>
            </div>
          </div>

          <div class="bench-field-grid">
            <div class="bench-field">
              <span class="bench-label">Scale Length</span>
              <div class="bench-seg">
                <button type="button" class="bench-seg-btn ${d.scaleMode === '24.75' ? 'active' : ''}" data-bench-act="add-set-scale" data-val="24.75">24.75&Prime;</button>
                <button type="button" class="bench-seg-btn ${d.scaleMode === '25.5' ? 'active' : ''}" data-bench-act="add-set-scale" data-val="25.5">25.5&Prime;</button>
                <button type="button" class="bench-seg-btn ${d.scaleMode === 'custom' ? 'active' : ''}" data-bench-act="add-set-scale" data-val="custom">Custom</button>
              </div>
              ${
                d.scaleMode === 'custom'
                  ? `<input id="bench-add-custom-scale" type="number" step="0.05" min="20" max="30" class="bench-input" value="${esc(d.customScaleInches)}" style="margin-top:5px;" />`
                  : ''
              }
            </div>

            <div class="bench-field">
              <span class="bench-label">String Gauge</span>
              <div class="bench-seg">
                <button type="button" class="bench-seg-btn ${d.knownStringSet === 'auto' ? 'active' : ''}" data-bench-act="add-set-gauge" data-val="auto">Auto</button>
                <button type="button" class="bench-seg-btn ${d.knownStringSet === '009' ? 'active' : ''}" data-bench-act="add-set-gauge" data-val="009">.009</button>
                <button type="button" class="bench-seg-btn ${d.knownStringSet === '010' ? 'active' : ''}" data-bench-act="add-set-gauge" data-val="010">.010</button>
                <button type="button" class="bench-seg-btn ${d.knownStringSet === '011' ? 'active' : ''}" data-bench-act="add-set-gauge" data-val="011">.011</button>
              </div>
            </div>
          </div>

          <div class="bench-field">
            <label class="bench-label" for="bench-add-notes"><span>Notes (Optional)</span></label>
            <input id="bench-add-notes" type="text" class="bench-input" maxlength="240" value="${esc(d.notes)}" placeholder="Pickups, wiring, setup notes…" autocomplete="off" />
          </div>

          <button type="button" class="brass-cta-btn" data-bench-act="submit-add-guitar" ${st.loading ? 'disabled' : ''}>
            <span>Save Guitar &amp; Open Workbench &rarr;</span>
          </button>
        </div>
      `;
    }

    function renderDriftBannerHtml(runMeta, driftReport) {
      if (!runMeta || !driftReport) return '';
      const prevNum = driftReport.comparedAgainstRunNumber;

      if (driftReport.hasMeaningfulDrift && runMeta.resolution === 'needs_review') {
        const flagged = Array.isArray(driftReport.flaggedStepIds) ? driftReport.flaggedStepIds : [];
        const itemsHtml = (driftReport.driftItems || [])
          .map(
            (item) => `
              <div class="bench-drift-item">
                <div class="bench-drift-item__top">
                  <span class="bench-drift-item__title">${esc(item.title)}</span>
                  <span class="bench-impact-pill bench-impact-pill--${esc(item.presetImpact || 'setup_only')}">
                    ${esc(item.presetImpactLabel || item.presetImpact)}
                  </span>
                </div>
                <div class="bench-drift-item__vals">
                  Run #${prevNum || '?'}: ${esc(item.prevDisplay)} &rarr; Run #${runMeta.runNumber}: ${esc(item.newDisplay)} (${esc(item.deltaDisplay)})
                </div>
                <div class="bench-drift-item__diag">
                  <strong>Likely guitar change:</strong> ${esc(item.likelyChange)}<br/>
                  <strong>Possible test slip:</strong> ${esc(item.possibleSlip)}
                </div>
              </div>
            `
          )
          .join('');

        const confirmBoxHtml = st.showConfirmChangeBox
          ? `
            <div class="bench-confirm-box">
              <label class="bench-label" for="bench-confirm-note">
                <span>Log what changed on ${esc(st.activeGuitar?.name || 'this guitar')} (starts new variance baseline Epoch #${(st.activeGuitar?.baselineEpoch || 1) + 1}):</span>
              </label>
              <input
                id="bench-confirm-note"
                type="text"
                class="bench-input"
                maxlength="220"
                value="${esc(st.confirmChangeNote)}"
                placeholder="e.g. Restrung with .010s, switched to '50s wiring, adjusted bridge saddles…"
              />
              <div class="bench-controls-group">
                <button type="button" class="pill-action-btn pill-action-btn--gold" data-bench-act="submit-confirm-change" data-run-id="${esc(runMeta.runId)}">
                  Confirm Guitar Change &amp; Set Baseline
                </button>
                <button type="button" class="pill-action-btn" data-bench-act="keep-same-epoch" data-run-id="${esc(runMeta.runId)}">
                  No Hardware Change (Keep in Current Variance Epoch)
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
            <div class="bench-drift-card__hdr">
              <div>
                <h4 class="bench-drift-card__title">&#9888; Meaningful Differences Detected vs. Run #${prevNum || runMeta.runNumber - 1}</h4>
                <p class="bench-drift-card__lead">
                  These shifts exceed normal run-to-run measurement variance. Was this a process slip during the check, or did you modify/service the guitar?
                </p>
              </div>
            </div>

            <div class="bench-drift-list">${itemsHtml}</div>

            ${confirmBoxHtml}

            <div class="bench-drift-actions">
              <button type="button" class="pill-action-btn pill-action-btn--gold" data-bench-act="discuss-drift-chat">
                Discuss With AmpTailor in Chat &rarr;
              </button>
              ${
                flagged.length > 0
                  ? `<button type="button" class="pill-action-btn pill-action-btn--accent" data-bench-act="retest-flagged" data-run-id="${esc(runMeta.runId)}">
                      Re-Test Only Flagged Step${flagged.length > 1 ? 's' : ''} (${flagged.length})
                    </button>`
                  : ''
              }
              <button type="button" class="pill-action-btn" data-bench-act="toggle-confirm-box">
                Confirm Guitar Change…
              </button>
              <button type="button" class="pill-action-btn" data-bench-act="discard-run" data-run-id="${esc(runMeta.runId)}">
                Measurement Slip — Discard Run
              </button>
            </div>
          </div>
        `;
      }

      if (!driftReport.hasMeaningfulDrift && prevNum) {
        return `
          <div class="bench-variance-bar">
            <span>&#10003; <strong>Variance Confirmed vs. Run #${prevNum}:</strong> All 13 metrics fall within physical repeatability budgets.</span>
            <button type="button" class="pill-action-btn" data-bench-act="switch-tab" data-tab="variance">
              View CV% Table &rarr;
            </button>
          </div>
        `;
      }

      if (runMeta.resolution === 'change_confirmed') {
        return `
          <div class="bench-epoch-bar">
            <span>&#9733; <strong>Confirmed Baseline (Epoch #${runMeta.epoch || 1}):</strong> ${esc(runMeta.changeNote || 'Hardware / setup update')}</span>
            ${
              runMeta.hasPresetImpactDrift
                ? `<button type="button" class="pill-action-btn pill-action-btn--gold" data-bench-act="send-to-chat">
                    Re-Tailor Tone Around New Baseline &rarr;
                  </button>`
                : ''
            }
          </div>
        `;
      }

      return '';
    }

    function renderScorecardTabHtml() {
      if (st.showAddGuitarForm || !st.activeGuitar) {
        return `<div class="bench-scroll">${renderAddGuitarFormCard()}</div>`;
      }

      const isHistorical =
        Boolean(st.viewingHistoricalRunId) &&
        st.viewingHistoricalRunId !== (st.latestRun?.runId || '');
      const sc = isHistorical ? st.viewingScorecard : st.latestScorecard;
      const runMeta = isHistorical ? st.viewingRunMeta : st.latestRun;
      const driftRep = isHistorical ? st.viewingDriftReport : st.latestDriftReport;

      if (!sc) {
        const ctrlText =
          st.activeGuitar.controlStyle === 'standard'
            ? 'Standard (Neck / Bridge)'
            : 'Les Paul (Rhythm / Treble • 4 Knobs)';
        return `
          <div class="bench-scroll">
            ${renderAudioQuickBar()}
            <div class="bench-panel" style="padding:20px 18px;text-align:center;align-items:center;">
              <span class="bench-stamp-badge">Ready for Baseline Run #1</span>
              <h3 style="margin:6px 0 4px;font-family:var(--font-display);font-size:20px;color:var(--paper-sheet);">
                ${esc(st.activeGuitar.name)}
              </h3>
              <p style="margin:0 0 12px;font-size:12.5px;line-height:1.54;color:var(--cream-muted-dark);max-width:460px;">
                ${Number(st.activeGuitar.scaleLengthInches || 24.75).toFixed(2)}&Prime; Scale &bull; ${ctrlText}.
                Run the consolidated 11-step event-driven <code>1 M&Omega;</code> Bench Check (~2 min) to lock this guitar's 13-metric electrical &amp; acoustic baseline.
              </p>
              <button
                type="button"
                class="brass-cta-btn"
                style="max-width:390px;"
                data-bench-act="begin-run"
                ${st.loading || !st.devices.length ? 'disabled' : ''}
              >
                <span>${st.loading ? 'Preparing Bench Engine…' : 'Start Run #1 Bench Check (11 Steps • ~2 min) \u2192'}</span>
              </button>
            </div>
          </div>
        `;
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
              const badgeCls =
                statusKey === 'healthy'
                  ? 'bench-badge--healthy'
                  : statusKey === 'attention'
                    ? 'bench-badge--attention'
                    : 'bench-badge--inconclusive';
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
              const isOpen = Boolean(st.expandAll || st.expandedMetrics[m.number]);

              return `
                <div class="bench-metric-card" data-bench-act="toggle-metric" data-metric-num="${m.number}">
                  <div class="bench-metric-card__top">
                    <span class="bench-metric-card__name">
                      <span class="bench-metric-card__num">${m.number}.</span>${esc(m.title)}
                    </span>
                    <span class="bench-badge ${badgeCls}">${esc(m.status)}</span>
                  </div>
                  <div class="bench-metric-card__val">${esc(m.measuredValue)}</div>
                  <div class="bench-range-wrap">
                    <div class="bench-range-bar">
                      <div class="bench-range-sweet" style="left:${sweetLeft}%;width:${sweetWidth}%;"></div>
                      <div class="bench-range-pin ${pinCls}" style="left:${pinPos}%;"></div>
                    </div>
                    <div class="bench-range-caption">
                      <span>${esc(m.typicalRangeLabel)}</span>
                      <span class="bench-range-toggle">${isOpen ? 'Hide \u25B4' : 'Details \u25BE'}</span>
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
      const historicalBanner = isHistorical
        ? `
          <div class="bench-epoch-bar">
            <span>Inspecting Historical <strong>Run #${runMeta?.runNumber || '?'}</strong> (${esc(runMeta?.status === 'discarded' ? 'Discarded' : fmtShortDate(runMeta?.createdAt))})</span>
            <button type="button" class="pill-action-btn pill-action-btn--gold" data-bench-act="back-to-latest">
              &larr; Return to Latest Baseline (Run #${st.latestRun?.runNumber || 1})
            </button>
          </div>
        `
        : renderDriftBannerHtml(runMeta, driftRep);

      return `
        <div class="bench-scroll">
          ${historicalBanner}

          <div class="bench-score-hero">
            <div class="bench-score-hero__top">
              <div>
                <h3 class="bench-score-hero__title">
                  Run #${runMeta?.runNumber || 1} &mdash; ${esc(st.activeGuitar.name)}
                </h3>
                <div class="bench-score-hero__specs">
                  ${Number(sc.scaleLengthInches || 24.75).toFixed(2)}&Prime; Scale &bull; ${esc(sc.detectedTuning || 'Standard')} &bull; ${esc(sc.detectedStringSet || 'Measured Set')}
                  ${runMeta?.createdAt ? ` &bull; ${esc(fmtShortDate(runMeta.createdAt))}` : ''}
                </div>
              </div>
              <button type="button" class="pill-action-btn pill-action-btn--gold" data-bench-act="send-to-chat">
                Send Scorecard to Chat &rarr;
              </button>
            </div>

            <div class="bench-controls-row" style="padding-top:0;">
              <div class="bench-summary-pills">
                <span class="bench-badge bench-badge--healthy">${sc.healthyCount ?? 0}/${totalCount} Healthy</span>
                ${
                  (sc.attentionCount ?? 0) > 0
                    ? `<span class="bench-badge bench-badge--attention">${sc.attentionCount} Attention</span>`
                    : ''
                }
                ${
                  (sc.inconclusiveCount ?? 0) > 0
                    ? `<span class="bench-badge bench-badge--inconclusive">${sc.inconclusiveCount} Inconclusive</span>`
                    : ''
                }
              </div>
              <div class="bench-controls-group">
                <button type="button" class="pill-action-btn" data-bench-act="toggle-expand-all">
                  ${st.expandAll ? 'Compact Notes' : 'Expand All Notes'}
                </button>
              </div>
            </div>
          </div>

          ${groupsHtml}
        </div>
      `;
    }

    function renderVarianceTabHtml() {
      if (!st.activeGuitar) {
        return `<div class="bench-scroll">${renderAddGuitarFormCard()}</div>`;
      }

      const vm = st.varianceMatrix || { baselineEpoch: 1, runCount: 0, columns: [], rows: [] };
      const cols = Array.isArray(vm.columns) ? vm.columns : [];
      const rows = Array.isArray(vm.rows) ? vm.rows : [];
      const allRuns = [...(st.activeGuitar.runs || [])].sort(
        (a, b) => (b.runNumber || 0) - (a.runNumber || 0)
      );

      let matrixHtml = '';
      if (cols.length >= 1 && rows.length > 0) {
        const colHeaders = cols.map((c) => `<th>Run #${c.runNumber}</th>`).join('');
        const bodyRows = rows
          .map((r) => {
            const valCells = r.values
              .map((v) => `<td class="bench-var-mono">${esc(v.formatted)}</td>`)
              .join('');
            const stBadge =
              cols.length < 2
                ? `<span class="bench-badge bench-badge--inconclusive">Baseline</span>`
                : r.status === 'shifted'
                  ? `<span class="bench-badge bench-badge--attention">Shifted</span>`
                  : `<span class="bench-badge bench-badge--healthy">Stable</span>`;
            return `
              <tr>
                <td class="bench-var-metric">${esc(r.label)}</td>
                ${valCells}
                <td class="bench-var-mono">${esc(r.formattedMean)}</td>
                <td class="bench-var-mono">${esc(r.formattedAbsDelta)}</td>
                <td class="bench-var-mono">${esc(r.formattedCv)}</td>
                <td>${stBadge}</td>
              </tr>
            `;
          })
          .join('');

        matrixHtml = `
          <div class="bench-panel">
            <div class="bench-controls-row" style="padding-top:0;">
              <div>
                <div class="bench-label">
                  <span>Multi-Run Repeatability &amp; Variance Matrix (Epoch #${vm.baselineEpoch})</span>
                </div>
                <div style="font-size:12px;color:var(--cream-muted-dark);margin-top:2px;">
                  ${
                    cols.length >= 2
                      ? `Comparing ${cols.length} active runs in Epoch #${vm.baselineEpoch} (Mean, latest |Δ|, and sample CV%).`
                      : `1 active run in Epoch #${vm.baselineEpoch}. Run a second pass on the untouched guitar to populate |Δ| and CV% repeatability.`
                  }
                </div>
              </div>
            </div>
            <div class="bench-table-wrap">
              <table class="bench-var-table">
                <thead>
                  <tr>
                    <th>Metric</th>
                    ${colHeaders}
                    <th>Mean</th>
                    <th>|&Delta;|</th>
                    <th>CV%</th>
                    <th>Status</th>
                  </tr>
                </thead>
                <tbody>
                  ${bodyRows}
                </tbody>
              </table>
            </div>
          </div>
        `;
      } else {
        matrixHtml = `
          <div class="bench-panel">
            <div style="font-size:12.5px;color:var(--cream-muted-dark);">
              No active Bench Check runs recorded yet for <strong>${esc(st.activeGuitar.name)}</strong>. Complete Run #1 and Run #2 to audit run-to-run repeatability (Mean, |&Delta;|, and CV%).
            </div>
          </div>
        `;
      }

      const runsListHtml = allRuns.length
        ? allRuns
            .map((r) => {
              const isLatest = r.runId === st.latestRun?.runId && r.status === 'active';
              const isDisc = r.status === 'discarded';
              let badgeHtml = '';
              if (isDisc) {
                badgeHtml = `<span class="bench-badge bench-badge--inconclusive">Discarded</span>`;
              } else if (r.resolution === 'needs_review' && r.hasMeaningfulDrift) {
                badgeHtml = `<span class="bench-badge bench-badge--attention">Drift Review</span>`;
              } else if (r.resolution === 'change_confirmed') {
                badgeHtml = `<span class="bench-badge bench-badge--healthy">Epoch #${r.epoch} Baseline</span>`;
              } else if (r.resolution === 'variance_confirmed') {
                badgeHtml = `<span class="bench-badge bench-badge--healthy">Variance Confirmed</span>`;
              } else {
                badgeHtml = `<span class="bench-badge bench-badge--healthy">Baseline</span>`;
              }

              return `
                <div class="bench-run-row ${isLatest ? 'bench-run-row--latest' : ''} ${isDisc ? 'bench-run-row--discarded' : ''}">
                  <div>
                    <div class="bench-run-row__title">
                      <span>Run #${r.runNumber}</span>
                      ${isLatest ? `<span class="bench-stamp-badge">Active Latest</span>` : ''}
                      ${badgeHtml}
                    </div>
                    <div class="bench-run-row__meta">
                      ${esc(fmtShortDate(r.createdAt))} &bull; Epoch #${r.epoch || 1} &bull; ${r.healthyCount ?? 0}/13 Healthy
                      ${r.detectedTuning ? ` &bull; ${esc(r.detectedTuning)}` : ''}
                      ${r.detectedStringSet ? ` &bull; ${esc(r.detectedStringSet)}` : ''}
                    </div>
                    ${r.changeNote ? `<div class="bench-run-row__note">&ldquo;${esc(r.changeNote)}&rdquo;</div>` : ''}
                  </div>
                  <div class="bench-controls-group">
                    <button type="button" class="pill-action-btn" data-bench-act="view-run" data-run-id="${esc(r.runId)}">
                      View Scorecard
                    </button>
                    ${
                      !isDisc && Array.isArray(r.flaggedStepIds) && r.flaggedStepIds.length > 0
                        ? `<button type="button" class="pill-action-btn pill-action-btn--accent" data-bench-act="retest-flagged" data-run-id="${esc(r.runId)}">
                            Re-Test (${r.flaggedStepIds.length})
                          </button>`
                        : ''
                    }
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
            .join('')
        : `<div style="font-size:12px;color:var(--cream-faint-dark);">No runs recorded yet.</div>`;

      return `
        <div class="bench-scroll">
          ${matrixHtml}
          <div class="bench-panel">
            <div class="bench-label">
              <span>Run Timeline &amp; Service Log</span>
              <span>${allRuns.length} total</span>
            </div>
            <div style="display:flex;flex-direction:column;gap:8px;">
              ${runsListHtml}
            </div>
          </div>
        </div>
      `;
    }

    function renderSetupTabHtml() {
      if (!st.activeGuitar) {
        return `<div class="bench-scroll">${renderAddGuitarFormCard()}</div>`;
      }
      const d = st.editDraft;
      return `
        <div class="bench-scroll">
          ${renderAudioQuickBar()}

          <div class="bench-panel">
            <div class="bench-controls-row" style="padding-top:0;">
              <span class="bench-label">Active Guitar Profile (memory/guitars/)</span>
              <button type="button" class="pill-action-btn" data-bench-act="open-add-guitar">
                + Add Another Guitar…
              </button>
            </div>

            <div class="bench-field">
              <label class="bench-label" for="bench-edit-name"><span>Guitar Name</span></label>
              <input id="bench-edit-name" type="text" class="bench-input" maxlength="80" value="${esc(d.name)}" autocomplete="off" />
            </div>

            <div class="bench-field">
              <span class="bench-label">Control Layout</span>
              <div class="bench-seg">
                <button type="button" class="bench-seg-btn ${d.controlStyle === 'les_paul' ? 'active' : ''}" data-bench-act="edit-set-controls" data-val="les_paul">
                  Les Paul (Rhythm / Treble &bull; 4 Knobs)
                </button>
                <button type="button" class="bench-seg-btn ${d.controlStyle === 'standard' ? 'active' : ''}" data-bench-act="edit-set-controls" data-val="standard">
                  Standard (Neck / Bridge)
                </button>
              </div>
            </div>

            <div class="bench-field-grid">
              <div class="bench-field">
                <span class="bench-label">Scale Length</span>
                <div class="bench-seg">
                  <button type="button" class="bench-seg-btn ${d.scaleMode === '24.75' ? 'active' : ''}" data-bench-act="edit-set-scale" data-val="24.75">24.75&Prime;</button>
                  <button type="button" class="bench-seg-btn ${d.scaleMode === '25.5' ? 'active' : ''}" data-bench-act="edit-set-scale" data-val="25.5">25.5&Prime;</button>
                  <button type="button" class="bench-seg-btn ${d.scaleMode === 'custom' ? 'active' : ''}" data-bench-act="edit-set-scale" data-val="custom">Custom</button>
                </div>
                ${
                  d.scaleMode === 'custom'
                    ? `<input id="bench-edit-custom-scale" type="number" step="0.05" min="20" max="30" class="bench-input" value="${esc(d.customScaleInches)}" style="margin-top:5px;" />`
                    : ''
                }
              </div>

              <div class="bench-field">
                <span class="bench-label">String Gauge</span>
                <div class="bench-seg">
                  <button type="button" class="bench-seg-btn ${d.knownStringSet === 'auto' ? 'active' : ''}" data-bench-act="edit-set-gauge" data-val="auto">Auto</button>
                  <button type="button" class="bench-seg-btn ${d.knownStringSet === '009' ? 'active' : ''}" data-bench-act="edit-set-gauge" data-val="009">.009</button>
                  <button type="button" class="bench-seg-btn ${d.knownStringSet === '010' ? 'active' : ''}" data-bench-act="edit-set-gauge" data-val="010">.010</button>
                  <button type="button" class="bench-seg-btn ${d.knownStringSet === '011' ? 'active' : ''}" data-bench-act="edit-set-gauge" data-val="011">.011</button>
                </div>
              </div>
            </div>

            <div class="bench-field">
              <label class="bench-label" for="bench-edit-notes"><span>Guitar Notes</span></label>
              <input id="bench-edit-notes" type="text" class="bench-input" maxlength="240" value="${esc(d.notes)}" placeholder="Pickups, wiring, setup notes…" autocomplete="off" />
            </div>

            <div class="bench-controls-row">
              <button type="button" class="pill-action-btn pill-action-btn--gold" data-bench-act="save-guitar-profile" ${st.loading ? 'disabled' : ''}>
                Save Guitar Profile &amp; Audio Routing
              </button>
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
      const cStyle = activeControlStyle();
      const badge = cStyle === 'standard' ? spec.standardBadge : spec.lesPaulBadge;
      const prompt = cStyle === 'standard' ? spec.standardPrompt : spec.lesPaulPrompt;
      const isRetryPill = st.attempt > 1;

      const s1CueHtml =
        spec.id === 's1_shielding_safety'
          ? `
            <div id="bench-s1-cue" class="${st.liveSubPhase === 'touch_strings' ? 'bench-s1-cue bench-s1-cue--touch' : 'bench-s1-cue'}">
              ${
                st.liveSubPhase === 'touch_strings'
                  ? 'NOW REST PALM FLAT ON ALL 6 STRINGS'
                  : 'KEEP BOTH HANDS COMPLETELY OFF THE GUITAR (0 – 3.5s)'
              }
            </div>
          `
          : '';

      const hasSlots = Array.isArray(spec.slotLabels) && spec.slotLabels.length > 0;
      const slotsHtml = hasSlots
        ? `
          <div class="bench-slots-wrap">
            <div class="bench-slots-caption">
              <span>${spec.triggerMode === 'event_notes' ? 'Live Note Check-Off (auto-advances when all boxes turn green)' : 'Step Sequence'}</span>
              <span id="bench-slots-count">${st.liveCheckedSlots.length}/${spec.slotLabels.length} checked</span>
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
            <div class="bench-banner__hdr">
              <span>&#10003; Step Validated</span>
              <span>Quality ${Number(st.lastResult.qualityScore || 0).toFixed(0)}</span>
            </div>
            <div>${esc(st.lastResult.summaryText || 'Clean take captured.')}</div>
          </div>
        `;
      } else if (
        (st.execPhase === 'retry_wait' || st.execPhase === 'retry_exhausted') &&
        st.lastResult &&
        !st.lastResult.valid
      ) {
        const hdrLeft =
          st.execPhase === 'retry_wait'
            ? `Adjust &amp; Retry &bull; Best-of-3 Active`
            : `3 Attempts Logged &bull; Advancing`;
        const hdrRight =
          st.execPhase === 'retry_wait'
            ? `<span id="bench-retry-cd">Try ${st.attempt + 1} in ${st.retryCountdownSec}s</span>`
            : `Try 3/3`;
        bannerHtml = `
          <div class="bench-banner bench-banner--retry">
            <div class="bench-banner__hdr">
              <span>&#9888; ${hdrLeft}</span>
              ${hdrRight}
            </div>
            <div>${esc(st.lastResult.retryPrompt || st.lastResult.summaryText || 'Please retry this step.')}</div>
          </div>
        `;
      } else if (st.execPhase === 'error' && st.errorText) {
        bannerHtml = `
          <div class="bench-banner bench-banner--retry">
            <div class="bench-banner__hdr">
              <span>Capture Issue</span>
            </div>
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
        ? `Targeted Re-Test (${st.stepIdx + 1} of ${total} • Bench Step #${spec.order})`
        : `Step ${spec.order} of ${total}`;

      return `
        <div class="bench-prog-hdr">
          <div class="bench-prog-top">
            <span class="bench-step-counter">${esc(stepHeading)} &mdash; ${esc(st.activeGuitar?.name || '')}</span>
            <div class="bench-controls-group">
              <span class="bench-attempt-pill ${isRetryPill ? 'bench-attempt-pill--retry' : ''}">
                Attempt ${st.attempt} of 3
              </span>
              <button type="button" class="pill-action-btn" data-bench-act="toggle-voice-live">
                Voice: ${st.voiceTalkback ? 'On' : 'Off'}
              </button>
              <button type="button" class="pill-action-btn" data-bench-act="abort-run">
                Cancel Run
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
                <span id="bench-db-lbl" class="bench-db-readout">
                  ${st.liveRmsDb <= -115 ? 'Floor < -115 dBFS' : `${st.liveRmsDb.toFixed(1)} dBFS`}
                </span>
              </div>
              <div class="bench-vu-track">
                <div id="bench-vu-fill" class="bench-vu-fill" style="width:${dbToMeterPct(st.liveRmsDb).toFixed(1)}%;"></div>
              </div>
              <div class="bench-timer-track">
                <div id="bench-timer-fill" class="bench-timer-fill" style="width:${timerPct.toFixed(1)}%;"></div>
              </div>
            </div>

            ${bannerHtml}

            <div class="bench-controls-row">
              <div class="bench-controls-group">
                <button type="button" class="pill-action-btn" data-bench-act="prev-step" ${st.stepIdx === 0 || st.scoring ? 'disabled' : ''}>
                  &larr; Prev
                </button>
                <button type="button" class="pill-action-btn ${st.paused ? 'pill-action-btn--gold' : ''}" data-bench-act="pause-resume" ${st.scoring ? 'disabled' : ''}>
                  ${st.paused ? 'Resume' : 'Pause'}
                </button>
                <button type="button" class="pill-action-btn" data-bench-act="redo-step" ${st.scoring ? 'disabled' : ''}>
                  Re-do Step
                </button>
                <button type="button" class="pill-action-btn" data-bench-act="skip-step" ${st.scoring ? 'disabled' : ''}>
                  Skip &rarr;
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
                  ${st.finishingEarly ? 'Checking…' : 'Done / Check Step \u2713'}
                </button>
                ${
                  st.completedStepsCount > 0 || st.isPartialRetest
                    ? `<button type="button" class="pill-action-btn pill-action-btn--accent" data-bench-act="score-now" ${st.scoring ? 'disabled' : ''}>
                        ${st.scoring ? 'Scoring…' : st.isPartialRetest ? 'Re-Score Run' : 'Score Now'}
                      </button>`
                    : ''
                }
              </div>
            </div>
          </div>
        </div>
      `;
    }

    function renderWorkbenchHeaderHtml() {
      const g = st.activeGuitar;
      const activeRunsCnt = (g?.runs || []).filter((r) => r.status === 'active').length;
      const totalRunsCnt = (g?.runs || []).length;
      const cText = g
        ? g.controlStyle === 'standard'
          ? 'Standard (Neck / Bridge)'
          : 'Les Paul 4-Knob'
        : '1 MΩ Guitar Locker';
      const subText = g
        ? `${Number(g.scaleLengthInches || 24.75).toFixed(2)}" Scale • ${cText} • ${
            st.latestRun
              ? `Latest Baseline: Run #${st.latestRun.runNumber} (Epoch #${g.baselineEpoch || 1})`
              : 'No runs recorded yet'
          }`
        : 'Register your electric guitar to track 1 MΩ Bench Check baselines';

      return `
        <div class="bench-wb-header">
          <div class="bench-wb-header__top">
            <div>
              <div class="bench-wb-title-row">
                <span class="bench-stamp-badge">1 M&Omega; Workbench</span>
                <h2 class="bench-wb-title">${esc(g ? g.name : 'Guitar Workbench')}</h2>
              </div>
              <div class="bench-wb-sub">${esc(subText)}</div>
            </div>
            <div class="bench-controls-group">
              ${
                g
                  ? `<button type="button" class="pill-action-btn pill-action-btn--gold" data-bench-act="begin-run" ${st.loading || !st.devices.length ? 'disabled' : ''}>
                      + New Bench Check Run
                    </button>`
                  : ''
              }
            </div>
          </div>

          <div class="bench-wb-tabs" role="tablist">
            <button type="button" class="bench-wb-tab ${st.tab === 'scorecard' ? 'active' : ''}" data-bench-act="switch-tab" data-tab="scorecard">
              <span>Latest Scorecard</span>
              ${
                st.latestRun?.hasMeaningfulDrift && st.latestRun?.resolution === 'needs_review'
                  ? `<span class="bench-wb-tab__count">Review</span>`
                  : ''
              }
            </button>
            <button type="button" class="bench-wb-tab ${st.tab === 'variance' ? 'active' : ''}" data-bench-act="switch-tab" data-tab="variance">
              <span>Runs &amp; Variance</span>
              <span class="bench-wb-tab__count">${activeRunsCnt}${totalRunsCnt > activeRunsCnt ? `/${totalRunsCnt}` : ''}</span>
            </button>
            <button type="button" class="bench-wb-tab ${st.tab === 'setup' ? 'active' : ''}" data-bench-act="switch-tab" data-tab="setup">
              <span>Guitar &amp; Audio Setup</span>
            </button>
          </div>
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

      let tabBody = '';
      if (st.tab === 'variance') tabBody = renderVarianceTabHtml();
      else if (st.tab === 'setup') tabBody = renderSetupTabHtml();
      else tabBody = renderScorecardTabHtml();

      rootEl.innerHTML = `
        ${renderWorkbenchHeaderHtml()}
        ${tabBody}
      `;
    }

    // -----------------------------------------------------------------------
    // Event Listeners
    // -----------------------------------------------------------------------

    if (launchBtnEl) {
      launchBtnEl.addEventListener('click', () => openBench({ tab: 'scorecard' }));
    }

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
      if (id === 'bench-add-name') st.addDraft.name = e.target.value;
      else if (id === 'bench-add-custom-scale') st.addDraft.customScaleInches = e.target.value;
      else if (id === 'bench-add-notes') st.addDraft.notes = e.target.value;
      else if (id === 'bench-edit-name') st.editDraft.name = e.target.value;
      else if (id === 'bench-edit-custom-scale') st.editDraft.customScaleInches = e.target.value;
      else if (id === 'bench-edit-notes') st.editDraft.notes = e.target.value;
      else if (id === 'bench-confirm-note') st.confirmChangeNote = e.target.value;
    });

    rootEl.addEventListener('click', async (e) => {
      const target = e.target.closest('[data-bench-act]');
      if (!target) return;
      const act = target.getAttribute('data-bench-act');

      if (act === 'close-bench') {
        await closeBenchToOverview();
      } else if (act === 'switch-tab') {
        st.tab = target.getAttribute('data-tab') || 'scorecard';
        st.showAddGuitarForm = false;
        render();
      } else if (act === 'open-add-guitar') {
        st.showAddGuitarForm = true;
        st.tab = 'scorecard';
        render();
      } else if (act === 'cancel-add-guitar') {
        st.showAddGuitarForm = false;
        render();
      } else if (act === 'add-set-controls') {
        st.addDraft.controlStyle =
          target.getAttribute('data-val') === 'standard' ? 'standard' : 'les_paul';
        render();
      } else if (act === 'add-set-scale') {
        st.addDraft.scaleMode = target.getAttribute('data-val') || '24.75';
        render();
      } else if (act === 'add-set-gauge') {
        st.addDraft.knownStringSet = target.getAttribute('data-val') || 'auto';
        render();
      } else if (act === 'submit-add-guitar') {
        await handleCreateNewGuitar();
      } else if (act === 'edit-set-controls') {
        st.editDraft.controlStyle =
          target.getAttribute('data-val') === 'standard' ? 'standard' : 'les_paul';
        render();
      } else if (act === 'edit-set-scale') {
        st.editDraft.scaleMode = target.getAttribute('data-val') || '24.75';
        render();
      } else if (act === 'edit-set-gauge') {
        st.editDraft.knownStringSet = target.getAttribute('data-val') || 'auto';
        render();
      } else if (act === 'save-guitar-profile') {
        await handleSaveGuitarProfile();
      } else if (act === 'refresh-devices') {
        await bootstrapBench({ silent: false });
        notify('Rescanned CoreAudio interfaces');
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
        st.view = 'workbench';
        render();
      } else if (act === 'retest-flagged') {
        const rId = target.getAttribute('data-run-id') || st.latestRun?.runId;
        const rMeta = (st.activeGuitar?.runs || []).find((x) => x.runId === rId) || st.latestRun;
        const flagged =
          rMeta?.flaggedStepIds?.length
            ? rMeta.flaggedStepIds
            : st.latestDriftReport?.flaggedStepIds || [];
        await startPartialStepRetest(rId, flagged);
      } else if (act === 'toggle-confirm-box') {
        st.showConfirmChangeBox = !st.showConfirmChangeBox;
        render();
      } else if (act === 'submit-confirm-change') {
        const rId = target.getAttribute('data-run-id') || st.latestRun?.runId;
        await handleResolveRun(rId, 'confirm_change', st.confirmChangeNote);
      } else if (act === 'keep-same-epoch') {
        const rId = target.getAttribute('data-run-id') || st.latestRun?.runId;
        await handleResolveRun(rId, 'confirm_variance', st.confirmChangeNote);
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
          await onSendScorecardToChat(md, st.activeGuitar?.name || 'Guitar Drift Check');
        }
      } else if (act === 'pause-resume') {
        await pauseOrResumeStep();
      } else if (act === 'redo-step') {
        await redoCurrentStep();
      } else if (act === 'skip-step') {
        await skipCurrentStep();
      } else if (act === 'prev-step') {
        await goPrevStep();
      } else if (act === 'finish-step') {
        await finishCurrentCaptureEarly();
      } else if (act === 'score-now') {
        await finishAndScoreSession();
      } else if (act === 'toggle-metric') {
        const num = Number(target.getAttribute('data-metric-num'));
        const activeSc = st.viewingScorecard || st.latestScorecard;
        if (st.expandAll) {
          st.expandAll = false;
          const allMap = {};
          for (const m of activeSc?.metrics || []) {
            allMap[m.number] = m.number !== num;
          }
          st.expandedMetrics = allMap;
        } else {
          st.expandedMetrics[num] = !st.expandedMetrics[num];
        }
        render();
      } else if (act === 'toggle-expand-all') {
        st.expandAll = !st.expandAll;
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

    // Bootstrap topbar guitar picker and open right-hand Guitar Workbench immediately
    openBench({ tab: 'scorecard' });

    return {
      openBench,
      closeBenchToOverview,
      syncForConversation,
      bootstrapBench,
      getState: () => st,
    };
  }

  window.createGuitarBenchStage = createGuitarBenchStage;
})();
