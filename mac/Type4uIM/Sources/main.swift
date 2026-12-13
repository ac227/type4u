//
//  main.swift
//  Type4uIM — manual entry point, no @main
//

import Cocoa
import InputMethodKit
import Type4uCore

// Boot the engine (pinyin index + SQLite) before the input method starts
// accepting keystrokes. This also fails fast if the data directory is broken.
_ = EngineService.shared

// The connection name MUST follow the "<bundle-id>_Connection" convention:
// macOS derives that mach service name from the bundle identifier and
// connects to it directly — a mismatching name is simply never contacted.
let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.type4u.inputmethod.IMK"
let connectionName =
    (Bundle.main.infoDictionary?["InputMethodConnectionName"] as? String)
    ?? "\(bundleIdentifier)_Connection"

guard let imkServer = IMKServer(name: connectionName, bundleIdentifier: bundleIdentifier) else {
    NSLog("Type4uIM: failed to create IMKServer named \(connectionName)")
    exit(1)
}

NSLog("Type4uIM: IMKServer started on connection '\(connectionName)'")

let app = NSApplication.shared
// Top-level code already runs on the main thread; assume main-actor
// isolation so the UI delegate (and AppKit) can be constructed here.
let appDelegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = appDelegate
app.setActivationPolicy(.accessory)
app.run()
