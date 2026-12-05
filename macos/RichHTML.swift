import AppKit

// Transform only the text nodes. Keep links, styles and the surrounding HTML
// tree. Never load external entities or import HTML into a web view.
func convertedHTML(_ data: Data, original: String, expected: String, action: String) -> Data? {
    guard data.count <= 8 * 1024 * 1024,
          let html = String(data: data, encoding: .utf8),
          !html.lowercased().contains("<!entity"),
          !html.lowercased().contains("<![cdata[") else { return nil }

    let safe: XMLNode.Options = [.nodeLoadExternalEntitiesNever]
    let candidates: [(String, XMLNode.Options)] = [
        (html, safe),
        ("<html><body>" + html + "</body></html>", safe),
        (html, [safe, .documentTidyHTML])
    ]
    for (source, options) in candidates {
        guard let doc = try? XMLDocument(xmlString: source, options: options),
              let root = doc.rootElement() else { continue }
        // Reject non-text objects and dynamic or hidden content; no silent flattening.
        let forbidden = "//*[local-name()='script' or local-name()='iframe' or local-name()='object' or local-name()='embed' or local-name()='img' or local-name()='svg' or local-name()='video' or local-name()='audio' or local-name()='input' or local-name()='textarea' or local-name()='select']"
        guard let objects = try? doc.nodes(forXPath: forbidden), objects.isEmpty else { continue }
        let bodies = (try? doc.nodes(forXPath: "//*[local-name()='body']")) ?? []
        let container = bodies.count == 1 ? bodies[0] : root
        guard bodies.count <= 1,
              let nodes = try? container.nodes(forXPath: ".//text()[not(ancestor::*[local-name()='style' or local-name()='head'])]"),
              !nodes.isEmpty, nodes.count <= 20000 else { continue }

        let marker = NSAttributedString.Key("AwfulCasesHTMLNode")
        let attributed = NSMutableAttributedString(string: "")
        var parts = nodes.map { $0.stringValue ?? "" }
        // HTML tidy may add a final newline before a closing block tag.
        // Leave that whitespace unchanged in the output.
        var suffix = ""
        if options.contains(.documentTidyHTML), parts.joined() == original + "\n",
           let last = parts.last, last.hasSuffix("\n") {
            parts[parts.count - 1] = String(last.dropLast())
            suffix = "\n"
        }
        // HTML commonly uses NBSP where the copied text uses regular spaces.
        func normalized(_ s: String) -> String { s.replacingOccurrences(of: "\u{00a0}", with: " ") }
        guard normalized(parts.joined()).utf8.elementsEqual(normalized(original).utf8) else { continue }
        for (index, part) in parts.enumerated() {
            attributed.append(NSAttributedString(string: part, attributes: [marker: index]))
        }
        let result: NSAttributedString?
        if action == "layout", let map = LayoutCorrection.enabled() {
            result = attributedLayout(attributed, using: map)
        } else if let action = CaseAction(rawValue: action) {
            result = attributedCase(attributed, action)
        } else { result = nil }
        guard let result,
              normalized(result.string).utf8.elementsEqual(normalized(expected).utf8) else { continue }

        var replacements = Array(repeating: "", count: nodes.count)
        var valid = true
        result.enumerateAttribute(marker, in: NSRange(location: 0, length: result.length)) { value, range, stop in
            guard let index = value as? Int, replacements.indices.contains(index) else {
                valid = false
                stop.pointee = true
                return
            }
            replacements[index] += (result.string as NSString).substring(with: range)
        }
        guard valid else { continue }
        for (index, node) in nodes.enumerated() {
            node.stringValue = replacements[index] + (index == nodes.count - 1 ? suffix : "")
        }
        // HTML serialization uses correct void-element syntax (br, meta, etc.).
        doc.documentContentKind = .html
        doc.characterEncoding = "UTF-8"
        return doc.xmlData
    }
    return nil
}
