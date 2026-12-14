#!/usr/bin/env node
// Graphite agent bridge.
//
// Runs agent sessions for the app and streams what the agent does as JSON
// lines. See docs/AGENT_PROTOCOL.md for the message format.

import { createSdkMcpServer, query, tool } from '@anthropic-ai/claude-agent-sdk';
import { z } from 'zod';

import { buildPrompt, SYSTEM_APPEND } from './src/prompts.mjs';
import { listen, log, send } from './src/protocol.mjs';
import { describeTool, permissionDetail, resultPreview } from './src/summaries.mjs';

const VERSION = '0.1.0';
const CATEGORIES = [
    'general', 'interface', 'service', 'logic', 'data', 'ai', 'integration',
    'security', 'messaging', 'infrastructure', 'testing', 'design', 'planning',
];
const WRITE_TOOLS = ['Write', 'Edit', 'MultiEdit', 'NotebookEdit'];

let current = null;             // the run in progress
const pendingPermissions = new Map(); // request id -> resolve

const ok = (text) => ({ content: [{ type: 'text', text }] });

// The app's own tools. Descriptions are deliberately brief: they are sent
// with every request.
function graphiteServer(mode) {
    const tools = [];
    if (mode === 'build' || mode === 'chat') {
        tools.push(
            tool(
                'set_status',
                'Set the status of Graphite cards by number.',
                {
                    cards: z.array(z.number().int()).min(1),
                    status: z.enum(['active', 'done', 'blocked', 'todo']),
                    note: z.string().max(200).optional().describe('Short reason, for blocked'),
                },
                async ({ cards, status, note }) => {
                    send({ t: 'card_status', cards, status, note: note ?? '' });
                    return ok('ok');
                },
            ),
        );
    }
    if (mode === 'plan' || mode === 'map' || mode === 'chat') {
        tools.push(
            tool(
                'propose_graph',
                'Submit a graph plan for the user to review. Links go from prerequisite to dependent card.',
                {
                    summary: z.string().describe('One or two sentences on the plan'),
                    cards: z
                        .array(
                            z.object({
                                key: z.string().describe('Short unique id used by links'),
                                title: z.string(),
                                body: z.string(),
                                category: z.enum(CATEGORIES).optional(),
                            }),
                        )
                        .min(1),
                    links: z.array(z.object({ from: z.string(), to: z.string(), label: z.string().optional() })),
                },
                async (proposal) => {
                    send({ t: 'proposal', proposal });
                    return ok('Submitted. The user will review it in the app.');
                },
            ),
        );
    }
    return createSdkMcpServer({ name: 'graphite', version: VERSION, tools, alwaysLoad: true });
}

function askPermission(toolName, input, { signal, suggestions }, cwd) {
    if (toolName.startsWith('mcp__graphite__')) return Promise.resolve({ behavior: 'allow' });
    const id = `p${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`;
    const { label, detail } = describeTool(toolName, input, cwd);
    send({
        t: 'permission',
        id,
        tool: toolName,
        label,
        summary: detail,
        detail: permissionDetail(toolName, input, cwd),
        canAlways: Array.isArray(suggestions) && suggestions.length > 0,
    });
    return new Promise((resolve) => {
        const finish = (allow, always) => {
            pendingPermissions.delete(id);
            if (allow) resolve({ behavior: 'allow', ...(always && suggestions ? { updatedPermissions: suggestions } : {}) });
            else resolve({ behavior: 'deny', message: 'The user declined this action.' });
        };
        pendingPermissions.set(id, finish);
        signal?.addEventListener('abort', () => {
            if (pendingPermissions.has(id)) {
                send({ t: 'permission_cancelled', id });
                finish(false, false);
            }
        });
    });
}

function forwardStreamEvent(event) {
    switch (event.type) {
        case 'content_block_start': {
            const kind = event.content_block?.type;
            if (kind === 'text' || kind === 'thinking') send({ t: 'block', kind });
            break;
        }
        case 'content_block_delta': {
            const d = event.delta;
            if (d?.type === 'text_delta' && d.text) send({ t: 'text', delta: d.text });
            else if (d?.type === 'thinking_delta' && d.thinking) send({ t: 'thinking', delta: d.thinking });
            break;
        }
        default:
            break;
    }
}

function forwardMessage(message, cwd) {
    switch (message.type) {
        case 'system':
            if (message.subtype === 'init') {
                send({
                    t: 'session',
                    sessionId: message.session_id,
                    model: message.model,
                    cwd: message.cwd,
                    permissionMode: message.permissionMode,
                    toolCount: message.tools?.length ?? 0,
                    servers: (message.mcp_servers ?? []).map((s) => s.name),
                });
            }
            break;
        case 'stream_event':
            if (message.parent_tool_use_id == null) forwardStreamEvent(message.event);
            break;
        case 'assistant': {
            for (const block of message.message?.content ?? []) {
                if (block.type !== 'tool_use') continue;
                const { label, detail } = describeTool(block.name, block.input, cwd);
                send({
                    t: 'tool',
                    id: block.id,
                    name: block.name,
                    label,
                    detail,
                    parent: message.parent_tool_use_id ?? null,
                });
            }
            if (message.error) send({ t: 'error', message: String(message.error) });
            break;
        }
        case 'user': {
            const content = message.message?.content;
            if (!Array.isArray(content)) break;
            for (const block of content) {
                if (block?.type !== 'tool_result') continue;
                send({
                    t: 'tool_done',
                    id: block.tool_use_id,
                    error: Boolean(block.is_error),
                    preview: resultPreview(block.content),
                });
            }
            break;
        }
        case 'tool_progress':
            send({ t: 'tool_progress', id: message.tool_use_id, seconds: message.elapsed_time_seconds });
            break;
        case 'result': {
            const u = message.usage ?? {};
            send({
                t: 'result',
                ok: message.subtype === 'success' && !message.is_error,
                subtype: message.subtype,
                sessionId: message.session_id,
                cost: message.total_cost_usd ?? 0,
                inputTokens: (u.input_tokens ?? 0) + (u.cache_creation_input_tokens ?? 0) + (u.cache_read_input_tokens ?? 0),
                cachedTokens: u.cache_read_input_tokens ?? 0,
                outputTokens: u.output_tokens ?? 0,
                turns: message.num_turns ?? 0,
                durationMs: message.duration_ms ?? 0,
                errors: message.errors ?? [],
            });
            break;
        }
        default:
            break;
    }
}

async function run(command) {
    if (current) {
        send({ t: 'error', message: 'The agent is already working.' });
        return;
    }
    const mode = ['build', 'plan', 'map', 'chat'].includes(command.mode) ? command.mode : 'chat';
    const readOnly = mode === 'plan' || mode === 'map';
    const cwd = command.cwd || process.cwd();
    const permission = ['default', 'acceptEdits', 'bypassPermissions'].includes(command.permission)
        ? command.permission
        : 'default';
    const abortController = new AbortController();

    const options = {
        cwd,
        abortController,
        includePartialMessages: true,
        systemPrompt: { type: 'preset', preset: 'claude_code', append: SYSTEM_APPEND },
        settingSources: ['user', 'project', 'local'],
        thinking: { type: 'adaptive', display: command.showThinking === false ? 'omitted' : 'summarized' },
        mcpServers: { graphite: graphiteServer(mode) },
        // Questions come back as ordinary replies in the chat instead.
        disallowedTools: ['AskUserQuestion', ...(readOnly ? WRITE_TOOLS : [])],
        permissionMode: readOnly ? 'default' : permission,
        canUseTool: (name, input, opts) => askPermission(name, input, opts, cwd),
        env: { ...process.env, ...(command.env ?? {}), CLAUDE_AGENT_SDK_CLIENT_APP: `graphite/${VERSION}` },
        stderr: (data) => log(String(data).trimEnd()),
    };
    if (!readOnly && permission === 'bypassPermissions') options.allowDangerouslySkipPermissions = true;
    if (command.model) options.model = command.model;
    if (command.effort) options.effort = command.effort;
    if (command.resume) options.resume = command.resume;
    if (Array.isArray(command.directories) && command.directories.length) {
        options.additionalDirectories = command.directories;
    }

    const prompt = buildPrompt({
        mode,
        request: command.prompt,
        graph: command.graph,
        scope: Boolean(command.scope),
        folder: Boolean(command.hasFolder),
    });

    const q = query({ prompt, options });
    current = { query: q, abortController, stopTimer: null };
    send({ t: 'started', mode });
    try {
        for await (const message of q) forwardMessage(message, cwd);
    } catch (err) {
        if (!abortController.signal.aborted) send({ t: 'error', message: String(err?.message ?? err) });
    } finally {
        clearTimeout(current?.stopTimer);
        for (const finish of pendingPermissions.values()) finish(false, false);
        current = null;
        send({ t: 'idle' });
    }
}

async function stop() {
    if (!current) return;
    const active = current;
    try {
        await active.query.interrupt();
    } catch {
        // Falls through to the hard stop below.
    }
    // If the run does not wind down promptly, end it outright.
    active.stopTimer = setTimeout(() => active.abortController.abort(), 4000);
}

listen(
    async (command) => {
        switch (command.t) {
            case 'run':
                run(command); // runs in the background; events stream out
                break;
            case 'stop':
                await stop();
                break;
            case 'permission': {
                const finish = pendingPermissions.get(command.id);
                if (finish) finish(Boolean(command.allow), Boolean(command.always));
                break;
            }
            case 'ping':
                send({ t: 'pong' });
                break;
            default:
                send({ t: 'error', message: `Unknown command: ${command.t}` });
        }
    },
    () => {
        current?.abortController.abort();
        process.exit(0);
    },
);

process.on('uncaughtException', (err) => send({ t: 'error', message: String(err?.message ?? err) }));
process.on('unhandledRejection', (err) => send({ t: 'error', message: String(err?.message ?? err) }));

send({ t: 'ready', version: VERSION, node: process.version });
