#!/usr/bin/env python3
"""AppAgent LLM Driver — connects appagent's accessibility agent loop to Grok API."""

import subprocess
import json
import sys
import os
import re

GROK_API_KEY = os.environ.get("GROK_API_KEY", "")
GROK_MODEL = "grok-3"
GROK_API_URL = "https://api.x.ai/v1/chat/completions"

SYSTEM_PROMPT = """You control a macOS app via virtual cursor. The UI is given as a JSON accessibility tree.

## Tree Format
You receive a JSON object with:
- "interactive": array of text areas, buttons, checkboxes. Each has: role, x, y, w, h, cx (center x), cy (center y), description, value, id, focused (bool), disabled (bool)
- "text": static text labels
- "structure": windows and layout groups

## Actions (output one JSON object)
{"action":"click","x":cx,"y":cy}          — click element using cx/cy from tree
{"action":"doubleClick","x":cx,"y":cy}    — double click
{"action":"rightClick","x":cx,"y":cy}     — right click
{"action":"hover","x":cx,"y":cy}          — hover
{"action":"type","text":"string"}         — type text at current focus
{"action":"key","key":"return"}           — press a key
{"action":"key","key":"n","modifiers":["command"]}  — key combo (Cmd+N)
{"action":"scroll","x":cx,"y":cy,"deltaY":-100}     — scroll
{"action":"wait","ms":1000}               — wait
{"action":"dump"}                         — refresh tree
{"action":"done","message":"ok"}          — task finished

## Key names
return, tab, space, escape, delete, backspace, left, right, up, down, f1-f12, a-z, 0-9

## Modifiers
command, shift, option, control

## Rules
1. Use cx/cy from the tree exactly. NEVER invent coordinates.
2. To type: click the text area first, then send type action.
3. Cmd+N creates a new note in Notes app.
4. Always output ONLY one valid JSON action object per response.
5. Verify changes by requesting a dump after actions."""




def call_grok(messages: list) -> dict:
    """Call Grok API and return the parsed action."""
    import urllib.request
    import urllib.error

    body = json.dumps({
        "model": GROK_MODEL,
        "messages": messages,
        "temperature": 0.1,
        "max_tokens": 1024,
    }).encode("utf-8")

    req = urllib.request.Request(GROK_API_URL, data=body, method="POST")
    req.add_header("Content-Type", "application/json")
    req.add_header("Authorization", f"Bearer {GROK_API_KEY}")

    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            result = json.loads(resp.read())
            content = result["choices"][0]["message"]["content"]
            return extract_action(content)
    except urllib.error.HTTPError as e:
        error_body = e.read().decode()
        raise RuntimeError(f"Grok API error {e.code}: {error_body}")


def extract_action(content: str) -> dict:
    """Extract a JSON action from Grok's response text."""
    content = content.strip()

    # Try direct JSON parse
    try:
        return json.loads(content)
    except json.JSONDecodeError:
        pass

    # Find JSON object in markdown code blocks
    m = re.search(r'```(?:json)?\s*\n?\s*(\{.*?\})\s*\n?\s*```', content, re.DOTALL)
    if m:
        try:
            return json.loads(m.group(1))
        except json.JSONDecodeError:
            pass

    # Find any JSON object in the text
    m = re.search(r'\{[^{}]*"action"[^{}]*\}', content)
    if m:
        try:
            return json.loads(m.group(0))
        except json.JSONDecodeError:
            pass

    raise RuntimeError(f"Could not extract action from Grok response: {content[:300]}")


def summarize_tree(tree: dict) -> str:
    """Extract actionable elements from the accessibility tree as a compact JSON array.
    Returns JSON string with elements sorted by priority: text inputs, buttons, then windows."""

    SKIP = {"AXMenuBar", "AXMenuBarItem", "AXMenu", "AXMenuItem", "AXFunctionRowTopLevelElement"}
    SKIP_CHILDREN = {"AXFunctionRowTopLevelElement"}

    interactive = []  # AXTextArea, AXTextField, AXButton, etc.
    structural = []   # AXWindow, AXScrollArea
    text_labels = []  # AXStaticText

    def extract(node, depth=0):
        role = node.get("role", "")
        children = node.get("children") or []

        if depth > 8:
            return

        if role in SKIP:
            if role not in SKIP_CHILDREN:
                for child in children:
                    extract(child, depth)
            return

        pos = node.get("position", {})
        sz = node.get("size", {})
        x = pos.get("x", -1)
        y = pos.get("y", -1)
        w = sz.get("width", 0)
        h = sz.get("height", 0)

        if x >= 0 and y >= 0 and w > 0 and h > 0:
            entry = {
                "role": role,
                "x": x, "y": y,
                "w": w, "h": h,
                "cx": x + w / 2,
                "cy": y + h / 2,
            }
            t = node.get("title")
            if t: entry["title"] = t
            d = node.get("description")
            if d: entry["description"] = d
            v = node.get("value")
            if v: entry["value"] = v[:200]
            i = node.get("identifier")
            if i: entry["id"] = i
            if node.get("focused"): entry["focused"] = True
            if not node.get("enabled", True): entry["disabled"] = True

            if role in ("AXTextArea", "AXTextView", "AXTextField"):
                interactive.append(entry)
            elif role in ("AXButton", "AXCheckBox", "AXPopUpButton", "AXComboBox",
                          "AXRadioButton", "AXSlider"):
                interactive.append(entry)
            elif role == "AXStaticText" and v:
                text_labels.append(entry)
            elif role in ("AXWindow", "AXScrollArea", "AXGroup"):
                structural.append(entry)

        # Prioritize windows, limit list children
        windows = [c for c in children if c.get("role") == "AXWindow"]
        others = [c for c in children if c.get("role") != "AXWindow"]
        is_list = role in ("AXTable", "AXOutline", "AXList")
        limit = 3 if is_list else None
        count = 0
        for child in windows + others:
            if limit is not None and count >= limit:
                break
            extract(child, depth + 1)
            count += 1

    extract(tree)

    result = {
        "app": tree.get("title", ""),
        "interactive": interactive,
        "text": text_labels[:30],
        "structure": structural[:10],
    }

    # Strip empty lists
    result = {k: v for k, v in result.items() if v}

    return json.dumps(result, separators=(",", ":"))


def run_agent(app_name: str, task: str, max_steps: int = 15):
    """Run the agent loop: appagent agent ↔ Grok API."""

    print(f"[Agent] Starting appagent for '{app_name}'...")
    print(f"[Agent] Task: {task}")
    print()

    # Start appagent in agent mode
    proc = subprocess.Popen(
        ["appagent", "agent", "--name", app_name, "--delay", "800", "--max-depth", "8"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        bufsize=1,
    )

    messages = [
        {"role": "system", "content": SYSTEM_PROMPT},
        {"role": "user", "content": f"Task: {task}\n\nStart by sending {{\"action\":\"dump\"}} to see the current UI state. Then plan your actions."},
    ]

    step = 0
    last_tree = None
    tree_msg_index = 1  # index in messages where current tree lives

    try:
        line = proc.stdout.readline()
        ready = json.loads(line.strip()) if line.strip() else {}
        if ready.get("type") != "ready":
            print(f"[Agent] Unexpected initial message: {ready}")
        else:
            print("[Agent] Connected to appagent. Starting loop...\n")

        while step < max_steps:
            step += 1

            if last_tree:
                summary = summarize_tree(last_tree)
                tree_msg = {"role": "user", "content": f"Accessibility tree:\n{summary}\n\nWhat action next? Respond with a single JSON action object."}
                if tree_msg_index < len(messages):
                    messages[tree_msg_index] = tree_msg
                else:
                    messages.append(tree_msg)
                    tree_msg_index = len(messages) - 1
            else:
                # No tree yet, prompt for dump
                messages.append({
                    "role": "user",
                    "content": "Send {\"action\":\"dump\"} to get the accessibility tree."
                })

            print(f"[Step {step}] Asking Grok...")
            action = call_grok(messages)

            action_type = action.get("action", "unknown")
            print(f"[Step {step}] Grok → {json.dumps(action)}")

            if action_type == "done":
                print(f"\n[Agent] Task complete: {action.get('message', 'Done')}")
                proc.stdin.write(json.dumps(action) + "\n")
                proc.stdin.flush()
                break

            # Send action to appagent
            proc.stdin.write(json.dumps(action) + "\n")
            proc.stdin.flush()

            # Add assistant message for context
            messages.append({
                "role": "assistant",
                "content": json.dumps(action)
            })

            if action_type == "done":
                print(f"\n[Agent] Task complete: {action.get('message', 'Done')}")
                break

            if action_type == "dump":
                # Read the tree response
                line = proc.stdout.readline()
                if line.strip():
                    try:
                        last_tree = json.loads(line.strip())
                    except json.JSONDecodeError:
                        pass

            elif action_type == "wait":
                # After waiting, request a fresh dump to see updated state
                ms = action.get("ms", 500)
                proc.stdin.write(json.dumps({"action": "dump"}) + "\n")
                proc.stdin.flush()
                line = proc.stdout.readline()
                if line.strip():
                    try:
                        last_tree = json.loads(line.strip())
                    except json.JSONDecodeError:
                        pass

            else:
                # Read the updated tree (agent auto-dumps after actions)
                line = proc.stdout.readline()
                if line.strip():
                    try:
                        last_tree = json.loads(line.strip())
                    except json.JSONDecodeError:
                        pass

    except KeyboardInterrupt:
        print("\n[Agent] Interrupted")
    except Exception as e:
        print(f"[Agent] Error: {e}")
        proc.stdin.write('{"action":"done","message":"error"}\n')
        proc.stdin.flush()
    finally:
        try:
            proc.stdin.write('{"action":"done","message":"session ended"}\n')
            proc.stdin.flush()
        except Exception:
            pass
        proc.wait(timeout=5)


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description="AppAgent Grok Driver")
    parser.add_argument("app", help="Application name to control")
    parser.add_argument("task", help="Task description")
    parser.add_argument("--api-key", help="Grok API key (or set GROK_API_KEY env var)")
    parser.add_argument("--max-steps", type=int, default=15, help="Maximum steps")
    args = parser.parse_args()

    if args.api_key:
        GROK_API_KEY = args.api_key
    elif not GROK_API_KEY:
        print("Error: Set GROK_API_KEY environment variable or use --api-key")
        sys.exit(1)

    run_agent(args.app, args.task, args.max_steps)
