import SwiftUI

struct GitDeskApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var recents = RecentRepositoriesStore()
    @State private var updater = Updater()

    var body: some Scene {
        // One window per repository. The URL is restored automatically on relaunch.
        WindowGroup("GitDesk", for: URL.self) { $repositoryURL in
            RootView(repositoryURL: $repositoryURL)
                .environment(recents)
                .environment(appDelegate.windows)
                .frame(minWidth: 900, idealWidth: 1240, minHeight: 560, idealHeight: 800)
        }
        .defaultSize(width: 1240, height: 800)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .appInfo) {
                if updater.isConfigured {
                    Button("Check for Updates…", action: updater.checkForUpdates)
                        .disabled(!updater.canCheckForUpdates)
                }
            }
            RepositoryCommands(recents: recents)
            SidebarCommands()
            InspectorCommands()
            ToolbarCommands()
        }

        // Blame and history of one file. Never handles "open folder" events (those go to repositories).
        WindowGroup("Blame and History", for: FileWindowTarget.self) { $target in
            if let target {
                FileWindow(target: target)
                    .environment(appDelegate.windows)
            }
        }
        .handlesExternalEvents(matching: [])
        .defaultSize(width: 1000, height: 720)

        Settings {
            SettingsView()
                .environment(updater)
        }
    }
}
