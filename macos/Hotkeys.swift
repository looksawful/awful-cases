import Carbon

// Main-thread only. Register only the four shortcuts, never monitor all typing.
final class GlobalHotkeys {
    static let signature: UInt32 = 0x41774373
    private static let bindings: [(UInt32, CaseAction)] = [
        (UInt32(kVK_ANSI_W), .upper), (UInt32(kVK_ANSI_S), .lower),
        (UInt32(kVK_ANSI_A), .title), (UInt32(kVK_ANSI_D), .toggle)
    ]
    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private let perform: (CaseAction) -> Void
    private(set) var lastError: OSStatus = noErr
    var isActive: Bool { refs.count == Self.bindings.count }

    init(_ perform: @escaping (CaseAction) -> Void) {
        self.perform = perform
    }

    deinit { stop() }

    @discardableResult
    func start() -> Bool {
        if isActive { return true }
        stop()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyReleased))
        let target = GetEventDispatcherTarget()
        lastError = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr else { return status }
            let owner = Unmanaged<GlobalHotkeys>.fromOpaque(context).takeUnretainedValue()
            return owner.handleRelease(signature: key.signature, id: key.id)
                ? noErr : OSStatus(eventNotHandledErr)
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard lastError == noErr else { stop(); return false }

        for (index, binding) in Self.bindings.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index + 1))
            // Exclusive registration rejects exclusive owners, but macOS may
            // suppress an existing shared registration. Do not enable in the
            // user app until that policy is resolved (issue #49).
            lastError = RegisterEventHotKey(binding.0, UInt32(cmdKey | optionKey | shiftKey),
                                            id, target, UInt32(kEventHotKeyExclusive), &ref)
            guard lastError == noErr, let ref else { stop(); return false }
            refs.append(ref)
        }
        return true
    }

    func stop() {
        for ref in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    @discardableResult
    func handleRelease(signature: UInt32, id: UInt32) -> Bool {
        guard isActive, signature == Self.signature,
              id > 0, id <= UInt32(Self.bindings.count) else { return false }
        perform(Self.bindings[Int(id) - 1].1)
        return true
    }
}
