import Foundation

/// A note you leave on a line of Claude's changes (Inspector ▸ Changes). Notes collect until you send them all as one
/// message, as with Claude Desktop's diff comments.
struct ReviewComment: Identifiable, Hashable {
    var id = UUID()
    var path: String
    /// The changed line the note is about, as shown (without its +/− sign); empty for a note on the whole file.
    var line: String
    var removed = false
    var text: String

    /// The message that asks Claude to act on `comments`, with each path relative to `cwd`.
    static func message(_ comments: [ReviewComment], cwd: String) -> String {
        var out = "Please address my review comments on your changes. For each one, make the change (or tell me why not):\n"
        for (i, c) in comments.enumerated() {
            let p = c.path.hasPrefix(cwd + "/") ? String(c.path.dropFirst(cwd.count + 1)) : c.path
            out += "\n\(i + 1). `\(p)`"
            let l = c.line.trimmingCharacters(in: .whitespaces)
            if !l.isEmpty { out += (c.removed ? ", on the removed line " : ", on ") + "`" + String(l.prefix(200)).replacingOccurrences(of: "`", with: "'") + "`" }
            out += ": " + c.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return out
    }
}
