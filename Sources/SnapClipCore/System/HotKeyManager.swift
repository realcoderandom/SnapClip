import Carbon
import Foundation
import Observation

public enum HotKeyChangeFailure: Equatable, Sendable {
    case conflict(HotKeyAction)
    case unavailable(HotKeyAction)
}

protocol HotKeyRegistry: AnyObject {
    @MainActor func register(_ binding: HotKeyBinding, id: UInt32) -> Bool
    @MainActor func unregister(id: UInt32)
}

@MainActor
@Observable
public final class HotKeyManager {
    private static let signature: OSType = 0x534E4350 // 'SNCP'

    private final class HandleBox: HotKeyRegistry, @unchecked Sendable {
        var eventHandlerRef: EventHandlerRef?
        var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]

        func register(_ binding: HotKeyBinding, id: UInt32) -> Bool {
            guard eventHandlerRef != nil else { return false }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                binding.keyCode,
                binding.modifiers,
                EventHotKeyID(signature: HotKeyManager.signature, id: id),
                GetApplicationEventTarget(),
                0,
                &ref
            )
            guard status == noErr, let ref else { return false }
            hotKeyRefs[id] = ref
            return true
        }

        func unregister(id: UInt32) {
            if let ref = hotKeyRefs.removeValue(forKey: id) {
                UnregisterEventHotKey(ref)
            }
        }

        deinit {
            for ref in hotKeyRefs.values {
                UnregisterEventHotKey(ref)
            }
            if let handler = eventHandlerRef {
                RemoveEventHandler(handler)
            }
        }
    }

    private struct Registration {
        let action: HotKeyAction
        let binding: HotKeyBinding
    }

    private let registry: any HotKeyRegistry
    private var registrations: [UInt32: Registration] = [:]
    @ObservationIgnored private var menuCaptureID: UInt32?
    private var nextID: UInt32 = 1

    public private(set) var failedActions: Set<HotKeyAction> = []
    public var onAction: ((HotKeyAction) -> Void)?

    public init() {
        let handles = HandleBox()
        registry = handles
        installEventHandler(handles)
    }

    init(registry: any HotKeyRegistry) {
        self.registry = registry
    }

    public func activeBinding(for action: HotKeyAction) -> HotKeyBinding? {
        registrations.values.first { $0.action == action }?.binding
    }

    /// Carbon can defer a registered hot key until the menu closes. Let the menu
    /// receive this combination locally while keeping the binding and its label.
    public func beginMenuCapture() -> Bool {
        guard menuCaptureID == nil,
              let id = registrations.first(where: { $0.value.action == .captureRegion })?.key else { return false }
        menuCaptureID = id
        registry.unregister(id: id)
        return true
    }

    public func matchesMenuCapture(keyCode: UInt32, modifiers: UInt32) -> Bool {
        guard let id = menuCaptureID, let entry = registrations[id], entry.action == .captureRegion else { return false }
        return entry.binding.keyCode == keyCode && entry.binding.modifiers == modifiers
    }

    public func endMenuCapture() {
        guard let id = menuCaptureID else { return }
        menuCaptureID = nil
        // Settings or shutdown may have retired this registration during tracking.
        guard let entry = registrations[id] else { return }
        if !registry.register(entry.binding, id: id) {
            registrations.removeValue(forKey: id)
            failedActions.insert(entry.action)
        }
    }

    @discardableResult
    public func registerDefaults(from settings: AppSettings) -> Set<HotKeyAction> {
        _ = installBindings(
            requiring: [],
            prioritizing: settings.isCustomBinding(for:),
            bindingFor: settings.binding(for:)
        )
        return failedActions
    }

    public func update(_ binding: HotKeyBinding?, for action: HotKeyAction, in settings: AppSettings) -> HotKeyChangeFailure? {
        if let binding, let other = settings.conflictingAction(for: binding, excluding: action) {
            registerDefaults(from: settings)
            return .conflict(other)
        }
        // Recording suspends all registrations. An unrelated unavailable shortcut
        // must not block editing a working one or disabling a broken one.
        let failure = installBindings(requiring: [action], prioritizing: settings.isCustomBinding(for:)) {
            $0 == action ? binding : settings.binding(for: $0)
        }
        if let failure {
            registerDefaults(from: settings)
            return .unavailable(failure)
        }
        settings.setBinding(binding, for: action)
        return nil
    }

    public func resetAll(in settings: AppSettings) -> HotKeyChangeFailure? {
        if let failure = installBindings(requiring: Set(HotKeyAction.allCases), bindingFor: { $0.defaultBinding }) {
            registerDefaults(from: settings)
            return .unavailable(failure)
        }
        settings.resetAllBindings()
        return nil
    }

    @discardableResult
    public func register(action: HotKeyAction, binding: HotKeyBinding) -> Bool {
        if let existing = registrations.first(where: { $0.value.binding.matchesKeyCombination(binding) }) {
            return existing.value.action == action
        }
        guard let id = reserve(binding) else { return false }
        if let previous = registrations.first(where: { $0.value.action == action }) {
            registry.unregister(id: previous.key)
            registrations.removeValue(forKey: previous.key)
        }
        registrations[id] = Registration(action: action, binding: binding)
        failedActions.remove(action)
        return true
    }

    /// Hold existing Carbon registrations until every required combination is
    /// available. Resetting all shortcuts can also swap two existing bindings.
    private func installBindings(
        requiring required: Set<HotKeyAction>,
        prioritizing isCustom: (HotKeyAction) -> Bool = { _ in false },
        bindingFor: (HotKeyAction) -> HotKeyBinding?
    ) -> HotKeyAction? {
        var next: [UInt32: Registration] = [:]
        var failures = Set<HotKeyAction>()
        // A new default can collide with a shortcut saved on an earlier version.
        let actions = HotKeyAction.allCases.sorted { isCustom($0) && !isCustom($1) }
        for action in actions {
            guard let binding = bindingFor(action) else { continue }
            let existing = registrations.first { $0.value.binding.matchesKeyCombination(binding) }
            if let id = existing?.key ?? reserve(binding), next[id] == nil {
                next[id] = Registration(action: action, binding: binding)
            } else if required.contains(action) {
                for id in next.keys where registrations[id] == nil {
                    registry.unregister(id: id)
                }
                return action
            } else {
                failures.insert(action)
            }
        }

        for id in registrations.keys where next[id] == nil {
            registry.unregister(id: id)
        }
        registrations = next
        failedActions = failures
        return nil
    }

    private func reserve(_ binding: HotKeyBinding) -> UInt32? {
        let id = nextID
        nextID += 1
        return registry.register(binding, id: id) ? id : nil
    }

    public func unregisterAll() {
        menuCaptureID = nil
        for id in registrations.keys {
            registry.unregister(id: id)
        }
        registrations.removeAll()
    }

    private func installEventHandler(_ handles: HandleBox) {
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
        guard let action = registrations[id]?.action else { return }
        onAction?(action)
    }
}
