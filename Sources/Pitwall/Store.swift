import AppKit
import Observation

struct Project: Identifiable, Hashable {
    var path: String
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var shortPath: String { path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
}

enum CLIStatus: Equatable {
    case unknown, ok(version: String), missing
}

struct RecentProject: Identifiable {
    var path: String
    var count: Int
    var last: Date
    var id: String { path }
}

enum SheetKind: Identifiable, Hashable {
    case switcher, commands, mcp, memory, diff, workerDiff(String), crewMap(String), race(String), status, stats, projects, config(String), viewer(String), routines, palette, shortcuts
    var id: String {
        switch self {
        case .config(let t): "config-\(t)"
        case .viewer(let p): "viewer-\(p)"
        case .workerDiff(let id): "worker-diff-\(id)"
        case .crewMap(let id): "crew-map-\(id)"
        case .race(let id): "race-\(id)"
        default: "\(self)"
        }
    }
}

@MainActor @Observable
final class Store {
    static let shared = Store()

    var conversations: [Conversation] = []
    var selection: String? {
        didSet {
            conversations.first { $0.id == oldValue }?.stopTail()
            if !showBoard { activateCurrent() }
        }
    }
    var query = ""
    /// While the board is showing, no transcript is loaded, tailed, or catalogued: only what is on screen costs anything.
    var showBoard = true {
        didSet { if !showBoard { activateCurrent() } }
    }
    var isScanning = false
    var catalogs: [String: Catalog] = [:]
    var usage: Usage?
    var sheet: SheetKind?
    var composerInsert: String?
    var focusProject: String?
    var cliStatus: CLIStatus = .unknown
    var showAutomation = false {
        didSet { defaults.set(showAutomation, forKey: "showAutomation") }
    }
    /// The folders the user chose to open. Only sessions under these are shown or loaded.
    var workspace: [String] = [] {
        didSet { defaults.set(workspace, forKey: "workspace") }
    }
    /// Open tabs (conversation ids), left to right.
    var tabs: [String] = [] {
        didSet { persistTabs() }
    }

    /// Pinned chats (conversation or session ids), in the order they were pinned. They sit at the top of the session list.
    var pinned: [String] = [] {
        didSet { persistPins() }
    }

    /// Archived chats (conversation or session ids): out of the lists and Pit Wall, never deleted. Their history stays on
    /// disk, search still reaches them, and "Show archived" lists them again.
    var archived: [String] = [] {
        didSet { defaults.set(archived.map { id in conversations.first { $0.id == id }?.sessionID ?? id }, forKey: "archived") }
    }
    var showArchived = false

    private var prompts: [History.PromptEntry] = []
    private var owned: Set<String> = []
    private var loadingCatalogs: Set<String> = []
    private var didInitialSelect = false
    private let defaults: UserDefaults
    /// Who leads and who works for whom, by session id, so teams survive a relaunch.
    private var crewSaved: [String: CrewRole] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showAutomation = defaults.bool(forKey: "showAutomation")
        workspace = defaults.stringArray(forKey: "workspace") ?? []
        tabs = defaults.stringArray(forKey: "tabs") ?? []
        pinned = defaults.stringArray(forKey: "pinned") ?? []
        archived = defaults.stringArray(forKey: "archived") ?? []
        owned = Set(defaults.stringArray(forKey: "pitwallOwned") ?? [])
        if let d = defaults.data(forKey: "crew"), let c = try? JSONDecoder().decode([String: CrewRole].self, from: d) { crewSaved = c }
        // Switching the Agent view on rebuilds each session's finished agents from its transcript; off clears them, so a
        // session never shows agents that were left "working" while tracking was paused.
        NotificationCenter.default.addObserver(forName: .agentViewChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.conversations.forEach { $0.resetAgents() } }
        }
    }

    /// Called when a session becomes visible: now (and only now) load its transcript, follow it, and fetch its commands.
    private func activateCurrent() {
        guard let c = current else { return }
        c.loadHistoryIfNeeded(); c.startTail(); ensureCatalog(c.cwd)
    }

    private func isOwned(_ c: Conversation) -> Bool { owned.contains(c.id) || (c.sessionID.map { owned.contains($0) } ?? false) }

    /// A session created in Pitwall gets a different id on disk once it has run, so persist the durable (session) id.
    func persistTabs() {
        defaults.set(tabs.map { id in conversations.first { $0.id == id }?.sessionID ?? id }, forKey: "tabs")
    }

    /// Same reasoning as `persistTabs`: a session started in Pitwall gets its durable id once it has run.
    func persistPins() {
        defaults.set(pinned.map { id in conversations.first { $0.id == id }?.sessionID ?? id }, forKey: "pinned")
    }

    func isPinned(_ c: Conversation) -> Bool { pinned.contains(c.id) || (c.sessionID.map { pinned.contains($0) } ?? false) }

    func togglePin(_ c: Conversation) {
        if isPinned(c) { pinned.removeAll { $0 == c.id || $0 == c.sessionID } } else { pinned.append(c.sessionID ?? c.id) }
    }

    func isArchived(_ c: Conversation) -> Bool { archived.contains(c.id) || (c.sessionID.map { archived.contains($0) } ?? false) }

    /// Archive (or bring back) a chat. Archiving closes its tab and unpins it; a working session can't be archived.
    func toggleArchive(_ c: Conversation) {
        if isArchived(c) { archived.removeAll { $0 == c.id || $0 == c.sessionID }; return }
        guard !c.isRunning, c.approvals.isEmpty else { return }
        archived.append(c.sessionID ?? c.id)
        pinned.removeAll { $0 == c.id || $0 == c.sessionID }
        if tabs.contains(c.id) { closeTab(c.id) }
        if selection == c.id { selection = filtered.first?.id }
    }

    var archivedCount: Int { conversations.filter { owner($0) != nil && isArchived($0) }.count }

    /// Pinned sessions that pass the current filter, in pin order.
    var pinnedConversations: [Conversation] {
        let shown = filtered
        return pinned.compactMap { id in shown.first { $0.id == id || $0.sessionID == id } }
    }

    var current: Conversation? { conversations.first { $0.id == selection } }
    func catalog(_ cwd: String) -> Catalog { catalogs[cwd] ?? Catalog() }

    // MARK: Workspace scoping

    /// The opened folder a path belongs to (the deepest match), or nil if it's outside the workspace.
    func owner(ofPath p: String) -> String? {
        workspace.filter { p == $0 || p.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }
    /// A worker belongs with its lead even if its worktree lies outside the opened folder (a lead in a linked checkout).
    func owner(_ c: Conversation) -> String? { owner(ofPath: c.cwd) ?? lead(of: c).flatMap { owner(ofPath: $0.cwd) } }

    /// "Claude Code history only": hide sessions started by scripts/SDK runs, except ones Pitwall started itself.
    private func isVisible(_ c: Conversation, scoped: Bool, archived: Bool = false) -> Bool {
        if scoped, owner(c) == nil { return false }
        if c.id == selection { return true }
        if !showArchived, !archived, isArchived(c) { return false }     // a search still finds archived chats
        if c.historyPath == nil { return !c.messages.isEmpty }
        if c.entrypoint == "sdk-cli", !showAutomation, !isOwned(c) { return false }
        return true
    }

    var hiddenAutomationCount: Int {
        conversations.filter { owner($0) != nil && $0.entrypoint == "sdk-cli" && !isOwned($0) }.count
    }

    // MARK: Derived

    var filtered: [Conversation] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let visible = conversations.filter { isVisible($0, scoped: true, archived: !q.isEmpty) }
        guard !q.isEmpty else { return visible.sorted { $0.updatedAt > $1.updatedAt } }
        return visible.filter { $0.title.lowercased().contains(q) || $0.cwd.lowercased().contains(q) || $0.searchText.contains(q) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Search for the ⌘K switcher; `all` reaches past the opened projects.
    func search(_ query: String, all: Bool = false) -> [Conversation] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let visible = conversations.filter { isVisible($0, scoped: !all, archived: !q.isEmpty) }.sorted { $0.updatedAt > $1.updatedAt }
        guard !q.isEmpty else { return visible }
        return visible.filter { $0.title.lowercased().contains(q) || $0.cwd.lowercased().contains(q) || $0.searchText.contains(q) }
    }

    var projects: [Project] {
        var latest: [String: Date] = [:]
        if query.isEmpty { for p in workspace { latest[p] = .distantPast } }
        for c in filtered { if let o = owner(c) { latest[o] = max(latest[o] ?? .distantPast, c.updatedAt) } }
        return latest.sorted { $0.value > $1.value }.map { Project(path: $0.key) }
    }

    /// A project's sessions, newest first. Pinned ones are listed in the Pinned section instead.
    func conversations(in p: Project) -> [Conversation] { filtered.filter { owner($0) == p.path && !isPinned($0) } }

    /// Folders Claude Code has history for that aren't open yet, newest first.
    func recentProjects() -> [RecentProject] {
        var d: [String: (Int, Date)] = [:]
        for c in conversations where c.historyPath != nil && isVisible(c, scoped: false) {
            let e = d[c.cwd] ?? (0, .distantPast)
            d[c.cwd] = (e.0 + 1, max(e.1, c.updatedAt))
        }
        return d.filter { owner(ofPath: $0.key) == nil && FileManager.default.fileExists(atPath: $0.key) }
            .map { RecentProject(path: $0.key, count: $0.value.0, last: $0.value.1) }
            .sorted { $0.last > $1.last }
    }

    /// Past prompts for the composer's ↑ history, newest first, scoped to a project.
    func promptHistory(for cwd: String) -> [String] {
        var seen = Set<String>()
        return prompts.filter { $0.project == cwd }.sorted { $0.ts > $1.ts }
            .compactMap { seen.insert($0.text).inserted && !$0.text.hasPrefix("/") ? $0.text : nil }
    }

    // MARK: Scanning

    func scan() async {
        if conversations.isEmpty { isScanning = true }
        let (metas, entries) = await Task.detached(priority: .utility) { History.scanAll() }.value
        prompts = entries
        var byID: [String: Conversation] = [:]
        for c in conversations { byID[c.id] = c; if let s = c.sessionID { byID[s] = c } }
        for m in metas {
            if let c = byID[m.id] { c.update(from: m) }
            else { let c = Conversation(meta: m); c.store = self; c.crew = crewSaved[m.id]; c.crewNamed = true; conversations.append(c) }
        }
        // Drop tabs whose session vanished or whose folder was closed.
        tabs.removeAll { id in conversations.first { $0.id == id }.map { owner($0) == nil } ?? true }
        persistTabs(); persistPins()
        if !didInitialSelect {
            didInitialSelect = true
            if selection == nil { selection = tabs.first ?? filtered.first?.id }
        }
        Log.history.info("scanned \(metas.count) sessions")
        isScanning = false
    }

    /// Is the `claude` CLI installed and runnable? Surfaced as a banner so the user isn't surprised on first send.
    func checkCLI() async {
        guard let path = ClaudeRunner.claudePath else { cliStatus = .missing; return }
        let (out, code) = await Shell.run("\(TerminalApp.quote(path)) --version", cwd: NSHomeDirectory(), timeout: 20)
        let first = out.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        cliStatus = (code == 0 && !first.isEmpty) ? .ok(version: first) : .missing
        if code == 0 {
            let (help, _) = await Shell.run("\(TerminalApp.quote(path)) --help", cwd: NSHomeDirectory(), timeout: 20)
            ClaudeRunner.supportedFlags = ClaudeRunner.parseFlags(help)
        }
        Log.app.info("claude cli check: \(code == 0 ? "ok" : "failed")")
    }

    func ensureCatalog(_ cwd: String) {
        guard catalogs[cwd] == nil, !loadingCatalogs.contains(cwd) else { return }
        loadingCatalogs.insert(cwd)
        Task {
            if let c = await ClaudeRunner.fetchCatalog(cwd: cwd) { catalogs[cwd] = c }
            loadingCatalogs.remove(cwd)
        }
    }

    func updateUsage(_ e: [String: Any]) {
        guard let w = (e["rate_limit_info"] as? [String: Any])?["unifiedWindows"] as? [String: Any] else { return }
        func win(_ k: String) -> (Double, Date?)? {
            guard let d = w[k] as? [String: Any], let u = d["utilization"] as? Double else { return nil }
            return (u, (d["resetsAt"] as? Double).map { Date(timeIntervalSince1970: $0) })
        }
        let f = win("five_hour"), s = win("seven_day")
        usage = Usage(fiveHour: f?.0 ?? usage?.fiveHour ?? 0, sevenDay: s?.0 ?? usage?.sevenDay ?? 0,
                      fiveReset: f?.1 ?? usage?.fiveReset, sevenReset: s?.1 ?? usage?.sevenReset)
    }

    func markOwned(_ id: String) {
        guard owned.insert(id).inserted else { return }
        defaults.set(Array(owned), forKey: "pitwallOwned")
    }

    func saveCrew(_ c: Conversation) {
        guard let sid = c.sessionID, var role = c.crew else { return }
        if !role.isLead { role.leadID = lead(of: c)?.sessionID ?? role.leadID }
        guard crewSaved[sid] != role else { return }
        crewSaved[sid] = role
        if let d = try? JSONEncoder().encode(crewSaved) { defaults.set(d, forKey: "crew") }
    }

    /// Shown under its lead in the session list instead of on its own. A search lists everything flat.
    func nestsUnderLead(_ c: Conversation) -> Bool {
        guard query.isEmpty, let l = lead(of: c) else { return false }
        return isVisible(l, scoped: true)
    }

    // MARK: Actions

    /// Open a session in the session screen (leaves Pit Wall). Pulls its folder into the workspace if needed.
    func open(_ c: Conversation) {
        if owner(c) == nil { workspace.append(c.cwd) }
        if !tabs.contains(c.id) { tabs.append(c.id) }
        selection = c.id; showBoard = false
    }

    // MARK: Tabs

    func selectTab(_ id: String) { selection = id; showBoard = false }

    /// Closing a tab never stops a session; it keeps working in the background (see Pit Wall).
    func closeTab(_ id: String) {
        guard let i = tabs.firstIndex(of: id) else { return }
        tabs.remove(at: i)
        if let c = conversations.first(where: { $0.id == id }), c.historyPath == nil, c.messages.isEmpty, c.sessionID == nil, c.crewTask == nil, !c.crewStarting {
            c.teardown(); conversations.removeAll { $0.id == id }      // an untouched blank session isn't worth keeping
        }
        if selection == id {
            if tabs.isEmpty { selection = nil; showBoard = true } else { selection = tabs[min(i, tabs.count - 1)] }
        }
    }

    func closeCurrentTab() {
        if !showBoard, let s = selection { closeTab(s) } else { NSApp.keyWindow?.performClose(nil) }
    }

    func closeOtherTabs(_ keep: String) { tabs.filter { $0 != keep }.forEach(closeTab); selectTab(keep) }

    func closeTabs(after id: String) {
        guard let i = tabs.firstIndex(of: id) else { return }
        Array(tabs.suffix(from: i + 1)).forEach(closeTab)
    }

    func cycleTab(_ d: Int) {
        guard !tabs.isEmpty else { return }
        let i = tabs.firstIndex(of: selection ?? "") ?? (d > 0 ? -1 : 0)
        selectTab(tabs[(i + d + tabs.count) % tabs.count])
    }

    /// Drop a tab onto another: it takes that tab's slot, so a drag works in both directions and the last slot is reachable.
    func moveTab(_ id: String, onto target: String) {
        guard id != target, let from = tabs.firstIndex(of: id), let to = tabs.firstIndex(of: target) else { return }
        tabs.remove(at: from)
        tabs.insert(id, at: to)
    }

    func moveTab(_ id: String, before target: String) {
        guard id != target, let from = tabs.firstIndex(of: id) else { return }
        tabs.remove(at: from)
        tabs.insert(id, at: tabs.firstIndex(of: target) ?? tabs.endIndex)
    }

    /// Choose a folder with the system picker.
    func pickProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Open Project"; panel.message = "Choose one or more folders for Claude to work in"
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach { openFolder($0.path) }
    }

    /// Add a folder to the workspace and show it: its sessions on Pit Wall, or a fresh session if it has none.
    /// A file Claude mentioned, changed or logged: shown in the built-in viewer, or in Finder if it is a folder or something
    /// that must never be opened from here (apps, installers, executables). A path that no longer exists does nothing.
    func openFile(_ path: String) {
        switch FileViewing.kind(for: URL(fileURLWithPath: path)) {
        case .missing: return
        case .folder, .reveal: FilePolicy.openOrReveal(path)
        default: sheet = .viewer(path)
        }
    }

    /// Stop the `!` command shown by this message, in whichever session runs it.
    func stopLocalShell(messageID: String) {
        for c in conversations { c.runningShells[messageID]?.stop() }
    }

    func openFolder(_ raw: String) {
        let path = (raw as NSString).standardizingPath
        if owner(ofPath: path) != path { workspace.append(path) }
        let own = conversations.filter { owner($0) == path }
        focusProject = path
        if own.contains(where: { $0.historyPath != nil }) { showBoard = true; selection = filtered.first { owner($0) == path }?.id ?? selection }
        else { newConversation(cwd: path) }
    }

    /// Remove a folder from the workspace. Nothing is deleted; its sessions just stop being shown or loaded.
    func closeFolder(_ path: String) {
        let affected = conversations.filter { owner($0) == path }
        let running = affected.filter(\.isRunning)
        if !running.isEmpty {
            let a = NSAlert()
            a.messageText = "Close \((path as NSString).lastPathComponent)?"
            a.informativeText = "\(running.count) session\(running.count == 1 ? " is" : "s are") still working and will be stopped. Their history stays on disk."
            a.addButton(withTitle: "Stop & Close"); a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        affected.forEach { $0.teardown() }
        let closedIDs = Set(affected.map(\.id))
        tabs.removeAll { closedIDs.contains($0) }
        let gone = Set(affected.filter { $0.historyPath == nil && $0.messages.isEmpty }.map(\.id))
        conversations.removeAll { gone.contains($0.id) }
        workspace.removeAll { $0 == path }
        if focusProject == path { focusProject = nil }
        if let s = current, owner(s) == nil { selection = filtered.first?.id; showBoard = true }
    }

    func newConversation(cwd: String? = nil) {
        guard let dir = cwd ?? current?.cwd ?? projects.first?.path else { sheet = .projects; return }
        if owner(ofPath: dir) == nil { workspace.append(dir) }
        // Reuse an untouched empty session instead of piling up blanks.
        if let blank = conversations.first(where: { $0.cwd == dir && $0.crew == nil && $0.historyPath == nil && $0.messages.isEmpty && $0.sessionID == nil }) {
            open(blank); return
        }
        let c = Conversation(cwd: dir)
        c.store = self
        conversations.append(c); open(c)
        if AppSettings.shared.worktreePerSession { c.toggleWorktree() }
    }

    @discardableResult
    func fork(_ c: Conversation) -> Conversation? {
        guard let sid = c.sessionID else { c.note("Send a message first; there's nothing to fork yet."); return nil }
        return fork(c, from: sid, at: nil, keeping: nil)
    }

    /// A copy of `c` that resumes `sid` as a new session; with `at`, only up to that chain entry, showing the first
    /// `keeping` messages (a branch from an earlier point, see Rewind.swift).
    @discardableResult
    func fork(_ c: Conversation, from sid: String, at: String?, keeping: Int?) -> Conversation {
        let n = Conversation(cwd: c.cwd)
        n.store = self; n.messages = keeping.map { Array(c.messages.prefix($0)) } ?? c.messages
        n.title = c.title + (at == nil ? " (fork)" : " (branch)"); n.branch = c.branch
        n.forkFrom = sid; n.resumeAt = at; n.model = c.model; n.permission = c.permission; n.effort = c.effort
        conversations.append(n); open(n)
        return n
    }

    // MARK: Routines

    /// Hook the routines up to this store and start their clock. Called once the CLI check has run.
    func startRoutines() {
        let r = Routines.shared
        r.launcher = { [weak self] routine in self?.runRoutine(routine) }
        r.isWorking = { [weak self] id in
            guard let c = self?.conversations.first(where: { $0.id == id || $0.sessionID == id }) else { return false }
            return c.isRunning || !c.approvals.isEmpty
        }
        r.start()
    }

    /// One run of a routine: a new session in its folder, in the background (no tab is opened, nothing takes focus).
    /// It shows on Pit Wall, and notifies when it needs you or finishes. Returns the conversation id.
    func runRoutine(_ r: Routine) -> String? {
        guard r.isValid, cliStatus != .missing, FileManager.default.fileExists(atPath: r.folder) else { return nil }
        if owner(ofPath: r.folder) == nil { workspace.append(r.folder) }
        let c = Conversation(cwd: r.folder)
        c.store = self
        c.title = r.displayName
        c.model = r.model
        c.permission = r.permission == .bypassPermissions ? .acceptEdits : r.permission    // never unattended full access
        c.routineID = r.id
        conversations.append(c)
        let prompt = r.prompt
        Task { [weak c] in
            guard let c else { return }
            if r.worktree, await Worktrees.isGitRepo(r.folder) {
                c.worktreeName = Worktrees.sanitize("routine-\(r.displayName.prefix(24))-\(Int(Date().timeIntervalSince1970) % 100_000)")
            }
            c.send(prompt)
        }
        return c.id
    }

    /// A fresh session in the same folder with the same model, effort and mode.
    @discardableResult
    func newSession(like c: Conversation) -> Conversation {
        let n = Conversation(cwd: c.cwd)
        n.store = self; n.model = c.model; n.permission = c.permission; n.effort = c.effort
        conversations.append(n); open(n)
        return n
    }

    func remove(_ c: Conversation) {
        guard c.historyPath == nil else { return }   // never touch Claude Code's own files
        c.teardown()
        conversations.removeAll { $0.id == c.id }
        if selection == c.id { selection = filtered.first?.id }
    }
}
