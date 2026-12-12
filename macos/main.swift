import AppKit
import ApplicationServices
import Carbon
import ServiceManagement

private let actions: [(CaseAction, String, String)] = [
    (.upper, "UPPER", "w"), (.lower, "lower", "s"),
    (.title, "Title Case", "a"), (.toggle, "tOGGLE", "d")
]

final class CasesApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let service = CaseService()
    private var statusItem: NSStatusItem?
    private var window: NSWindow?
    private let editor = NSTextView(frame: .zero)
    private let message = NSTextField(labelWithString: "Select text, or use Option+Shift to correct the last word.")
    private var localGesture = ShortcutGesture()
    private var casePreset = CaseShortcutPreset.saved()
    private var layoutChoice = UserDefaults.standard.string(forKey: "LayoutShortcutPreset") ?? "optionShift"
    private var eventMonitor: Any?
    private lazy var external: ExternalShortcuts = ExternalShortcuts { [weak self] status in
        self?.showExternalStatus(status)
    }
    private var recoveryItem: NSMenuItem?
    private let globalPreference = GlobalShortcutPreference()
    private var globalItem: NSMenuItem?
    private var statusMenuItem: NSMenuItem?
    private var loginItem: NSMenuItem?
    private var permissionTimer: Timer?
    private var globalButton: NSButton?

    private func showExternalStatus(_ status: String) {
        message.stringValue = status
        statusMenuItem?.title = status
        statusItem?.button?.toolTip = "Awful Cases: " + status
        recoveryItem?.isHidden = !external.hasRecovery
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = service
        NSUpdateDynamicServices()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "Aa"
        item.button?.toolTip = "Awful Cases"
        let menu = NSMenu()
        menu.delegate = self
        let status = NSMenuItem(title: "Global shortcuts off", action: nil, keyEquivalent: "")
        status.isEnabled = false
        statusMenuItem = status
        menu.addItem(status)
        menu.addItem(.separator())
        let open = NSMenuItem(title: "Open Awful Cases", action: #selector(openEditor), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let shortcuts = NSMenuItem(title: "WASD Shortcuts", action: nil, keyEquivalent: "")
        let shortcutMenu = NSMenu(title: "WASD Shortcuts")
        for (index, preset) in CaseShortcutPreset.allCases.enumerated() {
            let item = NSMenuItem(title: preset.title, action: #selector(changeCasePreset(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            item.state = preset == casePreset ? .on : .off
            shortcutMenu.addItem(item)
        }
        shortcuts.submenu = shortcutMenu
        menu.addItem(shortcuts)
        let chord = NSMenuItem(title: layoutTitle, action: #selector(changeLayoutChord(_:)), keyEquivalent: "")
        chord.target = self
        menu.addItem(chord)
        applyShortcuts()
        let global = NSMenuItem(title: "Enable Global Shortcuts", action: #selector(toggleGlobalShortcuts), keyEquivalent: "")
        global.target = self
        globalItem = global
        menu.addItem(global)
        let permission = NSMenuItem(title: "Accessibility Settings…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        permission.target = self
        menu.addItem(permission)
        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        loginItem = login
        menu.addItem(login)
        let recovery = NSMenuItem(title: "Restore Previous Clipboard", action: #selector(restoreClipboard), keyEquivalent: "")
        recovery.target = self
        recovery.isHidden = true
        menu.addItem(recovery)
        recoveryItem = recovery
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Awful Cases", action: #selector(quitApp), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        item.menu = menu
        statusItem = item
        refreshGlobalShortcuts()
        refreshLoginItem()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.globalPreference.enabled,
                  self.external.isEnabled != AXIsProcessTrusted() else { return }
            self.refreshGlobalShortcuts()
        }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [weak self] event in
            guard let self else { return event }
            guard self.window?.isKeyWindow == true, self.window?.firstResponder === self.editor else {
                self.localGesture.reset()
                return event
            }
            let isKey = event.type == .keyDown || event.type == .keyUp
            let key = isKey ? event.keyCode : 0
            let flags = event.modifierFlags.intersection([.command, .option, .shift, .control, .function])
            let matchesCase = isKey && self.casePreset.modifiers == flags
                && [kVK_ANSI_W, kVK_ANSI_S, kVK_ANSI_A, kVK_ANSI_D].contains(Int(key))
            if let action = self.localGesture.event(event.type, key: key, flags: event.modifierFlags) {
                if action == "layout" { self.correctLayout() }
                else if let index = actions.firstIndex(where: { $0.0.rawValue == action }) {
                    self.convertCase(index)
                }
            }
            // Our own editor can consume its shortcuts; external events stay passive.
            return matchesCase ? nil : event
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        localGesture.reset()
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        external.stop()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if globalPreference.enabled && (!external.isEnabled || !AXIsProcessTrusted()) { refreshGlobalShortcuts() }
        return false
    }

    private func refreshGlobalShortcuts() {
        let trusted = AXIsProcessTrusted()
        if external.isEnabled && (!globalPreference.enabled || !trusted) { external.stop() }
        let running = globalPreference.enabled && (external.isEnabled || external.start())
        globalItem?.title = globalPreference.enabled ? "Disable Global Shortcuts" : "Enable Global Shortcuts"
        globalItem?.state = running ? .on : (globalPreference.enabled ? .mixed : .off)
        globalButton?.title = running ? "Disable in Other Apps" :
            (globalPreference.enabled && !trusted ? "Open Accessibility Settings…" : "Enable in Other Apps")
        if running {
            showExternalStatus("Global shortcuts on")
        } else if globalPreference.enabled {
            showExternalStatus(trusted ? "Global shortcuts could not start" : "Accessibility permission required")
        } else {
            showExternalStatus("Global shortcuts off")
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshLoginItem()
        if globalPreference.enabled && (!external.isEnabled || !AXIsProcessTrusted()) { refreshGlobalShortcuts() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if globalPreference.enabled && (!external.isEnabled || !AXIsProcessTrusted()) { refreshGlobalShortcuts() }
    }

    @objc private func toggleGlobalShortcuts() {
        globalPreference.enabled.toggle()
        refreshGlobalShortcuts()
        if globalPreference.enabled && !AXIsProcessTrusted() { requestAccessibility() }
    }

    @objc private func setupOtherApps() {
        if globalPreference.enabled && !AXIsProcessTrusted() {
            requestAccessibility()
        } else if globalPreference.enabled && !external.isEnabled {
            refreshGlobalShortcuts()
        } else {
            toggleGlobalShortcuts()
        }
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func requestAccessibility() {
        // Only a user action asks macOS to open the permission flow.
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openAccessibilitySettings()
        message.stringValue = "Allow Awful Cases in System Settings → Privacy & Security → Accessibility."
    }

    private func refreshLoginItem() {
        let status = SMAppService.mainApp.status
        loginItem?.state = status == .enabled ? .on : (status == .requiresApproval ? .mixed : .off)
    }

    @objc private func toggleLogin() {
        let login = SMAppService.mainApp
        do {
            if login.status == .enabled { try login.unregister() }
            else if login.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            else {
                try login.register()
                if login.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
            refreshLoginItem()
        } catch {
            showExternalStatus("Launch at login: " + error.localizedDescription)
        }
    }

    @objc private func restoreClipboard() { external.restore() }

    @objc private func quitApp() {
        guard !external.busy else {
            statusItem?.button?.toolTip = "Awful Cases: wait for current conversion"
            return
        }
        if external.hasRecovery {
            let alert = NSAlert()
            alert.messageText = "Clipboard recovery is pending"
            alert.informativeText = "Restore the previous clipboard from the Aa menu before quitting, or quit and discard the saved copy."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Quit")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        NSApp.terminate(nil)
    }

    private var layoutPair: NSEvent.ModifierFlags? {
        switch layoutChoice {
        case "commandShift": return [.command, .shift]
        case "off": return nil
        default: return [.option, .shift]
        }
    }

    private var layoutTitle: String {
        switch layoutChoice {
        case "commandShift": return "Layout: Command+Shift"
        case "off": return "Layout shortcut: Off"
        default: return "Layout: Option+Shift"
        }
    }

    private func applyShortcuts() {
        localGesture.setCasePreset(casePreset)
        localGesture.setLayoutPair(layoutPair)
        external.setCasePreset(casePreset)
        external.setLayoutPair(layoutPair)
        message.stringValue = "WASD: " + casePreset.title + " · " + layoutTitle
    }

    @objc private func changeCasePreset(_ item: NSMenuItem) {
        guard CaseShortcutPreset.allCases.indices.contains(item.tag) else { return }
        guard !external.busy else { return }
        casePreset = CaseShortcutPreset.allCases[item.tag]
        UserDefaults.standard.set(casePreset.rawValue, forKey: "CaseShortcutPreset")
        for sibling in item.menu?.items ?? [] {
            sibling.state = sibling.tag == item.tag ? .on : .off
        }
        applyShortcuts()
    }

    @objc private func changeLayoutChord(_ item: NSMenuItem) {
        switch layoutChoice {
        case "optionShift": layoutChoice = "commandShift"
        case "commandShift": layoutChoice = "off"
        default: layoutChoice = "optionShift"
        }
        UserDefaults.standard.set(layoutChoice, forKey: "LayoutShortcutPreset")
        item.title = layoutTitle
        applyShortcuts()
    }

    @objc private func openEditor() {
        if window == nil {
            buildEditor()
            refreshGlobalShortcuts()
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window?.makeFirstResponder(editor)
    }

    private func buildEditor() {
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 320),
                             styleMask: [.titled, .closable, .resizable],
                             backing: .buffered, defer: false)
        panel.title = "Awful Cases"
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 560, height: 220)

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
            return button
        }
        let layoutButton = NSButton(title: "EN ↔ RU", target: self, action: #selector(correctLayout))
        layoutButton.toolTip = "Correct selected text or last word"
        let toolbar = NSStackView(views: buttons + [layoutButton])
        toolbar.orientation = .horizontal
        toolbar.distribution = .fillEqually
        let externalButton = NSButton(title: "Enable in Other Apps", target: self, action: #selector(setupOtherApps))
        externalButton.bezelStyle = .rounded
        globalButton = externalButton
        let content = NSStackView(views: [toolbar, scroll, externalButton, message])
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

    @objc private func convert(_ sender: NSButton) { convertCase(sender.tag) }

    private func convertCase(_ index: Int) {
        guard !editor.hasMarkedText(), let storage = editor.textStorage, actions.indices.contains(index) else { return }
        let range = editor.selectedRange()
        guard range.location <= storage.length, range.length > 0,
              range.length <= storage.length - range.location else {
            message.stringValue = "No selection."
            return
        }
        let original = storage.attributedSubstring(from: range)
        guard let result = attributedCase(original, actions[index].0) else {
            message.stringValue = "Cannot preserve formatting."
            return
        }
        guard !result.string.utf8.elementsEqual(original.string.utf8) else {
            message.stringValue = "Already in this case."
            return
        }
        if replace(range, with: result, select: true) {
            message.stringValue = "Converted: \(actions[index].1)"
        }
    }

    @objc private func correctLayout() {
        guard !editor.hasMarkedText(), let storage = editor.textStorage,
              let map = LayoutCorrection.enabled() else {
            message.stringValue = "Enable one supported English and Russian layout first."
            return
        }
        let selection = editor.selectedRange()
        let range = selection.length > 0 ? selection : layoutWordRange(in: storage.string, caret: selection.location)
        guard let range, range.location <= storage.length, range.length > 0,
              range.length <= storage.length - range.location else {
            message.stringValue = "Select text or place the caret after the last word."
            return
        }
        let original = storage.attributedSubstring(from: range)
        guard let result = attributedLayout(original, using: map) else {
            message.stringValue = "Ambiguous layout or unsupported formatting."
            return
        }
        guard !result.string.utf8.elementsEqual(original.string.utf8) else { return }
        if replace(range, with: result, select: selection.length > 0) {
            let switched = map.switchInput(afterConverting: original.string)
            message.stringValue = switched ? "Layout corrected." : "Text corrected; input source unchanged."
        }
    }

    private func replace(_ range: NSRange, with result: NSAttributedString, select: Bool) -> Bool {
        guard let storage = editor.textStorage else { return false }
        let expected = (storage.string as NSString).replacingCharacters(in: range, with: result.string)
        editor.insertText(result, replacementRange: range)
        guard storage.string.utf8.elementsEqual(expected.utf8) else {
            message.stringValue = "Unexpected result. No automatic retry."
            return false
        }
        editor.setSelectedRange(select ? NSRange(location: range.location, length: result.length)
                                        : NSRange(location: range.location + result.length, length: 0))
        window?.makeFirstResponder(editor)
        return true
    }
}

if CommandLine.arguments.contains("--self-check") {
    let source = "aB мир"
    let expected = ["AB МИР", "ab мир", "Ab Мир", "Ab МИР"]
    let actual = actions.map { transformCase(source, $0.0) }
    guard actual == expected else { print("FAIL: case dispatch"); exit(1) }
    guard clipboardTransform("ghbdtn", action: "layout")?.string == "привет" || LayoutCorrection.enabled() == nil else {
        print("FAIL: layout dispatch"); exit(1)
    }
    print("Awful Cases: five action paths linked")
    print("Accessibility authorized: \(AXIsProcessTrusted())")
    exit(0)
}

let app = NSApplication.shared
let delegate = CasesApp()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
