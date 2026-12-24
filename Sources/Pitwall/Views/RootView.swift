import SwiftUI

struct RootView: View {
    @Environment(Store.self) private var store
    private let notch = NotchLayout.shared
    /// Changes when the screen changes (welcome, board, sessions), so the cockpit transition can run.
    /// Not the open session: switching chats swaps only the chat column (see SessionScreen), never the whole screen.
    private var screenKey: String { store.workspace.isEmpty ? "welcome" : store.showBoard || store.current == nil ? "board" : "session" }

    var body: some View {
        @Bindable var store = store
        HStack(spacing: 0) {
            Rail()
            VStack(spacing: 0) {
                if store.cliStatus == .missing { CLIMissingBanner() }
                if !store.workspace.isEmpty { TabBar() }
                // A ZStack so the screen leaving and the one arriving overlap instead of stacking.
                ZStack {
                    if store.workspace.isEmpty { Welcome().transition(.cockpit) }
                    else if store.showBoard { BoardView().transition(.cockpit) }
                    else if let c = store.current { SessionScreen(conversation: c).transition(.cockpit) }
                    else { BoardView().transition(.cockpit) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.smooth(duration: 0.4), value: screenKey)
            }
            .ignoresSafeArea(.container, edges: .top)      // tabs sit in the traffic-light row instead of under an empty strip
        }
        .ignoresSafeArea(.container, edges: notch.active ? .top : [])      // the notch row belongs to the tab bar
        .overlay(alignment: .topLeading) {
            if notch.active { FullScreenControls().padding(.leading, 12).padding(.top, 7) }      // no title bar in this full screen
        }
        .background {
            ZStack { AuroraBackground(); if !AppSettings.shared.flatStyle { CursorGlow().ignoresSafeArea() } }
        }
        .background(WindowAccessor { NotchFullScreen.shared.attach($0) })
        .dropDestination(for: URL.self) { urls, _ in store.openDropped(urls) }
        .sheet(item: $store.sheet) { SheetHost(kind: $0) }
        .environment(\.openURL, OpenURLAction { url in
            // A file named in a reply: open it, or reveal it if it is an app or script (never launch it).
            if url.scheme == FileLinks.scheme { MainActor.assumeIsolated { store.openFile(url.path) }; return .handled }
            return LinkPolicy.allows(url) ? .systemAction : .discarded
        })
        .foregroundStyle(HTB.text)
        .onChange(of: store.attentionCount, initial: true) { _, _ in updateDockBadge() }
        .onChange(of: AppSettings.shared.dockBadge) { _, _ in updateDockBadge() }
        // Looking at a finished session reads it. (An approval still needs an answer, so it keeps counting.)
        .onChange(of: store.selection) { _, _ in if !store.showBoard, let c = store.current { Triage.shared.markSeen(c) } }
        .onChange(of: store.showBoard) { _, board in if !board, let c = store.current { Triage.shared.markSeen(c) } }
        .task { await store.checkCLI(); store.startRoutines(); Triage.shared.startClock() }
        .task {
            await store.scan()
            // Pick up sessions started or changed in a terminal.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                await store.scan()
            }
        }
    }
}

extension RootView {
    /// The number of sessions that need you, on the Dock icon (like the VS Code application badge).
    fileprivate func updateDockBadge() {
        let n = store.attentionCount
        NSApp.dockTile.badgeLabel = AppSettings.shared.dockBadge && n > 0 ? "\(n)" : nil
    }
}

/// B: session list · chat · inspector.
struct SessionScreen: View {
    @Bindable var conversation: Conversation
    @AppStorage("inspectorOpen") private var inspectorOpen = true
    @Bindable private var settings = AppSettings.shared
    @Environment(Store.self) private var store
    private var side: SidePane { .shared }

    /// The chat opened to the side, if there is one and the window is wide enough for two chats.
    private func sideConversation(width: CGFloat) -> Conversation? {
        guard let id = side.id, id != conversation.id, width > (settings.sessionListOpen ? 236 : 0) + 1000 else { return nil }
        return store.conversations.first { $0.id == id }
    }

    var body: some View {
        GeometryReader { g in
            let sideChat = sideConversation(width: g.size.width)
            HStack(spacing: 0) {
                if settings.sessionListOpen {
                    SessionList().modifier(FloatingPanel()).transition(.move(edge: .leading).combined(with: .opacity))
                    if settings.flatStyle { divider }
                }
                // Only the chat (and the inspector below) belong to one session. Keying just them keeps the session list,
                // its scroll position and folded groups in place, and a short fade is far cheaper than blurring the screen.
                ZStack {
                    ChatView(conversation: conversation, inspectorOpen: $inspectorOpen).id(conversation.id)
                        .transition(.asymmetric(insertion: AnyTransition.opacity.animation(.easeOut(duration: 0.14).delay(0.05)),
                                                removal: AnyTransition.opacity.animation(.easeOut(duration: 0.05))))
                }
                .animation(.easeOut(duration: 0.14), value: conversation.id)
                if let sideChat {
                    divider
                    ChatView(conversation: sideChat, inspectorOpen: .constant(false), isSide: true).id(sideChat.id)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
                if sideChat == nil && inspectorOpen && g.size.width > (settings.sessionListOpen ? 1150 : 914) {
                    if settings.flatStyle { divider }
                    InspectorView(conversation: conversation).id(conversation.id).modifier(FloatingPanel()).transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
    }

    private var divider: some View { Rectangle().fill(.white.opacity(0.07)).frame(width: 1) }
}

/// Width of the left rail. The tab bar starts here, and needs it to line up with the notch.
let railWidth: CGFloat = 68

struct Rail: View {
    @Environment(Store.self) private var store
    @Namespace private var railNS
    private let spring = Animation.spring(response: 0.5, dampingFraction: 0.72)

    var body: some View {
        VStack(spacing: 12) {
            Color.clear.frame(height: 34)          // room for the traffic lights
            item("square.grid.2x2", "Pit Wall (⌘1)", active: store.showBoard, badge: store.attentionCount) { withAnimation(spring) { store.showBoard = true } }
            item("bubble.left.and.bubble.right", "Sessions (⌘2)", active: !store.showBoard) { withAnimation(spring) { showSessions() } }
            item("magnifyingglass", "Search all sessions (⌘K)", active: false) { store.sheet = .switcher }
            item("calendar.badge.clock", "Routines: scheduled and saved tasks (⇧⌘R)", active: false) { store.sheet = .routines }
            Spacer()
            item("folder.badge.plus", "Open or close projects (⌘O chooses a folder)", active: false) { store.sheet = .projects }
            item("command", "Command palette (⇧⌘P)", active: false) { store.sheet = .palette }
        }
        .padding(.vertical, 14).frame(width: railWidth)
        .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.07)).frame(width: 1) }
    }

    private func showSessions() {
        if store.current == nil { store.selection = store.filtered.first?.id }
        store.showBoard = false
    }

    private func item(_ icon: String, _ help: String, active: Bool, badge: Int = 0, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .frame(width: 42, height: 42)
                .background {
                    // One highlight that slides between the two destinations.
                    if active {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.20))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor.opacity(AppSettings.shared.flatStyle ? 0 : 0.35)))
                            .shadow(color: Color.accentColor.opacity(AppSettings.shared.flatStyle ? 0 : 0.25), radius: 10)
                            .matchedGeometryEffect(id: "railActive", in: railNS)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text("\(badge)").font(.system(size: 9.5, weight: .bold, design: .monospaced)).foregroundStyle(.black)
                            .padding(.horizontal, 4.5).frame(minWidth: 15, minHeight: 15)
                            .background(HTB.amber, in: Capsule())
                            .offset(x: 3, y: -3).transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.6), value: badge)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(help + (badge > 0 ? ": \(badge) need\(badge == 1 ? "s" : "") you" : "")).accessibilityLabel(help + (badge > 0 ? ", \(badge) need you" : ""))
    }
}

/// Shown until the `claude` CLI is found: Pitwall can't do anything without it.
struct CLIMissingBanner: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(HTB.amber)
            VStack(alignment: .leading, spacing: 2) {
                Text("Claude Code wasn't found").fontWeight(.semibold)
                Text("Pitwall drives the `claude` command-line tool. Install it, or point Pitwall at it.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Install Instructions") { NSWorkspace.shared.open(URL(string: "https://docs.claude.com/en/docs/claude-code/setup")!) }.buttonStyle(HTBSecondary())
            Button("Choose…") { choose() }.buttonStyle(HTBSecondary())
            Button("Retry") { Task { await store.checkCLI() } }.buttonStyle(HTBPrimary())
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(HTB.amber.opacity(0.10))
        .overlay(alignment: .bottom) { Rectangle().fill(HTB.amber.opacity(0.5)).frame(height: 1) }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.message = "Choose the claude executable"; p.prompt = "Use This"
        p.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/.local/bin")
        guard p.runModal() == .OK, let url = p.url else { return }
        AppSettings.shared.claudePath = url.path
        Task { await store.checkCLI() }
    }
}
