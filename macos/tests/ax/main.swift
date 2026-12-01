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

@MainActor
func run() async throws -> Int32 {
    let capabilityOnly = CommandLine.arguments.contains("--capability")
    let clipboardLive = CommandLine.arguments.contains("--clipboard-live")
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
                if capabilityOnly || NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                    field = element
                    break
                }
            }
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }
    guard let field,
          (fixtureAttribute(field, kAXValueAttribute) as? String) == input,
          (fixtureAttribute(field, kAXSelectedTextAttribute) as? String) == "ПрИвЕт" else {
        print("BLOCKED: synthetic field not focused or selection unavailable; frontmost=\(frontmostSeen) focused=\(focusedSeen) identifier=\(identifierSeen)")
        return 2
    }
    if clipboardLive {
        // Only the verified, foreground fixture PID/field is a permitted target.
        let board = NSPasteboard.general
        guard let before = ClipboardSnapshot.capture(board) else {
            print("BLOCKED: clipboard cannot be safely snapshotted")
            return 2
        }
        let controller = ClipboardActions()
        let outcome = await controller.run("upper", expectedPID: pid)
        let actual = fixtureAttribute(field, kAXValueAttribute) as? String
        let restored = ClipboardSnapshot.capture(board) == before
        print("Clipboard outcome: \(outcome); original clipboard restored=\(restored)")
        if controller.hasRecovery {
            // Stop the disposable recipient before explicitly recovering its clipboard.
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
            print("Recovery: \(controller.restorePrevious())")
        }
        guard outcome == "Converted", actual == expected, restored else { return 1 }
        print("PASS: real cross-process copy/transform/paste")
        return 0
    }
    var settable = DarwinBoolean(false)
    let status = AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &settable)
    print("AXSelectedText settable: \(status.rawValue) / \(settable.boolValue)")
    let started = Date()
    if capabilityOnly {
        // Diagnostic only: this child is our own disposable plain-text editor.
        // Never bypass applyAXCase's foreground guard in production.
        var owner: pid_t = -1
        guard child.isRunning, AXUIElementGetPid(field, &owner) == .success,
              owner == pid, (fixtureAttribute(field, kAXIdentifierAttribute) as? String) == fixtureID,
              status == .success, settable.boolValue else {
            print("BLOCKED: synthetic AX field identity or write capability not established")
            return 2
        }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
            guard applyAXCase(.upper, inVerifiedPlainField: field, pid: pid) == .contextChanged,
                  (fixtureAttribute(field, kAXValueAttribute) as? String) == input else {
                print("FAIL: production focus guard")
                return 1
            }
            print("PASS: production adapter refuses background edit")
        }
        let write = AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString,
                                                 transformCase("ПрИвЕт", .upper) as CFString)
        let actual = fixtureAttribute(field, kAXValueAttribute) as? String
        guard write == .success, actual == expected else {
            print("FAIL: fixture-only AX write: \(write.rawValue)")
            return 1
        }
        print("PASS: fixture-only cross-process AX write; elapsed ms: \(Int(Date().timeIntervalSince(started) * 1000))")
        return 0
    }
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

Task { @MainActor in
    do { exit(try await run()) } catch { print("FAIL: \(error)"); exit(1) }
}
RunLoop.main.run()
