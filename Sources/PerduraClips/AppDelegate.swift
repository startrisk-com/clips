import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate,
    NSDraggingDestination, UNUserNotificationCenterDelegate {
    let model = AppModel()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var timer: Timer?
    private var hotKey: HotKey?
    private var keyMonitor: Any?
    private let promiseQueue: OperationQueue = {
        let q = OperationQueue()
        q.qualityOfService = .userInitiated
        return q
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: "Perdura Clips")
            img?.isTemplate = true
            button.image = img
            button.imagePosition = .imageLeft
            button.toolTip = "Perdura Clips"
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            // Drops onto the menu bar icon: the button's window forwards
            // dragging-destination calls to its delegate.
            button.window?.registerForDraggedTypes(
                [.fileURL, .URL, .string, .png, .tiff]
                    + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
            button.window?.delegate = self
        }

        popover.delegate = self
        popover.behavior = .transient
        popover.animates = false
        popover.contentSize = NSSize(width: 380, height: 560)
        popover.contentViewController = NSHostingController(rootView: ContentView(model: model))

        model.onUnreadChange = { [weak self] n in
            self?.statusItem.button?.title = n > 0 ? " \(n)" : ""
            self?.statusItem.button?.toolTip = n > 0 ? "Perdura Clips: \(n) new" : "Perdura Clips"
        }
        model.onNotify = { [weak self] fresh in self?.notify(fresh) }
        model.onHide = { [weak self] in self?.popover.performClose(nil) }
        model.onChooseFolder = { [weak self] done in self?.chooseFolder(done) }

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }

        hotKey = HotKey { [weak self] in Task { @MainActor in self?.model.sendClipboard() } }

        // ⌘V and Esc while the popover is open.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.popover.isShown else { return event }
            if event.keyCode == 53 { // Esc clears a selection first, then closes
                if self.model.selection.isEmpty { self.popover.performClose(nil) } else { self.model.clearSelection() }
                return nil
            }
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "v" {
                let editing = self.popover.contentViewController?.view.window?.firstResponder is NSTextView
                let pb = NSPasteboard.general
                let hasFilesOrImage = pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                    || (pb.string(forType: .string) == nil && pb.canReadObject(forClasses: [NSImage.self], options: nil))
                if editing && !hasFilesOrImage { return event } // normal paste into the note box
                self.model.sendClipboard()
                return nil
            }
            return event
        }

        Updater.shared.onReady = { [weak self] release in
            self?.model.updateVersion = release.version
            self?.notifyUpdate(release.version)
        }
        Updater.shared.start()

        if model.isConfigured { model.applyLoginItem() }
        model.scan()
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.model.scan() }
        }

        if !model.isConfigured {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.showPopover() }
        }
    }

    // MARK: status item

    @objc private func statusClicked(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        model.scan()
    }

    func popoverDidClose(_ notification: Notification) {
        model.clearSelection()
        model.markRead()
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Show recent", action: #selector(menuShow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Send clipboard  ⌃⌥⌘C", action: #selector(menuSendClipboard), keyEquivalent: "").target = self
        let open = menu.addItem(withTitle: "Open shared folder", action: #selector(menuOpenFolder), keyEquivalent: "")
        open.target = self
        open.isEnabled = model.folderOK
        menu.addItem(.separator())
        if let v = model.updateVersion {
            menu.addItem(withTitle: "Install version \(v) and relaunch", action: #selector(menuInstallUpdate), keyEquivalent: "").target = self
        } else {
            menu.addItem(withTitle: "Check for updates…", action: #selector(menuCheckUpdates), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit Perdura Clips", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuShow() { showPopover() }
    @objc private func menuSendClipboard() { model.sendClipboard() }
    @objc private func menuOpenFolder() { model.openFolder() }
    @objc private func menuInstallUpdate() { model.installUpdate() }
    @objc private func menuCheckUpdates() { model.checkForUpdates() }
    @objc private func menuSettings() { model.showSettings = true; showPopover() }

    // MARK: drops on the menu bar icon (forwarded by the button's window)

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            model.sendFiles(urls)
            return true
        }
        // Files that are only promised (the screenshot thumbnail, Photos, some browsers).
        if let promises = pb.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
           !promises.isEmpty {
            let folder = Store.promiseFolder()
            for promise in promises {
                promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: promiseQueue) { [weak self] url, error in
                    guard error == nil else { return }
                    Task { @MainActor in self?.model.sendFiles([url]) }
                }
            }
            return true
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], let u = urls.first {
            model.sendText(u.absoluteString)
            return true
        }
        if pb.string(forType: .string) == nil, let png = AppModel.pngFromPasteboard(pb) {
            model.sendImage(png, label: "Dropped image")
            return true
        }
        if let s = pb.string(forType: .string), !s.isEmpty {
            model.sendText(s)
            return true
        }
        return false
    }

    // MARK: folder picker

    private func chooseFolder(_ done: @escaping (String?) -> Void) {
        popover.behavior = .applicationDefined // keep the popover open behind the panel
        let panel = NSOpenPanel()
        panel.title = "Pick the shared folder"
        panel.message = "Pick the folder you both sync through OneDrive."
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        let cloud = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage")
        panel.directoryURL = FileManager.default.fileExists(atPath: cloud.path) ? cloud : FileManager.default.homeDirectoryForCurrentUser
        NSApp.activate(ignoringOtherApps: true)
        let result = panel.runModal()
        popover.behavior = .transient
        done(result == .OK ? panel.url?.path : nil)
    }

    // MARK: notifications

    private func notify(_ fresh: [ClipItem]) {
        guard let it = fresh.first else { return }
        let who = it.sender ?? "Someone"
        let what: String
        switch it.kind {
        case .link: what = "a link"
        case .text: what = "a note"
        case .image: what = "an image"
        case .folder: what = "a folder"
        case .file: what = "a file"
        }
        let content = UNMutableNotificationContent()
        content.title = fresh.count > 1 ? "\(who) sent \(fresh.count) clips" : "\(who) sent \(what)"
        switch it.kind {
        case .link: content.body = it.preview ?? it.title
        case .text: content.body = String((it.preview ?? "").prefix(140))
        default: content.body = it.title
        }
        content.sound = .default
        content.userInfo = ["name": fresh.count > 1 ? "" : it.name]
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    private func notifyUpdate(_ version: String) {
        let content = UNMutableNotificationContent()
        content.title = "Perdura Clips \(version) is ready"
        content.body = "Click the menu bar icon to install it."
        content.userInfo = ["name": ""]
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "update-\(version)", content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let name = response.notification.request.content.userInfo["name"] as? String ?? ""
        Task { @MainActor in
            if !name.isEmpty, let it = self.model.items.first(where: { $0.name == name }) {
                self.model.open(it)
            } else {
                self.showPopover()
            }
        }
        completionHandler()
    }
}
