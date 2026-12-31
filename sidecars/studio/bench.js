/**
 * AmpTailor Studio — Universal 1 MΩ Guitar Bench Check Stage Controller (v2)
 *
 * Event-driven 11-step live protocol with real-time `checkedSlots` note check-off,
 * Step 1 mid-step "NOW REST PALM FLAT ON ALL 6 STRINGS" flip banner, `SIGUSR1`
 * early finish ("Done / Check Step"), Best-of-3 retry engine, and 13-Metric
 * Plain-English Guitar Scorecard.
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

  function formatScorecardForChat(sc) {
    const lines = [];
    lines.push(
      `Here is my measured **1 MΩ Guitar Bench Check Scorecard (v2)** for **${sc.guitarName || 'my guitar'}** (\`${Number(sc.scaleLengthInches || 24.75).toFixed(2)}"\` scale, \`${sc.detectedTuning || 'Standard'}\`, \`${sc.detectedStringSet || 'detected set'}\` — **${sc.healthyCount} Healthy**, **${sc.attentionCount} Attention**, **${sc.inconclusiveCount} Inconclusive**):`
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
    if (sc.markdownPath) {
      lines.push(`*(Full local report saved in \`${sc.markdownPath}\`.)*`);
      lines.push('');
    }
    lines.push(
      'Walk me through what stands out on this guitar—any setup tweaks worth doing, and how we should tailor my amp/modeler input and EQ around these measurements.'
    );
    return lines.join('\n');
  }

  function createGuitarBenchStage({
    stageFrameEl,
    plaqueEl,
    rootEl,
    launchBtnEl,
    callBenchApi,
    onSendScorecardToChat,
    showToast,
  }) {
    const st = {
      open: false,
      view: 'setup', // 'setup' | 'running' | 'scorecard'
      loading: false,
      scoring: false,

      // Hardware & setup config
      devices: [],
      selectedDeviceId: '',
      selectedChannel: 1,
      controlStyle: 'les_paul', // 'les_paul' | 'standard'
      scaleMode: '24.75', // '24.75' | '25.5' | 'custom'
      customScaleInches: '25.00',
      knownStringSet: 'auto', // 'auto' | '009' | '010' | '011'
      guitarName: '',
      voiceTalkback: true,

      // Steps & active session state
      steps: [],
      recentRuns: [],
      runId: '',
      stepIdx: 0,
      attempt: 1,
      paused: false,
      completedStepsCount: 0,

      // Live step execution state
      execPhase: 'idle', // 'speaking' | 'countdown' | 'capturing' | 'passed' | 'retry_wait' | 'retry_exhausted' | 'paused' | 'error'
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

      // Scorecard state
      scorecard: null,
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

    function getEffectiveScaleInches() {
      if (st.scaleMode === '24.75') return 24.75;
      if (st.scaleMode === '25.5') return 25.5;
      const parsed = parseFloat(st.customScaleInches);
      return Number.isFinite(parsed) && parsed >= 18 && parsed <= 32 ? parsed : 25.0;
    }

    function getSelectedDevice() {
      return (
        st.devices.find((d) => String(d.id) === String(st.selectedDeviceId)) ||
        st.devices[0] ||
        null
      );
    }

    function currentStepSpec() {
      return st.steps[st.stepIdx] || null;
    }

    async function bootstrapDevices({ silent = false } = {}) {
      st.loading = true;
      render();
      try {
        const data = await callBenchApi('bootstrap', {});
        if (!data || data.ok === false) {
          throw new Error(data?.error || 'Could not load CoreAudio devices');
        }
        st.devices = Array.isArray(data.devices) ? data.devices : [];
        st.steps = Array.isArray(data.steps) ? data.steps : st.steps;
        st.recentRuns = Array.isArray(data.recentRuns) ? data.recentRuns : [];

        if (
          !st.selectedDeviceId ||
          !st.devices.some((d) => String(d.id) === String(st.selectedDeviceId))
        ) {
          const defDev =
            st.devices.find((d) => d.id === data.defaultDeviceId) || st.devices[0] || null;
          st.selectedDeviceId = defDev ? String(defDev.id) : '';
          st.selectedChannel = defDev ? defDev.suggestedChannel || 1 : 1;
        } else {
          const curDev = getSelectedDevice();
          if (curDev && st.selectedChannel > curDev.inputChannels) {
            st.selectedChannel = curDev.suggestedChannel || 1;
          }
        }
      } catch (err) {
        if (!silent) notify(`Bench audio check: ${err.message}`);
      } finally {
        st.loading = false;
        render();
      }
    }

    function openBench({ initialView = '' } = {}) {
      st.open = true;
      if (initialView) st.view = initialView;
      stageFrameEl.classList.add('stage-frame--bench');
      plaqueEl.classList.add('hidden');
      rootEl.classList.remove('hidden');
      bootstrapDevices({ silent: true });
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
      plaqueEl.classList.remove('hidden');
    }

    // -----------------------------------------------------------------------
    // Guided Step Execution & Best-of-3 Retry Engine
    // -----------------------------------------------------------------------

    async function startNewBenchRun() {
      if (!st.steps.length) {
        await bootstrapDevices({ silent: false });
      }
      if (!st.devices.length) {
        notify('No CoreAudio input device detected.');
        return;
      }
      st.loading = true;
      render();
      try {
        const res = await callBenchApi('create_session', {
          guitarName: st.guitarName.trim() || 'Studio Bench Guitar',
          controlStyle: st.controlStyle,
          scaleLengthInches: getEffectiveScaleInches(),
          knownStringSet: st.knownStringSet,
        });
        if (!res || res.ok === false || !res.runId) {
          throw new Error(res?.error || 'Could not create bench session');
        }
        st.runId = res.runId;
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
      if (!isRetry) {
        st.lastResult = null;
      }
      st.liveTriggered = spec.triggerMode === 'fixed';
      st.liveRmsDb = -118.0;
      st.liveElapsedSec = 0;
      st.liveTargetSec = spec.durationSec || 6.0;

      if (!isRetry && st.voiceTalkback) {
        st.execPhase = 'speaking';
        render();
        const promptText =
          st.controlStyle === 'standard' ? spec.standardPrompt : spec.lesPaulPrompt;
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
          runId: st.runId,
          stepId: spec.id,
          attempt: st.attempt,
          deviceId: st.selectedDeviceId,
          channel: st.selectedChannel,
          controlStyle: st.controlStyle,
          scaleLengthInches: getEffectiveScaleInches(),
          knownStringSet: st.knownStringSet,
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
        }, 1450);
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
            text: 'Three tries recorded. Moving to the next step.',
            rate: 170,
          }).catch(() => {});
        }
        setTimeout(() => {
          if (myToken !== seqToken || st.paused) return;
          advanceToNextStep();
        }, 2100);
      }
    }

    function advanceToNextStep() {
      seqToken++;
      clearTimers();
      if (st.stepIdx + 1 < st.steps.length) {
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
          runId: st.runId,
          guitarName: st.guitarName.trim() || 'Studio Bench Guitar',
          controlStyle: st.controlStyle,
          scaleLengthInches: getEffectiveScaleInches(),
          knownStringSet: st.knownStringSet,
        });
        if (!res || res.ok === false || !res.scorecard) {
          throw new Error(res?.error || 'Could not score bench session');
        }
        st.scorecard = res.scorecard;
        if (Array.isArray(res.recentRuns)) st.recentRuns = res.recentRuns;
        autoExpandAttentionMetrics(st.scorecard);
        st.view = 'scorecard';
      } catch (err) {
        notify(`Scoring failed: ${err.message}`);
      } finally {
        st.scoring = false;
        render();
      }
    }

    async function loadSavedScorecard(runId) {
      if (!runId) return;
      st.loading = true;
      render();
      try {
        const res = await callBenchApi('load', { runId });
        if (!res || res.ok === false || !res.scorecard) {
          throw new Error(res?.error || 'Could not load scorecard');
        }
        st.scorecard = res.scorecard;
        autoExpandAttentionMetrics(st.scorecard);
        st.view = 'scorecard';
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
    // Fast Partial Meter & Live Slot Check-Off Updater (Zero DOM thrash)
    // -----------------------------------------------------------------------

    function buildPhaseStatusLabel(spec) {
      if (st.scoring) return 'Computing Best-of-3 13-Metric Scorecard…';
      if (st.finishingEarly) return 'Validating captured notes (< 150 ms)…';
      if (st.paused || st.execPhase === 'paused') return 'Paused — click Resume when ready';
      if (st.execPhase === 'speaking') return 'Speaking step guidance…';
      if (st.execPhase === 'countdown') return `Get ready — recording in ${st.countdownSec}…`;
      if (st.execPhase === 'capturing') {
        if ((spec?.triggerMode === 'onset' || spec?.triggerMode === 'event_notes') && !st.liveTriggered) {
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
          spec?.triggerMode === 'event_notes' && Array.isArray(spec.slotLabels) && spec.slotLabels.length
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
    // Full Stage Views Renderer
    // -----------------------------------------------------------------------

    function renderSetupView() {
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
          ? `<div class="bench-warn-note">Selected device looks like a built-in/virtual microphone. Connect a <code>1 M&Omega;</code> guitar interface (USB-C pocket interface, studio DI, or modeler) for true electrical &amp; pickup measurements.</div>`
          : '';

      const recentHtml =
        st.recentRuns.length > 0
          ? `
            <div class="bench-panel">
              <div class="bench-label">
                <span>Saved Bench Scorecards (Local Memory)</span>
                <span>${st.recentRuns.length}</span>
              </div>
              <div class="bench-recent-list">
                ${st.recentRuns
                  .slice(0, 5)
                  .map(
                    (r) => `
                    <button type="button" class="bench-recent-row" data-bench-act="load-run" data-run-id="${esc(r.runId)}">
                      <div>
                        <div class="bench-recent-row__title">${esc(r.guitarName)}</div>
                        <div class="bench-recent-row__meta">${esc(r.detectedTuning || 'Bench Profile')}${r.detectedStringSet ? ' • ' + esc(r.detectedStringSet) : ''}</div>
                      </div>
                      <span class="bench-badge bench-badge--healthy">${r.healthyCount}/${r.totalMetrics || 13} Healthy &rarr;</span>
                    </button>
                  `
                  )
                  .join('')}
              </div>
            </div>
          `
          : '';

      return `
        <div class="bench-scroll">
          <div class="bench-panel">
            <div class="bench-field-grid">
              <div class="bench-field">
                <label class="bench-label" for="bench-dev-sel">
                  <span>Audio Interface (CoreAudio)</span>
                  <button type="button" class="mini-act-btn" data-bench-act="refresh-devices" title="Rescan CoreAudio devices">&#8635; Rescan</button>
                </label>
                <select id="bench-dev-sel" class="bench-select" ${st.loading ? 'disabled' : ''}>
                  ${devOptions}
                </select>
              </div>

              <div class="bench-field">
                <label class="bench-label" for="bench-ch-sel">
                  <span>1 M&Omega; DI Input Channel</span>
                </label>
                <select id="bench-ch-sel" class="bench-select" ${st.loading ? 'disabled' : ''}>
                  ${chOptions.join('')}
                </select>
              </div>
            </div>

            ${builtInWarn}

            <div class="bench-field">
              <span class="bench-label">Control Labels</span>
              <div class="bench-seg" role="group" aria-label="Guitar control layout">
                <button type="button" class="bench-seg-btn ${st.controlStyle === 'les_paul' ? 'active' : ''}" data-bench-act="set-controls" data-val="les_paul">
                  Les Paul (Rhythm / Treble &bull; 4 Knobs)
                </button>
                <button type="button" class="bench-seg-btn ${st.controlStyle === 'standard' ? 'active' : ''}" data-bench-act="set-controls" data-val="standard">
                  Standard (Neck / Bridge)
                </button>
              </div>
            </div>

            <div class="bench-field-grid">
              <div class="bench-field">
                <span class="bench-label">Scale Length</span>
                <div class="bench-seg" role="group" aria-label="Scale length">
                  <button type="button" class="bench-seg-btn ${st.scaleMode === '24.75' ? 'active' : ''}" data-bench-act="set-scale" data-val="24.75">24.75&Prime;</button>
                  <button type="button" class="bench-seg-btn ${st.scaleMode === '25.5' ? 'active' : ''}" data-bench-act="set-scale" data-val="25.5">25.5&Prime;</button>
                  <button type="button" class="bench-seg-btn ${st.scaleMode === 'custom' ? 'active' : ''}" data-bench-act="set-scale" data-val="custom">Custom</button>
                </div>
                ${
                  st.scaleMode === 'custom'
                    ? `<input id="bench-custom-scale" type="number" step="0.05" min="20" max="30" class="bench-input" value="${esc(st.customScaleInches)}" placeholder="Inches (e.g. 25.0)" style="margin-top:4px;" />`
                    : ''
                }
              </div>

              <div class="bench-field">
                <span class="bench-label">String Gauge</span>
                <div class="bench-seg" role="group" aria-label="String gauge">
                  <button type="button" class="bench-seg-btn ${st.knownStringSet === 'auto' ? 'active' : ''}" data-bench-act="set-gauge" data-val="auto">Auto</button>
                  <button type="button" class="bench-seg-btn ${st.knownStringSet === '009' ? 'active' : ''}" data-bench-act="set-gauge" data-val="009">.009</button>
                  <button type="button" class="bench-seg-btn ${st.knownStringSet === '010' ? 'active' : ''}" data-bench-act="set-gauge" data-val="010">.010</button>
                  <button type="button" class="bench-seg-btn ${st.knownStringSet === '011' ? 'active' : ''}" data-bench-act="set-gauge" data-val="011">.011</button>
                </div>
              </div>
            </div>

            <div class="bench-field-grid">
              <div class="bench-field">
                <label class="bench-label" for="bench-guitar-name">
                  <span>Guitar Name / Tag</span>
                  <span class="bench-subnote">Private memory/</span>
                </label>
                <input
                  id="bench-guitar-name"
                  type="text"
                  class="bench-input"
                  maxlength="80"
                  value="${esc(st.guitarName)}"
                  placeholder="e.g. Sunburst Single-Cut, '62 S-Style…"
                  autocomplete="off"
                />
              </div>

              <div class="bench-field">
                <span class="bench-label">Voice Talkback</span>
                <div class="bench-seg" role="group" aria-label="Voice talkback">
                  <button type="button" class="bench-seg-btn ${st.voiceTalkback ? 'active' : ''}" data-bench-act="set-voice" data-val="on">On (Spoken)</button>
                  <button type="button" class="bench-seg-btn ${!st.voiceTalkback ? 'active' : ''}" data-bench-act="set-voice" data-val="off">Off (Visual)</button>
                </div>
              </div>
            </div>

            <button
              type="button"
              class="brass-cta-btn"
              data-bench-act="begin-run"
              ${st.loading || !st.devices.length ? 'disabled' : ''}
            >
              <span>${st.loading ? 'Preparing Bench Engine…' : `Start Guided Bench Check (${st.steps.length || 11} Steps • ~2 min) \u2192`}</span>
            </button>
          </div>

          ${recentHtml}
        </div>
      `;
    }

    function renderRunningView() {
      const spec = currentStepSpec();
      if (!spec) return '';
      const total = st.steps.length || 11;
      const progPct = (((st.stepIdx + (st.execPhase === 'passed' ? 1 : 0.25)) / total) * 100).toFixed(1);
      const badge = st.controlStyle === 'standard' ? spec.standardBadge : spec.lesPaulBadge;
      const prompt = st.controlStyle === 'standard' ? spec.standardPrompt : spec.lesPaulPrompt;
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

      return `
        <div class="bench-prog-hdr">
          <div class="bench-prog-top">
            <span class="bench-step-counter">Step ${spec.order} of ${total}</span>
            <div class="bench-controls-group">
              <span class="bench-attempt-pill ${isRetryPill ? 'bench-attempt-pill--retry' : ''}">
                Attempt ${st.attempt} of 3
              </span>
              <button type="button" class="pill-action-btn" data-bench-act="toggle-voice-live">
                Voice: ${st.voiceTalkback ? 'On' : 'Off'}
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
                  st.completedStepsCount > 0
                    ? `<button type="button" class="pill-action-btn pill-action-btn--accent" data-bench-act="score-now" ${st.scoring ? 'disabled' : ''}>
                        ${st.scoring ? 'Scoring…' : 'Score Now'}
                      </button>`
                    : ''
                }
              </div>
            </div>
          </div>
        </div>
      `;
    }

    function renderScorecardView() {
      const sc = st.scorecard;
      if (!sc) return '';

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

      return `
        <div class="bench-scroll">
          <div class="bench-score-hero">
            <div class="bench-score-hero__top">
              <div>
                <h3 class="bench-score-hero__title">${esc(sc.guitarName || 'Measured Guitar')}</h3>
                <div class="bench-score-hero__specs">
                  ${Number(sc.scaleLengthInches || 24.75).toFixed(2)}&Prime; Scale &bull; ${esc(sc.detectedTuning || 'Standard')} &bull; ${esc(sc.detectedStringSet || 'Measured Set')}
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
                <button type="button" class="pill-action-btn" data-bench-act="go-setup">
                  New Bench Check
                </button>
              </div>
            </div>
          </div>

          ${groupsHtml}
        </div>
      `;
    }

    function render() {
      if (!st.open) return;

      const viewTitle =
        st.view === 'running'
          ? 'Guided 1 M\u03A9 Pass (v2)'
          : st.view === 'scorecard'
            ? '13-Metric Guitar Scorecard'
            : 'Guitar Bench Check (v2)';

      let bodyHtml = '';
      if (st.view === 'running') bodyHtml = renderRunningView();
      else if (st.view === 'scorecard') bodyHtml = renderScorecardView();
      else bodyHtml = renderSetupView();

      rootEl.innerHTML = `
        <div class="bench-topbar">
          <div class="bench-topbar__left">
            <span class="bench-stamp-badge">1 M&Omega; DI</span>
            <h2 class="bench-topbar__heading">${esc(viewTitle)}</h2>
          </div>
          <div class="bench-topbar__nav">
            ${
              st.view !== 'setup'
                ? `<button type="button" class="pill-action-btn" data-bench-act="go-setup">Setup</button>`
                : ''
            }
            ${
              st.scorecard && st.view !== 'scorecard'
                ? `<button type="button" class="pill-action-btn" data-bench-act="go-scorecard">Scorecard</button>`
                : ''
            }
            <button type="button" class="pill-action-btn" data-bench-act="close-bench">Stage</button>
          </div>
        </div>
        ${bodyHtml}
      `;
    }

    if (launchBtnEl) {
      launchBtnEl.addEventListener('click', () => openBench());
    }

    rootEl.addEventListener('change', (e) => {
      if (e.target.id === 'bench-dev-sel') {
        st.selectedDeviceId = e.target.value;
        const dev = getSelectedDevice();
        st.selectedChannel = dev ? dev.suggestedChannel || 1 : 1;
        render();
      } else if (e.target.id === 'bench-ch-sel') {
        st.selectedChannel = Math.max(1, parseInt(e.target.value, 10) || 1);
      }
    });

    rootEl.addEventListener('input', (e) => {
      if (e.target.id === 'bench-guitar-name') {
        st.guitarName = e.target.value;
      } else if (e.target.id === 'bench-custom-scale') {
        st.customScaleInches = e.target.value;
      }
    });

    rootEl.addEventListener('click', async (e) => {
      const target = e.target.closest('[data-bench-act]');
      if (!target) return;
      const act = target.getAttribute('data-bench-act');

      if (act === 'close-bench') {
        await closeBenchToOverview();
      } else if (act === 'go-setup') {
        seqToken++;
        clearTimers();
        if (st.execPhase === 'capturing' || st.execPhase === 'speaking') {
          callBenchApi('capture_cancel', {}).catch(() => {});
        }
        st.view = 'setup';
        bootstrapDevices({ silent: true });
      } else if (act === 'go-scorecard') {
        if (st.scorecard) {
          seqToken++;
          clearTimers();
          st.view = 'scorecard';
          render();
        }
      } else if (act === 'refresh-devices') {
        await bootstrapDevices({ silent: false });
        notify('Rescanned CoreAudio interfaces');
      } else if (act === 'set-controls') {
        st.controlStyle = target.getAttribute('data-val') === 'standard' ? 'standard' : 'les_paul';
        render();
      } else if (act === 'set-scale') {
        st.scaleMode = target.getAttribute('data-val') || '24.75';
        render();
      } else if (act === 'set-gauge') {
        st.knownStringSet = target.getAttribute('data-val') || 'auto';
        render();
      } else if (act === 'set-voice') {
        st.voiceTalkback = target.getAttribute('data-val') !== 'off';
        render();
      } else if (act === 'toggle-voice-live') {
        st.voiceTalkback = !st.voiceTalkback;
        if (!st.voiceTalkback && st.execPhase === 'speaking') {
          callBenchApi('capture_cancel', {}).catch(() => {});
        }
        render();
      } else if (act === 'begin-run') {
        await startNewBenchRun();
      } else if (act === 'load-run') {
        await loadSavedScorecard(target.getAttribute('data-run-id'));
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
        if (st.expandAll) {
          st.expandAll = false;
          const allMap = {};
          for (const m of st.scorecard?.metrics || []) {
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
        if (!st.scorecard) return;
        const md = formatScorecardForChat(st.scorecard);
        if (typeof onSendScorecardToChat === 'function') {
          await onSendScorecardToChat(md, st.scorecard.guitarName || 'Guitar Bench Check');
        }
      }
    });

    return {
      openBench,
      closeBenchToOverview,
      loadSavedScorecard,
      getState: () => st,
    };
  }

  window.createGuitarBenchStage = createGuitarBenchStage;
})();
