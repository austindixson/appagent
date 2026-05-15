# AppAgent — Plan & Status

## Architecture

```
┌──────────┐    ┌──────────────┐    ┌─────────────────┐
│ LLM/Grok │───▶│ agent_driver │───▶│   appagent CLI  │
│          │◀───│  healing.py  │◀───│  (Swift/SwiftPM)│
└──────────┘    └──────┬───────┘    └────────┬────────┘
                       │                     │
                       ▼                     ▼
               ┌──────────────┐    ┌─────────────────┐
               │ Heuristics   │    │  Target App     │
               │ Store (JSON) │    │  (AXUIElement)  │
               └──────────────┘    └─────────────────┘
```

## CLI Commands

| Command | Description |
|---------|-------------|
| `appagent list` | List running apps (PID, name, bundle ID) |
| `appagent dump --name X` | Full JSON accessibility tree |
| `appagent dump -i --name X` | Interactive snapshot with `@eN` refs |
| `appagent find --name X --role AXButton --center` | Search tree |
| `appagent act click --name X --role AXTextArea` | Semantic click |
| `appagent act click --name X --ref @e3` | Ref-based click |
| `appagent act click --name X --x 100 --y 200` | Coordinate click |
| `appagent act type-text --name X --text "hi"` | Type text |
| `appagent act type-text --name X --text "hi" --focus-first` | Focus then type |
| `appagent act key-press --name X --key n --modifiers command` | Key combo |
| `appagent wait --name X --text "Success" --timeout 10` | Smart wait for text |
| `appagent wait --name X --role AXButton --title "OK"` | Smart wait for element |
| `appagent wait --name X --ms 1000` | Plain sleep |
| `appagent agent --name X` | Stdio agent loop for LLM integration |

All `act` commands support `--visual` for red cursor overlay. All targeting supports `--name` (auto-resolves PID).

## Source Files

```
Sources/appagent/
├── main.swift              # CLI (ArgumentParser): 7 subcommands
├── AccessibilityTree.swift # Full tree dump (recursive AXUIElement)
├── ElementResolver.swift   # Interactive snapshot, @eN refs, semantic resolve, wait
├── Actions.swift           # Virtual cursor: click, type, scroll, drag, keys
└── CursorOverlay.swift     # Visual red circle overlay at action coords

agent_driver.py             # Python: Grok API → appagent agent loop
healing.py                  # Self-healing: outcome log + heuristics store + recovery
e2e_test.py                 # End-to-end test script
```

## Self-Healing System (`healing.py`)

**Outcome Logging** (`~/.appagent/outcomes.jsonl`):
- Every action logged with: timestamp, app, task, action params, result
- Used for learning patterns across sessions

**Heuristics Store** (`~/.appagent/heuristics.json`):
- App-specific knowledge: shortcuts, element mappings, action confidence scores
- Self-modifies based on successes/failures
- Confidence scores track what works per app

**Recovery Engine**:
- When an action fails, generates fallback chains:
  - Click fails → retry with offset → try double-click → try Enter/Space
  - Type fails → clear focus → retry per-char via key events
  - Key combo fails → retry without modifiers → try alternative modifier

**Healing Loop** (`HealingLoop` class):
- Wraps each task: before_action() enhances with heuristics, after_action() logs + learns
- `summarize_learnings()` reports what was learned

## Key Reliability Features (matching agent-browser patterns)

| agent-browser | appagent |
|--------------|----------|
| `snapshot -i` → `@eN` refs | `dump -i` → `@eN` refs |
| `find role button click --name X` | `click --role AXButton --title X` |
| `find text "X" click` | `click --role AXTextArea` then `type-text` |
| `wait --text "X"` | `wait --text "X"` |
| `wait --url "**/page"` | `wait --role AXStaticText --title X` |
| `screenshot --annotate` | `--visual` (real-time cursor overlay) |
| session persistence | heuristics store (learns across sessions) |

## Next
- [ ] Polish agent loop reliability (Grok gets stuck in dump loops)
- [ ] Add healing integration to agent_driver.py (currently standalone)
- [ ] Multi-app parallel sessions
- [ ] Record/playback of interactions
