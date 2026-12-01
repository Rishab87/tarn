import AppKit
import SwiftUI

/// Calendar, Reminders and Notes: one row each, the same everywhere they are offered (onboarding,
/// the one-time card, Settings → Connectors). macOS is asked only when the person presses Allow
/// or switches one on.
struct LocalAppRow: View {
    enum Control { case toggle, allow }
    let app: LocalApp
    let control: Control
    var apps: LocalApps

    var body: some View {
        let on = apps.isOn(app)
        let refusal = on ? apps.access[app].flatMap { app.refusal($0) } : nil
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: app.symbol)
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                Text(refusal ?? app.line)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if refusal != nil {
                Button("Open System Settings") { apps.openSettings(app) }
                    .buttonStyle(.borderless)
            }
            switch control {
            case .toggle:
                Toggle(app.name, isOn: Binding(get: { apps.isOn(app) }, set: { apps.setOn(app, $0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            case .allow:
                if apps.ready(app) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Color.water)
                        .accessibilityLabel("\(app.name) allowed")
                } else if refusal == nil {
                    Button("Allow") { Task { await apps.turnOn(app) } }
                        .buttonStyle(.glass)
                }
            }
        }
        .animation(.smooth, value: apps.access[app])
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in apps.refresh() }
    }
}

/// Settings → Connectors: the "Built in" group above the connectors the person adds.
struct BuiltInConnectorsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            ForEach(LocalApp.allCases) { LocalAppRow(app: $0, control: .toggle, apps: model.localApps) }
        } header: {
            Text("Built in")
        } footer: {
            Text("On this Mac, with no account. Tarn shows you exactly what it will add or tick off, every time, and never changes or deletes what’s already there.")
                .foregroundStyle(.secondary)
        }
        .onAppear { model.localApps.refresh() }
    }
}

/// The onboarding screen after the model is chosen. Skipping leaves all three off.
struct LocalAppsStep: View {
    @Environment(AppModel.self) private var model
    var next: () -> Void

    var body: some View {
        let apps = model.localApps
        let any = LocalApp.allCases.contains { apps.ready($0) }
        VStack(spacing: 0) {
            Text("Your calendar, reminders and notes")
                .font(.display(40))
                .multilineTextAlignment(.center)
                .padding(.bottom, 10)
            Text("Tarn can use them right here on your Mac, with no account. It never adds anything without asking you first.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
                .padding(.bottom, 26)
            VStack(spacing: 14) {
                ForEach(LocalApp.allCases) { app in
                    LocalAppRow(app: app, control: .allow, apps: apps)
                    if app != LocalApp.allCases.last { Divider().opacity(0.5) }
                }
            }
            .padding(20)
            .frame(maxWidth: 520)
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
            .padding(.bottom, 26)
            Group {
                if any {
                    Button { apps.markOffered(); next() } label: { Text("Continue").frame(minWidth: 150) }
                        .primaryButton()
                } else {
                    Button { apps.markOffered(); next() } label: { Text("Skip for now").frame(minWidth: 150) }
                        .buttonStyle(.glass)
                }
            }
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
            Text("You can change these any time in Settings → Connectors.")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .padding(.top, 14)
        }
    }
}

/// Once, over the main window, for people who had Tarn before these existed.
struct LocalAppsIntroCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let apps = model.localApps
        let any = LocalApp.allCases.contains { apps.ready($0) }
        ZStack {
            Color.black.opacity(0.32).ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture {}
            VStack(alignment: .leading, spacing: 14) {
                Text("New: your calendar, reminders and notes")
                    .font(.display(24))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Tarn can use them on this Mac, with no account. It never adds anything without asking you first.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 12) {
                    ForEach(LocalApp.allCases) { LocalAppRow(app: $0, control: .allow, apps: apps) }
                }
                .padding(.vertical, 4)
                HStack(spacing: 10) {
                    Spacer()
                    if any {
                        Button("Done") { withAnimation(.smooth) { apps.markOffered() } }
                            .buttonStyle(.glass)
                            .keyboardShortcut(.defaultAction)
                    } else {
                        Button("Not now") { withAnimation(.smooth) { apps.markOffered() } }
                            .buttonStyle(.glass)
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
            .padding(24)
            .frame(width: 500)
            .glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.75)), in: .rect(cornerRadius: 24))
        }
        .transition(.opacity)
    }
}
