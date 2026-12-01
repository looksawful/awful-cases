import AppKit

private let actions: [(CaseAction, String, String)] = [
    (.upper, "UPPER", "w"), (.lower, "lower", "s"),
    (.title, "Title Case", "a"), (.toggle, "tOGGLE", "d")
]

final class CasesApp: NSObject, NSApplicationDelegate {
    private let service = CaseService()
    private var statusItem: NSStatusItem?
    private var window: NSWindow?
    private let editor = NSTextView(frame: .zero)
    private let message = NSTextField(labelWithString: "Select text, then choose an action.")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = service
        NSUpdateDynamicServices()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "Aa"
        item.button?.toolTip = "Awful Cases"
        let menu = NSMenu()
        let open = NSMenuItem(title: "Open Awful Cases", action: #selector(openEditor), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Awful Cases", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        item.menu = menu
        statusItem = item
    }

    @objc private func openEditor() {
        if window == nil { buildEditor() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window?.makeFirstResponder(editor)
    }

    private func buildEditor() {
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 320),
                             styleMask: [.titled, .closable, .resizable],
                             backing: .buffered, defer: false)
        panel.title = "Awful Cases"
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 440, height: 220)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        editor.frame = NSRect(x: 0, y: 0, width: 540, height: 220)
        editor.isRichText = true
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 540, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainerInset = NSSize(width: 8, height: 8)
        editor.font = .systemFont(ofSize: 16)
        editor.string = "Select this text / Выделите этот текст"
        scroll.documentView = editor

        let buttons = actions.enumerated().map { index, binding -> NSButton in
            let button = NSButton(title: binding.1, target: self, action: #selector(convert(_:)))
            button.tag = index
            button.bezelStyle = .rounded
            button.keyEquivalent = binding.2
            button.keyEquivalentModifierMask = [.command, .option, .shift]
            return button
        }
        let toolbar = NSStackView(views: buttons)
        toolbar.orientation = .horizontal
        toolbar.distribution = .fillEqually
        let content = NSStackView(views: [toolbar, scroll, message])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        let root = NSView()
        root.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            content.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            toolbar.widthAnchor.constraint(equalTo: content.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: content.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 100)
        ])
        panel.contentView = root
        panel.center()
        window = panel
    }

    @objc private func convert(_ sender: NSButton) {
        guard let storage = editor.textStorage, actions.indices.contains(sender.tag) else { return }
        let range = editor.selectedRange()
        guard range.location <= storage.length, range.length > 0,
              range.length <= storage.length - range.location else {
            message.stringValue = "No selection."
            return
        }
        let original = storage.attributedSubstring(from: range)
        guard let result = attributedCase(original, actions[sender.tag].0) else {
            message.stringValue = "Cannot preserve formatting."
            return
        }
        guard !result.string.utf8.elementsEqual(original.string.utf8) else {
            message.stringValue = "Already in this case."
            return
        }
        let expected = (storage.string as NSString).replacingCharacters(in: range, with: result.string)
        editor.insertText(result, replacementRange: range)
        guard storage.string.utf8.elementsEqual(expected.utf8) else {
            message.stringValue = "Unexpected result. No automatic retry."
            return
        }
        editor.setSelectedRange(NSRange(location: range.location, length: result.length))
        message.stringValue = "Converted: \(actions[sender.tag].1)"
        window?.makeFirstResponder(editor)
    }
}

if CommandLine.arguments.contains("--self-check") {
    let source = "aB мир"
    let expected = ["AB МИР", "ab мир", "Ab Мир", "Ab МИР"]
    let actual = actions.map { transformCase(source, $0.0) }
    guard actual == expected else { print("FAIL: case dispatch"); exit(1) }
    print("Awful Cases: four actions linked")
    exit(0)
}

let app = NSApplication.shared
let delegate = CasesApp()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
