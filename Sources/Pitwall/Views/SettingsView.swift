import SwiftUI

struct SettingsView: View {
    @Environment(Store.self) private var store
    @Bindable private var settings = AppSettings.shared
    @State private var confirmForget = false
    @State private var fullDiskAccess = Permissions.hasFullDiskAccess

    private var cliLine: String {
        switch store.cliStatus {
        case .unknown: "Checking…"
        case .ok(let v): v
        case .missing: "Not found"
        }
    }

    var body: some View {
        @Bindable var store = store
        Form {
            Section("Claude Code") {
                HStack {
                    TextField("Path to claude", text: $settings.claudePath, prompt: Text("Auto-detect"))
                    Button("Choose…") {
                        let p = NSOpenPanel(); p.message = "Choose the claude executable"; p.prompt = "Use This"
                        if p.runModal() == .OK, let u = p.url { settings.claudePath = u.path }
                    }
                }
                LabeledContent("Status") {
                    HStack(spacing: 8) {
                        Circle().fill(store.cliStatus == .missing ? HTB.red : HTB.green).frame(width: 8, height: 8).accessibilityHidden(true)
                        Text(cliLine).font(.system(.body, design: .monospaced))
                        Button("Re-check") { Task { await store.checkCLI() } }
                    }
                }
            }
            Section("New sessions") {
                Picker("Permission mode", selection: $settings.defaultPermission) {
                    ForEach(PermissionMode.allCases.filter { $0 != .bypassPermissions }) { Text($0.label).tag($0) }
                }
                Text(settings.defaultPermission.blurb).font(.caption).foregroundStyle(.secondary)
                Toggle("Confirm before quitting while sessions are working", isOn: $settings.confirmQuitWhileRunning)
                Toggle("Play a sound when a session finishes", isOn: $settings.soundOnFinish)
                Toggle("Notify me when a session needs me or finishes while I'm elsewhere", isOn: $settings.notifyWhenAway)
                Toggle("Let Coucou answer permission requests too (when it is running)", isOn: $settings.coucouLink)
                Toggle("Suggest my next prompt after each reply (Tab accepts)", isOn: $settings.promptSuggestions)
                    .help("Each suggestion is a small background request that counts toward your plan usage. Applies to sessions started afterwards.")
                Toggle("Keep restore points so code can be restored to before a prompt", isOn: $settings.fileCheckpoints)
                    .help("Claude Code checkpoints files before Claude edits them. Hover a prompt and choose Restore to undo what came after it.")
            }
            Section("Agents") {
                Toggle("Agent view", isOn: $settings.showAgents)
                Text("Off by default. When on, the inspector gets an Agents tab showing every subagent Claude spawns as a little bot, what each one is doing, and how many there are. Turning it off hides the tab and stops tracking. You can also switch it from a session's … menu.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Parallel work") {
                Toggle("Give each new session its own worktree", isOn: $settings.worktreePerSession)
                Text("Off by default. Each new session in a git project works in a separate checkout under .claude/worktrees on its own branch (worktree-…), so two sessions in the same project can't overwrite each other's files. Your project folder stays untouched until you merge. Folders that aren't git repositories start normally. You can also choose this per session: a project's … menu in the sidebar, or a new session's … menu.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Browser") {
                Toggle("Claude in Chrome", isOn: $settings.claudeInChrome)
                Text("Off by default. Starts sessions with --chrome so Claude can drive your Chrome (needs the Claude in Chrome extension, signed in to the same account). Applies to sessions started or restarted after you turn it on.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Appearance") {
                LabeledContent("Glassiness") {
                    HStack(spacing: 8) {
                        Text("Solid").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $settings.glassiness, in: 0...1).frame(width: 180)
                        Text("Clear").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("How see-through the window, cards and buttons are. Left is a solid dark window; right lets the desktop show through. Ignored when macOS Reduce Transparency is on.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Flat look (no glass, no floating panels)", isOn: $settings.flatStyle)
                Toggle("Dock badge: sessions that need you", isOn: $settings.dockBadge)
                Toggle("After answering an approval, go to the next session that needs you", isOn: $settings.autoAdvance)
                Toggle("Animate the background", isOn: $settings.animatedBackground)
                Text("Slowly drifting glows. Uses a few percent of a CPU core while the window is open, and is always off when macOS Reduce Motion is on.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Full screen") {
                Toggle("Use the area around the notch", isOn: $settings.notchFullScreen)
                Text("On a Mac with a camera notch, full screen puts the tabs in the menu-bar row, either side of the notch, instead of leaving a black strip. Replaces macOS's own full screen: use the green button or View ▸ Full Screen (⌃⌘F), and the same again to leave.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("History") {
                Toggle("Show sessions started by scripts and the SDK", isOn: $store.showAutomation)
                Button("Forget opened projects…", role: .destructive) { confirmForget = true }
                    .confirmationDialog("Close all opened projects?", isPresented: $confirmForget) {
                        Button("Close All Projects", role: .destructive) {
                            store.conversations.forEach { $0.teardown() }
                            store.workspace = []; store.tabs = []; store.focusProject = nil; store.selection = nil; store.showBoard = true
                        }
                    } message: { Text("Nothing is deleted. Your Claude Code history stays on disk.") }
            }
            Section("Permissions") {
                LabeledContent("Full Disk Access") {
                    HStack(spacing: 8) {
                        Circle().fill(fullDiskAccess ? HTB.green : Color.secondary.opacity(0.6)).frame(width: 8, height: 8).accessibilityHidden(true)
                        Text(fullDiskAccess ? "Granted" : "Not granted")
                    }
                }
                Text("macOS asks separately for Documents, Desktop, Downloads, network volumes and more, the first time Claude Code or a command it runs touches each one. Full Disk Access answers all of those once. It is optional: skip it if you would rather approve folder by folder.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Open Full Disk Access…") { Permissions.openFullDiskAccess() }
                    Button("Open Files & Folders…") { Permissions.openFilesAndFolders() }
                }
            }
            Section("Privacy") {
                Text("Pitwall has no telemetry and makes no network connections of its own. It reads Claude Code's local history and talks only to the `claude` process it launches.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 640)
        .preferredColorScheme(.dark)
        .task { if store.cliStatus == .unknown { await store.checkCLI() } }
        // Coming back from System Settings: re-check.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in fullDiskAccess = Permissions.hasFullDiskAccess }
    }
}
