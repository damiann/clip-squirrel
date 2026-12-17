import AppKit
import Carbon
import Combine
import ServiceManagement

@MainActor
@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?

    private var store: ClipStore!
    private var statusItem: NSStatusItem!
    private var pickerPanel: KeyablePanel!
    private var pollTimer: Timer?
    private var lastPasteboardChangeCount = 0
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var previousApplication: NSRunningApplication?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        NSApp.setActivationPolicy(.accessory)
        do {
            store = try ClipStore()
        } catch {
            let alert = NSAlert()
            alert.messageText = "Clip Squirrel could not start"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .critical
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        configureStatusItem()
        configurePopover()
        installGlobalShortcut()
        beginClipboardMonitoring()
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = SquirrelIcon.makeImage()
        statusItem.button?.toolTip = "Clip Squirrel"
        statusItem.button?.setAccessibilityLabel("Clip Squirrel")
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePicker)
    }

    private func configurePopover() {
        pickerPanel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 445),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        pickerPanel.isFloatingPanel = true
        pickerPanel.level = .floating
        pickerPanel.hasShadow = true
        pickerPanel.backgroundColor = .windowBackgroundColor
        pickerPanel.hidesOnDeactivate = true
        pickerPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        pickerPanel.minSize = NSSize(width: 220, height: 445)
        pickerPanel.maxSize = NSSize(width: 220, height: 445)
        pickerPanel.setContentSize(NSSize(width: 220, height: 445))
        let controller = ClipboardPopoverController(store: store) { [weak self] in
            self?.closePickerAndRestoreFocus()
        }
        pickerPanel.onKeyDown = { [weak controller] event in
            controller?.handlePickerKey(event) ?? false
        }
        pickerPanel.contentViewController = controller
    }

    @objc func togglePicker() {
        guard let pickerPanel else { return }
        if pickerPanel.isVisible {
            closePickerAndRestoreFocus()
            return
        }

        let frontmost = NSWorkspace.shared.frontmostApplication
        previousApplication = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            ? nil
            : frontmost
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSRect(origin: .zero, size: NSScreen.main?.frame.size ?? .zero)
        let panelSize = pickerPanel.frame.size
        var x = pointer.x + 12
        var y = pointer.y - panelSize.height - 12
        if x + panelSize.width > visibleFrame.maxX {
            x = pointer.x - panelSize.width - 12
        }
        if y < visibleFrame.minY {
            y = pointer.y + 12
        }
        x = min(max(x, visibleFrame.minX), visibleFrame.maxX - panelSize.width)
        y = min(max(y, visibleFrame.minY), visibleFrame.maxY - panelSize.height)
        pickerPanel.setFrameOrigin(NSPoint(x: x, y: y))

        NSApp.activate(ignoringOtherApps: true)
        pickerPanel.makeKeyAndOrderFront(nil)
        if let controller = pickerPanel.contentViewController as? ClipboardPopoverController {
            controller.prepareForPresentation()
            controller.focusForPresentation()
        }
    }

    private func closePickerAndRestoreFocus() {
        pickerPanel.orderOut(nil)
        guard let previousApplication,
              previousApplication.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        self.previousApplication = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            previousApplication.activate(options: [])
        }
    }

    private func beginClipboardMonitoring() {
        lastPasteboardChangeCount = NSPasteboard.general.changeCount
        let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkClipboard() }
        }
        pollTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func checkClipboard() {
        let board = NSPasteboard.general
        guard board.changeCount != lastPasteboardChangeCount else { return }
        lastPasteboardChangeCount = board.changeCount
        store.captureCurrentClipboard()
    }

    private func installGlobalShortcut() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            clipboardHotKeyHandler,
            1,
            &eventType,
            nil,
            &eventHandler
        )
        guard installStatus == noErr else {
            NSLog("Could not install clipboard shortcut handler: %d", installStatus)
            return
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x434C4950), id: 1)
        let registerStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_V),
            UInt32(cmdKey | shiftKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKey
        )
        if registerStatus != noErr {
            NSLog("Could not register Command-Shift-V: %d", registerStatus)
        }
    }
}

@MainActor
private final class KeyablePanel: NSPanel {
    var onKeyDown: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKeyDown?(event) == true { return }
        super.sendEvent(event)
    }
}

private enum SquirrelIcon {
    static func makeImage() -> NSImage {
        guard let url = Bundle.main.url(forResource: "ClipSquirrel", withExtension: "png"),
              let image = NSImage(contentsOf: url) else {
            return NSImage(systemSymbolName: "hare", accessibilityDescription: "Clip Squirrel") ?? NSImage()
        }
        image.size = NSSize(width: 22, height: 22)
        image.isTemplate = true
        return image
    }
}

private func clipboardHotKeyHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    MainActor.assumeIsolated {
        AppDelegate.shared?.togglePicker()
    }
    return noErr
}

@MainActor
private enum LoginItemController {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

@MainActor
private final class ClipboardPopoverController: NSViewController, NSSearchFieldDelegate {
    private let store: ClipStore
    private let onClose: () -> Void
    private let contentStack = NSStackView()
    private let searchField = NSSearchField()
    private var rowStack: NSStackView?
    private var historyScrollView: NSScrollView?
    private var countLabel: NSTextField?
    private var clipsObserver: AnyCancellable?
    private var selectedClipID: UUID?
    private var showingSettings = false
    private var loginError: String?

    init(store: ClipStore, onClose: @escaping () -> Void) {
        self.store = store
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func focusForPresentation() {
        guard !showingSettings else { return }
        view.window?.makeFirstResponder(searchField)
    }

    func prepareForPresentation() {
        guard !showingSettings else { return }
        selectedClipID = visibleClips.first?.id
        updateRows()
        scrollHistoryToTop()
    }

    private func scrollHistoryToTop() {
        guard let historyScrollView,
              let documentView = historyScrollView.documentView else { return }
        view.layoutSubtreeIfNeeded()
        historyScrollView.layoutSubtreeIfNeeded()
        documentView.layoutSubtreeIfNeeded()
        let topY = documentView.isFlipped
            ? 0
            : max(0, documentView.bounds.height - historyScrollView.contentView.bounds.height)
        historyScrollView.contentView.scroll(to: NSPoint(x: 0, y: topY))
        historyScrollView.reflectScrolledClipView(historyScrollView.contentView)
    }

    func handlePickerKey(_ event: NSEvent) -> Bool {
        guard !showingSettings else { return false }
        switch event.keyCode {
        case UInt16(kVK_UpArrow):
            moveSelection(by: -1)
            return true
        case UInt16(kVK_DownArrow):
            moveSelection(by: 1)
            return true
        case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
            guard let id = selectedClipID,
                  let clip = visibleClips.first(where: { $0.id == id }) else { return true }
            copyAndClose(clip)
            return true
        default:
            return false
        }
    }

    private var visibleClips: [StoredClip] {
        let query = searchField.stringValue
        return store.clips.filter {
            query.isEmpty || $0.payload.preview.localizedCaseInsensitiveContains(query)
        }
    }

    private func moveSelection(by offset: Int) {
        let clips = visibleClips
        guard !clips.isEmpty else { return }
        let current = clips.firstIndex(where: { $0.id == selectedClipID }) ?? (offset > 0 ? -1 : clips.count)
        let next = min(max(current + offset, 0), clips.count - 1)
        selectedClipID = clips[next].id
        updateRows()
        rowStack?.layoutSubtreeIfNeeded()
        if let button = rowStack?.views.compactMap({ $0 as? NSButton }).first(where: {
            $0.identifier?.rawValue == selectedClipID?.uuidString
        }) {
            rowStack?.scrollToVisible(button.frame)
        }
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 445))
        contentStack.orientation = .vertical
        contentStack.alignment = .width
        contentStack.distribution = .fill
        contentStack.spacing = 6
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            contentStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            contentStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            contentStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8)
        ])
        view = root
        rebuild()
        clipsObserver = store.$clips
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.showingSettings else { return }
                self.updateRows()
                self.countLabel?.stringValue = "↑↓ Move  ↵ Paste  •  \(self.store.clips.count)/30"
            }
    }

    private func rebuild() {
        contentStack.setViews([], in: .top)
        let title = NSTextField(labelWithString: showingSettings ? "Settings" : "Clipboard History")
        title.font = .boldSystemFont(ofSize: 14)
        let spacer = NSView()
        let settingsButton = NSButton(
            title: showingSettings ? "History" : "Settings",
            target: self,
            action: #selector(toggleSettings)
        )
        settingsButton.bezelStyle = .inline
        let header = NSStackView(views: [title, spacer, settingsButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.distribution = .fill
        header.translatesAutoresizingMaskIntoConstraints = false
        header.heightAnchor.constraint(equalToConstant: 26).isActive = true
        contentStack.addArrangedSubview(header)

        if showingSettings {
            buildSettings()
        } else {
            buildHistory()
        }
    }

    private func buildHistory() {
        searchField.placeholderString = "Search clips"
        searchField.delegate = self
        contentStack.addArrangedSubview(searchField)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        // 10 compact rows fit at once; additional clips stay available by scrolling.
        scroll.heightAnchor.constraint(equalToConstant: 330).isActive = true

        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.distribution = .fill
        rows.spacing = 1
        rows.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = rows
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            rows.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            rows.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        ])
        contentStack.addArrangedSubview(scroll)
        historyScrollView = scroll
        rowStack = rows
        updateRows()

        let footer = NSTextField(labelWithString: "↑↓ Move  ↵ Paste  •  \(store.clips.count)/30")
        footer.font = .systemFont(ofSize: 10)
        footer.textColor = .secondaryLabelColor
        countLabel = footer
        contentStack.addArrangedSubview(footer)
    }

    private func buildSettings() {
        let login = NSButton(
            checkboxWithTitle: "Start at login",
            target: self,
            action: #selector(toggleLoginItem(_:))
        )
        login.state = LoginItemController.isEnabled ? .on : .off
        contentStack.addArrangedSubview(login)

        let clear = NSButton(
            title: "Clear clipboard history",
            target: self,
            action: #selector(clearHistory)
        )
        clear.bezelStyle = .rounded
        contentStack.addArrangedSubview(clear)

        let quit = NSButton(
            title: "Quit Clip Squirrel",
            target: self,
            action: #selector(quitApp)
        )
        quit.bezelStyle = .rounded
        contentStack.addArrangedSubview(quit)

        let privacy = NSTextField(wrappingLabelWithString:
            "Clip contents are encrypted on this Mac. The app does not send clipboard data over the network.")
        privacy.font = .systemFont(ofSize: 12)
        privacy.textColor = .secondaryLabelColor
        contentStack.addArrangedSubview(privacy)

        if let loginError {
            let errorLabel = NSTextField(wrappingLabelWithString: loginError)
            errorLabel.textColor = .systemRed
            contentStack.addArrangedSubview(errorLabel)
        }
        contentStack.addArrangedSubview(NSView())
    }

    private func updateRows() {
        guard let rowStack else { return }
        rowStack.setViews([], in: .top)
        let filtered = visibleClips
        if filtered.isEmpty {
            selectedClipID = nil
            let emptyText = store.clips.isEmpty
                ? "Copy text in any app to save it here."
                : "No matching clips."
            let empty = NSTextField(wrappingLabelWithString: emptyText)
            empty.textColor = .secondaryLabelColor
            rowStack.addArrangedSubview(empty)
            return
        }
        if !filtered.contains(where: { $0.id == selectedClipID }) {
            selectedClipID = filtered.first?.id
        }

        for clip in filtered {
            let timestamp = clip.createdAt.formatted(date: .abbreviated, time: .shortened)
            let button = NSButton(
                title: clip.payload.preview,
                target: self,
                action: #selector(selectClip(_:))
            )
            button.identifier = NSUserInterfaceItemIdentifier(clip.id.uuidString)
            button.bezelStyle = .rounded
            button.alignment = .left
            button.cell?.wraps = false
            button.cell?.lineBreakMode = .byTruncatingTail
            button.font = .systemFont(ofSize: 11)
            button.toolTip = "\(clip.payload.preview)\n\nCopied \(timestamp)"
            button.setButtonType(.pushOnPushOff)
            button.state = clip.id == selectedClipID ? .on : .off
            button.translatesAutoresizingMaskIntoConstraints = false
            rowStack.addArrangedSubview(button)
            NSLayoutConstraint.activate([
                button.heightAnchor.constraint(equalToConstant: 32),
                button.widthAnchor.constraint(equalTo: rowStack.widthAnchor)
            ])
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        updateRows()
    }

    @objc private func toggleSettings() {
        showingSettings.toggle()
        rebuild()
    }

    @objc private func toggleLoginItem(_ sender: NSButton) {
        do {
            try LoginItemController.setEnabled(sender.state == .on)
            loginError = nil
        } catch {
            loginError = error.localizedDescription
            rebuild()
        }
    }

    @objc private func clearHistory() {
        store.clearHistory()
        rebuild()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    @objc private func selectClip(_ sender: NSButton) {
        guard let rawID = sender.identifier?.rawValue, let id = UUID(uuidString: rawID),
              let clip = store.clips.first(where: { $0.id == id }) else { return }
        copyAndClose(clip)
    }

    private func copyAndClose(_ clip: StoredClip) {
        store.copyToClipboard(clip)
        onClose()
    }
}
