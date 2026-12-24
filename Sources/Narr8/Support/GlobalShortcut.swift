import Carbon.HIToolbox
import SwiftUI

struct KeyCombination: Codable, Equatable {
    let key: UInt32
    let modifiers: UInt32
    let character: String

    var label: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.compactMap { modifiers & UInt32($0.0) != 0 ? $0.1 : nil }.joined() + character
    }

    var conflictsWithMenu: Bool {
        // Don't steal Narr8's own File, Edit and application menu commands.
        if modifiers == UInt32(cmdKey | shiftKey) { return character == "Z" }
        return modifiers == UInt32(cmdKey) &&
            ["Q", "H", "W", "0", ",", "Z", "X", "C", "V", "A"].contains(character)
    }

    var valid: Bool {
        let required = UInt32(optionKey | controlKey | cmdKey)
        return modifiers & required != 0 && modifiers & ~(required | UInt32(shiftKey)) == 0 &&
            key <= 127 && !character.isEmpty
    }

    init(key: Int, character: String) {
        self.key = UInt32(key)
        modifiers = UInt32(optionKey | cmdKey)
        self.character = character
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.intersection([.control, .command, .option]).isEmpty else { return nil }
        var mask = 0
        if flags.contains(.command) { mask |= cmdKey }
        if flags.contains(.control) { mask |= controlKey }
        if flags.contains(.option) { mask |= optionKey }
        if flags.contains(.shift) { mask |= shiftKey }
        modifiers = UInt32(mask)
        key = UInt32(event.keyCode)
        switch Int(key) {
        case kVK_Space: character = "Space"
        case kVK_LeftArrow: character = "←"
        case kVK_RightArrow: character = "→"
        case kVK_UpArrow: character = "↑"
        case kVK_DownArrow: character = "↓"
        default:
            guard let value = event.characters(byApplyingModifiers: []), value.count == 1,
                  value.rangeOfCharacter(from: .alphanumerics.union(.punctuationCharacters)) != nil else {
                return nil
            }
            character = value.uppercased()
        }
    }
}

enum ShortcutAction: UInt32, CaseIterable {
    case player = 1, read
    var title: String { self == .player ? "Show or hide player" : "Read selection or screen" }
    var key: String { "globalShortcut.\(rawValue)" }
    var preset: KeyCombination {
        self == .player ? KeyCombination(key: kVK_ANSI_N, character: "N")
                        : KeyCombination(key: kVK_ANSI_R, character: "R")
    }
}

/// Carbon delivers just the registered key combinations, even when another app is active.
/// A local key monitor exists only while editing a shortcut in Narr8's settings.
@MainActor @Observable
final class GlobalShortcut {
    typealias Register = (KeyCombination, ShortcutAction) -> (() -> Void)?
    private let defaults: UserDefaults
    private let registrar: Register?
    @ObservationIgnored private var pressed = Set<ShortcutAction>()
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var callbacks: [ShortcutAction: () -> Void] = [:]
    @ObservationIgnored private var registrations: [ShortcutAction: () -> Void] = [:]
    @ObservationIgnored private var monitor: Any?
    private var keys: [ShortcutAction: KeyCombination] = [:]
    fileprivate private(set) var recording: ShortcutAction?
    private(set) var warnings: [ShortcutAction: String] = [:]

    var label: String { display(.player) }
    var readLabel: String { display(.read) }

    init(defaults: UserDefaults = .standard, registrar: Register? = nil) {
        self.defaults = defaults
        self.registrar = registrar
        for action in ShortcutAction.allCases {
            let data = defaults.data(forKey: action.key)
            let saved = data.flatMap { try? JSONDecoder().decode(KeyCombination.self, from: $0) }
            keys[action] = saved.flatMap { $0.valid ? $0 : nil } ?? action.preset
        }
    }

    deinit {
        for unregister in registrations.values { unregister() }
        if let handler { RemoveEventHandler(handler) }
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    func register(action: @escaping () -> Void) { install(.player, action) }
    func registerRead(action: @escaping () -> Void) { install(.read, action) }

    private func install(_ kind: ShortcutAction, _ action: @escaping () -> Void) {
        callbacks[kind] = action
        if handler == nil, registrar == nil {
            var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
            }
            InstallEventHandler(GetApplicationEventTarget(), { _, event, pointer in
                guard let event, let pointer else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID), nil,
                                               MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard status == noErr, id.signature == 0x4E617238, let kind = ShortcutAction(rawValue: id.id)
                else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<GlobalShortcut>.fromOpaque(pointer).takeUnretainedValue()
                let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                MainActor.assumeIsolated { owner.handle(kind, isDown: down) }
                return noErr
            }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        restore(kind)
    }

    // Holding the reading shortcut must never launch a second paid request.
    func handle(_ kind: ShortcutAction, isDown: Bool) {
        guard isDown else { pressed.remove(kind); return }
        guard recording == nil, registrations[kind] != nil, pressed.insert(kind).inserted else { return }
        callbacks[kind]?()
    }

    private func activate(_ kind: ShortcutAction, _ key: KeyCombination) -> Bool {
        if let registrar {
            registrations[kind] = registrar(key, kind)
            return registrations[kind] != nil
        }
        guard handler != nil else { return false }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4E617238, id: kind.rawValue) // Nar8
        guard RegisterEventHotKey(key.key, key.modifiers, id, GetApplicationEventTarget(),
                                  OptionBits(kEventHotKeyExclusive), &ref) == noErr, let ref else { return false }
        registrations[kind] = { UnregisterEventHotKey(ref) }
        return true
    }

    private func suspend(_ kind: ShortcutAction) {
        pressed.remove(kind)
        registrations.removeValue(forKey: kind)?()
    }

    private func restore(_ kind: ShortcutAction) {
        guard callbacks[kind] != nil else { return }
        suspend(kind)
        let key = keys[kind] ?? kind.preset
        warnings[kind] = activate(kind, key) ? nil : "\(key.label) is unavailable. Choose another shortcut."
    }

    fileprivate func display(_ kind: ShortcutAction) -> String {
        (keys[kind] ?? kind.preset).label
    }

    fileprivate func record(_ kind: ShortcutAction) {
        cancel()
        recording = kind
        warnings[kind] = nil
        // Suspend both shortcuts so entering the other combination cannot start a capture.
        for action in ShortcutAction.allCases { suspend(action) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !event.isARepeat else { return nil }
            if Int(event.keyCode) == kVK_Escape { self.cancel(); return nil }
            guard let key = KeyCombination(event: event) else {
                self.warnings[kind] = "Hold ⌃, ⌥ or ⌘ and press a letter, number, arrow or Space."
                return nil
            }
            self.save(key, for: kind)
            return nil
        }
    }

    fileprivate func cancel() {
        guard recording != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        for action in ShortcutAction.allCases { restore(action) }
    }

    func reset(_ kind: ShortcutAction) { save(kind.preset, for: kind) }

    func save(_ proposed: KeyCombination, for kind: ShortcutAction) {
        cancel()
        guard proposed.valid, !proposed.conflictsWithMenu else {
            warnings[kind] = proposed.conflictsWithMenu
                ? "That shortcut is used by a menu command. Choose another shortcut."
                : "Hold ⌃, ⌥ or ⌘ and press another key."
            return
        }
        if keys.contains(where: { $0.key != kind && $0.value.key == proposed.key && $0.value.modifiers == proposed.modifiers }) {
            warnings[kind] = "That shortcut is assigned to the other action."
            return
        }
        suspend(kind)
        guard activate(kind, proposed) else {
            restore(kind)
            warnings[kind] = "\(proposed.label) is unavailable. Choose another shortcut."
            return
        }
        keys[kind] = proposed
        warnings[kind] = nil
        defaults.set(try? JSONEncoder().encode(proposed), forKey: kind.key)
    }
}

struct ShortcutPicker: View {
    let shortcut: GlobalShortcut

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(ShortcutAction.allCases, id: \.rawValue) { kind in
                let editing = shortcut.recording == kind
                HStack(spacing: 10) {
                    Text(kind.title).font(.system(size: 14, weight: .medium))
                    Spacer()
                    Button {
                        if editing { shortcut.cancel() } else { shortcut.record(kind) }
                    } label: {
                        Text(editing ? "Press keys…" : shortcut.display(kind))
                            .font(.system(size: 13, weight: .medium)).frame(minWidth: 98)
                    }
                    .help(editing ? "Press Escape to cancel" : "Record shortcut")
                    .accessibilityLabel("\(kind.title), \(shortcut.display(kind))")
                    Button("Reset") { shortcut.reset(kind) }
                }
                if let warning = shortcut.warnings[kind] {
                    Text(warning).font(.callout).foregroundStyle(.orange)
                }
            }
        }
        .onDisappear { shortcut.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            shortcut.cancel()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            shortcut.cancel()
        }
    }
}
