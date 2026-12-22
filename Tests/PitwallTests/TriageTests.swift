import Testing
import Foundation
@testable import Pitwall

/// Acknowledge / hold / snooze, the unread marker, and the Last Turn change scope.
@MainActor @Suite struct TriageTests {
    private func triage() -> Triage {
        let d = UserDefaults(suiteName: "pitwall.triage.\(UUID().uuidString)")!
        return Triage(defaults: d)
    }
    private func convo() -> Conversation { Conversation(cwd: "/tmp") }
    private func approval() -> Approval { Approval(id: "a1", kind: .tool, tool: "Bash", input: [:], detail: nil, reason: nil, suggestions: []) }

    @Test func nothingNeedsAttentionByDefault() {
        #expect(!triage().needsAttention(convo()))
    }

    @Test func anApprovalNeedsAttention() {
        let t = triage(), c = convo(); c.approvals = [approval()]
        #expect(t.needsAttention(c))
    }

    @Test func holdHidesAnApprovalUntilReturned() {
        let t = triage(), c = convo(); c.approvals = [approval()]
        t.hold(c)
        #expect(t.isHeld(c)); #expect(!t.needsAttention(c))
        t.returnToInbox(c)
        #expect(!t.isHeld(c)); #expect(t.needsAttention(c))
    }

    @Test func acknowledgeClearsUntilNewActivity() {
        let t = triage(), c = convo(); c.approvals = [approval()]
        c.updatedAt = Date().addingTimeInterval(-60)
        t.acknowledge(c)
        #expect(t.isAcknowledged(c)); #expect(!t.needsAttention(c))
        c.updatedAt = Date().addingTimeInterval(60)          // something new happened
        #expect(!t.isAcknowledged(c)); #expect(t.needsAttention(c))
    }

    @Test func aSnoozeEndsOnItsOwn() {
        let t = triage(), c = convo()
        t.snooze(c, until: Date().addingTimeInterval(-1), wakeOnActivity: false)
        #expect(!t.isHeld(c))
    }

    @Test func snoozeUntilActivityWakesOnNewActivity() {
        let t = triage(), c = convo()
        c.updatedAt = Date().addingTimeInterval(-60)
        t.snooze(c, until: Date().addingTimeInterval(86_400), wakeOnActivity: true)
        #expect(t.isHeld(c))
        c.updatedAt = Date().addingTimeInterval(60)
        #expect(!t.isHeld(c))
    }

    @Test func aSnoozeWithoutWakeIgnoresActivity() {
        let t = triage(), c = convo()
        t.snooze(c, until: Date().addingTimeInterval(86_400), wakeOnActivity: false)
        c.updatedAt = Date().addingTimeInterval(60)
        #expect(t.isHeld(c))
    }

    @Test func aFinishedTurnNobodyWatchedIsUnreadUntilSeen() {
        let t = triage(), c = convo()
        t.noteFinished(c)
        #expect(t.needsAttention(c))
        t.markSeen(c)
        #expect(!t.needsAttention(c))
    }

    @Test func aStoppedTurnIsNotUnread() {
        let t = triage(), c = convo(); c.stopRequested = true
        t.noteFinished(c)
        #expect(!t.needsAttention(c))
    }

    @Test func startingANewTurnClearsUnread() {
        let t = triage(), c = convo()
        t.noteFinished(c); t.noteStarted(c)
        #expect(!t.needsAttention(c))
    }

    @Test func choicesSurviveARelaunch() {
        let d = UserDefaults(suiteName: "pitwall.triage.\(UUID().uuidString)")!
        let c = convo()
        Triage(defaults: d).hold(c)
        #expect(Triage(defaults: d).isHeld(c))
    }

    @Test func lastTurnKeepsOnlyTheLatestPromptsEdits() {
        let c = convo()
        func user(_ t: String) -> ChatMessage { ChatMessage(role: .user, blocks: [Block(kind: .text, text: t)]) }
        func edit(_ path: String) -> ChatMessage {
            ChatMessage(role: .assistant, blocks: [Block(kind: .tool, toolName: "Write", inputJSON: "{\"file_path\":\"\(path)\",\"content\":\"x\"}", result: "ok")])
        }
        c.messages = [user("one"), edit("/a.txt"), user("two"), edit("/b.txt")]
        #expect(c.fileChanges().map(\.path) == ["/a.txt", "/b.txt"])
        #expect(c.fileChanges(scope: .session).count == 2)
        #expect(c.fileChanges(scope: .lastTurn).map(\.path) == ["/b.txt"])
    }
}
