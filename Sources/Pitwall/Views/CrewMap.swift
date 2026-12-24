import SwiftUI

/// Where each worker sits on the map: below the lead, one row deeper than whatever it waits for.
enum CrewMapLayout {
    static let node = CGSize(width: 214, height: 96)
    static let gap = CGSize(width: 26, height: 74)
    static let leadHeight: CGFloat = 54

    static func depths(_ workers: [(name: String, after: [String])]) -> [String: Int] {
        var out: [String: Int] = [:]
        let byName = Dictionary(workers.map { ($0.name, $0.after) }, uniquingKeysWith: { a, _ in a })
        func depth(_ n: String, _ path: Set<String>) -> Int {
            if let d = out[n] { return d }
            let d = (byName[n] ?? []).filter { byName[$0] != nil && !path.contains($0) }.map { depth($0, path.union([n])) + 1 }.max() ?? 0
            out[n] = d
            return d
        }
        for w in workers { _ = depth(w.name, [w.name]) }
        return out
    }

    /// Node centres by name, the lead's centre, and the size of the whole map.
    static func place(_ workers: [(name: String, after: [String])], minWidth: CGFloat) -> (nodes: [String: CGPoint], lead: CGPoint, size: CGSize) {
        let d = depths(workers)
        let rows = Dictionary(grouping: workers.map(\.name)) { d[$0] ?? 0 }
        let widest = CGFloat(rows.values.map(\.count).max() ?? 1)
        let width = max(minWidth, widest * node.width + (widest + 1) * gap.width)
        var nodes: [String: CGPoint] = [:]
        for (row, names) in rows {
            let total = CGFloat(names.count) * node.width + CGFloat(names.count - 1) * gap.width
            for (i, n) in names.enumerated() {
                nodes[n] = CGPoint(x: (width - total) / 2 + node.width / 2 + CGFloat(i) * (node.width + gap.width),
                                   y: 20 + leadHeight + gap.height + node.height / 2 + CGFloat(row) * (node.height + gap.height))
            }
        }
        let depth = CGFloat((rows.keys.max() ?? 0) + 1)
        return (nodes, CGPoint(x: width / 2, y: 20 + leadHeight / 2), CGSize(width: width, height: 40 + leadHeight + depth * (node.height + gap.height)))
    }
}

/// The whole team as a live graph: who works for whom, what waits for what, and where two workers collide.
struct CrewMapSheet: View {
    let leadID: String
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SheetFrame(title: "Team Map", width: 1000, height: 660) {
            if let lead = store.conversations.first(where: { $0.id == leadID }) {
                let team = store.workers(of: lead).filter { !store.isArchived($0) }
                let map = CrewMapLayout.place(team.map { ($0.crew!.name, $0.crew!.after ?? []) }, minWidth: 980)
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !team.contains(where: \.crewBusy))) { t in
                            edges(team, lead: lead, map: map, phase: t.date.timeIntervalSinceReferenceDate)
                        }
                        leadNode(lead, team).position(map.lead)
                        ForEach(team) { w in
                            if let p = map.nodes[w.crew!.name] {
                                Button { dismiss(); store.open(w) } label: { WorkerNode(worker: w) }.buttonStyle(.plain).position(p)
                            }
                        }
                    }
                    .frame(width: map.size.width, height: map.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .task {
                    while !Task.isCancelled { CrewRadar.scan(lead); try? await Task.sleep(for: .seconds(8)) }
                }
                if !lead.crewConflicts.isEmpty { CrewConflictList(conflicts: lead.crewConflicts).padding(.horizontal, 20).padding(.bottom, 16) }
            }
        }
    }

    private func leadNode(_ lead: Conversation, _ team: [Conversation]) -> some View {
        HStack(spacing: 10) {
            PulseDot(color: lead.isRunning ? HTB.green : .secondary, pulsing: lead.isRunning)
            Image(systemName: "person.3.fill").foregroundStyle(HTB.cyan)
            Text(lead.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Text(crewCost([lead] + team)).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18).frame(height: CrewMapLayout.leadHeight).frame(maxWidth: 420)
        .background(HTB.panel, in: Capsule()).overlay(Capsule().strokeBorder(HTB.cyan.opacity(0.6)))
        .shadow(color: HTB.cyan.opacity(lead.isRunning ? 0.45 : 0.15), radius: 14)
    }

    private func edges(_ team: [Conversation], lead: Conversation, map: (nodes: [String: CGPoint], lead: CGPoint, size: CGSize), phase: Double) -> some View {
        Canvas { g, _ in
            func curve(_ a: CGPoint, _ b: CGPoint) -> Path {
                var p = Path(); p.move(to: a)
                let my = (a.y + b.y) / 2
                p.addCurve(to: b, control1: CGPoint(x: a.x, y: my), control2: CGPoint(x: b.x, y: my))
                return p
            }
            let half = CrewMapLayout.node.height / 2
            for w in team {
                guard let c = map.nodes[w.crew!.name] else { continue }
                let end = CGPoint(x: c.x, y: c.y - half)
                let sources = (w.crew!.after ?? []).compactMap { map.nodes[$0] }.map { CGPoint(x: $0.x, y: $0.y + half) }
                for s in sources.isEmpty ? [CGPoint(x: map.lead.x, y: map.lead.y + CrewMapLayout.leadHeight / 2)] : sources {
                    let path = curve(s, end), color = w.crewColor
                    g.stroke(path, with: .color(color.opacity(w.crewTask != nil ? 0.35 : 0.3)),
                             style: StrokeStyle(lineWidth: 1.5, dash: w.crewTask != nil ? [3, 6] : []))
                    guard w.crewBusy else { continue }
                    // Work flowing along the line.
                    g.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [10, 26], dashPhase: -(phase * 42).truncatingRemainder(dividingBy: 36)))
                }
            }
            for c in lead.crewConflicts {
                guard let a = map.nodes[c.a], let b = map.nodes[c.b] else { continue }
                var p = Path(); p.move(to: CGPoint(x: a.x, y: a.y + half))
                p.addQuadCurve(to: CGPoint(x: b.x, y: b.y + half), control: CGPoint(x: (a.x + b.x) / 2, y: max(a.y, b.y) + half + 54))
                g.stroke(p, with: .color(HTB.red), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
            }
        }
        .frame(width: map.size.width, height: map.size.height).accessibilityHidden(true)
    }
}

private struct WorkerNode: View {
    @Bindable var worker: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                PulseDot(color: worker.crewColor, pulsing: worker.crewBusy)
                Text(worker.crew?.name ?? "").font(.system(size: 13, weight: .semibold, design: .monospaced)).lineLimit(1)
                Spacer(minLength: 4)
                if worker.crew?.race != nil { Image(systemName: "flag.checkered").font(.system(size: 10)).foregroundStyle(HTB.violet).help("Racing") }
                CheckBadge(worker: worker)
            }
            Text(worker.crewShortStatus).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 8) {
                DiffCount(worker: worker)
                Spacer(minLength: 0)
                CrewClock(worker: worker)
            }
        }
        .padding(12).frame(width: CrewMapLayout.node.width, height: CrewMapLayout.node.height, alignment: .topLeading)
        .background(HTB.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(worker.crewColor.opacity(worker.crewBusy ? 0.8 : 0.4)))
        .shadow(color: worker.crewColor.opacity(worker.crewBusy ? 0.35 : 0), radius: 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Worker \(worker.crew?.name ?? ""), \(worker.crewShortStatus)").accessibilityHint("Opens the worker")
    }
}

// MARK: Shared pieces

extension Conversation {
    var crewColor: Color {
        if !approvals.isEmpty { return HTB.amber }
        if crewTask != nil, !crewStarting { return HTB.muted }
        if crewChecking { return HTB.cyan }
        if isRunning || crewStarting { return HTB.green }
        if crewCheckPassed == false { return HTB.red }
        switch crewOutcome {
        case .done: return HTB.cyan
        case .failed: return HTB.red
        case .blocked, .stopped: return HTB.amber
        case nil: return HTB.muted
        }
    }

    var crewShortStatus: String {
        if !approvals.isEmpty { return "needs you" }
        if crewStarting { return "preparing its folder" }
        if crewTask != nil { return "waits for " + (crew?.after ?? []).joined(separator: ", ") }
        if crewChecking { return "checking: \(crew?.check ?? "")" }
        if isRunning { return activityText }
        switch crewOutcome {
        case .done: return crewCheckPassed == false ? "check fails" : crewCheckPassed == true ? "done, check passed" : "done"
        case .blocked: return "needs a decision"
        case .failed: return "failed"
        case .stopped: return "stopped"
        case nil: return "idle"
        }
    }
}

@MainActor func crewCost(_ team: [Conversation]) -> String {
    let c = team.reduce(0) { $0 + $1.cost }
    return c > 0 ? String(format: "$%.2f", c) : ""
}

func crewDuration(_ s: TimeInterval) -> String {
    s < 60 ? "\(Int(max(0, s)))s" : "\(Int(s) / 60)m \(String(format: "%02d", Int(s) % 60))s"
}

/// Whether Pitwall's own check passed.
struct CheckBadge: View {
    @Bindable var worker: Conversation
    var body: some View {
        if let command = worker.crew?.check {
            Image(systemName: worker.crewChecking ? "hourglass" : worker.crewCheckPassed == true ? "checkmark.seal.fill" : worker.crewCheckPassed == false ? "xmark.seal.fill" : "seal")
                .font(.system(size: 11)).foregroundStyle(worker.crewCheckPassed == true ? HTB.green : worker.crewCheckPassed == false ? HTB.red : .secondary)
                .help("Pitwall runs `\(command)` when this worker finishes")
                .accessibilityLabel(worker.crewCheckPassed == true ? "Check passed" : worker.crewCheckPassed == false ? "Check failed" : "Check not run yet")
        }
    }
}

struct DiffCount: View {
    @Bindable var worker: Conversation
    var body: some View {
        if let s = worker.crewSnapshot, !s.files.isEmpty {
            HStack(spacing: 5) {
                Text("\(s.files.count) file\(s.files.count == 1 ? "" : "s")").foregroundStyle(.secondary)
                Text("+\(s.added)").foregroundStyle(HTB.green)
                Text("−\(s.removed)").foregroundStyle(HTB.red)
            }
            .font(.system(size: 11, design: .monospaced)).help(s.files.prefix(20).joined(separator: "\n"))
        }
    }
}

struct CrewClock: View {
    @Bindable var worker: Conversation
    var body: some View {
        if worker.crewBegan != nil || worker.crewSeconds > 0 {
            TimelineView(.periodic(from: .now, by: worker.crewBegan == nil ? 3600 : 1)) { t in
                Text(crewDuration(worker.crewElapsed(at: t.date))).font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary).monospacedDigit()
            }
        }
    }
}

struct CrewConflictList: View {
    let conflicts: [CrewConflict]
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(conflicts) { c in
                Label { Text("**\(c.a)** and **\(c.b)** conflict in \(c.files.joined(separator: ", "))").lineLimit(1).truncationMode(.middle) }
                    icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(HTB.red) }
                    .font(.system(size: 11.5)).help("Their current changes would not merge together. The lead is told with the next report.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Every attempt of a race side by side. Picking one merges it.
struct RaceSheet: View {
    let workerID: String
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    private var entrants: [Conversation] {
        guard let w = store.conversations.first(where: { $0.id == workerID }), let l = w.lead, let race = w.crew?.race else { return [] }
        return store.workers(of: l).filter { $0.crew?.race == race && !store.isArchived($0) }
    }

    var body: some View {
        let all = entrants
        SheetFrame(title: "Compare Attempts", width: min(1100, CGFloat(max(2, all.count)) * 340 + 40), height: 640) {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) { ForEach(all) { column($0, all: all) } }.padding(.horizontal, 20).padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// The smallest value among finished attempts gets a mark; a tie gets none.
    private func best(_ w: Conversation, _ all: [Conversation], _ v: (Conversation) -> Double) -> Bool {
        let ready = all.filter(\.crewReady)
        guard ready.count > 1, w.crewReady, let low = ready.map(v).min() else { return false }
        return v(w) == low && ready.filter { v($0) == low }.count == 1
    }

    private func column(_ w: Conversation, all: [Conversation]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                PulseDot(color: w.crewColor, pulsing: w.crewBusy)
                Text(w.crew?.name ?? "").font(.system(size: 15, weight: .semibold, design: .monospaced)).lineLimit(1)
                Spacer(minLength: 4)
                CheckBadge(worker: w)
            }
            Text(w.crewShortStatus).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                row("Model", w.modelName ?? w.model, false)
                row("Time", crewDuration(w.crewElapsed()), best(w, all) { $0.crewSeconds })
                row("Cost", crewCost([w]).isEmpty ? "–" : crewCost([w]), best(w, all) { $0.cost })
                row("Change", w.crewSnapshot.map { "\($0.files.count) file\($0.files.count == 1 ? "" : "s"), +\($0.added) −\($0.removed)" } ?? "–",
                    best(w, all) { Double(($0.crewSnapshot?.added ?? 0) + ($0.crewSnapshot?.removed ?? 0)) })
            }
            Divider().opacity(0.4)
            ScrollView { MarkdownView(text: w.crewReport, cwd: w.cwd).frame(maxWidth: .infinity, alignment: .leading) }
            HStack(spacing: 8) {
                Button("Review") { store.sheet = .workerDiff(w.id) }.buttonStyle(HTBSecondary()).disabled(!w.inWorktree)
                Button("Pick & Merge…") {
                    dismiss()
                    DispatchQueue.main.async { w.mergeWorker() }       // its confirmation can't sit on top of this sheet
                }.buttonStyle(HTBPrimary()).disabled(!w.canMergeWorker)
            }
        }
        .padding(16).frame(width: 326).frame(maxHeight: .infinity, alignment: .top)
        .background(.black.opacity(0.26), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(w.crewColor.opacity(0.5)))
    }

    private func row(_ label: String, _ value: String, _ best: Bool) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Text(value).fontDesign(.monospaced).lineLimit(1)
                if best { Text("lowest").font(.system(size: 10, weight: .semibold)).foregroundStyle(HTB.green) }
            }
        }.font(.system(size: 12))
    }
}
