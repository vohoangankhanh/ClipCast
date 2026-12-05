import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var pollTimer: Timer?
    private var lastChangeCount: Int = NSPasteboard.general.changeCount

    private let launchAgentLabel = "com.local.ClipCast"
    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenuBar()
        setupPasteboardMonitoring()
        setupHotKeys()

        // Capture initial clipboard item if non-empty
        if (NSPasteboard.general.types ?? []).isEmpty == false {
            ClipStore.shared.capture(from: NSPasteboard.general, sourceApp: NSWorkspace.shared.frontmostApplication)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        SpotlightChordMonitor.shared.stop()
        ClipStore.shared.saveNow()
    }

    private func setupHotKeys() {
        HotKeyManager.shared.onTrigger = {
            ClipboardPanelController.shared.toggle()
        }
        HotKeyManager.shared.registerCurrent()

        SpotlightChordMonitor.shared.onChordTriggered = {
            ClipboardPanelController.shared.show()
        }
        SpotlightChordMonitor.shared.start()
    }

    private func setupPasteboardMonitoring() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(syncPasteboardNow),
            name: NSNotification.Name("ClipCastSyncNow"),
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(ignoreSelfWrite),
            name: NSNotification.Name("ClipCastDidWritePasteboard"),
            object: nil
        )

        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            self?.checkPasteboard()
        }
        if let pollTimer = pollTimer {
            RunLoop.main.add(pollTimer, forMode: .common)
        }
    }

    @objc private func ignoreSelfWrite() {
        lastChangeCount = NSPasteboard.general.changeCount
    }

    @objc private func syncPasteboardNow() {
        checkPasteboard()
    }

    private func checkPasteboard() {
        let pb = NSPasteboard.general
        let current = pb.changeCount
        guard current != lastChangeCount else { return }
        lastChangeCount = current
        let source = NSWorkspace.shared.frontmostApplication
        let effectiveSource = (source?.bundleIdentifier == Bundle.main.bundleIdentifier) ? nil : source
        ClipStore.shared.capture(from: pb, sourceApp: effectiveSource)
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "ClipCast")
            button.image?.isTemplate = true
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let currentShortcut = HotKeyManager.shared.currentPreset.shortLabel
        let openItem = NSMenuItem(
            title: "Open Clipboard History (\(currentShortcut)  or  ⌘Space → ⌘4)",
            action: #selector(openClipboard),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(NSMenuItem.separator())

        // Shortcut submenu
        let shortcutMenu = NSMenu()
        for preset in HotKeyPreset.allCases {
            let item = NSMenuItem(title: preset.title, action: #selector(selectHotKeyPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.rawValue
            item.state = (preset == HotKeyManager.shared.currentPreset) ? .on : .off
            shortcutMenu.addItem(item)
        }
        let shortcutParent = NSMenuItem(title: "Direct Shortcut", action: nil, keyEquivalent: "")
        shortcutParent.submenu = shortcutMenu
        menu.addItem(shortcutParent)

        // Accessibility status item
        let trusted = PasteHelper.isAccessibilityTrusted
        let axTitle = trusted
            ? "Auto-Paste & ⌘Space→⌘4: Enabled"
            : "Enable Auto-Paste & ⌘Space→⌘4 (Grant Accessibility)..."
        let axItem = NSMenuItem(title: axTitle, action: #selector(openAccessibility), keyEquivalent: "")
        axItem.target = self
        axItem.state = trusted ? .on : .off
        menu.addItem(axItem)

        // Launch at Login toggle
        let loginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = isLaunchAtLoginEnabled() ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(NSMenuItem.separator())

        let clearItem = NSMenuItem(
            title: "Clear Unpinned History",
            action: #selector(clearUnpinned),
            keyEquivalent: ""
        )
        clearItem.target = self
        menu.addItem(clearItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(
            title: "Quit ClipCast",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func openClipboard() {
        ClipboardPanelController.shared.show()
    }

    @objc private func selectHotKeyPreset(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = HotKeyPreset(rawValue: raw) else { return }
        HotKeyManager.shared.currentPreset = preset
    }

    @objc private func openAccessibility() {
        PasteHelper.promptAccessibilityIfNeeded()
        PasteHelper.openAccessibilitySettings()
    }

    @objc private func clearUnpinned() {
        ClipStore.shared.clearUnpinned()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func isLaunchAtLoginEnabled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    @objc private func toggleLaunchAtLogin() {
        if isLaunchAtLoginEnabled() {
            try? FileManager.default.removeItem(at: launchAgentURL)
        } else {
            let exePath = Bundle.main.executablePath ?? "/Applications/ClipCast.app/Contents/MacOS/ClipCast"
            let plist: [String: Any] = [
                "Label": launchAgentLabel,
                "ProgramArguments": [exePath],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            try? FileManager.default.createDirectory(
                at: launchAgentURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            (plist as NSDictionary).write(to: launchAgentURL, atomically: true)
        }
    }
}
