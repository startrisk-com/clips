import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum ClipTab: String, CaseIterable {
    case all = "All", received = "Received", sent = "Sent"
}

struct ContentView: View {
    @ObservedObject var model: AppModel
    @State private var tab: ClipTab = .all
    @State private var note = ""
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if model.showSettings || !model.isConfigured {
                SettingsView(model: model)
            } else {
                if let v = model.updateVersion { updateBanner(v) }
                composer
                list
            }
            Divider()
            footer
        }
        .frame(width: 380, height: 560)
        .onDrop(of: [UTType.fileURL, UTType.url, UTType.plainText, UTType.image, UTType.data], isTargeted: $dropTargeted) { providers in
            model.receive(providers)
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.1)))
                    .overlay(Text("Drop to send").font(.headline).foregroundColor(.accentColor))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                Text(t)
                    .font(.system(size: 12))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(Color.black.opacity(0.78)))
                    .padding(.bottom, 44)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.toast)
        .onChange(of: tab) { _ in model.clearSelection() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Clips").font(.system(size: 15, weight: .semibold))
            Spacer()
            if !model.showSettings && model.isConfigured {
                Picker("", selection: $tab) {
                    ForEach(ClipTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize() // its natural width, so it never runs into the gear
            }
            Button {
                model.showSettings.toggle()
            } label: {
                Image(systemName: "gearshape").frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .layoutPriority(1)
            .help("Settings")
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private func updateBanner(_ version: String) -> some View {
        HStack {
            Text("Version \(version) is ready").font(.system(size: 12, weight: .medium))
            Spacer()
            Button("Install and relaunch") { model.installUpdate() }
                .controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.12)))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var composer: some View {
        HStack(spacing: 6) {
            TextField("Type a note or paste a link, then ⏎", text: $note)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        model.sendClipboard()
                    } else {
                        model.sendText(note)
                        note = ""
                    }
                }
            Button("Paste") { model.sendClipboard() }
                .help("Send whatever is on the clipboard (⌘V)")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var shown: [ClipItem] {
        switch tab {
        case .all: return model.items
        case .received: return model.items.filter { !model.isMine($0) }
        case .sent: return model.items.filter { model.isMine($0) }
        }
    }

    private var list: some View {
        Group {
            if shown.isEmpty {
                VStack(spacing: 6) {
                    Text("Nothing here yet").font(.system(size: 14, weight: .semibold))
                    Text("Drop files on the menu bar icon or this window,\nor press ⌘V to send what you copied.")
                        .multilineTextAlignment(.center)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(shown) { it in
                                ClipRow(item: it, model: model, now: ctx.date, list: shown)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Open folder") { model.openFolder() }
                .buttonStyle(.link)
            Spacer()
            Text("⌃⌥⌘C sends the clipboard from anywhere")
                .foregroundColor(.secondary)
        }
        .font(.system(size: 11.5))
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }
}

struct ClipRow: View {
    let item: ClipItem
    @ObservedObject var model: AppModel
    let now: Date
    /// The rows as shown, for shift-click ranges and multi-clip drags.
    let list: [ClipItem]
    @State private var hover = false

    var mine: Bool { model.isMine(item) }
    var unread: Bool { model.unread.contains(item.name) }
    var selected: Bool { model.selection.contains(item.name) }

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(unread ? Color.orange : Color.clear)
                .frame(width: 6, height: 6)
            thumb
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                titleView
                meta
            }
            Spacer(minLength: 0)
            if hover { tools }
        }
        .padding(.vertical, 6)
        .padding(.leading, 2)
        .padding(.trailing, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(background))
        .overlay(
            RowSurface(
                passThroughTrailing: hover ? 80 : 0,
                toolTip: item.kind == .link ? (item.preview ?? "") : item.name,
                onHover: { hover = $0 },
                onClick: click,
                dragItems: { model.targets(item, in: list).map(model.dragPayload) },
                menu: contextMenu))
        .onAppear { model.loadThumb(item) }
    }

    private var background: Color {
        if selected { return Color.accentColor.opacity(hover ? 0.26 : 0.2) }
        return hover ? Color.primary.opacity(0.06) : Color.clear
    }

    private func click(_ mods: NSEvent.ModifierFlags) {
        var sel = model.selection
        var anchor = model.anchor
        let action = Selection.click(item.name, shift: mods.contains(.shift), command: mods.contains(.command),
                                     in: list.map(\.name), selection: &sel, anchor: &anchor)
        model.anchor = anchor
        if sel != model.selection { model.selection = sel }
        if action == .open { model.open(item) }
    }

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        let many = model.targets(item, in: list)
        if many.count > 1 {
            menu.addItem(ActionMenuItem("Show \(many.count) in Finder") { model.reveal(many) })
            menu.addItem(.separator())
            menu.addItem(ActionMenuItem("Move \(many.count) to Trash") { model.trash(many); model.clearSelection() })
            menu.addItem(.separator())
            menu.addItem(ActionMenuItem("Deselect all") { model.clearSelection() })
        } else {
            menu.addItem(ActionMenuItem(item.kind == .link ? "Open link" : "Open") { model.open(item) })
            menu.addItem(ActionMenuItem(item.kind == .link ? "Copy link" : "Copy") { model.copy(item) })
            menu.addItem(ActionMenuItem("Show in Finder") { model.reveal(item) })
            menu.addItem(.separator())
            menu.addItem(ActionMenuItem("Move to Trash") { model.trash(item) })
        }
        return menu
    }

    @ViewBuilder private var thumb: some View {
        switch item.kind {
        case .link:
            ZStack {
                Color.accentColor.opacity(0.14)
                Image(systemName: "arrow.up.right").foregroundColor(.accentColor)
            }
        case .text:
            ZStack {
                Color(nsColor: .controlBackgroundColor)
                Image(systemName: "text.quote").foregroundColor(.secondary)
            }
        default:
            ZStack {
                Color(nsColor: .controlBackgroundColor)
                if let img = model.thumbs[item.name] {
                    if item.kind == .image {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).padding(3)
                    }
                }
            }
        }
    }

    @ViewBuilder private var titleView: some View {
        switch item.kind {
        case .link:
            Text(prettyURL(item.preview ?? item.title))
                .foregroundColor(.accentColor)
                .lineLimit(1)
                .truncationMode(.tail)
        case .text:
            Text((item.preview ?? item.title).trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 12))
                .lineLimit(2)
        default:
            Text(item.title)
                .fontWeight(.medium)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var meta: some View {
        var parts = [ago(item.date)]
        if item.kind == .file || item.kind == .image, let s = item.size {
            parts.append(ByteCountFormatter.string(fromByteCount: s, countStyle: .file))
        }
        let who = mine ? "You" : (item.sender ?? "Shared folder")
        return (Text(who).fontWeight(mine ? .regular : .semibold).foregroundColor(mine ? .secondary : .primary)
                + Text(" · " + parts.joined(separator: " · ")).foregroundColor(.secondary))
            .font(.system(size: 11.5))
    }

    private var tools: some View {
        HStack(spacing: 2) {
            toolButton("doc.on.doc", item.kind == .link ? "Copy link" : "Copy") { model.copy(item) }
            toolButton("magnifyingglass", "Show in Finder") { model.reveal(item) }
            toolButton("trash", "Move to Trash") { model.trash(item) }
        }
    }

    private func toolButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    private func ago(_ d: Date) -> String {
        let s = max(0, now.timeIntervalSince(d))
        if s < 45 { return "just now" }
        if s < 3600 { return "\(Int((s / 60).rounded())) min ago" }
        if s < 86400 { return "\(Int((s / 3600).rounded())) h ago" }
        let f = DateFormatter()
        if s < 7 * 86400 { f.dateFormat = "EEE h:mm a" } else { f.dateFormat = "d MMM" }
        return f.string(from: d)
    }

    private func prettyURL(_ s: String) -> String {
        guard let u = URL(string: s), let host = u.host else { return s }
        let h = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = u.path == "/" ? "" : u.path
        return h + path + (u.query.map { "?\($0)" } ?? "")
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var name = ""
    @State private var folder = ""
    @State private var login = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Settings").font(.system(size: 13, weight: .semibold))

                VStack(alignment: .leading, spacing: 5) {
                    Text("Your name").fontWeight(.medium)
                    TextField("First name", text: $name).textFieldStyle(.roundedBorder)
                    Text("Shown to the other person on everything you send.")
                        .font(.system(size: 11.5)).foregroundColor(.secondary)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Shared folder").fontWeight(.medium)
                    HStack(spacing: 6) {
                        Text(folder.isEmpty ? "Not set" : folder)
                            .font(.system(size: 12))
                            .foregroundColor(folder.isEmpty ? .red : .primary)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                        Button("Choose…") {
                            model.chooseFolder { picked in if let p = picked { folder = p } }
                        }
                    }
                    Text("Pick a SharePoint or OneDrive folder you both sync. To sync one, open it in the browser and click Add shortcut to My files or Sync; it then shows up in Finder under OneDrive.")
                        .font(.system(size: 11.5)).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Toggle("Open at login", isOn: $login)

                VStack(alignment: .leading, spacing: 5) {
                    Toggle("Check for updates automatically", isOn: Binding(
                        get: { Updater.shared.automatic },
                        set: { Updater.shared.automatic = $0; model.objectWillChange.send() }))
                    HStack {
                        Text("Version \(model.currentVersion)").foregroundColor(.secondary)
                        Button("Check now") { model.checkForUpdates() }.buttonStyle(.link)
                    }
                    .font(.system(size: 11.5))
                }

                HStack {
                    Spacer()
                    if model.isConfigured {
                        Button("Cancel") { model.showSettings = false }
                    }
                    Button("Save") {
                        let n = name.trimmingCharacters(in: .whitespaces)
                        if n.isEmpty { model.showToast("Add your name"); return }
                        if folder.isEmpty { model.showToast("Choose the shared folder"); return }
                        model.saveSettings(name: n, folder: folder, openAtLogin: login)
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .onAppear {
            name = model.name
            folder = model.folder
            login = model.openAtLogin
        }
    }
}
