import SwiftUI

@main
struct TarnApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    /// The app delegate owns the model, so it boots at launch even when no window opens (Tarn
    /// opened by a Services request, or after quitting with its window closed).
    private var model: AppModel { delegate.model }

    var body: some Scene {
        Window("Tarn", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 540)
        }
        .defaultSize(width: 1180, height: 800)
        // Opening Tarn shows its window, even if it last quit with the window closed (Tarn keeps
        // running windowless while ⌥⌘ is on, so that is a common way to quit). Restoring "no
        // windows" would make Tarn seem not to open. Size and place are still remembered: the
        // window's frame autosave is separate from state restoration.
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.presented)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Chat") { model.newChat() }.keyboardShortcut("n")
                Button("Search Chats") { model.searchOpen = true }.keyboardShortcut("k")
            }
            CommandGroup(after: .newItem) {
                Button("Ask About Your Screen…") { Task { await model.screenAsk?.begin(.fresh) } }
                    .disabled(!model.booted || !model.settings.onboarded)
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

        Window("Tidy Files", id: "files") {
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
                    .overlay {
                        if model.licensing.status == .needsKey {
                            if model.keyCardOpen { LicenseCard() }
                        }
                        // Once, for people updating from a version where ⌥⌘ was off by default.
                        else if model.showsScreenAskIntro { ScreenAskIntroCard() }
                        // Once, for people who had Tarn before Calendar, Reminders and Notes.
                        else if model.localApps.introOpen { LocalAppsIntroCard() }
                        // Once, for people who had Tarn before it could type and listen.
                        else if model.typeIntroOpen { TypeIntroCard() }
                    }
                    .animation(.smooth, value: model.keyCardOpen)
                    .animation(.smooth, value: model.showsScreenAskIntro)
                    .animation(.smooth, value: model.localApps.introOpen)
                    .animation(.smooth, value: model.typeIntroOpen)
            }
        }
        .onChange(of: model.openSettingsRequest) { openSettings() }
        .onAppear { keepWindowActions() }
        .onChange(of: model.booted) { keepWindowActions() }
    }

    /// Hands SwiftUI's window actions to the parts of Tarn that open windows from outside any
    /// window: the ⌥⌘ box ("Continue in chat"), the Files window and the menu bar icon.
    private func keepWindowActions() {
        model.openWindowAction = openWindow
        model.openSettingsAction = openSettings
        model.screenAsk?.openWindow = openWindow
        model.files?.openWindow = openWindow
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var menuBar: MenuBarController?
    private var services: TextServices?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No question to another app (Accessibility) may hold Tarn up for macOS's default 6 seconds.
        AX.boundWaits()
        // Services first: when a Services request is what launched Tarn, AppKit delivers it as
        // soon as launching finishes, and the provider waits for the boot below.
        let services = TextServices(model: model)
        self.services = services
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()
        Task {
            await model.boot()
            // Files dropped on the Dock icon that launched Tarn were waiting for this.
            openPending()
            // Even so, SwiftUI occasionally starts Tarn with no window at all (seen several times
            // while testing, cause unknown). Tarn must never seem not to open, so
            // bring the window in, without taking the keyboard in case a Services request is what
            // launched it.
            try? await Task.sleep(for: .seconds(1))
            #if DEBUG
            // -TarnForgetWindowActions YES: test the path with no window ever created.
            if UserDefaults.standard.bool(forKey: "TarnForgetWindowActions") {
                for w in NSApp.windows where AppModel.isMainWindow(w) { w.close() }
                model.openWindowAction = nil
                model.openSettingsAction = nil
                try? await Task.sleep(for: .seconds(0.5))
            }
            #endif
            if !model.hasVisibleMainWindow { model.showMainWindow(activate: false) }
            let bar = MenuBarController(model: model)
            menuBar = bar
            bar.start()
            #if DEBUG
            bar.debugAutomation()
            #endif
        }
    }

    /// With ⌥⌘ or the quick bar on, Tarn keeps running after its window closes so they still work.
    /// The menu bar icon shows it is still there.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !model.worksWithoutWindow }

    /// Clicking the Dock icon with no window open brings the main window back. When no window has
    /// existed yet (so no SwiftUI action was kept), returning true lets SwiftUI create it.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows, model.openWindowAction != nil else { return true }
        model.showMainWindow()
        return false
    }

    /// Files and folders dropped on the Dock icon (or opened with Tarn): offer to tidy them.
    func application(_ application: NSApplication, open urls: [URL]) {
        pendingOpen += urls.filter(\.isFileURL)
        // The page after the checkout, unlocking Tarn. When the link launched Tarn, it waits too.
        if let key = urls.compactMap(License.key(in:)).first { pendingKey = key }
        if model.booted { openPending() }
    }

    /// A drop can launch Tarn; then the files wait until it has started.
    private var pendingOpen: [URL] = []
    private var pendingKey: String?

    func openPending() {
        if let key = pendingKey {
            pendingKey = nil
            Task { await model.unlock(with: key) }
        }
        guard !pendingOpen.isEmpty, let files = model.files else { return }
        files.planTidy(pendingOpen)
        pendingOpen = []
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Closing Tarn frees the model's memory immediately.
        model.shutdown()
    }
}
