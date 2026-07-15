# AppAgent Performance Notes

## 2026-07-15: virtual-cursor latency fix

### Problem

The optional virtual cursor blocked every CLI action for its full 0.75-second display plus a 0.5-second run-loop grace period. It made the user-visible mode much slower than the action itself.

### Change

`CursorOverlay.show` now uses:

- 0.20-second visible duration;
- 0.04-second fade-in;
- 0.08-second fade-out;
- 0.12-second run-loop grace period.

The overlay remains click-through, does not move the hardware cursor, and now applies to semantic `AXPress` / `AXValue`, scroll, and drag actions as well as pointer clicks.

### Measured result

Fixture: warm `appagent act press --name TextEdit --role AXMenuBarItem --title File`, four local trials for the new build; the File menu was dismissed between trials. The metric is wall-clock CLI duration; median reduces startup outliers.

| Mode | Median duration |
|---|---:|
| No virtual cursor | 93.4 ms |
| Virtual cursor before change | 1379.0 ms |
| Virtual cursor after change | 418.9 ms |

That is a **69.6% reduction** in visual-action median latency while retaining a visible indicator. It is not a cross-tool benchmark and should not be extrapolated to other apps or hardware.

## Reliability change: guarded focused typing

`appagent act type-text --focus-first` / `--focus-role` now fails explicitly if AppAgent cannot resolve a focusable target. Previously it could fall through and send keystrokes to an unknown target application/control. This is intentionally a safety-first failure mode.

## Next measurements

1. AX snapshot and selector-resolution p50/p95 by target app.
2. AXPress / AXValue completion latency with postcondition verification.
3. Typed-text reliability and latency using an isolated, fresh native-editor fixture.
4. Stale-target and duplicate-label recovery rate.
5. Screenshot/SOM capture overhead once that feature exists.
