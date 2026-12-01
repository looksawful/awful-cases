import AppKit
import Carbon

func source(_ id: String) -> TISInputSource? {
    let list = TISCreateInputSourceList([kTISPropertyInputSourceID as String: id] as CFDictionary, true).takeRetainedValue() as NSArray
    guard list.count == 1 else { return nil }
    return (list[0] as! TISInputSource)
}

guard let abc = source("com.apple.keylayout.ABC"),
      let russianPC = source("com.apple.keylayout.RussianWin"),
      let map = LayoutCorrection(english: abc, russian: russianPC) else {
    print("FAIL: missing native ABC/Russian PC map")
    exit(1)
}
var checks = 0
var failed = 0
func check(_ condition: Bool, _ name: String) {
    checks += 1
    if !condition { failed += 1; print("FAIL: \(name)") }
}
for (input, expected) in [
    ("ghbdtn", "привет"), ("Ghbdtn Vbh!", "Привет Мир!"),
    ("руддщ", "hello"), ("Руддщ", "Hello"),
    ("'nj", "это"), ("\"nj", "Это"), ("123", "123")
] {
    check(map.convert(input) == expected, input)
}
check(map.convert("ё") == "`", "canonical ISO yo reverse")
check(map.convert("hello мир") == nil, "mixed script refusal")
check(map.convert("café") == nil, "unsupported alphabet refusal")
check(map.convert("ghbdtn 123\n") == "привет 123\n", "whitespace")
var chord = LayoutChord()
check(!chord.flags([.option]), "first modifier")
check(!chord.flags([.option,.shift]), "arm")
check(!chord.flags([.shift]), "release one")
check(chord.flags([]), "fire once after both released")
check(!chord.flags([]), "no repeated trigger")
_ = chord.flags([.shift])
_ = chord.flags([.shift,.option])
chord.cancel()
_ = chord.flags([.option])
check(!chord.flags([]), "normal option-shift typing cancels")
_ = chord.flags([.command])
_ = chord.flags([.command,.shift])
check(!chord.flags([]), "unselected modifier pair ignored")
_ = chord.flags([.option])
_ = chord.flags([.option,.shift])
_ = chord.flags([.option,.shift,.command])
check(!chord.flags([]), "third modifier cancels")
check(layoutWordRange(in: "hi ghbdtn", caret: 9) == NSRange(location: 3, length: 6), "last word")
check(layoutWordRange(in: "hi ghbdtn ", caret: 10) == nil, "no destructive guess after whitespace")
check(layoutWordRange(in: "hi ghbdtn", caret: 5) == nil, "no partial word replacement")
var alternative = LayoutChord(pair: [.command, .shift])
_ = alternative.flags([.command])
_ = alternative.flags([.command, .shift])
check(alternative.flags([]), "Command+Shift alternative")
_ = alternative.flags([.command, .shift])
check(!alternative.flags([]), "already held pair ignored")
if let russian = source("com.apple.keylayout.Russian"),
   let native = LayoutCorrection(english: abc, russian: russian) {
    check(native.convert("ghbdtn") == "привет", "native Russian")
    check(native.convert("руддщ") == "hello", "native Russian reverse")
} else {
    check(false, "native Russian map")
}
let styled = NSMutableAttributedString(string: "ghbdtn", attributes: [.font: NSFont.systemFont(ofSize: 14)])
styled.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 3))
styled.addAttribute(.foregroundColor, value: NSColor.blue, range: NSRange(location: 3, length: 3))
let result = attributedLayout(styled, using: map)
check(result?.string == "привет", "styled layout")
check(result?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .red, "first style")
check(result?.attribute(.foregroundColor, at: 3, effectiveRange: nil) as? NSColor == .blue, "second style")
let board = NSPasteboard.withUniqueName()
defer { board.releaseGlobally() }
let service = CaseService()
let enabled = LayoutCorrection.enabled()
for text in ["ghbdtn", "руддщ", "hello мир"] {
    let source = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.red])
    let data = try source.data(from: NSRange(location: 0, length: source.length),
                               documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    board.clearContents()
    guard board.setData(data, forType: .rtf) else { fatalError("fixture write failed") }
    var error: NSString?
    service.convertCase(board, userData: "layout", error: &error)
    if let expected = enabled?.convert(text) {
        let returned = board.data(forType: .rtf).flatMap {
            try? NSAttributedString(data: $0, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        }
        check(error == nil && returned?.string == expected, "RTF service " + text)
        check(returned?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .red, "RTF style " + text)
    } else {
        check(error != nil && board.data(forType: .rtf) == data, "service refuses unsafe input")
    }
}
print("Layout: \(checks-failed)/\(checks)")
exit(failed == 0 ? 0 : 1)
