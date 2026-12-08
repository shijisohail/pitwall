import SwiftUI
import AppKit

/// A run of tool calls folded into one line ("Read 3 files, ran 2 commands"), as in Normal view. Click to see each call.
struct ToolGroupRow: View {
    let blocks: [Block]
    let live: Bool
    @State private var open = false

    private var running: Block? { live ? blocks.last { $0.result == nil } : nil }
    private var failed: Int { blocks.filter(\.isError).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.snappy(duration: 0.22)) { open.toggle() } } label: {
                HStack(spacing: 10) {
                    icons
                    Text(Transcript.summary(blocks)).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                    if let r = running {
                        Text(r.toolSummary).font(.system(size: 12, design: .monospaced)).foregroundStyle(.tertiary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    if running != nil { ProgressView().controlSize(.small) }
                    else if failed > 0 {
                        Label("\(failed) failed", systemImage: "xmark.circle.fill").font(.caption).foregroundStyle(HTB.red)
                    }
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .padding(.horizontal, 12).padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(.white.opacity(open ? 0.05 : 0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.06)))
            .help(open ? "Hide the tool calls" : "Show each tool call")
            .accessibilityLabel(Transcript.summary(blocks) + (running != nil ? ", working" : ""))

            if open {
                VStack(spacing: 8) { ForEach(blocks) { ToolCard(block: $0, live: live) } }
                    .padding(.leading, 14)
                    .overlay(alignment: .leading) { Capsule().fill(.white.opacity(0.08)).frame(width: 2) }
                    .transition(.opacity)
            }
        }
    }

    /// Up to four distinct tool icons, overlapping slightly, so the kind of work reads at a glance.
    private var icons: some View {
        var seen = Set<String>()
        let distinct = blocks.map(\.toolIcon).filter { seen.insert($0.name).inserted }.prefix(4)
        return HStack(spacing: -4) {
            ForEach(Array(distinct.enumerated()), id: \.offset) { _, i in
                Image(systemName: i.name).font(.system(size: 10, weight: .semibold)).foregroundStyle(i.color)
                    .frame(width: 20, height: 20).background(Circle().fill(HTB.raised)).overlay(Circle().strokeBorder(HTB.bg, lineWidth: 1.5))
            }
        }
    }
}

/// Actions under a prompt you sent: copy it, edit it into a new branch, or put the code back to how it was before it.
struct UserMessageActions: View {
    let message: ChatMessage
    let conversation: Conversation
    var visible: Bool

    var body: some View {
        let can = conversation.canRewind(message)
        HStack(spacing: 2) {
            action("doc.on.doc", "Copy prompt") { CopyBar.put(text) }
            if can {
                action("pencil.and.outline", "Edit & resend in a new branch (the original stays as it is)") { conversation.branch(before: message) }
                action("clock.arrow.circlepath", "Restore code to before this prompt…") { conversation.restoreFiles(before: message) }
            }
        }
        .opacity(visible ? 1 : 0)
        .animation(.easeOut(duration: 0.12), value: visible)
    }

    private var text: String { message.blocks.filter { $0.kind == .text }.map(\.text).joined(separator: "\n") }

    private func action(_ icon: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.system(size: 11.5)).frame(width: 26, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.secondary).help(help).accessibilityLabel(help)
    }
}

/// Rewind choices for the context menu of a prompt.
struct UserMessageMenu: View {
    let message: ChatMessage
    let conversation: Conversation

    var body: some View {
        Button("Copy Prompt") { CopyBar.put(message.blocks.filter { $0.kind == .text }.map(\.text).joined(separator: "\n")) }
        if conversation.canRewind(message) {
            Divider()
            Button("Edit & Resend in New Branch") { conversation.branch(before: message) }
            Button("Restore Code to Before This Prompt…") { conversation.restoreFiles(before: message) }
            Button("Restore Code and Edit in New Branch…") { conversation.restoreFiles(before: message, thenEdit: true) }
        }
    }
}

/// Normal view hides thinking, so while Claude only thinks there is otherwise nothing to show that it is working.
struct ThinkingPulse: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "brain").symbolEffect(.pulse)
            Text("Thinking…").font(.callout)
        }
        .foregroundStyle(.secondary)
        .accessibilityLabel("Claude is thinking")
    }
}
