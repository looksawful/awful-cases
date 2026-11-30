import AppKit
import ApplicationServices

let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
editor.isRichText = false
editor.string = "before ПрИвЕт after"
editor.setSelectedRange(NSRange(location: 7, length: 6))

let outcome = applyCase(.upper, read: {
    let range = editor.selectedRange()
    return SelectionSnapshot(value: editor.string, range: range,
                             text: (editor.string as NSString).substring(with: range))
}, replace: { text in
    editor.replaceCharacters(in: editor.selectedRange(), with: text)
    return true
}, readValue: { editor.string })

guard outcome == .changed, editor.string == "before ПРИВЕТ after" else {
    print("FAIL: replace only selected text in plain NSTextView")
    exit(1)
}
print("PASS: native plain text field selection")

var checks = 1
var failures = 0
func check(_ condition: Bool, _ message: String) {
    checks += 1
    if !condition { failures += 1; print("FAIL: \(message)") }
}

for (action, expected) in [(CaseAction.lower, "привет"), (.title, "Привет"), (.toggle, "пРиВеТ")] {
    editor.string = "before ПрИвЕт after"
    editor.setSelectedRange(NSRange(location: 7, length: 6))
    let result = applyCase(action, read: {
        let range = editor.selectedRange()
        return SelectionSnapshot(value: editor.string, range: range,
                                 text: (editor.string as NSString).substring(with: range))
    }, replace: { text in
        editor.replaceCharacters(in: editor.selectedRange(), with: text)
        return true
    }, readValue: { editor.string })
    check(result == .changed && editor.string == "before \(expected) after", "\(action) native selection")
}

let valid = SelectionSnapshot(value: "a😀ßz", range: NSRange(location: 3, length: 1), text: "ß")
var writes = 0
var replacement = ""
func attempt(_ first: SelectionSnapshot?, _ second: SelectionSnapshot?,
             written: Bool = true, actual: String? = "a😀SSz") -> SelectionOutcome {
    var reads = 0
    writes = 0
    replacement = ""
    return applyCase(.upper, read: {
        reads += 1
        return reads == 1 ? first : second
    }, replace: { text in
        writes += 1
        replacement = text
        return written
    }, readValue: { actual })
}
check(attempt(valid, valid) == .changed && writes == 1 && replacement == "SS", "UTF-16 range and length expansion")
let empty = SelectionSnapshot(value: "abc", range: NSRange(location: 1, length: 0), text: "")
check(attempt(empty, empty) == .noSelection && writes == 0, "empty selection")
let invalid = SelectionSnapshot(value: "a😀ßz", range: NSRange(location: 2, length: 1), text: "😀")
check(attempt(invalid, invalid) == .unsupported && writes == 0, "surrogate split")
let wrong = SelectionSnapshot(value: "abc", range: NSRange(location: 0, length: 1), text: "b")
check(attempt(wrong, wrong) == .unsupported && writes == 0, "inconsistent AX selection")
let outside = SelectionSnapshot(value: "abc", range: NSRange(location: Int.max, length: 1), text: "a")
check(attempt(outside, outside) == .unsupported && writes == 0, "out of bounds range")
check(attempt(nil, nil) == .unsupported && writes == 0, "unavailable target")
check(attempt(valid, nil) == .contextChanged && writes == 0, "lost focus")
let moved = SelectionSnapshot(value: "a😀ßz", range: NSRange(location: 4, length: 1), text: "z")
check(attempt(valid, moved) == .contextChanged && writes == 0, "selection moved")
let edited = SelectionSnapshot(value: "b😀ßz", range: valid.range, text: valid.text)
check(attempt(valid, edited) == .contextChanged && writes == 0, "document changed")
let unchanged = SelectionSnapshot(value: "ABC", range: NSRange(location: 0, length: 3), text: "ABC")
check(attempt(unchanged, unchanged) == .unchanged && writes == 0, "identical result")
check(attempt(valid, valid, written: false) == .indeterminate && writes == 1, "failed write, no retry")
check(attempt(valid, valid, actual: "unexpected") == .indeterminate && writes == 1, "unexpected resulting value, no retry")
check(attempt(valid, valid, actual: nil) == .indeterminate && writes == 1, "unverifiable resulting value, no retry")
let ownElement = AXUIElementCreateApplication(getpid())
let mismatchedPID: pid_t = getpid() == 1 ? 2 : 1
let expectedAX: SelectionOutcome = AXIsProcessTrusted() ? .contextChanged : .permissionDenied
check(applyAXCase(.upper, inVerifiedPlainField: ownElement, pid: mismatchedPID) == expectedAX,
      "AX rejects a mismatched process before accessing selection")
print("Selection checks: \(checks - failures)/\(checks), failures=\(failures)")
exit(failures == 0 ? 0 : 1)
