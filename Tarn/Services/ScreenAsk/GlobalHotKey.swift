import Carbon.HIToolbox
import Foundation

/// One system-wide keyboard shortcut (the quick bar's), through Carbon's RegisterEventHotKey.
///
/// Why Carbon: it is the one way for an app to own a global shortcut without a permission. An
/// event tap or a global key monitor would need Input Monitoring or Accessibility. macOS delivers
/// only this exact combination to Tarn and nothing else that is typed. Checked on this Mac:
/// registering needs no prompt.
@MainActor
final class GlobalHotKey {
    var onPress: (() -> Void)?
    private(set) var registered: QuickBarShortcut?

    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    /// 'TRNQ': tells Tarn's shortcut apart from any other in the app's event target.
    private static let signature: OSType = 0x5452_4E51

    /// Takes the shortcut, replacing the one held before. Returns Carbon's status: noErr, or
    /// eventHotKeyExistsErr when another app already owns that combination.
    @discardableResult
    func register(_ shortcut: QuickBarShortcut) -> OSStatus {
        unregister()
        installHandler()
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, EventHotKeyID(signature: Self.signature, id: 1),
                                         GetApplicationEventTarget(), 0, &newRef)
        if status == noErr {
            ref = newRef
            registered = shortcut
        }
        return status
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        registered = nil
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard id.signature == GlobalHotKey.signature else { return OSStatus(eventNotHandledErr) }
            let me = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { MainActor.assumeIsolated { me.onPress?() } }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
