import AppKit
import ApplicationServices

let fixtureID = "awful-cases-ax-fixture"
let input = "before ПрИвЕт after"
let expected = "before ПРИВЕТ after"

// Only our own synthetic document is ever edited.
if CommandLine.arguments.contains("--fixture") {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 120),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "Awful Cases — synthetic AX test"
    let editor = NSTextView(frame: window.contentView!.bounds)
    editor.isRichText = false
    editor.isEditable = true
    editor.string = input
    editor.setAccessibilityIdentifier(fixtureID)
    window.contentView = editor
    window.center()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(editor)
    editor.setSelectedRange(NSRange(location: 7, length: 6))
    app.activate()
    // Bounded lifetime, including if the test parent disappears.
    Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { _ in
        NSApplication.shared.terminate(nil)
    }
    app.run()
    exit(0)
}

func fixtureAttribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(element, name as CFString, &value)
    return status == .success ? value : nil
}

func run() throws -> Int32 {
    guard AXIsProcessTrusted() else {
        print("BLOCKED: compiled test process lacks Accessibility permission")
        return 2
    }
    let previous = NSWorkspace.shared.frontmostApplication
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    child.arguments = ["--fixture"]
    try child.run()
    let pid = child.processIdentifier
    defer {
        let restore = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        if child.isRunning { child.terminate() }
        child.waitUntilExit()
        if restore { _ = previous?.activate(options: []) }
    }
    let target = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(target, 0.5)
    let deadline = Date().addingTimeInterval(5)
    var field: AXUIElement?
    var frontmostSeen = false
    var focusedSeen = false
    var identifierSeen = false
    while Date() < deadline && child.isRunning {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { frontmostSeen = true }
        if let raw = fixtureAttribute(target, kAXFocusedUIElementAttribute),
           CFGetTypeID(raw) == AXUIElementGetTypeID() {
            let element = raw as! AXUIElement
            focusedSeen = true
            if (fixtureAttribute(element, kAXIdentifierAttribute) as? String) == fixtureID {
                identifierSeen = true
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                    field = element
                    break
                }
            }
        }
        Thread.sleep(forTimeInterval: 0.05)
    }
    guard let field,
          (fixtureAttribute(field, kAXValueAttribute) as? String) == input,
          (fixtureAttribute(field, kAXSelectedTextAttribute) as? String) == "ПрИвЕт" else {
        print("BLOCKED: synthetic field not focused or selection unavailable; frontmost=\(frontmostSeen) focused=\(focusedSeen) identifier=\(identifierSeen)")
        return 2
    }
    var settable = DarwinBoolean(false)
    let status = AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &settable)
    print("AXSelectedText settable: \(status.rawValue) / \(settable.boolValue)")
    let started = Date()
    let result = applyAXCase(.upper, inVerifiedPlainField: field, pid: pid)
    let actual = fixtureAttribute(field, kAXValueAttribute) as? String
    print("AX outcome: \(result); elapsed ms: \(Int(Date().timeIntervalSince(started) * 1000))")
    guard result == .changed, actual == expected else {
        print("FAIL: cross-process AX replacement")
        return 1
    }
    print("PASS: cross-process AX replacement")
    return 0
}

exit(try run())
