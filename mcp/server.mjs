#!/usr/bin/env node
/**
 * AmpTailor Studio — Official MCP App Server (`global` + `aux_pane`)
 *
 * Exposes `ui://amptailor/app.html` (`text/html;profile=mcp-app`) so AmpTailor
 * renders natively in Antigravity's Left Sidebar (`Plugins -> AmpTailor`, full-page
 * `global` entrypoint) and in the 50% Side Panel (`aux_pane` entrypoint),
 * including over `antigravity.google.com` Remote Control.
 */

import { closeSync, existsSync, mkdirSync, openSync, readdirSync, readFileSync, readSync, statSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join, resolve as resolvePath, sep } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const APP_URI = 'ui://amptailor/app.html';
const APP_HTML_PATH = join(__dirname, 'app.html');

let pluginDataDir = join(homedir(), '.gemini', 'antigravity', 'plugin_data', 'amptailor');
for (const arg of process.argv.slice(2)) {
  if (arg.startsWith('--data_dir=')) {
    pluginDataDir = arg.slice('--data_dir='.length);
  }
}
try {
  mkdirSync(pluginDataDir, { recursive: true });
} catch {}

const SESSIONS_META_PATH = join(pluginDataDir, 'sessions_meta.json');
const VALID_CONV_ID_RE = /^[A-Za-z0-9_.-]{8,128}$/;

function resolveBrainDir() {
  return join(homedir(), '.gemini', 'antigravity', 'brain');
}

function loadSessionsMeta() {
  try {
    if (existsSync(SESSIONS_META_PATH)) {
      return JSON.parse(readFileSync(SESSIONS_META_PATH, 'utf-8'));
    }
  } catch {}
  // Seed known initial AmpTailor session if present on disk
  const seed = {};
  const knownInitial = '5e18cb49-0c50-4ec3-9fc9-8d19e3628c99';
  if (existsSync(join(resolveBrainDir(), knownInitial))) {
    seed[knownInitial] = {
      title: 'FM9 Edit and Guitar Tones',
      isAmpTailor: true,
      pinned: true,
      archived: false,
    };
  }
  return seed;
}

function saveSessionsMeta(meta) {
  try {
    writeFileSync(SESSIONS_META_PATH, JSON.stringify(meta, null, 2));
  } catch {}
}

function cleanUserText(raw) {
  if (typeof raw !== 'string') return '';
  const m = /<USER_REQUEST>\s*([\s\S]*?)\s*<\/USER_REQUEST>/i.exec(raw);
  if (m) return m[1].trim();
  return raw
    .replace(/<CONTEXT_SUMMARY>[\s\S]*?<\/CONTEXT_SUMMARY>/gi, '')
    .replace(/<ADDITIONAL_METADATA>[\s\S]*?<\/ADDITIONAL_METADATA>/gi, '')
    .trim();
}

function getSafeLogsDir(convId) {
  if (typeof convId !== 'string' || !VALID_CONV_ID_RE.test(convId) || convId.includes('..')) {
    return null;
  }
  const brainRoot = resolvePath(resolveBrainDir());
  const target = resolvePath(brainRoot, convId, '.system_generated', 'logs');
  if (!target.startsWith(brainRoot + sep)) return null;
  return target;
}

// Fast header peek to filter out subagents and extract first user prompt + live run state
function inspectConversationSummary(convId) {
  const logsDir = getSafeLogsDir(convId);
  if (!logsDir) return null;
  const compactPath = join(logsDir, 'transcript.jsonl');
  if (!existsSync(compactPath)) return null;

  let st;
  try {
    st = statSync(compactPath);
  } catch {
    return null;
  }
  if (st.size === 0) return null;

  let headStr = '';
  let tailStr = '';
  const fd = openSync(compactPath, 'r');
  try {
    const headLen = Math.min(st.size, 8192);
    const headBuf = Buffer.alloc(headLen);
    readSync(fd, headBuf, 0, headLen, 0);
    headStr = headBuf.toString('utf-8');

    const tailLen = Math.min(st.size, 16384);
    const tailBuf = Buffer.alloc(tailLen);
    readSync(fd, tailBuf, 0, tailLen, st.size - tailLen);
    tailStr = tailBuf.toString('utf-8');
  } finally {
    closeSync(fd);
  }

  const firstNl = headStr.indexOf('\n');
  const firstLine = firstNl === -1 ? headStr : headStr.slice(0, firstNl);
  let firstStep;
  try {
    firstStep = JSON.parse(firstLine);
  } catch {
    return null;
  }

  // Subagents start with source: "SYSTEM" / type: "SYSTEM_MESSAGE"
  if (firstStep.source === 'SYSTEM' && firstStep.type === 'SYSTEM_MESSAGE') {
    return null;
  }

  let firstPrompt = '';
  for (const line of headStr.split('\n')) {
    if (!line.trim()) continue;
    try {
      const s = JSON.parse(line);
      if (s.type === 'USER_INPUT' && s.content) {
        firstPrompt = cleanUserText(s.content);
        if (firstPrompt) break;
      }
    } catch {}
  }

  // Judge live working vs idle state from newest step (same rule as built-in swarm_board)
  const tailLines = tailStr.split('\n').filter((l) => l.trim());
  let isWorking = false;
  let latestFocus = '';
  for (let i = Math.max(0, tailLines.length - 8); i < tailLines.length; i++) {
    try {
      const s = JSON.parse(tailLines[i]);
      if (s.type === 'PLANNER_RESPONSE' && Array.isArray(s.tool_calls)) {
        for (const tc of s.tool_calls) {
          if (tc?.name === 'update_focus' && tc.args?.focus) {
            latestFocus = String(tc.args.focus).replace(/^"|"$/g, '');
          }
        }
      }
      if (i === tailLines.length - 1) {
        const ageMs = Date.now() - st.mtimeMs;
        const endedCleanly =
          s.type === 'PLANNER_RESPONSE' &&
          typeof s.content === 'string' &&
          s.content.trim().length > 0 &&
          (!Array.isArray(s.tool_calls) || s.tool_calls.length === 0);
        isWorking = !endedCleanly && ageMs < 5 * 60 * 1000;
      }
    } catch {}
  }

  return {
    id: convId,
    firstPrompt,
    createTime: firstStep.created_at || new Date(st.birthtimeMs || st.mtimeMs).toISOString(),
    updateTime: new Date(st.mtimeMs).toISOString(),
    mtimeMs: Math.round(st.mtimeMs),
    runState: isWorking ? 'RUN_STATE_RUNNING' : 'RUN_STATE_IDLE',
    focus: latestFocus,
  };
}

function listAllSessions({ filterMode = 'amptailor', includeArchived = false } = {}) {
  const brainDir = resolveBrainDir();
  const meta = loadSessionsMeta();
  const entries = existsSync(brainDir) ? readdirSync(brainDir, { withFileTypes: true }) : [];

  // Collect known subagent IDs so we never list background subagents as user threads
  const subagentIds = new Set();
  for (const ent of entries) {
    if (!ent.isDirectory()) continue;
    const subDir = join(brainDir, ent.name, '.system_generated', 'subagents');
    if (existsSync(subDir)) {
      try {
        for (const sf of readdirSync(subDir)) {
          subagentIds.add(sf.replace(/\.json$/i, ''));
        }
      } catch {}
    }
  }

  const all = [];
  for (const ent of entries) {
    if (!ent.isDirectory() || ent.name.startsWith('.') || subagentIds.has(ent.name)) continue;
    const info = inspectConversationSummary(ent.name);
    if (!info) continue;

    const m = meta[ent.name] || {};
    const autoTitle =
      (m.title && m.title.trim()) ||
      (info.firstPrompt ? info.firstPrompt.split('\n')[0].slice(0, 64) : 'Untitled Session');

    all.push({
      id: ent.name,
      title: autoTitle,
      summary: info.firstPrompt.slice(0, 110),
      runState: info.runState,
      focus: info.focus,
      updateTime: info.updateTime,
      createTime: info.createTime,
      mtimeMs: info.mtimeMs,
      isAmpTailor: Boolean(m.isAmpTailor),
      pinned: Boolean(m.pinned),
      archived: Boolean(m.archived),
    });
  }

  // Also include newly registered IDs that haven't flushed a transcript line yet
  for (const [cid, m] of Object.entries(meta)) {
    if (!all.some((x) => x.id === cid) && VALID_CONV_ID_RE.test(cid)) {
      all.push({
        id: cid,
        title: m.title || 'New AmpTailor Session',
        summary: m.summary || 'Waiting for first reply…',
        runState: 'RUN_STATE_IDLE',
        focus: '',
        updateTime: m.updatedAt || new Date().toISOString(),
        createTime: m.createdAt || new Date().toISOString(),
        mtimeMs: 0,
        isAmpTailor: Boolean(m.isAmpTailor),
        pinned: Boolean(m.pinned),
        archived: Boolean(m.archived),
      });
    }
  }

  const ampTailorActiveCount = all.filter((c) => c.isAmpTailor && !c.archived).length;
  const ampTailorArchivedCount = all.filter((c) => c.isAmpTailor && c.archived).length;
  const totalJetskiCount = all.filter((c) => !c.archived).length;
  const runningCount = all.filter((c) => c.isAmpTailor && !c.archived && c.runState === 'RUN_STATE_RUNNING').length;

  const visible = all.filter((c) => {
    if (includeArchived) {
      return c.isAmpTailor && c.archived;
    }
    if (c.archived) return false;
    if (filterMode === 'amptailor' && !c.isAmpTailor) return false;
    return true;
  });

  visible.sort((a, b) => {
    if (a.pinned !== b.pinned) return a.pinned ? -1 : 1;
    return String(b.updateTime).localeCompare(String(a.updateTime));
  });

  return {
    conversations: visible,
    ampTailorActiveCount,
    ampTailorArchivedCount,
    totalJetskiCount,
    runningCount,
  };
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
      if (lineNo === targetLineIdx) return JSON.parse(content.slice(start, end));
      lineNo++;
      start = end + 1;
    }
  } catch {}
  return null;
}

function readTranscript(convId, { maxMessages = 100 } = {}) {
  const logsDir = getSafeLogsDir(convId);
  if (!logsDir) return { messages: [], focus: '', steps: [], activeTools: [], mtimeMs: 0 };
  const compactPath = join(logsDir, 'transcript.jsonl');
  const fullPath = join(logsDir, 'transcript_full.jsonl');
  if (!existsSync(compactPath)) {
    return { messages: [], focus: '', steps: [], activeTools: [], mtimeMs: 0 };
  }

  let st;
  try {
    st = statSync(compactPath);
  } catch {
    return { messages: [], focus: '', steps: [], activeTools: [], mtimeMs: 0 };
  }

  let rawText = '';
  let skippedPrefix = false;
  const MAX_BYTES = 1200 * 1024;
  if (st.size > MAX_BYTES) {
    const fd = openSync(compactPath, 'r');
    try {
      const buf = Buffer.alloc(MAX_BYTES);
      readSync(fd, buf, 0, MAX_BYTES, st.size - MAX_BYTES);
      rawText = buf.toString('utf-8');
      const nl = rawText.indexOf('\n');
      if (nl !== -1) rawText = rawText.slice(nl + 1);
      skippedPrefix = true;
    } finally {
      closeSync(fd);
    }
  } else {
    rawText = readFileSync(compactPath, 'utf-8');
  }

  const lines = rawText.split('\n').filter((l) => l.trim());
  const messages = [];
  let latestFocus = '';
  let latestSteps = [];
  let pendingTools = [];

  for (let i = 0; i < lines.length; i++) {
    let step;
    try {
      step = JSON.parse(lines[i]);
    } catch {
      continue;
    }
    if (step.type === 'USER_INPUT') {
      let raw = step.content || '';
      if (!skippedPrefix && Array.isArray(step.truncated_fields) && step.truncated_fields.includes('content')) {
        const full = readFullLineAt(fullPath, i);
        if (full?.content) raw = full.content;
      }
      const text = cleanUserText(raw);
      if (text) {
        pendingTools = [];
        latestFocus = '';
        messages.push({
          id: `s-${step.step_index ?? i}`,
          role: 'user',
          text,
          createdAt: step.created_at || '',
        });
      }
    } else if (step.type === 'PLANNER_RESPONSE') {
      if (Array.isArray(step.tool_calls)) {
        for (const tc of step.tool_calls) {
          if (!tc?.name) continue;
          if (tc.name === 'update_focus' && tc.args?.focus) {
            latestFocus = String(tc.args.focus).replace(/^"|"$/g, '');
          } else if (tc.name === 'update_steps' && Array.isArray(tc.args?.steps)) {
            latestSteps = tc.args.steps;
          } else {
            const label =
              (tc.args?.toolSummary && String(tc.args.toolSummary).replace(/^"|"$/g, '')) || tc.name;
            pendingTools.push(label);
          }
        }
      }
      let reply = typeof step.content === 'string' ? step.content.trim() : '';
      if (reply && !skippedPrefix && Array.isArray(step.truncated_fields) && step.truncated_fields.includes('content')) {
        const full = readFullLineAt(fullPath, i);
        if (full?.content) reply = full.content.trim();
      }
      if (reply) {
        messages.push({
          id: `s-${step.step_index ?? i}`,
          role: 'assistant',
          text: reply,
          createdAt: step.created_at || '',
          toolsUsed: pendingTools.slice(-5),
        });
        pendingTools = [];
      }
    }
  }

  return {
    messages: messages.slice(-maxMessages),
    focus: latestFocus,
    steps: latestSteps,
    activeTools: pendingTools.slice(-5),
    mtimeMs: Math.round(st.mtimeMs),
  };
}

// ---------------------------------------------------------------------------
// MCP Tools
// ---------------------------------------------------------------------------

const TOOLS = [
  {
    name: 'open_amptailor',
    title: 'AmpTailor',
    description:
      'Open the AmpTailor Studio workspace (full-screen from the Plugins sidebar, or as a 50% studio pane beside any Antigravity conversation).',
    inputSchema: {
      type: 'object',
      properties: {
        conversationId: {
          type: 'string',
          description: 'Optional conversation ID to open.',
        },
      },
    },
    _meta: {
      ui: { resourceUri: APP_URI },
      'com.google.antigravity/ui': {
        entrypoints: [
          { type: 'global', title: 'AmpTailor' },
          { type: 'aux_pane', title: 'AmpTailor' },
        ],
      },
    },
  },
  {
    name: 'list_sessions',
    title: 'List AmpTailor Sessions',
    description: 'List active or archived AmpTailor and Antigravity sessions.',
    inputSchema: {
      type: 'object',
      properties: {
        filterMode: { type: 'string', enum: ['amptailor', 'all'] },
        includeArchived: { type: 'boolean' },
      },
    },
    _meta: { ui: { visibility: ['app'] } },
  },
  {
    name: 'get_session',
    title: 'Get AmpTailor Session Transcript',
    description: 'Read live transcript and status for a session.',
    inputSchema: {
      type: 'object',
      properties: {
        conversationId: { type: 'string' },
        knownMtimeMs: { type: 'number' },
      },
      required: ['conversationId'],
    },
    _meta: { ui: { visibility: ['app'] } },
  },
  {
    name: 'update_session',
    title: 'Update Session Metadata',
    description: 'Register, rename, pin, archive/restore, or tag an Antigravity conversation.',
    inputSchema: {
      type: 'object',
      properties: {
        conversationId: { type: 'string' },
        title: { type: 'string' },
        isAmpTailor: { type: 'boolean' },
        pinned: { type: 'boolean' },
        archived: { type: 'boolean' },
      },
      required: ['conversationId'],
    },
    _meta: { ui: { visibility: ['app'] } },
  },
];

async function callTool(name, args = {}) {
  if (name === 'open_amptailor') {
    const list = listAllSessions({ filterMode: 'amptailor', includeArchived: false });
    const targetId =
      args.conversationId || (list.conversations.length > 0 ? list.conversations[0].id : '');
    const active = targetId
      ? {
          conversation:
            list.conversations.find((c) => c.id === targetId) || { id: targetId, title: 'Session' },
          ...readTranscript(targetId, { maxMessages: 60 }),
        }
      : null;

    return {
      content: [
        {
          type: 'text',
          text: `AmpTailor Studio opened (${list.ampTailorActiveCount} active AmpTailor sessions, ${list.totalJetskiCount} total Antigravity conversations).`,
        },
      ],
      structuredContent: {
        ok: true,
        ...list,
        active,
      },
    };
  }

  if (name === 'list_sessions') {
    const list = listAllSessions({
      filterMode: args.filterMode || 'amptailor',
      includeArchived: Boolean(args.includeArchived),
    });
    return {
      content: [{ type: 'text', text: `Found ${list.conversations.length} sessions.` }],
      structuredContent: { ok: true, ...list },
    };
  }

  if (name === 'get_session') {
    const cid = String(args.conversationId || '').trim();
    const summary = inspectConversationSummary(cid);
    const meta = loadSessionsMeta()[cid] || {};
    if (args.knownMtimeMs && summary && args.knownMtimeMs === summary.mtimeMs) {
      return {
        content: [{ type: 'text', text: 'Unchanged' }],
        structuredContent: {
          ok: true,
          unchanged: true,
          mtimeMs: summary.mtimeMs,
          runState: summary.runState,
          focus: summary.focus,
        },
      };
    }
    const tr = readTranscript(cid, { maxMessages: 90 });
    return {
      content: [{ type: 'text', text: `Loaded transcript for ${cid}` }],
      structuredContent: {
        ok: true,
        unchanged: false,
        conversation: {
          id: cid,
          title:
            meta.title ||
            (summary?.firstPrompt ? summary.firstPrompt.split('\n')[0].slice(0, 64) : 'AmpTailor Session'),
          runState: summary?.runState || 'RUN_STATE_IDLE',
          isAmpTailor: Boolean(meta.isAmpTailor),
          pinned: Boolean(meta.pinned),
          archived: Boolean(meta.archived),
        },
        ...tr,
      },
    };
  }

  if (name === 'update_session') {
    const cid = String(args.conversationId || '').trim();
    if (!VALID_CONV_ID_RE.test(cid)) throw new Error('Invalid conversationId');
    const allMeta = loadSessionsMeta();
    const cur = allMeta[cid] || { createdAt: new Date().toISOString() };
    if (typeof args.title === 'string' && args.title.trim()) cur.title = args.title.trim();
    if (typeof args.isAmpTailor === 'boolean') cur.isAmpTailor = args.isAmpTailor;
    if (typeof args.pinned === 'boolean') cur.pinned = args.pinned;
    if (typeof args.archived === 'boolean') cur.archived = args.archived;
    cur.updatedAt = new Date().toISOString();
    allMeta[cid] = cur;
    saveSessionsMeta(allMeta);
    return {
      content: [{ type: 'text', text: `Updated session ${cid}` }],
      structuredContent: { ok: true, conversationId: cid, meta: cur },
    };
  }

  throw new Error(`Unknown tool: ${name}`);
}

// ---------------------------------------------------------------------------
// MCP JSON-RPC 2.0 over stdio
// ---------------------------------------------------------------------------

function send(msg) {
  process.stdout.write(JSON.stringify(msg) + '\n');
}

const rl = createInterface({ input: process.stdin, terminal: false });
rl.on('line', async (line) => {
  const trimmed = line.trim();
  if (!trimmed) return;
  let req;
  try {
    req = JSON.parse(trimmed);
  } catch {
    return;
  }
  if (req.id === undefined || req.id === null) return;

  try {
    if (req.method === 'initialize') {
      send({
        jsonrpc: '2.0',
        id: req.id,
        result: {
          protocolVersion: req.params?.protocolVersion || '2025-03-26',
          capabilities: { tools: {}, resources: {} },
          serverInfo: { name: 'amptailor-studio', version: '0.1.0' },
        },
      });
      return;
    }
    if (req.method === 'ping') {
      send({ jsonrpc: '2.0', id: req.id, result: {} });
      return;
    }
    if (req.method === 'tools/list') {
      send({ jsonrpc: '2.0', id: req.id, result: { tools: TOOLS } });
      return;
    }
    if (req.method === 'tools/call') {
      try {
        const result = await callTool(req.params?.name, req.params?.arguments || {});
        send({ jsonrpc: '2.0', id: req.id, result });
      } catch (e) {
        send({
          jsonrpc: '2.0',
          id: req.id,
          result: {
            isError: true,
            content: [{ type: 'text', text: e.message }],
            structuredContent: { ok: false, error: e.message },
          },
        });
      }
      return;
    }
    if (req.method === 'resources/list') {
      send({
        jsonrpc: '2.0',
        id: req.id,
        result: {
          resources: [
            {
              uri: APP_URI,
              name: 'AmpTailor Studio',
              mimeType: 'text/html;profile=mcp-app',
              _meta: {
                ui: {
                  prefersBorder: false,
                  csp: {
                    resourceDomains: ['https://fonts.googleapis.com', 'https://fonts.gstatic.com'],
                  },
                },
              },
            },
          ],
        },
      });
      return;
    }
    if (req.method === 'resources/read') {
      if (req.params?.uri !== APP_URI) {
        send({ jsonrpc: '2.0', id: req.id, error: { code: -32602, message: 'Unknown URI' } });
        return;
      }
      send({
        jsonrpc: '2.0',
        id: req.id,
        result: {
          contents: [
            {
              uri: APP_URI,
              mimeType: 'text/html;profile=mcp-app',
              text: readFileSync(APP_HTML_PATH, 'utf-8'),
              _meta: {
                ui: {
                  prefersBorder: false,
                  csp: {
                    resourceDomains: ['https://fonts.googleapis.com', 'https://fonts.gstatic.com'],
                  },
                },
              },
            },
          ],
        },
      });
      return;
    }
    send({ jsonrpc: '2.0', id: req.id, error: { code: -32601, message: 'Method not found' } });
  } catch (err) {
    send({ jsonrpc: '2.0', id: req.id, error: { code: -32603, message: err.message } });
  }
});
