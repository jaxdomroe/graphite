// A stand-in for the agent bridge that replays scripted events, so the app's
// side of the protocol can be tested without a model.
import { createInterface } from 'node:readline';

const send = (e) => process.stdout.write(JSON.stringify(e) + '\n');
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
let pendingPermission = null;

async function run(cmd) {
    send({ t: 'started', mode: cmd.mode });
    send({ t: 'session', sessionId: 'fake-session', model: cmd.model ?? 'default', cwd: cmd.cwd });
    send({ t: 'block', kind: 'thinking' });
    send({ t: 'thinking', delta: 'Considering the graph.' });
    send({ t: 'block', kind: 'text' });
    send({ t: 'text', delta: `Mode ${cmd.mode}. ` });
    send({ t: 'text', delta: cmd.graph ? 'Graph received.' : 'No graph.' });
    if (cmd.mode === 'build') {
        const ids = [...String(cmd.graph ?? '').matchAll(/^#(\d+)/gm)].map((m) => Number(m[1]));
        for (const id of ids) {
            send({ t: 'card_status', cards: [id], status: 'active', note: '' });
            send({ t: 'tool', id: `w${id}`, name: 'Write', label: 'Write', detail: `card${id}.txt`, parent: null });
            await wait(20);
            send({ t: 'tool_done', id: `w${id}`, error: false, preview: 'ok' });
            send({ t: 'card_status', cards: [id], status: 'done', note: '' });
        }
    } else if (cmd.mode === 'plan' || cmd.mode === 'map') {
        send({
            t: 'proposal',
            proposal: {
                summary: 'A small plan.',
                cards: [
                    { key: 'db', title: 'User database', body: 'Stores accounts.', category: 'data' },
                    { key: 'api', title: 'Login API', body: 'Authenticates users.' },
                    { key: 'ui', title: 'Sign-in screen', body: 'Form for credentials.' },
                ],
                links: [
                    { from: 'db', to: 'api' },
                    { from: 'api', to: 'ui', label: 'calls' },
                ],
            },
        });
    } else if (cmd.prompt === 'ask permission') {
        send({ t: 'permission', id: 'p1', tool: 'Bash', label: 'Run', summary: 'ls', detail: 'ls -la', canAlways: true });
        const answer = await new Promise((r) => (pendingPermission = r));
        send({ t: 'text', delta: answer ? ' Allowed.' : ' Denied.' });
    }
    send({
        t: 'result', ok: true, subtype: 'success', sessionId: 'fake-session', cost: 0.01,
        inputTokens: 1000, cachedTokens: 500, outputTokens: 100, turns: 1, durationMs: 50, errors: [],
    });
    send({ t: 'idle' });
}

createInterface({ input: process.stdin }).on('line', (line) => {
    const cmd = JSON.parse(line);
    if (cmd.t === 'run') run(cmd);
    else if (cmd.t === 'permission' && pendingPermission) pendingPermission(cmd.allow);
    else if (cmd.t === 'stop') send({ t: 'idle' });
}).on('close', () => process.exit(0));

send({ t: 'ready', version: 'fake' });
