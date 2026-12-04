import Foundation
let d = UserDefaults(suiteName: "theboringteam.boringnotch")!
if CommandLine.arguments.count > 2 { d.set(CommandLine.arguments[2] == "1", forKey: CommandLine.arguments[1]) } else { d.removeObject(forKey: CommandLine.arguments[1]) }
d.synchronize()
print(d.object(forKey: CommandLine.arguments[1]) as Any)
