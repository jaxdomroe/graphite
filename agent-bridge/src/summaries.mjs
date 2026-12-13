// One-line descriptions of tool calls for the transcript and the cards.

import path from 'node:path';

function clip(text, max = 140) {
    const one = String(text ?? '').replace(/\s+/g, ' ').trim();
    return one.length > max ? one.slice(0, max - 1) + '…' : one;
}

function shortPath(file, cwd) {
    if (!file) return '';
    const rel = cwd ? path.relative(cwd, file) : file;
    return rel && !rel.startsWith('..') && !path.isAbsolute(rel) ? rel : file;
}

// Returns { label, detail } where label is a verb and detail the object.
export function describeTool(name, input = {}, cwd = '') {
    switch (name) {
        case 'Read':
            return { label: 'Read', detail: shortPath(input.file_path, cwd) };
        case 'Write':
            return { label: 'Write', detail: shortPath(input.file_path, cwd) };
        case 'Edit':
        case 'MultiEdit':
            return { label: 'Edit', detail: shortPath(input.file_path, cwd) };
        case 'NotebookEdit':
            return { label: 'Edit', detail: shortPath(input.notebook_path, cwd) };
        case 'Bash':
            return { label: 'Run', detail: clip(input.description || input.command) };
        case 'BashOutput':
            return { label: 'Check', detail: 'command output' };
        case 'Glob':
            return { label: 'Find', detail: clip(input.pattern) };
        case 'Grep':
            return { label: 'Search', detail: clip(input.pattern) };
        case 'WebFetch':
            return { label: 'Fetch', detail: clip(input.url) };
        case 'WebSearch':
            return { label: 'Search web', detail: clip(input.query) };
        case 'Task':
        case 'Agent':
            return { label: 'Delegate', detail: clip(input.description || input.prompt) };
        case 'TodoWrite':
            return { label: 'Plan', detail: 'updated the task list' };
        case 'mcp__graphite__set_status':
            return { label: 'Status', detail: `${input.status ?? ''} ${(input.cards ?? []).map((c) => '#' + c).join(' ')}`.trim() };
        case 'mcp__graphite__propose_graph':
            return { label: 'Propose', detail: `${(input.cards ?? []).length} cards` };
        default: {
            const short = name.startsWith('mcp__') ? name.split('__').slice(2).join('__') || name : name;
            const first = Object.values(input).find((v) => typeof v === 'string');
            return { label: short, detail: clip(first ?? '') };
        }
    }
}

// Text the person sees when asked to approve a tool call.
export function permissionDetail(name, input = {}, cwd = '') {
    switch (name) {
        case 'Bash':
            return String(input.command ?? '');
        case 'Write':
            return `${shortPath(input.file_path, cwd)}\n\n${clip(input.content, 600)}`;
        case 'Edit':
        case 'MultiEdit':
            return `${shortPath(input.file_path, cwd)}\n\n- ${clip(input.old_string, 280)}\n+ ${clip(input.new_string, 280)}`;
        default:
            return clip(JSON.stringify(input), 600);
    }
}

export function resultPreview(content) {
    if (typeof content === 'string') return clip(content, 200);
    if (Array.isArray(content)) {
        const text = content
            .filter((c) => c?.type === 'text')
            .map((c) => c.text)
            .join(' ');
        return clip(text, 200);
    }
    return '';
}
