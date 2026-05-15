#!/usr/bin/env python3
"""
Self-healing engine for AppAgent.
- Logs every action + outcome to ~/.appagent/outcomes.jsonl
- Learns app-specific heuristics from successes and failures
- Applies heuristics to improve future actions
- Implements recovery strategies when actions fail
- The heuristics file is the "source code" that self-modifies
"""

import json
import os
import time
from pathlib import Path
from datetime import datetime
from typing import Optional, Any

APPDIR = Path.home() / ".appagent"
OUTCOMES_LOG = APPDIR / "outcomes.jsonl"
HEURISTICS_FILE = APPDIR / "heuristics.json"


def ensure_dirs():
    APPDIR.mkdir(parents=True, exist_ok=True)


class OutcomeLogger:
    """Logs every action with full context for learning."""

    @staticmethod
    def log(app: str, action: dict, result: dict, tree_before: Optional[dict] = None,
            step: int = 0, task: str = ""):
        ensure_dirs()
        entry = {
            "ts": datetime.now().isoformat(),
            "app": app,
            "task": task,
            "step": step,
            "action": action,
            "result": result,
        }
        if result.get("ok"):
            # Store minimal tree context for learning
            pass
        with open(OUTCOMES_LOG, "a") as f:
            f.write(json.dumps(entry) + "\n")

    @staticmethod
    def load_recent(limit: int = 100) -> list:
        if not OUTCOMES_LOG.exists():
            return []
        entries = []
        with open(OUTCOMES_LOG) as f:
            for line in f:
                if line.strip():
                    entries.append(json.loads(line))
        return entries[-limit:]


class HeuristicsStore:
    """Accumulates and applies learned heuristics about apps and elements.
    This file is the "source code" that self-modifies based on outcomes."""

    @staticmethod
    def load() -> dict:
        ensure_dirs()
        if HEURISTICS_FILE.exists():
            return json.loads(open(HEURISTICS_FILE).read())
        return {"apps": {}, "global": {}, "version": 1}

    @staticmethod
    def save(store: dict):
        ensure_dirs()
        store["updated"] = datetime.now().isoformat()
        with open(HEURISTICS_FILE, "w") as f:
            json.dump(store, f, indent=2, default=str)

    @staticmethod
    def get_app_heuristics(app_name: str) -> dict:
        store = HeuristicsStore.load()
        if app_name not in store["apps"]:
            store["apps"][app_name] = {}
        return store["apps"][app_name]

    @staticmethod
    def record_success(app_name: str, action_type: str, params: dict,
                       element_info: Optional[dict] = None):
        """Record a successful action to reinforce heuristics."""
        store = HeuristicsStore.load()
        app = store["apps"].setdefault(app_name, {})

        # Track action success rates
        key = f"action:{action_type}"
        stats = app.setdefault(key, {"successes": 0, "failures": 0, "last_params": {}})
        stats["successes"] += 1
        stats["last_params"] = params

        # Track element-specific heuristics
        if element_info:
            role = element_info.get("role", "")
            identifier = element_info.get("id", "")
            title = element_info.get("title", "")
            desc = element_info.get("description", "")

            if role and (identifier or title or desc):
                elem_key = f"element:{role}:{identifier or title or desc}"
                elem_stats = app.setdefault(elem_key, {
                    "successes": 0, "failures": 0,
                    "last_position": None, "last_size": None
                })
                elem_stats["successes"] += 1
                if element_info.get("x") is not None:
                    elem_stats["last_position"] = {
                        "x": element_info["x"],
                        "y": element_info["y"]
                    }
                if element_info.get("w") is not None:
                    elem_stats["last_size"] = {
                        "w": element_info["w"],
                        "h": element_info["h"]
                    }

        # Record keyboard shortcut effectiveness
        if action_type == "key" and params.get("modifiers"):
            shortcut = f"shortcut:{'+'.join(params.get('modifiers',[]))}+{params.get('key','')}"
            s = app.setdefault(shortcut, {"successes": 0, "failures": 0})
            s["successes"] += 1

        HeuristicsStore.save(store)

    @staticmethod
    def record_failure(app_name: str, action_type: str, params: dict, error: str):
        """Record a failed action to learn what doesn't work."""
        store = HeuristicsStore.load()
        app = store["apps"].setdefault(app_name, {})

        key = f"action:{action_type}"
        stats = app.setdefault(key, {"successes": 0, "failures": 0, "last_error": ""})
        stats["failures"] += 1
        stats["last_error"] = error[:200]

        HeuristicsStore.save(store)

    @staticmethod
    def get_action_confidence(app_name: str, action_type: str) -> float:
        """Return 0-1 confidence score for an action type in an app."""
        store = HeuristicsStore.load()
        app = store["apps"].get(app_name, {})
        stats = app.get(f"action:{action_type}", {})
        s = stats.get("successes", 0)
        f = stats.get("failures", 0)
        total = s + f
        if total == 0:
            return 0.5  # unknown
        return s / total

    @staticmethod
    def get_best_action(app_name: str, element_role: str,
                        element_id: str = "", element_desc: str = "") -> Optional[dict]:
        """Given an app and element, suggest the best action approach."""
        store = HeuristicsStore.load()
        app = store["apps"].get(app_name, {})

        # Check if we have specific element heuristics
        elem_keys = []
        if element_id:
            elem_keys.append(f"element:{element_role}:{element_id}")
        if element_desc:
            elem_keys.append(f"element:{element_role}:{element_desc}")

        for ek in elem_keys:
            if ek in app:
                stats = app[ek]
                if stats.get("successes", 0) > 0:
                    return {
                        "strategy": "click_at_last_position",
                        "position": stats.get("last_position"),
                        "size": stats.get("last_size"),
                        "confidence": stats["successes"] / (stats["successes"] + stats["failures"] + 1)
                    }

        # Check keyboard shortcuts
        shortcuts = {k: v for k, v in app.items() if k.startswith("shortcut:")}
        if shortcuts:
            best = max(shortcuts.items(), key=lambda x: x[1].get("successes", 0))
            return {
                "strategy": "keyboard_shortcut",
                "shortcut": best[0].replace("shortcut:", ""),
                "confidence": best[1].get("successes", 0) / (best[1].get("successes", 0) + 1)
            }

        return None


class RecoveryEngine:
    """When an action fails, tries alternative approaches based on heuristics."""

    @staticmethod
    def get_recovery_chain(action_type: str, params: dict,
                           app_name: str = "") -> list:
        """Return an ordered list of alternative actions to try."""
        chain = []

        if action_type == "click":
            x, y = params.get("x", 0), params.get("y", 0)
            # 1. Retry with slight offset
            chain.append({"action": "click", "x": x + 3, "y": y + 3,
                          "_reason": "retry with offset"})
            chain.append({"action": "click", "x": x - 3, "y": y - 3,
                          "_reason": "retry with opposite offset"})
            # 2. Try double-click
            chain.append({"action": "doubleClick", "x": x, "y": y,
                          "_reason": "try double-click instead"})
            # 3. Try keyboard activation
            chain.append({"action": "key", "key": "return",
                          "_reason": "try Enter key"})
            chain.append({"action": "key", "key": "space",
                          "_reason": "try Space key"})

        elif action_type == "type":
            text = params.get("text", "")
            # 1. Try typing with key events instead
            chain.append({"action": "key", "key": "escape",
                          "_reason": "clear focus first"})
            chain.append({"action": "wait", "ms": 500,
                          "_reason": "wait after escape"})
            # Re-type
            for char in text[:3]:  # type first few chars differently
                if char.isalnum():
                    chain.append({"action": "key", "key": char.lower(),
                                  "_reason": f"type '{char}' via key"})

        elif action_type == "key":
            # Try the same key with no modifiers
            key = params.get("key", "")
            mods = params.get("modifiers", [])
            if mods:
                chain.append({"action": "key", "key": key,
                              "_reason": "retry without modifiers"})
                # Try alternative modifier
                if "command" in mods:
                    chain.append({"action": "key", "key": key,
                                  "modifiers": ["shift"],
                                  "_reason": "try shift instead of cmd"})

        # Generic last-resort: wait and retry
        chain.append({"action": "wait", "ms": 1000,
                      "_reason": "pause before final retry"})
        chain.append({"action": action, **params,
                      "_reason": "final retry after pause"})

        return chain

    @staticmethod
    def should_recover(error: str) -> bool:
        """Determine if an error is recoverable (vs. fatal)."""
        fatal_patterns = ["accessibility permission denied", "application not found"]
        return not any(p in error.lower() for p in fatal_patterns)


class HealingLoop:
    """Orchestrates the full self-healing cycle per task."""

    def __init__(self, app_name: str, task: str):
        self.app_name = app_name
        self.task = task
        self.task_actions = []
        self.heuristics = HeuristicsStore.load()

    def before_action(self, action: dict, tree: Optional[dict] = None) -> dict:
        """Enhance an action with learned heuristics before execution."""
        action_type = action.get("action", "")

        if action_type in ("click", "doubleClick", "rightClick"):
            # Use heuristic positioning if available
            heuristic = HeuristicsStore.get_best_action(
                self.app_name, "", "", action.get("description", "")
            )
            if heuristic and heuristic.get("position"):
                action["x"] = heuristic["position"]["x"]
                action["y"] = heuristic["position"]["y"]

        return action

    def after_action(self, action: dict, result: dict, element: Optional[dict] = None):
        """Process action outcome — log it, update heuristics, learn."""
        OutcomeLogger.log(
            app=self.app_name,
            action=action,
            result=result,
            step=len(self.task_actions),
            task=self.task
        )
        self.task_actions.append({"action": action, "ok": result.get("ok", False)})

        if result.get("ok"):
            HeuristicsStore.record_success(
                self.app_name,
                action.get("action", "?"),
                {k: v for k, v in action.items() if k != "action"},
                element_info=element
            )
        else:
            error = result.get("error", "unknown")
            HeuristicsStore.record_failure(
                self.app_name,
                action.get("action", "?"),
                {k: v for k, v in action.items() if k != "action"},
                error
            )

    def get_recovery(self, action: dict, error: str) -> Optional[list]:
        """Get recovery actions if an action failed."""
        if not RecoveryEngine.should_recover(error):
            return None
        return RecoveryEngine.get_recovery_chain(
            action.get("action", ""),
            {k: v for k, v in action.items() if k != "action"},
            self.app_name
        )

    def summarize_learnings(self) -> str:
        """Generate a summary of what was learned during this task."""
        successes = sum(1 for a in self.task_actions if a["ok"])
        failures = sum(1 for a in self.task_actions if not a["ok"])
        total = len(self.task_actions)

        if total == 0:
            return "No actions taken."

        lines = [
            f"Task: {self.task}",
            f"Actions: {total} ({successes} ok, {failures} failed)",
            f"Success rate: {successes/total*100:.0f}%",
        ]

        # Check if heuristics were updated
        store = HeuristicsStore.load()
        app_h = store["apps"].get(self.app_name, {})
        new_shortcuts = [k for k in app_h if k.startswith("shortcut:")]
        new_elements = [k for k in app_h if k.startswith("element:")]

        if new_shortcuts:
            lines.append(f"Learned shortcuts: {new_shortcuts}")
        if new_elements:
            lines.append(f"Learned elements: {new_elements}")

        return "\n".join(lines)


# ----- CLI for inspecting/clearing heuristics -----

if __name__ == "__main__":
    import sys
    ensure_dirs()

    if len(sys.argv) < 2:
        print("Usage: healing.py [show|clear|stats]")
        sys.exit(1)

    cmd = sys.argv[1]

    if cmd == "show":
        store = HeuristicsStore.load()
        print(json.dumps(store, indent=2))

    elif cmd == "clear":
        HEURISTICS_FILE.unlink(missing_ok=True)
        OUTCOMES_LOG.unlink(missing_ok=True)
        print("Heuristics and outcomes cleared.")

    elif cmd == "stats":
        store = HeuristicsStore.load()
        for app_name, app_data in store.get("apps", {}).items():
            print(f"\n=== {app_name} ===")
            for key, val in app_data.items():
                if isinstance(val, dict) and "successes" in val:
                    s, f = val["successes"], val["failures"]
                    rate = s / (s + f) * 100 if (s + f) > 0 else 0
                    print(f"  {key}: {s}/{s+f} ({rate:.0f}%)")
