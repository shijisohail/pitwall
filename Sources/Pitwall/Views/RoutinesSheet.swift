import SwiftUI
import AppKit

/// Routines: tasks Claude runs on its own, on a schedule or on demand (Cowork's scheduled tasks, for Claude Code).
struct RoutinesSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    private var routines = Routines.shared
    @State private var editing: Routine?

    var body: some View {
        SheetFrame(title: editing == nil ? "Routines" : (routines.all.contains { $0.id == editing?.id } ? "Edit Routine" : "New Routine"),
                   width: 720, height: 620) {
            if let r = editing {
                RoutineEditor(routine: r, onCancel: { editing = nil }, onSave: { routines.save($0); editing = nil })
            } else {
                list
            }
        }
        .onAppear { if let d = routines.pendingDraft { routines.pendingDraft = nil; editing = d } }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                Text("Tasks Claude runs on its own, on a schedule or when you press Run. Each run is a new session on Pit Wall, and you're notified when it needs you or finishes. Routines run while Pitwall is open.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 16)
                Button { editing = Routine(folder: store.current?.cwd ?? store.projects.first?.path ?? "") } label: {
                    Label("New Routine", systemImage: "plus")
                }.buttonStyle(HTBPrimary())
            }
            if routines.all.isEmpty { templates } else {
                ScrollView {
                    VStack(spacing: 10) { ForEach(routines.all) { row($0) } }
                }.scrollIndicators(.hidden)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.bottom, 20)
    }

    private var templates: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("START FROM AN IDEA").font(.system(size: 11, weight: .bold, design: .monospaced)).tracking(0.6).foregroundStyle(.secondary)
            ForEach(RoutineTemplate.all) { t in
                Button { editing = t.routine(folder: store.current?.cwd ?? store.projects.first?.path ?? "") } label: {
                    HStack(spacing: 12) {
                        Image(systemName: t.icon).foregroundStyle(HTB.green).frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.name).fontWeight(.semibold)
                            Text(t.blurb).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(t.cadenceText).font(.caption.monospaced()).foregroundStyle(.tertiary)
                    }.padding(12).contentShape(Rectangle())
                }.buttonStyle(.plain).glassCard()
            }
        }
    }

    private func row(_ r: Routine) -> some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { r.enabled }, set: { routines.setEnabled(r.id, $0) }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
                .disabled(r.cadence == .manual).help(r.cadence == .manual ? "Runs only when you press Run" : "Pause or resume the schedule")
            VStack(alignment: .leading, spacing: 3) {
                Text(r.displayName).fontWeight(.semibold).lineLimit(1)
                HStack(spacing: 6) {
                    Label(r.scheduleText, systemImage: "clock")
                    Text("·")
                    Label((r.folder as NSString).lastPathComponent, systemImage: "folder")
                    if r.worktree { Image(systemName: "arrow.triangle.branch").help("Each run gets its own worktree") }
                }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(status(r)).font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            if let last = r.lastConversation, let c = store.conversations.first(where: { $0.id == last || $0.sessionID == last }) {
                Button("Last Run") { dismiss(); store.open(c) }.buttonStyle(HTBSecondary()).controlSize(.small)
            }
            Button { routines.run(r.id) } label: { Image(systemName: "play.fill") }
                .buttonStyle(HTBSecondary(circle: true)).help("Run now").accessibilityLabel("Run \(r.displayName) now")
            Button { editing = r } label: { Image(systemName: "pencil") }
                .buttonStyle(HTBSecondary(circle: true)).help("Edit").accessibilityLabel("Edit \(r.displayName)")
            Button { confirmDelete(r) } label: { Image(systemName: "trash") }
                .buttonStyle(HTBSecondary(circle: true, color: HTB.red)).help("Delete").accessibilityLabel("Delete \(r.displayName)")
        }
        .padding(12).glassCard()
        .opacity(r.enabled || r.cadence == .manual ? 1 : 0.6)
    }

    private func status(_ r: Routine) -> String {
        var parts: [String] = []
        if let n = r.nextRun { parts.append("Next \(n.formatted(.relative(presentation: .named)))") }
        else if r.cadence != .manual { parts.append("Paused") }
        if let l = r.lastRun { parts.append("last ran \(l.formatted(.relative(presentation: .named)))") }
        if r.runCount > 0 { parts.append("\(r.runCount) run\(r.runCount == 1 ? "" : "s")") }
        return parts.isEmpty ? "Never run" : parts.joined(separator: " · ")
    }

    private func confirmDelete(_ r: Routine) {
        let a = NSAlert()
        a.messageText = "Delete “\(r.displayName)”?"
        a.informativeText = "Its sessions stay in your history."
        a.addButton(withTitle: "Delete"); a.addButton(withTitle: "Cancel")
        a.buttons.first?.hasDestructiveAction = true
        if a.runModal() == .alertFirstButtonReturn { routines.delete(r.id) }
    }
}

private struct RoutineEditor: View {
    @State var routine: Routine
    let onCancel: () -> Void
    let onSave: (Routine) -> Void
    @Environment(Store.self) private var store

    private var models: [ModelInfo] {
        let c = store.catalog(routine.folder).models
        return c.isEmpty ? ["default", "opus", "sonnet", "haiku"].map { ModelInfo(value: $0, name: $0.capitalized, detail: "", supportsEffort: true, levels: []) } : c
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $routine.name, prompt: Text("Morning briefing"))
                VStack(alignment: .leading, spacing: 6) {
                    Text("What should Claude do?")
                    TextEditor(text: $routine.prompt).font(.system(size: 13)).frame(minHeight: 110)
                        .scrollContentBackground(.hidden).padding(6)
                        .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                    Text("Write it as you would in a session: commands (/code-review), skills and @files work.").font(.caption).foregroundStyle(.secondary)
                }
                Picker("Project", selection: $routine.folder) {
                    if routine.folder.isEmpty { Text("Choose…").tag("") }
                    ForEach(folders, id: \.self) { Text(($0 as NSString).lastPathComponent).tag($0) }
                }
                Button("Choose Another Folder…") { chooseFolder() }.buttonStyle(.link)

                Section("Schedule") {
                    Picker("Runs", selection: $routine.cadence) { ForEach(Routine.Cadence.allCases) { Text($0.label).tag($0) } }
                    switch routine.cadence {
                    case .manual: EmptyView()
                    case .interval:
                        Stepper("Every \(intervalLabel)", value: $routine.intervalMinutes, in: Routine.minimumInterval...1440, step: 10)
                    case .hourly:
                        Stepper(String(format: "At minute :%02d", routine.minute), value: $routine.minute, in: 0...59, step: 5)
                    case .daily, .weekdays, .weekly:
                        if routine.cadence == .weekly {
                            Picker("Day", selection: $routine.weekday) {
                                ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                            }
                        }
                        DatePicker("Time", selection: timeBinding, displayedComponents: .hourAndMinute)
                    }
                }
                Section("How it runs") {
                    Picker("Model", selection: $routine.model) { ForEach(models) { Text($0.name).tag($0.value) } }
                    Picker("Permissions", selection: $routine.permission) {
                        ForEach([PermissionMode.manual, .acceptEdits, .plan, .auto]) { Label("\($0.label) — \($0.blurb)", systemImage: $0.icon).tag($0) }
                    }
                    Text(routine.permission == .manual ? "Each permission request waits for you: the run shows under Needs you, with a notification."
                         : "Unattended runs are safest in Plan or Auto. Full access isn't offered for routines.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Give each run its own git worktree", isOn: $routine.worktree)
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden)
            HStack {
                if let n = routine.nextRun(after: Date()), routine.enabled {
                    Text("First run \(n.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", action: onCancel).buttonStyle(HTBSecondary()).keyboardShortcut(.cancelAction)
                Button("Save Routine") { onSave(routine) }.buttonStyle(HTBPrimary()).disabled(!routine.isValid)
                    .keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .onAppear { if !routine.folder.isEmpty { store.ensureCatalog(routine.folder) } }
    }

    private var folders: [String] {
        var f = store.workspace
        if !routine.folder.isEmpty, !f.contains(routine.folder) { f.append(routine.folder) }
        return f
    }

    private var intervalLabel: String {
        let m = routine.intervalMinutes
        return m % 60 == 0 ? "\(m / 60) h" : m > 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }

    private var timeBinding: Binding<Date> {
        Binding(get: { Calendar.current.date(from: DateComponents(hour: routine.hour, minute: routine.minute)) ?? Date() },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); routine.hour = c.hour ?? 9; routine.minute = c.minute ?? 0 })
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Use Folder"
        if p.runModal() == .OK, let u = p.url { routine.folder = u.path; store.ensureCatalog(u.path) }
    }
}

/// Starting points for a first routine.
struct RoutineTemplate: Identifiable {
    let id: String
    let icon: String
    let name: String
    let blurb: String
    let prompt: String
    let cadence: Routine.Cadence
    var hour = 9
    var weekday = 2
    var permission: PermissionMode = .plan

    var cadenceText: String { Routine(cadence: cadence, hour: hour, weekday: weekday).scheduleText }

    func routine(folder: String) -> Routine {
        Routine(name: name, prompt: prompt, folder: folder, cadence: cadence, hour: hour, weekday: weekday, permission: permission)
    }

    static let all: [RoutineTemplate] = [
        RoutineTemplate(id: "brief", icon: "sun.horizon", name: "Morning briefing",
                        blurb: "What changed since yesterday, and what needs attention",
                        prompt: "Summarize what changed in this repository in the last 24 hours (commits, open branches, uncommitted work), list open pull requests and failing checks if `gh` is available, and suggest the three most useful things to do today. Don't change any files.",
                        cadence: .weekdays, hour: 9),
        RoutineTemplate(id: "tests", icon: "checkmark.seal", name: "Nightly test run",
                        blurb: "Run the tests and explain any failure",
                        prompt: "Run this project's test suite. If anything fails, find the likely cause and explain it with the file and line, but don't change any files.",
                        cadence: .daily, hour: 22),
        RoutineTemplate(id: "deps", icon: "shippingbox", name: "Dependency check",
                        blurb: "Outdated or vulnerable packages, once a week",
                        prompt: "Check this project's dependencies for outdated or vulnerable packages using the package manager's own tools. Report what should be upgraded, how risky each upgrade is, and why. Don't change any files.",
                        cadence: .weekly, hour: 10, weekday: 2),
        RoutineTemplate(id: "review", icon: "text.magnifyingglass", name: "Review my uncommitted work",
                        blurb: "A code review of what's not committed yet",
                        prompt: "/code-review", cadence: .manual),
    ]
}
