import CoreGraphics
import Foundation
let opts: CGWindowListOption = [.optionAll]
let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as! [[String: Any]]
let target = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Boring Notch"
for w in list where (w[kCGWindowOwnerName as String] as? String) == target {
  let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
  print(w[kCGWindowNumber as String] ?? "", "layer", w[kCGWindowLayer as String] ?? "", "onscreen", w[kCGWindowIsOnscreen as String] ?? false, "alpha", w[kCGWindowAlpha as String] ?? "", b)
}
