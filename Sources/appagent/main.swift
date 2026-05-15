import AppKit
import ArgumentParser
import Foundation

struct AppAgent: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "appagent",
        abstract: "macOS Accessibility agent for AI-driven app control",
        subcommands: [Dump.self, List.self, Act.self, Find.self, Agent.self, Wait.self]
    )
}

struct Dump: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Dump the accessibility tree as JSON or interactive snapshot"
    )

    @Option(name: .long, help: "Process ID of the target application")
    var pid: pid_t?

    @Option(name: .long, help: "Application name (e.g. \"Calculator\", \"TextEdit\")")
    var name: String?

    @Option(name: .long, help: "Maximum traversal depth (default: 32)")
    var maxDepth: Int = 32

    @Flag(name: .long, help: "Pretty-print JSON output")
    var pretty = false

    @Flag(name: [.customShort("i"), .long], help: "Interactive elements only with @eN refs")
    var interactive = false

    func run() throws {
        let resolvedPid: pid_t
        if let pid = pid {
            resolvedPid = pid
        } else if let name = name {
            resolvedPid = try AppAgentHelper.findPid(for: name)
        } else {
            throw ValidationError("Specify either --pid or --name")
        }

        if interactive {
            let resolver = ElementResolver(pid: resolvedPid, maxDepth: maxDepth)
            let elements = resolver.resolveAll()
            let appName = name ?? "PID \(resolvedPid)"
            printSnapshot(appName: appName, elements: elements as [ResolvedElement])
        } else {
            let tree = AccessibilityTree(maxDepth: maxDepth)
            let root = try tree.dump(pid: resolvedPid)
            let encoder = JSONEncoder()
            encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : []
            if #available(macOS 13, *) {
                encoder.outputFormatting = pretty
                    ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                    : [.withoutEscapingSlashes]
            }
            let data = try encoder.encode(root)
            print(String(data: data, encoding: .utf8)!)
        }
    }
}

private func printSnapshot(appName: String, elements: [ResolvedElement]) {
    print(appName)
    print(String(repeating: "-", count: min(appName.count, 60)))
    print()
    for el in elements {
        var parts: [String] = []
        parts.append("@e\(el.ref)")
        parts.append(el.role)

        var label = el.title ?? el.description ?? el.identifier ?? ""
        if let v = el.value, !v.isEmpty {
            let short = v.replacingOccurrences(of: "\n", with: "\\n").prefix(80)
            label = label.isEmpty ? String(short) : "\(label)=\(short)"
        }
        if !label.isEmpty {
            parts.append("\"\(label.prefix(60))\"")
        }

        parts.append("(\(Int(el.x)),\(Int(el.y)))")
        parts.append("\(Int(el.width))x\(Int(el.height))")

        if el.focused { parts.append("[FOCUSED]") }
        if !el.enabled { parts.append("[DISABLED]") }

        print(parts.joined(separator: " "))
    }
}

struct List: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List running applications with their PIDs"
    )

    func run() throws {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
        let entries = apps.map { app -> [String: Any] in
            [
                "pid": app.processIdentifier,
                "name": app.localizedName ?? "Unknown",
                "bundleIdentifier": app.bundleIdentifier ?? "N/A",
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: entries, options: .prettyPrinted)
        print(String(data: data, encoding: .utf8)!)
    }
}

struct Act: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "act",
        abstract: "Perform input actions on an application (virtual cursor)",
        subcommands: [
            Click.self, DoubleClick.self, RightClick.self, Hover.self,
            TypeText.self, KeyPress.self, Scroll.self, Drag.self,
        ]
    )
}

protocol PidResolvable {
    var pid: pid_t? { get }
    var name: String? { get }
    var visual: Bool { get }
}

extension PidResolvable {
    func resolvePid() throws -> pid_t {
        if let name = name { return try AppAgentHelper.findPid(for: name) }
        if let pid = pid { return pid }
        throw ValidationError("Specify either --pid or --name")
    }
    func makeExecutor() throws -> ActionExecutor {
        ActionExecutor(pid: try resolvePid(), showCursor: visual)
    }
    func resolveElementRef(_ ref: String) throws -> ResolvedElement {
        let num = Int(ref.replacingOccurrences(of: "@e", with: "").replacingOccurrences(of: "@", with: "")) ?? -1
        let resolver = ElementResolver(pid: try resolvePid())
        guard let el = resolver.resolve(byRef: num) else {
            throw ValidationError("Element @e\(num) not found in current tree. Re-run dump to get fresh refs.")
        }
        return el
    }
}

struct Click: ParsableCommand, PidResolvable {
    static let configuration = CommandConfiguration(abstract: "Click by coordinates, ref, or role")
    @Option(name: .long) var pid: pid_t?
    @Option(name: .long) var name: String?
    @Flag(name: .long, help: "Show a visual cursor overlay at the click point")
    var visual = false
    @Option(name: .long, help: "Click element by ref (e.g. @e3)")
    var ref: String?
    @Option(name: .long, help: "Click element by accessibility role")
    var role: String?
    @Option(name: .long, help: "Click element by title/label")
    var title: String?
    @Option(name: .long) var x: Double?
    @Option(name: .long) var y: Double?

    func run() throws {
        let (cx, cy) = try resolveClickTarget()
        try ActionExecutor(pid: try resolvePid(), showCursor: visual).click(x: cx, y: cy)
    }
    func resolveClickTarget() throws -> (Double, Double) {
        if let refStr = ref {
            let el = try resolveElementRef(refStr)
            return (el.centerX, el.centerY)
        }
        if let r = role {
            let resolver = ElementResolver(pid: try resolvePid())
            guard let el = resolver.resolve(byRole: r, title: title, preferFocused: true) else {
                throw ValidationError("No element found: role=\(r) title=\(title ?? "any")")
            }
            return (el.centerX, el.centerY)
        }
        guard let x = x, let y = y else {
            throw ValidationError("Specify --x/--y, --ref @eN, or --role/--title")
        }
        return (x, y)
    }
}

struct DoubleClick: ParsableCommand, PidResolvable {
    static let configuration = CommandConfiguration(abstract: "Double-click by coordinates or ref")
    @Option(name: .long) var pid: pid_t?
    @Option(name: .long) var name: String?
    @Flag(name: .long, help: "Show a visual cursor overlay at the click point")
    var visual = false
    @Option(name: .long) var ref: String?
    @Option(name: .long) var x: Double?
    @Option(name: .long) var y: Double?
    func run() throws {
        let (cx, cy): (Double, Double)
        if let refStr = ref {
            let el = try resolveElementRef(refStr)
            (cx, cy) = (el.centerX, el.centerY)
        } else if let x = x, let y = y {
            (cx, cy) = (x, y)
        } else {
            throw ValidationError("Specify --ref @eN or --x/--y")
        }
        try ActionExecutor(pid: try resolvePid(), showCursor: visual).doubleClick(x: cx, y: cy)
    }
}

struct RightClick: ParsableCommand, PidResolvable {
    static let configuration = CommandConfiguration(abstract: "Right-click by coordinates or ref")
    @Option(name: .long) var pid: pid_t?
    @Option(name: .long) var name: String?
    @Flag(name: .long) var visual = false
    @Option(name: .long) var ref: String?
    @Option(name: .long) var x: Double?
    @Option(name: .long) var y: Double?
    func run() throws {
        let (cx, cy): (Double, Double)
        if let refStr = ref {
            let el = try resolveElementRef(refStr)
            (cx, cy) = (el.centerX, el.centerY)
        } else if let x = x, let y = y {
            (cx, cy) = (x, y)
        } else {
            throw ValidationError("Specify --ref @eN or --x/--y")
        }
        try ActionExecutor(pid: try resolvePid(), showCursor: visual).rightClick(x: cx, y: cy)
    }
}

struct Hover: ParsableCommand, PidResolvable {
    static let configuration = CommandConfiguration(abstract: "Hover by coordinates or ref")
    @Option(name: .long) var pid: pid_t?
    @Option(name: .long) var name: String?
    @Flag(name: .long) var visual = false
    @Option(name: .long) var ref: String?
    @Option(name: .long) var x: Double?
    @Option(name: .long) var y: Double?
    func run() throws {
        let (cx, cy): (Double, Double)
        if let refStr = ref {
            let el = try resolveElementRef(refStr)
            (cx, cy) = (el.centerX, el.centerY)
        } else if let x = x, let y = y {
            (cx, cy) = (x, y)
        } else {
            throw ValidationError("Specify --ref @eN or --x/--y")
        }
        try ActionExecutor(pid: try resolvePid(), showCursor: visual).hover(x: cx, y: cy)
    }
}

struct TypeText: ParsableCommand, PidResolvable {
    static let configuration = CommandConfiguration(abstract: "Type text into the target application")
    @Option(name: .long) var pid: pid_t?
    @Option(name: .long) var name: String?
    @Flag(name: .long) var visual = false
    @Option(name: .long) var text: String
    @Flag(name: .long, help: "Focus the text area via accessibility before typing")
    var focusFirst = false
    @Option(name: .long, help: "Focus element by role")
    var focusRole: String?
    func run() throws {
        let pid = try resolvePid()
        if focusFirst || focusRole != nil {
            let resolver = ElementResolver(pid: pid)
            let role = focusRole ?? "AXTextArea"
            if let el = resolver.focusAndReturnElement(role: role) {
                try ActionExecutor(pid: pid, showCursor: visual).click(x: el.centerX, y: el.centerY)
                usleep(300000)
            }
        }
        try ActionExecutor(pid: pid, showCursor: visual).type(text: text)
    }
}

struct KeyPress: ParsableCommand, PidResolvable {
    static let configuration = CommandConfiguration(abstract: "Press a key (optionally with modifiers)")
    @Option(name: .long) var pid: pid_t?
    @Option(name: .long) var name: String?
    @Flag(name: .long) var visual = false
    @Option(name: .long, help: "Key name (e.g. return, escape, a, f1)")
    var key: String
    @Option(name: .long, parsing: .upToNextOption, help: "Modifiers: command,shift,option,control")
    var modifiers: [String] = []
    func run() throws {
        try ActionExecutor(pid: try resolvePid(), showCursor: visual).keyPress(key: key, modifiers: modifiers)
    }
}

struct Scroll: ParsableCommand, PidResolvable {
    static let configuration = CommandConfiguration(abstract: "Scroll at screen coordinates")
    @Option(name: .long) var pid: pid_t?
    @Option(name: .long) var name: String?
    @Flag(name: .long) var visual = false
    @Option(name: .long) var ref: String?
    @Option(name: .long) var x: Double?
    @Option(name: .long) var y: Double?
    @Option(name: .long) var deltaX: Double = 0
    @Option(name: .long) var deltaY: Double = 0
    func run() throws {
        let (cx, cy): (Double, Double)
        if let refStr = ref {
            let el = try resolveElementRef(refStr)
            (cx, cy) = (el.centerX, el.centerY)
        } else if let x = x, let y = y {
            (cx, cy) = (x, y)
        } else {
            throw ValidationError("Specify --ref @eN or --x/--y")
        }
        try ActionExecutor(pid: try resolvePid(), showCursor: visual).scroll(x: cx, y: cy, deltaX: deltaX, deltaY: deltaY)
    }
}

struct Drag: ParsableCommand, PidResolvable {
    static let configuration = CommandConfiguration(abstract: "Drag from one point to another")
    @Option(name: .long) var pid: pid_t?
    @Option(name: .long) var name: String?
    @Flag(name: .long) var visual = false
    @Option(name: .long) var fromX: Double
    @Option(name: .long) var fromY: Double
    @Option(name: .long) var toX: Double
    @Option(name: .long) var toY: Double
    @Option(name: .long) var steps: Int = 20
    func run() throws {
        try ActionExecutor(pid: try resolvePid(), showCursor: visual).drag(fromX: fromX, fromY: fromY, toX: toX, toY: toY, steps: steps)
    }
}

struct Find: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Search the accessibility tree for elements matching role/title"
    )

    @Option(name: .long) var pid: pid_t?
    @Option(name: .long) var name: String?
    @Option(name: .long, help: "Filter by accessibility role (substring match)")
    var role: String?
    @Option(name: .long, help: "Filter by title/label (substring match)")
    var title: String?
    @Flag(name: .long, help: "Include computed center point coordinates")
    var center = false
    @Flag(name: .long, help: "Pretty-print JSON output")
    var pretty = false

    func run() throws {
        let resolvedPid: pid_t
        if let pid = pid {
            resolvedPid = pid
        } else if let name = name {
            resolvedPid = try AppAgentHelper.findPid(for: name)
        } else {
            throw ValidationError("Specify either --pid or --name")
        }

        let tree = AccessibilityTree(maxDepth: 32)
        let root = try tree.dump(pid: resolvedPid)
        let matches = root.search(role: role, title: title)

        var output: [[String: Any]] = []
        for match in matches {
            var entry: [String: Any] = [
                "role": match.role,
            ]
            if let title = match.title { entry["title"] = title }
            if let desc = match.description { entry["description"] = desc }
            if let value = match.value { entry["value"] = value }
            if let pos = match.position { entry["position"] = pos }
            if let sz = match.size { entry["size"] = sz }
            if let enabled = match.enabled { entry["enabled"] = enabled }
            if let focused = match.focused { entry["focused"] = focused }
            if let id = match.identifier { entry["identifier"] = id }
            if center, let cp = match.centerPoint {
                entry["center"] = ["x": cp.x, "y": cp.y]
            }
            output.append(entry)
        }

        let data = try JSONSerialization.data(
            withJSONObject: output,
            options: pretty ? .prettyPrinted : []
        )
        print(String(data: data, encoding: .utf8)!)
    }
}

struct Agent: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run an interactive agent loop via stdin/stdout for LLM integration"
    )

    @Option(name: .long) var pid: pid_t?
    @Option(name: .long) var name: String?
    @Option(name: .long, help: "Maximum traversal depth (default: 32)")
    var maxDepth: Int = 32
    @Option(name: .long, help: "Delay in ms between action and re-dump (default: 500)")
    var delay: Int = 500
    @Flag(name: .long, help: "Pretty-print tree JSON output")
    var pretty = false
    @Flag(name: .long, help: "Show a visual cursor overlay during actions")
    var visual = false

    func run() throws {
        let resolvedPid: pid_t
        if let pid = pid {
            resolvedPid = pid
        } else if let name = name {
            resolvedPid = try AppAgentHelper.findPid(for: name)
        } else {
            throw ValidationError("Specify either --pid or --name")
        }

        let executor = ActionExecutor(pid: resolvedPid, showCursor: visual)
        let tree = AccessibilityTree(maxDepth: maxDepth)

        func dumpTree() {
            do {
                let root = try tree.dump(pid: resolvedPid)
                let encoder = JSONEncoder()
                if #available(macOS 13, *) {
                    encoder.outputFormatting = pretty
                        ? [.prettyPrinted, .withoutEscapingSlashes]
                        : [.withoutEscapingSlashes]
                }
                let data = try encoder.encode(root)
                print(String(data: data, encoding: .utf8)!)
                fflush(stdout)
            } catch {
                fputs("{\"error\":\"\(error)\"}\n", stderr)
            }
        }

        func sendReady() {
            print("{\"type\":\"ready\"}")
            fflush(stdout)
        }

        func sendDone(message: String) {
            print("{\"type\":\"done\",\"message\":\"\(message)\"}")
            fflush(stdout)
        }

        func sendError(_ error: String) {
            fputs("{\"type\":\"error\",\"message\":\"\(error)\"}\n", stderr)
            fflush(stderr)
        }

        sendReady()

        while let line = readLine() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            guard let data = trimmed.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let action = json["action"] as? String else {
                sendError("Invalid action JSON: \(trimmed)")
                continue
            }

            do {
                switch action {
                case "dump":
                    dumpTree()

                case "click":
                    guard let x = doubleValue(json["x"]), let y = doubleValue(json["y"]) else {
                        sendError("click requires x and y"); continue
                    }
                    try executor.click(x: x, y: y)

                case "doubleClick":
                    guard let x = doubleValue(json["x"]), let y = doubleValue(json["y"]) else {
                        sendError("doubleClick requires x and y"); continue
                    }
                    try executor.doubleClick(x: x, y: y)

                case "rightClick":
                    guard let x = doubleValue(json["x"]), let y = doubleValue(json["y"]) else {
                        sendError("rightClick requires x and y"); continue
                    }
                    try executor.rightClick(x: x, y: y)

                case "hover":
                    guard let x = doubleValue(json["x"]), let y = doubleValue(json["y"]) else {
                        sendError("hover requires x and y"); continue
                    }
                    try executor.hover(x: x, y: y)

                case "type":
                    guard let text = json["text"] as? String else {
                        sendError("type requires text"); continue
                    }
                    try executor.type(text: text)

                case "key":
                    guard let key = json["key"] as? String else {
                        sendError("key requires key name"); continue
                    }
                    let mods = json["modifiers"] as? [String] ?? []
                    try executor.keyPress(key: key, modifiers: mods)

                case "scroll":
                    let x = doubleValue(json["x"]) ?? 0
                    let y = doubleValue(json["y"]) ?? 0
                    let dx = doubleValue(json["deltaX"]) ?? 0
                    let dy = doubleValue(json["deltaY"]) ?? 0
                    try executor.scroll(x: x, y: y, deltaX: dx, deltaY: dy)

                case "drag":
                    guard let fx = doubleValue(json["fromX"]),
                          let fy = doubleValue(json["fromY"]),
                          let tx = doubleValue(json["toX"]),
                          let ty = doubleValue(json["toY"]) else {
                        sendError("drag requires fromX, fromY, toX, toY"); continue
                    }
                    let steps = json["steps"] as? Int ?? 20
                    try executor.drag(fromX: fx, fromY: fy, toX: tx, toY: ty, steps: steps)

                case "wait":
                    let ms = json["ms"] as? Int ?? 500
                    usleep(UInt32(ms) * 1000)

                case "done":
                    sendDone(message: json["message"] as? String ?? "Task complete")
                    return

                default:
                    sendError("Unknown action: \(action)")
                    continue
                }

                if action != "dump" && action != "done" {
                    usleep(UInt32(delay) * 1000)
                    dumpTree()
                }
            } catch {
                sendError("\(error)")
            }
        }
    }

    private func doubleValue(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let s = value as? String, let d = Double(s) { return d }
        return nil
    }
}

struct Wait: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Smart wait — for elements, text, or time"
    )

    @Option(name: .long) var pid: pid_t?
    @Option(name: .long) var name: String?

    @Option(name: .long, help: "Wait for element by role")
    var role: String?
    @Option(name: .long, help: "Wait for element by title/label")
    var title: String?
    @Option(name: .long, help: "Wait for text to appear anywhere")
    var text: String?
    @Option(name: .long, help: "Plain sleep in milliseconds")
    var ms: Int?

    @Option(name: .long, help: "Max wait time in seconds (default: 10)")
    var timeout: Double = 10

    func run() throws {
        let resolvedPid: pid_t
        if let pid = pid {
            resolvedPid = pid
        } else if let name = name {
            resolvedPid = try AppAgentHelper.findPid(for: name)
        } else {
            throw ValidationError("Specify either --pid or --name")
        }

        if let ms = ms {
            usleep(UInt32(ms) * 1000)
            print("Waited \(ms)ms")
            return
        }

        let resolver = ElementResolver(pid: resolvedPid)

        if let text = text {
            if let el = resolver.waitForText(text, timeout: timeout) {
                print("Text found: \(text) in \(el.role) @e\(el.ref)")
            } else {
                throw ValidationError("Timed out waiting for text: \(text)")
            }
            return
        }

        if let role = role {
            if let el = resolver.waitForElement(role: role, title: title, timeout: timeout) {
                print("Element found: \(el.role) @e\(el.ref)")
            } else {
                throw ValidationError("Timed out waiting for element: role=\(role) title=\(title ?? "any")")
            }
            return
        }

        throw ValidationError("Specify --ms, --text, or --role")
    }
}

enum AppAgentHelper {
    static func findPid(for name: String) throws -> pid_t {
        let apps = NSWorkspace.shared.runningApplications
        let matches = apps.filter {
            $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame
        }
        if matches.isEmpty {
            let fuzzy = apps.filter {
                $0.localizedName?.localizedCaseInsensitiveContains(name) ?? false
            }
            if fuzzy.isEmpty {
                throw AgentError.appNotFound(name)
            }
            return fuzzy[0].processIdentifier
        }
        return matches[0].processIdentifier
    }
}

AppAgent.main()
