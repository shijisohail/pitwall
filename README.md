<p align="center">
  <img src="docs/assets/banner.svg" alt="Pitwall: the pit wall for your Claude Code sessions" width="100%">
</p>

<h1 align="center">Pitwall: a native macOS app for Claude Code</h1>

<p align="center">
  <a href="https://github.com/shijisohail/pitwall/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/shijisohail/pitwall?style=flat-square&color=9fef00&label=release"></a>
  <a href="https://github.com/shijisohail/pitwall/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/shijisohail/pitwall/ci.yml?branch=main&style=flat-square&label=CI"></a>
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-111827?style=flat-square&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI-F05138?style=flat-square&logo=swift&logoColor=white">
  <a href="https://github.com/shijisohail/pitwall/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/shijisohail/pitwall?style=flat-square&color=9fef00&logo=github"></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-9fef00?style=flat-square"></a>
</p>

<p align="center">
  <b>A native macOS front end for <a href="https://docs.claude.com/en/docs/claude-code/overview">Claude Code</a>.</b><br>
  Run many sessions at once, approve their requests in one click, and watch every change land, all on a dark, terminal-flavoured board.
</p>

---

> ### 🎉 Pitwall v1.6.0 is out
> **[⬇️ Download Pitwall-1.6.0.dmg](https://github.com/shijisohail/pitwall/releases/download/v1.6.0/Pitwall-1.6.0.dmg)** · [Release notes](https://github.com/shijisohail/pitwall/releases/tag/v1.6.0) · [Changelog](CHANGELOG.md)
>
> New: **notifications** when a session needs you or finishes while you're elsewhere, **git worktree sessions**, a **Workflows** panel, a **Today** strip on Pit Wall, and live glow on working cards. 1.5.0 added an opt-in **Claude in Chrome** setting (Settings → Browser). 1.4.0 added a **glass look** with a Glassiness slider, an optional **full screen that puts the tabs around the camera notch**, a sound when a session finishes, and popups that scroll instead of pushing the prompt off the window. 1.3.2 added an **agents working** badge and draggable tabs. 1.3.1 named chats after the first reply and added Pin to Top. 1.3.0 added `/btw` side questions that work while Claude is busy, a **Tasks** bar for its background commands, live `!` shell output, a **built-in file viewer**, and replies you can select across paragraphs and copy. 1.2.2 added typing anywhere in a chat and highlighted prompt keywords.
>
> The first builds are *ad-hoc signed, not notarized*, so macOS asks you to approve them once. See [Install](#install) (it takes ten seconds).

🌐 **Website: [shijisohail.github.io/pitwall](https://shijisohail.github.io/pitwall/)**

⭐ **If Pitwall is useful to you, [star the repo](https://github.com/shijisohail/pitwall).** It is the easiest way for other Claude Code users to find it.

## What is Pitwall?

Pitwall is a free, open-source **Claude Code GUI for Mac**: a native desktop app (SwiftUI) that lets you run and supervise **multiple Claude Code sessions in parallel**, such as several AI coding agents working on different projects. Instead of juggling terminal tabs, you get one board that shows which sessions are working, which are waiting on you, and which are done, with tool-permission prompts you can answer in one click and a live view of every file Claude changes.

## Why Pitwall?

Claude Code is brilliant in a terminal, until you have four sessions going, one is waiting for permission to run a command, another finished ten minutes ago, and you can't remember which tab is which.

Pitwall is the **pit wall**: the place the engineers watch every car at once. It drives your own `claude` CLI, so your login, settings, skills, plugins, MCP servers and session history all carry over. Nothing is re-implemented and nothing leaves your Mac.

## Features

<table>
<tr>
<td width="50%" valign="top">

#### 🏁 Pit Wall board
Every session as a card in **Working**, **Needs you** and **Done today**, with a live feed of the last steps, to-do progress, cost, and **Allow / Always / Deny buttons right on the card**.

</td>
<td width="50%" valign="top">

#### 🗂 Tabs, many sessions at once
Browser-style tabs: drag to reorder, switch with <kbd>⌃Tab</kbd>. Closing a tab never stops a session; it keeps working in the background.

</td>
</tr>
<tr>
<td valign="top">

#### 📂 Open only what you choose
Pitwall shows and loads just the project folders you open, as many as you like. Closing one only hides it; your history is never deleted.

</td>
<td valign="top">

#### 🕘 Your real history
Reads Claude Code's own transcripts in `~/.claude`: terminal sessions appear here and Pitwall sessions appear in your terminal. A session running in a terminal **updates live**.

</td>
</tr>
<tr>
<td valign="top">

#### ✅ Native approvals
Tool permissions, Claude's multiple-choice questions and plan approval show up as proper cards, with "always allow" for the commands you trust.

</td>
<td valign="top">

#### 🔍 Inspector
A live **Changes** diff (with revert), the **Plan** and to-dos, **Context** usage, and every **Files** touched, beside the conversation.

</td>
</tr>
<tr>
<td valign="top">

#### ⌨️ Every command, native where it matters
<kbd>/</kbd> opens a menu of every command, skill, plugin command and MCP prompt you have. <kbd>@</kbd> mentions files, <kbd>!</kbd> runs a shell command, and you can paste or drop images.

</td>
<td valign="top">

#### 🔁 Switch anything, live
Model, effort and permission mode change mid-session. Fork a session, rename it, export it, or **hand it to Terminal** with <kbd>⇧⌘T</kbd>.

</td>
</tr>
</table>

**Orchestrator** (<kbd>⇧⌘N</kbd>): talk to one lead agent that splits the goal and runs worker agents for you, each a normal session in its own git worktree. You approve every batch, see their questions in one chat, and review and merge their work. Pitwall runs your tests on each result itself, hands finished work from one worker to the next, races several attempts at one job for you to compare, spots merge conflicts while workers are still typing, and draws it all as a live map.

**Parallel work:** start a session in its own **git worktree** so it can't collide with another session in the same project, watch **dynamic workflows** (phases and agents) in their own panel, and stop any subagent from the Agent view. **While Claude works**, ask a quick side question with `/btw` (answered on the side, without interrupting it), watch and stop its background commands in the **Tasks** bar (<kbd>⌘B</kbd> moves a running command to the background), and run `!` shell commands with live output and a Stop button. **Built-in viewer:** click any file name in a reply to read it in Pitwall: Markdown rendered, code with line numbers, JSON pretty-printed, images, PDFs, and Office files, audio and video through Quick Look. <kbd>⇧⌘O</kbd> views any file.

**New in 2.0:** **Routines** run a prompt on a schedule (or on demand) as a fresh session, like Cowork's scheduled tasks; **rewind** a session by restoring the code to before any prompt or editing that prompt into a new branch; a **suggested next prompt** you take with <kbd>Tab</kbd>; **Normal / Thinking / Verbose** transcript views (<kbd>⌃O</kbd>) that fold tool noise into one line; **comments on diff lines** sent to Claude in one go; a **command palette** (<kbd>⇧⌘P</kbd>); and **archived** sessions.

Plus: a 5-hour and 7-day **usage meter**, ⌘K **search across every session and prompt**, **Settings** (⌘,), a quit-confirmation if sessions are still working, folders opened from the Dock, VoiceOver labels and Reduce Motion support.

### The board, at a glance

```text
┌─ PIT_WALL ─────────────────────────────────────────────────────────────────────────────┐
│  WORKING · 2              NEEDS YOU · 1                DONE TODAY · 3                  │
│  ┌──────────────────┐     ┌──────────────────────┐     ┌──────────────────┐            │
│  │ core-service    │     │ core-service        │     │ Migrate jobs     │            │
│  │ Refactor auth    │     │ Add rate limiting    │     │ 12 files +318 −140│           │
│  │ ✓ Read middleware│     │ Claude wants to run  │     └──────────────────┘            │
│  │ ✓ Edit +2 −1     │     │ $ npm install …      │     ┌──────────────────┐            │
│  │ › npm test …     │     │ [Allow][Always][Deny]│     │ Receipt PDF bug  │            │
│  │ ▓▓▓▓▓░░░ 3 of 5  │     └──────────────────────┘     └──────────────────┘            │
│  └──────────────────┘                                                                  │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

*(A layout sketch.)*

## Install

**Requirements:** macOS 26 (Tahoe) or later, Apple silicon or Intel, and [Claude Code](https://docs.claude.com/en/docs/claude-code/setup) installed and signed in.

1. **[Download the latest `.dmg`](https://github.com/shijisohail/pitwall/releases/latest)** and open it.
2. Drag **Pitwall** onto **Applications**.
3. Open it. **The first time, macOS will say it can't verify the developer.** That's expected for an unsigned open-source build. Approve it once:
   - open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to Pitwall, **or**
   - run `xattr -dr com.apple.quarantine /Applications/Pitwall.app` in Terminal.
4. Click **Choose Folder…** and pick a project.

> Only approve builds you trust. Compare the `.dmg`'s SHA-256 with the `.sha256` file on the release (`shasum -a 256 -c Pitwall-1.6.0.dmg.sha256`), or build it yourself from source below. A copy you build on your own Mac never shows the warning.

### Folder permission pop-ups

macOS asks separately for Documents, Desktop, Downloads, network volumes and more, the first time Claude Code (or a command it runs) touches each place. Allow the ones you use; that is all it takes. To skip the pop-ups, grant **Full Disk Access** once (Settings → Permissions in Pitwall has a button for it). It is optional.

Builds that aren't signed with a stable certificate, such as the unsigned releases and anything you build yourself, are re-identified by macOS on every update or rebuild, so it asks again, and a Full Disk Access grant given to the previous build stops applying. If pop-ups return after an update even though Pitwall still looks switched on under Full Disk Access, select it in that list, click **−**, and add it again (or run `tccutil reset All io.github.shijisohail.pitwall` and grant it afresh). To avoid that when building from source, run `Scripts/setup-local-signing.sh` once; `Scripts/build.sh` then keeps the same identity across rebuilds. The script adds a self-signed certificate and its key to your login keychain and trusts it for code signing for your user, so use it on your own development Mac only; delete "Pitwall Local Signing" in Keychain Access to undo it. Developer ID releases (see [RELEASING](docs/RELEASING.md)) keep your answers across updates.

## Quick start

1. **Open a project** (⌘O, or drop a folder on the window or the Dock icon).
2. **Start a session** (⌘N) and type a prompt. Press <kbd>/</kbd> for commands, <kbd>@</kbd> for files.
3. When Claude needs something, a card appears: **Allow**, **Always**, or **Deny** (with a note to redirect it).
4. Start a second session in another tab. Watch them both on the **Pit Wall** (⌘1).
5. Open the **Inspector** to see exactly what changed, and revert a file with one click.

## Keyboard shortcuts

| | |
|---|---|
| <kbd>⌘N</kbd> / <kbd>⌘T</kbd> | New session (tab) |
| <kbd>⌘W</kbd> / <kbd>⇧⌘W</kbd> | Close tab / close window |
| <kbd>⌃Tab</kbd> · <kbd>⌃⇧Tab</kbd> · <kbd>⇧⌘]</kbd> · <kbd>⇧⌘[</kbd> | Next / previous tab |
| <kbd>⌘1</kbd> / <kbd>⌘2</kbd> | Pit Wall / Sessions |
| <kbd>⌘K</kbd> | Search every session and prompt |
| <kbd>⌘O</kbd> | Open one or more project folders |
| <kbd>⇧⌘T</kbd> | Continue this session in Terminal |
| <kbd>⌘.</kbd> · <kbd>Esc</kbd> | Stop the current response |
| <kbd>⌘,</kbd> | Settings |
| <kbd>↑</kbd> in an empty prompt | Recall earlier prompts for this project |

## Commands

Anything the headless CLI can run (your skills, custom commands, `/compact`, `/context`, `/usage`, `/code-review`…) is passed straight through. Commands that normally only work inside Claude Code's terminal UI are implemented natively:

`/resume` · `/permissions` · `/hooks` · `/config` · `/memory` · `/status` · `/mcp` · `/add-dir` · `/plan` · `/rename` · `/export` · `/copy` · `/branch` · `/fork` · `/diff` · `/help` · `/skills` · `/login` · `/logout` · `/doctor`

## How it works

```mermaid
flowchart LR
    UI["SwiftUI<br/>Pit Wall · tabs · inspector"] --> Store["Store<br/>workspace, tabs, search"]
    Store --> Conv["Conversation<br/>one per session"]
    Conv <-->|"stream-json + control requests"| CLI["claude -p<br/>(your CLI)"]
    Store --> Hist["History<br/>~/.claude transcripts"]
    CLI -.->|"writes"| Hist
```

Pitwall launches `claude -p --input-format stream-json --output-format stream-json` for each session and speaks its control protocol, so permission prompts, questions and plan approvals arrive as structured requests it can answer. Session history is Claude Code's own on-disk transcripts: Pitwall keeps no database of conversations. Details: [Architecture](docs/ARCHITECTURE.md) and [protocol notes](docs/CLAUDE_CODE_PROTOCOL.md).

## Privacy and security

- **No telemetry, no analytics, no accounts, and no network connections of its own.**
- It reads and writes only local files (`~/.claude` and the folders you open) and talks to the `claude` process it starts; that CLI talks to Anthropic under its own terms.
- Transcripts can contain secrets, so they stay on your Mac. Help → **Copy Diagnostics** shares versions and counts only, never paths or content.
- Links in model output can only open as web or mail links, never `file:` or app URLs.
- Pitwall is intentionally **not sandboxed** (the sandbox would block launching your CLI and reading `~/.claude`). It uses the Hardened Runtime. **Full access** mode asks for confirmation.

More: [PRIVACY.md](PRIVACY.md) · [SECURITY.md](SECURITY.md).

## Build from source

You need Xcode 26 (or the matching Command Line Tools).

```sh
git clone https://github.com/shijisohail/pitwall.git && cd pitwall
Scripts/build.sh run          # universal, hardened-runtime app at build/Pitwall.app, then opens it
swift test                    # 74 tests (needs a working Xcode toolchain)
UNSIGNED=1 Scripts/release.sh # builds dist/Pitwall-<version>.dmg
```

`Scripts/build.sh` calls `swiftc` directly, so it also works on a bare Command Line Tools install where `swift build` is broken. See [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/TESTING.md](docs/TESTING.md).

## Troubleshooting

- **"Claude Code wasn't found" banner:** install Claude Code, or choose its location in Settings (⌘,). Pitwall looks in `~/.local/bin`, Homebrew and your login shell's `PATH`.
- **"Not logged in" in a session:** click *Log in in Terminal* on the message, or run `claude auth login`.
- **macOS asks about Desktop / Documents / Downloads:** that is Claude Code, started by Pitwall, reaching a folder you opened. Allow it for the folders you want to work in.
- **"“Pitwall” was prevented from modifying apps on your Mac":** macOS's *App Management* protection, and it blocked the change, so nothing was modified. Pitwall itself never writes to other apps. Every command Claude runs (for example launching Chrome headless to test a page, or an installer) counts as Pitwall's to macOS, so a command that touches an app bundle is blocked and reported under Pitwall's name. To let such commands through, turn Pitwall on under System Settings → Privacy & Security → App Management; otherwise ignore the notice. If you build from source, run `Scripts/setup-local-signing.sh` once, because an ad-hoc build loses this permission on every rebuild.
- **"Live in a terminal" banner:** the session is also running in a terminal. Pitwall follows it read-only; use *Fork & Continue Here* to work on a copy.
- **Reporting a bug:** Help → **Copy Diagnostics**, and paste it into the issue.

## Known limitations

- No embedded terminal; Pitwall hands off to Terminal.app.
- `/rewind` checkpoints, a background-task panel and a light theme are not implemented yet.
- Subagent activity appears only as the parent's tool card, unless you turn on the optional Agent view (Settings → Agents, off by default).
- It relies on observed, only partly documented behaviour of Claude Code's headless protocol, so a CLI update can break something. Please [open an issue](https://github.com/shijisohail/pitwall/issues/new/choose) if it does.
- English only for now.

## FAQ

**Does Pitwall replace Claude Code?** No. It is a front end for it. Your CLI does all the work.

**Does it cost anything or need a separate login?** No. It uses the Claude Code installation and account you already have.

**Is it affiliated with Anthropic?** No. It is an independent community project. "Claude" and "Claude Code" are trademarks of Anthropic.

**Why isn't it sandboxed or in the Mac App Store?** Launching your CLI and reading `~/.claude` are impossible inside the App Sandbox.

## Star history

[![Star history chart](https://api.star-history.com/svg?repos=shijisohail/pitwall&type=Date)](https://star-history.com/#shijisohail/pitwall&Date)

## Contributing

Ways to help, from least to most effort: **⭐ star the repo**, tell a friend who uses Claude Code, [report a bug or suggest a feature](https://github.com/shijisohail/pitwall/issues/new/choose), improve the docs, or send a pull request.

Issues and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md). Need help? See [SUPPORT.md](SUPPORT.md).

## License

[MIT](LICENSE). Pitwall is an independent project and is not endorsed by Anthropic.
