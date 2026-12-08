import Foundation
import Observation

/// A saved task Claude runs on its own, on a schedule or on demand, like Cowork's scheduled tasks. Each run is a new
/// session in `folder`, started with `prompt`; it shows on Pit Wall like any other and notifies you when it finishes or
/// needs you. Runs happen while Pitwall is open; a run missed while it was closed happens once at the next launch
/// (within a day; older misses are skipped).
struct Routine: Codable, Identifiable, Hashable {
    enum Cadence: String, Codable, CaseIterable, Identifiable {
        case manual, interval, hourly, daily, weekdays, weekly
        var id: String { rawValue }
        var label: String {
            switch self {
            case .manual: "Only when I run it"
            case .interval: "Every few minutes or hours"
            case .hourly: "Hourly"
            case .daily: "Daily"
            case .weekdays: "Weekdays"
            case .weekly: "Weekly"
            }
        }
    }

    var id = UUID().uuidString
    var name = ""
    var prompt = ""
    var folder = ""
    var cadence: Cadence = .daily
    var hour = 9
    var minute = 0
    /// Calendar weekday, 1 = Sunday.
    var weekday = 2
    var intervalMinutes = 60
    var model = "default"
    var permission: PermissionMode = .acceptEdits
    var worktree = false
    var enabled = true
    var createdAt = Date()
    /// The next run is due after this time: the last run, or a skipped occurrence.
    var anchor: Date?
    var lastRun: Date?
    /// The conversation id of the latest run, so it can be opened from the list.
    var lastConversation: String?
    var runCount = 0

    static let minimumInterval = 10
    static let catchUpWindow: TimeInterval = 86_400

    /// When this routine next runs after `date`, or nil if it only runs by hand.
    func nextRun(after date: Date, calendar: Calendar = .current) -> Date? {
        func next(_ c: DateComponents, after d: Date) -> Date? {
            calendar.nextDate(after: d, matching: c, matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)
        }
        switch cadence {
        case .manual: return nil
        case .interval: return date.addingTimeInterval(TimeInterval(max(Self.minimumInterval, intervalMinutes) * 60))
        case .hourly: return next(DateComponents(minute: minute), after: date)
        case .daily: return next(DateComponents(hour: hour, minute: minute), after: date)
        case .weekly: return next(DateComponents(hour: hour, minute: minute, weekday: weekday), after: date)
        case .weekdays:
            var d = date
            for _ in 0..<8 {
                guard let n = next(DateComponents(hour: hour, minute: minute), after: d) else { return nil }
                if !calendar.isDateInWeekend(n) { return n }
                d = n
            }
            return nil
        }
    }

    var nextRun: Date? { enabled ? nextRun(after: anchor ?? createdAt) : nil }

    /// "Weekdays at 09:00", "Every 2 h", "Only when I run it".
    var scheduleText: String {
        let time = String(format: "%02d:%02d", hour, minute)
        switch cadence {
        case .manual: return "Only when I run it"
        case .interval:
            let m = max(Self.minimumInterval, intervalMinutes)
            return m % 60 == 0 ? "Every \(m / 60) h" : m > 60 ? "Every \(m / 60) h \(m % 60) min" : "Every \(m) min"
        case .hourly: return String(format: "Hourly at :%02d", minute)
        case .daily: return "Daily at \(time)"
        case .weekdays: return "Weekdays at \(time)"
        case .weekly:
            let names = Calendar.current.weekdaySymbols
            return "\(names[(weekday - 1 + 7) % 7])s at \(time)"
        }
    }

    var isValid: Bool {
        !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !folder.isEmpty
    }

    var displayName: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? String(prompt.prefix(40)) : n
    }
}

/// Keeps the routines (in Application Support, never in UserDefaults: prompts are content) and runs them when due.
@MainActor @Observable
final class Routines {
    static let shared = Routines()

    private(set) var all: [Routine] = []
    /// Starts a run; returns the new session's conversation id. Set by the store (tests replace it).
    @ObservationIgnored var launcher: ((Routine) -> String?)?
    /// Whether the session a run started is still working (a run never starts while the previous one works).
    @ObservationIgnored var isWorking: ((String) -> Bool)?
    /// A routine to open in the editor when the Routines sheet next appears ("Save as Routine…").
    @ObservationIgnored var pendingDraft: Routine?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let file: URL?

    init(file: URL? = Routines.defaultFile) {
        self.file = file
        if let file, let d = try? Data(contentsOf: file) {
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            all = (try? dec.decode([Routine].self, from: d)) ?? []
        }
    }

    nonisolated static var defaultFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Pitwall", isDirectory: true).appendingPathComponent("routines.json")
    }

    var nextUp: Routine? { all.filter { $0.nextRun != nil }.min { $0.nextRun! < $1.nextRun! } }

    func save(_ r: Routine) {
        var r = r
        if r.anchor == nil { r.anchor = Date() }      // a new or edited schedule counts from now, never "missed"
        if let i = all.firstIndex(where: { $0.id == r.id }) { all[i] = r } else { all.append(r) }
        persist()
    }

    func update(_ id: String, _ change: (inout Routine) -> Void) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[i]); persist()
    }

    func delete(_ id: String) { all.removeAll { $0.id == id }; persist() }

    func setEnabled(_ id: String, _ on: Bool) {
        update(id) { r in
            r.enabled = on
            if on { r.anchor = Date() }       // turning one back on doesn't fire everything it missed while off
        }
    }

    /// Run now, whatever the schedule says. Returns the conversation id of the run.
    @discardableResult
    func run(_ id: String, at now: Date = Date()) -> String? {
        guard let r = all.first(where: { $0.id == id }), let cid = launcher?(r) else { return nil }
        update(id) { $0.lastRun = now; $0.anchor = now; $0.lastConversation = cid; $0.runCount += 1 }
        return cid
    }

    /// Start every routine that is due. One missed run is caught up if it is recent; older ones are skipped.
    func tick(now: Date = Date()) {
        for r in all where r.enabled {
            guard let due = r.nextRun(after: r.anchor ?? r.createdAt), due <= now else { continue }
            if now.timeIntervalSince(due) > Self.catchUpWindowFor(r) {
                update(r.id) { $0.anchor = now }            // too long ago: skip to the next occurrence
                continue
            }
            if let last = r.lastConversation, isWorking?(last) == true {
                update(r.id) { $0.anchor = now }            // the previous run is still going: don't pile up
                continue
            }
            run(r.id, at: now)
        }
    }

    private static func catchUpWindowFor(_ r: Routine) -> TimeInterval {
        // An interval routine only ever catches up its latest occurrence.
        r.cadence == .interval ? TimeInterval(max(Routine.minimumInterval, r.intervalMinutes) * 60) + 120 : Routine.catchUpWindow
    }

    func start() {
        guard timer == nil else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in Routines.shared.tick() }
        }
    }

    private func persist() {
        guard let file else { return }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try enc.encode(all).write(to: file, options: .atomic)
        } catch { Log.app.error("couldn't save routines: \(error.localizedDescription, privacy: .public)") }
    }
}
