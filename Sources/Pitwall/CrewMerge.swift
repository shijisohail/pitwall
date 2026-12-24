import Foundation
import AppKit

/// Bringing a worker's branch into the lead's checkout. Only ever started by the user.
enum CrewMerge {
    enum Outcome: Equatable {
        case merged(into: String, branch: String)
        case nothing
        case conflicts([String])
        case failed(String)
    }

    /// Commits what the worker left uncommitted, checks the merge in memory, and only then merges, so a conflict never
    /// touches the target checkout. Git itself refuses if the merge would overwrite uncommitted work there.
    static func merge(worktree: String, into target: String, name: String) async -> Outcome {
        await Task.detached {
            func git(_ args: [String], _ dir: String) -> (status: Int32, output: String) { Worktrees.git(args, in: dir) }
            let branch = git(["rev-parse", "--abbrev-ref", "HEAD"], worktree)
            guard branch.status == 0, branch.output != "HEAD" else { return .failed("The worker's folder isn't on a branch.") }
            let into = git(["rev-parse", "--abbrev-ref", "HEAD"], target)
            guard into.status == 0 else { return .failed(into.output) }
            if let problem = commitLeftovers(worktree, name: name) { return .failed(problem) }
            let ahead = git(["rev-list", "--count", "HEAD..\(branch.output)"], target)
            guard ahead.status == 0 else { return .failed(ahead.output) }
            if ahead.output == "0" { return .nothing }
            let trial = git(["merge-tree", "--write-tree", "--name-only", "--no-messages", "HEAD", branch.output], target)
            if trial.status == 1 { return .conflicts(trial.output.split(separator: "\n").dropFirst().map(String.init)) }
            guard trial.status == 0 else { return .failed(trial.output) }
            let m = git(["merge", "--no-ff", "-m", "Merge Pitwall worker \(name)", branch.output], target)
            return m.status == 0 ? .merged(into: into.output, branch: branch.output) : .failed(m.output)
        }.value
    }

    /// Commits what a worker left uncommitted to its own branch. Returns what went wrong, if anything.
    nonisolated static func commitLeftovers(_ worktree: String, name: String) -> String? {
        let dirty = Worktrees.git(["status", "--porcelain"], in: worktree)
        guard dirty.status == 0 else { return dirty.output }
        if dirty.output.isEmpty { return nil }
        let add = Worktrees.git(["add", "-A"], in: worktree)
        guard add.status == 0 else { return add.output }
        let commit = Worktrees.git(["commit", "-m", "Work from Pitwall worker \(name)"], in: worktree)
        return commit.status == 0 ? nil : "Couldn't commit the changes of \(name).\n\n\(commit.output)"
    }

    struct Relay: Equatable {
        var path: String
        var included: [String]
        /// Branches that didn't merge cleanly and are left to the new worker.
        var conflicting: [String]
    }

    /// A new worktree for a worker that continues others' work: it starts at the first one's branch and merges in the rest.
    static func relay(from sources: [(String, String)], name: String, leadFolder: String) async -> Result<Relay, CrewError> {
        await Task.detached {
            func git(_ args: [String], _ dir: String) -> (status: Int32, output: String) { Worktrees.git(args, in: dir) }
            var branches: [(name: String, branch: String)] = []
            for (n, dir) in sources {
                if let problem = commitLeftovers(dir, name: n) { return .failure(.init(problem)) }
                let b = git(["rev-parse", "--abbrev-ref", "HEAD"], dir)
                guard b.status == 0, b.output != "HEAD" else { return .failure(.init("The folder of \(n) isn't on a branch.")) }
                branches.append((n, b.output))
            }
            let common = git(["rev-parse", "--path-format=absolute", "--git-common-dir"], leadFolder)
            guard common.status == 0, let first = branches.first else { return .failure(.init(common.output)) }
            let path = Worktrees.path(root: (common.output as NSString).deletingLastPathComponent, name: name)
            let add = git(["worktree", "add", "-b", "worktree-" + name, path, first.branch], leadFolder)
            guard add.status == 0 else { return .failure(.init(add.output)) }
            var out = Relay(path: path, included: [first.name], conflicting: [])
            for b in branches.dropFirst() {
                if git(["merge", "--no-edit", b.branch], path).status == 0 { out.included.append(b.name) }
                else { _ = git(["merge", "--abort"], path); out.conflicting.append(b.branch) }
            }
            return .success(out)
        }.value
    }

    /// Everything a worker changed since it branched off, committed or not, new files included.
    static func diffCommand(leadFolder: String) -> String {
        """
        git status --short 2>&1; echo
        base=$(git merge-base HEAD "$(git -C \(TerminalApp.quote(leadFolder)) rev-parse HEAD)") || exit 1
        { git diff --no-color "$base"; git ls-files --others --exclude-standard -z | xargs -0 -I{} git diff --no-color --no-index -- /dev/null {}; } 2>&1 | head -6000
        """
    }
}

extension Conversation {
    /// This attempt was merged: the race is over.
    func crewWon() {
        for r in crewRivals {
            if r.isRunning { r.crewMuted = true; r.stop() }
            r.cancelCrewCheck()
            guard let store else { continue }
            Task {
                for _ in 0..<100 where r.isRunning { try? await Task.sleep(for: .milliseconds(100)) }     // archiving needs it stopped
                if !store.isArchived(r) { store.toggleArchive(r) }
            }
        }
    }

    var canMergeWorker: Bool { inWorktree && crewTask == nil && !crewBusy && !crewMerging && lead != nil }

    func mergeWorker() {
        guard canMergeWorker, let lead, let name = crew?.name else { return }
        let target = lead.cwd, source = cwd
        crewMerging = true
        Task {
            defer { self.crewMerging = false }
            let info = await Task.detached {
                (branch: Worktrees.git(["rev-parse", "--abbrev-ref", "HEAD"], in: target).output,
                 dirty: Worktrees.git(["status", "--short"], in: source).output)
            }.value
            let a = NSAlert()
            a.messageText = "Merge \(name) into \(info.branch)?"
            let files = info.dirty.split(separator: "\n")
            let before = self.crew?.after ?? []
            a.informativeText = (self.crewCheckPassed == false ? "⚠️ Its check does not pass.\n\n" : "")
                + (before.isEmpty ? "" : "Includes the work of \(before.joined(separator: ", ")).\n\n")
                + (self.crewRivals.isEmpty ? "" : "The other attempts are stopped and archived; their branches stay.\n\n")
                + (files.isEmpty ? "" : "\(files.count) uncommitted file\(files.count == 1 ? "" : "s") will be committed to the worker's branch first:\n"
                + files.prefix(12).joined(separator: "\n") + (files.count > 12 ? "\n…" : "") + "\n\n")
                + "The merge is made in \((target as NSString).abbreviatingWithTildeInPath). Nothing is pushed."
            a.addButton(withTitle: "Merge"); a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn, !self.crewBusy else { return }
            switch await CrewMerge.merge(worktree: source, into: target, name: name) {
            case .merged(let into, let branch):
                self.crewWon()
                CrewRadar.scan(lead)
                lead.note("Merged \(name) (\(branch)) into \(into)")
                lead.receive(CrewUpdate(worker: name, status: "completed", summary: "You merged \(name) into \(into)",
                                        text: "The user merged \(branch) into \(into).", wakes: false))
            case .nothing: Self.alert("Nothing to merge", "\(name) has no changes that \(info.branch) doesn't already have.")
            case .conflicts(let files):
                let b = NSAlert()
                b.messageText = "\(name) conflicts with \(info.branch)"
                b.informativeText = files.prefix(12).joined(separator: "\n") + "\n\nNothing was merged. The lead can have the worker resolve this in its own branch."
                b.addButton(withTitle: "Ask the Lead"); b.addButton(withTitle: "Cancel")
                guard b.runModal() == .alertFirstButtonReturn else { return }
                let text = "Merging worker \(name) into \(info.branch) conflicts in:\n\(files.joined(separator: "\n"))\n\n"
                    + "The user asks you to have \(name) merge \(info.branch) into its own branch, resolve the conflicts, verify, and report back."
                if lead.isRunning { lead.enqueue(text) } else { lead.send(text) }
            case .failed(let why): Self.alert("Couldn't merge \(name)", Limits.clip(why, to: 1_500))
            }
        }
    }
}
