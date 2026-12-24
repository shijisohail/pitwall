import SwiftUI
import Observation

/// What the user decided about a session's current activity, modelled on the VS Code Agents window's Inbox.
enum TriageState: Codable, Equatable {
    /// Activity up to this moment is handled. New activity (a later `updatedAt`) clears it.
    case acknowledged(Date)
    /// Stays on hold until the user returns it to the inbox.
    case hold
    /// On hold until `until`. With `wake` set it also returns early on activity newer than that date.
    case snoozed(until: Date, wake: Date?)
}

/// Acknowledge / hold / snooze choices, the "finished while you were away" marker, and the count behind the Dock badge.
@MainActor @Observable
final class Triage {
    static let shared = Triage()

    private(set) var states: [String: TriageState] = [:]
    /// Sessions that finished a turn while you weren't looking at them. Lives for this launch only, so old history never badges.
    private(set) var unread: Set<String> = []
    /// Ticks every 30 s so a snooze that runs out moves its card back without anything else changing.
    private(set) var now = Date()

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var timer: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let d = defaults.data(forKey: "triage"), let s = try? JSONDecoder().decode([String: TriageState].self, from: d) { states = s }
    }

    func startClock() {
        guard timer == nil else { return }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                self?.now = Date()
            }
        }
    }

    private func save() {
        // Drop snoozes that ended long ago so the stored map doesn't grow forever.
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        states = states.filter { if case .snoozed(let until, _) = $0.value { return until > cutoff } else { return true } }
        if let d = try? JSONEncoder().encode(states) { defaults.set(d, forKey: "triage") }
    }

    private func key(_ c: Conversation) -> String { c.sessionID ?? c.id }
    func state(_ c: Conversation) -> TriageState? { states[c.id] ?? c.sessionID.flatMap { states[$0] } }

    // MARK: Queries

    func isHeld(_ c: Conversation) -> Bool {
        switch state(c) {
        case .hold: return true
        case .snoozed(let until, let wake):
            if now >= until { return false }
            if let wake, c.updatedAt > wake { return false }      // "until new activity"
            return true
        default: return false
        }
    }

    func isAcknowledged(_ c: Conversation) -> Bool {
        if case .acknowledged(let d) = state(c) { return c.updatedAt <= d }
        return false
    }

    /// A question or approval to answer, or a finished result nobody has looked at, and not set aside.
    func needsAttention(_ c: Conversation) -> Bool {
        guard !c.approvals.isEmpty || unread.contains(c.id) else { return false }
        return !isHeld(c) && !isAcknowledged(c)
    }

    // MARK: Actions

    func acknowledge(_ c: Conversation) { states[key(c)] = .acknowledged(Date()); unread.remove(c.id); save() }
    func hold(_ c: Conversation) { states[key(c)] = .hold; save() }
    func snooze(_ c: Conversation, until: Date, wakeOnActivity: Bool) {
        states[key(c)] = .snoozed(until: until, wake: wakeOnActivity ? Date() : nil); save()
    }
    func returnToInbox(_ c: Conversation) {
        states.removeValue(forKey: c.id); if let s = c.sessionID { states.removeValue(forKey: s) }; save()
    }

    // MARK: Unread

    /// A turn ended. It only counts if you weren't already watching that chat in the foreground, and didn't stop it yourself.
    func noteFinished(_ c: Conversation) {
        if c.crewQuiet { return }       // its lead reads the result
        let store = Store.shared
        let watching = (NSApp?.isActive ?? false) && !store.showBoard && store.selection == c.id
        if !watching && !c.stopRequested { unread.insert(c.id) }
    }
    func noteStarted(_ c: Conversation) { unread.remove(c.id) }
    func markSeen(_ c: Conversation) { unread.remove(c.id) }

    /// After you answer an approval: if another session is waiting, go to it (when the setting is on).
    func afterAnswer(_ c: Conversation) {
        let store = Store.shared
        guard AppSettings.shared.autoAdvance, c.approvals.isEmpty, !store.showBoard, store.selection == c.id,
              let next = store.attention.first(where: { $0.id != c.id }) else { return }
        store.open(next)
    }
}

extension Store {
    /// Sessions that need you, newest first. This is what the Dock badge and the Pit Wall "Needs you" column show.
    var attention: [Conversation] {
        conversations.filter { owner($0) != nil && Triage.shared.needsAttention($0) }.sorted { $0.updatedAt > $1.updatedAt }
    }
    var attentionCount: Int { attention.count }
}

/// "Open to the side": a second chat shown next to the main one, like the Agents window's session grid.
@MainActor @Observable
final class SidePane {
    static let shared = SidePane()
    var id: String?

    func open(_ c: Conversation) {
        let store = Store.shared
        if store.owner(c) == nil { store.workspace.append(c.cwd) }
        // Already the main chat: there is nothing to put beside it.
        if store.selection == c.id && !store.showBoard { return }
        id = c.id
        c.loadHistoryIfNeeded(); c.startTail(); store.ensureCatalog(c.cwd)
        if store.showBoard {
            // From Pit Wall: show the chat you were last in (or this one) so there is something for the pane to sit beside.
            if store.current == nil || store.selection == c.id { store.selection = store.filtered.first(where: { $0.id != c.id })?.id ?? c.id }
            store.showBoard = false
        }
    }
    func close() { id = nil }
}
