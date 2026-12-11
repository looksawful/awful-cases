import AppKit
import Carbon

var checks = 0
var failures = 0
func check(_ value: Bool, _ name: String) {
    checks += 1
    if !value { failures += 1; print("FAIL: \(name)") }
}

let board = NSPasteboard.withUniqueName()
let first = NSPasteboardItem()
_ = first.setString("original", forType: .string)
let second = NSPasteboardItem()
let custom = NSPasteboard.PasteboardType("ru.looksawful.test.binary")
_ = second.setData(Data([0,1,2,255]), forType: custom)
board.clearContents()
_ = board.writeObjects([first, second])
let before = board.changeCount
if let saved = ClipboardSnapshot.capture(board) {
    board.clearContents()
    _ = board.setString("temporary", forType: .string)
    let ours = board.changeCount
    check(saved.restore(board, ownedCount: ours), "restore")
    check(board.pasteboardItems?.count == 2, "multiple items")
    check(board.pasteboardItems?.first?.string(forType: .string) == "original", "text")
    check(board.pasteboardItems?.last?.data(forType: custom) == Data([0,1,2,255]), "binary")
    board.clearContents()
    _ = board.setString("new user data", forType: .string)
    check(!saved.restore(board, ownedCount: ours), "new owner not overwritten")
    check(board.string(forType: .string) == "new user data", "preserve new data")
} else {
    check(false, "snapshot")
}
check(board.changeCount != before, "change count")
for (name, input, expected) in [
    ("upper", "aB мир", "AB МИР"), ("lower", "aB мир", "ab мир"),
    ("title", "aB мир", "Ab Мир"), ("toggle", "aB мир", "Ab МИР"),
    ("layout", "ghbdtn", "привет")
] {
    check(clipboardTransform(input, action: name)?.string == expected, name)
}
// A user's global opt-in survives new controller instances; disabling clears it.
let suite = "ru.looksawful.awfulcases.test." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let preferences = GlobalShortcutPreference(defaults: defaults)
check(!preferences.enabled, "global shortcuts initially opt-in")
preferences.enabled = true
check(GlobalShortcutPreference(defaults: defaults).enabled, "enabled setting survives restart")
preferences.enabled = false
check(!GlobalShortcutPreference(defaults: defaults).enabled, "disable survives restart")
var gesture = ShortcutGesture()
let mods: NSEvent.ModifierFlags = [.control,.command,.shift]
check(gesture.event(.keyDown, key: UInt16(kVK_ANSI_W), flags: mods) == nil, "arm upper")
check(gesture.event(.keyUp, key: UInt16(kVK_ANSI_W), flags: mods) == nil, "wait modifiers")
check(gesture.event(.flagsChanged, key: 0, flags: []) == "upper", "dispatch once")
check(gesture.event(.flagsChanged, key: 0, flags: []) == nil, "no repeat")
let oldMods: NSEvent.ModifierFlags = [.command,.option,.shift]
_ = gesture.event(.keyDown, key: UInt16(kVK_ANSI_A), flags: oldMods)
_ = gesture.event(.keyUp, key: UInt16(kVK_ANSI_A), flags: oldMods)
check(gesture.event(.flagsChanged, key: 0, flags: []) == nil, "old conflicting shortcut ignored")
let fourMods: NSEvent.ModifierFlags = [.control,.command,.option,.shift]
_ = gesture.event(.keyDown, key: UInt16(kVK_ANSI_D), flags: fourMods)
_ = gesture.event(.keyUp, key: UInt16(kVK_ANSI_D), flags: fourMods)
check(gesture.event(.flagsChanged, key: 0, flags: []) == nil, "four modifiers rejected")


_ = gesture.event(.flagsChanged, key: 0, flags: [.option])
_ = gesture.event(.flagsChanged, key: 0, flags: [.option,.shift])
check(gesture.event(.flagsChanged, key: 0, flags: []) == "layout", "layout gesture")
_ = gesture.event(.flagsChanged, key: 0, flags: [.option])
_ = gesture.event(.flagsChanged, key: 0, flags: [.option,.shift])
_ = gesture.event(.keyDown, key: UInt16(kVK_ANSI_X), flags: [.option,.shift])
check(gesture.event(.flagsChanged, key: 0, flags: []) == nil, "typing cancels")
for preset in CaseShortcutPreset.allCases {
    var g = ShortcutGesture()
    g.setCasePreset(preset)
    g.setLayoutPair([.option,.shift])
    for (key, action) in [(kVK_ANSI_W,"upper"), (kVK_ANSI_S,"lower"), (kVK_ANSI_A,"title"), (kVK_ANSI_D,"toggle")] {
        let flags = preset.modifiers ?? mods
        _ = g.event(.keyDown, key: UInt16(key), flags: flags)
        _ = g.event(.keyUp, key: UInt16(key), flags: flags)
        check(g.event(.flagsChanged, key: 0, flags: []) == (preset == .off ? nil : action), "\(preset.rawValue) \(action)")
    }
    _ = g.event(.flagsChanged, key: 0, flags: [.option])
    _ = g.event(.flagsChanged, key: 0, flags: [.option,.shift])
    check(g.event(.flagsChanged, key: 0, flags: []) == "layout", "layout independent of preset")
    g.setLayoutPair(nil)
    _ = g.event(.flagsChanged, key: 0, flags: [.option])
    _ = g.event(.flagsChanged, key: 0, flags: [.option,.shift])
    check(g.event(.flagsChanged, key: 0, flags: []) == nil, "layout disabled independently")
}
// Production transaction with synthetic editor and a private pasteboard.
final class Fixture {
    var value: String
    var range: NSRange
    var current = true
    var copyCount = 0
    var pasteCount = 0
    var layoutSwitches = 0
    var loseFocusOnCopy = false
    var changeClipboardOnPaste = false
    var acknowledgePaste = true
    var richRequired = false
    let board: NSPasteboard
    let controller = ClipboardActions()

    init(_ value: String, _ range: NSRange, board: NSPasteboard) {
        self.value = value
        self.range = range
        self.board = board
    }

    var context: ClipboardEditContext {
        ClipboardEditContext(read: {
            guard self.current else { return nil }
            return SelectionSnapshot(value: self.value, range: self.range,
                                     text: (self.value as NSString).substring(with: self.range))
        }, select: { range in
            guard self.current else { return false }
            self.range = range
            return true
        }, isCurrent: { self.current }, sendKey: { code in
            if code == UInt16(kVK_ANSI_C) {
                self.copyCount += 1
                self.board.clearContents()
                _ = self.board.setString((self.value as NSString).substring(with: self.range), forType: .string)
                if self.loseFocusOnCopy { self.current = false }
                return true
            }
            guard code == UInt16(kVK_ANSI_V), let text = self.board.string(forType: .string) else { return false }
            self.pasteCount += 1
            if self.acknowledgePaste {
                self.value = (self.value as NSString).replacingCharacters(in: self.range, with: text)
                self.range = NSRange(location: self.range.location + text.utf16.count, length: 0)
            }
            if self.changeClipboardOnPaste {
                self.board.clearContents()
                _ = self.board.setString("new user clipboard", forType: .string)
            }
            return true
        }, switchLayout: { _ in self.layoutSwitches += 1 }, requiresRichPayload: { _ in self.richRequired })
    }
}

@MainActor
func transactionChecks() async {
    func prepare(_ text: String, _ range: NSRange) -> Fixture {
        board.clearContents()
        _ = board.setString("saved", forType: .string)
        return Fixture(text, range, board: board)
    }
    for (action, input, expected) in [
        ("upper", "aB мир", "AB МИР"), ("lower", "aB мир", "ab мир"),
        ("title", "aB мир", "Ab Мир"), ("toggle", "aB мир", "Ab МИР"),
        ("layout", "ghbdtn", "привет")
    ] {
        let f = prepare("pre " + input + " post", NSRange(location: 4, length: input.utf16.count))
        let status = await f.controller.execute(action, board: board, context: f.context)
        check(status == "Converted" && f.value == "pre " + expected + " post", "transaction " + action)
        check(f.copyCount == 1 && f.pasteCount == 1, "one copy and paste " + action)
        check(board.string(forType: .string) == "saved", "restored clipboard " + action)
        check(f.layoutSwitches == (action == "layout" ? 1 : 0), "layout switch " + action)
    }
    let richRequired = prepare("ghbdtn", NSRange(location: 0, length: 6))
    richRequired.richRequired = true
    let refused = await richRequired.controller.execute("layout", board: board, context: richRequired.context)
    check(refused.contains("format") && richRequired.pasteCount == 0 && richRequired.value == "ghbdtn", "rich editor refuses plain-only copy")
    check(board.string(forType: .string) == "saved", "rich refusal restores clipboard")
    let noSelection = prepare("word", NSRange(location: 4, length: 0))
    let absent = await noSelection.controller.execute("upper", board: board, context: noSelection.context)
    check(absent == "No selection" && noSelection.copyCount == 0 && noSelection.pasteCount == 0, "no selection")
    let last = prepare("pre ghbdtn", NSRange(location: 10, length: 0))
    let lastStatus = await last.controller.execute("layout", board: board, context: last.context)
    check(lastStatus == "Converted" && last.value == "pre привет", "last word transaction")
    let stale = prepare("abc", NSRange(location: 0, length: 3))
    stale.loseFocusOnCopy = true
    _ = await stale.controller.execute("upper", board: board, context: stale.context)
    check(stale.pasteCount == 0 && stale.value == "abc", "focus change prevents paste")
    check(board.string(forType: .string) == "saved", "focus change restores clipboard")
    let race = prepare("abc", NSRange(location: 0, length: 3))
    race.changeClipboardOnPaste = true
    let raceStatus = await race.controller.execute("upper", board: board, context: race.context)
    check(raceStatus.contains("newer clipboard preserved") && board.string(forType: .string) == "new user clipboard", "concurrent clipboard preserved")
    let pending = prepare("abc", NSRange(location: 0, length: 3))
    pending.acknowledgePaste = false
    let pendingStatus = await pending.controller.execute("upper", board: board, context: pending.context)
    check(pendingStatus.contains("restore clipboard from menu") && pending.controller.hasRecovery, "unconfirmed paste recovery")
    check(board.string(forType: .string) == "ABC", "do not replace pending paste payload")
    check(pending.controller.restorePrevious() && board.string(forType: .string) == "saved", "manual recovery")
    let rich = NSMutableAttributedString(string: "abc", attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.red])
    let rtf = try! rich.data(from: NSRange(location: 0, length: rich.length),
                             documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    let item = NSPasteboardItem()
    _ = item.setString("abc", forType: .string)
    _ = item.setData(rtf, forType: .rtf)
    board.clearContents()
    _ = board.writeObjects([item])
    let payload = PastePayload.converted(board, original: "abc", action: "upper")
    let styled = payload?.item.data(forType: .rtf).flatMap {
        try? NSAttributedString(data: $0, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
    }
    check(styled?.string == "ABC" && styled?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .red, "rich payload preserves style")
    check(payload?.item.data(forType: .html) != nil, "RTF also provides HTML for rich recipients")
    let html = NSPasteboardItem()
    _ = html.setString("ghbdtn", forType: .string)
    _ = html.setString("<p><b>ghb</b><a href='https://example.com'>dtn</a></p>", forType: .html)
    board.clearContents()
    _ = board.writeObjects([html])
    let htmlPayload = PastePayload.converted(board, original: "ghbdtn", action: "layout")
    let htmlText = htmlPayload?.item.string(forType: .html) ?? ""
    check(htmlPayload?.text == "привет", "HTML-only layout supported")
    check(htmlText.contains("при") && htmlText.contains("вет") && htmlText.contains("https://example.com") && htmlText.contains("<b>"), "HTML formatting and link preserved")
    let mismatch = NSPasteboardItem()
    _ = mismatch.setString("abc", forType: .string)
    _ = mismatch.setString("<b>different</b>", forType: .html)
    board.clearContents()
    _ = board.writeObjects([mismatch])
    check(PastePayload.converted(board, original: "abc", action: "upper") == nil, "mismatched HTML refused")
    let cocoa = NSPasteboardItem()
    _ = cocoa.setString("ghbdtn", forType: .string)
    _ = cocoa.setString("<html><head><style>.bold{font-weight:bold}</style></head><body>\n<p class='bold'>ghb</p>\n<p>dtn</p>\n</body></html>", forType: .html)
    _ = cocoa.setString("ghb\ndtn", forType: .string)
    board.clearContents()
    _ = board.writeObjects([cocoa])
    let multiline = PastePayload.converted(board, original: "ghb\ndtn", action: "layout")
    let markup = multiline?.item.string(forType: .html) ?? ""
    check(multiline?.text == "при\nвет" && markup.contains("font-weight:bold") && markup.contains("при") && markup.contains("вет"), "HTML paragraphs and indentation preserved")
    let native = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
    native.isRichText = true
    let originalStyled = NSMutableAttributedString(string: "ghbdtn", attributes: [.font: NSFont.systemFont(ofSize: 16)])
    originalStyled.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 16), range: NSRange(location: 0, length: 3))
    originalStyled.addAttribute(.link, value: URL(string: "https://example.com")!, range: NSRange(location: 3, length: 3))
    native.textStorage!.setAttributedString(originalStyled)
    native.setSelectedRange(NSRange(location: 0, length: 6))
    board.clearContents()
    check(native.writeSelection(to: board, types: native.writablePasteboardTypes), "native rich copy")
    let nativePayload = PastePayload.converted(board, original: "ghbdtn", action: "layout")
    check(nativePayload != nil, "native rich conversion")
    if let nativePayload {
        board.clearContents()
        _ = board.writeObjects([nativePayload.item])
        check(native.readSelection(from: board, type: .rtf), "native RTF paste")
        check(native.string == "привет", "native editor text")
        let attributes = native.textStorage!
        if attributes.length == 6 {
            let bold = (attributes.attribute(.font, at: 0, effectiveRange: nil) as? NSFont).map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) }
            check(bold == true && attributes.attribute(.link, at: 3, effectiveRange: nil) != nil, "native editor retains bold and link")
        } else { check(false, "native editor retains bold and link") }
    }
    let rtfd = try! originalStyled.data(from: NSRange(location: 0, length: 6), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
    let rtfdItem = NSPasteboardItem()
    _ = rtfdItem.setString("ghbdtn", forType: .string)
    _ = rtfdItem.setData(rtfd, forType: .rtfd)
    board.clearContents()
    _ = board.writeObjects([rtfdItem])
    let rtfdPayload = PastePayload.converted(board, original: "ghbdtn", action: "layout")
    check(rtfdPayload?.text == "привет" && rtfdPayload?.item.data(forType: .rtfd) != nil, "text-only RTFD preserved")
    let attachment = NSMutableAttributedString(attributedString: originalStyled)
    attachment.append(NSAttributedString(attachment: NSTextAttachment()))
    let attachmentData = try! attachment.data(from: NSRange(location: 0, length: attachment.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
    let attachmentItem = NSPasteboardItem()
    _ = attachmentItem.setString(attachment.string, forType: .string)
    _ = attachmentItem.setData(attachmentData, forType: .rtfd)
    board.clearContents()
    _ = board.writeObjects([attachmentItem])
    check(PastePayload.converted(board, original: attachment.string, action: "layout") == nil, "attachment refusal")
    native.isRichText = false
    native.string = "abc"
    native.setSelectedRange(NSRange(location: 0, length: 3))
    board.clearContents()
    check(native.writeSelection(to: board, types: native.writablePasteboardTypes), "native plain copy")
    check(PastePayload.converted(board, original: "abc", action: "upper")?.text == "ABC", "legacy plain clipboard aliases supported")
    let opaque = NSPasteboardItem()
    _ = opaque.setString("ghbdtn", forType: .string)
    _ = opaque.setData(Data([0,1,2]), forType: NSPasteboard.PasteboardType("com.apple.notes.richtext"))
    board.clearContents()
    _ = board.writeObjects([opaque])
    check(PastePayload.converted(board, original: "ghbdtn", action: "layout") == nil, "opaque Notes style cannot be flattened")

}
Task { @MainActor in
    await transactionChecks()
    print("Clipboard/shortcuts: \(checks-failures)/\(checks)")
    board.releaseGlobally()
    exit(failures == 0 ? 0 : 1)
}
RunLoop.main.run()
