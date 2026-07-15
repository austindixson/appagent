# AppAgent

A macOS-native computer-use runtime for AI agents. AppAgent uses the macOS Accessibility (AX) APIs to expose a structured UI tree and to act on native controls. It is designed for a different job than Playwright: reliable automation of the user's real Mac apps.

## Why AX-first

Pixel-only computer use can fail when a window moves, a display scale changes, an overlay appears, or an element is off-screen. AppAgent exposes semantic role, label, value, bounds, state, identifier, and supported AX actions.

When a control supports `AXPress`, AppAgent can invoke it directly. When an editable control supports `AXValue`, AppAgent can set it without relying on keyboard focus. Coordinate input remains available for canvas apps and controls with incomplete AX metadata.

Use this priority order in an agent:

1. `press` / `set-value` — semantic, focus-independent Accessibility actions.
2. `click --ref` or `click --role --title` — resolved from a fresh AX snapshot.
3. coordinate input — only when AX metadata cannot describe the target.

## Requirements

- macOS 13+
- Swift 5.9+
- Accessibility permission for the terminal or host process that launches `appagent`

Grant permission in System Settings → Privacy & Security → Accessibility to the terminal or host process that launches `appagent`. Verify the exact executable before debugging a failed snapshot:

```sh
swift build -c debug
./.build/debug/appagent doctor
```

Then build or run the normal commands:

## Core CLI

```sh
# Discover regular desktop applications and their PIDs.
appagent list

# Compact agent-friendly snapshot. It shows refs, bounds, state, and AX actions.
appagent dump --name Finder --interactive

# Full structured AX tree.
appagent dump --name Finder --pretty

# Visual observation of a single app window. Requires Screen Recording for the
# launching terminal/app; emits JSON with the PNG path and captured window ID.
appagent capture --name Finder --output /tmp/finder.png

# Semantic activation: preferred for a button/menu/tab/checkbox with AXPress.
# --visual draws a click-through virtual cursor; it never moves the hardware cursor.
appagent act press --name Finder --role AXButton --title "New Folder" --visual
appagent act press --name Finder --ref @e3

# Focus-independent value assignment: preferred for a field with writable AXValue.
appagent act set-value --name Notes --role AXTextArea --value "hello"

# Guarded keyboard input: this fails rather than typing into an unknown control
# if the requested target cannot be focused.
appagent act type-text --name Notes --text "hello" --focus-first

# Coordinate fallback for canvas apps or inaccessible controls.
appagent act click --name Preview --x 400 --y 320
appagent act drag --name Preview --from-x 120 --from-y 200 --to-x 520 --to-y 200
```

Refs are intentionally short-lived: re-dump immediately before any action that matters. App windows and their AX hierarchy can change between turns. `press` also rejects an AX action that the resolved element does not advertise, instead of issuing a blind semantic call.

## Machine protocol

`appagent agent` is a newline-delimited JSON protocol for agent runtimes. It emits `{"type":"ready"}`, accepts one action per line, and returns a fresh AX tree after every non-terminal action. `done` ends the protocol.

```sh
appagent agent --name Finder
```

Examples:

```json
{"action":"dump"}
{"action":"press","role":"AXButton","title":"New Folder"}
{"action":"setValue","role":"AXTextField","title":"Name","value":"project-notes"}
{"action":"click","x":400,"y":320}
{"action":"key","key":"return"}
{"action":"done","message":"Created folder"}
```

Supported protocol actions: `dump`, `press`, `setValue`, `click`, `doubleClick`, `rightClick`, `hover`, `type`, `key`, `scroll`, `drag`, `wait`, and `done`.

## Safety model

AppAgent is a low-level runtime, not a policy engine. The host agent must require user confirmation before irreversible/external effects (sending messages, purchases, deleting data, credential prompts, permission dialogs, or security-sensitive settings). A recommended host policy is:

- allow observation and reversible navigation;
- require confirmation for external side effects;
- never enter secrets programmatically;
- record each action, selected AX element, and post-action snapshot for replay/debugging.

## Development

```sh
swift build -c debug
.build/debug/appagent --help
.build/debug/appagent act --help
```

The project currently has no unit-test target. CI should at minimum run the debug/release build and CLI protocol smoke tests; native AX integration tests need a signed, accessibility-authorized macOS runner.
