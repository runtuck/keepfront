// The Go shortcut (⌃⌥Space) through Carbon's RegisterEventHotKey, which needs no permission.

import Carbon.HIToolbox
import Foundation

@MainActor
final class Hotkey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: @MainActor () -> Void

    nonisolated(unsafe) private static var current: Hotkey?

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
        Hotkey.current = self
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { Hotkey.current?.action() } }
            return noErr
        }, 1, &spec, nil, &handler)
    }

    /// Turns the shortcut on or off. Returns false if another app already owns ⌃⌥Space.
    @discardableResult
    func set(enabled: Bool) -> Bool {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        guard enabled else { return true }
        let id = EventHotKeyID(signature: OSType(0x4B46_524E), id: 1) // 'KFRN'
        return RegisterEventHotKey(GoShortcut.keyCode, GoShortcut.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }
}
