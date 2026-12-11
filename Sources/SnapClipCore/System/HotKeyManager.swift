import Carbon
import Foundation
import Observation

@MainActor
@Observable
public final class HotKeyManager {
    private static let signature: OSType = 0x534E4350 // 'SNCP'

    private final class HandleBox: @unchecked Sendable {
        var eventHandlerRef: EventHandlerRef?
        var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]

        deinit {
            for ref in hotKeyRefs.values {
                UnregisterEventHotKey(ref)
            }
            if let handler = eventHandlerRef {
                RemoveEventHandler(handler)
            }
        }
    }

    private let handles = HandleBox()
    private var actionMap: [UInt32: HotKeyAction] = [:]
    private var nextID: UInt32 = 1

    public private(set) var failedActions: Set<HotKeyAction> = []
    public var onAction: ((HotKeyAction) -> Void)?

    public init() {
        installEventHandler()
    }

    @discardableResult
    public func registerDefaults(from settings: AppSettings) -> Set<HotKeyAction> {
        unregisterAll()
        var failures = Set<HotKeyAction>()
        for action in HotKeyAction.allCases {
            guard let binding = settings.binding(for: action) else { continue }
            if !register(action: action, binding: binding) {
                failures.insert(action)
            }
        }
        failedActions = failures
        return failures
    }

    @discardableResult
    public func register(action: HotKeyAction, binding: HotKeyBinding) -> Bool {
        let id = nextID
        nextID += 1

        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(
            binding.keyCode,
            binding.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        if status == noErr, let ref {
            handles.hotKeyRefs[id] = ref
            actionMap[id] = action
            return true
        }
        return false
    }

    public func unregisterAll() {
        for ref in handles.hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        handles.hotKeyRefs.removeAll()
        actionMap.removeAll()
    }

    private func installEventHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, eventRef, userData -> OSStatus in
            guard let eventRef, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == HotKeyManager.signature else {
                return OSStatus(eventNotHandledErr)
            }

            let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            let id = hotKeyID.id
            Task { @MainActor in
                manager.handleHotKey(id: id)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            selfPtr,
            &handles.eventHandlerRef
        )
    }

    private func handleHotKey(id: UInt32) {
        guard let action = actionMap[id] else { return }
        onAction?(action)
    }
}
