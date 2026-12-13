import AppKit
import SwiftUI

/// Owns the single settings / memory window. The app is an accessory agent,
/// so the window is created lazily from the menu bar and kept alive when
/// closed (the process stays resident as the input method).
@MainActor
final class MainWindowController: NSWindowController {
    convenience init(model: AppModel) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Type4u"
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 880, height: 600)
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentViewController = NSHostingController(
            rootView: MainView().environmentObject(model)
        )
        // NSHostingController otherwise shrinks the window to SwiftUI's
        // fitting size; enforce the intended default and minimum.
        window.setContentSize(NSSize(width: 1040, height: 720))
        window.contentMinSize = NSSize(width: 880, height: 600)
        window.center()
        self.init(window: window)
    }

    func show(section: MainSection) {
        AppModel.shared.selection = section
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}
