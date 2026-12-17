import Foundation
import IOKit.pwr_mgt

/// Holds an IOKit power assertion — the same mechanism `/usr/bin/caffeinate` uses,
/// without spawning a child process.
final class PowerAssertion {
    private var assertionID: IOPMAssertionID = 0
    private(set) var isHeld = false

    /// `keepDisplayAwake` == `caffeinate -d` (also keeps the system awake);
    /// otherwise == `caffeinate -i` (system stays awake, display may sleep).
    @discardableResult
    func acquire(keepDisplayAwake: Bool) -> Bool {
        release()
        let type = (keepDisplayAwake ? "PreventUserIdleDisplaySleep" : "PreventUserIdleSystemSleep") as CFString
        let result = IOPMAssertionCreateWithName(
            type,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Caffeinate menu bar app" as CFString,
            &assertionID
        )
        isHeld = result == kIOReturnSuccess
        return isHeld
    }

    func release() {
        guard isHeld else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isHeld = false
    }

    deinit { release() }
}
