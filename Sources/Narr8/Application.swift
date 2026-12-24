import AppKit
import SwiftUI

@main
enum Narr8Application {
    @MainActor static func main() {
        // Launch through Launch Services to check this bundle's own grants.
        if CommandLine.arguments.dropFirst().first == "--check-permissions" {
            let permissions = MacPermissions.current()
            for kind in MacPermissions.Kind.allCases {
                print("\(kind.name) = \(permissions.allows(kind))")
            }
            return
        }
        let app = NSApplication.shared
        let delegate = ApplicationDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private lazy var model = ReaderModel()
    private lazy var panel = PlayerPanel(model: model)
    private var window: NSWindow!
    private var status: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = model.settings.theme.appearance
        NSApp.mainMenu = applicationMenu()
        model.showMain = { [weak self] in self?.showWindow() }
        model.setOverlay = { [weak self] visible in self?.panel.show(visible) }
        model.shortcut.register { [weak self] in self?.togglePlayer() }
        model.shortcut.registerRead { [weak self] in self?.read() }

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 745),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Narr8"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(Color.warm)
        window.contentView = NSHostingView(rootView: MainView(model: model))
        window.minSize = NSSize(width: 890, height: 580)
        window.center()
        window.setFrameAutosaveName("Narr8Dashboard")
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = Narr8Logo.menuBarIcon()
        status.menu = NSMenu()
        status.menu?.delegate = self
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didActivate), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        showWindow()
    }

    @objc func didActivate(_ notice: Notification) {
        model.applicationChanged((notice.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
        ReadingFiles.cleanUpOnQuit()
        model.account.cancelSignIn()
        model.chatGPTVoice.cancel()
    }

    @objc func showWindow() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    @objc func settings() { model.open(.settings) }
    @objc func read() { model.readScreen() }
    @objc func togglePlayer() { panel.show(!model.overlayVisible) }
    // A menu can stay open while rendering completes or playback ends.
    // Don't let a stale Pause action replay or initiate a fresh screen read.
    @objc func pause() { if model.state == .playing { model.togglePlayback() } }
    @objc func resume() { if model.state == .paused { model.togglePlayback() } }
    @objc func replay() { if model.state == .finished { model.togglePlayback() } }
    @objc func stop() { model.stop() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(title: "Open Narr8", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(title: model.settings.readingMode.buttonTitle + "   " + model.shortcut.readLabel, action: #selector(read), keyEquivalent: "").target = self
        menu.addItem(title: (model.overlayVisible ? "Hide" : "Show") + " player   " + model.shortcut.label,
                     action: #selector(togglePlayer), keyEquivalent: "").target = self
        switch model.state {
        case .playing: menu.addItem(title: "Pause", action: #selector(pause), keyEquivalent: "").target = self
        case .paused: menu.addItem(title: "Resume", action: #selector(resume), keyEquivalent: "").target = self
        case .finished: menu.addItem(title: "Replay", action: #selector(replay), keyEquivalent: "").target = self
        default: break
        }
        if model.state != .idle {
            let label = model.state == .loading ? "Cancel rendering" : model.state.busy ? "Cancel reading" : "Stop and clear"
            menu.addItem(title: label, action: #selector(stop), keyEquivalent: "").target = self
        }
        guard menu === status?.menu else { return }
        menu.addItem(.separator())
        menu.addItem(title: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        menu.addItem(title: "Quit Narr8", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
    }

    private func applicationMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        let app = submenu("Narr8")
        app.addItem(title: "About Narr8", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(title: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(title: "Hide Narr8", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(title: "Quit Narr8", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = submenu("File")
        file.addItem(title: "Open Narr8", action: #selector(showWindow), keyEquivalent: "0").target = self
        file.addItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = submenu("Edit")
        edit.addItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let player = submenu("Playback")
        player.delegate = self
        return main
    }
}

private extension NSMenu {
    @discardableResult
    func addItem(title: String, action: Selector, keyEquivalent: String) -> NSMenuItem {
        addItem(withTitle: title, action: action, keyEquivalent: keyEquivalent)
    }
}
