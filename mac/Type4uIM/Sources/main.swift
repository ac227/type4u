//
//  main.swift
//  Type4uIM — manual entry point, no @main
//

import Cocoa
import InputMethodKit

// Start the IMK server so macOS can find our input method.
//
// The connection name MUST follow the "<bundle-id>_Connection" convention:
// macOS derives that mach service name from the bundle identifier and
// connects to it directly — a mismatching name is simply never contacted
// (the input method loads and runs, but no keystroke ever arrives).
// Info.plist's InputMethodConnectionName is the single source of truth.
let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.type4u.inputmethod.IMK"
let connectionName =
    (Bundle.main.infoDictionary?["InputMethodConnectionName"] as? String)
    ?? "\(bundleIdentifier)_Connection"

guard let server = IMKServer(name: connectionName, bundleIdentifier: bundleIdentifier) else {
    NSLog("Type4uIM: failed to create IMKServer named \(connectionName)")
    exit(1)
}

NSLog("Type4uIM: IMKServer started on connection '\(connectionName)'")

// Keep the main runloop alive.
NSApplication.shared.run()
