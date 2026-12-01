import SwiftUI

@main
struct TarnApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Tarn", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 540)
                .task {
                    delegate.model = model
                    await model.boot()
                    delegate.openPending()
                }
        }
        .defaultSize(width: 1180, height: 800)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Chat") { model.newChat() }.keyboardShortcut("n")
                Button("Search Chats") { model.searchOpen = true }.keyboardShortcut("k")
            }
            CommandGroup(after: .newItem) {
                Button("Ask About Your Screen…") { Task { await model.screenAsk?.begin(.fresh) } }
                    .disabled(!model.booted || !model.settings.onboarded)
                Button("Find a File…") { model.files?.show("find") }.keyboardShortcut("f", modifiers: [.command, .shift]).disabled(!model.booted)
                Button("Tidy Files…") { model.files?.chooseAndTidy() }.disabled(!model.booted)
                Divider()
                Button("Back Up Chats…") { model.exportBackup() }.disabled(!model.booted)
            }
            CommandGroup(after: .sidebar) {
                Picker("Appearance", selection: Binding(get: { model.settings.theme }, set: { v in model.update { $0.theme = v } })) {
                    ForEach(ThemeChoice.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                .disabled(!model.booted)
            }
            CommandGroup(replacing: .help) {
                Link("Tarn on GitHub", destination: URL(string: "https://github.com/Rishab87/tarn")!)
                Link("Report a Problem", destination: URL(string: "https://github.com/Rishab87/tarn/issues")!)
                Button("Show Tarn’s Data Folder") { NSWorkspace.shared.open(Paths.data) }
            }
        }

        Window("Files", id: "files") {
            FilesWindow()
                .environment(model)
        }
        .defaultSize(width: 980, height: 640)
        .windowToolbarStyle(.unified)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if !model.booted {
                Color.clear
            } else if !model.settings.onboarded {
                OnboardingView()
            } else {
                MainView()
            }
        }
        .onChange(of: model.openSettingsRequest) { openSettings() }
        .onChange(of: model.booted) {
            model.screenAsk?.openWindow = openWindow
            model.files?.openWindow = openWindow
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    /// With "Ask about your screen" on, Tarn keeps running after its window closes so ⌥⌘ still works.
    @MainActor
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !(model?.settings.screenAsk ?? false) }

    /// Files and folders dropped on the Dock icon (or opened with Tarn): offer to tidy them.
    @MainActor
    func application(_ application: NSApplication, open urls: [URL]) {
        pendingOpen += urls.filter(\.isFileURL)
        if model?.booted == true { openPending() }
    }

    /// A drop can launch Tarn; then the files wait until it has started.
    private var pendingOpen: [URL] = []

    @MainActor
    func openPending() {
        guard !pendingOpen.isEmpty, let files = model?.files else { return }
        files.planTidy(pendingOpen)
        pendingOpen = []
    }

    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        // Closing Tarn frees the model's memory immediately.
        model?.shutdown()
    }
}
