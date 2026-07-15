import ApplicationServices
import Foundation

struct ElementNode: Codable {
    let role: String
    let title: String?
    let description: String?
    let value: String?
    let position: [String: Double]?
    let size: [String: Double]?
    let enabled: Bool?
    let focused: Bool?
    let identifier: String?
    let actions: [String]?
    let children: [ElementNode]?
    let childCount: Int?

    enum CodingKeys: String, CodingKey {
        case role, title, description, value, position, size
        case enabled, focused, identifier, actions, children, childCount
    }

    func search(role: String? = nil, title: String? = nil, substring: Bool = true) -> [ElementNode] {
        var results: [ElementNode] = []
        _search(into: &results, role: role, title: title, substring: substring)
        return results
    }

    private func _search(into results: inout [ElementNode], role: String?, title: String?, substring: Bool) {
        var roleMatch = true
        var titleMatch = true

        if let role = role {
            roleMatch = self.role.localizedCaseInsensitiveContains(role)
        }
        if let title = title, let nodeTitle = self.title {
            if substring {
                titleMatch = nodeTitle.localizedCaseInsensitiveContains(title)
            } else {
                titleMatch = nodeTitle.caseInsensitiveCompare(title) == .orderedSame
            }
        } else if title != nil && self.title == nil {
            titleMatch = false
        }

        if roleMatch && titleMatch {
            results.append(self)
        }

        if let children = children {
            for child in children {
                child._search(into: &results, role: role, title: title, substring: substring)
            }
        }
    }

    var centerPoint: (x: Double, y: Double)? {
        guard let pos = position, let sz = size,
              let px = pos["x"], let py = pos["y"],
              let w = sz["width"], let h = sz["height"] else { return nil }
        return (px + w / 2, py + h / 2)
    }
}

final class AccessibilityTree {
    private let maxDepth: Int

    static func requireAccessibilityPermission() throws {
        guard AXIsProcessTrusted() else {
            throw AgentError.accessibilityDenied
        }
    }

    init(maxDepth: Int = 32) {
        self.maxDepth = maxDepth
    }

    func dump(pid: pid_t) throws -> ElementNode {
        try Self.requireAccessibilityPermission()
        let app = AXUIElementCreateApplication(pid)
        var role: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(app, kAXRoleAttribute as CFString, &role)
        guard result == .success else {
            throw AgentError.accessibilityDenied
        }
        return traverse(element: app, depth: 0)
    }

    private func traverse(element: AXUIElement, depth: Int) -> ElementNode {
        if depth > maxDepth {
            return ElementNode(
                role: "...",
                title: nil, description: nil, value: nil,
                position: nil, size: nil,
                enabled: nil, focused: nil, identifier: nil, actions: nil,
                children: nil, childCount: nil
            )
        }

        let role = attrString(element, key: kAXRoleAttribute) ?? "unknown"
        let title = attrString(element, key: kAXTitleAttribute)
        let desc = attrString(element, key: kAXDescriptionAttribute)
        let value = attrValue(element, key: kAXValueAttribute)
        let identifier = attrString(element, key: kAXIdentifierAttribute)
        let actions = actionNames(element)

        let position = attrPoint(element, key: kAXPositionAttribute)
        let size = attrSize(element, key: kAXSizeAttribute)

        let enabled: Bool? = {
            var val: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &val) == .success,
                  let boolVal = val as? Bool else { return nil }
            return boolVal
        }()

        let focused: Bool? = {
            var val: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXFocusedAttribute as CFString, &val) == .success,
                  let boolVal = val as? Bool else { return nil }
            return boolVal
        }()

        var childElements: [AXUIElement] = []
        var cfChildren: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &cfChildren) == .success,
           let childrenArray = cfChildren as? [AXUIElement] {
            childElements = childrenArray
        }

        let childNodes: [ElementNode]?
        let childCount: Int?
        if childElements.isEmpty {
            childNodes = nil
            childCount = nil
        } else if depth + 1 > maxDepth {
            childNodes = nil
            childCount = childElements.count
        } else {
            childNodes = childElements.map { traverse(element: $0, depth: depth + 1) }
            childCount = nil
        }

        return ElementNode(
            role: role,
            title: title,
            description: desc,
            value: value,
            position: position,
            size: size,
            enabled: enabled,
            focused: focused,
            identifier: identifier,
            actions: actions,
            children: childNodes,
            childCount: childCount
        )
    }

    private func actionNames(_ element: AXUIElement) -> [String]? {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success,
              let values = names as? [String], !values.isEmpty else { return nil }
        return values
    }

    private func attrString(_ element: AXUIElement, key: String) -> String? {
        var cfValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &cfValue) == .success else {
            return nil
        }
        if let str = cfValue as? String {
            return str.isEmpty ? nil : str
        }
        return nil
    }

    private func attrValue(_ element: AXUIElement, key: String) -> String? {
        var cfValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &cfValue) == .success else {
            return nil
        }
        if let str = cfValue as? String {
            return str.isEmpty ? nil : str
        }
        if let num = cfValue as? NSNumber {
            return num.stringValue
        }
        return String(describing: cfValue)
    }

    private func attrPoint(_ element: AXUIElement, key: String) -> [String: Double]? {
        var cfValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &cfValue) == .success else {
            return nil
        }
        guard let rawValue = cfValue,
              CFGetTypeID(rawValue) == AXValueGetTypeID() else { return nil }
        let value = rawValue as! AXValue
        guard AXValueGetType(value) == .cgPoint else { return nil }
        var point = CGPoint.zero
        if AXValueGetValue(value, .cgPoint, &point) {
            return ["x": Double(point.x), "y": Double(point.y)]
        }
        return nil
    }

    private func attrSize(_ element: AXUIElement, key: String) -> [String: Double]? {
        var cfValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &cfValue) == .success else {
            return nil
        }
        guard let rawValue = cfValue,
              CFGetTypeID(rawValue) == AXValueGetTypeID() else { return nil }
        let value = rawValue as! AXValue
        guard AXValueGetType(value) == .cgSize else { return nil }
        var size = CGSize.zero
        if AXValueGetValue(value, .cgSize, &size) {
            return ["width": Double(size.width), "height": Double(size.height)]
        }
        return nil
    }
}

enum AgentError: Error, CustomStringConvertible {
    case accessibilityDenied
    case appNotFound(String)
    case noPidFound(String)

    var description: String {
        switch self {
        case .accessibilityDenied:
            return "Accessibility permission denied for this AppAgent executable. Run `appagent doctor`, then grant the launching app or terminal in System Settings > Privacy & Security > Accessibility."
        case .appNotFound(let name):
            return "Application not found: \(name)"
        case .noPidFound(let name):
            return "No running process found for: \(name)"
        }
    }
}
