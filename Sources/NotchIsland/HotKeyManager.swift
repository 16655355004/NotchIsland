import AppKit
import Carbon
import Foundation

enum GlobalHotKeyAction: UInt32, CaseIterable {
    case toggleIsland = 1      // ⌃⌥Space
    case openClipboard = 2     // ⇧⌥V
    case openNotes = 3         // ⇧⌥N
    case openAgy = 4           // ⇧⌥A
}

/// Zero-permission system-wide global hotkeys powered by Carbon `RegisterEventHotKey`.
@MainActor
final class HotKeyManager: ObservableObject {
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: enabledKey)
            if isEnabled {
                registerAll()
            } else {
                unregisterAll()
            }
        }
    }

    var onAction: ((GlobalHotKeyAction) -> Void)?

    private let enabledKey = "com.dwh.NotchIsland.globalHotKeysEnabled"
    private let signature: OSType = 0x4E49534C // 'NISL'
    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?
    nonisolated(unsafe) private var hotKeyRefs: [EventHotKeyRef] = []

    deinit {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    init() {
        if UserDefaults.standard.object(forKey: enabledKey) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = UserDefaults.standard.bool(forKey: enabledKey)
        }
    }

    func start() {
        installEventHandlerIfNeeded()
        if isEnabled {
            registerAll()
        }
    }

    func stop() {
        unregisterAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, let action = GlobalHotKeyAction(rawValue: hotKeyID.id) else {
                return OSStatus(eventNotHandledErr)
            }
            let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in
                manager.onAction?(action)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
    }

    private func registerAll() {
        unregisterAll()

        // ⌃⌥Space -> Toggle NotchIsland
        register(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), action: .toggleIsland)
        // ⇧⌥V -> Clipboard tab
        register(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(shiftKey | optionKey), action: .openClipboard)
        // ⇧⌥N -> Quick Notes tab
        register(keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(shiftKey | optionKey), action: .openNotes)
        // ⇧⌥A -> AGY Hub tab
        register(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(shiftKey | optionKey), action: .openAgy)
    }

    private func register(keyCode: UInt32, modifiers: UInt32, action: GlobalHotKeyAction) {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: signature, id: action.rawValue)
        let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            hotKeyRefs.append(ref)
        }
    }

    private func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }
}
