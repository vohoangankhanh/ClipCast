import Cocoa
import Carbon.HIToolbox

final class SpotlightChordMonitor {
    static let shared = SpotlightChordMonitor()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retryTimer: Timer?

    private var lastCmdSpaceTime: CFAbsoluteTime = 0
    private let chordWindowSeconds: CFAbsoluteTime = 5.0

    var isActive: Bool { eventTap != nil }
    var onChordTriggered: (() -> Void)?

    private init() {}

    func start() {
        attemptInstallTap()
        if eventTap == nil && retryTimer == nil {
            // Re-check periodically until user grants Accessibility permission
            retryTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                self?.attemptInstallTap()
            }
        }
    }

    func stop() {
        retryTimer?.invalidate()
        retryTimer = nil
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            eventTap = nil
        }
    }

    private func attemptInstallTap() {
        guard eventTap == nil else { return }
        guard AXIsProcessTrusted() else { return }

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo = userInfo else {
                    return Unmanaged.passUnretained(event)
                }
                let monitor = Unmanaged<SpotlightChordMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = monitor.eventTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown else {
                    return Unmanaged.passUnretained(event)
                }
                return monitor.handleKeyDown(event)
            },
            userInfo: selfPtr
        ) else {
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        eventTap = tap
        runLoopSource = source
        retryTimer?.invalidate()
        retryTimer = nil
    }

    private func handleKeyDown(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let relevantFlags: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
        let flags = event.flags.intersection(relevantFlags)

        // Cmd + Space starts the Spotlight chord window
        if keyCode == kVK_Space && flags == .maskCommand {
            lastCmdSpaceTime = CFAbsoluteTimeGetCurrent()
            return Unmanaged.passUnretained(event)
        }

        // Escape or Return ends the Spotlight session
        if keyCode == kVK_Escape || keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter {
            lastCmdSpaceTime = 0
            return Unmanaged.passUnretained(event)
        }

        // Cmd + 4 within chord window after Cmd + Space triggers Clipboard picker
        if keyCode == kVK_ANSI_4 && flags == .maskCommand {
            let elapsed = CFAbsoluteTimeGetCurrent() - lastCmdSpaceTime
            if lastCmdSpaceTime > 0 && elapsed <= chordWindowSeconds {
                lastCmdSpaceTime = 0
                DispatchQueue.main.async { [weak self] in
                    if Self.isSpotlightWindowVisible() {
                        Self.sendEscapeToCloseSpotlight()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                            self?.onChordTriggered?()
                        }
                    } else {
                        self?.onChordTriggered?()
                    }
                }
                return nil // Swallow Cmd+4
            }
        }

        return Unmanaged.passUnretained(event)
    }

    private static func isSpotlightWindowVisible() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        return list.contains { info in
            (info[kCGWindowOwnerName as String] as? String) == "Spotlight"
        }
    }

    private static func sendEscapeToCloseSpotlight() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let esc = CGKeyCode(kVK_Escape)
        if let down = CGEvent(keyboardEventSource: source, virtualKey: esc, keyDown: true),
           let up = CGEvent(keyboardEventSource: source, virtualKey: esc, keyDown: false) {
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }
}
