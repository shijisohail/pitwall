import SwiftUI

/// The team, above the prompt box. In a lead's chat: every worker with its status, and any approval a worker is waiting
/// for, so the user never has to leave the lead. In a worker's chat: whose worker it is.
struct CrewBar: View {
    @Bindable var conversation: Conversation
    @Environment(Store.self) private var store
    @State private var expanded = true

    var body: some View {
        if conversation.isLead {
            let team = store.workers(of: conversation).filter { !store.isArchived($0) }
            if !team.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    header(team)
                    if expanded {
                        Divider().opacity(0.4)
                        CappedScroll(maxHeight: 190) {
                            VStack(spacing: 0) { ForEach(team) { WorkerRow(worker: $0) } }
                        }
                        if !conversation.crewConflicts.isEmpty {
                            Divider().opacity(0.4)
                            CrewConflictList(conflicts: conversation.crewConflicts).padding(.horizontal, 12).padding(.vertical, 7)
                        }
                    }
                }
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.14)))
                // Look for conflicts while the workers are still at it, not only when they report.
                .task(id: team.contains(where: \.isRunning)) {
                    while !Task.isCancelled, team.contains(where: \.isRunning) {
                        CrewRadar.scan(conversation)
                        try? await Task.sleep(for: .seconds(8))
                    }
                }
                // One at a time: the rest stay marked in the list, and the prompt box stays on screen.
                if let w = team.first(where: { !$0.approvals.isEmpty }) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("**\(w.crew?.name ?? w.title)** needs you").font(.system(size: 12.5)).foregroundStyle(HTB.amber)
                        ApprovalStack(conversation: w).id(w.id)
                    }
                }
            }
        } else if let lead = conversation.lead {
            HStack(spacing: 10) {
                Image(systemName: "person.3.fill").foregroundStyle(HTB.cyan)
                Text("Worker for **\(lead.title)**").lineLimit(1)
                Spacer(minLength: 8)
                WorkerActions(worker: conversation)
                Button("Open lead") { store.open(lead) }.buttonStyle(.plain).foregroundStyle(HTB.cyan)
            }
            .font(.system(size: 12)).padding(.horizontal, 12).padding(.vertical, 7)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func header(_ team: [Conversation]) -> some View {
        let working = team.filter(\.crewBusy).count, waiting = team.filter { $0.crewTask != nil && !$0.crewStarting }.count
        let racer = team.first { w in w.crew?.race != nil && w.crewRivals.contains { !$0.crewBusy } }
        return HStack(spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.3.fill").foregroundStyle(working > 0 ? HTB.green : .secondary)
                    Text("Workers").font(.system(size: 12.5, weight: .semibold))
                    Text((working > 0 ? "\(working) of \(team.count) working" : "\(team.count) idle") + (waiting > 0 ? ", \(waiting) waiting" : "")).font(.system(size: 12)).foregroundStyle(.secondary)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Text(crewCost([conversation] + team)).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary).help("Cost of the lead and its workers so far")
            if let racer { Button("Compare") { store.sheet = .race(racer.id) }.buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(HTB.violet).help("See the attempts side by side and pick one") }
            Button { store.sheet = .crewMap(conversation.id) } label: { Label("Map", systemImage: "point.3.connected.trianglepath.dotted") }
                .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(HTB.cyan).help("The whole team as a live map")
            if working > 0 {
                Button("Stop all") {
                    if conversation.isRunning { conversation.stop() }
                    team.filter { $0.crewTask != nil }.forEach { store.cancelWaiting($0, byUser: true) }
                    team.filter(\.crewChecking).forEach { $0.stopAllShells() }
                    team.filter(\.isRunning).forEach { $0.stop() }
                }.buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(HTB.red).help("Stop the lead and every worker")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
    }
}

private struct WorkerRow: View {
    @Bindable var worker: Conversation
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 9) {
            PulseDot(color: worker.crewColor, pulsing: worker.crewBusy)
            Text(worker.crew?.name ?? worker.title).font(.system(size: 12.5, weight: .medium, design: .monospaced)).lineLimit(1)
            CheckBadge(worker: worker)
            Text(worker.crewShortStatus).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            DiffCount(worker: worker)
            CrewClock(worker: worker)
            WorkerActions(worker: worker)
            Button("Open") { store.open(worker) }.buttonStyle(.plain).foregroundStyle(HTB.cyan)
            if worker.isRunning { Button("Stop") { worker.stop() }.buttonStyle(.plain).foregroundStyle(HTB.red) }
            else if worker.crewChecking { Button("Stop check") { worker.stopAllShells() }.buttonStyle(.plain).foregroundStyle(HTB.red) }
            else if worker.crewTask != nil, !worker.crewStarting { Button("Cancel") { store.cancelWaiting(worker, byUser: true) }.buttonStyle(.plain).foregroundStyle(HTB.red) }
        }
        .font(.system(size: 11.5)).padding(.horizontal, 12).padding(.vertical, 7)
        .accessibilityElement(children: .contain).accessibilityLabel("Worker \(worker.crew?.name ?? ""), \(worker.crewShortStatus)")
    }
}

private struct WorkerActions: View {
    @Bindable var worker: Conversation
    @Environment(Store.self) private var store

    var body: some View {
        if worker.inWorktree, worker.crewTask == nil {
            Button("Review") { store.sheet = .workerDiff(worker.id) }.buttonStyle(.plain).foregroundStyle(HTB.cyan)
                .help("Everything this worker changed since it started")
            if worker.canMergeWorker {
                Button("Merge…") { worker.mergeWorker() }.buttonStyle(.plain).foregroundStyle(HTB.green)
                    .help("Merge this worker's branch into the lead's checkout")
            }
        }
    }
}

/// The workers a lead proposes, inside the approval card.
struct WorkerPlan: View {
    let workers: [[String: Any]]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(workers.enumerated()), id: \.offset) { _, w in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(w["name"] as? String ?? "?").font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(HTB.green)
                        if let m = w["model"] as? String, !m.isEmpty { Text(m).font(.caption).foregroundStyle(.secondary) }
                        if let after = w["after"] as? [String], !after.isEmpty {
                            Label("after \(after.joined(separator: ", "))", systemImage: "arrow.turn.down.right").font(.caption).foregroundStyle(HTB.cyan)
                        }
                    }
                    Text(w["task"] as? String ?? "").font(.system(size: 12.5)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if let check = w["check"] as? String, !check.isEmpty {
                        Label { Text(check).font(.system(size: 12, design: .monospaced)).textSelection(.enabled) } icon: { Image(systemName: "checkmark.seal") }
                            .font(.caption).foregroundStyle(HTB.amber).help("Pitwall runs this command itself, without asking again, each time the worker finishes")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
    }
}
