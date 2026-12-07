import Foundation

var failures = 0
func check(_ cond: Bool, _ what: String, line: Int = #line) {
    if !cond { failures += 1; print("FAIL (line \(line)): \(what)") }
}

check(LensCore.name == "Lens", "module name")

if failures == 0 { print("all checks passed") } else { exit(1) }
