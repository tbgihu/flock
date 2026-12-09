import AppKit

// Flock shows the live stats of your Macs in the menu bar. Launching it creates its status item and
// nothing else: no Dock icon (LSUIElement), no main window, no app menu. Everything else is built when first shown.
//
//   Flock                  the menu bar app
//   Flock --icon <dir>     writes the app icon as an .iconset (build.sh)
//   Flock --retire         unregisters the login item of this copy, which another copy replaces; prints `on` when it
//                          was on (SingleCopy, install.sh)
//   Flock --adopt          registers the login item of this copy, in place of the one retired
//   Flock --uninstall      removes the login item (uninstall.sh)

let arguments = CommandLine.arguments
if arguments.count > 2, arguments[1] == "--icon" {
    MainActor.assumeIsolated { Icon.write(to: URL(filePath: arguments[2])) }
    exit(0)
}
if arguments.count > 1, arguments[1] == "--retire" {
    Task { print(await SingleCopy.retire() ? "on" : "off"); exit(0) }
    dispatchMain()
}
if arguments.count > 1, arguments[1] == "--adopt" {
    exit(SingleCopy.adopt() ? 0 : 1)
}
if arguments.count > 1, arguments[1] == "--uninstall" {
    Task { @MainActor in
        guard LoginItem.service.status != .notRegistered else { exit(0) }
        do {
            try await LoginItem.service.unregister()
            print("  removed   the login item")
            exit(0)
        } catch {
            print("  failed    the login item: \(error.localizedDescription)")
            exit(1)
        }
    }
    dispatchMain()
}

// One kind at a time: a release opened where a build from source is installed asks first, and either quits the build
// from source or quits itself (SingleCopy.checkSwitch), so the two never run together.
MainActor.assumeIsolated { SingleCopy.checkSwitch() }

// One Flock at a time. Opening it again (Finder, Spotlight, `open -n`) shows the running one's panel instead.
if !Instance.claim() {
    Instance.handOff()
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.mainMenu = editMenu()
    withExtendedLifetime(delegate) { app.run() }
}

/// A menu-bar-only app shows no menus, but text fields still look for the standard edit commands in the main menu:
/// without it, ⌘A, ⌘C, ⌘V, ⌘X and ⌘Z do nothing in Settings and its sheets. Never shown.
@MainActor
private func editMenu() -> NSMenu {
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    edit.addItem(.separator())
    edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let item = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
    item.submenu = edit
    let main = NSMenu()
    main.addItem(NSMenuItem())                           // the application menu's place
    main.addItem(item)
    return main
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: Model!
    private var status: StatusBar!
    private var panel: PanelController!
    private var settings: SettingsController!
    private let updater = Updater()
    /// What the reminder was last weighed on (`remind`).
    private var remindedFor: [Bool] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard SingleCopy.resolve() else { return }       // another copy is installed, and this one is quitting
        if updater.installIfAutomatic() { return }       // a prepared update, installed before anything starts
        model = Model()
        status = StatusBar(model: model)
        panel = PanelController(model: model)
        settings = SettingsController(model: model, updater: updater)

        status.onClick = { [unowned self] window in
            // A click on the item the panel hangs from closes it; on another item, moves it there.
            let again = panel.isOpen && panel.anchor === window
            panel.close()
            if !again { panel.open(below: window) }
        }
        panel.itemWindows = { [unowned self] in status.windows }
        panel.onOpen = { [unowned self] window in
            status.setHighlighted(window)
            if panel.isOpen { remind() }
        }
        panel.onSettings = { [unowned self] in settings.show() }
        settings.onClose = { [unowned self] in
            updater.settingsClosed()
            NSApp.hide(nil)                              // give focus back to the app that had it
        }
        updater.onChange = { [unowned self] in
            settings.reload()
            remind()
        }
        model.onFlockTooOld = { [unowned self] in updater.flockTooOld() }
        model.onChange.append { [unowned self] in
            status.update()
            panel.reload()
            settings.reload()
            // Every sample changes the model: the reminder is weighed again only when what it depends on changed.
            let state = [model.serverKnown, model.server == .newer, model.server == .flockTooOld,
                         model.holdsToken && model.offersServerUpdate]
            if state != remindedFor { remind() }
        }
        panel.onReminder = { [unowned self] sections in
            Preferences.reminderSeen = Date()
            remind()
            settings.show(revealing: sections)
        }
        Instance.onHandOff = { [unowned self] in showPanel() }
        // A display added, removed or rearranged moves the menu bar: the panel would be left floating elsewhere.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.panel.close() }
        }

        model.start()
        // A copy running from the disk image or a temporary path neither opens at login nor updates in place.
        if SingleCopy.installed {
            if LoginItem.registerOnFirstLaunch(), LoginItem.needsApproval { settings.guideLoginItem() }
            updater.start()
        }
        remind()
    }

    /// Weighs the reminder of an update Flock couldn't make by itself (`Reminder`): this Flock out of date (updates
    /// set to Manually, or an install that didn't take), or on a Mac with a token, a server update it didn't make
    /// by itself (updates set to Manually, or one that failed).
    /// Shows it as the menu bar's dot and the panel's line, pointing at the Settings sections where each is made.
    /// Weighed at launch, after each update check, when the panel opens and when the server's state changes: no
    /// timer of its own. Until the server has answered, a Flock known to be behind stays so.
    private func remind() {
        remindedFor = [model.serverKnown, model.server == .newer, model.server == .flockTooOld,
                       model.holdsToken && model.offersServerUpdate]
        let behind = updater.ready || updater.newer || model.server == .newer || model.server == .flockTooOld
        if behind ? Preferences.flockOutdatedSince == nil : (Preferences.flockOutdatedSince != nil && model.serverKnown) {
            Preferences.flockOutdatedSince = behind ? Date() : nil
        }
        var sections: [String] = []
        if Reminder.due(waitingSince: Preferences.flockOutdatedSince, seen: Preferences.reminderSeen) {
            sections.append("General")
        }
        if model.holdsToken, model.offersServerUpdate,
           Reminder.due(waitingSince: Preferences.serverOutdatedSince, seen: Preferences.reminderSeen) {
            sections.append("Server")
        }
        panel.reminder = sections.isEmpty ? nil : sections
        status.reminder = !sections.isEmpty
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.save()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if panel != nil { showPanel() }                  // nil while quitting for another copy (SingleCopy)
        return false
    }

    /// Opening Flock again (Finder, Spotlight, a second launch) shows its panel: the way in when the status item is
    /// hidden behind the notch or by a full menu bar.
    private func showPanel() {
        if !panel.isOpen { panel.open(below: status.window) }
    }
}
