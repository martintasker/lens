import Foundation

var failures = 0
func check(_ cond: Bool, _ what: String, line: Int = #line) {
    if !cond { failures += 1; print("FAIL (line \(line)): \(what)") }
}

// Settings
var s = Settings()
check(s.rotate180 && !s.invert, "defaults: neutral rotate on, invert off")
check(s.apply(.toggleInvert) == "Invert: on" && s.invert, "toggle invert")
check(s.apply(.toggleRotate180) == "Rotate 180°: off" && !s.rotate180, "toggle rotate")
check(s.apply(.cycleCamera) == nil, "non-setting action returns nil")
let saved = s.dictionary
check(Settings(dictionary: saved) == s, "persistence round-trip")
check(Settings(dictionary: [:]) == Settings.defaults, "empty dictionary gives defaults")
_ = s.apply(.reset)
check(s == Settings.defaults, "reset restores defaults")

// Key bindings: only left-hand keys 1-4, q-r, a-f, z-c (ANSI key codes)
let allowed: Set<UInt16> = [18, 19, 20, 21,   // 1-4
                            12, 13, 14, 15,   // q w e r
                            0, 1, 2, 3,       // a s d f
                            6, 7, 8]          // z x c
check(Set(KeyBindings.table.keys).isSubset(of: allowed), "bindings use only allowed keys")
check(Set(KeyBindings.table.values).count == KeyBindings.table.count, "no action bound twice")
check(Set(KeyBindings.table.values) == Set(Action.allCases), "every action has a key")

// Snapshot file names
let utc = TimeZone(identifier: "UTC")!
check(snapshotFilename(for: Date(timeIntervalSince1970: 0), timeZone: utc) == "lens-1970-01-01-000000-000.png",
      "snapshot filename format")
check(snapshotFilename(for: Date(timeIntervalSince1970: 0.5), timeZone: utc) != snapshotFilename(for: Date(timeIntervalSince1970: 0), timeZone: utc),
      "snapshot names differ within a second")

if failures == 0 { print("all checks passed") } else { exit(1) }
