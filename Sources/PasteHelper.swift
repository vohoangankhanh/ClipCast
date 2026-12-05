import Cocoa
import Carbon.HIToolbox
import ApplicationServices

final class PasteHelper {
    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    static func promptAccessibilityIfNeeded() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @discardableResult
    static func writeToPasteboard(_ item: ClipItem) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()

        let ok: Bool
        switch item.kind {
        case .text, .link, .color:
            guard let text = item.text else { return false }
            ok = pb.setString(text, forType: .string)

        case .image:
            guard let image = ClipStore.shared.loadImage(for: item) else { return false }
            ok = pb.writeObjects([image])

        case .file:
            let urls = (item.filePaths ?? []).map { URL(fileURLWithPath: $0) as NSURL }
            guard !urls.isEmpty else { return false }
            ok = pb.writeObjects(urls)
        }

        if ok {
            NotificationCenter.default.post(name: NSNotification.Name("ClipCastDidWritePasteboard"), object: nil)
        }
        return ok
    }

    static func pasteIntoPreviousApp(_ previousApp: NSRunningApplication?, item: ClipItem, autoPaste: Bool) -> Bool {
        guard writeToPasteboard(item) else { return false }

        guard autoPaste && isAccessibilityTrusted else {
            if let app = previousApp, app.bundleIdentifier != Bundle.main.bundleIdentifier {
                app.activate(options: [.activateIgnoringOtherApps])
            }
            return false
        }

        if let app = previousApp, app.bundleIdentifier != Bundle.main.bundleIdentifier {
            app.activate(options: [.activateIgnoringOtherApps])
            waitForActivationAndPaste(app: app, attemptsLeft: 20)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                sendCmdV()
            }
        }
        return true
    }

    private static func waitForActivationAndPaste(app: NSRunningApplication, attemptsLeft: Int) {
        if app.isActive || attemptsLeft <= 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                sendCmdV()
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            waitForActivationAndPaste(app: app, attemptsLeft: attemptsLeft - 1)
        }
    }

    private static func sendCmdV() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let vKey = CGKeyCode(kVK_ANSI_V)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
