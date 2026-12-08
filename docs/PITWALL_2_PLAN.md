# Pitwall 2: Claude Code, Desktop and Cowork features, and the UX overhaul

**Status (2026-12-08):** the "Built" rows are in the branch `feature/pitwall-2-overhaul`, typechecked, with unit tests (244 pass locally) and offscreen screenshots checked. "Next" rows are ordered by value. Protocol evidence: [CLAUDE_CODE_PROTOCOL.md](CLAUDE_CODE_PROTOCOL.md#rewind-branching-and-prompt-suggestions-verified-with-a-live-probe-cli-21325-2026-12-08).

Sources compared: the Claude Code changelog up to 2.1.339, the Claude Desktop **Code** tab docs (code.claude.com/docs/en/desktop), and the Cowork help center article ("Get started with Claude Cowork"). Pitwall drives the local CLI, so a feature is in scope when the CLI exposes it headlessly or Pitwall can do it locally.

## UX direction

Keep the identity (lime on near-black, monospaced labels, glass, the pit-wall metaphor). Change the structure:

1. **Less noise in the transcript.** View modes, as in Desktop: Normal folds quiet tool calls into one line, Thinking adds thinking, Verbose is the old view. Edits, to-dos, plans and questions stay visible because they carry the outcome.
2. **Keyboard first.** One command palette (⇧⌘P) for every action, setting, session, model, mode and slash command; a shortcuts list (⌘/); ⌃O for views; ⌃⌘S for the session list.
3. **Room for the chat.** The session list can hide; the inspector then fits at narrower widths.
4. **Act where you look.** Rewind actions on the prompt itself (hover), comments on the diff line itself, suggestions in the prompt box itself.
5. **Work that runs without you** (Cowork's main idea) shows on Pit Wall like any session, marked as a routine, with the next one due in the header.

## Feature matrix

| Feature (where it comes from) | How | Status |
|---|---|---|
| Transcript view modes, Normal/Thinking/Verbose (Desktop) | `Transcript.items`, ⌃O | Built |
| Command palette, shortcuts list (Desktop ⌘/) | `CommandPalette.swift` | Built |
| Suggested next prompt, Tab accepts (Desktop, CLI) | `--prompt-suggestions` → `prompt_suggestion` | Built |
| Rewind: restore code to before a prompt (CLI `/rewind`) | `rewind_files` with checkpointing env | Built |
| Rewind: edit a prompt and continue in a branch (CLI `/rewind`, Esc Esc) | `--resume-session-at <parentUuid> --fork-session` | Built |
| Comment on diff lines, send all (Desktop diff view) | Inspector ▸ Changes, one message | Built |
| Scheduled tasks (Cowork, Desktop, `/loop`) | Routines: local scheduler, a new session per run | Built |
| Archive sessions (Desktop) | Store, persisted ids, search still finds them | Built |
| Collapsible session list (Desktop session rail) | AppSettings.sessionListOpen | Built |
| Dictation (CLI `/voice`, Desktop) | macOS Dictation into the prompt box | Built |
| PR status card: checks, auto-merge, auto-fix (Desktop) | `gh pr view --json statusCheckRollup`, `gh pr merge --auto` | Next |
| Customize hub: skills, plugins, connectors with toggles (Cowork Customize) | `claude plugin list --json`, `claude plugin enable/disable`, `mcp_status` | Next |
| Project instructions card: view/edit CLAUDE.md, "Draft for me" (Desktop, Cowork folder instructions) | file editor + `/init` | Next |
| Code review card, "Apply fixes" (Desktop) | parse `/code-review` findings | Next |
| Split view: two sessions side by side (Desktop) | second `SessionScreen` pane | Next |
| Outputs pane: files a session created, previewable (Cowork) | Write tool results + the file viewer | Next |
| Context breakdown by category (Desktop Context card) | `/context` text, parsed | Next |
| Integrated terminal pane (Desktop) | needs a terminal emulator; `!` shell covers most uses | Not planned |
| Cloud sessions, Remote Control, Dispatch (Desktop, Cowork) | `--remote-control` is interactive-only; Dispatch is being retired | Not planned |
| Cross-session messages (Desktop "work across sessions") | the CLI already delivers messages between local sessions; Pitwall shows them as user turns | Watch |

## Notes and risks

- **Restore points only cover sessions started with checkpointing on** (Pitwall sets the env var from now on) or edits made in the terminal. Older Pitwall edits answer "No file checkpoint found"; the note says why.
- **Routines run only while Pitwall is open**, unlike Cowork's cloud tasks. A missed run is caught up once if it is under a day old, so opening the Mac in the morning doesn't replay a week. A routine in "Ask first" waits on Pit Wall under Needs you.
- **Flags are feature-detected** from `claude --help`, so an older CLI never fails on `--prompt-suggestions`.
- Prompt suggestions cost a small request each; the setting is on by default, as in Desktop.
