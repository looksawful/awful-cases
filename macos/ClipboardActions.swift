import AppKit
import Carbon
import ApplicationServices

// A snapshot is memory-only. Do not overwrite a newer clipboard owner.
struct ClipboardSnapshot: Equatable {
    private let items: [[NSPasteboard.PasteboardType: Data]]
    static func capture(_ board: NSPasteboard) -> ClipboardSnapshot? {
        let count = board.changeCount
        var items: [[NSPasteboard.PasteboardType: Data]] = []
        var bytes = 0
        guard let originals = board.pasteboardItems else {
            return board.types?.isEmpty != false && board.changeCount == count
                ? ClipboardSnapshot(items: []) : nil
        }
        for item in originals {
            var data: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                guard !type.rawValue.lowercased().contains("filepromise"),
                      let payload = item.data(forType: type),
                      payload.count <= 32 * 1024 * 1024 - bytes else { return nil }
                bytes += payload.count
                data[type] = payload
            }
            guard !data.isEmpty else { return nil }
            items.append(data)
        }
        return count == board.changeCount ? ClipboardSnapshot(items: items) : nil
    }

    func restore(_ board: NSPasteboard, ownedCount: Int) -> Bool {
        var objects: [NSPasteboardItem] = []
        for data in items {
            let item = NSPasteboardItem()
            for (type, payload) in data {
                guard item.setData(payload, forType: type) else { return false }
            }
            objects.append(item)
        }
        guard board.changeCount == ownedCount else { return false }
        board.clearContents()
        return objects.isEmpty || board.writeObjects(objects)
    }
}

func clipboardTransform(_ text: String, action: String) -> NSAttributedString? {
    if action == "layout", let map = LayoutCorrection.enabled(), let converted = map.convert(text) {
        return NSAttributedString(string: converted)
    }
    guard let action = CaseAction(rawValue: action) else { return nil }
    return NSAttributedString(string: transformCase(text, action))
}

// One shared WASD chord. Never claim these presets are universally conflict-free.
enum CaseShortcutPreset: String, CaseIterable {
    case controlCommandShift, controlShift, functionControl, off

    static let defaultPreset = CaseShortcutPreset.controlCommandShift

    var title: String {
        switch self {
        case .controlCommandShift: return "Control + Command + Shift"
        case .controlShift: return "Control + Shift (may conflict)"
        case .functionControl: return "Fn + Control (experimental)"
        case .off: return "Off"
        }
    }

    var modifiers: NSEvent.ModifierFlags? {
        switch self {
        case .controlCommandShift: return [.control, .command, .shift]
        case .controlShift: return [.control, .shift]
        case .functionControl: return [.function, .control]
        case .off: return nil
        }
    }

    static func saved(_ defaults: UserDefaults = .standard) -> CaseShortcutPreset {
        defaults.string(forKey: "CaseShortcutPreset").flatMap(Self.init(rawValue:)) ?? .defaultPreset
    }
}

// A passive shortcut recognizer. Never examine event characters or retain a typing history.
struct ShortcutGesture {
    private var layout = LayoutChord()
    private var layoutPair: NSEvent.ModifierFlags? = [.option, .shift]
    private var casePreset = CaseShortcutPreset.defaultPreset
    private var pending: (key: UInt16, action: String)?
    private var released = false
    private var blocked = false

    mutating func setLayoutPair(_ pair: NSEvent.ModifierFlags?) {
        layoutPair = pair
        reset()
    }

    mutating func setCasePreset(_ preset: CaseShortcutPreset) {
        casePreset = preset
        reset()
    }

    mutating func reset() {
        pending = nil
        released = false
        blocked = false
        layout = LayoutChord(pair: layoutPair ?? [.option, .shift])
    }

    mutating func cancel() {
        pending = nil
        released = false
        blocked = true
        layout.cancel()
    }

    mutating func event(_ type: NSEvent.EventType, key: UInt16, flags: NSEvent.ModifierFlags) -> String? {
        let held = flags.intersection([.command, .option, .shift, .control, .function])
        let modifiers = casePreset.modifiers
        if type == .keyDown {
            layout.cancel()
            if let pending, pending.key == key, held == modifiers { return nil }
            if pending != nil { cancel(); return nil }
            guard !blocked, let modifiers, held == modifiers else { cancel(); return nil }
            let bindings: [UInt16: String] = [
                UInt16(kVK_ANSI_W): "upper", UInt16(kVK_ANSI_S): "lower",
                UInt16(kVK_ANSI_A): "title", UInt16(kVK_ANSI_D): "toggle"
            ]
            if let action = bindings[key] {
                pending = (key, action)
                released = false
            } else { cancel() }
            return nil
        }
        if type == .keyUp {
            if pending?.key == key { released = true }
            else if pending != nil { cancel() }
        } else if type == .flagsChanged {
            // A layout gesture is independent of the WASD modifiers.
            if pending != nil, let modifiers, !held.isSubset(of: modifiers) { cancel() }
        } else {
            cancel()
            return nil
        }
        let layoutFire = type == .flagsChanged && layout.flags(held)
        if held.isEmpty {
            if let pending {
                if released {
                    reset()
                    return pending.action
                }
                return nil
            }
            let fire = !blocked && layoutPair != nil && layoutFire
            blocked = false
            return fire ? "layout" : nil
        }
        return nil
    }
}

// AX is used for context verification and selection only; text replacement
// always goes through one copy/transform/paste route.
private struct ClipboardTarget {
    let pid: pid_t
    let app: AXUIElement
    let field: AXUIElement

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func focused() -> ClipboardTarget? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != getpid() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(app, 0.4) == .success,
              let raw = attribute(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let field = raw as! AXUIElement
        var owner: pid_t = -1
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid else { return nil }
        let target = ClipboardTarget(pid: pid, app: app, field: field)
        return target.isCurrent() ? target : nil
    }

    func isCurrent() -> Bool {
        guard !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let raw = Self.attribute(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID(),
              CFEqual(raw, field),
              let role = Self.attribute(field, kAXRoleAttribute) as? String,
              role == kAXTextFieldRole || role == kAXTextAreaRole else { return false }
        var subrole: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole)
        guard status == .success || status == .noValue || status == .attributeUnsupported else { return false }
        if status == .success {
            guard let name = subrole as? String, name != kAXSecureTextFieldSubrole else { return false }
        }
        var selectedSettable = DarwinBoolean(false)
        var valueSettable = DarwinBoolean(false)
        let selectedStatus = AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &selectedSettable)
        let valueStatus = AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &valueSettable)
        return (selectedStatus == .success && selectedSettable.boolValue)
            || (valueStatus == .success && valueSettable.boolValue)
    }

    func read() -> SelectionSnapshot? {
        guard isCurrent(), let value = Self.attribute(field, kAXValueAttribute) as? String,
              value.utf16.count <= 1_000_000,
              let raw = Self.attribute(field, kAXSelectedTextRangeAttribute),
              CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        let ax = raw as! AXValue
        var range = CFRange()
        guard AXValueGetType(ax) == .cfRange, AXValueGetValue(ax, .cfRange, &range),
              range.location >= 0, range.length >= 0, range.location <= value.utf16.count,
              range.length <= value.utf16.count - range.location else { return nil }
        let ns = NSRange(location: range.location, length: range.length)
        guard let start = String.Index(value.utf16.index(value.utf16.startIndex, offsetBy: ns.location), within: value),
              let end = String.Index(value.utf16.index(value.utf16.startIndex, offsetBy: NSMaxRange(ns)), within: value) else { return nil }
        let text = String(value[start..<end])
        if ns.length > 0 {
            guard let selected = Self.attribute(field, kAXSelectedTextAttribute) as? String,
                  selected.utf8.elementsEqual(text.utf8) else { return nil }
        }
        return SelectionSnapshot(value: value, range: ns, text: text)
    }

    func requiresRichPayload(_ range: NSRange) -> Bool {
        guard isCurrent() else { return true }
        // Rich editors must not fall back to plain text, even when AX does
        // not expose the selected styles.
        if let identifier = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
           ["com.apple.Notes", "com.apple.iWork.Pages", "com.microsoft.Word"].contains(identifier) {
            return true
        }
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let parameter = AXValueCreate(.cfRange, &cfRange) else { return true }
        var raw: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(field,
                  kAXAttributedStringForRangeParameterizedAttribute as CFString, parameter, &raw) == .success,
              let styled = raw as? NSAttributedString, styled.length > 0 else { return false }
        var runs = 0
        styled.enumerateAttributes(in: NSRange(location: 0, length: styled.length)) { _, _, stop in
            runs += 1
            if runs > 1 { stop.pointee = true }
        }
        return runs > 1
    }

    func select(_ range: NSRange) -> Bool {
        guard isCurrent() else { return false }
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let ax = AXValueCreate(.cfRange, &cfRange) else { return false }
        return AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, ax) == .success
    }
}

private func sameSelection(_ a: SelectionSnapshot?, _ b: SelectionSnapshot) -> Bool {
    guard let a else { return false }
    return a.range == b.range && a.value.utf8.elementsEqual(b.value.utf8)
        && a.text.utf8.elementsEqual(b.text.utf8)
}

struct PastePayload {
    let text: String
    let item: NSPasteboardItem

    static func converted(_ board: NSPasteboard, original: String, action: String) -> PastePayload? {
        guard board.pasteboardItems?.count == 1,
              let plain = clipboardTransform(original, action: action)?.string else { return nil }
        let item = NSPasteboardItem()
        let types = board.types ?? []
        let richTypes: Set<NSPasteboard.PasteboardType> = [.rtf, .html, .rtfd]
        let textTypes: Set<NSPasteboard.PasteboardType> = [.string,
            NSPasteboard.PasteboardType("public.utf16-plain-text"),
            NSPasteboard.PasteboardType("public.utf16-external-plain-text"),
            NSPasteboard.PasteboardType("public.utf8-plain-text"),
            NSPasteboard.PasteboardType("NSStringPboardType"),
            NSPasteboard.PasteboardType("CorePasteboardFlavorType 0x75743136")]
        let hasRich = types.contains(where: richTypes.contains)
        // Unknown/opaque clipboard representations are not silently flattened
        // into plain text. Rich alternates are regenerated from supported data.
        guard !types.contains(where: {
            let name = $0.rawValue.lowercased()
            return name.contains("filepromise") || name.contains("file-url")
                || name.contains("image") || name == "public.png" || name == "public.tiff"
                || name == "com.adobe.pdf" || name.contains("multiple-text-selection")
        }),
        hasRich || types.allSatisfy(textTypes.contains) else { return nil }

        var htmlOutput: Data?
        if types.contains(.html) {
            guard let html = board.data(forType: .html),
                  let converted = convertedHTML(html, original: original, expected: plain, action: action)
            else { return nil }
            htmlOutput = converted
        }

        // Keep every supported native rich representation, including RTFD
        // without attachments. Validate its own exact attributed round trip.
        for (type, documentType) in [
            (NSPasteboard.PasteboardType.rtfd, NSAttributedString.DocumentType.rtfd),
            (.rtf, .rtf)
        ] where types.contains(type) {
            guard let data = board.data(forType: type), data.count <= 8 * 1024 * 1024,
                  let input = try? NSAttributedString(data: data, options: [.documentType: documentType],
                                                       documentAttributes: nil),
                  input.string.utf8.elementsEqual(original.utf8) else { return nil }
            var hasAttachment = false
            input.enumerateAttribute(.attachment, in: NSRange(location: 0, length: input.length)) { value, _, stop in
                if value != nil { hasAttachment = true; stop.pointee = true }
            }
            guard !hasAttachment, !input.string.contains("\u{fffc}") else { return nil }
            let transformed: NSAttributedString?
            if action == "layout", let map = LayoutCorrection.enabled() {
                transformed = attributedLayout(input, using: map)
            } else if let action = CaseAction(rawValue: action) {
                transformed = attributedCase(input, action)
            } else { transformed = nil }
            guard let transformed, transformed.string.utf8.elementsEqual(plain.utf8),
                  let encoded = try? transformed.data(from: NSRange(location: 0, length: transformed.length),
                                                   documentAttributes: [.documentType: documentType]),
                  let decoded = try? NSAttributedString(data: encoded, options: [.documentType: documentType],
                                                         documentAttributes: nil),
                  decoded.isEqual(to: transformed),
                  item.setData(encoded, forType: type) else { return nil }
            if htmlOutput == nil {
                htmlOutput = try? transformed.data(from: NSRange(location: 0, length: transformed.length),
                                                   documentAttributes: [.documentType: NSAttributedString.DocumentType.html])
            }
            guard htmlOutput != nil else { return nil }
        }

        if let htmlOutput, !item.setData(htmlOutput, forType: .html) { return nil }
        guard item.setString(plain, forType: .string) else { return nil }
        return PastePayload(text: plain, item: item)
    }
}

// The same transaction is exercised with a private pasteboard in tests.
struct ClipboardEditContext {
    let read: () -> SelectionSnapshot?
    let select: (NSRange) -> Bool
    let isCurrent: () -> Bool
    let sendKey: (UInt16) -> Bool
    let switchLayout: (String) -> Void
    var requiresRichPayload: (NSRange) -> Bool = { _ in false }
}

final class ClipboardActions {
    static let eventTag: Int64 = 0x4177436C6970
    private(set) var busy = false
    private var interrupted = false
    private var recovery: (ClipboardSnapshot, NSPasteboard, Int)?
    var hasRecovery: Bool { recovery != nil }

    func interrupt() { if busy { interrupted = true } }

    func restorePrevious() -> Bool {
        guard !busy, let (snapshot, board, count) = recovery else { return false }
        if board.changeCount != count {
            recovery = nil
            return false
        }
        let restored = snapshot.restore(board, ownedCount: count)
        if restored || board.changeCount != count { recovery = nil }
        return restored
    }

    private func key(_ code: UInt16, pid: pid_t) -> Bool {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let source = CGEventSource(stateID: .privateState) else { return false }
        source.userData = Self.eventTag
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    // Runs only after an explicit shortcut. Clipboard and selected text stay in RAM.
    @MainActor
    func run(_ action: String, expectedPID: pid_t) async -> String {
        guard !busy else { return "Busy" }
        guard AXIsProcessTrusted() else { return "Accessibility required" }
        guard let target = ClipboardTarget.focused(), target.pid == expectedPID else { return "Unsupported text field" }
        let context = ClipboardEditContext(read: target.read, select: target.select,
                                           isCurrent: target.isCurrent,
                                           sendKey: { code in
                                               target.isCurrent() && self.key(code, pid: target.pid)
                                           },
                                           switchLayout: { text in
                                               if target.isCurrent(), let map = LayoutCorrection.enabled() {
                                                   _ = map.switchInput(afterConverting: text)
                                               }
                                           }, requiresRichPayload: target.requiresRichPayload)
        return await execute(action, board: .general, context: context)
    }

    @MainActor
    func execute(_ action: String, board: NSPasteboard, context: ClipboardEditContext) async -> String {
        guard !busy else { return "Busy" }
        if let (_, pendingBoard, count) = recovery {
            if pendingBoard.changeCount == count { return "Restore previous clipboard first" }
            recovery = nil
        }
        guard let initial = context.read() else { return "Unsupported text field" }
        busy = true
        interrupted = false
        defer { busy = false }
        let originalCount = board.changeCount
        guard let saved = ClipboardSnapshot.capture(board), board.changeCount == originalCount else { return "Clipboard cannot be safely saved" }

        var selection = initial
        var selectedWord = false
        var ownedCount: Int?
        var pasteSent = false
        var verified = false

        func perform() async -> String {
            if initial.range.length == 0 {
                guard action == "layout", let range = layoutWordRange(in: initial.value, caret: initial.range.location),
                      sameSelection(context.read(), initial), board.changeCount == originalCount else { return "No selection" }
                let text = (initial.value as NSString).substring(with: range)
                guard let transformed = clipboardTransform(text, action: action), transformed.string != text else { return "No layout change" }
                selection = SelectionSnapshot(value: initial.value, range: range, text: text)
                guard context.select(range) else { return "Cannot select last word" }
                selectedWord = true
            }
            guard let expectedText = clipboardTransform(selection.text, action: action)?.string else { return "Unsupported transformation" }
            guard !expectedText.utf8.elementsEqual(selection.text.utf8) else { return "No change" }
            guard !interrupted, sameSelection(context.read(), selection), board.changeCount == originalCount,
                  context.sendKey(UInt16(kVK_ANSI_C)) else { return "Context changed before copy" }

            // Copy is accepted only when the clipboard content exactly matches AX selection.
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 20_000_000)
                let count = board.changeCount
                if count != originalCount {
                    if board.pasteboardItems?.count == 1,
                       let text = board.string(forType: .string),
                       text.utf8.elementsEqual(selection.text.utf8), board.changeCount == count {
                        ownedCount = count
                    }
                    break
                }
            }
            guard let copyCount = ownedCount else { return "Copy not verified" }
            guard !interrupted, sameSelection(context.read(), selection),
                  board.changeCount == copyCount,
                  let payload = PastePayload.converted(board, original: selection.text, action: action),
                  payload.text.utf8.elementsEqual(expectedText.utf8),
                  board.changeCount == copyCount else { return "Selection or format unsupported" }
            let rich = payload.item.types.contains(.rtf) || payload.item.types.contains(.rtfd) || payload.item.types.contains(.html)
            guard rich || !context.requiresRichPayload(selection.range) else { return "Cannot preserve formatting" }
            let expected = (selection.value as NSString).replacingCharacters(in: selection.range, with: payload.text)
            guard !interrupted, sameSelection(context.read(), selection), board.changeCount == copyCount else { return "Context changed before paste" }
            board.clearContents()
            ownedCount = board.changeCount
            guard board.writeObjects([payload.item]) else { return "Cannot prepare paste" }
            ownedCount = board.changeCount
            guard !interrupted, sameSelection(context.read(), selection), board.changeCount == ownedCount,
                  context.sendKey(UInt16(kVK_ANSI_V)) else { return "Context changed before paste" }
            pasteSent = true

            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 25_000_000)
                guard board.changeCount == ownedCount else { return "Clipboard changed by another app" }
                guard !interrupted, context.isCurrent() else { return "Paste not confirmed" }
                if let actual = context.read(), actual.value.utf8.elementsEqual(expected.utf8) {
                    verified = true
                    if action == "layout" { context.switchLayout(selection.text) }
                    return "Converted"
                }
            }
            return "Paste not confirmed"
        }

        let result = await perform()
        if selectedWord, !pasteSent, !interrupted, sameSelection(context.read(), selection) {
            _ = context.select(initial.range)
        }
        guard let count = ownedCount else {
            return board.changeCount == originalCount ? result : result + "; clipboard changed"
        }
        guard board.changeCount == count else { return result + "; newer clipboard preserved" }
        if pasteSent && !verified {
            // A late paste may still be pending. Do not feed it the old clipboard.
            recovery = (saved, board, count)
            return result + "; restore clipboard from menu"
        }
        guard saved.restore(board, ownedCount: count) else {
            if board.changeCount == count { recovery = (saved, board, count) }
            return result + "; clipboard restore failed"
        }
        return result
    }
}

// Installed only after explicit enablement in the app menu. This listener does
// not consume events, claim exclusive shortcuts, record text or request permissions.
final class ExternalShortcuts {
    private let actions = ClipboardActions()
    private var monitor: Any?
    private var activation: NSObjectProtocol?
    private var gesture = ShortcutGesture()
    private var layoutPair: NSEvent.ModifierFlags? = [.option, .shift]
    private var casePreset = CaseShortcutPreset.saved()
    private var frontPID: pid_t?
    private var eventEpoch: UInt64 = 0
    private let status: (String) -> Void
    var isEnabled: Bool { monitor != nil }
    var busy: Bool { actions.busy }
    var hasRecovery: Bool { actions.hasRecovery }

    init(status: @escaping (String) -> Void) { self.status = status }

    func setLayoutPair(_ pair: NSEvent.ModifierFlags?) {
        layoutPair = pair
        eventEpoch &+= 1
        gesture.setLayoutPair(pair)
        actions.interrupt()
    }

    func setCasePreset(_ preset: CaseShortcutPreset) {
        casePreset = preset
        eventEpoch &+= 1
        gesture.setCasePreset(preset)
        actions.interrupt()
    }

    func start() -> Bool {
        guard monitor == nil, AXIsProcessTrusted() else { return monitor != nil }
        gesture.setCasePreset(casePreset)
        gesture.setLayoutPair(layoutPair)
        frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [
            .flagsChanged, .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel
        ]) { [weak self] event in
            self?.receive(event)
        }
        guard monitor != nil else { return false }
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.eventEpoch &+= 1
            self?.gesture.setLayoutPair(self?.layoutPair)
            self?.frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            self?.actions.interrupt()
        }
        return true
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
        eventEpoch &+= 1
        actions.interrupt()
        gesture.setLayoutPair(layoutPair)
    }

    func restore() {
        status(actions.restorePrevious() ? "Previous clipboard restored" : "No owned clipboard to restore")
    }

    private func receive(_ event: NSEvent) {
        guard monitor != nil else { return }
        if let cg = event.cgEvent,
           cg.getIntegerValueField(.eventSourceUserData) == ClipboardActions.eventTag
            || cg.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return }
        eventEpoch &+= 1
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else {
            gesture.setLayoutPair(layoutPair)
            actions.interrupt()
            return
        }
        if actions.busy {
            actions.interrupt()
            gesture.setLayoutPair(layoutPair)
            return
        }
        if frontPID != pid {
            frontPID = pid
            gesture.setLayoutPair(layoutPair)
        }
        let key = event.type == .keyDown || event.type == .keyUp ? event.keyCode : 0
        guard let action = gesture.event(event.type, key: key, flags: event.modifierFlags) else { return }
        let epoch = eventEpoch
        Task { @MainActor [weak self] in
            guard let self, self.isEnabled, self.eventEpoch == epoch,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            self.status("Converting…")
            let result = await self.actions.run(action, expectedPID: pid)
            self.status(result)
        }
    }
}
