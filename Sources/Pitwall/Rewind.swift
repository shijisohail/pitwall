import AppKit

/// Claude Code's `/rewind`, from the transcript: restore the files Claude edited after a message (the CLI's file
/// checkpoints, `rewind_files`), and edit a message and continue from there in a new branch (`--resume-session-at` with
/// `--fork-session`). The original session is never changed, so a branch can always be abandoned.
extension Conversation {
    /// Whether a prompt can be rewound to: it has a chain uuid and the session exists on disk.
    func canRewind(_ m: ChatMessage) -> Bool { m.role == .user && m.uuid != nil && sessionID != nil && !isRunning }

    /// Undo the file edits made from this message on, after showing which files would change.
    func restoreFiles(before m: ChatMessage, thenEdit: Bool = false) {
        guard let uuid = m.uuid, !isRunning else { return }
        withIdleRunner { [weak self] r in
            r.request("rewind_files", ["user_message_id": uuid, "dry_run": true]) { body in
                guard let self else { return }
                guard let b = body, b["canRewind"] as? Bool == true else {
                    let why = (body?["error"] as? String) ?? "the CLI couldn't read this message's checkpoint"
                    self.note("Can't restore code to this point: \(why). Restore points exist for edits made in the terminal, or in Pitwall with Settings ▸ New sessions ▸ Keep restore points on.")
                    return
                }
                let files = (b["filesChanged"] as? [String]) ?? []
                guard !files.isEmpty else {
                    self.note("No files changed after this message, so there is nothing to restore.")
                    if thenEdit { self.branch(before: m) }
                    return
                }
                let plus = b["insertions"] as? Int ?? 0, minus = b["deletions"] as? Int ?? 0
                guard Self.confirmRestore(files: files, cwd: self.cwd, plus: plus, minus: minus) else { return }
                r.request("rewind_files", ["user_message_id": uuid]) { done in
                    if done == nil { self.note("Restoring the files failed. Nothing was changed."); return }
                    self.note("Restored \(files.count) file\(files.count == 1 ? "" : "s") to how they were before “\(Self.excerpt(m))”.")
                    if thenEdit { self.branch(before: m) }
                }
            }
        }
    }

    /// A new session that continues from just before this message, with the message back in the prompt box to edit.
    func branch(before m: ChatMessage) {
        guard let uuid = m.uuid, let path = historyPath, let sid = sessionID,
              let index = messages.firstIndex(where: { $0.id == m.id }) else {
            note("This message can't be branched from yet: its session hasn't been saved.")
            return
        }
        let text = m.blocks.filter { $0.kind == .text }.map(\.text).joined(separator: "\n")
        let images = m.blocks.compactMap { $0.kind == .image ? $0.imageData.flatMap(NSImage.init(data:)) : nil }
        Task { [weak self] in
            let parent = await Task.detached(priority: .userInitiated) { History.parentUUID(of: uuid, path: path) }.value
            guard let self, let store = self.store else { return }
            guard let parent else { self.note("Couldn't find this message in the session's transcript."); return }
            let n: Conversation?
            if let at = parent {
                n = store.fork(self, from: sid, at: at, keeping: index)
            } else {        // the very first prompt: nothing to keep, so it is simply a new session
                n = store.newSession(like: self)
            }
            guard let n else { return }
            if !text.isEmpty { n.draftAppend.append(text) }
            n.draftImages += images
        }
    }

    /// Runs `body` with a live process, starting one (resuming this session, idle) if needed.
    private func withIdleRunner(_ body: @escaping (ClaudeRunner) -> Void) {
        if let r = runner, r.isAlive { body(r); return }
        if externallyActive { note("This session is active in a terminal. Use /rewind there."); return }
        do { try startRunner() } catch { note(error.localizedDescription); return }
        if let r = runner { body(r) }
    }

    private static func excerpt(_ m: ChatMessage) -> String {
        let t = m.blocks.first { $0.kind == .text }?.text ?? "(image)"
        let one = t.replacingOccurrences(of: "\n", with: " ")
        return one.count > 60 ? String(one.prefix(60)) + "…" : one
    }

    private static func confirmRestore(files: [String], cwd: String, plus: Int, minus: Int) -> Bool {
        let a = NSAlert()
        a.messageText = "Restore \(files.count) file\(files.count == 1 ? "" : "s") to before this message?"
        let shown = files.prefix(12).map { $0.hasPrefix(cwd + "/") ? String($0.dropFirst(cwd.count + 1)) : $0.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
        a.informativeText = shown.joined(separator: "\n") + (files.count > 12 ? "\n…and \(files.count - 12) more" : "")
            + "\n\nUndoes +\(plus) −\(minus) lines of Claude's edits since then. Edits you made yourself in these files are overwritten too. The conversation is kept."
        a.addButton(withTitle: "Restore Files"); a.addButton(withTitle: "Cancel")
        a.buttons.first?.hasDestructiveAction = true
        return a.runModal() == .alertFirstButtonReturn
    }

    /// The `--replay-user-messages` echo of a prompt we sent: keep its chain uuid on our copy of the message.
    func adoptReplayUUID(_ e: [String: Any]) {
        guard let uuid = e["uuid"] as? String, let m = e["message"] as? [String: Any] else { return }
        let sent: String
        if let s = m["content"] as? String { sent = s }
        else { sent = (m["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n") }
        // The newest prompt without a uuid whose text the echo ends with (a body can carry a prefix of local shell output).
        guard let i = messages.lastIndex(where: { $0.role == .user && $0.uuid == nil }) else { return }
        let mine = messages[i].blocks.filter { $0.kind == .text }.map(\.text).joined(separator: "\n")
        if mine.isEmpty || sent.hasSuffix(mine) { messages[i].uuid = uuid }
    }
}
