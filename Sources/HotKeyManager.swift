import Cocoa
import Carbon.HIToolbox

enum HotKeyPreset: String, CaseIterable {
    case cmdShiftV
    case optSpace
    case ctrlCmdV
    case optCmdV

    var title: String {
        switch self {
        case .cmdShiftV: return "⌘⇧V (Cmd + Shift + V)"
        case .optSpace:  return "⌥Space (Option + Space)"
        case .ctrlCmdV:  return "⌃⌘V (Ctrl + Cmd + V)"
        case .optCmdV:   return "⌥⌘V (Option + Cmd + V)"
        }
    }

    var shortLabel: String {
        switch self {
        case .cmdShiftV: return "⌘⇧V"
        case .optSpace:  return "⌥Space"
        case .ctrlCmdV:  return "⌃⌘V"
        case .optCmdV:   return "⌥⌘V"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .cmdShiftV, .ctrlCmdV, .optCmdV:
            return UInt32(kVK_ANSI_V)
        case .optSpace:
            return UInt32(kVK_Space)
        }
    }

    var modifiers: UInt32 {
        switch self {
        case .cmdShiftV: return UInt32(cmdKey | shiftKey)
        case .optSpace:  return UInt32(optionKey)
        case .ctrlCmdV:  return UInt32(controlKey | cmdKey)
        case .optCmdV:   return UInt32(optionKey | cmdKey)
        }
    }
}

final class HotKeyManager {
    static let shared = HotKeyManager()

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let presetKey = "ClipCast.HotKeyPreset"

    var onTrigger: (() -> Void)?

    var currentPreset: HotKeyPreset {
        get {
            if let raw = UserDefaults.standard.string(forKey: presetKey),
               let preset = HotKeyPreset(rawValue: raw) {
                return preset
            }
            return .cmdShiftV
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: presetKey)
            register(preset: newValue)
        }
    }

    private init() {
        installHandler()
    }

    private func installHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData = userData else { return noErr }
                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    manager.onTrigger?()
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )
    }

    func registerCurrent() {
        register(preset: currentPreset)
    }

    @discardableResult
    func register(preset: HotKeyPreset) -> Bool {
        if let existing = hotKeyRef {
            UnregisterEventHotKey(existing)
            hotKeyRef = nil
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x434C4950), id: 1) // 'CLIP'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            preset.keyCode,
            preset.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRef = ref
            return true
        }
        return false
    }
}
