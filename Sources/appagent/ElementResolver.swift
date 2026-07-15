import ApplicationServices
import Foundation

struct ResolvedElement {
    let ref: Int
    let element: AXUIElement
    let role: String
    let title: String?
    let description: String?
    let value: String?
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let enabled: Bool
    let focused: Bool
    let identifier: String?
    /// Accessibility actions supported by this element (for example AXPress).
    /// These are preferable to coordinate clicks when available because they
    /// keep working across window movement, display scaling, and occlusion.
    let actions: [String]

    var centerX: Double { x + width / 2 }
    var centerY: Double { y + height / 2 }
}

final class ElementResolver {
    private let pid: pid_t
    private let maxDepth: Int

    init(pid: pid_t, maxDepth: Int = 32) {
        self.pid = pid
        self.maxDepth = maxDepth
    }

    func focusElement(byRole role: String, title: String? = nil) -> Bool {
        guard let resolved = resolve(byRole: role, title: title, preferFocused: false) else {
            return false
        }
        let result = AXUIElementSetAttributeValue(resolved.element, kAXFocusedAttribute as CFString, true as CFTypeRef)
        return result == .success
    }

    private static func boolAttr(_ element: AXUIElement, _ key: String) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success,
              let bool = value as? Bool else { return false }
        return bool
    }

    func focusAndReturnElement(role: String, title: String? = nil) -> ResolvedElement? {
        guard let el = resolve(byRole: role, title: title, preferFocused: true) ?? resolve(byRole: role, title: title) else {
            return nil
        }
        guard AXUIElementSetAttributeValue(el.element, kAXFocusedAttribute as CFString, true as CFTypeRef) == .success else {
            return nil
        }
        for _ in 0..<5 {
            if Self.boolAttr(el.element, kAXFocusedAttribute as String) { return el }
            usleep(20000)
        }
        return nil
    }
    func resolveAll() -> [ResolvedElement] {
        var elements: [ResolvedElement] = []
        var refCounter = 0
        let app = AXUIElementCreateApplication(pid)
        collectInteractive(from: app, into: &elements, counter: &refCounter, depth: 0)
        return elements
    }

    func resolve(byRef ref: Int) -> ResolvedElement? {
        let all = resolveAll()
        return all.first { $0.ref == ref }
    }

    func resolve(byRole role: String, title: String? = nil,
                 description: String? = nil, preferFocused: Bool = false) -> ResolvedElement? {
        let all = resolveAll()
        var matches = all.filter { $0.role.localizedCaseInsensitiveContains(role) }

        if let title = title {
            matches = matches.filter {
                ($0.title ?? "").localizedCaseInsensitiveContains(title) ||
                ($0.description ?? "").localizedCaseInsensitiveContains(title) ||
                ($0.value ?? "").localizedCaseInsensitiveContains(title)  // also search value
            }
        }
        if let desc = description {
            matches = matches.filter {
                ($0.description ?? "").localizedCaseInsensitiveContains(desc)
            }
        }

        if preferFocused, let focused = matches.first(where: { $0.focused }) {
            return focused
        }
        return matches.first
    }

    func waitForElement(role: String, title: String? = nil,
                        timeout: TimeInterval = 10.0) -> ResolvedElement? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let el = resolve(byRole: role, title: title) {
                return el
            }
            usleep(250000)
        }
        return nil
    }

    func waitForText(_ text: String, timeout: TimeInterval = 10.0) -> ResolvedElement? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let all = resolveAll()
            if let match = all.first(where: { ($0.value ?? "").localizedCaseInsensitiveContains(text) }) {
                return match
            }
            if let match = all.first(where: { ($0.title ?? "").localizedCaseInsensitiveContains(text) }) {
                return match
            }
            usleep(250000)
        }
        return nil
    }

    private func collectInteractive(from element: AXUIElement,
                                     into results: inout [ResolvedElement],
                                     counter: inout Int, depth: Int) {
        if depth > maxDepth { return }

        var roleVal: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleVal)
        let role = (roleVal as? String) ?? roleVal.map { String(describing: $0) } ?? ""

        let interactiveRoles: Set<String> = [
            "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
            "AXComboBox", "AXSlider", "AXTextField", "AXTextArea",
            "AXTextView", "AXMenuButton", "AXMenuItem", "AXMenuBarItem",
            "AXDisclosureTriangle", "AXLink", "AXHandle", "AXScrollBar", "AXTabGroup",
        ]

        // Collect this element if interactive
        if interactiveRoles.contains(role) {
            if let resolved = resolveElement(element, ref: counter, role: role) {
                results.append(resolved)
                counter += 1
            }
        }

        // Always recurse into children
        var children: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
           let childrenArray = children as? [AXUIElement] {
            for child in childrenArray {
                collectInteractive(from: child, into: &results, counter: &counter, depth: depth + 1)
            }
        }
    }

    private func resolveElement(_ element: AXUIElement, ref: Int, role: String) -> ResolvedElement? {
        var posVal: CFTypeRef?, sizeVal: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posVal) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeVal) == .success else {
            return nil
        }

        guard let positionRef = posVal,
              let sizeRef = sizeVal,
              CFGetTypeID(positionRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }
        let positionValue = positionRef as! AXValue
        let sizeValue = sizeRef as! AXValue
        guard AXValueGetType(positionValue) == .cgPoint,
              AXValueGetType(sizeValue) == .cgSize else {
            return nil
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &point),
              AXValueGetValue(sizeValue, .cgSize, &size) else {
            return nil
        }

        guard point.x >= 0 && point.y >= 0 && size.width > 0 && size.height > 0 else {
            return nil
        }

        let attrStr: (String) -> String? = { key in
            var val: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &val) == .success,
                  let str = val as? String, !str.isEmpty else { return nil }
            return str
        }

        let attrBool: (String) -> Bool = { key in
            var val: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &val) == .success,
                  let b = val as? Bool else { return false }
            return b
        }

        let attrValue: () -> String? = {
            var val: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &val) == .success else {
                return nil
            }
            if let str = val as? String, !str.isEmpty { return str }
            if let num = val as? NSNumber { return num.stringValue }
            return nil
        }

        var actionNames: CFArray?
        let actions: [String]
        if AXUIElementCopyActionNames(element, &actionNames) == .success,
           let names = actionNames as? [String] {
            actions = names
        } else {
            actions = []
        }

        return ResolvedElement(
            ref: ref,
            element: element,
            role: role,
            title: attrStr(kAXTitleAttribute),
            description: attrStr(kAXDescriptionAttribute),
            value: attrValue(),
            x: Double(point.x),
            y: Double(point.y),
            width: Double(size.width),
            height: Double(size.height),
            enabled: attrBool(kAXEnabledAttribute),
            focused: attrBool(kAXFocusedAttribute),
            identifier: attrStr(kAXIdentifierAttribute),
            actions: actions
        )
    }
}
