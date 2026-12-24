import SwiftUI
import AppKit

/// One thing the palette can do.
struct PaletteItem: Identifiable {
    let id: String
    let title: String
    var subtitle = ""
    var icon = "command"
    var shortcut = ""
    var group = "Actions"
    var keywords = ""
    let run: () -> Void

    /// Every word of the query appears somewhere in the title, subtitle or keywords.
    func matches(_ words: [String]) -> Bool {
        let hay = (title + " " + subtitle + " " + keywords + " " + group).lowercased()
        return words.allSatisfy { hay.contains($0) }
    }
}

/// ⌘⇧P: every action, session and command in one searchable list, run from the keyboard.
struct CommandPalette: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focused: Bool

    private var results: [PaletteItem] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        let all = Palette.items(store: store, openSettings: { openSettings() })
        guard !words.isEmpty else { return all.filter { $0.group != "Commands" && $0.group != "Go to session" } + all.filter { $0.group == "Go to session" }.prefix(8) }
        let hits = all.filter { $0.matches(words) }
        let first = words[0]
        return hits.sorted { a, b in
            let pa = a.title.lowercased().hasPrefix(first), pb = b.title.lowercased().hasPrefix(first)
            return pa != pb ? pa : false
        }
    }

    var body: some View {
        let items = results
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "command").foregroundStyle(HTB.green)
                TextField("Type a command, a session, or /command…", text: $query)
                    .textFieldStyle(.plain).font(.system(size: 16)).focused($focused)
                    .onSubmit { runSelected(items) }
                    .onKeyPress(.upArrow) { index = max(0, index - 1); return .handled }
                    .onKeyPress(.downArrow) { index = min(max(0, items.count - 1), index + 1); return .handled }
                Text("esc").font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            Divider().opacity(0.4)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if items.isEmpty {
                            Text("Nothing matches “\(query)”").foregroundStyle(.secondary).padding(18)
                        }
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            if i == 0 || items[i - 1].group != item.group {
                                Text(item.group.uppercased()).font(.system(size: 10.5, weight: .bold, design: .monospaced)).tracking(0.6)
                                    .foregroundStyle(.tertiary).padding(.horizontal, 18).padding(.top, i == 0 ? 8 : 12).padding(.bottom, 3)
                            }
                            row(item, selected: i == index).id(item.id)
                                .onTapGesture { index = i; runSelected(items) }
                        }
                    }.padding(.bottom, 8)
                }
                .onChange(of: index) { if let id = items[safe: index]?.id { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .frame(width: 640, height: 470)
        .background { AuroraBackground() }
        .onChange(of: query) { index = 0 }
        .onAppear { focused = true }
        .onExitCommand { dismiss() }
    }

    private func row(_ item: PaletteItem, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.icon).frame(width: 20).foregroundStyle(selected ? HTB.green : .secondary)
            Text(item.title).font(.system(size: 13.5, weight: selected ? .semibold : .regular)).lineLimit(1)
            if !item.subtitle.isEmpty { Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            Spacer(minLength: 8)
            if !item.shortcut.isEmpty { Text(item.shortcut).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.tertiary) }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(selected ? HTB.green.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 6).contentShape(Rectangle())
    }

    private func runSelected(_ items: [PaletteItem]) {
        guard let item = items[safe: index] else { return }
        dismiss()
        // Let the palette close first: many actions open a sheet or move focus.
        DispatchQueue.main.async { item.run() }
    }
}

@MainActor
enum Palette {
    static func items(store: Store, openSettings: @escaping () -> Void) -> [PaletteItem] {
        let settings = AppSettings.shared
        var out: [PaletteItem] = [
            PaletteItem(id: "new", title: "New Session", icon: "plus", shortcut: "⌘N") { store.newConversation() },
            PaletteItem(id: "new-wt", title: "New Session in a Worktree…", icon: "arrow.triangle.branch", keywords: "git isolate") { store.newWorktreeConversation() },
            PaletteItem(id: "new-lead", title: "New Orchestrator", subtitle: "One lead agent that runs others", icon: "person.3", shortcut: "⇧⌘N", keywords: "orchestrate lead worker team crew agents") { store.newLead() },
            PaletteItem(id: "board", title: "Pit Wall", subtitle: "Every session at a glance", icon: "square.grid.2x2", shortcut: "⌘1", keywords: "board home") { store.showBoard = true },
            PaletteItem(id: "sessions", title: "Sessions", icon: "bubble.left.and.bubble.right", shortcut: "⌘2") {
                if store.current == nil { store.selection = store.filtered.first?.id }
                store.showBoard = false
            },
            PaletteItem(id: "search", title: "Search All Sessions…", icon: "magnifyingglass", shortcut: "⌘K", keywords: "find history resume") { store.sheet = .switcher },
            PaletteItem(id: "routines", title: "Routines…", subtitle: "Scheduled and saved tasks", icon: "calendar.badge.clock", shortcut: "⇧⌘R", keywords: "schedule cron recurring loop") { store.sheet = .routines },
            PaletteItem(id: "projects", title: "Open or Close Projects…", icon: "folder.badge.plus", keywords: "folder workspace") { store.sheet = .projects },
            PaletteItem(id: "open", title: "Open Project Folder…", icon: "folder", shortcut: "⌘O") { store.pickProject() },
            PaletteItem(id: "commands", title: "All Commands & Skills…", icon: "command", keywords: "slash plugins") { store.sheet = .commands },
            PaletteItem(id: "settings", title: "Settings…", icon: "gearshape", shortcut: "⌘,", keywords: "preferences") { openSettings() },
            PaletteItem(id: "keys", title: "Keyboard Shortcuts", icon: "keyboard", shortcut: "⌘/", keywords: "help keys") { store.sheet = .shortcuts },
        ]
        for m in TranscriptMode.allCases {
            out.append(PaletteItem(id: "mode-\(m.rawValue)", title: "Transcript: \(m.label)", subtitle: m.blurb, icon: m.icon,
                                   shortcut: settings.transcriptMode == m ? "✓" : "", group: "View", keywords: "view mode verbose thinking ⌃O") {
                settings.transcriptMode = m
            })
        }
        out += [
            PaletteItem(id: "toggle-list", title: settings.sessionListOpen ? "Hide Session List" : "Show Session List", icon: "sidebar.left", shortcut: "⌃⌘S", group: "View") {
                settings.sessionListOpen.toggle()
            },
            PaletteItem(id: "toggle-inspector", title: "Toggle Inspector", icon: "sidebar.right", group: "View", keywords: "changes diff plan context files") {
                UserDefaults.standard.set(!(UserDefaults.standard.object(forKey: "inspectorOpen") as? Bool ?? true), forKey: "inspectorOpen")
            },
            PaletteItem(id: "toggle-agents", title: settings.showAgents ? "Turn Agent View Off" : "Turn Agent View On", icon: "person.2", group: "View", keywords: "subagents") {
                settings.showAgents.toggle()
            },
            PaletteItem(id: "archived", title: store.showArchived ? "Hide Archived Sessions" : "Show Archived Sessions", icon: "archivebox", group: "View") {
                store.showArchived.toggle()
            },
        ]
        if let c = store.current, !store.showBoard {
            let idle = !c.isRunning
            func session(_ id: String, _ title: String, _ icon: String, shortcut: String = "", keywords: String = "", enabled: Bool = true, _ run: @escaping () -> Void) {
                guard enabled else { return }
                out.append(PaletteItem(id: "s-" + id, title: title, subtitle: c.title, icon: icon, shortcut: shortcut, group: "This session", keywords: keywords, run: run))
            }
            session("stop", "Stop Claude", "stop.fill", shortcut: "esc", enabled: c.isRunning) { c.stop() }
            session("review", "Review Changes with /code-review", "text.magnifyingglass", keywords: "bugs", enabled: idle) { c.send("/code-review") }
            session("diff", "Review All Uncommitted Changes", "plus.forwardslash.minus", keywords: "git diff") { store.sheet = .diff }
            session("compact", "Compact Conversation", "arrow.down.right.and.arrow.up.left", keywords: "context summarize", enabled: idle) { c.send("/compact") }
            session("context", "Show Context Usage", "chart.pie", enabled: idle) { c.send("/context") }
            session("usage", "Show Plan Usage", "gauge.with.needle", keywords: "limits cost", enabled: idle) { c.send("/usage") }
            session("fork", "Fork Session", "arrow.triangle.branch") { store.fork(c) }
            session("rename", "Rename Session…", "character.cursor.ibeam") { c.promptRename() }
            session("archive", store.isArchived(c) ? "Unarchive Session" : "Archive Session", "archivebox", enabled: idle) { store.toggleArchive(c) }
            session("export", "Export as Markdown…", "square.and.arrow.up") { c.exportMarkdown(to: "") }
            session("terminal", "Continue in Terminal", "terminal", shortcut: "⇧⌘T", enabled: idle) { c.openInTerminal() }
            session("routine", "Save as Routine…", "clock.badge.checkmark", keywords: "schedule") {
                var r = Routine(folder: c.cwd)
                r.prompt = c.messages.last { $0.role == .user }?.blocks.first { $0.kind == .text }?.text ?? ""
                r.name = c.title
                r.cadence = .manual
                Routines.shared.pendingDraft = r; store.sheet = .routines      // opens in the editor; nothing runs until saved
            }
            for m in PermissionMode.allCases where m != .bypassPermissions && m != c.permission {
                session("perm-\(m.rawValue)", "Permission Mode: \(m.label)", m.icon, keywords: m.blurb) { c.permission = m }
            }
            for m in store.catalog(c.cwd).models where m.value != c.model {
                session("model-\(m.value)", "Model: \(m.name)", "sparkles", keywords: m.detail) { c.model = m.value }
            }
            for cmd in store.catalog(c.cwd).commands {
                out.append(PaletteItem(id: "cmd-" + cmd.name, title: "/" + cmd.name, subtitle: cmd.description, icon: "chevron.right.2",
                                       group: "Commands") { store.composerInsert = "/" + cmd.name + " " })
            }
        }
        for c in store.filtered.prefix(60) {
            let live = c.isRunning ? "working · " : !c.approvals.isEmpty ? "needs you · " : ""
            out.append(PaletteItem(id: "go-" + c.id, title: c.title, subtitle: live + (c.cwd as NSString).lastPathComponent,
                                   icon: c.isRunning ? "circle.fill" : "bubble.left", group: "Go to session", keywords: c.cwd) { store.open(c) })
        }
        return out
    }
}

/// ⌘/: the keyboard shortcuts, in one place.
struct ShortcutsSheet: View {
    private let groups: [(String, [(String, String)])] = [
        ("Sessions", [("⌘N", "New session"), ("⇧⌘N", "New orchestrator"), ("⌘T", "New tab"), ("⌘W", "Close tab (the session keeps working)"), ("⌃Tab / ⌃⇧Tab", "Next / previous tab"),
                      ("⇧⌘] / ⇧⌘[", "Next / previous tab"), ("⌘1 / ⌘2", "Pit Wall / Sessions"), ("⌘K", "Search all sessions"), ("⇧⌘T", "Continue in Terminal")]),
        ("Prompt box", [("Return", "Send (queues while Claude works)"), ("⇧Return", "New line"), ("Tab or →", "Use the suggested prompt"),
                        ("⇧Tab", "Cycle Ask first → Auto-edit → Plan"), ("↑ / ↓", "Earlier prompts; ↑ edits the newest queued message"),
                        ("/ · @ · !", "Commands · files · shell command"), ("esc", "Stop Claude, or close a menu"), ("⌘.", "Stop")]),
        ("While Claude works", [("⌘B", "Move the running command to the background"), ("/btw …", "Ask a side question without interrupting")]),
        ("View", [("⇧⌘P", "Command palette"), ("⌃O", "Cycle transcript view: Normal, Thinking, Verbose"), ("⌃⌘S", "Show or hide the session list"),
                  ("⇧⌘R", "Routines"), ("⇧⌘O", "View any file"), ("⌘/", "This list")]),
    ]

    var body: some View {
        SheetFrame(title: "Keyboard Shortcuts", width: 620, height: 600) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(groups, id: \.0) { g in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(g.0.uppercased()).font(.system(size: 11, weight: .bold, design: .monospaced)).tracking(0.6).foregroundStyle(.secondary)
                            ForEach(g.1, id: \.1) { k in
                                HStack {
                                    Text(k.1).font(.callout)
                                    Spacer()
                                    Text(k.0).font(.system(size: 12, design: .monospaced)).foregroundStyle(HTB.green)
                                        .padding(.horizontal, 8).padding(.vertical, 3).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 20)
            }
        }
    }
}
