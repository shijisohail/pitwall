import SwiftUI
import AppKit

/// Narrow session list shown beside the chat: grouped by project, with status dots.
struct SessionList: View {
    @Environment(Store.self) private var store
    @State private var expanded: Set<String> = []
    /// Project groups folded shut, as in the VS Code Agents window.
    @State private var folded: Set<String> = []
    @State private var hovered: String?

    var body: some View {
        @Bindable var store = store
        // Filter and sort once per update, not once per project group and again for the footer.
        let filtered = store.filtered
        let byProject = Dictionary(grouping: filtered.filter { !store.isPinned($0) }) { store.owner($0) ?? "" }
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                action("square.and.pencil", "New Session") { store.newConversation() }
                action("person.3", "New Orchestrator") { store.newLead() }
                action("calendar.badge.clock", "Automations") { store.sheet = .routines }
            }
            .padding(.horizontal, 8).padding(.top, 44)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 12))
                TextField("Search chats", text: $store.query).textFieldStyle(.plain).font(.system(size: 13))
                if !store.query.isEmpty {
                    Button { store.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8).panel(RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    pinnedSection
                    ForEach(store.projects) { p in project(p, all: byProject[p.path] ?? []) }
                    if filtered.isEmpty { Text(store.query.isEmpty ? "No sessions yet" : "No matches").font(.callout).foregroundStyle(.tertiary).padding(12) }
                }.padding(.horizontal, 8)
            }.scrollIndicators(.hidden)

            footer(count: filtered.count)
        }
        .frame(width: 236)
    }

    @ViewBuilder private var pinnedSection: some View {
        let pins = store.pinnedConversations
        if !pins.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: "pin.fill").font(.system(size: 9, weight: .bold))
                    Text("Pinned").font(.system(size: 11, weight: .bold, design: .monospaced)).textCase(.uppercase).tracking(0.6)
                }
                .foregroundStyle(.secondary).padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 3)
                ForEach(pins) { sessionWithWorkers($0) }
            }
        }
    }

    private func project(_ p: Project, all: [Conversation]) -> some View {
        let showAll = expanded.contains(p.id) || !store.query.isEmpty
        let isFolded = folded.contains(p.id) && store.query.isEmpty
        let hot = hovered == p.id
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Button { withAnimation(.easeOut(duration: 0.15)) { if isFolded { folded.remove(p.id) } else { folded.insert(p.id) } } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(isFolded ? 0 : 90))
                        Image(systemName: "folder").font(.system(size: 11))
                        Text(p.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                if hot {
                    Button { store.newConversation(cwd: p.path) } label: { Image(systemName: "plus").font(.system(size: 11, weight: .semibold)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("New session in \(p.name)")
                    Menu {
                        Button("New Session") { store.newConversation(cwd: p.path) }
                        Button("New Session in Worktree…") { store.newWorktreeConversation(cwd: p.path) }
                        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p.path)]) }
                        Divider()
                        Button("Close Project") { store.closeFolder(p.path) }
                    } label: { Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)) }
                        .menuStyle(.button).buttonStyle(.plain).foregroundStyle(.secondary).fixedSize()
                } else if isFolded {
                    Text("\(all.count)").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 3)
            .onHover { hovered = $0 ? p.id : (hovered == p.id ? nil : hovered) }
            if !isFolded {
                let tops = all.filter { !store.nestsUnderLead($0) }
                ForEach(showAll ? tops : Array(tops.prefix(5))) { sessionWithWorkers($0) }
                if !showAll && tops.count > 5 {
                    Button("Show all \(tops.count)") { expanded.insert(p.id) }.buttonStyle(.plain).font(.caption)
                        .foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 4)
                }
            }
        }
    }

    /// A lead's workers are listed under it.
    @ViewBuilder private func sessionWithWorkers(_ c: Conversation) -> some View {
        SessionRow(c: c)
        if c.isLead, store.query.isEmpty {
            ForEach(store.workers(of: c).filter { !store.isPinned($0) && (store.showArchived || !store.isArchived($0)) }) { w in
                SessionRow(c: w).padding(.leading, 18)
            }
        }
    }

    private func action(_ icon: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13)).frame(width: 18)
                Text(title).font(.system(size: 13))
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(.primary.opacity(0.85))
    }

    private func footer(count: Int) -> some View {
        VStack(spacing: 8) {
            if store.isScanning {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading history…").font(.caption) }.foregroundStyle(.secondary)
            }
            if let u = store.usage { UsageCard(usage: u) }
            HStack {
                Menu {
                    @Bindable var s = store
                    Toggle("Show script / SDK sessions (\(store.hiddenAutomationCount))", isOn: $s.showAutomation)
                    Toggle("Show archived (\(store.archivedCount))", isOn: $s.showArchived)
                    Button("Search All Sessions…") { store.sheet = .switcher }
                    Button("Refresh") { Task { await store.scan() } }
                } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
                    .menuStyle(.button).buttonStyle(.plain).foregroundStyle(.secondary).fixedSize()
                Text("\(count) sessions").font(.caption).foregroundStyle(.tertiary)
                Spacer()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
}

struct UsageCard: View {
    let usage: Usage

    var body: some View {
        VStack(spacing: 9) {
            bar("5-hour window", usage.fiveHour, usage.fiveReset)
            bar("7-day", usage.sevenDay, usage.sevenReset)
        }
        .padding(12).glassCard(16)
    }

    private func bar(_ title: String, _ v: Double, _ reset: Date?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int((v * 100).rounded()))%").font(.system(.caption, design: .monospaced).weight(.semibold))
            }
            Capsule().fill(.white.opacity(0.12)).frame(height: 6).overlay(alignment: .leading) {
                GeometryReader { g in
                    Capsule().fill(LinearGradient(colors: [HTB.green, v > 0.85 ? HTB.red : HTB.cyan], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(6, g.size.width * min(v, 1)))
                }
            }.frame(height: 6)
            if let reset { Text("resets \(reset, format: .relative(presentation: .named))").font(.caption2).foregroundStyle(.tertiary) }
        }
    }
}

private struct SessionRow: View {
    let c: Conversation
    @Environment(Store.self) private var store

    private var dot: Color { !c.approvals.isEmpty ? HTB.amber : c.isRunning ? HTB.green : (c.externallyActive ? HTB.amber : Color.secondary.opacity(0.4)) }

    var body: some View {
        let selected = store.selection == c.id
        let live = c.isRunning || c.externallyActive || !c.approvals.isEmpty
        Button { store.open(c) } label: {
            HStack(spacing: 10) {
                PulseDot(color: dot, pulsing: live)
                Text(c.title).lineLimit(1).font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(store.isArchived(c) ? 0.45 : 0.8))
                if c.isLead { Image(systemName: "person.3.fill").font(.system(size: 9)).foregroundStyle(HTB.cyan).help("Orchestrator") }
                if store.isArchived(c) { Image(systemName: "archivebox").font(.system(size: 10)).foregroundStyle(.tertiary) }
                Spacer(minLength: 4)
                Text(relativeTime(c.updatedAt)).font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
            .background {
                let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
                if selected {
                    if AppSettings.shared.flatStyle { shape.fill(.white.opacity(0.12)) }
                    else {
                        shape.fill(LinearGradient(colors: [HTB.green.opacity(0.20), .white.opacity(0.05)], startPoint: .leading, endPoint: .trailing))
                            .overlay(shape.strokeBorder(HTB.green.opacity(0.28)))
                    }
                }
            }
            .animation(.easeOut(duration: 0.14), value: selected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(c.title), \(!c.approvals.isEmpty ? "needs your input" : c.isRunning ? "working" : c.externallyActive ? "active in a terminal" : "idle")")
        .contextMenu {
            Button(store.isPinned(c) ? "Unpin" : "Pin to Top", systemImage: store.isPinned(c) ? "pin.slash" : "pin") { store.togglePin(c) }
            Button(store.isArchived(c) ? "Unarchive" : "Archive", systemImage: store.isArchived(c) ? "tray.and.arrow.up" : "archivebox") { store.toggleArchive(c) }
                .disabled(!store.isArchived(c) && (c.isRunning || !c.approvals.isEmpty))
            Button("Open to the Side", systemImage: "rectangle.split.2x1") { SidePane.shared.open(c) }
            Button("Rename…") { c.promptRename() }
            Button("Fork") { Store.shared.fork(c) }.disabled(c.sessionID == nil)
            Button("Open in Terminal") { c.openInTerminal() }
            if let p = c.historyPath {
                Button("Reveal Transcript in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
            }
            Button("Copy Session ID") {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c.sessionID ?? c.id, forType: .string)
            }
            if c.historyPath == nil { Button("Remove", role: .destructive) { Store.shared.remove(c) } }
        }
    }
}
