import Carbon
import Foundation
import LaunchGridCore

public enum HotKeyStatus: Equatable, Sendable {
    case unregistered
    case registered(HotKeyConfig)
    case failed(HotKeyConfig, OSStatus)
}

/// Registers a system-wide global hotkey using Carbon RegisterEventHotKey (no Accessibility permission required).
@MainActor
final class GlobalHotKeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var callback: (() -> Void)?

    private(set) var status: HotKeyStatus = .unregistered

    private static let signature: OSType = 0x4C475244 // 'LGRD'
    private static let hotKeyID: UInt32 = 1

    init(onTrigger: @escaping () -> Void) {
        self.callback = onTrigger
        installEventHandler()
    }

    isolated deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    @discardableResult
    func register(_ config: HotKeyConfig) -> HotKeyStatus {
        unregister()

        let id = EventHotKeyID(signature: Self.signature, id: Self.hotKeyID)
        var ref: EventHotKeyRef?
        let osStatus = RegisterEventHotKey(
            config.keyCode,
            config.carbonModifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        if osStatus == noErr, let ref {
            self.hotKeyRef = ref
            self.status = .registered(config)
        } else {
            self.hotKeyRef = nil
            self.status = .failed(config, osStatus)
        }
        return self.status
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        status = .unregistered
    }

    private func installEventHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var incomingID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &incomingID
                )
                guard status == noErr,
                      incomingID.signature == GlobalHotKeyManager.signature,
                      incomingID.id == GlobalHotKeyManager.hotKeyID else {
                    return OSStatus(eventNotHandledErr)
                }

                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    manager.handleHotKeyPressed()
                }
                return noErr
            },
            1,
            &eventSpec,
            userData,
            &eventHandlerRef
        )
    }

    private func handleHotKeyPressed() {
        callback?()
    }
}
