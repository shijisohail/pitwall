import Foundation
import AppKit
import Observation

/// User preferences (Settings, ⌘,). Stored in UserDefaults; nothing here is ever prompt or transcript content.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()
    private let defaults: UserDefaults

    /// Mode new sessions start in. Full access is deliberately not selectable as a default.
    var defaultPermission: PermissionMode { didSet { defaults.set(defaultPermission.rawValue, forKey: "defaultPermission") } }
    /// Empty = auto-detect `claude`.
    var claudePath: String {
        didSet { defaults.set(claudePath, forKey: "claudePath"); ClaudeRunner.pathOverride = claudePath.isEmpty ? nil : claudePath }
    }
    var animatedBackground: Bool { didSet { defaults.set(animatedBackground, forKey: "animatedBackground") } }
    /// The flat, VS Code Agents-window look: solid background, hairline borders, no glass cards, quiet header buttons.
    var flatStyle: Bool { didSet { defaults.set(flatStyle, forKey: "flatStyle") } }
    /// Show how many sessions need you on the Dock icon.
    var dockBadge: Bool { didSet { defaults.set(dockBadge, forKey: "dockBadge") } }
    /// After answering an approval, jump to the next session that needs you.
    var autoAdvance: Bool { didSet { defaults.set(autoAdvance, forKey: "autoAdvance") } }
    var confirmQuitWhileRunning: Bool { didSet { defaults.set(confirmQuitWhileRunning, forKey: "confirmQuit") } }
    /// Set once the user has seen (and dismissed) the one-time tip about macOS folder permissions.
    var permissionsTipDismissed: Bool { didSet { defaults.set(permissionsTipDismissed, forKey: "permissionsTipDismissed") } }
    /// The Agent view: track subagents and show them in the inspector's Agents tab. Opt-in (off by default); off also
    /// stops the tracking. Changing it tells every session to rebuild or clear its agents (see `Store`).
    var showAgents: Bool {
        didSet {
            defaults.set(showAgents, forKey: "showAgents")
            if showAgents != oldValue { NotificationCenter.default.post(name: .agentViewChanged, object: nil) }
        }
    }

    /// 0 = solid dark, 1 = as clear as the glass gets. Drives the window's see-through tint and how opaque cards are.
    var glassiness: Double { didSet { defaults.set(glassiness, forKey: "glassiness") } }
    /// How much of the near-black theme colour covers the desktop blur behind the window (0.80 at the default).
    var windowTint: Double { 0.95 - 0.6 * glassiness }
    /// Opacity of the dark fill under cards and buttons, so more glassiness lets more of the glass show (0.55 at the default).
    var cardFill: Double { 0.55 + (0.25 - glassiness) * 0.6 }

    /// Full screen that uses the row beside the camera notch, with tabs on either side of it. Off by default because it
    /// replaces macOS's own full screen (and its Spaces and Split View behaviour) with a custom one.
    var notchFullScreen: Bool {
        didSet { defaults.set(notchFullScreen, forKey: "notchFullScreen"); NotchFullScreen.shared.apply() }
    }

    /// A short sound when a session finishes its turn, so you can look away while it works. On by default.
    var soundOnFinish: Bool { didSet { defaults.set(soundOnFinish, forKey: "soundOnFinish") } }

    /// A macOS notification when a session needs you or finishes while you are in another app or another tab. On by default.
    var notifyWhenAway: Bool { didSet { defaults.set(notifyWhenAway, forKey: "notifyWhenAway") } }

    /// Offer every permission request and question to Coucou (the notch app) too, when it is running: answer in the notch
    /// or here, whichever comes first. See CoucouLink.
    var coucouLink: Bool { didSet { defaults.set(coucouLink, forKey: "coucouLink") } }

    /// Launch sessions with `--chrome` so the Claude in Chrome tools load (needs the Chrome extension). Opt-in: it adds
    /// browser tools to every session. Takes effect the next time a session's `claude` process starts.
    var claudeInChrome: Bool { didSet { defaults.set(claudeInChrome, forKey: "claudeInChrome") } }

    /// Start every new session in its own git worktree (`claude --worktree`), so sessions in one project cannot overwrite
    /// each other's files. Needs a git repository; other folders start normally. Off by default: it changes where edits land.
    var worktreePerSession: Bool { didSet { defaults.set(worktreePerSession, forKey: "worktreePerSession") } }

    /// Claude Code suggests your likely next prompt after each reply; Tab or → accepts it. Each suggestion is a small
    /// background request that counts toward plan usage, so it can be turned off. Applies to sessions started afterwards.
    var promptSuggestions: Bool { didSet { defaults.set(promptSuggestions, forKey: "promptSuggestions") } }

    /// Let the CLI checkpoint files before Claude edits them, so "Restore code to here" can undo a turn's edits.
    var fileCheckpoints: Bool { didSet { defaults.set(fileCheckpoints, forKey: "fileCheckpoints") } }

    /// How much of each turn the transcript shows (⌃O cycles).
    var transcriptMode: TranscriptMode { didSet { defaults.set(transcriptMode.rawValue, forKey: "transcriptMode") } }

    /// The session list beside the chat (⌃⌘S). Hidden, the chat gets the room.
    var sessionListOpen: Bool { didSet { defaults.set(sessionListOpen, forKey: "sessionListOpen") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = PermissionMode(rawValue: defaults.string(forKey: "defaultPermission") ?? "") ?? .acceptEdits
        defaultPermission = stored == .bypassPermissions ? .acceptEdits : stored
        claudePath = defaults.string(forKey: "claudePath") ?? ""
        flatStyle = defaults.object(forKey: "flatStyle") as? Bool ?? false
        dockBadge = defaults.object(forKey: "dockBadge") as? Bool ?? true
        autoAdvance = defaults.object(forKey: "autoAdvance") as? Bool ?? true
        animatedBackground = defaults.object(forKey: "animatedBackground") as? Bool ?? false     // costs ~4% CPU while idle, so opt-in
        confirmQuitWhileRunning = defaults.object(forKey: "confirmQuit") as? Bool ?? true
        permissionsTipDismissed = defaults.object(forKey: "permissionsTipDismissed") as? Bool ?? false
        soundOnFinish = defaults.object(forKey: "soundOnFinish") as? Bool ?? true
        notifyWhenAway = defaults.object(forKey: "notifyWhenAway") as? Bool ?? true
        coucouLink = defaults.object(forKey: "coucouLink") as? Bool ?? true
        glassiness = min(1, max(0, defaults.object(forKey: "glassiness") as? Double ?? 0.25))
        notchFullScreen = defaults.object(forKey: "notchFullScreen") as? Bool ?? false
        showAgents = defaults.object(forKey: "showAgents") as? Bool ?? false
        claudeInChrome = defaults.object(forKey: "claudeInChrome") as? Bool ?? false
        worktreePerSession = defaults.object(forKey: "worktreePerSession") as? Bool ?? false
        promptSuggestions = defaults.object(forKey: "promptSuggestions") as? Bool ?? true
        fileCheckpoints = defaults.object(forKey: "fileCheckpoints") as? Bool ?? true
        transcriptMode = TranscriptMode(rawValue: defaults.string(forKey: "transcriptMode") ?? "") ?? .normal
        sessionListOpen = defaults.object(forKey: "sessionListOpen") as? Bool ?? true
        if !claudePath.isEmpty { ClaudeRunner.pathOverride = claudePath }
    }
}

extension Notification.Name {
    /// Posted when the Agent view is switched on or off.
    static let agentViewChanged = Notification.Name("pitwall.agentViewChanged")
}

/// The "session finished" sound. A system sound, so nothing is bundled; `play` is swappable for tests.
enum FinishSound {
    nonisolated(unsafe) static var play: () -> Void = { NSSound(named: "Glass")?.play() }

    @MainActor static func playIfEnabled() { if AppSettings.shared.soundOnFinish { play() } }
}
