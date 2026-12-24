# Architecture

Pitwall is a SwiftUI app that drives the user's own `claude` CLI. It owns no model access and no accounts: everything it knows comes from the CLI's JSON stream and from Claude Code's files in `~/.claude`.

```
SwiftUI views ──▶ Store (workspace, tabs, search, usage)
                    │
                    ├── Conversation (one per session; state machine over the event stream)
                    │       └── ClaudeRunner (one `claude -p` child process, JSON lines both ways)
                    └── History / TranscriptParser (reads ~/.claude/projects/**.jsonl)
```

All UI state types are `@MainActor` and `@Observable`. Child-process output is parsed on a background queue and handed to the main actor.

## Modules (`Sources/Pitwall`)

| File | Responsibility |
|---|---|
| `ClaudeRunner.swift` | Spawns `claude -p --input-format stream-json --output-format stream-json …` through a login shell (so the user's `PATH` applies). Writes user messages and control requests; routes `control_response`s to completions; one-shot helpers for the command catalog, session rename. |
| `Conversation.swift` | Turns stream events into messages (text, thinking, tool calls, results); tracks approvals, cost, context, stop/interrupt; live settings (model, permission mode); live-tail of a session file. |
| `Commands.swift` | Slash-command routing (native handlers vs forwarded text), the Terminal hand-off, local `!` shell, export, copy. |
| `Store.swift` | The workspace (opened folders), tabs, search scope, project list, usage windows, sheet routing. Persists to `UserDefaults`. |
| `History.swift` | Indexes sessions cheaply (head and tail of each transcript) and parses full transcripts incrementally (`TranscriptParser`). |
| `Derived.swift` | Per-session derived data from the transcript: changed files, live feed, to-do progress, plan. |
| `Agents.swift` | Tracks subagents from the `task_*` events (Agent view), stops one or all (`stop_task`), explains the concurrent-subagent limit error. |
| `Workflows.swift` | Tracks dynamic workflows (`task_type: "local_workflow"`): phases, agents, progress snapshots, stop. |
| `Worktrees.swift` | Git worktree sessions: `--worktree` launch flag, adopting the worktree folder the CLI reports, safe removal (`git worktree remove`), name rules. |
| `Crew.swift` | Orchestration: a lead session runs worker sessions through tools Pitwall serves it (`spawn_workers`, `list_workers`, `read_worker`, `send_to_worker`, `stop_worker`); reports wake the lead; limits and the approval gate. |
| `CrewFlow.swift` | Between a worker's turns: Pitwall's own check command and the send-back loop, workers that wait for others (`after`), races. |
| `CrewRadar.swift` | Conflicts between running workers: records each folder as a commit object through a temporary index (nothing in the folder changes) and tries pairs with `git merge-tree`. |
| `CrewMerge.swift` | Brings a worker's branch into the lead's checkout, on the user's click only: commits leftovers, tests the merge in memory, then merges. Also builds the worktree for a worker that continues others' work (that one is made by Pitwall, so `.worktreeinclude` is not applied to it). |
| `Transcript.swift` | Transcript view modes (Normal, Thinking, Verbose): which blocks show, and runs of quiet tool calls folded into one row with a summary. |
| `Rewind.swift` | Restore files to before a prompt (`rewind_files`, checkpoints) and branch the conversation from just before it (`--resume-session-at` + `--fork-session`); adopts prompt uuids from `--replay-user-messages`. |
| `Routines.swift` | Scheduled and saved tasks: the model, the schedule maths, the 30-second clock, persistence in Application Support. `Store.runRoutine` starts each run as a new background session. |
| `ReviewComments.swift` | Notes on lines of Claude's changes, sent together as one message. |
| `ParallelLimits.swift` | The documented limits on parallel work (20 subagents, depth 3, 16 workflow agents), read from Claude settings, and the warning thresholds. |
| `Models.swift` | Value types: blocks, messages, permission modes, catalog, approvals, memory limits. |
| `AppSettings.swift` | User preferences (Settings window): `claude` path, default mode, animation, quit confirmation. |
| `AppDelegate.swift` | Quit confirmation, stopping child processes on quit, opening folders from the Dock / Finder. |
| `Security.swift` | `LinkPolicy`: which URL schemes in untrusted model output may open. |
| `Views/` | Pit Wall (`Board`), tab bar, session list, chat, composer, inspector, sheets, theme (`HTB`). |

## Key decisions

- **Drive the CLI, don't reimplement it.** Skills, plugins, MCP, hooks and settings keep working because the real CLI runs them. The cost is depending on its (partly documented) headless protocol; see [CLAUDE_CODE_PROTOCOL.md](CLAUDE_CODE_PROTOCOL.md).
- **History is Claude Code's, not ours.** Pitwall has no database of conversations. It indexes `~/.claude` and keeps only preferences. That is why terminal and Pitwall sessions interoperate.
- **Workspace scoping.** `Store.owner(ofPath:)` maps every session to the deepest opened folder; nothing outside the workspace is listed, loaded or tailed. Transcripts load lazily on selection.
- **Not sandboxed.** The sandbox forbids launching the user's CLI and reading `~/.claude`. Hardened Runtime and notarization are used instead.
- **Pay only for what is on screen.** While Mission Control is showing, no transcript is loaded, no file is tailed and no command catalog is fetched; the periodic history rescan re-reads only files whose modification time changed. Idle CPU is 0%; the optional background animation costs a few percent, so it is off by default.
- **Parallel sessions are isolated with git worktrees, not by Pitwall.** A session started with `claude --worktree <name>` works in `<repo>/.claude/worktrees/<name>`; Pitwall switches the session's `cwd` to what the CLI reports, so diff, files, shell and terminal hand-off all follow the worktree. Nothing about worktrees is stored by Pitwall: the path itself says it is one (`Worktrees.name(inPath:)`). `-p` runs leave the worktree and its lock behind, so removal is an explicit action.
- **One process per session, kept alive between turns**; model and permission mode change live over control requests; effort, extra folders and Full access restart the process on the next send (resuming the same session).

- **Workers are ordinary sessions, not subagents.** The user can open one, answer it, or take over. Pitwall holds the rules rather than trusting the lead's prompt: every batch of workers needs the user's approval in every permission mode, workers never inherit Full access, their permission requests go to the user, a worker the user stopped can't be restarted by the lead, at most 4 are busy at once, and after 30 report-driven turns in a row the lead waits for the user.

## Concurrency

`ClaudeRunner` reads stdout on a private queue, splits lines, and `DispatchQueue.main.async`s each parsed event into `Conversation.handle`. Pending control-request completions are only touched on the main thread. File scans (`History.scan`) run in a detached task and publish to the store on the main actor.

## Security-sensitive spots

- Anything building a shell command quotes with `TerminalApp.quote` (`Commands.swift`).
- `Process` arguments are passed as an argv array via `exec "$0" "$@"`, never interpolated into a shell string.
- Transcripts are untrusted input: parsing is defensive (size caps per line, type checks, no force unwraps on external data).
- The revert action runs `git checkout -- <path>` only after a confirmation.

## Testing

`Tests/PitwallTests` (Swift Testing) covers pure logic and, through a fake `claude` that speaks the real wire protocol, the process, approval and interrupt paths: transcript parsing, history indexing, store scoping and tabs, command routing, derived data, shell quoting. The CLI itself is not spawned in tests. UI is verified manually; see the checklist in [CONTRIBUTING.md](../CONTRIBUTING.md).
