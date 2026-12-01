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
var gesture = ShortcutGesture()
let mods: NSEvent.ModifierFlags = [.command,.option,.shift]
check(gesture.event(.keyDown, key: UInt16(kVK_ANSI_W), flags: mods) == nil, "arm upper")
check(gesture.event(.keyUp, key: UInt16(kVK_ANSI_W), flags: mods) == nil, "wait modifiers")
check(gesture.event(.flagsChanged, key: 0, flags: []) == "upper", "dispatch once")
check(gesture.event(.flagsChanged, key: 0, flags: []) == nil, "no repeat")
_ = gesture.event(.flagsChanged, key: 0, flags: [.option])
_ = gesture.event(.flagsChanged, key: 0, flags: [.option,.shift])
check(gesture.event(.flagsChanged, key: 0, flags: []) == "layout", "layout gesture")
_ = gesture.event(.flagsChanged, key: 0, flags: [.option])
_ = gesture.event(.flagsChanged, key: 0, flags: [.option,.shift])
_ = gesture.event(.keyDown, key: UInt16(kVK_ANSI_X), flags: [.option,.shift])
check(gesture.event(.flagsChanged, key: 0, flags: []) == nil, "typing cancels")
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
        }, switchLayout: { _ in self.layoutSwitches += 1 })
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
    let html = NSPasteboardItem()
    _ = html.setString("abc", forType: .string)
    _ = html.setString("<b>abc</b>", forType: .html)
    board.clearContents()
    _ = board.writeObjects([html])
    check(PastePayload.converted(board, original: "abc", action: "upper") == nil, "HTML-only rich refusal")
}
Task { @MainActor in
    await transactionChecks()
    print("Clipboard/shortcuts: \(checks-failures)/\(checks)")
    board.releaseGlobally()
    exit(failures == 0 ? 0 : 1)
}
RunLoop.main.run()
