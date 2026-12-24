import SwiftUI

@main
struct PitwallApp: App {
    @State private var store = Store.shared
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .frame(minWidth: 1000, minHeight: 640)
                .preferredColorScheme(.dark)
                .tint(HTB.green)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1340, height: 840)
        .commands {
            CommandGroup(replacing: .appInfo) { Button("About Pitwall") { AppInfo.showAbout() } }
            CommandGroup(replacing: .newItem) {
                Button("New Session") { store.newConversation() }.keyboardShortcut("n")
                Button("New Orchestrator") { store.newLead() }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("New Tab") { store.newConversation() }.keyboardShortcut("t")
                Button("Open Project…") { store.pickProject() }.keyboardShortcut("o")
                Divider()
                Button("Pit Wall") { store.showBoard = true }.keyboardShortcut("1")
                Button("Sessions") {
                    if store.current == nil { store.selection = store.filtered.first?.id }
                    store.showBoard = false
                }.keyboardShortcut("2")
                Button("Search All Sessions…") { store.sheet = .switcher }.keyboardShortcut("k")
                Button("Command Palette…") { store.sheet = .palette }.keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Routines…") { store.sheet = .routines }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Open in Terminal") { store.current?.openInTerminal() }.keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Stop Response") { store.current?.stop() }.keyboardShortcut(".")
                Button("Run in Background") { store.current?.backgroundForeground() }.keyboardShortcut("b")
                Divider()
                Button("View File…") {
                    let p = NSOpenPanel(); p.canChooseFiles = true; p.canChooseDirectories = false; p.allowsMultipleSelection = false
                    if let d = store.current?.cwd { p.directoryURL = URL(fileURLWithPath: d) }
                    if p.runModal() == .OK, let u = p.url { store.openFile(u.path) }
                }.keyboardShortcut("o", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .saveItem) {
                Button("Close Tab") { store.closeCurrentTab() }.keyboardShortcut("w")
                Button("Close Window") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w", modifiers: [.command, .shift])
            }
            CommandGroup(after: .toolbar) {
                Button("Cycle Transcript View (Normal, Thinking, Verbose)") {
                    AppSettings.shared.transcriptMode = AppSettings.shared.transcriptMode.next
                }.keyboardShortcut("o", modifiers: .control)
                Button(AppSettings.shared.sessionListOpen ? "Hide Session List" : "Show Session List") {
                    withAnimation(.snappy(duration: 0.25)) { AppSettings.shared.sessionListOpen.toggle() }
                }.keyboardShortcut("s", modifiers: [.control, .command])
                Divider()
                if AppSettings.shared.notchFullScreen {
                    Button(NotchFullScreen.shared.isFullScreen ? "Exit Full Screen" : "Enter Full Screen") { NotchFullScreen.shared.toggle() }
                        .keyboardShortcut("f", modifiers: [.control, .command])
                }
            }
            CommandMenu("Tabs") {
                Button("Next Tab") { store.cycleTab(1) }.keyboardShortcut("]", modifiers: [.command, .shift])
                Button("Previous Tab") { store.cycleTab(-1) }.keyboardShortcut("[", modifiers: [.command, .shift])
                Button("Next Tab (Control-Tab)") { store.cycleTab(1) }.keyboardShortcut(.tab, modifiers: .control)
                Button("Previous Tab (Control-Shift-Tab)") { store.cycleTab(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
            }
            CommandGroup(replacing: .help) {
                Button("Keyboard Shortcuts") { store.sheet = .shortcuts }.keyboardShortcut("/")
                Button("Copy Diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AppInfo.diagnostics(store: store), forType: .string)
                }
                if let url = AppInfo.repoURL {
                    Link("Pitwall on GitHub", destination: url)
                    Link("Report an Issue", destination: url.appending(path: "issues/new/choose"))
                }
            }
        }
        Settings { SettingsView().environment(store) }
    }
}
