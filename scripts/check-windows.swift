// Lists the on-screen windows a process owns, to prove a window really appeared.
// Usage: swift scripts/check-windows.swift <pid> <min-width> <min-height> [top]
//   exits 0 if a window at least that big is on screen ("top": touching the top of the screen).
// Window titles need Screen Recording permission, so this only uses sizes and positions.
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count >= 4, let pid = Int(args[1]), let minW = Double(args[2]), let minH = Double(args[3]) else {
    print("usage: check-windows.swift <pid> <min-width> <min-height> [top]"); exit(2)
}
let wantTop = args.count > 4 && args[4] == "top"
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
var found = false
for w in list where (w[kCGWindowOwnerPID as String] as? Int) == pid {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    let (x, y, width, height) = (b["X"] ?? 0, b["Y"] ?? 0, b["Width"] ?? 0, b["Height"] ?? 0)
    let layer = w[kCGWindowLayer as String] as? Int ?? 0
    print("window layer=\(layer) x=\(Int(x)) y=\(Int(y)) w=\(Int(width)) h=\(Int(height))")
    if width >= minW && height >= minH && (!wantTop || y <= 0.5) { found = true }
}
print(found ? "OK: found the window" : "FAIL: no on-screen window at least \(Int(minW))x\(Int(minH))\(wantTop ? " at the top" : "")")
exit(found ? 0 : 1)
