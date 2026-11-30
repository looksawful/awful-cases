import Carbon
import Foundation

// Separate process reserves the last default chord. No keyboard events are sent.
if CommandLine.arguments.contains("--hold-last") || CommandLine.arguments.contains("--hold-last-shared") {
    let exclusive = CommandLine.arguments.contains("--hold-last")
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(cmdKey | optionKey | shiftKey),
                                     EventHotKeyID(signature: 0x54657374, id: 1),
                                     GetEventDispatcherTarget(), exclusive ? UInt32(kEventHotKeyExclusive) : 0, &ref)
    guard status == noErr, let ref else {
        FileHandle.standardOutput.write(Data("UNAVAILABLE \(status)\n".utf8))
        exit(2)
    }
    FileHandle.standardOutput.write(Data("READY\n".utf8))
    // Bounded lifetime even if the parent exits unexpectedly.
    Thread.sleep(forTimeInterval: 8)
    UnregisterEventHotKey(ref)
    exit(0)
}

var actions: [CaseAction] = []
let keys = GlobalHotkeys { actions.append($0) }
var failures = 0
var checks = 0
func check(_ condition: Bool, _ message: String) {
    checks += 1
    if !condition { failures += 1; print("FAIL: \(message)") }
}
check(keys.start(), "register all four default shortcuts")
check(keys.isActive, "active after registration")
check(keys.start(), "repeated start is idempotent")
for (id, action) in [(1, CaseAction.upper), (2, .lower), (3, .title), (4, .toggle)] {
    check(keys.handleRelease(signature: GlobalHotkeys.signature, id: UInt32(id)), "dispatch \(action)")
}
check(actions == [.upper, .lower, .title, .toggle], "exact action routing")
check(!keys.handleRelease(signature: 0, id: 1), "reject unrelated signature")
check(!keys.handleRelease(signature: GlobalHotkeys.signature, id: 99), "reject unknown id")
keys.stop()
check(!keys.isActive, "inactive after stop")
check(!keys.handleRelease(signature: GlobalHotkeys.signature, id: 1), "ignore release after stop")
keys.stop()
check(keys.start(), "can register again after cleanup")
keys.stop()
func checkCollision(exclusive: Bool) throws {
    let child = Process()
    let output = Pipe()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    child.arguments = [exclusive ? "--hold-last" : "--hold-last-shared"]
    child.standardOutput = output
    try child.run()
    defer {
        if child.isRunning { child.terminate() }
        child.waitUntilExit()
    }
    let ready = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
    guard ready == "READY\n" else {
        print("BLOCKED: conflict fixture did not acquire chord: \(ready)")
        exit(2)
    }
    let started = keys.start()
    check(!started && !keys.isActive && keys.lastError != noErr,
          "reject chord already owned by another process (exclusive=\(exclusive))")
    if !started {
        for code in [kVK_ANSI_W, kVK_ANSI_S, kVK_ANSI_A] {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(code), UInt32(cmdKey | optionKey | shiftKey),
                                             EventHotKeyID(signature: 0x54657374, id: UInt32(code)),
                                             GetEventDispatcherTarget(), UInt32(kEventHotKeyExclusive), &ref)
            check(status == noErr && ref != nil, "partial registration releases chord \(code)")
            if let ref { check(UnregisterEventHotKey(ref) == noErr, "release probe chord \(code)") }
        }
    }
    keys.stop()
}
// The shared-owner probe documents an unresolved OS limitation separately
// from the regression for competing exclusive registrations.
let probeShared = CommandLine.arguments.contains("--probe-shared")
try checkCollision(exclusive: !probeShared)
check(keys.start(), "can register after competing process exits")
keys.stop()
print("Hotkey checks: \(checks - failures)/\(checks), failures=\(failures)")
exit(failures == 0 ? 0 : 1)
