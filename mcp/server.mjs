#!/usr/bin/env node
/**
 * AmpTailor Studio — Official MCP App Server (`global` + `aux_pane`)
 *
 * Connects to AmpTailor's own `amptailor/studio` sidecar (`studio_endpoint.json`)
 * so that even in Full-Screen `global` view (where host iframe `ui/message` is omitted),
 * clicking `+ New Conversation`, sending prompts, renaming, pinning, and
 * archiving all execute 100% on the real Antigravity harness (`ConversationService`
 * + `agentapi send-message --as-user`), strictly scoped to AmpTailor-created sessions.
 */

import { existsSync, mkdirSync, readFileSync } from 'node:fs';
import { request as httpRequest } from 'node:http';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const APP_URI = 'ui://amptailor/app.html';
const APP_HTML_PATH = join(__dirname, 'app.html');
const ENDPOINT_FILE = join(
  homedir(),
  '.gemini',
  'antigravity',
  'sidecar_data',
  'amptailor',
  'studio',
  'data',
  'studio_endpoint.json'
);

let pluginDataDir = join(homedir(), '.gemini', 'antigravity', 'plugin_data', 'amptailor');
for (const arg of process.argv.slice(2)) {
  if (arg.startsWith('--data_dir=')) {
    pluginDataDir = arg.slice('--data_dir='.length);
  }
}
try {
  mkdirSync(pluginDataDir, { recursive: true });
} catch {}

function readSidecarEndpoint() {
  if (!existsSync(ENDPOINT_FILE)) {
    throw new Error('AmpTailor Studio is starting up…');
  }
  const parsed = JSON.parse(readFileSync(ENDPOINT_FILE, 'utf-8'));
  if (!parsed || !parsed.port) {
    throw new Error('AmpTailor Studio is starting up…');
  }
  return parsed;
}

function callSidecarOnce(method, pathWithQuery, bodyObj = null) {
  const { port, token } = readSidecarEndpoint();
  const bodyStr = bodyObj ? JSON.stringify(bodyObj) : '';
  const headers = {
    'Content-Type': 'application/json',
  };
  if (token) {
    headers['X-Sidecar-Token'] = token;
  }
  if (method !== 'GET') {
    headers['Content-Length'] = Buffer.byteLength(bodyStr);
  }

  return new Promise((resolve, reject) => {
    const req = httpRequest(
      {
        hostname: '127.0.0.1',
        port,
        path: pathWithQuery,
        method,
        headers,
        timeout: 38000,
      },
      (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          const raw = Buffer.concat(chunks).toString('utf-8');
          if (res.statusCode >= 200 && res.statusCode < 300) {
            try {
              resolve(raw.trim() ? JSON.parse(raw) : { ok: true });
            } catch (e) {
              reject(new Error(`Invalid JSON from sidecar: ${e.message}`));
            }
          } else {
            reject(new Error(`Sidecar HTTP ${res.statusCode}: ${raw.slice(0, 260)}`));
          }
        });
      }
    );
    req.on('timeout', () => req.destroy(new Error('Sidecar request timed out')));
    req.on('error', reject);
    if (method !== 'GET' && bodyStr) {
      req.write(bodyStr);
    }
    req.end();
  });
}

async function callSidecar(method, pathWithQuery, bodyObj = null) {
  try {
    return await callSidecarOnce(method, pathWithQuery, bodyObj);
  } catch (err) {
    // One short retry in case the sidecar just restarted on a fresh port
    await new Promise((r) => setTimeout(r, 450));
    return await callSidecarOnce(method, pathWithQuery, bodyObj);
  }
}

// ---------------------------------------------------------------------------
// MCP Tools
// ---------------------------------------------------------------------------

const TOOLS = [
  {
    name: 'open_amptailor',
    title: 'AmpTailor',
    description:
      'Open the full-screen AmpTailor Studio workspace (left conversation history rail + 50% live Antigravity conversation + 50% Workbench Stage).',
    inputSchema: {
      type: 'object',
      properties: {
        conversationId: {
          type: 'string',
          description: 'Optional AmpTailor-created conversation ID to focus immediately.',
        },
      },
    },
    _meta: {
      ui: { resourceUri: APP_URI },
      'com.google.antigravity/ui': {
        entrypoints: [
          { type: 'global', title: 'AmpTailor' },
          { type: 'aux_pane', title: 'AmpTailor', hideFloatingComposer: true },
        ],
      },
    },
  },
  {
    name: 'list_models',
    title: 'List Available Models & Effort Levels',
    description: 'Fetch live Antigravity model families and thinking-effort variants.',
    inputSchema: { type: 'object', properties: {} },
    _meta: { ui: { visibility: ['app'] } },
  },
  {
    name: 'list_sessions',
    title: 'List AmpTailor Conversations',
    description: 'List active or archived AmpTailor conversations.',
    inputSchema: {
      type: 'object',
      properties: {
        includeArchived: { type: 'boolean' },
      },
    },
    _meta: { ui: { visibility: ['app'] } },
  },
  {
    name: 'get_session',
    title: 'Get Conversation & Live Transcript',
    description: 'Fetch runState, focus, steps, pendingQuestion, and live transcript messages for a conversation.',
    inputSchema: {
      type: 'object',
      properties: {
        conversationId: { type: 'string' },
        knownMtimeMs: { type: 'number' },
        knownRunState: { type: 'string' },
        knownAskKey: { type: 'string' },
      },
      required: ['conversationId'],
    },
    _meta: { ui: { visibility: ['app'] } },
  },
  {
    name: 'create_session',
    title: 'Start New AmpTailor Conversation',
    description:
      'Create a brand-new native Antigravity conversation through AmpTailor with dedicated session side-data.',
    inputSchema: {
      type: 'object',
      properties: {
        title: { type: 'string' },
        initialMessage: { type: 'string' },
        model: { type: 'string' },
        sideData: { type: 'object' },
      },
    },
    _meta: { ui: { visibility: ['app'] } },
  },
  {
    name: 'send_message',
    title: 'Send User Message to Antigravity Conversation',
    description: 'Send a real user turn into an Antigravity conversation via agentapi --as-user.',
    inputSchema: {
      type: 'object',
      properties: {
        conversationId: { type: 'string' },
        message: { type: 'string' },
        model: { type: 'string' },
      },
      required: ['conversationId', 'message'],
    },
    _meta: { ui: { visibility: ['app'] } },
  },
  {
    name: 'update_session',
    title: 'Update AmpTailor Conversation Metadata',
    description: 'Rename, pin, archive/restore, or update side-data for an AmpTailor-created conversation.',
    inputSchema: {
      type: 'object',
      properties: {
        conversationId: { type: 'string' },
        title: { type: 'string' },
        pinned: { type: 'boolean' },
        archived: { type: 'boolean' },
        sideData: { type: 'object' },
      },
      required: ['conversationId'],
    },
    _meta: { ui: { visibility: ['app'] } },
  },
  {
    name: 'answer_question',
    title: 'Answer Interactive Question',
    description: 'Submit selected options, write-in response, skip, or cancel for a pending question.',
    inputSchema: {
      type: 'object',
      properties: {
        conversationId: { type: 'string' },
        trajectoryId: { type: 'string' },
        stepIndex: { type: 'number' },
        cancelled: { type: 'boolean' },
        responses: {
          type: 'array',
          items: {
            type: 'object',
            properties: {
              question: { type: 'string' },
              isMultiSelect: { type: 'boolean' },
              options: {
                type: 'array',
                items: {
                  type: 'object',
                  properties: {
                    id: { type: 'string' },
                    text: { type: 'string' },
                  },
                },
              },
              selectedOptionIds: {
                type: 'array',
                items: { type: 'string' },
              },
              writeInResponse: { type: 'string' },
              skipped: { type: 'boolean' },
            },
          },
        },
      },
      required: ['conversationId'],
    },
    _meta: { ui: { visibility: ['app'] } },
  },
  {
    name: 'bench_action',
    title: 'Universal 1 MΩ Guitar Bench Action',
    description:
      'Execute Universal 1 MΩ Guitar Bench Check operations (bootstrap devices/steps, create session, speak talkback, start/poll/cancel live DI capture, score Best-of-3 session, or load saved scorecard).',
    inputSchema: {
      type: 'object',
      properties: {
        action: {
          type: 'string',
          enum: [
            'bootstrap',
            'lookup_specs',
            'create_guitar',
            'update_guitar',
            'delete_guitar',
            'select_guitar',
            'guitar_detail',
            'bind_conversation_guitar',
            'create_session',
            'prepare_retest',
            'resolve_run',
            'speak',
            'capture_start',
            'capture_status',
            'capture_cancel',
            'capture_finish',
            'score',
            'load',
          ],
        },
        payload: { type: 'object' },
      },
      required: ['action'],
    },
    _meta: { ui: { visibility: ['app'] } },
  },
];

async function handleToolCall(name, args = {}) {
  if (name === 'open_amptailor') {
    try {
      const [list, modelsCatalog] = await Promise.all([
        callSidecar('GET', '/api/conversations?archived=0'),
        callSidecar('GET', '/api/models'),
      ]);
      const validConvs = Array.isArray(list.conversations) ? list.conversations : [];
      const requestedId =
        typeof args.conversationId === 'string' &&
        validConvs.some((c) => c.id === args.conversationId)
          ? args.conversationId
          : '';
      const targetId = requestedId || (validConvs.length > 0 ? validConvs[0].id : '');
      let active = null;
      if (targetId) {
        const fetched = await callSidecar(
          'GET',
          `/api/conversation?id=${encodeURIComponent(targetId)}&knownMtime=0`
        );
        if (fetched && fetched.ok) {
          active = fetched;
        }
      }
      return {
        content: [
          {
            type: 'text',
            text: `AmpTailor Studio ready (${list.ampTailorActiveCount ?? 0} AmpTailor conversations).`,
          },
        ],
        structuredContent: {
          ok: true,
          ...list,
          modelsCatalog,
          active,
        },
      };
    } catch (err) {
      return {
        content: [{ type: 'text', text: `AmpTailor Studio opened (${err.message})` }],
        structuredContent: { ok: false, error: err.message, conversations: [] },
      };
    }
  }

  if (name === 'list_models') {
    const data = await callSidecar('GET', '/api/models');
    return {
      content: [{ type: 'text', text: `Loaded ${data.families?.length ?? 0} model families.` }],
      structuredContent: data,
    };
  }

  if (name === 'list_sessions') {
    const arch = args.includeArchived ? '1' : '0';
    const data = await callSidecar('GET', `/api/conversations?archived=${arch}`);
    return {
      content: [{ type: 'text', text: `Listed ${data.conversations?.length ?? 0} AmpTailor conversations.` }],
      structuredContent: data,
    };
  }

  if (name === 'get_session') {
    const qs = new URLSearchParams({
      id: String(args.conversationId || ''),
      knownMtime: String(args.knownMtimeMs || 0),
      knownRunState: String(args.knownRunState || ''),
      ...(typeof args.knownAskKey === 'string' && args.knownAskKey
        ? { knownAskKey: args.knownAskKey }
        : {}),
    });
    const data = await callSidecar('GET', `/api/conversation?${qs.toString()}`);
    return {
      content: [{ type: 'text', text: data.unchanged ? 'Unchanged' : 'Loaded conversation' }],
      structuredContent: data,
    };
  }

  if (name === 'create_session') {
    const data = await callSidecar('POST', '/api/conversations/create', {
      title: args.title || '',
      initialMessage: args.initialMessage || '',
      model: args.model || 'default',
      ...(args.sideData && typeof args.sideData === 'object' ? { sideData: args.sideData } : {}),
    });
    return {
      content: [{ type: 'text', text: `Created conversation ${data.conversation?.id || ''}` }],
      structuredContent: data,
    };
  }

  if (name === 'send_message') {
    const data = await callSidecar('POST', '/api/conversations/send', {
      conversationId: args.conversationId,
      message: args.message,
      model: args.model || 'default',
    });
    return {
      content: [{ type: 'text', text: 'Sent user turn to Antigravity harness.' }],
      structuredContent: data,
    };
  }

  if (name === 'update_session') {
    const data = await callSidecar('POST', '/api/conversations/update', {
      conversationId: args.conversationId,
      ...(typeof args.title === 'string' ? { title: args.title } : {}),
      ...(typeof args.pinned === 'boolean' ? { pinned: args.pinned } : {}),
      ...(typeof args.archived === 'boolean' ? { archived: args.archived } : {}),
      ...(args.sideData && typeof args.sideData === 'object' ? { sideData: args.sideData } : {}),
    });
    return {
      content: [{ type: 'text', text: 'Updated AmpTailor conversation.' }],
      structuredContent: data,
    };
  }

  if (name === 'answer_question') {
    const data = await callSidecar('POST', '/api/conversations/answer', {
      conversationId: args.conversationId,
      ...(typeof args.trajectoryId === 'string' ? { trajectoryId: args.trajectoryId } : {}),
      ...(typeof args.stepIndex === 'number' ? { stepIndex: args.stepIndex } : {}),
      cancelled: Boolean(args.cancelled),
      responses: Array.isArray(args.responses) ? args.responses : [],
    });
    return {
      content: [{ type: 'text', text: 'Submitted question response.' }],
      structuredContent: data,
    };
  }

  if (name === 'bench_action') {
    const act = String(args.action || '');
    const p = args.payload && typeof args.payload === 'object' ? args.payload : {};
    let data;
    if (act === 'bootstrap') {
      data = await callSidecar('GET', '/api/bench/bootstrap');
    } else if (act === 'lookup_specs') {
      data = await callSidecar('POST', '/api/guitars/lookup-specs', p);
    } else if (act === 'create_guitar') {
      data = await callSidecar('POST', '/api/guitars/create', p);
    } else if (act === 'update_guitar') {
      data = await callSidecar('POST', '/api/guitars/update', p);
    } else if (act === 'delete_guitar') {
      data = await callSidecar('POST', '/api/guitars/delete', p);
    } else if (act === 'select_guitar') {
      data = await callSidecar('POST', '/api/guitars/select', p);
    } else if (act === 'guitar_detail') {
      const qs = new URLSearchParams({ guitarId: String(p.guitarId || '') });
      data = await callSidecar('GET', `/api/guitars/detail?${qs.toString()}`);
    } else if (act === 'bind_conversation_guitar') {
      data = await callSidecar('POST', '/api/conversations/guitar', p);
    } else if (act === 'create_session') {
      data = await callSidecar('POST', '/api/bench/session/create', p);
    } else if (act === 'prepare_retest') {
      data = await callSidecar('POST', '/api/bench/run/prepare-retest', p);
    } else if (act === 'resolve_run') {
      data = await callSidecar('POST', '/api/bench/run/resolve', p);
    } else if (act === 'speak') {
      data = await callSidecar('POST', '/api/bench/speak', p);
    } else if (act === 'capture_start') {
      data = await callSidecar('POST', '/api/bench/capture/start', p);
    } else if (act === 'capture_status') {
      data = await callSidecar('GET', '/api/bench/capture/status');
    } else if (act === 'capture_cancel') {
      data = await callSidecar('POST', '/api/bench/capture/cancel', p);
    } else if (act === 'capture_finish') {
      data = await callSidecar('POST', '/api/bench/capture/finish', p);
    } else if (act === 'score') {
      data = await callSidecar('POST', '/api/bench/score', p);
    } else if (act === 'load') {
      const qs = new URLSearchParams({
        runId: String(p.runId || ''),
        ...(p.guitarId ? { guitarId: String(p.guitarId) } : {}),
      });
      data = await callSidecar('GET', `/api/bench/load?${qs.toString()}`);
    } else {
      throw new Error(`Unknown bench_action: ${act}`);
    }
    return {
      content: [{ type: 'text', text: `Bench action '${act}' completed.` }],
      structuredContent: data,
    };
  }

  throw new Error(`Unknown tool: ${name}`);
}

// ---------------------------------------------------------------------------
// JSON-RPC 2.0 MCP Server over stdio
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
          serverInfo: { name: 'amptailor-studio', version: '0.3.0' },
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
        const result = await handleToolCall(req.params?.name, req.params?.arguments || {});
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
