import AppKit

/// Flock's Settings window, opened from the panel's gear: what this Mac shares, your Macs and flocks, what the menu
/// bar shows, the server, and the app itself. One instance, released when closed.
@MainActor
final class SettingsController: NSObject, NSWindowDelegate {
    private let model: Model
    private let updater: Updater
    private var window: NSWindow?
    private var view: SettingsView?
    var onClose: (() -> Void)?

    init(model: Model, updater: Updater) {
        self.model = model
        self.updater = updater
    }

    /// Opens Settings with the guided sheet for the login item, which closes by itself once it is allowed.
    func guideLoginItem() {
        show()
        view?.guideLoginItem()
    }

    /// Shows Settings scrolled to `sections`, by their headings: the last of them in view, the ones before it above.
    func show(revealing sections: [String]) {
        show()
        view?.reveal(sections)
    }

    func show() {
        if window == nil {
            let view = SettingsView(model: model, updater: updater)
            view.onResize = { [weak self] in self?.fit() }
            view.onSetUp = { [weak self] in self?.setUp() }
            view.onInstallServerUpdate = { [weak self] in self?.installServerUpdate() }
            view.onUpdateNow = { [weak self] in self?.updater.updateNow() }
            view.onForgetToken = { [weak self] in self?.forgetToken() }
            view.onJoin = { [weak self] in self?.join() }
            view.onShowCode = { [weak self] in self?.showCode() }
            view.onDisconnect = { [weak self] in self?.disconnect() }
            view.onEditMac = { [weak self] id in self?.editMac(id) }
            view.onNewFlock = { [weak self] in self?.newFlock() }
            view.onDeleteFlock = { [weak self] id in self?.deleteFlock(id) }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: SettingsView.width, height: 400),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Flock Settings"
            window.isReleasedWhenClosed = false
            window.delegate = self
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.documentView = view
            view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
                view.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            ])
            window.contentView = scroll
            window.tabbingMode = .disallowed
            window.collectionBehavior = [.fullScreenNone, .moveToActiveSpace]
            self.window = window
            self.view = view
            view.reload()
            fit()
            window.center()
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(nil)                   // nothing is being edited until a field is clicked
    }

    func reload() { view?.reload() }

    // MARK: The server

    /// Your first Mac sets up your server on your Cloudflare account with an API token, pasted in a sheet, and
    /// connects to it, making the secret the others join with.
    private func setUp() {
        guard let window else { return }
        let alert = tokenAlert("Set Up Server", """
            1. Log in or sign up to Cloudflare in your browser.
            2. Click Create a Token on Cloudflare.
            3. On the Cloudflare page that opens, click Continue to summary, then Create Token, and copy the token.
            4. Paste it here and click Set Up.
            """)
        alert.addButton(withTitle: "Set Up")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .alertFirstButtonReturn, let token = Self.token(in: alert) else { return }
                self?.setUp(token: token, startOver: false)
            }
        }
    }

    /// Sets up the server with `token`. On an account that has one already, asks first whether to start it over.
    private func setUp(token: String, startOver: Bool) {
        working("Setting up your server…", failure: "Set Up Server") { [weak self, model] in
            do { try await model.setUpServer(token: token, startOver: startOver) } catch ServerInstaller.Failure.taken {
                self?.confirm("Start your server over?", "Your Cloudflare account already has a Worker named flock, most likely a Flock server. Starting over replaces it, deletes everything it keeps and serves only this Mac and the Macs that join it. Any Mac still connected to it is turned away.",
                              button: "Start Over", destructive: true) { self?.setUp(token: token, startOver: true) }
            }
        }
    }

    @objc private func openTokenPage() { NSWorkspace.shared.open(Cloudflare.tokenPage) }

    /// Installs the server update with the token this Mac keeps, or one pasted in a sheet.
    private func installServerUpdate() {
        guard !model.holdsToken else { return installServerUpdate(token: nil) }
        guard let window else { return }
        let alert = tokenAlert("Install Server Update", "Paste an API token for the Cloudflare account your server is on. Create a Token on Cloudflare makes one with the one permission Flock needs, Workers Scripts Edit. This Mac keeps it, and from then on updates your server when an update is available.")
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .alertFirstButtonReturn, let token = Self.token(in: alert) else { return }
                self?.installServerUpdate(token: token)
            }
        }
    }

    private func installServerUpdate(token: String?) {
        working("Installing the server update…", failure: "Install Server Update") { [model] in
            try await model.installServerUpdate(token: token)
        }
    }

    /// An alert that asks for an API token, with the button that makes one on Cloudflare.
    private func tokenAlert(_ title: String, _ text: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        let create = NSButton(title: "Create a Token on Cloudflare…", target: self, action: #selector(openTokenPage))
        create.controlSize = .small
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 22))
        field.placeholderString = "API token"
        let stack = NSStackView(views: [create, field])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.frame.size = NSSize(width: 300, height: stack.fittingSize.height)
        alert.accessoryView = stack
        alert.window.initialFirstResponder = field
        return alert
    }

    /// The token pasted into a `tokenAlert`, nil if none.
    private static func token(in alert: NSAlert) -> String? {
        let field = alert.accessoryView?.subviews.compactMap { $0 as? NSSecureTextField }.first
        let token = field?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return token.isEmpty ? nil : token
    }

    private func forgetToken() {
        confirm("Forget the API token?", "This Mac then no longer updates your server. Your server stays as it is. When it needs an update and no Mac keeps a token, any of your Macs offers Install Server Update, which asks for one.",
                button: "Forget", destructive: true) { [weak self] in
            do { try self?.model.forgetToken() } catch { self?.present("Forget Token", error.localizedDescription) }
        }
    }

    /// A sheet that says `title` while `work` runs, then closes, or says what went wrong.
    private func working(_ title: String, failure: String, _ work: @escaping @MainActor () async throws -> Void) {
        guard let window else { return }
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 80), styleMask: [.titled], backing: .buffered,
                             defer: false)
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        let label = NSTextField(labelWithString: title)
        let stack = NSStackView(views: [spinner, label])
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        sheet.contentView = stack
        window.beginSheet(sheet)
        Task { @MainActor [weak self] in
            var problem: String?
            do { try await work() } catch { problem = error.localizedDescription }
            window.endSheet(sheet)
            if let problem { self?.present(failure, problem) }
        }
    }

    private func join() {
        ask("Join", "On a Mac that is connected, choose Show Join Code in Flock Settings, then paste its code here.",
            placeholder: "flock2.…", button: "Join") { [weak self] text in
            guard let key = JoinKey(code: text) else { return "That isn’t a join code." }
            return self?.join(key)
        }
    }

    /// Shows the join code, to copy to another Mac.
    private func showCode() {
        guard let window, let code = model.key?.code else { return }
        let alert = NSAlert()
        alert.messageText = "Join Code"
        alert.informativeText = "To add another Mac, choose Join in its Flock Settings and paste this code. The code holds your server’s address and the key that encrypts your Macs’ stats, names and flocks: anyone who has it can see and change them."
        let field = NSTextField(wrappingLabelWithString: code)
        field.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        field.isSelectable = true
        field.preferredMaxLayoutWidth = 300
        field.frame.size = NSSize(width: 300, height: field.fittingSize.height)
        alert.accessoryView = field
        alert.addButton(withTitle: "Copy")
        alert.addButton(withTitle: "Done")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(code, forType: .string)
        }
    }

    /// Disconnect. A Mac that keeps the API token hands it to another of your Macs, so your server's updates go on:
    /// the one connected now, unless you pick another, or none.
    private func disconnect() {
        let text = "This Mac stops sharing with your other Macs and seeing them. To connect it again, join with a join code from one of them."
        let heirs = model.holdsToken ? model.heirs : []
        guard let window, !heirs.isEmpty else {
            let forgets = model.holdsToken ? "\n\nThis Mac forgets its API token: no other Mac can take it." : ""
            return confirm("Disconnect from your server?", text + forgets, button: "Disconnect", destructive: true) { [weak self] in
                self?.working("Disconnecting…", failure: "Disconnect") { [model = self?.model] in
                    try await model?.disconnect(handingTo: nil)
                }
            }
        }
        let alert = NSAlert()
        alert.messageText = "Disconnect from your server?"
        alert.informativeText = text + "\n\nThis Mac updates your server when an update is available. Hand its API token to another Mac, so that Mac does from now on. It is sealed so only that Mac can open it."
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        let online = Set(model.link.online)
        picker.addItems(withTitles: heirs.map { model.name($0) + (online.contains($0) ? "" : " (not connected)") })
        picker.menu?.addItem(.separator())
        picker.addItem(withTitle: "No Mac: forget the token")
        let row = NSStackView(views: [NSTextField(labelWithString: "Hand it to:"), picker])
        row.frame.size = row.fittingSize
        alert.accessoryView = row
        alert.addButton(withTitle: "Disconnect").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .alertFirstButtonReturn, let self else { return }
                let heir = heirs.indices.contains(picker.indexOfSelectedItem) ? heirs[picker.indexOfSelectedItem] : nil
                self.working(heir.map { "Handing the token to \(self.model.name($0))…" } ?? "Disconnecting…",
                             failure: "Disconnect") { [model = self.model] in
                    try await model.disconnect(handingTo: heir)
                }
            }
        }
    }

    /// Name, Short Name and Color of a Mac, in a sheet; for another Mac, Forget too.
    private func editMac(_ id: UUID) {
        guard let window else { return }
        let editor = MacEditor(model.directory.macs[id] ?? MacInfo(name: model.name(id), tag: model.badge(id).tag))
        let alert = NSAlert()
        alert.messageText = model.name(id)
        alert.informativeText = "Changes show on all your Macs."
        alert.accessoryView = editor
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if id != model.me { alert.addButton(withTitle: "Forget…").hasDestructiveAction = true }
        alert.window.initialFirstResponder = editor.first
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch response {
                case .alertFirstButtonReturn:
                    let edited = editor.edited
                    if edited != self.model.directory.macs[id] { self.model.edit(.mac(id, edited)) }
                case .alertThirdButtonReturn: self.forget(id)
                default: break
                }
            }
        }
    }

    private func forget(_ id: UUID) {
        confirm("Forget \(model.name(id))?", "It leaves every flock, on every Mac. It comes back when it next connects.",
                button: "Forget", destructive: false) { [weak self] in self?.model.forget(id) }
    }

    private func newFlock() {
        ask("New Flock", "A name for the flock.", placeholder: "Compute", button: "Create") { [weak self] text in
            guard let name = Names.clean(text) else { return "A flock needs a name." }
            self?.model.edit(.newFlock(UUID(), name: name))
            return nil
        }
    }

    private func deleteFlock(_ id: UUID) {
        guard let flock = model.directory.flocks[id] else { return }
        confirm("Delete \(flock.name)?", "Its Macs stay. The flock is deleted on every Mac.", button: "Delete",
                destructive: true) { [weak self] in self?.model.edit(.deleteFlock(id)) }
    }

    /// Joins `key` (leaves for nil): nil when done, else what went wrong.
    private func join(_ key: JoinKey?) -> String? {
        do { try model.join(key) } catch { return "Flock couldn’t save the join code: \(error.localizedDescription)" }
        return nil
    }

    // MARK: Sheets

    /// A sheet with one text field. `done` gets the text, and returns nil to close the sheet or a reason to show
    /// beneath the field, leaving it open.
    private func ask(_ title: String, _ text: String, placeholder: String, button: String,
                     done: @escaping @MainActor (String) -> String?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 22))
        field.placeholderString = placeholder
        field.lineBreakMode = .byTruncatingMiddle
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .alertFirstButtonReturn else { return }
                if let problem = done(field.stringValue) { self?.present(title, problem) }
            }
        }
    }

    private func confirm(_ title: String, _ text: String, button: String, destructive: Bool,
                         done: @escaping @MainActor () -> Void) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: button).hasDestructiveAction = destructive
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { if response == .alertFirstButtonReturn { done() } }
        }
    }

    private func present(_ title: String, _ text: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.beginSheetModal(for: window)
    }

    // MARK: The window

    /// Sizes the window to its content, keeping the top edge in place, but never taller than its screen: the rest
    /// scrolls.
    private func fit() {
        guard let window, let view else { return }
        view.layoutSubtreeIfNeeded()
        let height = ceil(view.fittingSize.height)
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame
        let available = screen.map { $0.height - window.frameRect(forContentRect: .zero).height } ?? height
        let size = NSScrollView.frameSize(
            forContentSize: NSSize(width: SettingsView.width, height: min(height, available)), horizontalScrollerClass: nil,
            verticalScrollerClass: height > available ? NSScroller.self : nil, borderType: .noBorder, controlSize: .regular,
            scrollerStyle: NSScroller.preferredScrollerStyle)
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        if let screen, frame.minY < screen.minY { frame.origin.y = screen.minY }
        if window.frame.size != frame.size { window.setFrame(frame, display: true) }
    }

    func windowDidChangeScreen(_ notification: Notification) { fit() }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        window?.delegate = nil
        window = nil
        view = nil
        onClose?()
    }
}

/// The settings content, in grouped sections. Macs and Flocks are there once this Mac has joined, and can be
/// changed while it is connected.
@MainActor
final class SettingsView: NSView {
    static let width: CGFloat = 480

    var onResize: (() -> Void)?
    var onSetUp: (() -> Void)?
    var onInstallServerUpdate: (() -> Void)?
    var onUpdateNow: (() -> Void)?
    var onForgetToken: (() -> Void)?
    var onJoin: (() -> Void)?
    var onShowCode: (() -> Void)?
    var onDisconnect: (() -> Void)?
    var onEditMac: ((UUID) -> Void)?
    var onNewFlock: (() -> Void)?
    var onDeleteFlock: ((UUID) -> Void)?

    private let model: Model
    private let updater: Updater
    // This Mac
    private let sharing = NSSwitch()
    private let separate = NSSwitch()
    private var shareBoxes: [Metric: NSButton] = [:]
    // Macs
    /// Each section's heading and group, by its title.
    private var headers: [String: [NSView]] = [:]
    private var macsSection: [NSView] = []
    private let macList = ReorderList<MacRow>(rowHeight: MacRow.height, label: "Macs")
    // Flocks
    private var flocksSection: [NSView] = []
    private let flockList = ReorderList<FlockRow>(rowHeight: FlockRow.height, label: "Flocks")
    private let newFlock = NSButton(title: "New Flock…", target: nil, action: nil)
    private let refusal = SettingsView.note("")
    // Menu bar
    private let deviceList = SettingsView.list()
    private var deviceRows: [UUID: DeviceRow] = [:]
    /// The Macs the Menu Bar rows were built for: they are rebuilt only when these change.
    private var deviceOrder: [UUID] = []
    // Server
    private let address = NSTextField(labelWithString: "")
    private var addressRow = NSView()
    private let serverStatus = SettingsView.note("")
    private let outdated = SettingsView.note("")
    private let updateServer = NSButton(title: "Install Server Update", target: nil, action: nil)
    private let forgetToken = NSButton(title: "Forget Token…", target: nil, action: nil)
    private let setUp = NSButton(title: "Set Up Server…", target: nil, action: nil)
    private let showCode = NSButton(title: "Show Join Code…", target: nil, action: nil)
    private let disconnect = NSButton(title: "Disconnect…", target: nil, action: nil)
    private let join = NSButton(title: "Join…", target: nil, action: nil)
    // General
    private let login = NSSwitch()
    private let loginNote = SettingsView.note("Waiting for your approval in System Settings: Flock doesn’t open at login until you allow it.")
    private let loginSettings = NSButton(title: "Allow in System Settings…", target: nil, action: nil)
    private let version = NSTextField(labelWithString: "")
    private let mode = NSPopUpButton()
    private let modeNote = SettingsView.note("Built without a git clone, so there’s nothing to update from.")
    private let updateStatus = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private let install = NSButton(title: "Download and Install", target: nil, action: nil)
    private let check = NSButton(title: "Check for Updates", target: nil, action: nil)
    private let repair = NSTextField(wrappingLabelWithString: "")

    init(model: Model, updater: Updater) {
        self.model = model
        self.updater = updater
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 400))
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// A click anywhere but a control ends editing, as in System Settings.
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(nil) }

    private func build() {
        makeLists()
        // Menu Bar
        separate.target = self
        separate.action = #selector(separateChanged)
        separate.setAccessibilityLabel("Separate menu bar items")
        let menuBar = Group(rows: [
            deviceList, Self.row("Separate menu bar items", separate),
        ])

        // This Mac
        sharing.target = self
        sharing.action = #selector(sharingChanged)
        sharing.setAccessibilityLabel("Share this Mac’s stats")
        var boxes: [NSView] = []
        for metric in Metric.allCases {
            let box = NSButton(checkboxWithTitle: metric.title, target: self, action: #selector(sharedChanged))
            box.tag = Metric.allCases.firstIndex(of: metric)!
            shareBoxes[metric] = box
            boxes.append(box)
        }
        let shareRow = NSStackView(views: boxes)
        shareRow.spacing = 16
        let thisMac = Group(rows: [Self.row("Share this Mac’s stats", sharing), shareRow])

        // Flocks
        newFlock.target = self
        newFlock.action = #selector(newFlockClicked)
        refusal.textColor = .statusWarning
        let flockButtons = NSStackView(views: [refusal, Self.spacer(), newFlock])
        flockButtons.alignment = .centerY

        // Server
        for (button, action) in [(showCode, #selector(showCodeClicked)), (updateServer, #selector(updateServerClicked)),
                                 (forgetToken, #selector(forgetTokenClicked)), (disconnect, #selector(disconnectClicked)),
                                 (setUp, #selector(setUpClicked)),
                                 (join, #selector(joinClicked))] {
            button.target = self
            button.action = action
        }
        address.textColor = .secondaryLabelColor
        address.isSelectable = true
        address.lineBreakMode = .byTruncatingMiddle
        address.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addressRow = Self.row("Server address", address)
        let serverButtons = NSStackView(views: [forgetToken, Self.spacer(), showCode, disconnect, setUp, join])
        serverButtons.alignment = .centerY
        updateServer.controlSize = .small
        let outdatedRow = NSStackView(views: [outdated, Self.spacer(), updateServer])
        outdatedRow.alignment = .firstBaseline

        // General
        login.target = self
        login.action = #selector(loginChanged)
        login.setAccessibilityLabel("Open at login")
        loginNote.textColor = .statusWarning
        loginSettings.target = self
        loginSettings.action = #selector(openLoginItems)
        loginSettings.controlSize = .small
        mode.addItems(withTitles: UpdateMode.allCases.map(\.title))
        mode.target = self
        mode.action = #selector(modeChanged)
        mode.setAccessibilityLabel("Updates")
        updateStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        progress.style = .bar
        progress.isIndeterminate = true
        progress.controlSize = .small
        check.target = self
        check.action = #selector(checkNow)
        install.target = self
        install.action = #selector(installUpdate)
        install.keyEquivalent = "\r"
        version.textColor = .secondaryLabelColor
        version.isSelectable = true
        repair.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        repair.isSelectable = true
        let activity = Self.stack([updateStatus, progress, repair])
        progress.widthAnchor.constraint(equalTo: activity.widthAnchor).isActive = true
        let buttons = NSStackView(views: [Self.spacer(), install, check])
        buttons.alignment = .centerY
        let approval = NSStackView(views: [loginNote, loginSettings])
        approval.alignment = .firstBaseline
        let general = Group(rows: [Self.row("Open at login", login), approval, Self.row("Version", version),
                                   Self.row("Updates", mode), modeNote, activity, buttons])

        let quit = NSButton(title: "Quit Flock", target: NSApp, action: #selector(NSApplication.terminate(_:)))
        let footer = NSStackView(views: [Self.spacer(), quit])

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let sections: [(String?, NSView)] = [
            ("This Mac", thisMac), ("Macs", Group(rows: [macList])), ("Flocks", Group(rows: [flockList, flockButtons])),
            ("Menu Bar", menuBar), ("Server", Group(rows: [addressRow, serverStatus, outdatedRow, serverButtons])),
            ("General", general), (nil, footer),
        ]
        for (title, view) in sections {
            var views = [view]
            if let title {
                let header = NSTextField(labelWithString: title)
                header.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
                stack.addArrangedSubview(header)
                stack.setCustomSpacing(6, after: header)
                views.insert(header, at: 0)
            }
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
            stack.setCustomSpacing(20, after: view)
            if let title { headers[title] = views }
            if title == "Macs" { macsSection = views }
            if title == "Flocks" { flocksSection = views }
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// Scrolls `sections`, by their titles, into view together, as far as they fit.
    func reveal(_ sections: [String]) {
        layoutSubtreeIfNeeded()
        let frames = sections.flatMap { headers[$0] ?? [] }.map { $0.convert($0.bounds, to: self) }
        guard let first = frames.first else { return }
        scrollToVisible(frames.dropFirst().reduce(first) { $0.union($1) })
    }

    /// Brings every control up to date; resizes the window when a row appeared or disappeared.
    func reload() {
        let shown = { [self] in
            [loginNote.superview?.isHidden ?? true, install.isHidden, repair.isHidden, updateStatus.superview?.isHidden ?? true,
             showCode.isHidden, serverStatus.isHidden, outdated.isHidden, macsSection.first?.isHidden ?? true, refusal.isHidden]
        }
        let before = shown()
        sharing.state = model.sharing ? .on : .off
        separate.state = model.separateItems ? .on : .off
        for (metric, box) in shareBoxes {
            box.state = model.shared.contains(metric) ? .on : .off
            box.isEnabled = model.sharing && model.available.contains(metric)
        }
        let rebuilt = showMacs()
        showServer()
        login.state = LoginItem.enabled || LoginItem.needsApproval ? .on : .off
        loginNote.superview?.isHidden = !LoginItem.needsApproval
        showUpdates()
        if rebuilt || before != shown() { onResize?() }
    }

    /// The Macs, Flocks and Menu Bar sections: a row per Mac and per flock, in this Mac's order. Returns whether rows
    /// were added or removed.
    private func showMacs() -> Bool {
        let now = Date()
        let model = model
        let macs = model.macs, flocks = model.flocks
        var resized = macList.show(macs)
        resized = flockList.show(flocks) || resized
        if macs != deviceOrder {
            deviceList.arrangedSubviews.forEach { $0.removeFromSuperview() }
            deviceRows = [:]
            for id in macs {
                let device = DeviceRow()
                device.onChoose = { [weak self] metric, on in self?.model.choose(metric, for: id, on) }
                deviceRows[id] = device
                Self.add(device, to: deviceList)
            }
            deviceOrder = macs
            resized = true
        }
        let joined = model.key != nil, editable = model.link.isConnected
        (macsSection + flocksSection).forEach { $0.isHidden = !joined }
        flockList.isHidden = flocks.isEmpty
        newFlock.isEnabled = editable
        refusal.stringValue = model.refusal ?? ""
        refusal.isHidden = model.refusal == nil
        let labels = macs.map { (id: $0, name: model.name($0), badge: model.badge($0)) }
        let totals = model.menuBarFlocks.filter(\.totals)
        for (id, name, badge) in labels {
            let device = model.roster.devices[id]
            let online = model.link.online.contains(id)
            macList.rows[id]?.show(name: name, badge: badge, editable: editable)
            let note = id == model.me ? "This Mac"
                : device.map { $0.shares.isEmpty ? "Not sharing" : $0.isLive(at: now) ? "" : Format.age(now.timeIntervalSince($0.received)) }
                ?? (online ? "" : "Offline")
            let flock = totals.first { $0.members.contains(id) }.flatMap { model.directory.flocks[$0.id]?.name }
            deviceRows[id]?.show(name: name, badge: badge, note: note,
                                 available: id == model.me ? model.available : device?.shares ?? Set(Metric.allCases),
                                 chosen: model.roster.chosen[id] ?? [], totals: flock)
        }
        for id in flocks {
            guard let flock = model.directory.flocks[id] else { continue }
            flockList.rows[id]?.show(flock, tint: model.directory.tint(ofFlock: id), totals: model.roster.totals.contains(id),
                                     macs: labels, editable: editable)
        }
        return resized
    }

    private func makeLists() {
        macList.make = { [weak self] id in
            let row = MacRow(mine: id == self?.model.me)
            row.onEdit = { [weak self] in self?.onEditMac?(id) }
            return row
        }
        macList.onReorder = { [weak self] ids in self?.model.reorder(macs: ids) }
        flockList.make = { [weak self] id in
            let row = FlockRow()
            row.onRename = { [weak self] name in self?.model.edit(.renameFlock(id, name)) }
            row.onColor = { [weak self] tint in self?.model.edit(.colorFlock(id, tint)) }
            row.onTotals = { [weak self] on in self?.model.showTotals(of: id, on) }
            row.onMember = { [weak self] mac, on in self?.model.edit(.member(mac, flock: id, on)) }
            row.onDelete = { [weak self] in self?.onDeleteFlock?(id) }
            return row
        }
        flockList.onReorder = { [weak self] ids in self?.model.reorder(flocks: ids) }
    }

    /// Joined: the server's address, what is wrong with the connection if anything, which Macs can keep the server
    /// up to date (this one, with a token, or others) or, when it needs a hand, the button for it (Install Server Update, asking for a token where this
    /// Mac keeps none, or Update Now when the server has left this Flock behind), Show Join Code and Disconnect.
    /// Not joined: Set Up Server and Join. Forget Token where this Mac keeps one.
    private func showServer() {
        let joined = model.key != nil
        address.stringValue = model.key?.address ?? "Not connected"
        for view in [showCode, disconnect] { view.isHidden = !joined }
        let tooOld = joined && model.server == .flockTooOld, offers = joined && model.offersServerUpdate
        let text = tooOld ? "Your server is newer than this Flock. Update Flock to continue."
            : offers ? (model.server == .updateRequired ? "Server update required." : "Server update available.")
                + (model.serverUpdateFailure.map { " " + $0 } ?? "")
            : joined && model.holdsToken ? "This Mac can update the server to the latest version."
            : joined && !model.keepers.isEmpty ? ListFormatter.localizedString(byJoining: model.keepers.map(model.name)) + " can update the server to the latest version."
            : nil
        outdated.superview?.isHidden = text == nil
        outdated.isHidden = text == nil
        outdated.stringValue = text ?? ""
        outdated.textColor = tooOld || (offers && model.server == .updateRequired) ? .statusCritical : .secondaryLabelColor
        updateServer.isHidden = !tooOld && !offers
        updateServer.title = tooOld ? "Update Now" : model.holdsToken ? "Install Server Update" : "Install Server Update…"
        forgetToken.isHidden = !joined || !model.holdsToken
        for view in [setUp, join] { view.isHidden = joined }
        let status = joined ? PanelContent.status(model.link, now: Date()) : nil
        serverStatus.stringValue = status ?? ""
        serverStatus.isHidden = status == nil
    }

    private func showUpdates() {
        let commit = Updater.commit.map { " (\($0))" } ?? ""
        version.stringValue = "\(Paths.version) build \(Paths.build)\(commit)"
        mode.selectItem(at: UpdateMode.allCases.firstIndex(of: Updater.mode) ?? 0)
        mode.isEnabled = updater.supported
        let installed = InstallChannel.summary(SingleCopy.channel, clone: Updater.source)
        modeNote.stringValue = "\(installed). " + (updater.origin?.summary().appending(".")
            ?? "Built without a git clone, so there’s nothing to update from.")
        let state = updater.state, activity = updater.activity
        check.isEnabled = updater.supported && !activity.busy
        activity.busy ? progress.startAnimation(nil) : progress.stopAnimation(nil)
        progress.isHidden = !activity.busy
        updateStatus.stringValue = activity.status(state, diverged: updater.diverged, unsigned: updater.unsigned)
        let diverged = !activity.busy && updateStatus.stringValue == UpdateActivity.divergedStatus
        repair.stringValue = "In \(Updater.source ?? "the clone"), run:\n\(UpdateActivity.repair)"
        repair.isHidden = !diverged
        updateStatus.superview?.isHidden = updateStatus.stringValue.isEmpty
        install.isHidden = state == .none || activity.busy
        if state != .none { install.title = state.title }
    }

    // MARK: Actions

    @objc private func sharingChanged() { model.sharing = sharing.state == .on }
    @objc private func separateChanged() { model.separateItems = separate.state == .on }

    @objc private func sharedChanged(_ box: NSButton) {
        let metric = Metric.allCases[box.tag]
        var shared = model.shared
        if box.state == .on { shared.insert(metric) } else { shared.remove(metric) }
        model.shared = shared
    }

    @objc private func newFlockClicked() { onNewFlock?() }

    @objc private func showCodeClicked() { onShowCode?() }
    @objc private func updateServerClicked() {
        model.server == .flockTooOld ? onUpdateNow?() : onInstallServerUpdate?()
    }
    @objc private func forgetTokenClicked() { onForgetToken?() }
    @objc private func setUpClicked() { onSetUp?() }
    @objc private func disconnectClicked() { onDisconnect?() }
    @objc private func joinClicked() { onJoin?() }

    @objc private func loginChanged() {
        LoginItem.set(login.state == .on)
        reload()
        if login.state == .on { guideLoginItem() }
    }

    /// The guided sheet for a login item macOS holds for approval; closes by itself once it is allowed.
    func guideLoginItem() {
        guard let window, LoginItem.needsApproval else { return }
        ApprovalSheet.show(.loginItem, over: window, granted: { LoginItem.enabled }) { [weak self] _ in
            self?.reload()
        }
    }

    @objc private func modeChanged() {
        updater.modeChanged(UpdateMode.allCases[max(mode.indexOfSelectedItem, 0)])
        model.serverChanged()
    }

    @objc private func checkNow() { updater.checkNow() }
    @objc private func openLoginItems() { guideLoginItem() }

    @objc private func installUpdate() {
        install.isEnabled = false
        install.title = "Installing…"
        updater.restartToUpdate()
    }

    // MARK: Building blocks

    static func row(_ title: String, _ control: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        let row = NSStackView(views: [label, spacer(), control])
        row.alignment = .centerY
        return row
    }

    static func note(_ text: String) -> NSTextField {
        let note = NSTextField(wrappingLabelWithString: text)
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return note
    }

    static func stack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        for view in views where view is NSTextField { view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        return stack
    }

    static func spacer() -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        return spacer
    }

    /// A vertical list of rows, each as wide as the list.
    private static func list() -> NSStackView {
        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 10
        return list
    }

    private static func add(_ row: NSView, to list: NSStackView) {
        list.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
    }
}

/// A rounded, filled group of rows, like System Settings' forms.
@MainActor
final class Group: NSView {
    private let stack = NSStackView()

    init(rows: [NSView]) {
        super.init(frame: .zero)
        wantsLayer = true
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        for row in rows {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
        layer?.borderWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1 : 0
        layer?.borderColor = NSColor.separatorColor.cgColor
    }
}
