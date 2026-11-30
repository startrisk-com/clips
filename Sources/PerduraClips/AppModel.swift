import AppKit
import UniformTypeIdentifiers
import QuickLookThumbnailing
import ServiceManagement

@MainActor
final class AppModel: ObservableObject {
    @Published var items: [ClipItem] = []
    @Published var unread: Set<String> = []
    @Published var thumbs: [String: NSImage] = [:]
    @Published var toast: String?
    @Published var name: String
    @Published var folder: String
    @Published var openAtLogin: Bool
    @Published var showSettings = false
    /// A downloaded, checked update waiting to be installed.
    @Published var updateVersion: String?
    /// Names of the clips selected with shift- or ⌘-click.
    @Published var selection: Set<String> = []
    /// Where a shift-click range starts.
    var anchor: String?

    /// Set by the app delegate.
    var onUnreadChange: ((Int) -> Void)?
    var onNotify: (([ClipItem]) -> Void)?
    var onChooseFolder: ((@escaping (String?) -> Void) -> Void)?
    var onHide: (() -> Void)?

    private let defaults = UserDefaults.standard
    // firstSeen: name -> when this Mac first saw the file. lastOpened: when the
    // list was last looked at. Unread = from someone else, seen after lastOpened.
    private var firstSeen: [String: Double]?
    private var lastOpened: Double
    private var scanning = false
    private var toastTask: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
        name = d.string(forKey: "name") ?? AppModel.defaultName()
        folder = d.string(forKey: "folder") ?? ""
        openAtLogin = d.object(forKey: "openAtLogin") as? Bool ?? true
        firstSeen = d.dictionary(forKey: "firstSeen") as? [String: Double]
        lastOpened = d.object(forKey: "lastOpened") as? Double ?? Date().timeIntervalSince1970
    }

    static func defaultName() -> String {
        let full = NSFullUserName()
        return full.split(separator: " ").first.map(String.init) ?? NSUserName().capitalized
    }

    var folderURL: URL? { folder.isEmpty ? nil : URL(fileURLWithPath: folder, isDirectory: true) }

    var folderOK: Bool {
        var isDir: ObjCBool = false
        return !folder.isEmpty && FileManager.default.fileExists(atPath: folder, isDirectory: &isDir) && isDir.boolValue
    }

    var isConfigured: Bool { folderOK && !name.isEmpty && defaults.string(forKey: "folder") != nil }

    func isMine(_ it: ClipItem) -> Bool {
        guard let s = it.sender else { return false }
        return s.caseInsensitiveCompare(Store.senderTag(name)) == .orderedSame
    }

    // MARK: scanning

    func scan() {
        guard isConfigured, !scanning, let dir = folderURL else { return }
        scanning = true
        Task.detached(priority: .utility) {
            let list = Store.list(dir)
            await MainActor.run { self.apply(list) }
        }
    }

    private func apply(_ next: [ClipItem]) {
        scanning = false
        let firstRun = firstSeen == nil
        var seen = firstSeen ?? [:]
        let now = Date().timeIntervalSince1970
        var fresh: [ClipItem] = []
        for it in next where seen[it.name] == nil {
            // On the very first scan everything already there counts as read.
            seen[it.name] = firstRun ? lastOpened - 1 : now
            if !firstRun && !isMine(it) { fresh.append(it) }
        }
        let names = Set(next.map(\.name))
        seen = seen.filter { names.contains($0.key) }
        firstSeen = seen
        defaults.set(seen, forKey: "firstSeen")
        if next != items { items = next }
        if !selection.isSubset(of: names) { selection.formIntersection(names) }
        if let a = anchor, !names.contains(a) { anchor = nil }
        recomputeUnread()
        if !fresh.isEmpty { onNotify?(fresh) }
    }

    private func recomputeUnread() {
        let seen = firstSeen ?? [:]
        let u = Set(items.filter { !isMine($0) && (seen[$0.name] ?? 0) > lastOpened }.map(\.name))
        if u != unread { unread = u }
        onUnreadChange?(u.count)
    }

    func markRead() {
        lastOpened = Date().timeIntervalSince1970
        defaults.set(lastOpened, forKey: "lastOpened")
        recomputeUnread()
    }

    // MARK: sending

    func showToast(_ msg: String) {
        toast = msg
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    private func requireFolder() -> URL? {
        if isConfigured, let u = folderURL { return u }
        showSettings = true
        showToast("Set up the shared folder first")
        return nil
    }

    func sendText(_ text: String) {
        guard let dir = requireFolder(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            try Store.saveText(dir, sender: name, text: text)
            showToast(Store.isLink(text) != nil ? "Sent link" : "Sent note")
        } catch {
            showToast("Couldn't save: \(error.localizedDescription)")
        }
        scan()
    }

    func sendImage(_ png: Data, label: String) {
        guard let dir = requireFolder() else { return }
        do {
            try Store.saveImage(dir, sender: name, png: png, label: label)
            showToast("Sent image")
        } catch {
            showToast("Couldn't save: \(error.localizedDescription)")
        }
        scan()
    }

    func sendFiles(_ urls: [URL]) {
        guard let dir = requireFolder(), !urls.isEmpty else {
            urls.forEach(Store.discardStaged)
            return
        }
        let sender = name
        showToast(urls.count == 1 ? "Sending \(urls[0].lastPathComponent)…" : "Sending \(urls.count) files…")
        Task.detached(priority: .userInitiated) {
            var ok = 0
            var failed: String?
            for u in urls {
                do { try Store.saveFile(dir, sender: sender, source: u); ok += 1 } catch { failed = u.lastPathComponent }
                Store.discardStaged(u) // temp copies of dropped screenshots etc.; never the user's own files
            }
            let okCount = ok
            let failedName = failed
            await MainActor.run {
                if let f = failedName { self.showToast("Couldn't copy \(f)") }
                else { self.showToast(okCount == 1 ? "Sent \(urls[0].lastPathComponent)" : "Sent \(okCount) files") }
                self.scan()
            }
        }
    }

    /// Files win; then an image (unless real text came with it); then text.
    func sendClipboard() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            sendFiles(urls)
            return
        }
        let text = pb.string(forType: .string) ?? ""
        let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if pb.canReadObject(forClasses: [NSImage.self], options: nil), blank || Store.isLink(text) != nil,
           let png = AppModel.pngFromPasteboard(pb) {
            sendImage(png, label: "Pasted image")
            return
        }
        if !blank { sendText(text); return }
        showToast("Clipboard is empty")
    }

    static func pngFromPasteboard(_ pb: NSPasteboard) -> Data? {
        if let d = pb.data(forType: .png) { return d }
        guard let img = NSImage(pasteboard: pb), let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    /// Drops onto the window or the menu bar icon.
    func receive(_ providers: [NSItemProvider]) {
        for p in providers {
            if p.hasItemConformingToTypeIdentifier("public.file-url") {
                p.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
                    var url: URL?
                    if let d = item as? Data { url = URL(dataRepresentation: d, relativeTo: nil) }
                    else if let u = item as? URL { url = u }
                    guard let u = url else { return }
                    Task { @MainActor in self.sendFiles([u]) }
                }
            } else if p.canLoadObject(ofClass: URL.self) {
                _ = p.loadObject(ofClass: URL.self) { u, _ in
                    guard let s = u?.absoluteString else { return }
                    Task { @MainActor in self.sendText(s) }
                }
            } else if p.canLoadObject(ofClass: String.self) {
                _ = p.loadObject(ofClass: String.self) { s, _ in
                    guard let s else { return }
                    Task { @MainActor in self.sendText(s) }
                }
            } else if let type = p.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .data) == true }) {
                // A file that isn't on disk yet: the screenshot thumbnail, an image dragged out
                // of Photos or a browser. Its temporary copy is gone once this returns.
                let suggested = p.suggestedName
                _ = p.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                    guard let url else { return }
                    let ext = url.pathExtension.isEmpty ? (UTType(type)?.preferredFilenameExtension ?? "") : url.pathExtension
                    let name = suggested.map { ext.isEmpty || $0.hasSuffix(".\(ext)") ? $0 : "\($0).\(ext)" }
                    guard let staged = Store.stageCopy(of: url, name: name) else { return }
                    Task { @MainActor in self.sendFiles([staged]) }
                }
            }
        }
    }

    // MARK: item actions

    func open(_ it: ClipItem) {
        if let u = it.linkURL { NSWorkspace.shared.open(u) } else { NSWorkspace.shared.open(it.url) }
        onHide?()
    }

    func reveal(_ it: ClipItem) { reveal([it]) }
    func reveal(_ its: [ClipItem]) { NSWorkspace.shared.activateFileViewerSelecting(its.map(\.url)) }

    func clearSelection() {
        if !selection.isEmpty { selection = [] }
        anchor = nil
    }

    /// The clips a drag or menu starting on `it` acts on: the selection if `it` is in it.
    func targets(_ it: ClipItem, in list: [ClipItem]) -> [ClipItem] {
        selection.contains(it.name) && selection.count > 1 ? list.filter { selection.contains($0.name) } : [it]
    }

    /// The URL a dragged clip puts on the pasteboard and the picture that follows the pointer.
    func dragPayload(_ it: ClipItem) -> (url: URL, image: NSImage) {
        let image = thumbs[it.name] ?? NSWorkspace.shared.icon(forFile: it.url.path)
        return (it.linkURL ?? it.url, image)
    }

    func copy(_ it: ClipItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        switch it.kind {
        case .link, .text: pb.setString(it.preview ?? "", forType: .string)
        case .image:
            if let img = NSImage(contentsOf: it.url) { pb.writeObjects([img]) }
        default: pb.writeObjects([it.url as NSURL])
        }
        showToast("Copied")
    }

    func trash(_ it: ClipItem) { trash([it]) }

    func trash(_ its: [ClipItem]) {
        var failed = 0
        for it in its {
            do { try FileManager.default.trashItem(at: it.url, resultingItemURL: nil) } catch { failed += 1 }
        }
        if failed > 0 { showToast(its.count > 1 ? "Couldn't move \(failed) to Trash" : "Couldn't move to Trash") }
        scan()
    }

    func openFolder() { if let u = folderURL, folderOK { NSWorkspace.shared.open(u) } }

    func loadThumb(_ it: ClipItem) {
        guard it.kind == .image || it.kind == .file || it.kind == .folder, thumbs[it.name] == nil else { return }
        thumbs[it.name] = NSWorkspace.shared.icon(forFile: it.url.path)
        guard it.kind != .folder else { return }
        let req = QLThumbnailGenerator.Request(fileAt: it.url, size: CGSize(width: 88, height: 88),
                                               scale: NSScreen.main?.backingScaleFactor ?? 2,
                                               representationTypes: .thumbnail)
        let key = it.name
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { rep, _ in
            guard let img = rep?.nsImage else { return }
            Task { @MainActor in self.thumbs[key] = img }
        }
    }

    // MARK: updates

    var currentVersion: String { Updater.shared.currentVersion }
    func installUpdate() { Updater.shared.install() }
    func checkForUpdates() { Updater.shared.check(interactive: true) }

    // MARK: settings

    func chooseFolder(_ done: @escaping (String?) -> Void) {
        onChooseFolder?(done)
    }

    func saveSettings(name newName: String, folder newFolder: String, openAtLogin login: Bool) {
        let folderChanged = newFolder != defaults.string(forKey: "folder")
        name = newName.trimmingCharacters(in: .whitespaces)
        folder = newFolder
        openAtLogin = login
        defaults.set(name, forKey: "name")
        defaults.set(folder, forKey: "folder")
        defaults.set(login, forKey: "openAtLogin")
        applyLoginItem()
        if folderChanged {
            firstSeen = nil
            defaults.removeObject(forKey: "firstSeen")
            items = []
            thumbs = [:]
        }
        showSettings = false
        scan()
    }

    func applyLoginItem() {
        let svc = SMAppService.mainApp
        do {
            if openAtLogin, svc.status != .enabled { try svc.register() }
            if !openAtLogin, svc.status == .enabled { try svc.unregister() }
        } catch {
            // Fails when run from outside /Applications; harmless.
        }
    }
}
