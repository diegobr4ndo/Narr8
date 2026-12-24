import Carbon.HIToolbox
import XCTest
@testable import Narr8

final class ShortcutTests: XCTestCase {
    @MainActor
    func testRegistrationDispatchAndHeldKey() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var callbacks: [ShortcutAction] = []
        var active = Set<ShortcutAction>()
        do {
            let shortcuts = GlobalShortcut(defaults: defaults) { _, kind in
                guard active.insert(kind).inserted else { return nil }
                return { active.remove(kind) }
            }
            shortcuts.register { callbacks.append(.player) }
            shortcuts.registerRead { callbacks.append(.read) }
            XCTAssertEqual(active, Set(ShortcutAction.allCases))
            shortcuts.handle(.read, isDown: true)
            shortcuts.handle(.read, isDown: true)
            shortcuts.handle(.player, isDown: true)
            shortcuts.handle(.read, isDown: false)
            shortcuts.handle(.read, isDown: true)
            XCTAssertEqual(callbacks, [.read, .player, .read])
        }
        XCTAssertTrue(active.isEmpty)
    }

    @MainActor
    func testConflictsRestorePreviousBindingAndRebindPersists() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var active: [ShortcutAction: KeyCombination] = [:]
        let shortcuts = GlobalShortcut(defaults: defaults) { key, kind in
            guard key.key != kVK_ANSI_F else { return nil }
            active[kind] = key
            return { active[kind] = nil }
        }
        shortcuts.register {}
        shortcuts.registerRead {}
        shortcuts.save(ShortcutAction.player.preset, for: .read)
        XCTAssertNotNil(shortcuts.warnings[.read])
        XCTAssertEqual(active[.read], ShortcutAction.read.preset)
        shortcuts.save(KeyCombination(key: kVK_ANSI_F, character: "F"), for: .read)
        XCTAssertNotNil(shortcuts.warnings[.read])
        XCTAssertEqual(active[.read], ShortcutAction.read.preset)
        XCTAssertNil(defaults.data(forKey: ShortcutAction.read.key))
        shortcuts.save(KeyCombination(key: kVK_ANSI_B, character: "B"), for: .read)
        XCTAssertNil(shortcuts.warnings[.read])
        XCTAssertEqual(shortcuts.readLabel, "⌥⌘B")
        XCTAssertEqual(GlobalShortcut(defaults: defaults).readLabel, "⌥⌘B")
        shortcuts.reset(.read)
        XCTAssertEqual(GlobalShortcut(defaults: defaults).readLabel, "⌥⌘R")
        XCTAssertEqual(shortcuts.label, "⌥⌘N")
    }

    @MainActor
    func testMenuConflictsAndInactiveCallbacks() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shortcuts = GlobalShortcut(defaults: defaults) { _, _ in nil }
        shortcuts.registerRead { XCTFail("Failed registrations cannot start a reading") }
        shortcuts.handle(.read, isDown: true)
        let menu = try JSONDecoder().decode(KeyCombination.self, from: Data(
            #"{"key":12,"modifiers":256,"character":"Q"}"#.utf8))
        XCTAssertTrue(menu.conflictsWithMenu)
        shortcuts.save(menu, for: .read)
        XCTAssertTrue(shortcuts.warnings[.read]?.contains("menu") == true)
        XCTAssertEqual(shortcuts.readLabel, "⌥⌘R")
        XCTAssertFalse(ShortcutAction.read.preset.conflictsWithMenu)
    }
}
