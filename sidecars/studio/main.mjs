/**
 * AmpTailor Studio — Full-Screen Sidecar Backend
 *
 * Thin, zero-duplication layer over Antigravity's native `product.v1.ConversationService`,
 * `agentapi`, and live `brain/<convId>/.system_generated/logs/transcript.jsonl`.
 *
 * Every conversation created here is a real first-class Antigravity conversation
 * created with immutable `metadata.tags: ["amptailor", "amptailor-created"]` and backed
 * by a dedicated local side-data record in `~/.gemini/antigravity/plugin_data/amptailor/sessions/<id>.json`.
 * Pre-existing non-AmpTailor conversations never appear in AmpTailor's session rail.
 */

import { execFile, spawn } from 'node:child_process';
import { appendFileSync, closeSync, existsSync, mkdirSync, openSync, readdirSync, readFileSync, readSync, statSync, writeFileSync } from 'node:fs';
import { createServer, request as httpRequest } from 'node:http';
import { homedir } from 'node:os';
import { basename, dirname, join, resolve as resolvePath, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  createGuitar,
  createGuitarBenchRun,
  deleteGuitar,
  formatHardwareTraitsSummary,
  getGuitarWorkbenchDetail,
  getSafeGuitarRunDir,
  loadLockerIndex,
  loadSpecificGuitarRun,
  lookupGuitarSpecsByModelName,
  normalizeHardwareTraits,
  prepareGuitarRunPartialRetest,
  readGuitarRecord,
  recordScoredGuitarRun,
  resolveGuitarRun,
  selectActiveGuitar,
  syncActiveContextMarkdown,
  updateGuitar,
  VALID_GUITAR_ID_RE,
} from './guitar_locker.mjs';

const __dirname = dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = resolvePath(__dirname, '..', '..');
const LOGO_PATH = resolvePath(REPO_ROOT, 'assets', 'logo.svg');
const GUITAR_BENCH_DIR = resolvePath(REPO_ROOT, 'tools', 'guitar_bench');
const GUITAR_BENCH_SWIFT = join(GUITAR_BENCH_DIR, 'guitar_bench.swift');
const GUITAR_BENCH_BUILD_SH = join(GUITAR_BENCH_DIR, 'build.sh');
const GUITAR_BENCH_BIN = join(GUITAR_BENCH_DIR, 'guitar_bench');
const MEMORY_ROOT = resolvePath(REPO_ROOT, 'memory');
const BENCH_RUNS_ROOT = resolvePath(MEMORY_ROOT, 'bench_runs');
const GLOBAL_BENCH_DIAG_LOG = resolvePath(MEMORY_ROOT, 'bench_diagnostics.jsonl');
const VALID_BENCH_RUN_ID_RE = /^[A-Za-z0-9_-]{4,96}$/;

function appendBenchDiagnostic(
  event,
  payload = {},
  { guitarId = '', runId = '', runDir = '' } = {}
) {
  try {
    mkdirSync(MEMORY_ROOT, { recursive: true });
    const resolvedRunDir =
      runDir || (guitarId && runId ? resolveBenchRunDirectory(guitarId, runId) : '');
    const record = {
      ts: new Date().toISOString(),
      event,
      ...(guitarId ? { guitarId } : {}),
      ...(runId ? { runId } : {}),
      ...payload,
    };
    const line = JSON.stringify(record) + '\n';
    if (resolvedRunDir && existsSync(resolvedRunDir)) {
      appendFileSync(join(resolvedRunDir, 'bench_diagnostics.jsonl'), line, { mode: 0o600 });
    }
    try {
      if (existsSync(GLOBAL_BENCH_DIAG_LOG) && statSync(GLOBAL_BENCH_DIAG_LOG).size > 5 * 1024 * 1024) {
        const tailLines = readFileSync(GLOBAL_BENCH_DIAG_LOG, 'utf-8')
          .trim()
          .split('\n')
          .slice(-1500);
        writeFileSync(GLOBAL_BENCH_DIAG_LOG, tailLines.join('\n') + '\n', { mode: 0o600 });
      }
    } catch {}
    appendFileSync(GLOBAL_BENCH_DIAG_LOG, line, { mode: 0o600 });
  } catch (err) {
    console.error('[amptailor] Failed writing bench diagnostic log:', err?.message || err);
  }
}

const STATIC_FILES = {
  '/styles.css': [join(__dirname, 'styles.css'), 'text/css; charset=utf-8'],
  '/bench.js': [join(__dirname, 'bench.js'), 'application/javascript; charset=utf-8'],
  '/app.js': [join(__dirname, 'app.js'), 'application/javascript; charset=utf-8'],
  '/logo.svg': [LOGO_PATH, 'image/svg+xml'],
};

const VALID_CONV_ID_RE = /^[A-Za-z0-9_./@-]{8,180}$/;
const VALID_SESSION_FILE_ID_RE = /^[A-Za-z0-9_@-]{8,180}$/;
const AMPTAILOR_CREATION_TAGS = ['amptailor', 'amptailor-created'];

function resolveAppDataDir() {
  if (process.env.ANTIGRAVITY_SIDECAR_APP_DATA_DIR) {
    return process.env.ANTIGRAVITY_SIDECAR_APP_DATA_DIR;
  }
  const execData = process.env.ANTIGRAVITY_EXECUTABLE_DATA_DIR || '';
  if (execData) {
    for (let d = execData; d !== dirname(d); d = dirname(d)) {
      if (basename(d) === 'sidecar_data') {
        return dirname(d);
      }
    }
  }
  return join(homedir(), '.gemini', 'antigravity');
}

// ---------------------------------------------------------------------------
// AmpTailor Session Side-Data Registry (`plugin_data/amptailor/sessions/<id>.json`)
// ---------------------------------------------------------------------------

function resolveSessionsDir() {
  const dir = resolvePath(resolveAppDataDir(), 'plugin_data', 'amptailor', 'sessions');
  mkdirSync(dir, { recursive: true });
  return dir;
}

function getSafeSessionSideDataPath(conversationId) {
  if (
    typeof conversationId !== 'string' ||
    !VALID_SESSION_FILE_ID_RE.test(conversationId) ||
    conversationId.includes('..')
  ) {
    return null;
  }
  const sessionsRoot = resolvePath(resolveAppDataDir(), 'plugin_data', 'amptailor', 'sessions');
  const target = resolvePath(sessionsRoot, `${conversationId}.json`);
  if (!target.startsWith(sessionsRoot + sep)) return null;
  return target;
}

function readSessionSideData(conversationId) {
  const target = getSafeSessionSideDataPath(conversationId);
  if (!target || !existsSync(target)) return null;
  try {
    const parsed = JSON.parse(readFileSync(target, 'utf-8'));
    if (
      !parsed ||
      typeof parsed !== 'object' ||
      parsed.version !== 1 ||
      parsed.conversationId !== conversationId ||
      parsed.createdVia !== 'amptailor' ||
      !parsed.sideData ||
      typeof parsed.sideData !== 'object' ||
      Array.isArray(parsed.sideData)
    ) {
      return null;
    }
    return parsed;
  } catch {
    return null;
  }
}

function hasValidSessionSideData(conversationId) {
  return readSessionSideData(conversationId) !== null;
}

function writeNewSessionSideData(conversationId, initialSideData = {}) {
  resolveSessionsDir();
  const target = getSafeSessionSideDataPath(conversationId);
  if (!target) {
    throw new Error('Invalid conversationId for AmpTailor session side data');
  }
  const cleanSideData =
    initialSideData && typeof initialSideData === 'object' && !Array.isArray(initialSideData)
      ? initialSideData
      : {};
  const record = {
    version: 1,
    conversationId,
    createdAt: new Date().toISOString(),
    createdVia: 'amptailor',
    sideData: cleanSideData,
  };
  writeFileSync(target, JSON.stringify(record, null, 2) + '\n', { mode: 0o600 });
  return record;
}

function updateSessionSideData(conversationId, sideDataPatch = {}) {
  const existing = readSessionSideData(conversationId);
  if (!existing) {
    throw new Error('Conversation was not created through AmpTailor');
  }
  const target = getSafeSessionSideDataPath(conversationId);
  if (!target) {
    throw new Error('Invalid conversationId for AmpTailor session side data');
  }
  if (sideDataPatch && typeof sideDataPatch === 'object' && !Array.isArray(sideDataPatch)) {
    existing.sideData = { ...existing.sideData, ...sideDataPatch };
  }
  writeFileSync(target, JSON.stringify(existing, null, 2) + '\n', { mode: 0o600 });
  return existing;
}

function getSafeConvLogsDir(conversationId) {
  if (
    typeof conversationId !== 'string' ||
    !VALID_CONV_ID_RE.test(conversationId) ||
    conversationId.includes('..')
  ) {
    return null;
  }
  const brainRoot = resolvePath(resolveAppDataDir(), 'brain');
  const target = resolvePath(brainRoot, ...conversationId.split('/'), '.system_generated', 'logs');
  if (!target.startsWith(brainRoot + sep)) return null;
  return target;
}

// ---------------------------------------------------------------------------
// Native Connect HTTP+JSON Client (`ConversationService` & `LanguageServerService`)
// ---------------------------------------------------------------------------

function callLanguageServerRpc(servicePath, payload = {}) {
  const lsAddress = process.env.ANTIGRAVITY_LS_ADDRESS || '';
  const csrfToken = process.env.ANTIGRAVITY_CSRF_TOKEN || '';
  if (!lsAddress || !csrfToken) {
    return Promise.reject(
      new Error('Missing ANTIGRAVITY_LS_ADDRESS or ANTIGRAVITY_CSRF_TOKEN in sidecar environment.')
    );
  }

  const lastColon = lsAddress.lastIndexOf(':');
  const hostname = lastColon > 0 ? lsAddress.slice(0, lastColon) : '127.0.0.1';
  const port = lastColon > 0 ? parseInt(lsAddress.slice(lastColon + 1), 10) : 5387;
  const bodyStr = JSON.stringify(payload);

  return new Promise((resolve, reject) => {
    const req = httpRequest(
      {
        hostname,
        port,
        path: servicePath,
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Connect-Protocol-Version': '1',
          'x-antigravity-csrf-token': csrfToken,
          'x-codeium-csrf-token': csrfToken,
          'Content-Length': Buffer.byteLength(bodyStr),
        },
        timeout: 10000,
      },
      (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          const raw = Buffer.concat(chunks).toString('utf-8');
          if (res.statusCode >= 200 && res.statusCode < 300) {
            try {
              resolve(raw.trim() ? JSON.parse(raw) : {});
            } catch (e) {
              reject(new Error(`Invalid JSON from ${servicePath}: ${e.message}`));
            }
          } else {
            reject(new Error(`${servicePath} HTTP ${res.statusCode}: ${raw.slice(0, 280)}`));
          }
        });
      }
    );
    req.on('timeout', () => req.destroy(new Error(`${servicePath} timed out`)));
    req.on('error', reject);
    req.write(bodyStr);
    req.end();
  });
}

function callConversationService(method, payload = {}) {
  return callLanguageServerRpc(`/product.v1.ConversationService/${method}`, payload);
}

// ---------------------------------------------------------------------------
// Live Model & Thinking-Effort Catalog (`LanguageServerService/GetUserStatus`)
// ---------------------------------------------------------------------------

let cachedModelsCatalog = null;
let cachedModelsAt = 0;

function normalizeEffortDisplay(suffix, displayName) {
  const s = String(suffix || '').toLowerCase();
  if (s === 'xhigh') return { label: displayName || 'Extra High', shortLabel: 'Extra' };
  if (s === 'high') return { label: displayName || 'High', shortLabel: 'High' };
  if (s === 'medium') return { label: displayName || 'Medium', shortLabel: 'Medium' };
  if (s === 'low') return { label: displayName || 'Low', shortLabel: 'Low' };
  const clean = displayName || suffix || 'Default';
  return { label: clean, shortLabel: clean };
}

function buildModelsCatalogFromStatus(resp) {
  const mcfg = resp?.userStatus?.cascadeModelConfigData || {};
  const configs = Array.isArray(mcfg.clientModelConfigs) ? mcfg.clientModelConfigs : [];
  const grouped = mcfg.groupedModels && typeof mcfg.groupedModels === 'object' ? mcfg.groupedModels : {};
  const defaultPlaceholder = mcfg?.defaultOverrideModelConfig?.modelOrAlias?.model || '';

  const byModelId = new Map();
  const byLabel = new Map();
  let defaultModelId = '';

  for (const c of configs) {
    if (!c || !c.modelId) continue;
    byModelId.set(c.modelId, c);
    if (c.label) byLabel.set(c.label, c);
    if (defaultPlaceholder && c?.modelOrAlias?.model === defaultPlaceholder) {
      defaultModelId = c.modelId;
    }
  }

  // Determine Antigravity's recommended sort order of model labels
  const sortedLabels = [];
  const sorts = Array.isArray(mcfg.clientModelSorts) ? mcfg.clientModelSorts : [];
  for (const s of sorts) {
    for (const g of s?.groups || []) {
      for (const lbl of g?.modelLabels || []) {
        if (!sortedLabels.includes(lbl)) sortedLabels.push(lbl);
      }
    }
  }
  for (const c of configs) {
    if (c?.label && !sortedLabels.includes(c.label)) sortedLabels.push(c.label);
  }

  const orderedConfigs = sortedLabels
    .map((lbl) => byLabel.get(lbl))
    .filter(Boolean);

  if (!defaultModelId && orderedConfigs.length > 0) {
    defaultModelId = orderedConfigs[0].modelId;
  }

  const groupKeysDesc = Object.keys(grouped).sort((a, b) => b.length - a.length);
  const familiesMap = new Map();
  const familyOrder = [];

  function ensureFamily(id, init) {
    if (!familiesMap.has(id)) {
      familiesMap.set(id, init);
      familyOrder.push(id);
    }
    return familiesMap.get(id);
  }

  for (const cfg of orderedConfigs) {
    const modelId = cfg.modelId;
    const label = cfg.label || modelId;
    const provider = modelId.startsWith('claude') ? 'claude' : 'gemini';
    const remainingFraction =
      typeof cfg?.quotaInfo?.remainingFraction === 'number' ? cfg.quotaInfo.remainingFraction : null;

    // 1. Check official `groupedModels` families (Gemini 4 Neon/Carbon/Hydrogen, Claude Opus/Sonnet, etc.)
    const matchedGroupKey = groupKeysDesc.find((gk) => modelId === gk || modelId.startsWith(`${gk}-`));
    if (matchedGroupKey) {
      const gInfo = grouped[matchedGroupKey];
      const fam = ensureFamily(matchedGroupKey, {
        id: matchedGroupKey,
        label: gInfo.displayName || matchedGroupKey,
        provider,
        tagTitle: cfg.tagTitle || '',
        description: cfg.tagDescription || '',
        submenuLabel: 'Thinking Effort',
        firstSeenModelId: modelId,
        efforts: [],
      });
      if (!fam.tagTitle && cfg.tagTitle) fam.tagTitle = cfg.tagTitle;
      if (!fam.description && cfg.tagDescription) fam.description = cfg.tagDescription;
      continue;
    }

    // 2. Check Orchestrator planner variants (`Orchestrator (Neon)`, `Orchestrator (Carbon)`, etc.)
    const orchMatch = /^Orchestrator\s*\((.+)\)$/i.exec(label);
    if (orchMatch || modelId.includes('orchestrator')) {
      const plannerName = orchMatch ? orchMatch[1].trim() : label;
      const fam = ensureFamily('orchestrator', {
        id: 'orchestrator',
        label: 'Orchestrator',
        provider: 'orchestrator',
        tagTitle: cfg.tagTitle || '',
        description: cfg.tagDescription || 'Pairs a planner model with a faster executor model',
        submenuLabel: 'Planner Model',
        firstSeenModelId: modelId,
        efforts: [],
      });
      fam.efforts.push({
        modelId,
        effortKey: plannerName.toLowerCase(),
        label: plannerName,
        shortLabel: plannerName,
        fullLabel: label,
        remainingFraction,
      });
      continue;
    }

    // 3. Fallback: standalone or `(Low|Medium|High|XHigh)` suffixed model
    const parenMatch = /^(.+?)\s*\((Low|Medium|High|XHigh|Extra(?:\s+High)?)\)$/i.exec(label);
    if (parenMatch) {
      const baseName = parenMatch[1].trim();
      const effRaw = parenMatch[2].trim();
      const famId = baseName.toLowerCase().replace(/[^a-z0-9]+/g, '-');
      const norm = normalizeEffortDisplay(effRaw.toLowerCase(), effRaw);
      const fam = ensureFamily(famId, {
        id: famId,
        label: baseName,
        provider,
        tagTitle: cfg.tagTitle || '',
        description: cfg.tagDescription || '',
        submenuLabel: 'Thinking Effort',
        firstSeenModelId: modelId,
        efforts: [],
      });
      fam.efforts.push({
        modelId,
        effortKey: effRaw.toLowerCase(),
        label: norm.label,
        shortLabel: norm.shortLabel,
        fullLabel: label,
        remainingFraction,
      });
    } else {
      ensureFamily(modelId, {
        id: modelId,
        label,
        provider,
        tagTitle: cfg.tagTitle || '',
        description: cfg.tagDescription || '',
        submenuLabel: '',
        firstSeenModelId: modelId,
        efforts: [
          {
            modelId,
            effortKey: 'default',
            label: 'Standard',
            shortLabel: '',
            fullLabel: label,
            remainingFraction,
          },
        ],
      });
    }
  }

  // Populate efforts for official `groupedModels` in canonical Low -> Medium -> High -> Extra High order
  for (const gk of Object.keys(grouped)) {
    const fam = familiesMap.get(gk);
    if (!fam) continue;
    const levels = Array.isArray(grouped[gk]?.supportedThinkingLevels)
      ? grouped[gk].supportedThinkingLevels
      : [];
    for (const lvl of levels) {
      const suffix = lvl.thinkingSuffix;
      const candidateId = `${gk}-${suffix}`;
      const cfg = byModelId.get(candidateId);
      if (!cfg) continue;
      const norm = normalizeEffortDisplay(suffix, lvl.thinkingDisplayName);
      fam.efforts.push({
        modelId: cfg.modelId,
        effortKey: suffix,
        label: norm.label,
        shortLabel: norm.shortLabel,
        fullLabel: cfg.label || `${fam.label} (${norm.shortLabel})`,
        remainingFraction:
          typeof cfg?.quotaInfo?.remainingFraction === 'number'
            ? cfg.quotaInfo.remainingFraction
            : null,
      });
    }
  }

  const families = familyOrder
    .map((id) => familiesMap.get(id))
    .filter((f) => f && f.efforts.length > 0)
    .map((f) => {
      const hasDefault = f.efforts.some((e) => e.modelId === defaultModelId);
      const firstSeen = f.efforts.find((e) => e.modelId === f.firstSeenModelId);
      const highOrMed =
        f.efforts.find((e) => e.effortKey === 'high') ||
        f.efforts.find((e) => e.effortKey === 'medium');
      const preferred = hasDefault
        ? defaultModelId
        : firstSeen && firstSeen.effortKey !== 'low'
          ? firstSeen.modelId
          : (highOrMed?.modelId || firstSeen?.modelId || f.efforts[f.efforts.length - 1].modelId);
      return {
        id: f.id,
        label: f.label,
        provider: f.provider,
        tagTitle: f.tagTitle,
        description: f.description,
        submenuLabel: f.submenuLabel,
        defaultModelId: preferred,
        efforts: f.efforts,
      };
    });

  return {
    ok: true,
    defaultModelId: defaultModelId || (families[0]?.defaultModelId ?? 'pro'),
    families,
  };
}

async function handleListModels() {
  const now = Date.now();
  if (cachedModelsCatalog && now - cachedModelsAt < 45000) {
    return cachedModelsCatalog;
  }
  try {
    const resp = await callLanguageServerRpc(
      '/exa.language_server_pb.LanguageServerService/GetUserStatus',
      {}
    );
    const catalog = buildModelsCatalogFromStatus(resp);
    if (catalog.families.length > 0) {
      cachedModelsCatalog = catalog;
      cachedModelsAt = now;
      return catalog;
    }
  } catch (err) {
    console.error('[amptailor] GetUserStatus model fetch fallback:', err.message);
  }
  return (
    cachedModelsCatalog || {
      ok: true,
      defaultModelId: 'gemini-4-neon-high',
      families: [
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
      ],
    }
  );
}

// ---------------------------------------------------------------------------
// Send Real User Turn via Official `agentapi send-message --as-user`
// ---------------------------------------------------------------------------

function sendUserMessageToAgent(conversationId, message, { model, projectId } = {}) {
  const exe = process.env.ANTIGRAVITY_AGENTAPI_EXE || '';
  const file = exe || 'agentapi';
  const args = [];
  if (exe) args.push('agentapi');
  args.push('send-message', '--as-user');
  if (model && model !== 'default') {
    args.push(`--model=${model}`);
  }
  args.push(conversationId, message);

  const env = { ...process.env };
  env.ANTIGRAVITY_PROJECT_ID =
    projectId || process.env.ANTIGRAVITY_PROJECT_ID || 'outside-of-project';

  return new Promise((resolve, reject) => {
    execFile(file, args, { encoding: 'utf-8', timeout: 15000, env }, (err, stdout, stderr) => {
      if (err) {
        reject(new Error((stderr && stderr.trim()) || err.message));
        return;
      }
      try {
        resolve(stdout.trim() ? JSON.parse(stdout) : { ok: true });
      } catch {
        resolve({ ok: true });
      }
    });
  });
}

// ---------------------------------------------------------------------------
// Live Transcript Reader (`transcript.jsonl` + `transcript_full.jsonl` fallback)
// ---------------------------------------------------------------------------

function cleanUserText(raw) {
  if (typeof raw !== 'string') return '';
  const m = /<USER_REQUEST>\s*([\s\S]*?)\s*<\/USER_REQUEST>/i.exec(raw);
  if (m) return m[1].trim();
  return raw
    .replace(/<CONTEXT_SUMMARY>[\s\S]*?<\/CONTEXT_SUMMARY>/gi, '')
    .replace(/<ADDITIONAL_METADATA>[\s\S]*?<\/ADDITIONAL_METADATA>/gi, '')
    .trim();
}

function readFullLineAt(fullPath, targetLineIdx) {
  if (!existsSync(fullPath)) return null;
  try {
    const content = readFileSync(fullPath, 'utf-8');
    let start = 0;
    let lineNo = 0;
    while (start < content.length) {
      let end = content.indexOf('\n', start);
      if (end === -1) end = content.length;
      if (lineNo === targetLineIdx) {
        return JSON.parse(content.slice(start, end));
      }
      lineNo++;
      start = end + 1;
    }
  } catch {}
  return null;
}

function readConversationTranscript(conversationId, { maxMessages = 150, completedQuestions = [] } = {}) {
  const logsDir = getSafeConvLogsDir(conversationId);
  if (!logsDir) {
    return {
      messages: [],
      focus: '',
      steps: [],
      activeTools: [],
      stepCount: 0,
      mtimeMs: 0,
      hasAskQuestion: false,
    };
  }

  const compactPath = join(logsDir, 'transcript.jsonl');
  const fullPath = join(logsDir, 'transcript_full.jsonl');
  if (!existsSync(compactPath)) {
    return {
      messages: [],
      focus: '',
      steps: [],
      activeTools: [],
      stepCount: 0,
      mtimeMs: 0,
      hasAskQuestion: false,
    };
  }

  let st;
  try {
    st = statSync(compactPath);
  } catch {
    return {
      messages: [],
      focus: '',
      steps: [],
      activeTools: [],
      stepCount: 0,
      mtimeMs: 0,
      hasAskQuestion: false,
    };
  }

  let rawText = '';
  let skippedPrefix = false;
  const MAX_READ_BYTES = 1536 * 1024;
  try {
    if (st.size > MAX_READ_BYTES) {
      const fd = openSync(compactPath, 'r');
      try {
        const buf = Buffer.alloc(MAX_READ_BYTES);
        readSync(fd, buf, 0, MAX_READ_BYTES, st.size - MAX_READ_BYTES);
        rawText = buf.toString('utf-8');
        const firstNl = rawText.indexOf('\n');
        if (firstNl !== -1) rawText = rawText.slice(firstNl + 1);
        skippedPrefix = true;
      } finally {
        closeSync(fd);
      }
    } else {
      rawText = readFileSync(compactPath, 'utf-8');
    }
  } catch {
    return {
      messages: [],
      focus: '',
      steps: [],
      activeTools: [],
      stepCount: 0,
      mtimeMs: Math.round(st.mtimeMs),
      hasAskQuestion: false,
    };
  }

  const lines = rawText.split('\n').filter((l) => l.trim().length > 0);
  const messages = [];
  let latestFocus = '';
  let latestSteps = [];
  let pendingTools = [];
  let firstSeenStepIndex = null;
  let lastStepIndex = 0;
  let lastModel = '';
  let hasAskQuestion = rawText.includes('"ask_question"') || rawText.includes('ASK_QUESTION');

  for (let i = 0; i < lines.length; i++) {
    let step;
    try {
      step = JSON.parse(lines[i]);
    } catch {
      continue;
    }
    const stepOrder = typeof step.step_index === 'number' ? step.step_index : lastStepIndex;
    if (typeof step.step_index === 'number') {
      if (firstSeenStepIndex === null) firstSeenStepIndex = step.step_index;
      lastStepIndex = step.step_index;
    }
    if (step.type === 'PLANNER_RESPONSE' && typeof step.model === 'string' && step.model.trim()) {
      lastModel = step.model.trim();
    }

    if (step.type === 'USER_INPUT') {
      let rawContent = step.content || '';
      if (
        !skippedPrefix &&
        Array.isArray(step.truncated_fields) &&
        step.truncated_fields.includes('content')
      ) {
        const fullStep = readFullLineAt(fullPath, i);
        if (fullStep && typeof fullStep.content === 'string') {
          rawContent = fullStep.content;
        }
      }
      const text = cleanUserText(rawContent);
      if (text) {
        pendingTools = [];
        latestFocus = '';
        messages.push({
          id: `step-${step.step_index ?? i}`,
          role: 'user',
          text,
          createdAt: step.created_at || '',
          _order: stepOrder,
        });
      }
    } else if (step.type === 'PLANNER_RESPONSE') {
      if (Array.isArray(step.tool_calls)) {
        for (const tc of step.tool_calls) {
          if (!tc || typeof tc.name !== 'string') continue;
          if (tc.name === 'update_focus' && tc.args?.focus) {
            latestFocus = String(tc.args.focus).replace(/^"|"$/g, '');
          } else if (tc.name === 'update_steps' && Array.isArray(tc.args?.steps)) {
            latestSteps = tc.args.steps;
          } else if (tc.name === 'ask_question') {
            hasAskQuestion = true;
          } else {
            const label =
              (tc.args?.toolSummary && String(tc.args.toolSummary).replace(/^"|"$/g, '')) ||
              tc.name;
            pendingTools.push(label);
          }
        }
      }

      let replyText = typeof step.content === 'string' ? step.content.trim() : '';
      if (
        replyText &&
        !skippedPrefix &&
        Array.isArray(step.truncated_fields) &&
        step.truncated_fields.includes('content')
      ) {
        const fullStep = readFullLineAt(fullPath, i);
        if (fullStep && typeof fullStep.content === 'string') {
          replyText = fullStep.content.trim();
        }
      }

      if (replyText) {
        messages.push({
          id: `step-${step.step_index ?? i}`,
          role: 'assistant',
          text: replyText,
          model: step.model || '',
          createdAt: step.created_at || '',
          toolsUsed: pendingTools.slice(-6),
          _order: stepOrder,
        });
        pendingTools = [];
      }
    }
  }

  if (Array.isArray(completedQuestions) && completedQuestions.length > 0) {
    const minStep = skippedPrefix && firstSeenStepIndex !== null ? firstSeenStepIndex : 0;
    for (const cq of completedQuestions) {
      if (!cq || typeof cq.stepIndex !== 'number' || cq.stepIndex < minStep) continue;
      messages.push({
        id: `ask-step-${cq.stepIndex}`,
        role: 'question_summary',
        stepIndex: cq.stepIndex,
        cancelled: Boolean(cq.cancelled),
        createdAt: cq.createdAt || '',
        questions: cq.questions || [],
        _order: cq.stepIndex,
      });
    }
    messages.sort((a, b) => (a._order ?? 0) - (b._order ?? 0));
  }

  const cleanMessages = messages.slice(-maxMessages).map(({ _order, ...rest }) => rest);

  return {
    messages: cleanMessages,
    focus: latestFocus,
    steps: latestSteps,
    activeTools: pendingTools.slice(-5),
    stepCount: lastStepIndex + 1,
    mtimeMs: Math.round(st.mtimeMs),
    lastModel,
    hasAskQuestion,
  };
}

// ---------------------------------------------------------------------------
// Interactive `ask_question` Trajectory Detection & User Interaction Handler
// ---------------------------------------------------------------------------

const liveTrajectoryAskCache = new Map();
const idleTrajectoryAskCache = new Map();

function invalidateTrajectoryAskCache(conversationId) {
  if (!conversationId) return;
  liveTrajectoryAskCache.delete(conversationId);
  idleTrajectoryAskCache.delete(conversationId);
}

function transcriptMentionsAskQuestion(compactPath) {
  if (!compactPath || !existsSync(compactPath)) return false;
  try {
    const st = statSync(compactPath);
    const MAX_SCAN_BYTES = 1536 * 1024;
    let raw = '';
    if (st.size > MAX_SCAN_BYTES) {
      const fd = openSync(compactPath, 'r');
      try {
        const buf = Buffer.alloc(MAX_SCAN_BYTES);
        readSync(fd, buf, 0, MAX_SCAN_BYTES, st.size - MAX_SCAN_BYTES);
        raw = buf.toString('utf-8');
      } finally {
        closeSync(fd);
      }
    } else {
      raw = readFileSync(compactPath, 'utf-8');
    }
    return raw.includes('"ask_question"') || raw.includes('ASK_QUESTION');
  } catch {
    return false;
  }
}

function parseAskQuestionTrajectory(resp) {
  const traj = resp?.trajectory || {};
  const rootTrajectoryId = String(traj.trajectoryId || resp?.trajectoryId || '');
  const steps = Array.isArray(traj.steps) ? traj.steps : [];

  let pendingQuestion = null;
  const completedQuestions = [];

  for (let idx = 0; idx < steps.length; idx++) {
    const step = steps[idx];
    if (!step || typeof step !== 'object') continue;
    const isAskStep =
      step.type === 'CORTEX_STEP_TYPE_ASK_QUESTION' ||
      Boolean(step?.requestedInteraction?.askQuestion || step?.askQuestion);
    if (!isAskStep) continue;

    const stepIndex =
      typeof step?.metadata?.sourceTrajectoryStepInfo?.stepIndex === 'number'
        ? step.metadata.sourceTrajectoryStepInfo.stepIndex
        : idx;
    const trajectoryId =
      String(step?.metadata?.sourceTrajectoryStepInfo?.trajectoryId || '') || rootTrajectoryId;
    const createdAt = step?.metadata?.viewableAt || step?.metadata?.createdAt || '';
    const status = String(step.status || '');

    if (status === 'CORTEX_STEP_STATUS_WAITING') {
      const rawQuestions =
        step?.requestedInteraction?.askQuestion?.questions ||
        step?.askQuestion?.questions ||
        [];
      pendingQuestion = {
        trajectoryId,
        stepIndex,
        questions: (Array.isArray(rawQuestions) ? rawQuestions : []).map((q) => ({
          question: String(q?.question || ''),
          isMultiSelect: Boolean(q?.isMultiSelect),
          options: (Array.isArray(q?.options) ? q.options : []).map((o, oIdx) => ({
            id: String(o?.id ?? String(oIdx + 1)),
            text: String(o?.text || ''),
          })),
        })),
      };
    } else if (
      status === 'CORTEX_STEP_STATUS_DONE' ||
      status === 'CORTEX_STEP_STATUS_CANCELED' ||
      status === 'CORTEX_STEP_STATUS_INTERRUPTED'
    ) {
      const rawEntries =
        step?.askQuestion?.questions ||
        step?.requestedInteraction?.askQuestion?.questions ||
        [];
      const stepCancelled =
        status === 'CORTEX_STEP_STATUS_CANCELED' ||
        status === 'CORTEX_STEP_STATUS_INTERRUPTED' ||
        Boolean(step?.askQuestion?.cancelled) ||
        Boolean(
          Array.isArray(step?.completedInteractions) &&
            step.completedInteractions.some((ci) => ci?.response?.askQuestion?.cancelled)
        );

      const parsedQuestions = (Array.isArray(rawEntries) ? rawEntries : []).map((q) => {
        const options = (Array.isArray(q?.options) ? q.options : []).map((o, oIdx) => ({
          id: String(o?.id ?? String(oIdx + 1)),
          text: String(o?.text || ''),
        }));
        const optById = new Map(options.map((o) => [o.id, o.text]));
        const selectedIds = Array.isArray(q?.selectedOptionIds)
          ? q.selectedOptionIds.map((id) => String(id))
          : [];
        const selectedAnswers = selectedIds
          .map((id) => optById.get(id) ?? id)
          .filter((t) => Boolean(t));
        const writeInResponse =
          typeof q?.writeInResponse === 'string' ? q.writeInResponse.trim() : '';
        const skipped =
          Boolean(q?.skipped) ||
          (!stepCancelled && selectedAnswers.length === 0 && !writeInResponse);
        return {
          question: String(q?.question || ''),
          isMultiSelect: Boolean(q?.isMultiSelect),
          skipped,
          selectedAnswers,
          writeInResponse,
        };
      });

      completedQuestions.push({
        trajectoryId,
        stepIndex,
        cancelled: stepCancelled,
        createdAt,
        questions: parsedQuestions,
      });
    }
  }

  const askStateKey = `${
    pendingQuestion ? `${pendingQuestion.trajectoryId}:${pendingQuestion.stepIndex}` : 'none'
  }:${completedQuestions.length}`;

  return {
    trajectoryId: rootTrajectoryId,
    pendingQuestion,
    completedQuestions,
    askStateKey,
  };
}

async function getAskQuestionState(
  conversationId,
  { runState = '', mtimeMs = 0, updateTime = '', compactPath = '', bypassCache = false } = {}
) {
  const isRunning = runState === 'RUN_STATE_RUNNING';

  if (!bypassCache && !isRunning) {
    const cachedIdle = idleTrajectoryAskCache.get(conversationId);
    if (
      cachedIdle &&
      cachedIdle.mtimeMs === mtimeMs &&
      cachedIdle.updateTime === updateTime
    ) {
      return cachedIdle.state;
    }
    if (compactPath && !transcriptMentionsAskQuestion(compactPath)) {
      const emptyState = {
        trajectoryId: '',
        pendingQuestion: null,
        completedQuestions: [],
        askStateKey: 'none:0',
      };
      if (idleTrajectoryAskCache.size > 200) {
        const firstKey = idleTrajectoryAskCache.keys().next().value;
        if (firstKey) idleTrajectoryAskCache.delete(firstKey);
      }
      idleTrajectoryAskCache.set(conversationId, { mtimeMs, updateTime, state: emptyState });
      return emptyState;
    }
  }

  const now = Date.now();
  if (!bypassCache && isRunning) {
    const cachedLive = liveTrajectoryAskCache.get(conversationId);
    if (cachedLive && now - cachedLive.fetchedAt < 450) {
      return cachedLive.state;
    }
  }

  try {
    const resp = await callLanguageServerRpc(
      '/exa.language_server_pb.LanguageServerService/GetCascadeTrajectory',
      { cascadeId: conversationId }
    );
    const parsed = parseAskQuestionTrajectory(resp);
    if (isRunning) {
      liveTrajectoryAskCache.set(conversationId, { fetchedAt: now, state: parsed });
    } else if (!parsed.pendingQuestion) {
      if (idleTrajectoryAskCache.size > 200) {
        const firstKey = idleTrajectoryAskCache.keys().next().value;
        if (firstKey) idleTrajectoryAskCache.delete(firstKey);
      }
      idleTrajectoryAskCache.set(conversationId, { mtimeMs, updateTime, state: parsed });
    }
    return parsed;
  } catch (err) {
    console.error('[amptailor] GetCascadeTrajectory warning:', err.message);
    return {
      trajectoryId: '',
      pendingQuestion: null,
      completedQuestions: [],
      askStateKey: 'none:0',
    };
  }
}

// ---------------------------------------------------------------------------
// Conversation Normalization & Business Logic
// ---------------------------------------------------------------------------

function normalizeConversation(c, sideRecord = undefined) {
  const record = sideRecord !== undefined ? sideRecord : (c?.id ? readSessionSideData(c.id) : null);
  const metaTags = Array.isArray(c?.metadata?.tags) ? c.metadata.tags : [];
  const annTags = Array.isArray(c?.annotations?.tags) ? c.annotations.tags : [];
  const allTags = Array.from(new Set([...metaTags, ...annTags])).filter(
    (t) => typeof t === 'string' && t.trim()
  );
  const isAmpTailor = Boolean(record);
  const title =
    (c?.annotations?.title && c.annotations.title.trim()) ||
    (c?.state?.summary && c.state.summary.trim().slice(0, 76)) ||
    'New Conversation';

  return {
    id: c.id,
    title,
    summary: c?.state?.summary || '',
    runState: c?.state?.runState || 'RUN_STATE_IDLE',
    updateTime: c?.state?.updateTime || c?.metadata?.createTime || '',
    createTime: c?.metadata?.createTime || '',
    projectId: c?.metadata?.projectId || '',
    archived: Boolean(c?.annotations?.archived),
    pinned: Boolean(c?.annotations?.pinned),
    starred: Boolean(c?.annotations?.starred),
    tags: allTags,
    isAmpTailor,
    guitarId: record?.sideData?.guitarId || '',
    sideData: record ? record.sideData : null,
  };
}

async function handleListConversations(data = {}) {
  const showArchived = data.archived === '1' || data.archived === 'true' || data.archived === true;

  const allRaw = [];
  let pageToken = '';
  for (let page = 0; page < 5; page++) {
    const resp = await callConversationService('ListConversations', {
      pageSize: 100,
      includeArchived: true,
      tags: AMPTAILOR_CREATION_TAGS,
      ...(pageToken ? { pageToken } : {}),
    });
    const batch = Array.isArray(resp?.conversations) ? resp.conversations : [];
    allRaw.push(...batch);
    pageToken = typeof resp?.nextPageToken === 'string' ? resp.nextPageToken : '';
    if (!pageToken || batch.length === 0) break;
  }

  // Strictly scope to conversations created through AmpTailor with valid local side data
  const seenIds = new Set();
  const ampTailorConvs = [];
  for (const c of allRaw) {
    if (!c || !c.id || seenIds.has(c.id) || c?.metadata?.parentConversationId) continue;
    seenIds.add(c.id);
    const sideRecord = readSessionSideData(c.id);
    if (!sideRecord) continue;
    ampTailorConvs.push(normalizeConversation(c, sideRecord));
  }

  const ampTailorActiveCount = ampTailorConvs.filter((c) => !c.archived).length;
  const ampTailorArchivedCount = ampTailorConvs.filter((c) => c.archived).length;
  const runningConvs = ampTailorConvs.filter(
    (c) => !c.archived && c.runState === 'RUN_STATE_RUNNING'
  );
  const runningCount = runningConvs.length;

  if (runningConvs.length > 0) {
    await Promise.all(
      runningConvs.map(async (c) => {
        const askState = await getAskQuestionState(c.id, {
          runState: c.runState,
          updateTime: c.updateTime,
        });
        c.waitingForAnswer = Boolean(askState.pendingQuestion);
      })
    );
  }
  const waitingForAnswerCount = runningConvs.filter((c) => c.waitingForAnswer).length;

  const visible = ampTailorConvs.filter((c) => (showArchived ? c.archived : !c.archived));

  visible.sort((a, b) => {
    if (a.pinned !== b.pinned) return a.pinned ? -1 : 1;
    return String(b.updateTime).localeCompare(String(a.updateTime));
  });

  return {
    ok: true,
    showArchived,
    conversations: visible,
    ampTailorActiveCount,
    ampTailorArchivedCount,
    runningCount,
    waitingForAnswerCount,
  };
}

async function handleGetConversation(data = {}) {
  const convId = String(data.id || data.conversationId || '').trim();
  if (!convId || !VALID_CONV_ID_RE.test(convId)) {
    return { ok: false, error: 'Valid conversation id is required' };
  }

  const sideRecord = readSessionSideData(convId);
  if (!sideRecord) {
    return {
      ok: false,
      notAmpTailor: true,
      error: 'Conversation was not created through AmpTailor',
    };
  }

  const raw = await callConversationService('GetConversation', { conversationId: convId });
  const conversation = normalizeConversation(raw, sideRecord);

  const logsDir = getSafeConvLogsDir(convId);
  const compactPath = logsDir ? join(logsDir, 'transcript.jsonl') : '';
  let curMtime = 0;
  try {
    if (compactPath && existsSync(compactPath)) {
      curMtime = Math.round(statSync(compactPath).mtimeMs);
    }
  } catch {}

  const askState = await getAskQuestionState(convId, {
    runState: conversation.runState,
    mtimeMs: curMtime,
    updateTime: conversation.updateTime,
    compactPath,
  });
  conversation.waitingForAnswer = Boolean(askState.pendingQuestion);

  const knownMtime = Number(data.knownMtime || 0);
  const knownRunState = String(data.knownRunState || '');
  const knownAskKey = String(data.knownAskKey || 'none:0');
  if (
    knownMtime > 0 &&
    knownMtime === curMtime &&
    knownRunState === conversation.runState &&
    knownAskKey === askState.askStateKey
  ) {
    return {
      ok: true,
      unchanged: true,
      conversation,
      sideData: sideRecord.sideData,
      pendingQuestion: askState.pendingQuestion,
      askStateKey: askState.askStateKey,
      mtimeMs: curMtime,
    };
  }

  const transcript = readConversationTranscript(convId, {
    completedQuestions: askState.completedQuestions,
  });
  return {
    ok: true,
    unchanged: false,
    conversation,
    sideData: sideRecord.sideData,
    pendingQuestion: askState.pendingQuestion,
    askStateKey: askState.askStateKey,
    ...transcript,
  };
}

async function handleCreateConversation(data = {}) {
  const title = typeof data.title === 'string' ? data.title.trim() : '';
  const initialMessage = typeof data.initialMessage === 'string' ? data.initialMessage.trim() : '';
  let model =
    typeof data.model === 'string' && data.model.trim() && data.model !== 'default'
      ? data.model.trim()
      : '';
  if (!model) {
    const catalog = await handleListModels();
    model = catalog?.defaultModelId || 'pro';
  }
  const envProj = process.env.ANTIGRAVITY_PROJECT_ID || '';

  const payload = {
    tags: [...AMPTAILOR_CREATION_TAGS],
  };
  if (title) payload.title = title;
  if (model) payload.model = model;
  if (envProj && envProj !== 'outside-of-project') {
    payload.projectId = envProj;
  }
  if (initialMessage) {
    payload.prompt = [{ text: initialMessage }];
  }

  const created = await callConversationService('CreateConversation', payload);
  const rawConv = created?.conversation || created;
  if (!rawConv?.id) {
    throw new Error('ConversationService did not return a conversation ID');
  }

  const incomingSide =
    data.sideData && typeof data.sideData === 'object' && !Array.isArray(data.sideData)
      ? { ...data.sideData }
      : {};
  if (!incomingSide.guitarId) {
    const { index } = loadLockerIndex();
    if (index.activeGuitarId) incomingSide.guitarId = index.activeGuitarId;
  } else if (VALID_GUITAR_ID_RE.test(String(incomingSide.guitarId))) {
    try {
      selectActiveGuitar(String(incomingSide.guitarId));
    } catch {}
  }

  const sideRecord = writeNewSessionSideData(rawConv.id, incomingSide);
  const conversation = normalizeConversation(rawConv, sideRecord);
  const transcript = readConversationTranscript(rawConv.id);

  return {
    ok: true,
    conversation,
    sideData: sideRecord.sideData,
    ...transcript,
  };
}

async function handleBindConversationGuitar(data = {}) {
  const convId = String(data.conversationId || data.id || '').trim();
  const guitarId = String(data.guitarId || '').trim();
  if (!convId || !VALID_CONV_ID_RE.test(convId)) {
    throw new Error('Valid conversationId is required');
  }
  if (!guitarId || !VALID_GUITAR_ID_RE.test(guitarId)) {
    throw new Error('Valid guitarId is required');
  }
  if (!hasValidSessionSideData(convId)) {
    throw new Error('Conversation was not created through AmpTailor');
  }
  if (!readGuitarRecord(guitarId)) {
    throw new Error('Guitar not found in locker');
  }
  const sideRecord = updateSessionSideData(convId, { guitarId });
  const locker = selectActiveGuitar(guitarId);
  return {
    ok: true,
    conversationId: convId,
    guitarId,
    sideData: sideRecord?.sideData || { guitarId },
    locker,
  };
}

async function handleSendMessage(data = {}) {
  const convId = String(data.conversationId || '').trim();
  const message = String(data.message || '').trim();
  const model = typeof data.model === 'string' ? data.model.trim() : '';
  if (!convId || !VALID_CONV_ID_RE.test(convId)) {
    throw new Error('Invalid conversationId');
  }
  if (!message) {
    throw new Error('Message cannot be empty');
  }
  if (!hasValidSessionSideData(convId)) {
    throw new Error('Conversation was not created through AmpTailor');
  }

  // Look up conversation projectId so send-message works across any project
  let convProjectId = '';
  try {
    const existing = await callConversationService('GetConversation', { conversationId: convId });
    convProjectId = existing?.metadata?.projectId || '';
  } catch {}

  await sendUserMessageToAgent(convId, message, { model, projectId: convProjectId });
  return { ok: true, conversationId: convId };
}

async function handleUpdateConversation(data = {}) {
  const convId = String(data.conversationId || '').trim();
  if (!convId || !VALID_CONV_ID_RE.test(convId)) {
    throw new Error('Invalid conversationId');
  }
  let sideRecord = readSessionSideData(convId);
  if (!sideRecord) {
    throw new Error('Conversation was not created through AmpTailor');
  }

  if (data.sideData && typeof data.sideData === 'object' && !Array.isArray(data.sideData)) {
    sideRecord = updateSessionSideData(convId, data.sideData);
  }

  const annotations = {};
  if (typeof data.title === 'string') annotations.title = data.title.trim();
  if (typeof data.archived === 'boolean') annotations.archived = data.archived;
  if (typeof data.pinned === 'boolean') annotations.pinned = data.pinned;
  if (typeof data.starred === 'boolean') annotations.starred = data.starred;

  const updated =
    Object.keys(annotations).length > 0
      ? await callConversationService('UpdateConversation', {
          conversationId: convId,
          annotations,
        })
      : await callConversationService('GetConversation', { conversationId: convId });

  return {
    ok: true,
    conversation: normalizeConversation(updated, sideRecord),
    sideData: sideRecord.sideData,
  };
}

async function handleAnswerQuestion(data = {}) {
  const convId = String(data.conversationId || '').trim();
  if (!convId || !VALID_CONV_ID_RE.test(convId)) {
    throw new Error('Invalid conversationId');
  }
  if (readSessionSideData(convId) === null) {
    throw new Error('Conversation was not created through AmpTailor');
  }

  const askState = await getAskQuestionState(convId, {
    runState: 'RUN_STATE_RUNNING',
    bypassCache: true,
  });
  const pending = askState.pendingQuestion;
  const requestedStepIndex =
    typeof data.stepIndex === 'number' && Number.isFinite(data.stepIndex)
      ? data.stepIndex
      : pending?.stepIndex;
  const resolvedTrajectoryId =
    (typeof data.trajectoryId === 'string' && data.trajectoryId.trim()) ||
    pending?.trajectoryId ||
    askState.trajectoryId;

  if (
    !resolvedTrajectoryId ||
    typeof requestedStepIndex !== 'number' ||
    requestedStepIndex < 0
  ) {
    throw new Error('No pending question found to answer');
  }
  if (!pending || pending.stepIndex !== requestedStepIndex) {
    throw new Error('This question has already been answered');
  }

  const cancelled = Boolean(data.cancelled);
  const incomingResponses = Array.isArray(data.responses) ? data.responses : [];
  const specQuestions = Array.isArray(pending.questions) ? pending.questions : [];

  const responses = cancelled
    ? []
    : specQuestions.map((specQ, idx) => {
        const inc = incomingResponses[idx] || {};
        const skipped = Boolean(inc.skipped);
        const selectedOptionIds = skipped
          ? []
          : Array.isArray(inc.selectedOptionIds)
            ? inc.selectedOptionIds.map((x) => String(x))
            : [];
        const writeInResponse = skipped
          ? ''
          : typeof inc.writeInResponse === 'string'
            ? inc.writeInResponse.trim()
            : '';
        return {
          question: String(specQ.question || inc.question || ''),
          isMultiSelect: Boolean(specQ.isMultiSelect ?? inc.isMultiSelect),
          options: Array.isArray(specQ.options)
            ? specQ.options.map((o, oIdx) => ({
                id: String(o?.id ?? String(oIdx + 1)),
                text: String(o?.text ?? ''),
              }))
            : [],
          selectedOptionIds,
          writeInResponse,
          skipped,
        };
      });

  await callLanguageServerRpc(
    '/exa.language_server_pb.LanguageServerService/HandleCascadeUserInteraction',
    {
      cascadeId: convId,
      interaction: {
        trajectoryId: resolvedTrajectoryId,
        stepIndex: requestedStepIndex,
        askQuestion: {
          cancelled,
          responses,
        },
      },
    }
  );

  invalidateTrajectoryAskCache(convId);

  return {
    ok: true,
    conversationId: convId,
    trajectoryId: resolvedTrajectoryId,
    stepIndex: requestedStepIndex,
    cancelled,
  };
}

// ---------------------------------------------------------------------------
// Universal 1 MΩ Guitar Bench Check — Native Swift Engine Bridge
// Strictly persists all audio & profiles inside gitignored `memory/bench_runs/`
// ---------------------------------------------------------------------------

let compilingBenchPromise = null;

function ensureGuitarBenchBinary() {
  let needsBuild = !existsSync(GUITAR_BENCH_BIN);
  if (!needsBuild && existsSync(GUITAR_BENCH_SWIFT)) {
    try {
      const srcMtime = statSync(GUITAR_BENCH_SWIFT).mtimeMs;
      const binMtime = statSync(GUITAR_BENCH_BIN).mtimeMs;
      if (srcMtime > binMtime) needsBuild = true;
    } catch {
      needsBuild = true;
    }
  }
  if (!needsBuild) return Promise.resolve(GUITAR_BENCH_BIN);
  if (compilingBenchPromise) return compilingBenchPromise;

  compilingBenchPromise = new Promise((resolve, reject) => {
    execFile(
      '/bin/bash',
      [GUITAR_BENCH_BUILD_SH],
      { cwd: GUITAR_BENCH_DIR, encoding: 'utf-8', timeout: 45000 },
      (err, _stdout, stderr) => {
        compilingBenchPromise = null;
        if (err) {
          reject(new Error(`Failed compiling guitar_bench: ${(stderr && stderr.trim()) || err.message}`));
          return;
        }
        resolve(GUITAR_BENCH_BIN);
      }
    );
  });
  return compilingBenchPromise;
}

async function execGuitarBenchJson(args, timeoutMs = 25000) {
  const bin = await ensureGuitarBenchBinary();
  return new Promise((resolve, reject) => {
    execFile(
      bin,
      args,
      { encoding: 'utf-8', timeout: timeoutMs, maxBuffer: 8 * 1024 * 1024 },
      (err, stdout, stderr) => {
        const lines = String(stdout || '')
          .split('\n')
          .map((l) => l.trim())
          .filter((l) => l.length > 0 && !l.startsWith('TELEMETRY:'));
        const lastLine = lines[lines.length - 1] || '';
        if (lastLine.startsWith('{')) {
          try {
            resolve(JSON.parse(lastLine));
            return;
          } catch {}
        }
        if (err) {
          reject(new Error((stderr && stderr.trim()) || err.message));
          return;
        }
        reject(new Error('Invalid JSON output from guitar_bench'));
      }
    );
  });
}

function getSafeBenchRunDir(runId) {
  const clean = String(runId || '').trim();
  if (!VALID_BENCH_RUN_ID_RE.test(clean) || clean.includes('..')) return null;
  mkdirSync(BENCH_RUNS_ROOT, { recursive: true });
  const target = resolvePath(BENCH_RUNS_ROOT, clean);
  if (!target.startsWith(BENCH_RUNS_ROOT + sep)) return null;
  return target;
}

function listSavedBenchRuns() {
  const runs = [];
  try {
    if (existsSync(BENCH_RUNS_ROOT)) {
      const entries = readdirSync(BENCH_RUNS_ROOT, { withFileTypes: true });
      for (const ent of entries) {
        if (!ent.isDirectory() || ent.name.startsWith('.')) continue;
        const scPath = join(BENCH_RUNS_ROOT, ent.name, 'scorecard.json');
        if (!existsSync(scPath)) continue;
        try {
          const sc = JSON.parse(readFileSync(scPath, 'utf-8'));
          const st = statSync(scPath);
          runs.push({
            runId: ent.name,
            guitarName: sc.guitarName || ent.name,
            generatedAt: sc.generatedAt || new Date(st.mtimeMs).toISOString(),
            mtimeMs: st.mtimeMs,
            detectedTuning: sc.detectedTuning || '',
            scaleLengthInches: sc.scaleLengthInches || 24.75,
            healthyCount: sc.healthyCount ?? 0,
            attentionCount: sc.attentionCount ?? 0,
            inconclusiveCount: sc.inconclusiveCount ?? 0,
            totalMetrics: Array.isArray(sc.metrics) ? sc.metrics.length : 13,
          });
        } catch {}
      }
    }
  } catch {}

  runs.sort((a, b) => b.mtimeMs - a.mtimeMs);

  // Generic discovery of any local multi-run bench folders inside gitignored `memory/bench_trial_*/`
  try {
    if (existsSync(MEMORY_ROOT)) {
      const memEntries = readdirSync(MEMORY_ROOT, { withFileTypes: true });
      for (const ent of memEntries) {
        if (!ent.isDirectory() || !ent.name.startsWith('bench_trial_')) continue;
        const trialPath = join(MEMORY_ROOT, ent.name);
        if (!existsSync(join(trialPath, 'run1'))) continue;
        const syntheticId = `trial__${ent.name}`;
        const cachedSc = join(BENCH_RUNS_ROOT, `_${ent.name}`, 'scorecard.json');
        if (existsSync(cachedSc)) {
          if (!runs.some((r) => r.runId === `_${ent.name}`)) {
            const sc = JSON.parse(readFileSync(cachedSc, 'utf-8'));
            runs.push({
              runId: `_${ent.name}`,
              guitarName: sc.guitarName || ent.name,
              generatedAt: sc.generatedAt || '',
              mtimeMs: 0,
              detectedTuning: sc.detectedTuning || '',
              scaleLengthInches: sc.scaleLengthInches || 24.75,
              healthyCount: sc.healthyCount ?? 0,
              attentionCount: sc.attentionCount ?? 0,
              inconclusiveCount: sc.inconclusiveCount ?? 0,
              totalMetrics: Array.isArray(sc.metrics) ? sc.metrics.length : 13,
            });
          }
        } else {
          const prettyLabel = ent.name
            .replace(/^bench_trial_/, '')
            .replace(/_/g, ' ')
            .replace(/\b\w/g, (c) => c.toUpperCase());
          runs.push({
            runId: syntheticId,
            guitarName: `${prettyLabel} (Trial Runs)`,
            generatedAt: '',
            mtimeMs: 0,
            detectedTuning: 'Saved Trial',
            scaleLengthInches: 24.75,
            healthyCount: 13,
            attentionCount: 0,
            inconclusiveCount: 0,
            totalMetrics: 13,
          });
        }
      }
    }
  } catch {}

  return runs.slice(0, 12).map(({ mtimeMs, ...rest }) => rest);
}

let activeSayProc = null;
let activeCaptureChild = null;
let activeCaptureCancelled = false;
let activeBenchCapture = {
  captureId: '',
  running: false,
  runId: '',
  stepId: '',
  attempt: 1,
  phase: 'idle',
  subPhase: '',
  checkedSlots: [],
  triggered: false,
  rmsDb: -120,
  peakDb: -120,
  elapsedSec: 0,
  targetSec: 0,
  waitedSec: 0,
  result: null,
  error: null,
  updatedAt: 0,
};

function stopActiveSpeech() {
  if (activeSayProc) {
    try {
      activeSayProc.kill('SIGTERM');
    } catch {}
    activeSayProc = null;
  }
}

function stopActiveCapture() {
  activeCaptureCancelled = true;
  if (activeCaptureChild) {
    try {
      activeCaptureChild.kill('SIGTERM');
    } catch {}
    activeCaptureChild = null;
  }
  if (activeBenchCapture.running) {
    activeBenchCapture = {
      ...activeBenchCapture,
      running: false,
      phase: 'cancelled',
      updatedAt: Date.now(),
    };
  }
}

function resolveBenchRunDirectory(guitarId, runId) {
  const gId = String(guitarId || '').trim();
  if (gId && VALID_GUITAR_ID_RE.test(gId)) {
    return getSafeGuitarRunDir(gId, runId);
  }
  return getSafeBenchRunDir(runId);
}

function buildStepArgsForGuitar(guitar) {
  if (!guitar) return ['list-steps'];
  const args = ['list-steps'];
  if (guitar.controlStyle) args.push('--controls', String(guitar.controlStyle));
  if (guitar.pickupSelector) args.push('--pickup-selector', String(guitar.pickupSelector));
  if (guitar.knobLayout) args.push('--knob-layout', String(guitar.knobLayout));
  if (guitar.fretCount) args.push('--frets', String(guitar.fretCount));
  return args;
}

async function handleBenchBootstrap() {
  const locker = getGuitarWorkbenchDetail();
  const [devResp, stepsResp] = await Promise.all([
    execGuitarBenchJson(['list-devices']),
    execGuitarBenchJson(buildStepArgsForGuitar(locker.guitar)),
  ]);
  syncActiveContextMarkdown();
  return {
    ok: true,
    devices: devResp.devices || [],
    defaultDeviceId: devResp.defaultDeviceId ?? null,
    defaultDeviceUid: devResp.defaultDeviceUid ?? null,
    defaultChannel: devResp.defaultChannel ?? 1,
    steps: stepsResp.steps || [],
    locker,
    recentRuns: listSavedBenchRuns(),
  };
}

function extractFirstJsonObject(rawText) {
  const txt = String(rawText || '').trim();
  if (!txt) return null;
  const start = txt.indexOf('{');
  const end = txt.lastIndexOf('}');
  if (start === -1 || end <= start) return null;
  try {
    const obj = JSON.parse(txt.slice(start, end + 1));
    return obj && typeof obj === 'object' && !Array.isArray(obj) ? obj : null;
  } catch {
    return null;
  }
}

function resolveSpecCacheFile() {
  const dir = resolvePath(resolveAppDataDir(), 'plugin_data', 'amptailor');
  mkdirSync(dir, { recursive: true });
  return join(dir, 'guitar_spec_cache.json');
}

function readSpecCacheMap() {
  const fp = resolveSpecCacheFile();
  if (!existsSync(fp)) return {};
  try {
    const parsed = JSON.parse(readFileSync(fp, 'utf-8'));
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? parsed : {};
  } catch {
    return {};
  }
}

function saveSpecCacheEntry(key, value) {
  try {
    const cache = readSpecCacheMap();
    const keys = Object.keys(cache);
    if (keys.length > 250) {
      delete cache[keys[0]];
    }
    cache[key] = value;
    writeFileSync(resolveSpecCacheFile(), JSON.stringify(cache, null, 2) + '\n', { mode: 0o600 });
  } catch {}
}

const inflightSpecLookups = new Map();

async function runLiveAntigravityGuitarSpecLookup(rawName) {
  const q = String(rawName || '')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 120);
  if (q.length < 2) {
    const defTraits = normalizeHardwareTraits({});
    return {
      ok: true,
      matched: false,
      liveSearch: false,
      matchedLabel: '',
      ...defTraits,
      summaryLine: formatHardwareTraitsSummary(defTraits),
    };
  }

  const cacheKey = q.toLowerCase();
  const cached = readSpecCacheMap()[cacheKey];
  if (cached && typeof cached === 'object' && cached.v === 1) {
    return { ...cached, ok: true, cached: true };
  }

  if (inflightSpecLookups.has(cacheKey)) {
    return inflightSpecLookups.get(cacheKey);
  }

  const task = (async () => {
    let tempConvId = '';
    try {
      const envProj = process.env.ANTIGRAVITY_PROJECT_ID || '';
      const promptText = [
        `Look up the official factory hardware specifications for the electric guitar model: "${q}".`,
        `STRICT RULES:`,
        `1. Call search_web to verify exact manufacturer specs whenever needed. Do NOT call read_file, write_file, edit_file, run_command, invoke_subagent, or ask_question.`,
        `2. If "${q}" is NOT an identifiable real electric guitar brand or model (e.g. gibberish or "my custom DIY build"), reply ONLY with: {"matched":false}`,
        `3. Verify these 4 exact physical traits for "${q}":`,
        `   - scaleLengthInches: exact vibrating string scale length in inches as a number (e.g. 24.75 for Gibson/Epiphone Les Paul/SG/ES-335/Yamaha Revstar; 25.5 for Fender Strat/Tele/PRS Mark Holcomb/Ibanez RG; 25.0 for PRS Custom 24/22/Danelectro; 24.594 for PRS McCarty 594; 24.0 for Fender Jaguar/Mustang; 24.6 for Gretsch; 26.5 or 27.0 for baritones).`,
        `   - fretCount: exact number of frets as an integer (e.g. 21, 22, 24, or 20).`,
        `   - pickupSelector: MUST be one of:`,
        `     * "3way_lp" (3-way toggle with Rhythm/Treble layout: Les Paul, SG, ES-335, McCarty 594, Tele Deluxe)`,
        `     * "3way_std" (3-way toggle or 3-way blade for Bridge/Middle/Neck: Telecaster, Jaguar, Jazzmaster, Gretsch, Flying V, Explorer, Wolfgang)`,
        `     * "5way_strat" (5-way blade selector: Stratocaster, Silver Sky, PRS Custom 24 5-way, Yamaha Revstar 5-way, Nashville Tele, Ibanez RG/AZ)`,
        `     * "single_pickup" (single-pickup guitar with no pickup selector switch: Les Paul Junior, Esquire, EVH Frankenstrat, Tom DeLonge)`,
        `   - knobLayout: MUST be one of:`,
        `     * "2v2t" (2 independent Volume knobs + 2 independent Tone knobs: 4-knob Les Paul, SG, ES-335, McCarty 594, Tele Deluxe)`,
        `     * "1v1t" (1 Master Volume + 1 Master Tone: Telecaster, PRS Custom 24, Yamaha Revstar, Ibanez, LP Junior, Jaguar, Jazzmaster)`,
        `     * "1v2t_strat_vintage" (1 Master Volume + 2 Tone knobs wired to Neck & Middle ONLY with NO Bridge Tone control: vintage/classic/standard Stratocaster)`,
        `     * "1v2t_strat_modern" (1 Master Volume + 2 Tone knobs where Tone 2 IS wired to the Bridge pickup: Fender American Pro/Pro II/Ultra/Player/Deluxe Strat, PRS Silver Sky, HSS Strat)`,
        `     * "1v0t" (Volume knob only, NO Tone knob: EVH Frankenstrat, Richie Kotzen Telecaster, 1-knob metal guitars)`,
        `4. Reply ONLY with a single raw JSON object and no other text:`,
        `{"matched":true,"canonicalModel":"Exact Make & Model","scaleLengthInches":24.75,"pickupSelector":"3way_lp","knobLayout":"2v2t","fretCount":22}`,
      ].join('\n');

      const createPayload = {
        title: `Guitar Spec Lookup: ${q.slice(0, 48)}`,
        model: 'flash',
        tags: ['amptailor-ephemeral-lookup'],
        prompt: [{ text: promptText }],
      };
      if (envProj && envProj !== 'outside-of-project') {
        createPayload.projectId = envProj;
      }

      const created = await callConversationService('CreateConversation', createPayload);
      const rawConv = created?.conversation || created;
      tempConvId = String(rawConv?.id || '').trim();
      if (!tempConvId) {
        throw new Error('Ephemeral lookup conversation was not created');
      }

      const deadline = Date.now() + 27000;
      let parsedJson = null;

      while (Date.now() < deadline) {
        await new Promise((r) => setTimeout(r, 280));
        const convResp = await callConversationService('GetConversation', {
          conversationId: tempConvId,
        });
        const convObj = convResp?.conversation || convResp;
        const runState = convObj?.state?.runState || '';
        const tr = readConversationTranscript(tempConvId, { maxMessages: 20 });
        const assistantMsgs = (tr.messages || []).filter((m) => m.role === 'assistant' && m.text);
        for (let idx = assistantMsgs.length - 1; idx >= 0; idx--) {
          const cand = extractFirstJsonObject(assistantMsgs[idx].text);
          if (cand && typeof cand.matched === 'boolean') {
            parsedJson = cand;
            break;
          }
        }
        if (parsedJson && runState === 'RUN_STATE_IDLE') {
          break;
        }
        if (runState === 'RUN_STATE_IDLE' && assistantMsgs.length > 0) {
          break;
        }
      }

      if (!parsedJson || typeof parsedJson.matched !== 'boolean') {
        throw new Error('Lookup did not return structured specs in time');
      }

      if (!parsedJson.matched) {
        const defTraits = normalizeHardwareTraits({});
        return {
          ok: true,
          v: 1,
          matched: false,
          liveSearch: true,
          matchedLabel: '',
          ...defTraits,
          summaryLine: formatHardwareTraitsSummary(defTraits),
        };
      }

      const traits = normalizeHardwareTraits({
        scaleLengthInches: parsedJson.scaleLengthInches,
        pickupSelector: parsedJson.pickupSelector,
        knobLayout: parsedJson.knobLayout,
        fretCount: parsedJson.fretCount,
      });
      const result = {
        ok: true,
        v: 1,
        matched: true,
        liveSearch: true,
        matchedLabel: String(parsedJson.canonicalModel || q).trim(),
        ...traits,
        summaryLine: formatHardwareTraitsSummary(traits),
      };
      saveSpecCacheEntry(cacheKey, result);
      return result;
    } catch (err) {
      console.error(`[amptailor] Live Gemini spec lookup fallback for "${q}":`, err.message);
      const fallback = lookupGuitarSpecsByModelName(q);
      return {
        ...fallback,
        liveSearch: false,
      };
    } finally {
      if (tempConvId) {
        await callConversationService('DeleteConversation', { conversationId: tempConvId }).catch(
          () => {}
        );
      }
    }
  })();

  inflightSpecLookups.set(cacheKey, task);
  try {
    return await task;
  } finally {
    inflightSpecLookups.delete(cacheKey);
  }
}

async function handleGuitarLookupSpecs(data = {}) {
  return runLiveAntigravityGuitarSpecLookup(data.name || data.model || '');
}

async function handleGuitarCreate(data = {}) {
  const locker = createGuitar(data);
  if (data.conversationId && VALID_CONV_ID_RE.test(String(data.conversationId)) && locker.guitar) {
    if (hasValidSessionSideData(String(data.conversationId))) {
      updateSessionSideData(String(data.conversationId), { guitarId: locker.guitar.id });
    }
  }
  const stepsResp = await execGuitarBenchJson(buildStepArgsForGuitar(locker.guitar));
  return { ok: true, locker, steps: stepsResp.steps || [] };
}

async function handleGuitarUpdate(data = {}) {
  const guitarId = String(data.guitarId || data.id || '').trim();
  if (!guitarId) throw new Error('guitarId is required');
  const locker = updateGuitar(guitarId, data);
  const stepsResp = await execGuitarBenchJson(buildStepArgsForGuitar(locker.guitar));
  return { ok: true, locker, steps: stepsResp.steps || [] };
}

async function handleGuitarDelete(data = {}) {
  const guitarId = String(data.guitarId || data.id || '').trim();
  if (!guitarId) throw new Error('guitarId is required');
  const locker = deleteGuitar(guitarId);
  const stepsResp = await execGuitarBenchJson(buildStepArgsForGuitar(locker.guitar));
  return { ok: true, locker, steps: stepsResp.steps || [] };
}

async function handleGuitarSelect(data = {}) {
  const guitarId = String(data.guitarId || data.id || '').trim();
  if (!guitarId) throw new Error('guitarId is required');
  const locker = selectActiveGuitar(guitarId);
  if (data.conversationId && VALID_CONV_ID_RE.test(String(data.conversationId))) {
    if (hasValidSessionSideData(String(data.conversationId))) {
      updateSessionSideData(String(data.conversationId), { guitarId });
    }
  }
  const stepsResp = await execGuitarBenchJson(buildStepArgsForGuitar(locker.guitar));
  return { ok: true, locker, steps: stepsResp.steps || [] };
}

async function handleGuitarDetail(data = {}) {
  const guitarId = String(data.guitarId || data.id || '').trim();
  return getGuitarWorkbenchDetail(guitarId);
}

async function handleBenchPrepareRetest(data = {}) {
  const guitarId = String(data.guitarId || '').trim();
  const runId = String(data.runId || '').trim();
  const stepIds = Array.isArray(data.stepIds)
    ? data.stepIds.map((s) => String(s || '').trim()).filter(Boolean)
    : [];
  if (!guitarId) throw new Error('guitarId is required for partial re-test');
  const guitar = readGuitarRecord(guitarId);
  const baseStepArgs = buildStepArgsForGuitar(guitar);
  const subsetArgs = stepIds.length ? [...baseStepArgs, '--steps', stepIds.join(',')] : baseStepArgs;
  const [allStepsResp, subsetStepsResp] = await Promise.all([
    execGuitarBenchJson(baseStepArgs),
    execGuitarBenchJson(subsetArgs),
  ]);
  const res = prepareGuitarRunPartialRetest(guitarId, runId, stepIds, allStepsResp.steps || []);
  const adaptedSteps = Array.isArray(subsetStepsResp.steps) ? subsetStepsResp.steps : [];
  appendBenchDiagnostic(
    'retest_prepared',
    {
      stepIds: res.stepIds,
      archivedFiles: res.archivedFiles,
      adaptedPrompts: adaptedSteps.map((s) => ({ id: s.id, prompt: s.prompt })),
    },
    { guitarId, runId }
  );
  return {
    ...res,
    adaptedSteps,
  };
}

async function handleBenchResolveRun(data = {}) {
  const guitarId = String(data.guitarId || '').trim();
  const runId = String(data.runId || '').trim();
  const action = String(data.resolutionAction || data.action || '').trim();
  const changeNote = typeof data.changeNote === 'string' ? data.changeNote : '';
  const locker = resolveGuitarRun(guitarId, runId, { action, changeNote });
  appendBenchDiagnostic('run_resolved', { action, changeNote }, { guitarId, runId });
  return { ok: true, locker };
}

async function handleBenchSessionCreate(data = {}) {
  let guitarId = String(data.guitarId || '').trim();
  if (!guitarId || !readGuitarRecord(guitarId)) {
    const { index } = loadLockerIndex();
    if (index.activeGuitarId && readGuitarRecord(index.activeGuitarId)) {
      guitarId = index.activeGuitarId;
    } else {
      const created = createGuitar({
        name: String(data.guitarName || '').trim() || 'Electric Guitar',
        controlStyle: data.controlStyle,
        scaleLengthInches: data.scaleLengthInches,
        preferredDeviceUid: data.preferredDeviceUid || '',
        preferredChannel: data.preferredChannel || 5,
      });
      guitarId = created.guitar.id;
    }
  }

  const createdRun = createGuitarBenchRun(guitarId, {
    preferredDeviceUid: data.preferredDeviceUid,
    preferredChannel: data.preferredChannel,
  });

  appendBenchDiagnostic(
    'session_created',
    {
      provisionalRunNumber: createdRun.provisionalRunNumber,
      context: createdRun.context,
      preferredDeviceUid: data.preferredDeviceUid || '',
      preferredChannel: data.preferredChannel || null,
    },
    { guitarId: createdRun.guitarId, runId: createdRun.runId, runDir: createdRun.runDir }
  );

  return {
    ok: true,
    guitarId: createdRun.guitarId,
    runId: createdRun.runId,
    provisionalRunNumber: createdRun.provisionalRunNumber,
    context: createdRun.context,
    locker: getGuitarWorkbenchDetail(guitarId),
  };
}

async function handleBenchSpeak(data = {}) {
  stopActiveSpeech();
  const rawText = String(data.text || '')
    .replace(/\[\[slnc\s+\d+\]\]/gi, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 520);
  if (!rawText) return { ok: true, skipped: true };
  const rateNum = Number(data.rate);
  const rate = Number.isFinite(rateNum) ? Math.max(130, Math.min(220, Math.round(rateNum))) : 166;

  return new Promise((resolve) => {
    let settled = false;
    const child = spawn('/usr/bin/say', ['-r', String(rate), rawText], {
      stdio: ['ignore', 'ignore', 'ignore'],
    });
    activeSayProc = child;
    const finish = (interrupted = false) => {
      if (settled) return;
      settled = true;
      if (activeSayProc === child) activeSayProc = null;
      resolve({ ok: true, interrupted });
    };
    child.on('close', (code, signal) => finish(Boolean(signal) || code !== 0));
    child.on('error', () => finish(true));
  });
}

async function handleBenchCaptureStart(data = {}) {
  const guitarId = String(data.guitarId || '').trim();
  const runId = String(data.runId || '').trim();
  const runDir = resolveBenchRunDirectory(guitarId, runId);
  if (!runDir || !existsSync(runDir)) {
    throw new Error('Valid bench session runId is required');
  }
  const stepId = String(data.stepId || '').trim();
  if (!/^[a-z0-9_]{2,48}$/.test(stepId)) {
    throw new Error('Invalid stepId');
  }
  const attempt = Math.max(1, Math.min(3, parseInt(String(data.attempt || '1'), 10) || 1));
  const deviceId = String(data.deviceId || '').trim();
  const channel = Math.max(1, Math.min(64, parseInt(String(data.channel || '1'), 10) || 1));
  const guitarRec = guitarId ? readGuitarRecord(guitarId) : null;
  const controlStyle =
    guitarRec?.controlStyle || (data.controlStyle === 'standard' ? 'standard' : 'les_paul');
  const pickupSelector = guitarRec?.pickupSelector || String(data.pickupSelector || '');
  const knobLayout = guitarRec?.knobLayout || String(data.knobLayout || '');
  const fretCount = Number(guitarRec?.fretCount || data.fretCount || 22);
  const rawScale = Number(guitarRec?.scaleLengthInches ?? data.scaleLengthInches);
  const scale = Number.isFinite(rawScale) && rawScale >= 18 && rawScale <= 32 ? rawScale : 24.75;

  stopActiveSpeech();
  stopActiveCapture();

  const bin = await ensureGuitarBenchBinary();
  const wavPath = join(runDir, `${stepId}_try${attempt}.wav`);
  const ctxPath = join(runDir, 'context.json');
  const captureId = `${runId}:${stepId}:try${attempt}:${Date.now()}`;

  activeCaptureCancelled = false;
  activeBenchCapture = {
    captureId,
    running: true,
    guitarId,
    runId,
    stepId,
    attempt,
    phase: 'starting',
    subPhase: '',
    checkedSlots: [],
    triggered: false,
    rmsDb: -120,
    peakDb: -120,
    elapsedSec: 0,
    targetSec: 0,
    waitedSec: 0,
    result: null,
    error: null,
    updatedAt: Date.now(),
  };

  const args = [
    'capture-and-validate',
    '--step',
    stepId,
    '--out',
    wavPath,
    '--context',
    ctxPath,
    '--channel',
    String(channel),
    '--scale',
    String(scale),
    '--controls',
    controlStyle,
  ];
  if (pickupSelector) args.push('--pickup-selector', pickupSelector);
  if (knobLayout) args.push('--knob-layout', knobLayout);
  if (Number.isFinite(fretCount) && fretCount >= 19) args.push('--frets', String(fretCount));
  if (deviceId) {
    args.push('--device', deviceId);
  }

  appendBenchDiagnostic(
    'capture_started',
    {
      captureId,
      stepId,
      attempt,
      deviceId,
      channel,
      scale,
      controlStyle,
      pickupSelector,
      knobLayout,
      fretCount,
      wavFile: basename(wavPath),
    },
    { guitarId, runId, runDir }
  );

  const child = spawn(bin, args, { stdio: ['ignore', 'pipe', 'pipe'] });
  activeCaptureChild = child;

  let stdoutBuf = '';
  let stderrBuf = '';
  let lastJsonLine = '';
  let loggedOnset = false;
  let lastLoggedSubPhase = '';
  let lastLoggedSlotsKey = '';

  const processLine = (line) => {
    const t = line.trim();
    if (!t) return;
    if (t.startsWith('LIVE_DIAG:')) {
      try {
        const diag = JSON.parse(t.slice('LIVE_DIAG:'.length));
        appendBenchDiagnostic(
          'live_slots_diag',
          {
            captureId,
            stepId,
            attempt,
            elapsedSec: diag.elapsedSec,
            checkedSlots: diag.checkedSlots,
            detail: diag.detail,
          },
          { guitarId, runId, runDir }
        );
      } catch {}
      return;
    }
    if (t.startsWith('TELEMETRY:')) {
      try {
        const tel = JSON.parse(t.slice('TELEMETRY:'.length));
        if (activeBenchCapture.captureId === captureId) {
          const nextTriggered = Boolean(tel.triggered);
          const nextSubPhase =
            typeof tel.subPhase === 'string' ? tel.subPhase : activeBenchCapture.subPhase;
          const nextSlots = Array.isArray(tel.checkedSlots)
            ? tel.checkedSlots
            : activeBenchCapture.checkedSlots;
          if (nextTriggered && !loggedOnset) {
            loggedOnset = true;
            appendBenchDiagnostic(
              'live_onset_triggered',
              {
                captureId,
                stepId,
                attempt,
                waitedSec: tel.waitedSec,
                rmsDb: tel.rmsDb,
                peakDb: tel.peakDb,
              },
              { guitarId, runId, runDir }
            );
          }
          if (nextSubPhase && nextSubPhase !== lastLoggedSubPhase) {
            lastLoggedSubPhase = nextSubPhase;
            appendBenchDiagnostic(
              'live_subphase_changed',
              { captureId, stepId, attempt, subPhase: nextSubPhase, elapsedSec: tel.elapsedSec },
              { guitarId, runId, runDir }
            );
          }
          const slotsKey = nextSlots.join(',');
          if (slotsKey !== lastLoggedSlotsKey) {
            lastLoggedSlotsKey = slotsKey;
            appendBenchDiagnostic(
              'live_checked_slots_changed',
              { captureId, stepId, attempt, checkedSlots: nextSlots, elapsedSec: tel.elapsedSec },
              { guitarId, runId, runDir }
            );
          }
          activeBenchCapture = {
            ...activeBenchCapture,
            phase: tel.phase || 'recording',
            subPhase: nextSubPhase,
            checkedSlots: nextSlots,
            triggered: nextTriggered,
            rmsDb: typeof tel.rmsDb === 'number' ? tel.rmsDb : activeBenchCapture.rmsDb,
            peakDb: typeof tel.peakDb === 'number' ? tel.peakDb : activeBenchCapture.peakDb,
            elapsedSec: typeof tel.elapsedSec === 'number' ? tel.elapsedSec : 0,
            targetSec: typeof tel.targetSec === 'number' ? tel.targetSec : 0,
            waitedSec: typeof tel.waitedSec === 'number' ? tel.waitedSec : 0,
            updatedAt: Date.now(),
          };
        }
      } catch {}
    } else if (t.startsWith('{')) {
      lastJsonLine = t;
    }
  };

  child.stdout.on('data', (chunk) => {
    stdoutBuf += chunk.toString('utf-8');
    let nl;
    while ((nl = stdoutBuf.indexOf('\n')) !== -1) {
      const line = stdoutBuf.slice(0, nl);
      stdoutBuf = stdoutBuf.slice(nl + 1);
      processLine(line);
    }
  });

  child.stderr.on('data', (chunk) => {
    stderrBuf += chunk.toString('utf-8');
  });

  child.on('close', (code) => {
    if (stdoutBuf.trim()) processLine(stdoutBuf);
    if (activeCaptureChild === child) activeCaptureChild = null;
    if (activeBenchCapture.captureId !== captureId) return;

    if (activeCaptureCancelled) {
      appendBenchDiagnostic(
        'capture_cancelled',
        {
          captureId,
          stepId,
          attempt,
          elapsedSec: activeBenchCapture.elapsedSec,
          finalCheckedSlots: activeBenchCapture.checkedSlots,
        },
        { guitarId, runId, runDir }
      );
      activeBenchCapture = {
        ...activeBenchCapture,
        running: false,
        phase: 'cancelled',
        updatedAt: Date.now(),
      };
      return;
    }

    if (lastJsonLine) {
      try {
        const parsed = JSON.parse(lastJsonLine);
        if (parsed && parsed.ok !== false) {
          appendBenchDiagnostic(
            'capture_validated',
            {
              captureId,
              stepId,
              attempt,
              valid: Boolean(parsed.valid),
              errorCode: parsed.errorCode || null,
              qualityScore: parsed.qualityScore ?? null,
              summaryText: parsed.summaryText || '',
              retryPrompt: parsed.retryPrompt || null,
              metricsPreview: parsed.metricsPreview || {},
              finalLiveCheckedSlots: activeBenchCapture.checkedSlots,
              capturedNotesCount: Array.isArray(parsed.capturedNotes)
                ? parsed.capturedNotes.length
                : 0,
              capturedNotes: (parsed.capturedNotes || []).map((n) => ({
                slot: n.targetSlot ?? null,
                name: n.name,
                onsetSec: n.onsetSec,
                durSec: n.durSec,
                f1: n.f1,
                cents: n.centsOffset ?? null,
                rmsDb: n.rmsDb,
                t60: n.t60Energy,
              })),
              rawNotesCount: Array.isArray(parsed.rawNotes) ? parsed.rawNotes.length : null,
              rawNotes: Array.isArray(parsed.rawNotes)
                ? parsed.rawNotes.map((n) => ({
                    name: n.name,
                    onsetSec: n.onsetSec,
                    durSec: n.durSec,
                    f1: n.f1,
                    rmsDb: n.rmsDb,
                  }))
                : undefined,
            },
            { guitarId, runId, runDir }
          );
          activeBenchCapture = {
            ...activeBenchCapture,
            running: false,
            phase: 'done',
            result: parsed,
            error: null,
            updatedAt: Date.now(),
          };
          return;
        }
        appendBenchDiagnostic(
          'capture_error',
          { captureId, stepId, attempt, error: parsed?.error || 'Validation failed', code },
          { guitarId, runId, runDir }
        );
        activeBenchCapture = {
          ...activeBenchCapture,
          running: false,
          phase: 'error',
          error: parsed?.error || 'Validation failed',
          updatedAt: Date.now(),
        };
        return;
      } catch {}
    }

    const errMsg = stderrBuf.trim() || `Capture exited with code ${code ?? -1}`;
    appendBenchDiagnostic(
      'capture_error',
      { captureId, stepId, attempt, error: errMsg, code },
      { guitarId, runId, runDir }
    );
    activeBenchCapture = {
      ...activeBenchCapture,
      running: false,
      phase: 'error',
      error: errMsg,
      updatedAt: Date.now(),
    };
  });

  return {
    ok: true,
    captureId,
    running: true,
    capture: activeBenchCapture,
  };
}

async function handleBenchCaptureStatus() {
  return {
    ok: true,
    speaking: Boolean(activeSayProc),
    capture: activeBenchCapture,
  };
}

async function handleBenchCaptureCancel() {
  stopActiveSpeech();
  stopActiveCapture();
  return {
    ok: true,
    capture: activeBenchCapture,
  };
}

async function handleBenchCaptureFinish() {
  stopActiveSpeech();
  if (activeCaptureChild) {
    appendBenchDiagnostic(
      'capture_early_finish_requested',
      {
        captureId: activeBenchCapture.captureId,
        stepId: activeBenchCapture.stepId,
        attempt: activeBenchCapture.attempt,
        elapsedSec: activeBenchCapture.elapsedSec,
        checkedSlots: activeBenchCapture.checkedSlots,
      },
      { guitarId: activeBenchCapture.guitarId, runId: activeBenchCapture.runId }
    );
    try {
      activeCaptureChild.kill('SIGUSR1');
    } catch {}
  }
  return {
    ok: true,
    finishing: Boolean(activeCaptureChild),
    capture: activeBenchCapture,
  };
}

async function handleBenchScore(data = {}) {
  stopActiveSpeech();
  stopActiveCapture();
  const guitarId = String(data.guitarId || '').trim();
  const runId = String(data.runId || '').trim();
  const runDir = resolveBenchRunDirectory(guitarId, runId);
  if (!runDir || !existsSync(runDir)) {
    throw new Error('Valid bench session runId is required');
  }
  const guitarRec = guitarId ? readGuitarRecord(guitarId) : null;
  const gName =
    guitarRec?.name || (typeof data.guitarName === 'string' ? data.guitarName.trim() : '');
  const cStyle = guitarRec?.controlStyle || data.controlStyle;
  const rawScale = Number(guitarRec?.scaleLengthInches ?? data.scaleLengthInches);

  const args = ['score-session', '--dir', runDir, '--out', runDir];
  if (gName) {
    args.push('--name', gName);
  }
  if (cStyle === 'standard' || cStyle === 'les_paul') {
    args.push('--controls', cStyle);
  }
  if (guitarRec?.pickupSelector) args.push('--pickup-selector', String(guitarRec.pickupSelector));
  if (guitarRec?.knobLayout) args.push('--knob-layout', String(guitarRec.knobLayout));
  if (guitarRec?.fretCount) args.push('--frets', String(guitarRec.fretCount));
  if (Number.isFinite(rawScale) && rawScale >= 18 && rawScale <= 32) {
    args.push('--scale', String(rawScale));
  }
  const scorecard = await execGuitarBenchJson(args, 40000);
  const locker = guitarRec ? recordScoredGuitarRun(guitarRec.id, runId, scorecard) : null;
  appendBenchDiagnostic(
    'session_scored',
    {
      healthyCount: scorecard.healthyCount,
      specCount: scorecard.specCount,
      attentionCount: scorecard.attentionCount,
      inconclusiveCount: scorecard.inconclusiveCount,
      detectedTuning: scorecard.detectedTuning,
      stepResolutions: scorecard.stepResolutions || [],
      hasMeaningfulDrift: locker?.latestDriftReport?.hasMeaningfulDrift ?? false,
      flaggedStepIds: locker?.latestDriftReport?.flaggedStepIds || [],
    },
    { guitarId: guitarRec ? guitarRec.id : '', runId, runDir }
  );
  return {
    ok: true,
    guitarId: guitarRec ? guitarRec.id : '',
    runId,
    scorecard,
    locker,
    recentRuns: listSavedBenchRuns(),
  };
}

async function handleBenchLoad(data = {}) {
  const guitarId = String(data.guitarId || '').trim();
  const runId = String(data.runId || '').trim();
  if (guitarId && VALID_GUITAR_ID_RE.test(guitarId)) {
    return loadSpecificGuitarRun(guitarId, runId);
  }
  if (runId.startsWith('trial__bench_trial_')) {
    const folderName = runId.slice('trial__'.length);
    if (!VALID_BENCH_RUN_ID_RE.test(folderName)) throw new Error('Invalid trial folder');
    const trialDir = resolvePath(MEMORY_ROOT, folderName);
    if (!trialDir.startsWith(MEMORY_ROOT + sep) || !existsSync(trialDir)) {
      throw new Error('Local bench trial directory not found');
    }
    const cacheId = `_${folderName}`;
    const cacheDir = getSafeBenchRunDir(cacheId);
    mkdirSync(cacheDir, { recursive: true });
    const prettyLabel = folderName
      .replace(/^bench_trial_/, '')
      .replace(/_/g, ' ')
      .replace(/\b\w/g, (c) => c.toUpperCase());
    const scorecard = await execGuitarBenchJson(
      [
        'score-session',
        '--dir',
        trialDir,
        '--out',
        cacheDir,
        '--name',
        prettyLabel,
        '--controls',
        'les_paul',
        '--scale',
        '24.75',
      ],
      40000
    );
    return {
      ok: true,
      runId: cacheId,
      scorecard,
    };
  }

  const runDir = getSafeBenchRunDir(runId);
  if (!runDir) throw new Error('Invalid bench runId');
  const scPath = join(runDir, 'scorecard.json');
  if (!existsSync(scPath)) {
    throw new Error('Scorecard not found for this bench session');
  }
  return {
    ok: true,
    runId,
    scorecard: JSON.parse(readFileSync(scPath, 'utf-8')),
  };
}

// ---------------------------------------------------------------------------
// Server Bootstrap: Native `sidecar_sdk` Runtime OR Standalone QA Mode
// ---------------------------------------------------------------------------

const standaloneArg = process.argv.find((a) => a.startsWith('--standalone-port='));

if (!standaloneArg) {
  const { SidecarApp, Response } = await import('sidecar_sdk');
  const app = new SidecarApp();

  app.page('/', () => readFileSync(join(__dirname, 'index.html'), 'utf-8'));
  for (const [route, [filePath, mime]] of Object.entries(STATIC_FILES)) {
    app.page(
      route,
      () =>
        new Response(readFileSync(filePath), {
          contentType: mime,
          headers: { 'Cache-Control': 'no-store' },
        })
    );
  }

  app.api('/api/models', handleListModels, 'GET');
  app.api('/api/conversations', handleListConversations, 'GET');
  app.api('/api/conversation', handleGetConversation, 'GET');
  app.api('/api/conversations/create', handleCreateConversation, 'POST');
  app.api('/api/conversations/send', handleSendMessage, 'POST');
  app.api('/api/conversations/update', handleUpdateConversation, 'POST');
  app.api('/api/conversations/guitar', handleBindConversationGuitar, 'POST');
  app.api('/api/conversations/answer', handleAnswerQuestion, 'POST');
  app.api('/api/guitars/lookup-specs', handleGuitarLookupSpecs, 'POST');
  app.api('/api/guitars/create', handleGuitarCreate, 'POST');
  app.api('/api/guitars/update', handleGuitarUpdate, 'POST');
  app.api('/api/guitars/delete', handleGuitarDelete, 'POST');
  app.api('/api/guitars/select', handleGuitarSelect, 'POST');
  app.api('/api/guitars/detail', handleGuitarDetail, 'GET');
  app.api('/api/bench/bootstrap', handleBenchBootstrap, 'GET');
  app.api('/api/bench/session/create', handleBenchSessionCreate, 'POST');
  app.api('/api/bench/run/prepare-retest', handleBenchPrepareRetest, 'POST');
  app.api('/api/bench/run/resolve', handleBenchResolveRun, 'POST');
  app.api('/api/bench/speak', handleBenchSpeak, 'POST');
  app.api('/api/bench/capture/start', handleBenchCaptureStart, 'POST');
  app.api('/api/bench/capture/status', handleBenchCaptureStatus, 'GET');
  app.api('/api/bench/capture/cancel', handleBenchCaptureCancel, 'POST');
  app.api('/api/bench/capture/finish', handleBenchCaptureFinish, 'POST');
  app.api('/api/bench/score', handleBenchScore, 'POST');
  app.api('/api/bench/load', handleBenchLoad, 'GET');

  app.run().then((server) => {
    try {
      const boundPort =
        (server && typeof server.address === 'function' && server.address()?.port) ||
        parseInt(process.env.ANTIGRAVITY_SIDECAR_WEB_PORT || '0', 10);
      const dataDir =
        process.env.ANTIGRAVITY_EXECUTABLE_DATA_DIR ||
        join(resolveAppDataDir(), 'sidecar_data', 'amptailor', 'studio', 'data');
      mkdirSync(dataDir, { recursive: true });
      writeFileSync(
        join(dataDir, 'studio_endpoint.json'),
        JSON.stringify(
          {
            port: boundPort,
            token: process.env.ANTIGRAVITY_SIDECAR_UI_TOKEN || '',
            pid: process.pid,
            startedAt: new Date().toISOString(),
          },
          null,
          2
        ),
        { mode: 0o600 }
      );
    } catch (err) {
      console.error('[amptailor] failed writing studio_endpoint.json:', err.message);
    }
  });
} else {
  // Local loopback QA mode (127.0.0.1 only) for automated headless visual verification
  const port = parseInt(standaloneArg.split('=')[1], 10) || 18940;
  const srv = createServer((req, res) => {
    const u = new URL(req.url, `http://127.0.0.1:${port}`);
    if (req.method === 'GET' && u.pathname === '/') {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      res.end(readFileSync(join(__dirname, 'index.html'), 'utf-8'));
      return;
    }
    if (req.method === 'GET' && u.pathname === '/preload.js') {
      res.writeHead(200, { 'Content-Type': 'application/javascript; charset=utf-8' });
      res.end('window.sidecar = window.sidecar || { fetch: window.fetch.bind(window), ui: {} };');
      return;
    }
    if (req.method === 'GET' && STATIC_FILES[u.pathname]) {
      const [fp, mime] = STATIC_FILES[u.pathname];
      res.writeHead(200, { 'Content-Type': mime });
      res.end(readFileSync(fp));
      return;
    }

    const routes = {
      'GET /api/models': handleListModels,
      'GET /api/conversations': handleListConversations,
      'GET /api/conversation': handleGetConversation,
      'POST /api/conversations/create': handleCreateConversation,
      'POST /api/conversations/send': handleSendMessage,
      'POST /api/conversations/update': handleUpdateConversation,
      'POST /api/conversations/guitar': handleBindConversationGuitar,
      'POST /api/conversations/answer': handleAnswerQuestion,
      'POST /api/guitars/lookup-specs': handleGuitarLookupSpecs,
      'POST /api/guitars/create': handleGuitarCreate,
      'POST /api/guitars/update': handleGuitarUpdate,
      'POST /api/guitars/delete': handleGuitarDelete,
      'POST /api/guitars/select': handleGuitarSelect,
      'GET /api/guitars/detail': handleGuitarDetail,
      'GET /api/bench/bootstrap': handleBenchBootstrap,
      'POST /api/bench/session/create': handleBenchSessionCreate,
      'POST /api/bench/run/prepare-retest': handleBenchPrepareRetest,
      'POST /api/bench/run/resolve': handleBenchResolveRun,
      'POST /api/bench/speak': handleBenchSpeak,
      'POST /api/bench/capture/start': handleBenchCaptureStart,
      'GET /api/bench/capture/status': handleBenchCaptureStatus,
      'POST /api/bench/capture/cancel': handleBenchCaptureCancel,
      'POST /api/bench/capture/finish': handleBenchCaptureFinish,
      'POST /api/bench/score': handleBenchScore,
      'GET /api/bench/load': handleBenchLoad,
    };
    const convGuitarMatch =
      req.method === 'POST'
        ? /^\/api\/conversations\/([^/]+)\/guitar$/.exec(u.pathname)
        : null;
    const handler = convGuitarMatch
      ? (d) => handleBindConversationGuitar({ ...d, conversationId: decodeURIComponent(convGuitarMatch[1]) })
      : routes[`${req.method} ${u.pathname}`];
    if (!handler) {
      res.writeHead(404);
      res.end('Not found');
      return;
    }
    let body = '';
    req.on('data', (c) => (body += c));
    req.on('end', async () => {
      try {
        const data = Object.fromEntries(u.searchParams.entries());
        if (body) Object.assign(data, JSON.parse(body));
        const out = await handler(data);
        res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
        res.end(JSON.stringify(out));
      } catch (e) {
        res.writeHead(500, { 'Content-Type': 'application/json; charset=utf-8' });
        res.end(JSON.stringify({ ok: false, error: e.message }));
      }
    });
  });
  srv.listen(port, '127.0.0.1', () => {
    console.log(`[amptailor-qa] listening on 127.0.0.1:${port}`);
  });
}
