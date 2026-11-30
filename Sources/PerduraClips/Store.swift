// Shared-folder store. Every clip is one file in the shared (OneDrive-synced
// SharePoint) folder, named so it reads fine in Finder and on the web:
//
//   2026-11-30 120533 [Alex] Screenshot.png
//   2026-11-30 120601 [Sam] Note - can you look at this.txt
//   2026-11-30 120644 [Sam] Link - example.com.webloc
//
// The app never talks to SharePoint itself; OneDrive does the syncing.

import Foundation

enum ClipKind: String {
    case link, text, image, file, folder
}

struct ClipItem: Identifiable, Equatable {
    let name: String
    let url: URL
    let kind: ClipKind
    let sender: String?
    let date: Date
    let size: Int64?
    let title: String
    let preview: String?
    var id: String { name }

    /// The http(s) URL a link clip points at.
    var linkURL: URL? {
        guard kind == .link, let p = preview, let u = URL(string: p),
              let s = u.scheme?.lowercased(), s == "http" || s == "https" else { return nil }
        return u
    }
}

enum Store {
    static let imageExts: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "bmp"]
    // swiftlint:disable:next force_try
    static let nameRegex = try! NSRegularExpression(
        pattern: #"^(\d{4})-(\d{2})-(\d{2}) (\d{2})(\d{2})(\d{2}) \[([^\]]+)\] (.+)$"#)

    static func isIgnored(_ name: String) -> Bool {
        name.hasPrefix(".") || name.hasPrefix("~$") || name.lowercased().hasSuffix(".tmp")
            || name == "Icon\r" || name.lowercased() == "desktop.ini"
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmmss"
        return f
    }()

    static func stamp(_ date: Date = Date()) -> String { stampFormatter.string(from: date) }

    /// Strips characters SharePoint/OneDrive refuse in names, plus control chars.
    static func safe(_ s: String, max: Int = 60) -> String {
        var out = s.replacingOccurrences(of: #"[\x{0000}-\x{001f}"*:<>?/\\|#%]+"#, with: " ", options: .regularExpression)
        out = out.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        out = String(out.prefix(max))
        out = out.replacingOccurrences(of: #"[ .]+$"#, with: "", options: .regularExpression)
        return out.isEmpty ? "clip" : out
    }

    static func senderTag(_ sender: String) -> String {
        safe(sender, max: 30).replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
    }

    /// ext includes the dot, e.g. ".png"; empty for folders.
    static func clipName(sender: String, label: String, ext: String, date: Date = Date()) -> String {
        "\(stamp(date)) [\(senderTag(sender))] \(safe(label))\(ext)"
    }

    static func parseName(_ name: String) -> (date: Date, sender: String, rest: String)? {
        let ns = name as NSString
        guard let m = nameRegex.firstMatch(in: name, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func g(_ i: Int) -> String { ns.substring(with: m.range(at: i)) }
        var c = DateComponents()
        c.year = Int(g(1)); c.month = Int(g(2)); c.day = Int(g(3))
        c.hour = Int(g(4)); c.minute = Int(g(5)); c.second = Int(g(6))
        guard let date = Calendar.current.date(from: c) else { return nil }
        return (date, g(7), g(8))
    }

    static func kindOf(_ name: String) -> ClipKind {
        let ext = (name as NSString).pathExtension.lowercased()
        if ext == "webloc" || ext == "url" { return .link }
        if ext == "txt" { return .text }
        if imageExts.contains(ext) { return .image }
        return .file
    }

    /// Returns the URL if the whole text is a single http(s) link.
    static func isLink(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil ? t : nil
    }

    static func linkLabel(_ url: String) -> String {
        guard let u = URL(string: url), let host = u.host else { return "Link" }
        let h = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let last = u.pathComponents.filter { $0 != "/" }.last
        return "Link - \(h)" + (last.map { " \($0)" } ?? "")
    }

    static func textLabel(_ text: String) -> String {
        let first = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines).first ?? ""
        return "Note - \(safe(first, max: 40))"
    }

    static func weblocData(_ url: String) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["URL": url], format: .xml, options: 0)
    }

    static func readLink(_ file: URL) -> String? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let u = plist["URL"] as? String {
            return u
        }
        // Windows .url files: "URL=https://..."
        let s = String(decoding: data, as: UTF8.self)
        for line in s.components(separatedBy: .newlines) where line.hasPrefix("URL=") {
            return String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// Never overwrite: "x.png" -> "x (2).png" if taken.
    static func freeURL(_ dir: URL, _ name: String) -> URL {
        let fm = FileManager.default
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        var url = dir.appendingPathComponent(name)
        var i = 2
        while fm.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent(ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)")
            i += 1
        }
        return url
    }

    @discardableResult
    static func saveText(_ dir: URL, sender: String, text: String) throws -> URL {
        if let link = isLink(text) {
            let url = freeURL(dir, clipName(sender: sender, label: linkLabel(link), ext: ".webloc"))
            try weblocData(link).write(to: url)
            return url
        }
        let url = freeURL(dir, clipName(sender: sender, label: textLabel(text), ext: ".txt"))
        try Data(text.utf8).write(to: url)
        return url
    }

    @discardableResult
    static func saveImage(_ dir: URL, sender: String, png: Data, label: String = "Image") throws -> URL {
        let url = freeURL(dir, clipName(sender: sender, label: label, ext: ".png"))
        try png.write(to: url)
        return url
    }

    @discardableResult
    static func saveFile(_ dir: URL, sender: String, source: URL) throws -> URL {
        var isDir: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: source.path, isDirectory: &isDir)
        let base = source.lastPathComponent
        let ext = isDir.boolValue ? "" : source.pathExtension
        let label = ext.isEmpty ? base : String(base.dropLast(ext.count + 1))
        let url = freeURL(dir, clipName(sender: sender, label: label, ext: ext.isEmpty ? "" : ".\(ext)"))
        try FileManager.default.copyItem(at: source, to: url)
        return url
    }

    // Small cache so the poll doesn't re-read every note.
    private static var previewCache: [String: String?] = [:]
    private static let cacheLock = NSLock()

    static func preview(_ file: URL, kind: ClipKind, mtime: Date) -> String? {
        guard kind == .text || kind == .link else { return nil }
        let key = "\(file.path)|\(mtime.timeIntervalSince1970)"
        cacheLock.lock()
        if let v = previewCache[key] { cacheLock.unlock(); return v }
        cacheLock.unlock()
        var v: String?
        if kind == .link {
            v = readLink(file)
        } else if let h = try? FileHandle(forReadingFrom: file) {
            let data = h.readData(ofLength: 600)
            try? h.close()
            v = String(decoding: data, as: UTF8.self)
        }
        cacheLock.lock()
        previewCache[key] = v
        cacheLock.unlock()
        return v
    }

    static func list(_ dir: URL, limit: Int = 150) -> [ClipItem] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: keys, options: []) else { return [] }
        var items: [ClipItem] = []
        for url in urls {
            let name = url.lastPathComponent
            if isIgnored(name) { continue }
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            let isDir = v.isDirectory ?? false
            let kind: ClipKind = isDir ? .folder : kindOf(name)
            let mtime = v.contentModificationDate ?? Date()
            let parsed = parseName(name)
            var title = parsed?.rest ?? name
            for ext in [".webloc", ".url", ".txt"] where title.lowercased().hasSuffix(ext) {
                title = String(title.dropLast(ext.count))
            }
            items.append(ClipItem(
                name: name,
                url: url,
                kind: kind,
                sender: parsed?.sender,
                date: parsed?.date ?? mtime,
                size: isDir ? nil : v.fileSize.map { Int64($0) },
                title: title,
                preview: isDir ? nil : preview(url, kind: kind, mtime: mtime)))
        }
        items.sort { $0.date != $1.date ? $0.date > $1.date : $0.name < $1.name }
        return Array(items.prefix(limit))
    }

    /// Copies a dropped file out of a temporary location (a file promise, or a file that the
    /// drag only lends us) into a folder of our own, keeping `name` if given.
    static func stageCopy(of url: URL, name: String? = nil) -> URL? {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("PerduraClips-drop-\(UUID().uuidString)")
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent(name ?? url.lastPathComponent)
            try fm.copyItem(at: url, to: dest)
            return dest
        } catch {
            return nil
        }
    }

    /// A fresh temporary folder for file promises to be written into.
    static func promiseFolder() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PerduraClips-drop-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Removes a copy that stageCopy or a file promise put in our own temporary drop folder.
    /// Anything else (a file the user dropped from Finder) is left alone.
    static func discardStaged(_ url: URL) {
        let folder = url.deletingLastPathComponent()
        let tmp = FileManager.default.temporaryDirectory.standardizedFileURL.resolvingSymlinksInPath()
        guard folder.lastPathComponent.hasPrefix("PerduraClips-drop-"),
              folder.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath() == tmp
        else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
