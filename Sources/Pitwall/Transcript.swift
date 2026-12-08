import Foundation

/// How much of each turn the transcript shows, as in Claude Desktop's view modes. ⌃O cycles them.
enum TranscriptMode: String, CaseIterable, Identifiable {
    case normal, thinking, verbose
    var id: String { rawValue }

    var label: String {
        switch self {
        case .normal: "Normal"
        case .thinking: "Thinking"
        case .verbose: "Verbose"
        }
    }

    var blurb: String {
        switch self {
        case .normal: "Replies and edits; other tool calls fold into one line"
        case .thinking: "Normal, plus Claude's thinking"
        case .verbose: "Every tool call and thinking block"
        }
    }

    var icon: String {
        switch self {
        case .normal: "text.alignleft"
        case .thinking: "brain"
        case .verbose: "list.bullet.rectangle"
        }
    }

    var next: TranscriptMode { Self.allCases[(Self.allCases.firstIndex(of: self)! + 1) % Self.allCases.count] }
    var showsThinking: Bool { self != .normal }
    var groupsTools: Bool { self != .verbose }
}

/// One row of the transcript as drawn: a message (possibly with some blocks folded away), or a run of tool calls.
enum TranscriptItem: Identifiable {
    case message(ChatMessage)
    case tools(id: String, blocks: [Block])

    var id: String {
        switch self {
        case .message(let m): m.id + "#" + (m.blocks.first?.id ?? "")
        case .tools(let id, _): "tools#" + id
        }
    }
}

enum Transcript {
    /// Tools whose cards stay in view in Normal: they carry the outcome (a diff, the to-do list, a plan, a question).
    static let prominent: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit", "TodoWrite", "ExitPlanMode", "AskUserQuestion"]

    /// The rows to draw for `messages` in `mode`. In Normal and Thinking, consecutive quiet tool calls (reads, searches,
    /// commands, fetches, agents, MCP calls) merge into one row, also across the API messages a turn is split into, as long
    /// as no text sits between them. Verbose keeps every block where it is.
    static func items(_ messages: [ChatMessage], mode: TranscriptMode) -> [TranscriptItem] {
        var out: [TranscriptItem] = []
        var run: [Block] = []
        func flushRun() {
            guard let first = run.first else { return }
            out.append(.tools(id: first.id, blocks: run)); run = []
        }
        for m in messages {
            guard m.role == .assistant else { flushRun(); out.append(.message(m)); continue }
            var segment: [Block] = []
            func flushSegment() {
                guard !segment.isEmpty else { return }
                var part = m; part.blocks = segment; out.append(.message(part)); segment = []
            }
            for b in m.blocks {
                if b.kind == .thinking, !mode.showsThinking { continue }
                if b.kind == .tool, mode.groupsTools, !prominent.contains(b.toolName) {
                    flushSegment(); run.append(b)
                } else {
                    flushRun(); segment.append(b)
                }
            }
            flushSegment()
        }
        flushRun()
        return out
    }

    /// "Read 3 files, ran 2 commands, searched 4 times": what a run of tool calls did, most frequent first.
    static func summary(_ blocks: [Block]) -> String {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for b in blocks {
            let k = category(b.toolName)
            if counts[k] == nil { order.append(k) }
            counts[k, default: 0] += 1
        }
        let parts = order.sorted { counts[$0]! > counts[$1]! }.map { phrase($0, counts[$0]!) }
        guard let first = parts.first else { return "" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
    }

    private static func category(_ tool: String) -> String {
        switch tool {
        case "Read", "NotebookRead": "read"
        case "Grep", "Glob", "LS", "ToolSearch": "search"
        case "Bash", "BashOutput", "KillShell", "Monitor": "bash"
        case "WebFetch": "fetch"
        case "WebSearch": "websearch"
        case "Task", "Agent": "agent"
        case "Skill": "skill"
        default: tool.hasPrefix("mcp__") ? "mcp" : "other"
        }
    }

    private static func phrase(_ category: String, _ n: Int) -> String {
        let s = n == 1 ? "" : "s"
        switch category {
        case "read": return "read \(n) file\(s)"
        case "search": return n == 1 ? "searched once" : "searched \(n) times"
        case "bash": return "ran \(n) command\(s)"
        case "fetch": return "fetched \(n) page\(s)"
        case "websearch": return n == 1 ? "searched the web" : "searched the web \(n) times"
        case "agent": return "started \(n) agent\(s)"
        case "skill": return "used \(n) skill\(s)"
        case "mcp": return "made \(n) connector call\(s)"
        default: return "used \(n) other tool\(s)"
        }
    }
}
