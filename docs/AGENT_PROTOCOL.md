# Agent bridge protocol

Graphite runs the agent in a separate Node.js process, `agent-bridge/bridge.mjs`,
one per open graph, started the first time that graph uses the agent. The app
and the bridge exchange JSON objects, one per line: commands on the bridge's
stdin, events on its stdout. The bridge writes diagnostics to stderr only.

Every message has a `t` field naming its type.

## Commands (app → bridge)

| `t` | Fields | Meaning |
| --- | --- | --- |
| `run` | `mode`, `prompt`, `cwd`, `hasFolder`, `scope`, `graph`?, `model`?, `effort`?, `permission`, `resume`?, `showThinking` | Start a run. `mode` is `build`, `plan`, `map` or `chat`. `graph` is the compact graph text from `plan::describe`. `resume` continues an earlier conversation. |
| `stop` | | Interrupt the current run. The run ends with `idle`. |
| `permission` | `id`, `allow`, `always` | Answer a `permission` event. `always` applies the suggested rule for the rest of the conversation. |
| `ping` | | Answered with `pong`. |

`permission` is `default` (ask before commands and edits), `acceptEdits`, or
`bypassPermissions`. Plan and map runs are read-only whatever is chosen:
file-writing tools are unavailable to them.

## Events (bridge → app)

| `t` | Fields | Meaning |
| --- | --- | --- |
| `ready` | `version`, `node` | The bridge is ready for commands. |
| `started` | `mode` | A run began. |
| `session` | `sessionId`, `model`, `cwd`, `permissionMode`, `toolCount`, `servers` | The conversation id, saved with the graph so it can be resumed. |
| `block` | `kind` | A new `text` or `thinking` block starts. |
| `text` / `thinking` | `delta` | Streamed text of the current block. |
| `tool` | `id`, `name`, `label`, `detail`, `parent` | The agent called a tool. `label` and `detail` are a one-line description. `parent` is set for calls made by a delegated task. |
| `tool_progress` | `id`, `seconds` | A long tool call is still running. |
| `tool_done` | `id`, `error`, `preview` | A tool call finished. |
| `card_status` | `cards`, `status`, `note` | The agent set cards to `active`, `done`, `blocked` or `todo`. |
| `proposal` | `proposal` | A proposed graph: `summary`, `cards` (`key`, `title`, `body`, `category`?) and `links` (`from`, `to`, `label`?). The app shows it for review. Nothing changes until it is accepted. |
| `permission` | `id`, `tool`, `label`, `summary`, `detail`, `canAlways` | The agent wants to use a tool that needs approval. |
| `permission_cancelled` | `id` | A question is no longer pending. |
| `result` | `ok`, `subtype`, `sessionId`, `cost`, `inputTokens`, `cachedTokens`, `outputTokens`, `turns`, `durationMs`, `errors` | Totals for the run. |
| `error` | `message` | Something went wrong. |
| `idle` | | The run ended: no run is in progress. |

## Keeping usage low

The agent runs with the standard coding system prompt and tools, so it works
exactly as it would in a terminal. Graphite adds only:

- a short appended instruction, identical on every request so the prompt
  prefix stays cached across the conversation;
- two small tools, `set_status` and `propose_graph`, offered only in the modes
  that use them;
- the graph itself, in a compact text form, sent with build and plan requests,
  and with questions only when it changed since the agent last saw it.

One conversation per graph is resumed across runs, so earlier context is
reused instead of being sent again.
