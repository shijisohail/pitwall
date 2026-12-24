import Foundation

/// A worker's folder as it is right now, committed or not.
struct CrewSnapshot: Equatable {
    /// A throwaway commit object on no branch; git cleans it up by itself.
    var commit: String
    var files: [String] = []
    var added = 0
    var removed = 0
}

/// Two workers whose changes would not merge together.
struct CrewConflict: Equatable, Identifiable {
    var a: String
    var b: String
    var files: [String]
    var id: String { a + "\u{0}" + b }
}

/// Finds merge conflicts between workers while they are still working. Each folder is recorded as a commit object through
/// a temporary index, so neither the worker's files nor its index are touched, and `git merge-tree` tries the pairs in memory.
@MainActor
enum CrewRadar {
    nonisolated private static let mark = "PITWALL-SNAPSHOT "

    static func snapshot(of dir: String, against leadFolder: String) async -> CrewSnapshot? {
        // Fixed names and dates: an unchanged folder always gives the same commit id.
        let script = """
        export GIT_OPTIONAL_LOCKS=0 GIT_AUTHOR_NAME=Pitwall GIT_AUTHOR_EMAIL=pitwall@localhost GIT_COMMITTER_NAME=Pitwall GIT_COMMITTER_EMAIL=pitwall@localhost
        export GIT_AUTHOR_DATE='2000-01-01T00:00:00Z' GIT_COMMITTER_DATE='2000-01-01T00:00:00Z'
        idx=$(mktemp) || exit 1
        cp "$(git rev-parse --git-path index)" "$idx" || { rm -f "$idx"; exit 1; }
        GIT_INDEX_FILE="$idx" git add -A 2>/dev/null
        tree=$(GIT_INDEX_FILE="$idx" git write-tree 2>/dev/null); rm -f "$idx"
        [ -n "$tree" ] || exit 1
        snap=$(git commit-tree "$tree" -p HEAD -m 'Pitwall snapshot') || exit 1
        base=$(git merge-base HEAD "$(git -C \(TerminalApp.quote(leadFolder)) rev-parse HEAD)") || exit 1
        echo "\(mark)$snap"
        git -c core.quotepath=off diff --no-ext-diff --no-renames --numstat "$base" "$snap"
        """
        let (out, code) = await Shell.run(script, cwd: dir, timeout: 30)
        return code == 0 ? parse(out) : nil
    }

    nonisolated static func parse(_ out: String) -> CrewSnapshot? {
        let lines = out.components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { $0.hasPrefix(mark) }) else { return nil }
        var s = CrewSnapshot(commit: String(lines[i].dropFirst(mark.count)))
        for l in lines[(i + 1)...] {
            let f = l.split(separator: "\t", maxSplits: 2).map(String.init)
            guard f.count == 3 else { continue }
            s.added += Int(f[0]) ?? 0; s.removed += Int(f[1]) ?? 0; s.files.append(f[2])
        }
        return s
    }

    /// Looks at the whole team once. Calls while a look is under way are dropped; the next one catches up.
    static func scan(_ lead: Conversation) {
        guard !lead.crewScanning, let store = lead.store else { return }
        let team = store.workers(of: lead).filter { $0.inWorktree && !store.isArchived($0) && FileManager.default.fileExists(atPath: $0.cwd) }
        guard !team.isEmpty else { if !lead.crewConflicts.isEmpty { lead.crewConflicts = [] }; return }
        lead.crewScanning = true
        Task {
            defer { lead.crewScanning = false }
            let folder = lead.cwd
            await withTaskGroup(of: (String, CrewSnapshot?).self) { g in
                for w in team { let id = w.id, dir = w.cwd; g.addTask { (id, await snapshot(of: dir, against: folder)) } }
                for await (id, s) in g {
                    if let s, let w = team.first(where: { $0.id == id }), w.crewSnapshot != s { w.crewSnapshot = s }
                }
            }
            var found: [CrewConflict] = []
            for (i, a) in team.enumerated() {
                for b in team[(i + 1)...] where !related(a, b, in: team) {
                    guard let sa = a.crewSnapshot, let sb = b.crewSnapshot, !Set(sa.files).isDisjoint(with: sb.files) else { continue }
                    let r = await Task.detached {
                        Worktrees.git(["merge-tree", "--write-tree", "--name-only", "--no-messages", sa.commit, sb.commit], in: folder)
                    }.value
                    if r.status == 1 { found.append(CrewConflict(a: a.crew!.name, b: b.crew!.name, files: r.output.split(separator: "\n").dropFirst().map(String.init))) }
                }
            }
            let more = store.workers(of: lead).contains { $0.crewBusy || $0.crewTask != nil }      // then a report will carry it
            let known = Set(lead.crewConflicts.map(\.id))
            if lead.crewConflicts != found { lead.crewConflicts = found }
            for c in found where !known.contains(c.id) {
                lead.receive(CrewUpdate(worker: c.a, status: "warning", summary: "\(c.a) and \(c.b) are changing the same lines",
                    text: "Pitwall tried merging the current state of \(c.a) and \(c.b): they conflict in \(c.files.joined(separator: ", ")). "
                        + "Consider telling one of them to stay out of those files, or tell the user which to merge first.", wakes: !more))
            }
        }
    }

    /// Rivals in a race are meant to differ, and a worker that continues another's work contains it.
    static func related(_ a: Conversation, _ b: Conversation, in team: [Conversation]) -> Bool {
        if let r = a.crew?.race, r == b.crew?.race { return true }
        func ancestors(_ c: Conversation, _ seen: inout Set<String>) {
            for n in c.crew?.after ?? [] where seen.insert(n).inserted {
                if let w = team.first(where: { $0.crew?.name == n }) { ancestors(w, &seen) }
            }
        }
        var ofA = Set<String>(), ofB = Set<String>()
        ancestors(a, &ofA); ancestors(b, &ofB)
        return ofA.contains(b.crew!.name) || ofB.contains(a.crew!.name)
    }
}
