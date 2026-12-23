import SwiftUI

// Where the license key shows: Settings → License, the field onboarding uses, and the card and the
// message box when this Mac has no key.

/// Settings → License.
struct LicensePane: View {
    @Environment(AppModel.self) private var model
    @State private var confirmRemove = false
    @State private var copied = false

    var body: some View {
        let licensing = model.licensing
        Form {
            Section {
                switch licensing.status {
                case .ownedBefore:
                    row("Tarn is yours, free", "You had Tarn before it was sold, so there is nothing to buy. Updates are included.")
                case .paid:
                    row("Tarn is yours", "You have \((licensing.record.tier ?? .tarn).line). Thank you for buying it.")
                case .needsKey:
                    row("This Mac has no license key", "Tarn is \(License.price), once, for 1 Mac. There is no subscription. Your chats are still here to read and back up.")
                }
                if licensing.record.ended {
                    Text("The key on this Mac stopped working. That happens after a refund, or when the key is removed on another Mac. Paste it again, or write to \(License.contact).")
                        .foregroundStyle(Color.warning)
                }
            }
            switch licensing.status {
            case .ownedBefore:
                EmptyView()
            case .paid:
                Section {
                    LabeledContent("License key") {
                        HStack(spacing: 10) {
                            Text(licensing.record.key.map(License.masked) ?? "").monospaced()
                            // Universal Clipboard carries it to a Mac nearby on the same Apple Account, ready to paste.
                            Button(copied ? "Copied" : "Copy") { copyKey() }.disabled(licensing.record.key == nil)
                        }
                    }
                    LabeledContent {
                        Button(licensing.busy ? "Removing…" : "Remove…") { confirmRemove = true }.disabled(licensing.busy)
                    } label: {
                        Text("Remove from this Mac")
                        let macs = (licensing.record.tier ?? .tarn).macs
                        Text(macs == 1
                             ? "This key is for 1 Mac. Moving to a new one? Remove it here first, then paste it into Tarn there."
                             : "This key works on up to \(macs) Macs: paste it into Tarn on each one. Remove it here to free this Mac’s place.")
                    }
                    if let problem = licensing.problem { Text(problem).foregroundStyle(Color.warning) }
                }
                .confirmationDialog("Remove the key from this Mac?", isPresented: $confirmRemove) {
                    Button("Remove", role: .destructive) { Task { await licensing.remove() } }
                } message: {
                    Text("Keep the email with your key: you need it to use Tarn here again.")
                }
            case .needsKey:
                Section {
                    LabeledContent {
                        Button("Buy Tarn") { model.buyTarn() }
                    } label: {
                        Text("Buy Tarn for \(License.price)")
                        Text("You pay in your browser, then Tarn unlocks by itself. Full refund within \(License.refundDays) days, no questions asked.")
                    }
                }
                Section {
                    LicenseKeyField()
                    Button("Open the page you saw after paying") { NSWorkspace.shared.open(License.thanksURL) }.buttonStyle(.link)
                } header: {
                    Text("Already bought it?")
                } footer: {
                    Text("Tarn sends the key and your Mac’s model to the license server, Dodo Payments. Nothing else.").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        // A key that came by link keeps the reason it was refused.
        .onAppear { if licensing.offered == nil { licensing.problem = nil } }
    }

    private func copyKey() {
        guard let key = model.licensing.record.key else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private func row(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title3.weight(.semibold))
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Paste the key, press Activate.
struct LicenseKeyField: View {
    @Environment(AppModel.self) private var model
    @State private var key = ""

    var body: some View {
        let licensing = model.licensing
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                TextField("License key", text: $key, prompt: Text("Paste your license key"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .onSubmit(activate)
                    .onChange(of: key) { if key != licensing.offered { licensing.problem = nil } }
                    .onChange(of: licensing.offered, initial: true) { if let k = licensing.offered { key = k } }
                Button(licensing.busy ? "Checking…" : "Activate", action: activate)
                    .disabled(licensing.busy || License.tidy(key).isEmpty)
            }
            if let problem = licensing.problem {
                Text(problem)
                    .font(.callout)
                    .foregroundStyle(Color.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func activate() {
        Task { if await model.activateLicense(key) { key = "" } }
    }
}

/// Over the main window when this Mac has no key: it was removed, or refunded. It can be closed:
/// the chats stay readable.
struct LicenseCard: View {
    @Environment(AppModel.self) private var model
    @State private var enteringKey = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.32).ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture {}
            VStack(alignment: .leading, spacing: 14) {
                Text("Tarn needs a license key")
                    .font(.display(24))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Tarn is \(License.price), once, for 1 Mac. No subscription, and your money back within \(License.refundDays) days, no questions asked. Your chats are all still here.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                let showsField = enteringKey || model.licensing.offered != nil
                if showsField { LicenseKeyField().padding(.vertical, 4) }
                HStack(spacing: 10) {
                    if !showsField {
                        Button("I have a key") { withAnimation(.smooth) { enteringKey = true } }.buttonStyle(.borderless)
                    }
                    Spacer()
                    Button("Not now") { withAnimation(.smooth) { model.keyCardOpen = false } }
                        .buttonStyle(.glass)
                        .keyboardShortcut(.cancelAction)
                    Button("Buy Tarn") {
                        // The key comes by email next, so the place to paste it is ready.
                        withAnimation(.smooth) { enteringKey = true }
                        model.buyTarn()
                    }
                    .primaryButton()
                }
            }
            .padding(24)
            .frame(width: 500)
            .glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.75)), in: .rect(cornerRadius: 24))
        }
        .transition(.opacity)
        .onAppear { if model.licensing.offered == nil { model.licensing.problem = nil } }
    }
}

/// In place of the message box when this Mac has no key.
struct NoLicenseComposer: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Tarn needs a license key").font(.headline)
                Text("Tarn is \(License.price), once, for 1 Mac. Your chats are still here to read.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Enter a key") { model.showLicense() }.buttonStyle(.glass)
            Button("Buy Tarn") { model.buyTarn() }.primaryButton()
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .accessibilityElement(children: .contain)
    }
}

extension AppModel {
    func buyTarn() { NSWorkspace.shared.open(License.buyURL) }

    /// The page after the checkout handed over the key. A Mac that already has Tarn ignores it.
    func unlock(with key: String) async {
        showMainWindow()
        guard licensing.status == .needsKey else { return }
        if await activateLicense(key) { return }
        // Not now: show the key with the reason, ready to try again.
        licensing.offered = key
        if settings.onboarded { keyCardOpen = true }
    }

    func showLicense() {
        settingsTab = "license"
        showSettingsWindow()
    }

    @discardableResult
    func activateLicense(_ key: String) async -> Bool {
        guard await licensing.activate(key, device: licenseDevice) else { return false }
        keyCardOpen = false
        showToast("Thank you. Tarn is yours on this Mac.")
        return true
    }
}
