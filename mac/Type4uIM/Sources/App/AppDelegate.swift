import AppKit
import ServiceManagement

/// Menu bar entry point for the single-process input method.
///
/// The process is both the IMK server and the settings UI. `main.swift`
/// starts the `IMKServer` before `NSApplication.run()`; this delegate adds
/// the status item, the menu bar commands and the lazily created main window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel.shared
    private var statusItem: NSStatusItem?
    private var modeMenuItem: NSMenuItem?
    private var windowController: MainWindowController?
    private let launchAtLoginItem = NSMenuItem(
        title: "在登录时启动",
        action: nil,
        keyEquivalent: ""
    )

    private static let firstLaunchKey = "Type4uHasShownMainWindow"

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildMainMenu()
        buildStatusItem()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(inputModeDidChange),
            name: InputMode.didChangeNotification,
            object: nil
        )
        refreshModeIndicator()

        windowController = MainWindowController(model: model)

        Task { await model.refreshAll() }

        // Dev convenience: `Type4uIM --section=trial` opens a given panel.
        if let raw = ProcessInfo.processInfo.arguments
            .first(where: { $0.hasPrefix("--section=") })?
            .dropFirst("--section=".count),
           let section = MainSection(rawValue: String(raw)) {
            showWindow(section: section)
            return
        }

        // Show the window on the very first launch so the user can see the
        // memory panel; afterwards the app stays quietly in the menu bar.
        if !UserDefaults.standard.bool(forKey: Self.firstLaunchKey) {
            UserDefaults.standard.set(true, forKey: Self.firstLaunchKey)
            showWindow(section: .memory)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(section: model.selection)
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: - Window

    private func showWindow(section: MainSection) {
        if windowController == nil {
            windowController = MainWindowController(model: model)
        }
        model.selection = section
        windowController?.show(section: section)
    }

    // MARK: - Menu bar

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            if let image = NSImage(
                systemSymbolName: "keyboard",
                accessibilityDescription: "Type4u"
            ) {
                image.isTemplate = true
                button.image = image
                button.imagePosition = .imageLeading
            } else {
                button.title = "T4"
            }
            button.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            button.toolTip = "Type4u 输入法"
        }

        let menu = NSMenu()
        menu.addItem(menuItem("打开 Type4u", action: #selector(openMainWindow), key: "o"))
        menu.addItem(menuItem("试用编辑器", action: #selector(openTrial), key: "t"))
        let modeItem = menuItem("切换到纯英文输入", action: #selector(toggleInputMode), key: "")
        modeMenuItem = modeItem
        menu.addItem(modeItem)
        menu.addItem(menuItem("设置…", action: #selector(openSettings), key: ","))
        menu.addItem(.separator())

        launchAtLoginItem.target = self
        launchAtLoginItem.action = #selector(toggleLaunchAtLogin)
        launchAtLoginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())
        menu.addItem(menuItem("关于 Type4u", action: #selector(showAbout), key: ""))
        menu.addItem(.separator())
        menu.addItem(menuItem("退出 Type4u", action: #selector(quit), key: "q"))

        item.menu = menu
        statusItem = item
    }

    @objc private func toggleInputMode() {
        InputMode.current = InputMode.current.toggled
        NotificationCenter.default.post(name: InputMode.didChangeNotification, object: nil)
        refreshModeIndicator()
    }

    @objc private func inputModeDidChange() {
        refreshModeIndicator()
    }

    /// The menu bar icon doubles as the 中/英 indicator.
    private func refreshModeIndicator() {
        let mode = InputMode.current
        statusItem?.button?.title = " " + mode.label
        modeMenuItem?.title = mode == .mixed ? "切换到纯英文输入" : "切换到中英混合输入"
    }

    private func menuItem(_ title: String, action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func buildMainMenu() {
        let appName = "Type4u"
        let mainMenu = NSMenu()

        // ── Application menu ────────────────────────────────────────────
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(menuItem("关于 Type4u", action: #selector(showAbout), key: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(menuItem("设置…", action: #selector(openSettings), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // ── Edit menu (needed for text fields / editor) ─────────────────
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: Selector(("cut:")), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: Selector(("copy:")), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: Selector(("paste:")), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: Selector(("selectAll:")), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // ── Window menu ─────────────────────────────────────────────────
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    // MARK: - Actions

    @objc private func openMainWindow() {
        showWindow(section: .memory)
    }

    @objc private func openTrial() {
        showWindow(section: .trial)
    }

    @objc private func openSettings() {
        showWindow(section: .llm)
    }

    @objc private func showAbout() {
        showWindow(section: .about)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
                model.status = "已关闭「在登录时启动」"
            } else {
                try SMAppService.mainApp.register()
                model.status = "已启用「在登录时启动」"
            }
        } catch {
            model.status = "设置登录启动失败: \(error.localizedDescription)"
        }
        launchAtLoginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
}
