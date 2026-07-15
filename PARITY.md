# Computer-Use Parity Matrix

Last updated: 2026-07-15. This is a capability matrix, not a benchmark result.

## Evidence standard

- **Implemented + live-checked** — behavior exercised against the Desktop AppAgent binary on this Mac.
- **Implemented** — present in AppAgent source/build but not yet covered by a native integration test.
- **Documented** — stated in the installed Hermes Computer Use skill.
- **Product-observed** — behavior supplied by the user; version/surface should be captured before publishing an external comparison.
- **Unknown** — do not infer a capability from marketing or a model name.

OpenAI’s current computer-use guide documents screenshot-driven computer interaction through a built-in Responses API tool or custom browser/desktop harness, and recommends an isolated browser/VM plus human review for high-impact actions. It does not, by itself, establish a particular Codex desktop-app capability: https://platform.openai.com/docs/guides/tools-computer-use

| Capability | AppAgent | Hermes / cua-driver | Codex computer use | Grok Build computer use |
|---|---|---|---|---|
| Native macOS Accessibility API | **Implemented + live-checked** | Documented AX capture/index surface | Unknown / surface-dependent | Unknown |
| Cross-platform desktop support | macOS only | Documented: macOS, Windows, Linux | Surface-dependent | Unknown |
| Target a specific app/process | **Implemented + live-checked** (`--name` / `--pid`) | Documented app-scoped capture/action | Product-observed background use; exact target contract needs version pinning | Unknown |
| Background / no foreground request | **Implemented**: PID-posted CGEvents and AX calls do not request activation | Documented background driver; `focus_app` defaults not to raise | **Product-observed**: background use | Unknown |
| Hardware cursor stays put | **Implemented** | Documented | Product-observed background use does not establish this independently | Unknown |
| Visible agent cursor | **Implemented + live-checked**: opt-in, click-through ring via `--visual` | Documented tinted agent cursor | Unknown | **Product-observed**: visible virtual cursor |
| Cursor covers semantic AX action | **Implemented + live-checked**: press and set-value render at resolved center | Direct AX dispatch undocumented | Unknown | Unknown |
| Screenshot observation | **Implemented**, requires Screen Recording (`capture --name/--pid`) | Documented `vision` / `som` capture | **Documented**: can view screen content and take screenshots | Unknown |
| Structured AX tree | **Implemented + live-checked** | Documented `ax` / `som` capture | Not documented publicly | Unknown |
| Screenshot + AX/SOM element overlay | Separate PNG + AX snapshot; no composited overlay yet | Documented SOM screenshot and indexed AX tree | Not documented publicly | Unknown |
| Stable element index / stale-index rejection | Snapshot refs only; no freshness token yet | Documented opaque element tokens and explicit stale rejection | Unknown | Unknown |
| Semantic AX action discovery | **Implemented + live-checked** (`actions`, including `AXPress`) | AX action exposure undocumented | Unknown | Unknown |
| Direct semantic activation | **Implemented + live-checked** (`AXUIElementPerformAction`) | Indexed click documented; direct AX action undocumented | Unknown | Unknown |
| Focus-independent field assignment | **Implemented** (`AXValue`) | Unknown | Unknown | Unknown |
| Coordinate click / double / right click / hover | **Implemented** | Documented | Unknown | Unknown |
| Keyboard / Unicode typing | **Implemented**; needs native editor fixture coverage | Documented type/key actions | Unknown | Unknown |
| Scroll / drag | **Implemented** | Documented | Unknown | Unknown |
| Post-action observation / verification | Manual follow-up snapshot only | Documented `capture_after` | Unknown | Unknown |
| Trace / replay / video | No — current gap | Recording/replay is available in cua-driver skill pack | Unknown | Unknown |
| Explicit ambiguity / stale target protection | Partial: focused preference, but duplicates can resolve first | Documented stale-token rejection | Unknown | Unknown |
| Safety guardrails | TCC and explicit selector/coordinate input; needs policy layer | Documented restrictions for secrets, payments, permissions, and destructive OS shortcuts | Surface-dependent | Unknown |
| Planner/model portability | **Implemented** JSONL protocol; no model lock-in | Any tool-capable model | OpenAI product surface | xAI product surface |

## Product-specific clarification: Codex desktop vs Codex CLI

OpenAI now documents the relevant product surface precisely: **ChatGPT Desktop’s Work/Codex Computer Use plugin** can see and operate approved macOS GUIs (windows, menus, keyboard/clipboard input, clicking, typing, and navigation) and can run a scoped macOS task **in the background while the user works elsewhere**. This is not a claim about the Codex CLI or IDE extension, which are separate terminal/repository automation surfaces.

It requires Screen Recording and Accessibility permissions, per-app approval, and is unavailable for Terminal/ChatGPT control, admin authentication, or macOS permission dialogs. Background/locked operation remains permission- and approval-scoped. Primary source: https://learn.chatgpt.com/docs/computer-use

Grok Build’s public documentation currently describes a mouse-interactive terminal TUI, background tasks, shell/file/MCP tools, and ACP/headless modes—but not a supplied desktop computer-use, screenshot, click/type, or virtual-cursor tool. The visible Grok cursor in this comparison remains a user-provided product observation pending a version-pinned primary source. Sources: https://docs.x.ai/build/overview and https://docs.x.ai/build/settings/reference

## What AppAgent can win on

1. **Semantic macOS action path.** Resolve an AX control, inspect its supported actions, invoke `AXPress` or set `AXValue`, then verify. This avoids visual coordinate drift for native controls.
2. **Targeted coexistence.** Actions are addressed to a PID rather than asking the automation runner to take over the user’s active desktop.
3. **Transparent operation.** `--visual` makes coordinate and semantic actions visible without moving the user’s physical pointer or intercepting clicks.
4. **Vendor-neutral actuator.** A Codex, Hermes, Grok, local model, or scripted planner can use the same JSONL runtime.

## Gaps that prevent a broad “better than all” claim

1. No screenshot capture or combined screenshot+AX/SOM observation.
2. No snapshot generation, opaque target token, or stale-target rejection.
3. No automatic postcondition capture, action trace, replay, or video.
4. No policy engine matching mature computer-use safety behavior.
5. No published, version-pinned trial data against Codex or Grok Build.

## Fast path for common interactions

1. Snapshot the target app.
2. Resolve by stable selector: identifier → role/title → bounds/ancestry fallback.
3. Prefer `AXPress` / `AXValue`.
4. Only then use PID-targeted coordinate input.
5. Re-snapshot and assert a declared postcondition.
6. Emit a trace record for every mutation.

Current AppAgent has steps 1–4. The next engineering milestone should add steps 5–6 together with target freshness checks; screenshot/SOM capture then closes the visual-planner gap.

## Benchmark rules

Do not compare different model reasoning quality as “tool reliability.” Hold task text, account state, window placement, display scale, and network state constant. Record runtime version, AppAgent git SHA, action count, semantic-action ratio, focus-steal rate, wrong-action rate, median/p95 latency, and independently verified task completion.
