import Foundation

struct SelectionSnapshot {
    let value: String
    let range: NSRange
    let text: String
}

enum SelectionOutcome: Equatable {
    case changed, unchanged, noSelection, permissionDenied, unsupported, contextChanged, indeterminate
}

// Only for a verified plain-text target. The reader must validate target identity
// and editability on every capture; nil means the target is no longer available.
func applyCase(_ action: CaseAction, read: () -> SelectionSnapshot?,
               replace: (String) -> Bool, readValue: () -> String?) -> SelectionOutcome {
    guard let initial = read() else { return .unsupported }
    let count = initial.value.utf16.count
    guard initial.range.location >= 0, initial.range.length >= 0,
          initial.range.location <= count,
          initial.range.length <= count - initial.range.location,
          let start = String.Index(initial.value.utf16.index(initial.value.utf16.startIndex,
                                                             offsetBy: initial.range.location), within: initial.value),
          let end = String.Index(initial.value.utf16.index(initial.value.utf16.startIndex,
                                                           offsetBy: initial.range.location + initial.range.length), within: initial.value),
          initial.value[start..<end].utf8.elementsEqual(initial.text.utf8) else {
        return .unsupported
    }
    let range = start..<end
    guard !initial.text.isEmpty else { return .noSelection }
    let replacement = transformCase(initial.text, action)
    guard !replacement.utf8.elementsEqual(initial.text.utf8) else { return .unchanged }
    let expected = initial.value.replacingCharacters(in: range, with: replacement)
    guard let current = read(),
          current.range == initial.range,
          current.value.utf8.elementsEqual(initial.value.utf8),
          current.text.utf8.elementsEqual(initial.text.utf8) else { return .contextChanged }
    guard replace(replacement), let actual = readValue(),
          actual.utf8.elementsEqual(expected.utf8) else { return .indeterminate }
    return .changed
}
