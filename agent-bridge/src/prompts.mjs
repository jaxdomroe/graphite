// Text sent to the model. Kept short on purpose: everything here is paid for
// on every request, and the standard coding prompt already carries the
// working rules. The appended system text is identical for every run so the
// prompt prefix stays cacheable across a session.

export const SYSTEM_APPEND = `You are working inside Graphite, a visual planning app. The user's plan is a graph of cards (components or steps). A link "A>B" means A comes before B (B depends on A). Card numbers like #3 refer to the graph shown in the user's message.
- Building: call set_status to mark a card "active" when you start it and "done" when it is finished and checked; "blocked" with a one-line note if you cannot finish it. Work in the listed order.
- Planning: call propose_graph with the whole proposed graph; the user reviews it before anything changes. Titles 2-5 words; bodies say what the piece does and what "done" means, in 1-4 short sentences. Use as many cards as the work needs, no more.`;

function graphSection(graphText) {
    return graphText ? `\n\n${graphText}` : '';
}

// The user message for each kind of run.
export function buildPrompt({ mode, request, graph, scope, folder }) {
    const extra = request?.trim() ? `\n\nAdditional instructions: ${request.trim()}` : '';
    switch (mode) {
        case 'build':
            return (
                (scope
                    ? 'Build the selected cards of this graph, in the listed order.'
                    : 'Build this graph, in the listed order.') +
                ' Cards marked (done) are finished: skip them unless later work needs a change.' +
                graphSection(graph) +
                extra
            );
        case 'plan': {
            const base = graph
                ? 'Revise the plan below as requested and submit the complete revised graph with propose_graph.'
                : 'Plan this as a graph and submit it with propose_graph.';
            const where = folder
                ? ' Look at the working folder first if it helps the plan. Do not change any files.'
                : ' Do not create or change any files.';
            return `${base}${where}\n\nRequest: ${request?.trim() || '(none given)'}${graphSection(graph)}`;
        }
        case 'map':
            return (
                'Map the project in the working folder as a graph of its main components and how they depend on each other, ' +
                'and submit it with propose_graph. Read what you need; do not change any files.' +
                extra
            );
        default:
            return (request ?? '') + graphSection(graph);
    }
}
