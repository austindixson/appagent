import ApplicationServices
import Foundation

final class ActionExecutor {
    private let pid: pid_t
    private let showCursor: Bool

    init(pid: pid_t, showCursor: Bool = false) {
        self.pid = pid
        self.showCursor = showCursor
    }

    private func visual(at point: CGPoint) {
        guard showCursor else { return }
        CursorOverlay.show(at: point)
    }

    func click(x: Double, y: Double) throws {
        let point = CGPoint(x: x, y: y)
        visual(at: point)
        postMouseEvent(type: .leftMouseDown, point: point)
        usleep(50000)
        postMouseEvent(type: .leftMouseUp, point: point)
    }

    func doubleClick(x: Double, y: Double) throws {
        let point = CGPoint(x: x, y: y)
        visual(at: point)
        postMouseEvent(type: .leftMouseDown, point: point, clickCount: 1)
        usleep(50000)
        postMouseEvent(type: .leftMouseUp, point: point, clickCount: 1)
        usleep(50000)
        postMouseEvent(type: .leftMouseDown, point: point, clickCount: 2)
        usleep(50000)
        postMouseEvent(type: .leftMouseUp, point: point, clickCount: 2)
    }

    func rightClick(x: Double, y: Double) throws {
        let point = CGPoint(x: x, y: y)
        visual(at: point)
        postMouseEvent(type: .rightMouseDown, point: point)
        usleep(50000)
        postMouseEvent(type: .rightMouseUp, point: point)
    }

    func hover(x: Double, y: Double) throws {
        let point = CGPoint(x: x, y: y)
        visual(at: point)
        postMouseEvent(type: .mouseMoved, point: point)
    }

    func type(text: String) throws {
        for char in text {
            let lower = String(char).lowercased()
            if let keyCode = keyCodeMap[lower] {
                let flags: CGEventFlags = char.isUppercase ? .maskShift : []
                postKeyEvent(keyCode: keyCode, keyDown: true, flags: flags)
                usleep(5000)
                postKeyEvent(keyCode: keyCode, keyDown: false, flags: flags)
                usleep(5000)
            } else {
                typeCharacter(char)
                usleep(10000)
            }
        }
    }

    func keyPress(key: String, modifiers: [String] = []) throws {
        guard let keyCode = keyCodeMap[key.lowercased()] else {
            throw ActionError.unknownKey(key)
        }
        let flags = modifierFlags(modifiers)
        postKeyEvent(keyCode: keyCode, keyDown: true, flags: flags)
        usleep(20000)
        postKeyEvent(keyCode: keyCode, keyDown: false, flags: flags)
    }

    func keyCombo(modifiers: [String], key: String) throws {
        guard let keyCode = keyCodeMap[key.lowercased()] else {
            throw ActionError.unknownKey(key)
        }
        let flags = modifierFlags(modifiers)
        postKeyEvent(keyCode: keyCode, keyDown: true, flags: flags)
        usleep(50000)
        postKeyEvent(keyCode: keyCode, keyDown: false, flags: flags)
    }

    func scroll(x: Double, y: Double, deltaX: Double, deltaY: Double) throws {
        let point = CGPoint(x: x, y: y)
        visual(at: point)
        postScrollEvent(point: point, deltaX: Int32(deltaX), deltaY: Int32(deltaY))
    }

    func drag(fromX: Double, fromY: Double, toX: Double, toY: Double, steps: Int = 20) throws {
        let start = CGPoint(x: fromX, y: fromY)
        let end = CGPoint(x: toX, y: toY)
        visual(at: start)

        postMouseEvent(type: .leftMouseDown, point: start)
        usleep(100000)

        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let current = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            postMouseEvent(type: .leftMouseDragged, point: current)
            usleep(16000)
        }

        usleep(100000)
        postMouseEvent(type: .leftMouseUp, point: end)
    }

    /// Invoke a semantic Accessibility action directly. This avoids depending
    /// on a visible pixel and is the preferred activation path for controls
    /// that advertise AXPress (buttons, menu items, checkboxes, tabs, etc.).
    /// A supplied point renders the opt-in virtual cursor without activating
    /// the target application or moving the user's hardware cursor.
    func performAccessibilityAction(
        on element: AXUIElement,
        action: String = kAXPressAction as String,
        at point: CGPoint? = nil
    ) throws {
        if let point { visual(at: point) }
        let result = AXUIElementPerformAction(element, action as CFString)
        guard result == .success else {
            throw ActionError.actionFailed("\(action) returned \(result.rawValue)")
        }
    }

    /// Set an editable accessibility value without synthesizing key events.
    /// Returns a clear failure for read-only controls instead of silently typing
    /// into whichever application happens to own keyboard focus.
    func setAccessibilityValue(on element: AXUIElement, value: String, at point: CGPoint? = nil) throws {
        if let point { visual(at: point) }
        let result = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, value as CFTypeRef)
        guard result == .success else {
            throw ActionError.actionFailed("AXValue set returned \(result.rawValue)")
        }
    }

    private func postMouseEvent(type: CGEventType, point: CGPoint, clickCount: Int = 1) {
        guard let event = CGEvent(
            mouseEventSource: nil,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: mouseButton(for: type)
        ) else { return }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
        event.postToPid(pid)
    }

    private func postScrollEvent(point: CGPoint, deltaX: Int32, deltaY: Int32) {
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 2,
            wheel1: deltaY,
            wheel2: deltaX,
            wheel3: 0
        ) else { return }
        event.location = point
        event.postToPid(pid)
    }

    private func postKeyEvent(keyCode: CGKeyCode, keyDown: Bool, flags: CGEventFlags) {
        guard let event = CGEvent(
            keyboardEventSource: nil,
            virtualKey: keyCode,
            keyDown: keyDown
        ) else { return }
        event.flags = flags
        event.postToPid(pid)
    }

    private func typeCharacter(_ char: Character) {
        let string = String(char)
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true) else { return }
        event.keyboardSetUnicodeString(stringLength: string.utf16.count, unicodeString: Array(string.utf16))
        event.postToPid(pid)

        guard let upEvent = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else { return }
        upEvent.postToPid(pid)
    }

    private func mouseButton(for type: CGEventType) -> CGMouseButton {
        switch type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged:
            return .left
        case .rightMouseDown, .rightMouseUp:
            return .right
        default:
            return .left
        }
    }

    private func modifierFlags(_ keys: [String]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for key in keys {
            switch key.lowercased() {
            case "command", "cmd": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "option", "alt": flags.insert(.maskAlternate)
            case "control", "ctrl": flags.insert(.maskControl)
            case "function", "fn": flags.insert(.maskSecondaryFn)
            default: break
            }
        }
        return flags
    }

    private let keyCodeMap: [String: CGKeyCode] = [
        "return": 0x24, "enter": 0x4C,
        "tab": 0x30,
        "space": 0x31,
        "delete": 0x33, "backspace": 0x33,
        "escape": 0x35, "esc": 0x35,
        "left": 0x7B, "right": 0x7C,
        "down": 0x7D, "up": 0x7E,
        "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76,
        "f5": 0x60, "f6": 0x61, "f7": 0x62, "f8": 0x64,
        "f9": 0x65, "f10": 0x6D, "f11": 0x67, "f12": 0x6F,
        "home": 0x73, "end": 0x77,
        "pageup": 0x74, "pagedown": 0x79,
        "a": 0x00, "b": 0x0B, "c": 0x08, "d": 0x02,
        "e": 0x0E, "f": 0x03, "g": 0x05, "h": 0x04,
        "i": 0x22, "j": 0x26, "k": 0x28, "l": 0x25,
        "m": 0x2E, "n": 0x2D, "o": 0x1F, "p": 0x23,
        "q": 0x0C, "r": 0x0F, "s": 0x01, "t": 0x11,
        "u": 0x20, "v": 0x09, "w": 0x0D, "x": 0x07,
        "y": 0x10, "z": 0x06,
        "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15,
        "5": 0x17, "6": 0x16, "7": 0x1A, "8": 0x1C,
        "9": 0x19, "0": 0x1D,
        "-": 0x1B, "=": 0x18,
        "[": 0x21, "]": 0x1E,
        "\\": 0x2A, ";": 0x29,
        "'": 0x27, ",": 0x2B,
        ".": 0x2F, "/": 0x2C,
        "`": 0x32,
    ]
}

enum ActionError: Error, CustomStringConvertible {
    case unknownKey(String)
    case elementNotFound
    case actionFailed(String)

    var description: String {
        switch self {
        case .unknownKey(let key):
            return "Unknown key: \(key)"
        case .elementNotFound:
            return "No matching accessibility element found"
        case .actionFailed(let reason):
            return "Action failed: \(reason)"
        }
    }
}
