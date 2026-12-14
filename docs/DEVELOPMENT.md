# Development

## Toolchain

The app builds with the Command Line Tools alone; Xcode is not needed. You
need:

- Swift 6 and the macOS 14 SDK or later, from the Command Line Tools
- CMake 3.29 or later, and Ninja
- Node.js 20 or later, to install and run the agent runtime

Debug builds find the agent runtime in `agent-bridge/` in the source tree.
Release builds find it only inside the app, where `scripts/package.sh` puts
it.

## Tests

```sh
ctest --test-dir build --output-on-failure
```

| Suite | Covers |
| --- | --- |
| `core` | Graph model, undo, classifier, grid layout, file formats, plan text |
| `document` | Edits and undo through the C interface; agent runs against a stand-in bridge (`tests/fake_bridge.mjs`) |
| `app` | Grid geometry, link routing, command titles and shortcuts, Markdown, and the Swift document model. Debug builds only |

The `app` suite also checks that [SHORTCUTS.md](SHORTCUTS.md) lists every
shortcut in the command list.

None of the suites start a real agent or reach the network.

## Scripted runs

The unit tests can't see how macOS routes focus, clicks and typing to the
window. For that, drive the real app with a script. Three environment
variables make the app safe to test:

- `GRAPHITE_DATA_DIR` keeps all settings, sessions, autosaves and the list of
  recent graphs in the given folder instead of the user's own.
- `GRAPHITE_SCRIPT` names a script the app plays back, one step every 1/30
  of a second, using real AppKit mouse and keyboard events.
- `GRAPHITE_RESOURCE_DIR` replaces the app's resources folder for the agent
  runtime. The app then runs `agent-bridge/bridge.mjs` from that folder and
  never falls back to the real bridge.

To run the agent against the stand-in bridge, give it a resources folder of
its own. The empty package folder satisfies the app's check that the
runtime is installed:

```sh
mkdir -p /tmp/graphite-res/agent-bridge/node_modules/@anthropic-ai/claude-agent-sdk
cp tests/fake_bridge.mjs /tmp/graphite-res/agent-bridge/bridge.mjs

GRAPHITE_DATA_DIR=/tmp/graphite-run \
GRAPHITE_RESOURCE_DIR=/tmp/graphite-res \
GRAPHITE_SCRIPT=plan.gscript \
    build/src/app/Graphite.app/Contents/MacOS/Graphite
```

The process exits with:

- 0 when every expectation held
- 1 when one failed
- 2 when the script did not finish within two minutes

Coordinates are window points with the origin at the top left. Cards are
numbered from 0 in the order the graph lists them. Lines starting with `#`
are comments.

| Command | Effect |
| --- | --- |
| `wait N` | Lets N steps pass |
| `click X Y`, `dblclick X Y`, `rclick X Y` | Clicks at a point |
| `click-card I`, `dblclick-card I` | Clicks the center of card I |
| `click-cell C R`, `dblclick-cell C R` | Clicks the center of a grid cell |
| `drag X1 Y1 X2 Y2 [shift]` | Drags with the left button |
| `drag-card I C R [shift]` | Drags card I to a cell; with `shift`, links it to the card there |
| `drag-cells C1 R1 C2 R2 [shift]` | Drags from one cell's center to another's |
| `type TEXT` | Types the text key by key |
| `key NAME [cmd] [shift] [alt] [ctrl]` | Presses `return`, `tab`, `space`, `delete`, `escape`, an arrow, or a character |
| `command TITLE` | Runs a command by its title, e.g. `command Tidy Up` |
| `appearance system\|light\|dark` | Changes the appearance setting |
| `resize W H` | Sets the window's content size and centers it |
| `open PATH` | Opens a .graphite file |
| `snapshot PATH` | Captures the app's window to a PNG |
| `expect-cards N`, `expect-links N`, `expect-selected N` | Checks a count |
| `expect-card-title I TEXT`, `expect-card-notes I TEXT` | Checks a card's text |
| `expect-card-cell I C R` | Checks a card's cell |
| `expect-editing yes\|no` | Checks whether a card is being edited |
| `expect-home yes\|no` | Checks whether the home screen is showing |
| `quit` | Saves and exits with the result |

A short example:

```
resize 1280 800
command New Graph
type Login API
key escape
expect-card-title 0 Login API
key tab
expect-cards 2
expect-links 1
quit
```
