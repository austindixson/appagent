# AppAgent Computer-Use Benchmark Plan

## Goal

Demonstrate that AppAgent is better for macOS native-app control, not merely that it can click controls. Measure semantic reliability, recovery, latency, and user disruption against pixel/screenshot-driven computer use.

## Competitors / adapters

- **AppAgent AX**: `dump --interactive`, semantic `press` / `set-value`, then coordinate fallback.
- **Hermes Computer Use / cua-driver**: background desktop driver with screenshot + accessibility tree (SOM) and indexed actions.
- **Codex computer use**: supports background operation; measure its no-focus-steal behavior and record the exact desktop/browser surface and version.
- **Grok Build**: includes a visible virtual cursor; evaluate clarity, latency, and whether the indicator preserves user control. Record its exact model/runtime version.

AppAgent must match both baseline UX expectations: PID-targeted actions must not request foreground activation, and `--visual` must show a click-through virtual cursor for coordinate *and* semantic AX actions.

Keep the controller model, task text, desktop state, network state, and account state identical wherever a runtime permits it. If a competitor cannot drive a local native macOS app, mark the task **unsupported** rather than counting it as a failure.

## Scorecard

Record each trial as JSONL:

```json
{"runtime":"appagent","runtime_version":"<git-sha>","task_id":"finder-create-folder","trial":1,"outcome":"pass","duration_ms":0,"actions":0,"recovery_actions":0,"user_focus_stolen":false,"semantic_actions":0,"coordinate_actions":0,"evidence":"path/to/post-state.json"}
```

Primary metrics:

1. Task success rate (pass / attempted).
2. Median and p95 time to verified postcondition.
3. Median actions and recovery actions.
4. Semantic-action ratio: `AXPress + AXValue` / all mutating actions.
5. Focus-steal rate and real-cursor movement rate.
6. Failure quality: explicit error / safely stopped / silent wrong action.

A task passes only after an independent postcondition check. Screenshots alone are insufficient when an AX value, file-system state, or application document state can be queried.

## Task suites

### A. Native AX controls (AppAgent should win)

1. Finder: create a uniquely named folder, verify it exists.
2. Notes: create a note, set title/body, verify body AXValue.
3. System Settings: navigate to a non-sensitive pane, toggle a reversible display option, restore it.
4. Preview: open the inspector/sidebar and verify the corresponding UI state.
5. Maps: search for a place and verify the result title.

Run each task 20 times under each perturbation:

- window moved;
- window partially occluded;
- alternate display scale;
- app starts with prior focus elsewhere;
- menu/overlay appears between observation and action.

Target: ≥95% success, ≥70% semantic-action ratio, zero silent wrong mutations.

### B. Hybrid / recovery tasks

1. Locate the same AX control after a tree refresh.
2. Handle an expected loading delay using `wait` rather than fixed sleep.
3. Recover after the target window moves between observation and action.
4. Disambiguate duplicate button labels using role, title, identifier, and focus.

Target: ≥90% success, bounded retries, every failed target resolution returns a nonzero error.

### C. Coordinate-only tasks

Use a drawing/canvas surface with deliberately sparse AX metadata:

1. draw a line;
2. select a region;
3. drag an object;
4. scroll/zoom a canvas.

This suite prevents AppAgent from optimizing only for AX-friendly applications. Compare coordinate reliability and visual verification separately from semantic-control performance.

## Required AppAgent telemetry before publication

Add an optional `--trace path.jsonl` mode that writes: timestamp, PID/bundle ID, snapshot hash, requested selector, resolved element identity (role/title/identifier/bounds), supported AX actions, executed action, result code, and post-action snapshot hash. Redact values by default, with explicit opt-in for content capture.

## Release gate

Do not claim superiority overall. Claim a specific, reproducible result only when:

- native AX suite success is statistically reported (20+ trials/task);
- semantic action success exceeds coordinate-only baseline on moved/occluded windows;
- all adapters are version-pinned;
- raw JSONL, task fixtures, and evaluator scripts are published;
- unsupported surfaces are disclosed.
