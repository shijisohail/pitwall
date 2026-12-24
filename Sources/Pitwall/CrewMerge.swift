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
            let dirty = git(["status", "--porcelain"], worktree)
            guard dirty.status == 0 else { return .failed(dirty.output) }
            if !dirty.output.isEmpty {
                let add = git(["add", "-A"], worktree)
                guard add.status == 0 else { return .failed(add.output) }
                let commit = git(["commit", "-m", "Work from Pitwall worker \(name)"], worktree)
                guard commit.status == 0 else { return .failed("Couldn't commit the worker's changes.\n\n\(commit.output)") }
            }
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
    var canMergeWorker: Bool { inWorktree && !isRunning && !crewMerging && lead != nil }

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
            a.informativeText = (files.isEmpty ? "" : "\(files.count) uncommitted file\(files.count == 1 ? "" : "s") will be committed to the worker's branch first:\n"
                + files.prefix(12).joined(separator: "\n") + (files.count > 12 ? "\n…" : "") + "\n\n")
                + "The merge is made in \((target as NSString).abbreviatingWithTildeInPath). Nothing is pushed."
            a.addButton(withTitle: "Merge"); a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn, !self.isRunning else { return }
            switch await CrewMerge.merge(worktree: source, into: target, name: name) {
            case .merged(let into, let branch):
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
