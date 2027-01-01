import Foundation
import IOKit

let state = ProcessInfo.processInfo.thermalState
let name: String
switch state {
case .nominal: name = "nominal"
case .fair: name = "fair"
case .serious: name = "serious"
case .critical: name = "critical"
@unknown default: name = "unknown"
}
if CommandLine.arguments.contains("--snapshot") {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    guard service != 0 else { exit(1) }
    defer { IOObjectRelease(service) }
    guard let closed = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString,
        kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool else { exit(1) }
    print("\(Int(Date().timeIntervalSince1970)) \(closed ? "Yes" : "No") \(state.rawValue) \(name)")
} else {
    print("\(state.rawValue) \(name)")
}
