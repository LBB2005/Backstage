import Carbon.HIToolbox

/// Control-Option-Command-B, in any app. macOS reports this one combination and no other keys.
final class Shortcut {
    private let action: () -> Void
    private var hotKey: EventHotKeyRef?

    /// Lasts as long as the app, so it is never taken down.
    init(action: @escaping () -> Void) {
        self.action = action
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, shortcut in
            guard let shortcut else { return noErr }
            // Hot keys always arrive on the main thread.
            MainActor.assumeIsolated { Unmanaged<Shortcut>.fromOpaque(shortcut).takeUnretainedValue().action() }
            return noErr
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), nil)
        let id = EventHotKeyID(signature: 0x4253_5447 /* BSTG */, id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_B), UInt32(controlKey | optionKey | cmdKey), id, GetApplicationEventTarget(), 0, &hotKey)
    }
}
