import AppKit

// Preserve style runs, and reject transformations that cannot be mapped
// exactly to the existing formatting (including contextual Unicode changes).
func attributedCase(_ input: NSAttributedString, _ action: CaseAction) -> NSAttributedString? {
    let source = input.string
    let expected = transformCase(source, action)
    if expected.utf8.elementsEqual(source.utf8) { return input.copy() as? NSAttributedString }
    let output = NSMutableAttributedString(string: "")
    var valid = true
    var previousLetter = false
    input.enumerateAttributes(in: NSRange(location: 0, length: input.length)) { attributes, range, stop in
        guard attributes[.attachment] == nil,
              let start = String.Index(source.utf16.index(source.utf16.startIndex, offsetBy: range.location), within: source),
              let end = String.Index(source.utf16.index(source.utf16.startIndex, offsetBy: NSMaxRange(range)), within: source) else {
            valid = false
            stop.pointee = true
            return
        }
        let part = String(source[start..<end])
        let converted: String
        if action == .title && previousLetter {
            converted = String(transformCase("a" + part, action).unicodeScalars.dropFirst())
        } else {
            converted = transformCase(part, action)
        }
        output.append(NSAttributedString(string: converted, attributes: attributes))
        if let last = part.unicodeScalars.last {
            switch last.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
                previousLetter = true
            default:
                previousLetter = false
            }
        }
    }
    guard valid, output.string.utf8.elementsEqual(expected.utf8) else { return nil }
    return output
}

// Layout correction is one-to-one for mapped characters. Preserve existing
// attributes rather than reconstructing style runs or flattening rich text.
func attributedLayout(_ input: NSAttributedString, using map: LayoutCorrection) -> NSAttributedString? {
    guard let converted = map.convert(input.string) else { return nil }
    if converted.utf8.elementsEqual(input.string.utf8) { return input.copy() as? NSAttributedString }
    guard converted.count == input.string.count else { return nil }
    var hasAttachment = false
    input.enumerateAttribute(.attachment, in: NSRange(location: 0, length: input.length)) { value, _, stop in
        if value != nil { hasAttachment = true; stop.pointee = true }
    }
    guard !hasAttachment else { return nil }
    let output = NSMutableAttributedString(attributedString: input)
    var offset = 0
    for (before, after) in zip(input.string, converted) {
        let length = String(before).utf16.count
        if before != after {
            guard length == 1, String(after).utf16.count == 1 else { return nil }
            output.replaceCharacters(in: NSRange(location: offset, length: length), with: String(after))
        }
        offset += length
    }
    return output.string.utf8.elementsEqual(converted.utf8) ? output : nil
}

// Native Services supply a dedicated pasteboard. Never touch the general clipboard.
// The first external route requires RTF so a plain-text fallback cannot strip styling.
final class CaseService: NSObject {
    @objc(convertCase:userData:error:)
    func convertCase(_ board: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard board.name != NSPasteboard.general.name,
              let userData,
              let data = board.data(forType: .rtf),
              board.pasteboardItems?.count == 1,
              let input = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                  documentAttributes: nil),
              input.length > 0 else {
            error.pointee = "Select supported formatted text." as NSString
            return
        }
        let output: NSAttributedString?
        if userData == "layout", let map = LayoutCorrection.enabled() {
            output = attributedLayout(input, using: map)
        } else if let action = CaseAction(rawValue: userData) {
            output = attributedCase(input, action)
        } else {
            output = nil
        }
        guard let output else {
            error.pointee = "Cannot preserve the selected text's formatting." as NSString
            return
        }
        if output.string.utf8.elementsEqual(input.string.utf8) { return }
        guard let encoded = try? output.data(from: NSRange(location: 0, length: output.length),
                                             documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]),
              let decoded = try? NSAttributedString(data: encoded, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                    documentAttributes: nil),
              decoded.isEqual(to: output), decoded.string.utf8.elementsEqual(output.string.utf8) else {
            error.pointee = "Cannot safely round-trip the formatting." as NSString
            return
        }
        board.clearContents()
        guard board.setData(encoded, forType: .rtf) else {
            error.pointee = "Could not return converted text." as NSString
            return
        }
    }
}
