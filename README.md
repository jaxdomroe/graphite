# Graphite

Graphite is a macOS app for designing a system as a graph of cards and having
an AI agent build it. Draw the components and the order they depend on, or
describe an idea and get a plan to review. Then let the agent work through it
card by card, and watch each card turn from to-do to in progress to done.

It works for any kind of project, not just code. You can also use it purely
for planning, without the agent.

## Features

- **Cards on a grid.** Every card is the same size and sits in a grid cell,
  so graphs stay tidy. Links run between the cards and never cross one.
- **Write on the card.** Type straight onto a card: press Return or
  double-click to edit its title and notes in place.
- **Automatic colors.** A local classifier reads each card and colors it by
  function: interface, service, data, security, testing, and more. Pick a
  category yourself to override it.
- **Fast linking.** You can:
  - ⇧-drag from one card to another
  - drag from a card's edge handle
  - press Tab to add a connected card
  - select several cards and press ⌘L to chain them
- **Plan with AI.** Describe an idea and get a proposed graph. Review it in
  place. Replace your graph with it, add it beside your graph, discard it,
  or ask for changes.
- **Build with AI.** The agent works through the cards in dependency order
  and marks each one in progress, then done (or blocked, with a reason). The
  transcript shows its thinking, tool calls and questions as they happen.
- **Folders without clutter.** Open any folder and plan or build there.
  Graphite stores its own files in its data directory, never in your folder.
- **Your choice of model, effort and permissions** for each graph: ask before
  each command, auto-approve edits, or allow everything.
- **Also:**
  - undo for everything
  - a home screen with all your graphs, shown at every launch
  - several graphs open in tabs
  - a command palette (⌘K)
  - light and dark appearance that follows the system
  - autosave, with open graphs restored as tabs

See [docs/SHORTCUTS.md](docs/SHORTCUTS.md) for the full shortcut list.

## Requirements

- macOS 14 or later
- To build: the Command Line Tools (Swift 6), CMake 3.29 or later, and Ninja
- Node.js 20 or later for the agent (found automatically, or set in Settings)
- A signed-in agent account: the agent uses the same credentials as the
  command-line coding agent (`claude` login, or `ANTHROPIC_API_KEY`)

## Building

```sh
scripts/build.sh            # debug build and tests, in build/
scripts/run.sh              # build and open the app
scripts/build.sh release    # optimized build, in build-release/
scripts/package.sh          # release app with the agent runtime, zipped to dist/
```

The first build installs the agent runtime's packages in `agent-bridge/`.

### Tests

```sh
ctest --test-dir build --output-on-failure
```

The tests cover the graph model, undo, layout and file formats, and agent
runs against a stand-in bridge. They also cover the app's link routing and
commands. None of them reach the network.

To drive the real app with scripted mouse and keyboard input, see
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Documentation

- [Architecture](docs/ARCHITECTURE.md)
- [Development and scripted runs](docs/DEVELOPMENT.md)
- [Agent bridge protocol](docs/AGENT_PROTOCOL.md)
- [Keyboard shortcuts](docs/SHORTCUTS.md)

## Branches

`development` is where work is integrated; features are developed on
`feature/*` branches and merged into it. `master` holds releases only.

## Third-party components

nlohmann/json (MIT), in `third_party/json`. Its copyright and license
notice are at the top of `json.hpp`. The agent runtime's packages are listed
in `agent-bridge/package.json`.

## License

Graphite is released under the [MIT License](LICENSE).
