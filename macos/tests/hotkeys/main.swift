import Carbon
import Foundation

var actions: [CaseAction] = []
let keys = GlobalHotkeys { actions.append($0) }
var failures = 0
func check(_ condition: Bool, _ message: String) {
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
print("Hotkey checks: failures=\(failures)")
exit(failures == 0 ? 0 : 1)
