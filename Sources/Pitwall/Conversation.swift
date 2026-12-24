import Foundation
import AppKit
import Observation

@MainActor @Observable
final class Conversation: Identifiable {
    enum LoadState { case loaded, notLoaded, loading }

    let id: String
    var cwd: String
    var branch: String?
    var historyPath: String?
    var loadState: LoadState = .loaded
    var searchText = ""
    var entrypoint: String?
    var title: String
    var messages: [ChatMessage] = []
    var sessionID: String?
    var model = "default" { didSet { if model != oldValue { applyModel() } } }
    var effort: String?
    var permission: PermissionMode = .acceptEdits { didSet { if permission != oldValue { applyPermission(oldValue) } } }
    var additionalDirs: [String] = []
    var modelName: String?
    var cost = 0.0
    var contextTokens = 0
    var contextWindow = 200_000
    var updatedAt: Date
    var isRunning = false {
        didSet {
            guard oldValue != isRunning else { return }
            if isRunning { Triage.shared.noteStarted(self) } else { Triage.shared.noteFinished(self) }
        }
    }
    var approvals: [Approval] = [] {
        // Answered (or cancelled) here first: tell Coucou to drop its copy of the card.
        didSet { if !coucouPending.isEmpty { pruneCoucou() } }
    }
    /// Requests currently relayed to Coucou, by approval id.
    @ObservationIgnored private var coucouPending: [String: CoucouLink.Pending] = [:]
    var externallyActive = false
    var retryNote: String?
    var turnStart: Date?
    /// Composer attachments, held here so the whole chat pane can accept drops.
    var draftImages: [NSImage] = []
    /// Text waiting to be appended to the composer's prompt (dropped `@path` mentions, restored queued messages).
    var draftAppend: [String] = []
    /// Notes on lines of Claude's changes, waiting to be sent together (Inspector ▸ Changes).
    var reviewComments: [ReviewComment] = []
    /// Set when a routine started this session (see Routines.swift); shown as a badge.
    var routineID: String?
    /// Claude Code's guess at your next prompt (`--prompt-suggestions`), shown as ghost text in an empty prompt box.
    var suggestion: String?
    /// Messages typed while Claude is working. They go out one at a time, each when the previous turn finishes.
    var queue: [QueuedMessage] = []
    /// Set by "send now": the interrupt that follows must not hand the queue back to the composer.
    @ObservationIgnored var drainAfterStop = false
    /// A new session is named like the terminal does: the first prompt stands in until the first reply
    /// finishes, then a bare `/rename` makes the CLI generate a title and record it in the transcript.
    @ObservationIgnored var autoNamePending = false
    @ObservationIgnored var silentResults = 0       // results of those internal /rename calls, which must not look like a turn
    /// Subagents Claude has spawned in this session (see Agents.swift).
    var agents: [AgentRun] = []
    @ObservationIgnored var agentSlots: [String: Int] = [:]
    @ObservationIgnored var agentFinishCount = 0
    /// Tool-use ids of tasks that are not subagents (commands, workflows), so their events never become phantom agents.
    @ObservationIgnored var nonAgentToolUses: Set<String> = []
    /// The turn in which the subagent limit was last reported, so one turn reports it once.
    @ObservationIgnored var limitNotedTurn = -1

    /// Dynamic workflows Claude has run in this session (see Workflows.swift).
    var workflows: [WorkflowRun] = []
    /// The worktree this session is to start in (`claude --worktree <name>`); see Worktrees.swift. Only used before the
    /// session exists. Once running, the folder the CLI reports (`cwd`) is the truth.
    var worktreeName: String?

    /// Lead or worker in an orchestrated team (see Crew.swift); nil for an ordinary session.
    var crew: CrewRole?
    var crewOutcome: CrewOutcome?
    /// Worker: the user stopped it, so the lead may not restart it.
    var crewStoppedByUser = false
    var crewMerging = false
    /// Worker: its task while it waits for others to finish (see CrewFlow.swift).
    var crewTask: String?
    var crewStarting = false
    /// Worker: Pitwall is running its check, how that ended, and how often it was sent back.
    var crewChecking = false
    var crewCheckPassed: Bool?
    @ObservationIgnored var crewCheckTries = 0
    @ObservationIgnored var crewCheckRun = 0
    /// Worker: when the current turn began, and the time spent in earlier ones.
    var crewBegan: Date?
    var crewSeconds: TimeInterval = 0
    var crewSnapshot: CrewSnapshot?
    /// Lead: workers whose changes would not merge together right now (see CrewRadar.swift).
    var crewConflicts: [CrewConflict] = []
    @ObservationIgnored var crewScanning = false
    /// Worker: the lead itself is stopping it and needs no report about that.
    @ObservationIgnored var crewMuted = false
    /// Lead: reports waiting to be read, and whether they must wait for the user (after Stop or a failed turn).
    @ObservationIgnored var crewInbox: [CrewUpdate] = []
    @ObservationIgnored var crewHeld = false
    @ObservationIgnored var crewAutoTurns = 0
    /// Lead: the current turn was started by a report, not by the user.
    @ObservationIgnored var crewWoken = false
    @ObservationIgnored var crewSpawnsApproved = 0
    @ObservationIgnored var crewNamed = false

    /// Shell commands Claude Code is running for this session (see BackgroundTasks.swift).
    var tasks: [BackgroundTask] = []
    var tasksExpanded = false
    /// `/btw` questions and answers, shown beside the chat, never part of the transcript.
    var sideQA: [SideQA] = []
    /// `!` commands running right now, by the id of the message that shows them, and the folder `cd` last left them in.
    @ObservationIgnored var runningShells: [String: LiveShell] = [:]
    @ObservationIgnored var shellCwd: String?

    @ObservationIgnored var runner: ClaudeRunner?
    @ObservationIgnored var blockMap: [Int: Int] = [:]
    @ObservationIgnored weak var store: Store?
    @ObservationIgnored var parser: TranscriptParser?
    @ObservationIgnored var tailOffset: UInt64 = 0
    @ObservationIgnored var tailTimer: Timer?
    @ObservationIgnored var forkFrom: String?
    /// With `forkFrom`: branch from this chain entry instead of the end (`--resume-session-at`). See Rewind.swift.
    @ObservationIgnored var resumeAt: String?
    @ObservationIgnored var needsRestart = false
    @ObservationIgnored var stopRequested = false
    @ObservationIgnored var turnHadAssistant = false
    @ObservationIgnored var lastPrompt = ""
    @ObservationIgnored var queuedLocal: [String] = []
    @ObservationIgnored var turnID = 0

    static let placeholderTitle = "New session"

    init(cwd: String) {
        id = UUID().uuidString
        self.cwd = cwd; title = Self.placeholderTitle; updatedAt = Date()
        permission = AppSettings.shared.defaultPermission
    }

    /// A past Claude Code session: metadata now, transcript loaded on demand.
    init(meta m: SessionMeta) {
        id = m.id; cwd = m.cwd; branch = m.branch; historyPath = m.path; entrypoint = m.entrypoint
        title = m.title; sessionID = m.id; updatedAt = m.date
        loadState = .notLoaded; searchText = m.searchText
        permission = AppSettings.shared.defaultPermission
    }

    func update(from m: SessionMeta) {
        if crew?.leadID == nil || runner == nil { title = m.title }     // a live worker keeps its name until /rename has recorded it
        searchText = m.searchText; entrypoint = m.entrypoint
        if historyPath == nil { historyPath = m.path; attachTail() }
        if runner == nil { updatedAt = m.date }
        externallyActive = runner == nil && Date().timeIntervalSince(m.date) < 12
    }

    // MARK: History + live tail (terminal ⇄ Pitwall)

    func loadHistoryIfNeeded() {
        guard let p = historyPath, loadState == .notLoaded else { return }
        loadState = .loading
        Task { [weak self] in
            let r = await Task.detached(priority: .userInitiated) { History.load(path: p) }.value
            guard let self else { return }
            self.parser = r.parser; self.tailOffset = r.offset
            self.messages = r.parser.messages
            self.seedAgentsFromHistory()
            if self.contextTokens == 0 { self.contextTokens = r.parser.contextTokens }
            self.loadState = .loaded
            self.startTail()
        }
    }

    /// Session created in Pitwall whose transcript file now exists: start tracking it from its end.
    private func attachTail() {
        guard let p = historyPath, parser == nil else { return }
        let np = TranscriptParser(); np.messages = messages
        parser = np; tailOffset = History.read(path: p, from: UInt64.max).1
    }

    func startTail() {
        guard historyPath != nil, tailTimer == nil else { return }
        tailTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollTail() }
        }
    }

    func stopTail() { tailTimer?.invalidate(); tailTimer = nil }

    private func pollTail() {
        guard let p = historyPath, runner == nil, loadState == .loaded, let parser else { return }
        let attrs = try? FileManager.default.attributesOfItem(atPath: p)
        if let m = attrs?[.modificationDate] as? Date { externallyActive = Date().timeIntervalSince(m) < 12 }
        let (data, end) = History.read(path: p, from: tailOffset)
        guard !data.isEmpty else { return }
        parser.consume(data); tailOffset = end
        messages = parser.messages
        seedAgentsFromHistory()
        if let t = parser.customTitle { title = t }
        contextTokens = parser.contextTokens > 0 ? parser.contextTokens : contextTokens
        updatedAt = Date()
    }

    /// After our own process ran, our in-memory messages are the truth; skip what it wrote to disk.
    private func resyncTail() {
        guard let p = historyPath, let old = parser else { return }
        let fresh = TranscriptParser()      // its tool/message indices must describe `messages`, not the old layout
        fresh.messages = messages; fresh.customTitle = old.customTitle; fresh.aiTitle = old.aiTitle
        parser = fresh
        tailOffset = History.read(path: p, from: UInt64.max).1
    }

    // MARK: Sending

    @discardableResult
    func send(_ raw: String, images: [NSImage] = []) -> Bool {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(text.isEmpty && images.isEmpty), !isRunning, loadState != .loading else { return false }
        if images.isEmpty, text.hasPrefix("/") {
            switch routeSlash(text) {
            case .handled: return true
            case .forward(let t): text = t
            }
        }
        if images.isEmpty, text.hasPrefix("!"), text.count > 1 { runLocal(String(text.dropFirst())); return true }
        if crewTask != nil || crewStarting { return enqueue(text, images: images) }     // goes out after its first turn
        if externallyActive, runner == nil {
            switch confirmExternal() {
            case .cancel: return false
            case .fork: store?.fork(self)?.send(raw, images: images); return true
            case .anyway: break
            }
        }
        crewUserSpoke()
        return transmit(text, images: images)
    }

    /// Hands a prompt to Claude as is: no slash commands, no `!` shell, no questions asked. Agents' messages come this way too.
    @discardableResult
    func transmit(_ text: String, images: [NSImage] = []) -> Bool {
        guard !isRunning, loadState != .loading else { return false }
        crewMuted = false
        cancelCrewCheck()
        if crew?.leadID != nil { crewBegan = Date(); crewOutcome = nil }
        var blocks: [Block] = images.compactMap { Self.png($0) }.map { Block(kind: .image, imageData: $0) }
        if !text.isEmpty { blocks.append(Block(kind: .text, text: text)) }
        messages.append(ChatMessage(role: .user, blocks: blocks))
        if title == Self.placeholderTitle, !text.isEmpty {
            title = String(text.prefix(48))
            autoNamePending = !text.hasPrefix("/")
        }
        lastPrompt = text; updatedAt = Date(); suggestion = nil
        turnHadAssistant = false; stopRequested = false

        do {
            if needsRestart { runner?.stop(); runner = nil; needsRestart = false }
            if runner?.isAlive != true { try startRunner() }
            isRunning = true; turnStart = Date(); turnID += 1
            var body = text
            if !queuedLocal.isEmpty, !text.hasPrefix("/") {
                body = "For context, I ran these shell commands locally:\n```\n" + queuedLocal.joined(separator: "\n\n") + "\n```\n\n" + text
                queuedLocal = []
            }
            if images.isEmpty { runner?.sendUser(body) }
            else {
                var content: [[String: Any]] = images.compactMap { Self.png($0) }.map {
                    ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": $0.base64EncodedString()]]
                }
                content.append(["type": "text", "text": body])
                runner?.sendUser(content)
            }
        } catch { fail(error.localizedDescription) }
        return true
    }

    func stop() {
        crewStopped()
        stopRequested = true
        approvals.removeAll()
        if !drainAfterStop { restoreQueueToDraft() }      // Esc pulls queued messages back into the input, like Claude Code
        runner?.interrupt()
        // If the CLI doesn't honour the interrupt quickly, kill it; the session resumes on the next send.
        // Tied to this turn: a prompt sent after a successful stop must not be killed by this timer.
        let turn = turnID
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.isRunning, self.turnID == turn else { return }
            self.runner?.stop(); self.runner = nil
            self.isRunning = false
            self.messages.append(ChatMessage(role: .assistant, blocks: [Block(kind: .notice, text: "Stopped")]))
            if self.drainAfterStop { self.drainAfterStop = false; self.drainQueue() }
        }
    }

    // MARK: Message queue

    @discardableResult
    func enqueue(_ raw: String, images: [NSImage] = []) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(text.isEmpty && images.isEmpty) else { return false }
        queue.append(QueuedMessage(text: text, images: images))
        return true
    }

    /// Sends the oldest queued message if nothing is running. A message that can't be sent right now stays queued.
    func drainQueue() {
        guard !isRunning, loadState != .loading, let m = queue.first else { return }
        if send(m.text, images: m.images) { queue.removeAll { $0.id == m.id } }
    }

    func unqueue(_ id: UUID) {
        queue.removeAll { $0.id == id }
    }

    /// Pull one queued message back into the composer for editing.
    func editQueued(_ id: UUID) {
        guard let m = queue.first(where: { $0.id == id }) else { return }
        unqueue(id)
        if !m.text.isEmpty { draftAppend.append(m.text) }
        draftImages += m.images
    }

    func restoreQueueToDraft() {
        for m in queue {
            if !m.text.isEmpty { draftAppend.append(m.text) }
            draftImages += m.images
        }
        queue = []
    }

    /// Interrupt the current turn and run this queued message next (the rest stay queued behind it).
    func sendQueuedNow(_ id: UUID) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        queue.insert(queue.remove(at: i), at: 0)
        guard isRunning else { drainQueue(); return }
        drainAfterStop = true
        stop()
    }

    func startRunner() throws {
        silentResults = 0
        let r = ClaudeRunner()
        r.onEvent = { [weak self] e in self?.handle(e) }
        r.onExit = { [weak self] code, err in
            guard let self else { return }
            let was = self.isRunning
            self.runner = nil; self.isRunning = false; self.turnStart = nil; self.approvals.removeAll()
            self.endAllTasks(); self.endAllWorkflows()
            self.resyncTail()
            if was {
                self.fail(code == 0 ? "Claude exited unexpectedly." : "Claude exited (\(code)). \(err)")
                self.crewTurnEnded(failed: true, stopped: false)
            }
        }
        let o = launchOptions()
        guard FileManager.default.fileExists(atPath: o.cwd) else {
            throw NSError(domain: "Pitwall", code: 2, userInfo: [NSLocalizedDescriptionKey: "The folder \(o.cwd) no longer exists."])
        }
        try r.start(o)
        runner = r; forkFrom = nil; resumeAt = nil
        stopTail()
        let dir = cwd
        r.request("initialize", isLead ? ["sdkMcpServers": [Crew.server]] : [:]) { [weak self] body in
            guard let b = body else { return }
            let cat = Catalog(b)
            self?.store?.catalogs[dir] = cat
            if let now = self?.cwd, now != dir { self?.store?.catalogs[now] = cat }     // a worktree took over meanwhile
        }
    }

    /// How `claude` is launched for this session right now.
    func launchOptions() -> ClaudeRunner.Options {
        var o = ClaudeRunner.Options(cwd: launchDirectory)
        o.model = model == "default" ? nil : model
        o.permission = permission; o.effort = effort
        o.resume = forkFrom ?? sessionID; o.fork = forkFrom != nil; o.addDirs = additionalDirs
        if forkFrom != nil { o.resumeAt = resumeAt }
        // Checkpoints make "Restore code to here" possible (rewind_files); the CLI keeps them as the terminal does.
        if AppSettings.shared.fileCheckpoints { o.environment["CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING"] = "1" }
        // The echo of each prompt carries its chain uuid, which rewinding and branching need.
        if ClaudeRunner.supports("--replay-user-messages") { o.extraArgs.append("--replay-user-messages") }
        if AppSettings.shared.promptSuggestions, ClaudeRunner.supports("--prompt-suggestions") { o.extraArgs.append("--prompt-suggestions") }
        if permission == .bypassPermissions { o.extraArgs = ["--allow-dangerously-skip-permissions"] }
        if AppSettings.shared.claudeInChrome { o.extraArgs.append("--chrome") }
        o.extraArgs += worktreeArguments + crewArguments
        return o
    }

    func teardown() { runner?.stop(); runner = nil; stopTail(); isRunning = false; endAllTasks(); endAllWorkflows(); stopAllShells() }

    func fail(_ msg: String) {
        messages.append(ChatMessage(role: .assistant, blocks: [Block(kind: .error, text: msg)]))
        isRunning = false; turnStart = nil
    }

    /// Claude started a turn nobody asked for: a Monitor line, a finished background task, a scheduled task. Show it as
    /// running (so messages typed meanwhile queue instead of colliding) and say why the reply appeared.
    func beginAutonomousTurn() {
        isRunning = true; turnStart = Date(); turnID += 1; stopRequested = false
        note("Background activity started a new turn")
    }

    func note(_ text: String) {
        messages.append(ChatMessage(role: .assistant, blocks: [Block(kind: .notice, text: text)]))
    }

    func card(_ title: String, _ body: String) {
        messages.append(ChatMessage(role: .assistant, blocks: [Block(kind: .output, text: body, toolName: title)]))
    }

    // MARK: Live settings (no restart needed for model / permission mode)

    private func applyModel() {
        guard let r = runner, r.isAlive else { return }
        r.request("set_model", ["model": model]) { [weak self] body in
            guard let self else { return }
            if let m = body?["model"] as? String { self.modelName = m } else { self.note("Couldn't switch to \(self.model).") }
        }
    }

    private func applyPermission(_ old: PermissionMode) {
        guard let r = runner, r.isAlive else { return }
        if old == .bypassPermissions {
            // The live process is still in bypass mode and can't be lowered in place: end it now rather than let it run unchecked.
            r.stop(); runner = nil; needsRestart = false; resyncTail()
            if isRunning { isRunning = false; turnStart = nil; approvals.removeAll(); note("Stopped: Full access was turned off") }
            return
        }
        if permission == .bypassPermissions { needsRestart = true; return }
        r.request("set_permission_mode", ["mode": permission.control])
    }

    func setEffort(_ level: String?) {
        effort = level
        if runner?.isAlive == true { needsRestart = true }
    }

    // MARK: Approvals

    private func pruneCoucou() {
        let live = Set(approvals.map(\.id))
        for id in coucouPending.keys where !live.contains(id) { coucouPending.removeValue(forKey: id)?.cancel() }
    }

    /// Also offers the request to Coucou (if it is running and the setting is on). Pitwall's own card stays: whichever is
    /// answered first wins.
    private func forwardToCoucou(_ a: Approval) {
        guard AppSettings.shared.coucouLink else { return }
        let data = CoucouLink.payload(requestID: a.id, tool: a.tool, input: a.input, suggestions: a.suggestions,
                                      session: sessionID, cwd: cwd, bundleID: Bundle.main.bundleIdentifier ?? CoucouLink.pitwallBundleID)
        let id = a.id
        coucouPending[id] = CoucouLink.forward(data) { [weak self] reply in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.coucouReplied(id, reply) } }
        }
    }

    private func coucouReplied(_ id: String, _ reply: CoucouLink.Reply) {
        coucouPending[id] = nil
        guard let a = approvals.first(where: { $0.id == id }),            // already answered here
              let d = CoucouLink.decision(for: reply, input: a.input, suggestions: a.suggestions) else { return }
        if d.allow { allow(a, input: d.input, remember: d.remember) } else { deny(a, message: d.message) }
        note("Answered from Coucou")
    }

    func allow(_ a: Approval, input: [String: Any]? = nil, remember: [String: Any]? = nil) {
        var resp: [String: Any] = ["behavior": "allow", "updatedInput": input ?? a.input]
        if let remember {
            resp["updatedPermissions"] = [remember]
            if remember["type"] as? String == "setMode", let m = remember["mode"] as? String,
               let pm = PermissionMode.allCases.first(where: { $0.control == m }) { setPermissionSilently(pm) }
        }
        if a.tool == Crew.spawnTool, isLead { crewSpawnsApproved += 1 }
        runner?.respond(a.id, resp)
        approvals.removeAll { $0.id == a.id }
        Triage.shared.afterAnswer(self)
    }

    func deny(_ a: Approval, message: String? = nil) {
        runner?.respond(a.id, ["behavior": "deny", "message": (message?.isEmpty == false ? message! : "The user denied this action.")])
        approvals.removeAll { $0.id == a.id }
        Triage.shared.afterAnswer(self)
    }

    /// The CLI already switched modes itself; mirror it in the UI without re-sending a request.
    func setPermissionSilently(_ m: PermissionMode) {
        let r = runner; runner = nil; permission = m; runner = r
    }

    private func handleControlRequest(_ e: [String: Any]) {
        guard let id = e["request_id"] as? String, let r = e["request"] as? [String: Any] else { return }
        if isLead, r["subtype"] as? String == "mcp_message", r["server_name"] as? String == Crew.server {
            handleCrewMessage(id, r["message"] as? [String: Any] ?? [:]); return
        }
        guard r["subtype"] as? String == "can_use_tool" else {
            Log.cli.warning("unsupported control request: \(r["subtype"] as? String ?? "?", privacy: .public)")
            runner?.respondError(id, "Pitwall doesn't handle \(r["subtype"] as? String ?? "this") requests yet."); return
        }
        let tool = r["tool_name"] as? String ?? ""
        if tool == Crew.spawnTool, isLead, let store,
           case .failure(let e) = store.crewSpawn(r["input"] as? [String: Any] ?? [:], lead: self) {
            runner?.respond(id, ["behavior": "deny", "message": e.message]); return      // don't ask about a plan that can't start
        }
        approvals.append(Approval(
            id: id, kind: tool == "AskUserQuestion" ? .question : tool == "ExitPlanMode" ? .plan : .tool,
            tool: tool, input: r["input"] as? [String: Any] ?? [:],
            detail: r["description"] as? String, reason: r["decision_reason"] as? String,
            suggestions: r["permission_suggestions"] as? [[String: Any]] ?? []))
        if let a = approvals.last { forwardToCoucou(a); Alerts.needsYou(self, a) }
    }

    // MARK: Event handling (stream-json)

    func handle(_ e: [String: Any]) {
        trackAgents(e)
        trackTasks(e)
        trackWorkflows(e)
        let parent = e["parent_tool_use_id"]
        let isSub = parent != nil && !(parent is NSNull)
        switch e["type"] as? String {
        case "system": handleSystem(e)
        case "stream_event":
            if !isSub, let ev = e["event"] as? [String: Any] { handleStream(ev) }
        case "assistant":
            if !isSub, let m = e["message"] as? [String: Any] { handleAssistant(m) }
        case "user":
            if e["isReplay"] as? Bool == true { adoptReplayUUID(e); return }
            if let m = e["message"] as? [String: Any] { handleToolResults(m) }
        case "prompt_suggestion":
            let s = (e["suggestion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !s.isEmpty, !isRunning, queue.isEmpty { suggestion = String(s.prefix(500)) }
        case "control_request": handleControlRequest(e)
        case "control_cancel_request":
            if let id = e["request_id"] as? String { approvals.removeAll { $0.id == id } }
        case "rate_limit_event": store?.updateUsage(e)
        case "result": handleResult(e)
        default: break
        }
    }

    private func handleSystem(_ e: [String: Any]) {
        switch e["subtype"] as? String {
        case "init":
            if let sid = e["session_id"] as? String {
                sessionID = sid
                if historyPath == nil { store?.markOwned(sid) }
                store?.saveCrew(self)
            }
            if let m = e["model"] as? String { modelName = m }
            if let c = e["cwd"] as? String { adoptWorkingDirectory(c) }
        case "session_title_changed":
            if let t = e["title"] as? String { title = t }
        case "compact_boundary":
            let pre = (e["compact_metadata"] as? [String: Any])?["pre_tokens"] as? Int
            note(pre.map { "Conversation compacted (was \($0 / 1000)k tokens)" } ?? "Conversation compacted")
        case "api_retry":
            let n = e["attempt"] as? Int ?? 1
            retryNote = "Retrying… (attempt \(n))"
        default: break
        }
    }

    private func handleResult(_ e: [String: Any]) {
        if silentResults > 0 {
            silentResults -= 1
            if e["num_turns"] as? Int == 0 { return }       // the automatic /rename finishing (no model turn), not a real result
            silentResults = 0                                // anything else means it was answered as a normal prompt
        }
        if let c = e["total_cost_usd"] as? Double { cost = c }      // whole-conversation total, also when resumed
        if let sid = e["session_id"] as? String { sessionID = sid }
        if let mu = e["modelUsage"] as? [String: Any],
           let w = mu.values.compactMap({ ($0 as? [String: Any])?["contextWindow"] as? Int }).max(), w > 0 { contextWindow = w }
        let sub = e["subtype"] as? String ?? ""
        let text = e["result"] as? String ?? ""
        if sub == "error_during_execution", stopRequested { note("Stopped") }
        else if e["is_error"] as? Bool == true || (sub != "success" && !sub.isEmpty) {
            fail(text.isEmpty ? "The run ended with an error (\(sub))." : text)
        } else if !turnHadAssistant, !text.isEmpty {
            card(lastPrompt, Limits.clip(text))       // a slash command's own output, e.g. /context or /usage
        }
        let failed = e["is_error"] as? Bool == true || (sub != "success" && !sub.isEmpty)
        let wasStopped = stopRequested
        isRunning = false; turnStart = nil; approvals.removeAll(); retryNote = nil; stopRequested = false
        updatedAt = Date()
        if !wasStopped, !crewQuiet { FinishSound.playIfEnabled(); Alerts.finished(self) }
        if let name = crew?.name, !name.isEmpty, !crewNamed, !failed, !wasStopped, runner?.isAlive == true {
            crewNamed = true; silentResults += 1; runner?.sendUser("/rename \(name)")     // so the name survives a relaunch
        }
        if autoNamePending {
            autoNamePending = false
            if !failed, !wasStopped, turnHadAssistant, runner?.isAlive == true {
                silentResults += 1; runner?.sendUser("/rename")
            }
        }
        // A clean finish continues with the queue. A stop or an error leaves it alone (a stop already handed it back).
        if drainAfterStop { drainAfterStop = false; drainQueue() }
        else if !failed, !wasStopped { drainQueue() }
        if !isRunning { crewTurnEnded(failed: failed && !wasStopped, stopped: wasStopped) }
    }

    private func handleStream(_ ev: [String: Any]) {
        switch ev["type"] as? String {
        case "message_start":
            let m = ev["message"] as? [String: Any]
            if !isRunning, runner != nil { beginAutonomousTurn() }
            turnHadAssistant = true; retryNote = nil; suggestion = nil
            messages.append(ChatMessage(role: .assistant, apiID: m?["id"] as? String))
            blockMap = [:]
            if let u = m?["usage"] as? [String: Any] {
                let n = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
                    .reduce(0) { $0 + (u[$1] as? Int ?? 0) }
                if n > 0 { contextTokens = n }
            }
        case "content_block_start":
            guard let idx = ev["index"] as? Int, let cb = ev["content_block"] as? [String: Any], !messages.isEmpty else { return }
            var b: Block
            switch cb["type"] as? String {
            case "thinking": b = Block(kind: .thinking)
            case "tool_use":
                b = Block(kind: .tool)
                b.toolID = cb["id"] as? String ?? ""; b.toolName = cb["name"] as? String ?? ""
            default: b = Block(kind: .text)
            }
            messages[messages.count - 1].blocks.append(b)
            blockMap[idx] = messages[messages.count - 1].blocks.count - 1
        case "content_block_delta":
            guard let idx = ev["index"] as? Int, let bi = blockMap[idx], !messages.isEmpty,
                  let d = ev["delta"] as? [String: Any] else { return }
            let mi = messages.count - 1
            switch d["type"] as? String {
            case "text_delta": messages[mi].blocks[bi].text += d["text"] as? String ?? ""
            case "thinking_delta": messages[mi].blocks[bi].text += d["thinking"] as? String ?? ""
            case "input_json_delta": messages[mi].blocks[bi].inputJSON += d["partial_json"] as? String ?? ""
            default: break
            }
        default: break
        }
    }

    /// Final tool inputs arrive on the complete `assistant` event; replace the partial JSON we accumulated.
    private func handleAssistant(_ m: [String: Any]) {
        guard let content = m["content"] as? [[String: Any]] else { return }
        for c in content where c["type"] as? String == "tool_use" {
            guard let tid = c["id"] as? String, let input = c["input"],
                  let d = try? JSONSerialization.data(withJSONObject: input),
                  let s = String(data: d, encoding: .utf8) else { continue }
            if let (mi, bi) = find(tool: tid) { messages[mi].blocks[bi].inputJSON = s }
        }
    }

    private func handleToolResults(_ m: [String: Any]) {
        guard let content = m["content"] as? [[String: Any]] else { return }
        for c in content where c["type"] as? String == "tool_result" {
            guard let tid = c["tool_use_id"] as? String, let (mi, bi) = find(tool: tid) else { continue }
            var out = ""
            if let s = c["content"] as? String { out = s }
            else if let arr = c["content"] as? [[String: Any]] { out = arr.compactMap { $0["text"] as? String }.joined(separator: "\n") }
            messages[mi].blocks[bi].result = Limits.clip(out)
            messages[mi].blocks[bi].isError = c["is_error"] as? Bool ?? false
            if out.contains(ParallelLimits.subagentLimitMessage) { noteSubagentLimit() }
        }
    }

    private func find(tool id: String) -> (Int, Int)? {
        for mi in messages.indices.reversed() {
            if let bi = messages[mi].blocks.firstIndex(where: { $0.toolID == id }) { return (mi, bi) }
        }
        return nil
    }

    // MARK: Helpers

    static func png(_ img: NSImage, maxDim: CGFloat = 1600) -> Data? {
        let s = img.size
        guard s.width > 0, s.height > 0 else { return nil }
        let k = min(1, maxDim / max(s.width, s.height))
        let w = Int(s.width * k), h = Int(s.height * k)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    enum ExternalChoice { case fork, anyway, cancel }

    private func confirmExternal() -> ExternalChoice {
        let a = NSAlert()
        a.messageText = "This session is active in a terminal"
        a.informativeText = "Two apps writing to one session can garble it. Fork it into a new session, or send anyway."
        a.addButton(withTitle: "Fork & Continue"); a.addButton(withTitle: "Send Anyway"); a.addButton(withTitle: "Cancel")
        switch a.runModal() {
        case .alertFirstButtonReturn: return .fork
        case .alertSecondButtonReturn: return .anyway
        default: return .cancel
        }
    }
}
