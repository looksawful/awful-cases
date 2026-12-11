import AppKit

let input = NSMutableAttributedString(string: "hELlo Мир")
input.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 2))
input.addAttribute(.foregroundColor, value: NSColor.blue, range: NSRange(location: 2, length: 7))
let expectations: [(CaseAction, String)] = [
    (.upper, "HELLO МИР"), (.lower, "hello мир"), (.title, "Hello Мир"), (.toggle, "HelLO мИР")
]
var failed = 0
for (action, expected) in expectations {
    guard let result = attributedCase(input, action), result.string == expected,
          result.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .red,
          result.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor == .blue else {
        failed += 1
        print("FAIL: \(action.rawValue)")
        continue
    }
}
let expanded = NSMutableAttributedString(string: "aß")
expanded.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 1, length: 1))
if let result = attributedCase(expanded, .upper), result.string == "ASS",
   result.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor == .red {
    print("PASS: expanded styled character")
} else { failed += 1; print("FAIL: expansion") }
let service = CaseService()
let source = NSMutableAttributedString(string: "aB мир", attributes: [.font: NSFont.systemFont(ofSize: 14)])
source.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 2))
let originalRTF = try source.data(from: NSRange(location: 0, length: source.length),
                                  documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
let privateBoard = NSPasteboard.withUniqueName()
defer { privateBoard.releaseGlobally() }
for (action, expected) in [(CaseAction.upper, "AB МИР"), (.lower, "ab мир"), (.title, "Ab Мир"), (.toggle, "Ab МИР")] {
    privateBoard.clearContents()
    guard privateBoard.setData(originalRTF, forType: .rtf) else { fatalError("fixture write") }
    var error: NSString?
    service.convertCase(privateBoard, userData: action.rawValue, error: &error)
    if error != nil { print("FAIL: service \(action.rawValue): \(error!)"); failed += 1; continue }
    guard let data = privateBoard.data(forType: .rtf),
          let actual = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                documentAttributes: nil),
          actual.string == expected else {
        failed += 1
        print("FAIL: service output \(action.rawValue)")
        continue
    }
    print("PASS: RTF service \(action.rawValue)")
}
for (action, expected) in [(CaseAction.upper, "AB МИР"), (.lower, "ab мир"), (.title, "Ab Мир"), (.toggle, "Ab МИР")] {
    privateBoard.clearContents()
    guard privateBoard.setString("aB мир", forType: .string) else { fatalError("fixture write") }
    var error: NSString?
    service.convertCase(privateBoard, userData: action.rawValue, error: &error)
    if error != nil || privateBoard.string(forType: .string) != expected {
        failed += 1
        print("FAIL: plain-text service \(action.rawValue)")
    }
}
print("Actions: \(13 - failed)/13")
exit(failed == 0 ? 0 : 1)
