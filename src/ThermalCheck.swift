import Foundation

let state = ProcessInfo.processInfo.thermalState
let name: String
switch state {
case .nominal: name = "nominal"
case .fair: name = "fair"
case .serious: name = "serious"
case .critical: name = "critical"
@unknown default: name = "unknown"
}
print("\(state.rawValue) \(name)")
