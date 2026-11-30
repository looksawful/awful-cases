import AppKit
import ApplicationServices

private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
        return nil
    }
    return value
}

// Main-thread only. The caller must positively identify a plain-text control;
// AXTextField/AXTextArea roles alone cannot establish that formatting is absent.
// No clipboard fallback or whole-field write.
func applyAXCase(_ action: CaseAction, inVerifiedPlainField element: AXUIElement,
                 pid: pid_t) -> SelectionOutcome {
    guard AXIsProcessTrusted() else { return .permissionDenied }
    var owner: pid_t = 0
    guard AXUIElementGetPid(element, &owner) == .success, owner == pid else {
        return .contextChanged
    }

    let app = AXUIElementCreateApplication(pid)
    func isCurrent() -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let focused = attribute(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        return CFEqual(focused, element)
    }

    func isEditable() -> Bool {
        guard let role = attribute(element, kAXRoleAttribute) as? String,
              role == kAXTextFieldRole || role == kAXTextAreaRole,
              (attribute(element, kAXSubroleAttribute) as? String) != kAXSecureTextFieldSubrole else {
            return false
        }
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString,
                                             &settable) == .success && settable.boolValue
    }

    guard isCurrent() else { return .contextChanged }
    return applyCase(action, read: {
        guard isCurrent(), isEditable(),
              let value = attribute(element, kAXValueAttribute) as? String,
              let selected = attribute(element, kAXSelectedTextAttribute) as? String,
              let rawRange = attribute(element, kAXSelectedTextRangeAttribute),
              CFGetTypeID(rawRange) == AXValueGetTypeID() else { return nil }
        let axRange = rawRange as! AXValue
        var range = CFRange()
        guard AXValueGetType(axRange) == .cfRange,
              AXValueGetValue(axRange, .cfRange, &range) else { return nil }
        return SelectionSnapshot(value: value, range: NSRange(location: range.location,
                                                               length: range.length), text: selected)
    }, replace: { text in
        guard isCurrent(), isEditable() else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString,
                                            text as CFString) == .success
    }, readValue: {
        guard isCurrent() else { return nil }
        return attribute(element, kAXValueAttribute) as? String
    })
}
