// JSON-lines transport between the app and this process.
//
// stdin carries one command per line from the app; stdout carries one event
// per line back. Nothing else may write to stdout, so diagnostics go to stderr.

import { createInterface } from 'node:readline';

export function send(event) {
    process.stdout.write(JSON.stringify(event) + '\n');
}

export function log(message) {
    process.stderr.write(`[bridge] ${message}\n`);
}

// Calls onCommand for every well-formed line; onClose when the app goes away.
export function listen(onCommand, onClose) {
    const lines = createInterface({ input: process.stdin, crlfDelay: Infinity });
    lines.on('line', (line) => {
        const text = line.trim();
        if (!text) return;
        let command;
        try {
            command = JSON.parse(text);
        } catch {
            send({ t: 'error', message: 'Malformed command from app.' });
            return;
        }
        Promise.resolve()
            .then(() => onCommand(command))
            .catch((err) => send({ t: 'error', message: String(err?.message ?? err) }));
    });
    lines.on('close', onClose);
}
