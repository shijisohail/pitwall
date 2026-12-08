import Testing
import Foundation
@testable import Pitwall

private func tool(_ name: String, result: String? = "ok") -> Block {
    var b = Block(kind: .tool); b.toolName = name; b.toolID = UUID().uuidString; b.result = result; return b
}
private func text(_ s: String) -> Block { Block(kind: .text, text: s) }
private func assistant(_ blocks: [Block]) -> ChatMessage { ChatMessage(role: .assistant, blocks: blocks) }
private func user(_ s: String, uuid: String? = nil) -> ChatMessage { ChatMessage(role: .user, blocks: [text(s)], uuid: uuid) }

@Suite struct TranscriptModeTests {
    @Test func normalFoldsQuietToolsAcrossMessages() {
        let msgs = [user("go"), assistant([text("Looking"), tool("Read")]), assistant([tool("Grep")]), assistant([tool("Bash"), text("Done")])]
        let items = Transcript.items(msgs, mode: .normal)
        #expect(items.count == 4)        // user, "Looking", [Read, Grep, Bash], "Done"
        guard case .tools(_, let blocks) = items[2] else { Issue.record("expected a tool run"); return }
        #expect(blocks.map(\.toolName) == ["Read", "Grep", "Bash"])
    }

    @Test func editsStayVisibleAndSplitARun() {
        let msgs = [assistant([tool("Read"), tool("Edit"), tool("Read")])]
        let items = Transcript.items(msgs, mode: .normal)
        #expect(items.count == 3)
        guard case .message(let m) = items[1] else { Issue.record("edit should be a message row"); return }
        #expect(m.blocks.first?.toolName == "Edit")
    }

    @Test func verboseKeepsEveryBlockInPlace() {
        let msgs = [assistant([Block(kind: .thinking, text: "hm"), tool("Read"), tool("Grep")])]
        let items = Transcript.items(msgs, mode: .verbose)
        #expect(items.count == 1)
        guard case .message(let m) = items[0] else { Issue.record(); return }
        #expect(m.blocks.count == 3)
    }

    @Test func thinkingOnlyShowsOutsideNormal() {
        let msgs = [assistant([Block(kind: .thinking, text: "hm"), text("hi")])]
        guard case .message(let n) = Transcript.items(msgs, mode: .normal)[0],
              case .message(let t) = Transcript.items(msgs, mode: .thinking)[0] else { Issue.record(); return }
        #expect(n.blocks.map(\.kind) == [.text])
        #expect(t.blocks.map(\.kind) == [.thinking, .text])
    }

    @Test func rowIDsAreStableAndUnique() {
        let msgs = [assistant([text("a"), tool("Read"), text("b")])]
        let ids = Transcript.items(msgs, mode: .normal).map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids == Transcript.items(msgs, mode: .normal).map(\.id))
    }

    @Test func summaryCountsByKindMostFirst() {
        #expect(Transcript.summary([tool("Read"), tool("Read"), tool("Bash"), tool("Grep"), tool("Read")]) == "Read 3 files, ran 1 command, searched once")
        #expect(Transcript.summary([tool("mcp__slack__send"), tool("WebSearch")]) == "Made 1 connector call, searched the web")
    }

    @Test func modesCycle() {
        #expect(TranscriptMode.normal.next == .thinking)
        #expect(TranscriptMode.verbose.next == .normal)
    }
}

@Suite struct RoutineScheduleTests {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func d(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func dailyIsTheNextOccurrenceOfTheTime() {
        let r = Routine(prompt: "x", folder: "/tmp", cadence: .daily, hour: 9, minute: 30)
        #expect(r.nextRun(after: d("2026-12-07T08:00:00Z"), calendar: utc) == d("2026-12-07T09:30:00Z"))
        #expect(r.nextRun(after: d("2026-12-07T10:00:00Z"), calendar: utc) == d("2026-12-08T09:30:00Z"))
    }

    @Test func weekdaysSkipTheWeekend() {
        let r = Routine(prompt: "x", folder: "/tmp", cadence: .weekdays, hour: 9)
        // Friday 4 December 2026, after 09:00: the next weekday run is Monday the 7th.
        #expect(r.nextRun(after: d("2026-12-04T10:00:00Z"), calendar: utc) == d("2026-12-07T09:00:00Z"))
    }

    @Test func weeklyLandsOnItsDay() {
        let r = Routine(prompt: "x", folder: "/tmp", cadence: .weekly, hour: 10, weekday: 2)        // Mondays
        let n = r.nextRun(after: d("2026-12-08T12:00:00Z"), calendar: utc)!
        #expect(utc.component(.weekday, from: n) == 2)
        #expect(n == d("2026-12-14T10:00:00Z"))
    }

    @Test func intervalHasAFloorAndManualNeverRuns() {
        let start = d("2026-12-07T08:00:00Z")
        #expect(Routine(prompt: "x", folder: "/tmp", cadence: .interval, intervalMinutes: 1).nextRun(after: start) == start.addingTimeInterval(600))
        #expect(Routine(prompt: "x", folder: "/tmp", cadence: .manual).nextRun(after: start) == nil)
    }

    @Test func scheduleTextReads() {
        #expect(Routine(cadence: .weekdays, hour: 9, minute: 5).scheduleText == "Weekdays at 09:05")
        #expect(Routine(cadence: .interval, intervalMinutes: 120).scheduleText == "Every 2 h")
        #expect(Routine(cadence: .interval, intervalMinutes: 30).scheduleText == "Every 30 min")
    }

    @Test func aRoutineNeedsAPromptAndAFolder() {
        #expect(!Routine(prompt: "  ", folder: "/tmp").isValid)
        #expect(!Routine(prompt: "go", folder: "").isValid)
        #expect(Routine(prompt: "go", folder: "/tmp").isValid)
    }
}

@MainActor @Suite struct RoutineRunnerTests {
    private func make(_ r: Routine) -> (Routines, () -> [String]) {
        let rs = Routines(file: nil)
        nonisolated(unsafe) var started: [String] = []
        rs.launcher = { r in started.append(r.id); return "conv-\(started.count)" }
        rs.save(r)
        return (rs, { started })
    }

    @Test func aDueRoutineRunsOnce() {
        let now = Date()
        var r = Routine(prompt: "go", folder: "/tmp", cadence: .interval, intervalMinutes: 60)
        let (rs, started) = make(r)
        r = rs.all[0]
        rs.update(r.id) { $0.anchor = now.addingTimeInterval(-3_660) }       // due a minute ago
        rs.tick(now: now)
        #expect(started() == [r.id])
        #expect(rs.all[0].lastConversation == "conv-1"); #expect(rs.all[0].runCount == 1)
        rs.tick(now: now.addingTimeInterval(30))
        #expect(started().count == 1)
    }

    @Test func aLongMissedRunIsSkippedNotCaughtUp() {
        let now = Date()
        let (rs, started) = make(Routine(prompt: "go", folder: "/tmp", cadence: .interval, intervalMinutes: 60))
        rs.update(rs.all[0].id) { $0.anchor = now.addingTimeInterval(-36_000) }
        rs.tick(now: now)
        #expect(started().isEmpty)
        #expect(rs.all[0].anchor == now)
    }

    @Test func aRunNeverStartsWhileThePreviousOneWorks() {
        let now = Date()
        let (rs, started) = make(Routine(prompt: "go", folder: "/tmp", cadence: .interval, intervalMinutes: 60))
        rs.isWorking = { _ in true }
        rs.update(rs.all[0].id) { $0.anchor = now.addingTimeInterval(-3_660); $0.lastConversation = "busy" }
        rs.tick(now: now)
        #expect(started().isEmpty)
    }

    @Test func pausedAndManualRoutinesDontRunOnTheClock() {
        let now = Date()
        let (rs, started) = make(Routine(prompt: "go", folder: "/tmp", cadence: .manual))
        rs.save(Routine(prompt: "b", folder: "/tmp", cadence: .interval, intervalMinutes: 60, enabled: false, anchor: now.addingTimeInterval(-3_660)))
        rs.tick(now: now)
        #expect(started().isEmpty)
        rs.run(rs.all[0].id)
        #expect(started().count == 1)
    }

    @Test func routinesSurviveARelaunch() throws {
        try withTempDir { dir in
            let f = dir.appendingPathComponent("routines.json")
            let a = Routines(file: f)
            a.save(Routine(name: "Brief", prompt: "go", folder: "/tmp", cadence: .weekdays, hour: 8, permission: .plan))
            let b = Routines(file: f)
            #expect(b.all.count == 1)
            #expect(b.all[0].name == "Brief"); #expect(b.all[0].permission == .plan); #expect(b.all[0].cadence == .weekdays)
        }
    }
}

@Suite struct ReviewCommentTests {
    @Test func commentsBecomeOneNumberedMessage() {
        let m = ReviewComment.message([
            ReviewComment(path: "/repo/src/a.swift", line: "  let x = 1", text: "Use a constant"),
            ReviewComment(path: "/repo/README.md", line: "", text: "Mention the flag"),
            ReviewComment(path: "/repo/b.swift", line: "old()", removed: true, text: "Keep this"),
        ], cwd: "/repo")
        #expect(m.contains("1. `src/a.swift`, on `let x = 1`: Use a constant"))
        #expect(m.contains("2. `README.md`: Mention the flag"))
        #expect(m.contains("3. `b.swift`, on the removed line `old()`: Keep this"))
    }
}

@Suite struct CLIFlagTests {
    @Test func longOptionsAreReadFromHelp() {
        let help = """
          -p, --print                 Print response
          --prompt-suggestions [value]  Enable prompt suggestions
          --resume-session-at <message id>
          Use --no-session-persistence with --print
        """
        let f = ClaudeRunner.parseFlags(help)
        #expect(f.contains("--prompt-suggestions")); #expect(f.contains("--resume-session-at"))
        #expect(f.contains("--no-session-persistence")); #expect(f.contains("--print"))
        #expect(!f.contains("-p"))
    }
}

@MainActor @Suite struct Pitwall2ConversationTests {
    private func make() -> (Store, Conversation) {
        let s = makeStore()
        let c = Conversation(cwd: "/tmp"); c.store = s
        s.conversations.append(c)
        return (s, c)
    }

    @Test func aSuggestionShowsOnlyWhileIdleAndGoesWhenATurnStarts() {
        let (_, c) = make()
        c.isRunning = true
        c.handle(["type": "prompt_suggestion", "suggestion": "run the tests"])
        #expect(c.suggestion == nil)
        c.isRunning = false
        c.handle(["type": "prompt_suggestion", "suggestion": "  run the tests \n"])
        #expect(c.suggestion == "run the tests")
        c.isRunning = true
        c.handle(["type": "stream_event", "event": ["type": "message_start", "message": ["id": "m1"]], "parent_tool_use_id": NSNull()])
        #expect(c.suggestion == nil)
    }

    @Test func theReplayedPromptGivesItsUUID() {
        let (_, c) = make()
        c.messages = [user("first", uuid: "u1"), assistant([text("ok")]), user("fix the bug")]
        c.handle(["type": "user", "isReplay": true, "uuid": "u2", "message": ["role": "user", "content": "fix the bug"]])
        #expect(c.messages[2].uuid == "u2")
        #expect(c.messages[0].uuid == "u1")
    }

    @Test func aReplayOfSomethingElseIsIgnored() {
        let (_, c) = make()
        c.messages = [user("fix the bug")]
        c.handle(["type": "user", "isReplay": true, "uuid": "u9", "message": ["role": "user", "content": "/rename"]])
        #expect(c.messages[0].uuid == nil)
        #expect(c.messages.count == 1)
    }

    @Test func onlySavedPromptsCanBeRewound() {
        let (_, c) = make()
        let m = user("x", uuid: "u1")
        #expect(!c.canRewind(m))            // no session yet
        c.sessionID = "s1"
        #expect(c.canRewind(m))
        #expect(!c.canRewind(user("y")))   // no uuid
        c.isRunning = true
        #expect(!c.canRewind(m))
    }

    @Test func aBranchResumesAtTheParentAndKeepsEarlierMessages() {
        let (s, c) = make()
        c.sessionID = "s1"
        c.messages = [user("a", uuid: "u1"), assistant([text("ok")]), user("b", uuid: "u2")]
        let n = s.fork(c, from: "s1", at: "p2", keeping: 2)
        #expect(n.messages.count == 2)
        let o = n.launchOptions()
        #expect(o.resume == "s1"); #expect(o.fork); #expect(o.resumeAt == "p2")
        #expect(c.launchOptions().resumeAt == nil)
    }
}

@Suite struct TranscriptUUIDTests {
    @Test func userMessagesKeepTheirUUID() {
        let p = TranscriptParser()
        p.consume(Data(jsonl(["type": "user", "uuid": "u1", "message": ["role": "user", "content": "hello"]]).utf8))
        #expect(p.messages.first?.uuid == "u1")
    }

    @Test func parentUUIDIsFoundInTheFile() throws {
        try withTempDir { dir in
            let f = dir.appendingPathComponent("s.jsonl")
            let lines = jsonl(["type": "user", "uuid": "u1", "parentUuid": NSNull(), "message": ["role": "user", "content": "a"]])
                + jsonl(["type": "assistant", "uuid": "a1", "parentUuid": "u1", "message": ["id": "m", "role": "assistant", "content": []]])
                + jsonl(["type": "user", "uuid": "u2", "parentUuid": "a1", "message": ["role": "user", "content": "b"]])
            try lines.write(to: f, atomically: true, encoding: .utf8)
            #expect(History.parentUUID(of: "u2", path: f.path) == .some("a1"))
            #expect(History.parentUUID(of: "u1", path: f.path) == .some(nil))
            #expect(History.parentUUID(of: "nope", path: f.path) == nil)
        }
    }
}

@MainActor @Suite struct ArchiveTests {
    @Test func archivedSessionsLeaveTheListButSearchFindsThem() {
        let s = makeStore()
        s.workspace = ["/tmp/proj"]
        let c = Conversation(cwd: "/tmp/proj"); c.store = s; c.title = "Old work"
        c.messages = [user("hi")]
        s.conversations.append(c); s.tabs = [c.id]
        s.toggleArchive(c)
        #expect(s.isArchived(c))
        #expect(!s.tabs.contains(c.id))
        #expect(!s.filtered.contains { $0.id == c.id })
        #expect(s.search("old").contains { $0.id == c.id })
        s.showArchived = true
        #expect(s.filtered.contains { $0.id == c.id })
        s.toggleArchive(c)
        #expect(!s.isArchived(c))
    }

    @Test func aWorkingSessionCantBeArchived() {
        let s = makeStore()
        let c = Conversation(cwd: "/tmp"); c.store = s; c.isRunning = true
        s.conversations.append(c)
        s.toggleArchive(c)
        #expect(!s.isArchived(c))
    }
}
