# Architecture

Graphite is a native macOS app in two layers:

- **The core**, in C++20, holds the graph model, undo, layout, file formats and
  agent runs.
- **The front end**, in Swift with AppKit and SwiftUI, reaches the core
  through a small C interface.

The agent itself runs in a separate Node.js process.

```
src/
  core/              Platform-independent model, no UI code
    Graph            Cards on a grid, links, build order
    Category         Function categories and their colors
    Classifier       Local keyword classifier that picks a card's category
    History          Snapshot undo/redo with coalescing
    Layout           Grid layout: arrange, tidy, compact, insert rows and columns
    PlanText         Compact graph text for the agent; proposal parsing
    Serialization    .graphite files (JSON) and the clipboard format
  agent/             Talking to the agent runtime
    AgentProcess     Child process with JSON lines over pipes
    AgentSession     Transcript, run state, events turned into graph updates
    Environment      Finds Node.js, the bridge, and the login shell's PATH
  document/
    Document         One open graph: edits, undo, proposals under review, agent runs
  capi/              C interface to Document, imported in Swift as GraphiteCore
  app/
    Main/            The executable's entry point (C), which starts GraphiteKit
    Kit/             The app, as the Swift module GraphiteKit
      Model/         DocumentModel and AgentModel mirror the core for the views
      App/           AppModel (open graphs, commands, persistence), Commands, Settings
      Canvas/        BoardView: drawing, gestures, inline card editing; grid geometry
                     and link routing
      Views/         SwiftUI: top bar, toolbars, panels, home screen, palette, settings
      Shell/         App delegate, window, menus, scripted runs
agent-bridge/        Node.js process running the agent (see AGENT_PROTOCOL.md)
tests/               Core, document and app tests (see DEVELOPMENT.md)
```

## Principles

- **The model knows nothing about the UI.** `core/`, `agent/` and `document/`
  build and are tested without the app.
- **A plain C boundary.** Swift calls the core through `graphite_core.h`, so
  the app builds with the Command Line Tools alone and needs no C++ interop.
  The Swift models copy what the views need after each change and never keep
  pointers into the core's data.
- **Every edit goes to the core at once.** Each keystroke in a card and each
  step of a drag updates the document straight away, under a coalescing key.
  A typed word or a whole drag is then one undo step. Undo is by snapshot:
  graphs are small, so each step records the previous graph.
- **One command list.** Every action has an id, a title, a shortcut and a
  group in `Commands.swift`. From it come:
  - the menu bar and the menus in the window's top bar
  - the canvas toolbar actions
  - the command palette
  - the shortcuts window

  A test checks [SHORTCUTS.md](SHORTCUTS.md) against it.
- **Keyboard routing.** Shortcuts with ⌘ or ⌃ go through the menus. Single
  keys are handled by the canvas only while it has focus. While a card or
  field is being edited, the standard editing shortcuts belong to that text,
  and so does ⌘Z. When editing ends, ⌘Z returns to the graph's history.
- **The canvas is a grid.** Every card is the same size and sits in a cell.
  Links run through the gutters between cells and never cross a card. Moving,
  tidying and inserting all work in whole cells.
- **The opened folder stays untouched.** A folder's graph is stored in the
  app's data folder, keyed by the folder's path. Only the agent writes into
  the folder, and only when asked to build.
- **Agent output wakes the main thread.** The process reader thread queues
  messages and signals the app, which drains them on the main thread and
  updates the graph and transcript. Nothing polls while the agent is idle.

## Card colors

Each card's category, and so its color, comes from a local weighted keyword
classifier over its title and body:

- Title words count more than body words.
- Multi-word phrases count more than single words.
- Choosing a category by hand locks it; choosing "Automatic" unlocks it.

Nothing is sent anywhere, and no model is loaded.

## Agent runs

| Mode | What it does | Can change files |
| --- | --- | --- |
| Plan | Proposes a graph for an idea, or a revision of the current one | No |
| Map | Proposes a graph describing the opened folder | No |
| Build | Works through the cards in build order, marking each one active, then done | Yes, in the folder |
| Ask | A conversation about the graph or the project | As permitted |

A proposal is shown in place of the graph for review. From there the person
can:

- replace the graph with it, or add it beside the graph
- discard it
- ask for changes, which describes the proposal rather than the graph to the
  agent

Cards in a revised plan keep the status and color of the cards they replace.

## Data locations

`~/Library/Application Support/Graphite/`

- `settings.json`, `session.json`, `library.json`
- `Workspaces/`: graphs for opened folders
- `Autosave/`: graphs not yet saved to a file
- `Scratch/`: agent working folders for graphs without a folder
