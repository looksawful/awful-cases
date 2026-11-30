enum CaseAction: String, CaseIterable {
    case upper, lower, title, toggle
}

// Pure text transformation; no selection, clipboard or UI side effects.
func transformCase(_ text: String, _ action: CaseAction) -> String {
    switch action {
    case .upper:
        return text.uppercased()
    case .lower:
        return text.lowercased()
    case .title:
        var result = ""
        var first = true
        for scalar in text.unicodeScalars {
            let letter = String(scalar)
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
                result += first ? letter.uppercased() : letter.lowercased()
                first = false
            default:
                result += letter
                first = true
            }
        }
        return result
    case .toggle:
        var result = ""
        for scalar in text.unicodeScalars {
            let letter = String(scalar)
            let upper = letter.uppercased()
            let lower = letter.lowercased()
            if upper.utf8.elementsEqual(lower.utf8) {
                result += letter
            } else if letter.utf8.elementsEqual(upper.utf8) {
                result += lower
            } else if letter.utf8.elementsEqual(lower.utf8) {
                result += upper
            } else {
                result += letter
            }
        }
        return result
    }
}
