import Foundation

// What happens between a worker's turns: checks Pitwall runs itself, workers that wait for others, and races.

extension Crew {
    /// How often a worker is sent back to fix a failing check before the lead hears about it.
    static let maxCheckRetries = 2
    static let checkTimeout: Double = 600
    static let fromCheck = "From Pitwall (automatic check):\n\n"

    /// A worker says it isn't done by starting a line of its report with BLOCKED:
    static func isBlocked(_ report: String) -> Bool {
        report.split(separator: "\n").contains {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: " *#>-_`\t")).hasPrefix("BLOCKED:")
        }
    }
}

extension Conversation {
    /// Doing something, or about to: a turn, Pitwall's check of its work, or its worktree being prepared.
    var crewBusy: Bool { isRunning || crewChecking || crewStarting }

    /// Its work can be handed on or merged without a second look from the lead.
    var crewReady: Bool { crewOutcome == .done && !crewBusy && crewCheckPassed != false }

    // MARK: Checks

    /// Runs the check the user approved with the worker, in the worker's folder. The agent's own word is not used.
    func runCrewCheck(_ command: String) {
        crewChecking = true; crewCheckPassed = nil
        crewCheckRun += 1
        let run = crewCheckRun
        Task { [weak self] in
            guard let self else { return }
            // A turn that changed nothing (an answer to a question) has nothing to check.
            if inWorktree, let l = lead, let s = await CrewRadar.snapshot(of: cwd, against: l.cwd) {
                guard run == crewCheckRun else { return }
                crewSnapshot = s
                if s.files.isEmpty { crewChecking = false; crewDelivered(note: "Nothing was changed, so the check did not run."); return }
            }
            guard run == crewCheckRun else { return }
            let shell = runCard(command, in: cwd) { [weak self] output, status, stopped in
                guard let self, run == self.crewCheckRun else { return }     // a new turn began; it gets its own check
                self.crewChecking = false
                self.crewCheckEnded(command, output: output, status: status, stopped: stopped)
            }
            Task { [weak shell] in
                try? await Task.sleep(for: .seconds(Crew.checkTimeout))
                shell?.stop()
            }
        }
    }

    func crewCheckEnded(_ command: String, output: String, status: Int32, stopped: Bool) {
        if stopped { crewCheckPassed = false; crewDelivered(note: "The check `\(command)` was stopped or timed out."); return }
        if status == 0 { crewCheckPassed = true; crewDelivered(note: "Pitwall ran `\(command)` itself: it passed."); return }
        crewCheckPassed = false
        let tail = String(output.suffix(4_000))
        guard crewCheckTries < Crew.maxCheckRetries else {
            crewDelivered(note: "Pitwall ran `\(command)` itself: it still FAILS (exit \(status)) after \(crewCheckTries) attempts to fix it. End of the output:\n\(tail)")
            return
        }
        crewCheckTries += 1
        transmit(Crew.fromCheck + "`\(command)` failed with exit status \(status) in your folder. Fix the cause, don't weaken the check. End of its output:\n\n\(tail)")
        if !isRunning { crewOutcome = .failed; crewDelivered(note: "The check failed and the worker could not be restarted.") }
    }

    func cancelCrewCheck() {
        guard crewChecking else { return }
        crewChecking = false; crewCheckRun += 1
        stopAllShells()
    }

    // MARK: Reports

    /// The worker's part is over for now: tell the lead, and let whatever waited for it go ahead.
    func crewDelivered(note: String = "") {
        guard let role = crew, !role.isLead else { return }
        let rivals = crewRivals
        let last = !rivals.contains { $0.crewBusy }
        let how = switch crewOutcome { case .failed: "failed"; case .blocked: "needs a decision"; default: "reported back" }
        var text = "Report from worker \(role.name) (written by the worker, not the user):\n\n" + crewReport
        if !note.isEmpty { text += "\n\n---\n" + note }
        if !rivals.isEmpty, last { text += "\n\n---\nEvery attempt in this race has ended. Compare them for the user; they pick the winner in Pitwall (Compare)." }
        lead?.receive(CrewUpdate(worker: role.name, status: crewOutcome == .failed ? "failed" : "completed", summary: "\(role.name) \(how)",
                                 text: text, wakes: rivals.isEmpty || last || crewOutcome == .blocked))
        crewSettled()
    }

    func crewSettled() {
        guard let l = lead, let store else { return }
        store.startWaitingWorkers(of: l)
        CrewRadar.scan(l)
    }

    /// The other attempts at the same job.
    var crewRivals: [Conversation] {
        guard let race = crew?.race, let l = lead, let store else { return [] }
        return store.workers(of: l).filter { $0.id != id && $0.crew?.race == race && !store.isArchived($0) }
    }

    /// Time spent working, the current turn included.
    func crewElapsed(at now: Date = Date()) -> TimeInterval { crewSeconds + (crewBegan.map { now.timeIntervalSince($0) } ?? 0) }
}

extension Store {
    /// Starts every waiting worker whose predecessors are finished, as far as the limit allows.
    func startWaitingWorkers(of lead: Conversation) {
        let team = workers(of: lead)
        for w in team where w.crewTask != nil && !w.crewStarting {
            let before = (w.crew?.after ?? []).compactMap { n in team.first { $0.crew?.name == n } }
            guard before.allSatisfy(\.crewReady) else { continue }
            guard team.filter(\.crewBusy).count < Crew.maxWorking else { return }
            w.crewStarting = true
            Task { await start(w, after: before, lead: lead) }
        }
    }

    private func start(_ w: Conversation, after before: [Conversation], lead: Conversation) async {
        var intro = before.isEmpty ? "" : "You continue from other workers' finished work.\n"
        if let name = w.worktreeName {
            let sources = before.filter { $0.inWorktree && FileManager.default.fileExists(atPath: $0.cwd) }.map { ($0.crew!.name, $0.cwd) }
            if !sources.isEmpty {
                switch await CrewMerge.relay(from: sources, name: name, leadFolder: lead.cwd) {
                case .failure(let e):
                    w.crewStarting = false; w.crewTask = nil; w.crewOutcome = .failed
                    w.fail("Couldn't prepare this worker's folder. \(e.message)")
                    w.crewDelivered()
                    return
                case .success(let r):
                    w.cwd = r.path; w.worktreeName = nil
                    intro += "Your branch already contains the work of: \(r.included.joined(separator: ", ")).\n"
                    if !r.conflicting.isEmpty {
                        intro += "These branches conflicted and are NOT in it. Merge each with git first and resolve the conflicts: \(r.conflicting.joined(separator: ", ")).\n"
                    }
                }
            }
        }
        for b in before { intro += "\nReport from \(b.crew!.name):\n\(Limits.clip(b.crewReport, to: 3_000))\n" }
        guard let task = w.crewTask else { w.crewStarting = false; return }       // cancelled meanwhile
        w.crewTask = nil; w.crewStarting = false
        w.transmit(Crew.fromLead + (intro.isEmpty ? "" : intro + "\n---\n\nYour task:\n\n") + task)
        if !w.isRunning { w.crewOutcome = .failed; w.crewDelivered() }
    }

    /// Drops a worker that never started.
    func cancelWaiting(_ w: Conversation, byUser: Bool) {
        guard w.crewTask != nil, !w.crewStarting, let role = w.crew else { return }
        let l = w.lead
        w.crewTask = nil
        if tabs.contains(w.id) { closeTab(w.id) }
        if selection == w.id { selection = l?.id }
        if SidePane.shared.id == w.id { SidePane.shared.close() }
        conversations.removeAll { $0.id == w.id }
        if byUser { l?.receive(CrewUpdate(worker: role.name, status: "stopped", summary: "You cancelled \(role.name)",
                                          text: "The user cancelled this worker before it started.", wakes: false)) }
    }
}
