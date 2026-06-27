//
//  main.swift
//  Type4uIM — manual entry point, no @main
//

import Cocoa
import InputMethodKit

// Start the IMK server so macOS can find our input method.
let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.type4u.inputmethod.IMK"
let connectionName = "type4u-server"

guard let server = IMKServer(name: connectionName, bundleIdentifier: bundleIdentifier) else {
    NSLog("Type4uIM: failed to create IMKServer named \(connectionName)")
    exit(1)
}

NSLog("Type4uIM: IMKServer started on connection '\(connectionName)'")

// Keep the main runloop alive.
NSApplication.shared.run()
