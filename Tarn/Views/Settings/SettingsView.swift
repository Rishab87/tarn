import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            Tab("General", systemImage: "slider.horizontal.3", value: "general") { GeneralPane() }
            Tab("AI Model", systemImage: "cpu", value: "model") { ModelPane() }
            Tab("Memory", systemImage: "brain.head.profile", value: "memory") { MemoryPane() }
            Tab("Connectors", systemImage: "puzzlepiece.extension", value: "connectors") { ConnectorsPane() }
            Tab("Skills", systemImage: "sparkles", value: "skills") { SkillsPane() }
            Tab("Files", systemImage: "folder", value: "files") { FilesPane() }
            Tab("Chats & Backup", systemImage: "archivebox", value: "data") { DataPane() }
            Tab("Updates", systemImage: "arrow.triangle.2.circlepath", value: "updates") { UpdatesPane() }
            Tab("About", systemImage: "info.circle", value: "about") { AboutPane() }
        }
        .frame(width: 640, height: 560)
    }
}

private struct GeneralPane: View {
    @Environment(AppModel.self) private var model
    @State private var about = ""

    var body: some View {
        Form {
            Section {
                TextField("What should Tarn know about you?", text: $about,
                          prompt: Text("My name is Sam. I teach high-school biology. Keep answers short and use simple words."), axis: .vertical)
                    .lineLimit(3...6)
                    .onAppear { about = model.settings.aboutYou }
                    .onChange(of: about) { _, v in model.update { $0.aboutYou = String(v.prefix(4000)) } }
            } header: {
                Text("About you")
            } footer: {
                Text("Your name, what you do, how you like answers. Tarn reads this before every chat.").foregroundStyle(.secondary)
            }
            Section {
                Picker("Appearance", selection: Binding(get: { model.settings.theme }, set: { v in model.update { $0.theme = v } })) {
                    ForEach(ThemeChoice.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle(isOn: Binding(get: { model.settings.webSearch }, set: { v in model.update { $0.webSearch = v } })) {
                    Text("Search the web when needed")
                    Text("For news, prices and anything recent. Only the search words go to DuckDuckGo, and the addresses of pages Tarn opens go to those websites, never your chats, files or memory. Names, email addresses and phone numbers are taken out of searches, and Tarn opens a link it wasn’t given only after you agree.")
                }
                Toggle(isOn: Binding(get: { model.settings.keepMemoryOutOfSearches }, set: { v in model.update { $0.keepMemoryOutOfSearches = v } })) {
                    Text("Keep what Tarn remembers about you out of web searches")
                    Text("Names and other details from your memories, About you, calendar, reminders and notes are left out unless you type them in the chat. Places stay in.")
                }
                .disabled(!model.settings.webSearch)
                Toggle(isOn: Binding(get: { model.settings.thinking }, set: { v in model.update { $0.thinking = v } })) {
                    Text("Think before answering")
                    Text("Slower, but better at tricky questions, maths and planning.")
                }
                Toggle(isOn: Binding(get: { model.settings.menuBarIcon }, set: { v in model.update { $0.menuBarIcon = v } })) {
                    Text("Show Tarn in the menu bar")
                    Text("A small icon to ask Tarn, pause ⌥⌘, open Tarn or quit. It shows that Tarn is still running after you close its window.")
                }
                Toggle(isOn: Binding(get: { model.settings.memoryGuard }, set: { v in model.update { $0.memoryGuard = v } })) {
                    Text("Warn me when my Mac is low on memory")
                    Text("Suggests the lighter model or freeing Tarn’s memory when you run heavy apps.")
                }
                Picker(selection: Binding(get: { model.settings.idleUnloadMinutes }, set: { v in model.update { $0.idleUnloadMinutes = v } })) {
                    Text("After 5 minutes").tag(5)
                    Text("After 15 minutes").tag(15)
                    Text("After 30 minutes").tag(30)
                    Text("After 1 hour").tag(60)
                    Text("Never").tag(0)
                } label: {
                    Text("Free memory when Tarn isn’t in use")
                    Text("Tarn unloads its AI when idle and reloads it in seconds when you return.")
                }
            }
            ScreenAskSection()
        }
        .formStyle(.grouped)
    }
}

private struct ModelPane: View {
    @Environment(AppModel.self) private var model
    @State private var checking = false

    var body: some View {
        Form {
            if let hw = model.hardware {
                Section {
                    ForEach(Tier.allCases) { t in
                        if let p = model.picks.pick(t) { TierCard(tier: t, pick: p) }
                    }
                } header: {
                    Text("Picked for your \(hw.machineName) (\(hw.chipShort), \(hw.ramGB) GB)")
                } footer: {
                    Text("Both run entirely on your Mac and leave room for your other apps.").foregroundStyle(.secondary)
                }
            }
            Section {
                LabeledContent {
                    Button(checking ? "Checking…" : "Check now") {
                        checking = true
                        Task {
                            await model.checkModelUpdates()
                            checking = false
                            model.showToast(model.updates.isEmpty ? "Your AI is up to date." : "An update is available. See the banner in your chat.")
                        }
                    }
                    .disabled(checking)
                } label: {
                    Text("Check for model updates")
                    Text("Tarn checks every time it opens. Space used by models: \(Fmt.bytes(model.installed.reduce(0) { $0 + $1.size })).")
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct TierCard: View {
    @Environment(AppModel.self) private var model
    let tier: Tier
    let pick: ModelPick
    @State private var confirmDelete = false

    private var reclaimable: Int64 {
        let m = pick.model
        let hasVision = model.installed.first { $0.id == m.id }?.visionFileName != nil
        return m.file.size + (hasVision ? (m.vision?.size ?? 0) : 0)
    }

    var body: some View {
        let m = pick.model
        let installed = model.isInstalled(m.id)
        let active = model.activeModelId == m.id
        let mine = model.download.modelId == m.id && !model.download.isVision ? model.download : .idle
        let visionDL = model.download.modelId == m.id && model.download.isVision ? model.download : .idle
        let visionReady = model.installed.first(where: { $0.id == m.id })?.visionFileName != nil
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Fmt.tierLabel(tier, pick)).font(.headline)
                if active { Text("In use").font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 2).background(.quaternary, in: .capsule) }
                Spacer()
                switch mine {
                case .downloading(let p):
                    Button("Pause · \(Int(p.fraction * 100))%") { model.pauseDownload() }
                case .paused, .failed:
                    Button("Resume") { model.startDownload(m.id) }
                    Button("Cancel") { model.cancelDownload() }
                case .verifying:
                    Text("Checking…").foregroundStyle(.secondary)
                case .idle:
                    if installed && !active { Button("Use this model") { model.setTier(tier) } }
                    if !installed { Button("Download · \(Fmt.bytes(m.file.size))") { model.startDownload(m.id) } }
                    if installed {
                        Button("Remove from Mac…") { confirmDelete = true }
                    }
                }
            }
            Text(tier.blurb).foregroundStyle(.secondary)
            if tier == .bigger, let hw = model.hardware {
                Label(ModelFit.biggerWarning(pick, ramBytes: hw.ramBytes, budgetBytes: model.picks.budgetBytes), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(Color.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let speedUp = installed ? model.draftTokens(for: m.id) != nil : false
            let extra = speedUp ? m.mtp?.extra(context: pick.contextTokens) ?? 0 : 0
            Text("\(Fmt.bytes(m.file.size)) on disk · uses about \(Fmt.bytes(pick.footprintBytes + extra)) of memory while loaded")
                .font(.callout).foregroundStyle(.secondary)
            if installed, let line = model.speedUpLine(m.id) {
                Text(line).font(.callout).foregroundStyle(.secondary)
            } else if installed, model.fasterBuildAvailable(m.id), mine == .idle {
                HStack(spacing: 6) {
                    Text("A version that can answer faster is available").foregroundStyle(.secondary)
                    Button("Download · \(Fmt.bytes(m.file.size))") { model.getFasterBuild(m.id) }.buttonStyle(.link)
                }
                .font(.callout)
            }
            if case .downloading(let p) = mine { ProgressView(value: p.fraction).tint(Color.water) }
            if case .failed(_, let msg, _) = mine { Text(msg).font(.callout).foregroundStyle(.red) }
            if installed, let v = m.vision {
                HStack(spacing: 6) {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                    switch visionDL {
                    case .downloading(let p):
                        Text("Image understanding: downloading \(Int(p.fraction * 100))%").foregroundStyle(.secondary)
                    case .verifying:
                        Text("Image understanding: checking…").foregroundStyle(.secondary)
                    case .paused, .failed:
                        Text("Image understanding: download stopped").foregroundStyle(.secondary)
                        Button("Resume") { model.startDownload(m.id, vision: true) }.buttonStyle(.link)
                    case .idle:
                        if visionReady {
                            Text("Image understanding: ready").foregroundStyle(.secondary)
                        } else {
                            Text("Image understanding needs a \(Fmt.bytes(v.size)) add-on").foregroundStyle(.secondary)
                            Button("Download") { model.startDownload(m.id, vision: true) }.buttonStyle(.link)
                        }
                    }
                }
                .font(.callout)
            }
            DisclosureGroup("Details") {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    GridRow { Text("Model").foregroundStyle(.secondary); Text(m.name) }
                    GridRow {
                        Text("Size").foregroundStyle(.secondary)
                        Text(m.totalParamsB == m.activeParamsB ? "\(m.params) parameters" : "\(m.params) parameters, \(Int(m.activeParamsB))B active per word")
                    }
                    GridRow { Text("Conversation memory").foregroundStyle(.secondary); Text("about \((pick.contextTokens * 3 / 4).formatted()) words") }
                    GridRow { Text("License").foregroundStyle(.secondary); Link(m.license, destination: URL(string: m.licenseUrl)!) }
                    GridRow { Text("Source").foregroundStyle(.secondary); Link("huggingface.co/\(m.file.repo)", destination: m.pageURL) }
                }
                .font(.callout)
                .padding(.top, 4)
            }
            .font(.callout)
        }
        .padding(.vertical, 6)
        .confirmationDialog("Remove \(Fmt.tierLabel(tier, pick)) from this Mac?", isPresented: $confirmDelete) {
            Button("Remove and free \(Fmt.bytes(reclaimable))", role: .destructive) { model.removeModel(m.id) }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text(model.activeModelId == m.id && model.installed.count == 1
                 ? "This frees \(Fmt.bytes(reclaimable)). It’s your only AI, so chat stays locked until you download one again."
                 : "This frees \(Fmt.bytes(reclaimable)). You can download it again any time from here.")
        }
    }
}

private struct MemoryPane: View {
    @Environment(AppModel.self) private var model
    @State private var newFact = ""
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { model.settings.memoryEnabled }, set: { v in model.update { $0.memoryEnabled = v } })) {
                    Text("Remember things across chats")
                    Text("Tarn saves useful facts you share, like your name or preferences, and uses them in new chats. Stored only on this Mac.")
                }
                Text("Tarn can also search your earlier chats when you mention them.").font(.callout).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    TextField("Add something Tarn should remember", text: $newFact)
                        .onSubmit(add)
                    Button("Add", action: add).disabled(newFact.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if model.memories.isEmpty {
                    Text("Nothing saved yet. Tell Tarn something about yourself, or add it here.").foregroundStyle(.secondary)
                }
                ForEach(model.memories) { m in
                    HStack(alignment: .top) {
                        Text(m.text).textSelection(.enabled)
                        Spacer()
                        Button(role: .destructive) { model.deleteMemory(m.id) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help("Forget this")
                            .accessibilityLabel("Forget: \(m.text)")
                    }
                }
            } header: {
                Text("What Tarn remembers (\(model.memories.count))")
            }
            if !model.memories.isEmpty {
                Section {
                    Button("Forget everything…", role: .destructive) { confirmClear = true }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Forget all \(model.memories.count) memories?", isPresented: $confirmClear) {
            Button("Forget everything", role: .destructive) { model.clearMemories() }
        } message: {
            Text("Your chats stay; only the saved facts are deleted.")
        }
    }

    private func add() {
        let msg = model.rememberFact(newFact)
        if msg == "Saved to memory." { newFact = "" } else { model.showToast(msg, error: msg.hasPrefix("Not saved")) }
    }
}

private struct ConnectorsPane: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false

    var body: some View {
        Form {
            BuiltInConnectorsSection()
            Section {
                ForEach(model.connectors) { c in ConnectorRow(config: c) }
                if model.connectors.isEmpty { Text("No connectors yet.").foregroundStyle(.secondary) }
            } header: {
                Text("Connectors")
            } footer: {
                Text("Connectors let Tarn use other apps and services through the Model Context Protocol (MCP): notes, calendars, GitHub and more. Tarn asks before every action a connector takes.")
                    .foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Add connector…") { adding = true }
                    Button("Import from Claude Desktop") { model.importClaudeConnectors() }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $adding) { ConnectorForm() }
    }
}

private struct ConnectorRow: View {
    @Environment(AppModel.self) private var model
    let config: ConnectorConfig
    @State private var confirm = false

    var body: some View {
        let status = model.connectorStatus[config.id] ?? ConnectorStatus(state: config.enabled ? .connecting : .off)
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(config.name).font(.headline)
                Text(config.kind == .stdio ? ([config.command] + config.args).joined(separator: " ") : config.url)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                switch status.state {
                case .connected: Label("Connected · \(status.tools.count) tool\(status.tools.count == 1 ? "" : "s")", systemImage: "circle.fill").foregroundStyle(.green)
                case .connecting: Label("Connecting…", systemImage: "circle.dotted").foregroundStyle(.secondary)
                case .failed(let msg): Label(msg, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                case .off: Label("Off", systemImage: "circle").foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            Spacer()
            if case .failed = status.state { Button("Reconnect") { model.connect(config) } }
            Button(role: .destructive) { confirm = true } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove \(config.name)")
            Toggle("", isOn: Binding(get: { config.enabled }, set: { v in var c = config; c.enabled = v; model.upsertConnector(c) }))
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .confirmationDialog("Remove \(config.name)?", isPresented: $confirm) {
            Button("Remove", role: .destructive) { model.removeConnector(config.id) }
        }
    }
}

private struct ConnectorForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kind: ConnectorConfig.Kind = .http
    @State private var name = ""
    @State private var url = ""
    @State private var token = ""
    @State private var command = ""
    @State private var env = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a connector").font(.title2.weight(.semibold))
            Picker("Type", selection: $kind) {
                Text("Web address").tag(ConnectorConfig.Kind.http)
                Text("Program on this Mac").tag(ConnectorConfig.Kind.stdio)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Form {
                TextField("Name", text: $name, prompt: Text("Notion"))
                if kind == .http {
                    TextField("Address", text: $url, prompt: Text("https://mcp.example.com/mcp"))
                    SecureField("Access key (optional)", text: $token)
                } else {
                    TextField("Command", text: $command, prompt: Text("npx -y @modelcontextprotocol/server-filesystem ~/Documents"))
                    TextField("Settings (optional, one per line: KEY=value)", text: $env, axis: .vertical).lineLimit(2...4)
                }
            }
            .formStyle(.grouped)
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add connector") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return error = "Give the connector a name." }
        if kind == .http {
            let u = url.trimmingCharacters(in: .whitespaces)
            guard let parsed = URL(string: u), ["http", "https"].contains(parsed.scheme?.lowercased() ?? "") else {
                return error = "Enter the connector’s address, starting with https://"
            }
            let headers = token.isEmpty ? [:] : ["Authorization": "Bearer \(token.trimmingCharacters(in: .whitespaces))"]
            model.upsertConnector(ConnectorConfig(id: newId(), name: n, kind: .http, url: u, headers: headers, enabled: true))
        } else {
            let parts = splitArgs(command)
            guard let first = parts.first else { return error = "Enter the command that starts the connector." }
            var envMap: [String: String] = [:]
            for line in env.split(separator: "\n") {
                if let m = line.firstMatch(of: /^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$/) { envMap[String(m.1)] = String(m.2) }
            }
            model.upsertConnector(ConnectorConfig(id: newId(), name: n, kind: .stdio, command: first, args: Array(parts.dropFirst()), env: envMap, enabled: true))
        }
        dismiss()
    }
}

/// Splits a command line, honouring simple single and double quotes.
func splitArgs(_ s: String) -> [String] {
    var out: [String] = []
    var cur = ""
    var quote: Character?
    for ch in s {
        if let q = quote {
            if ch == q { quote = nil } else { cur.append(ch) }
        } else if ch == "\"" || ch == "'" {
            quote = ch
        } else if ch.isWhitespace {
            if !cur.isEmpty { out.append(cur); cur = "" }
        } else {
            cur.append(ch)
        }
    }
    if !cur.isEmpty { out.append(cur) }
    return out
}

private struct SkillsPane: View {
    @Environment(AppModel.self) private var model
    @State private var creating = false

    var body: some View {
        Form {
            Section {
                ForEach(model.skills) { s in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(s.name).font(.headline)
                                if s.builtIn { Text("Built in").font(.caption).foregroundStyle(.secondary) }
                            }
                            Text(s.description).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer()
                        if !s.builtIn {
                            Button(role: .destructive) {
                                try? Skills.remove(s.name)
                                model.refreshSkills()
                            } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Remove \(s.name)")
                        }
                        Toggle("", isOn: Binding(get: { s.enabled }, set: { v in Skills.setEnabled(s.name, v); model.refreshSkills() }))
                            .labelsHidden().toggleStyle(.switch)
                    }
                }
            } header: {
                Text("Skills")
            } footer: {
                Text("Skills are saved instructions Tarn follows for particular jobs. Tarn picks the right one on its own. Skills made for Claude (folders with a SKILL.md) work here too.")
                    .foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Create skill…") { creating = true }
                    Button("Add from folder or zip…") { importSkill() }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $creating) { SkillForm() }
    }

    private func importSkill() {
        let panel = NSOpenPanel()
        panel.title = "Add a skill"
        panel.message = "Choose a skill folder (with a SKILL.md inside) or a skill .zip file."
        panel.prompt = "Add skill"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if url.pathExtension.lowercased() == "zip" { try Skills.importZip(url) } else {
                try Skills.importFolder(url.lastPathComponent == "SKILL.md" ? url.deletingLastPathComponent() : url)
            }
            model.refreshSkills()
            model.showToast("Skill added.")
        } catch {
            model.showToast(error.localizedDescription, error: true)
        }
    }
}

private struct SkillForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var instructions = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Create a skill").font(.title2.weight(.semibold))
            Form {
                TextField("Name", text: $name, prompt: Text("Meeting notes"))
                TextField("When should Tarn use it?", text: $description, prompt: Text("When I paste a meeting transcript or ask for meeting notes"))
                TextField("Instructions", text: $instructions, prompt: Text("Start with decisions made, then action items with owners and dates, then open questions."), axis: .vertical)
                    .lineLimit(5...10)
            }
            .formStyle(.grouped)
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save skill") {
                    do {
                        try Skills.create(name: name, description: description, instructions: instructions)
                        model.refreshSkills()
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540)
    }
}

private struct DataPane: View {
    @Environment(AppModel.self) private var model
    @State private var confirm = false

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Button("Back up…") { model.exportBackup() }
                } label: {
                    Text("Back up everything")
                    Text("Saves \(model.summaries.count) chat\(model.summaries.count == 1 ? "" : "s"), your folders, skills, connectors and preferences in one .zip file. AI models aren’t included; Tarn downloads the right one on each Mac. Connector settings can include access keys, so keep the file private.")
                }
                LabeledContent {
                    Button("Restore…") { model.importBackup(replace: false) }
                } label: {
                    Text("Restore from a backup")
                    Text("Adds the chats and folders from a Tarn backup. Chats you already have stay. Connectors from the backup arrive switched off.")
                }
                LabeledContent {
                    Button("Show in Finder") { NSWorkspace.shared.open(Paths.data) }
                } label: {
                    Text("Show Tarn’s files")
                    Text("The folder where Tarn keeps chats and models.")
                }
            } footer: {
                Text("Your chats are stored only on this Mac.").foregroundStyle(.secondary)
            }
            Section {
                LabeledContent {
                    Button("Delete all…", role: .destructive) { confirm = true }.disabled(model.summaries.isEmpty)
                } label: {
                    Text("Delete all chats")
                    Text("Removes every chat from this Mac. Back up first if you might want them.")
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete all \(model.summaries.count) chats?", isPresented: $confirm) {
            Button("Delete all chats", role: .destructive) {
                model.deleteAllChats()
                model.showToast("All chats deleted.")
            }
        } message: {
            Text("This can’t be undone.")
        }
    }
}

private struct UpdatesPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        Form {
            Section {
                Toggle(isOn: Binding(get: { model.settings.autoUpdate }, set: { v in model.update { $0.autoUpdate = v } })) {
                    Text("Update Tarn automatically")
                    Text("Downloads new versions in the background and installs them the next time Tarn restarts.")
                }
                LabeledContent {
                    Button("Check now") { model.updater.checkNow() }.disabled(!model.updater.isConfigured)
                } label: {
                    Text("Version \(version)")
                    Text(model.updater.isConfigured ? "Tarn checks for a new version each time it opens." : "This is a test build. Released versions check for updates each time they open.")
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AboutPane: View {
    var body: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        Form {
            Section {
                HStack(spacing: 12) {
                    Mark(size: 34)
                    VStack(alignment: .leading) {
                        Text("Tarn \(version)").font(.title2.weight(.semibold))
                        Text("A private AI that runs on your Mac. Free and open source.").foregroundStyle(.secondary)
                    }
                }
            }
            Section("Privacy") {
                Text("Tarn has no account and sends no analytics. What you type and Tarn’s answers are processed by the AI on this Mac and are never sent to any server. Your chats, files, memory and settings stay here.")
                    .foregroundStyle(.secondary)
                Text("Tarn connects to the internet only to download AI models and check for model updates (Hugging Face), to check for app updates (GitHub), to search the web when that’s on, and to use connectors you add yourself.")
                    .foregroundStyle(.secondary)
                Text("A web search sends only the search words to DuckDuckGo, and opening a page sends only its address to that website, from your internet address like any browser, with no cookies kept. Names, email addresses and phone numbers are taken out of searches, and Tarn opens a link it wasn’t given only after you agree.")
                    .foregroundStyle(.secondary)
            }
            Section("Built with") {
                Text("llama.cpp (MIT license) runs the AI. Models are made by their authors and used under their licenses; see AI Model → Details. Sparkle handles updates.")
                    .foregroundStyle(.secondary)
                Link("llama.cpp on GitHub", destination: URL(string: "https://github.com/ggml-org/llama.cpp")!)
            }
            Section("Source and feedback") {
                Link("Tarn on GitHub", destination: URL(string: "https://github.com/Rishab87/tarn")!)
                Link("Report a problem", destination: URL(string: "https://github.com/Rishab87/tarn/issues")!)
            }
        }
        .formStyle(.grouped)
    }
}

/// Settings → General → Screen: the ⌥⌘ screen question, the quick bar's shortcut, and "Paste
/// for me" with the one permission it needs.
private struct ScreenAskSection: View {
    @Environment(AppModel.self) private var model
    /// Accessibility, as macOS reports it now. Polled while Settings is open: macOS has no
    /// callback for privacy changes.
    @State private var canPaste = TextDelivery.canPaste

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { model.settings.screenAsk }, set: { v in
                model.update { $0.screenAsk = v }
                // The only permission: Screen Recording, asked for when the person turns this on.
                if v, let ask = model.screenAsk, !ask.screenRecording {
                    ScreenCapture.requestPermission()
                    ScreenRecordingAccess.shared.noteAsked()
                }
            })) {
                Text("Ask about your screen")
                Text("Hold ⌥⌘ in any app, circle something, and ask or pick an action. Click instead of circling to have Tarn write where you clicked. Let go or press Esc to cancel.")
            }
            if model.settings.screenAsk, let ask = model.screenAsk {
                ScreenRecordingRow()
                    .onAppear { ask.refreshPermissions() }
            }
            Toggle(isOn: Binding(get: { model.settings.quickBar }, set: { v in model.update { $0.quickBar = v } })) {
                Text("Quick bar")
                Text("A shortcut that opens a small Tarn box in any app. Ask anything, or fix, shorten, reply to or translate the text you just copied.")
            }
            if model.settings.quickBar {
                Picker("Shortcut", selection: Binding(get: { model.settings.quickBarShortcut }, set: { v in model.update { $0.quickBarShortcut = v } })) {
                    ForEach(QuickBarShortcut.choices, id: \.self) { raw in
                        Text(QuickBarShortcut.parse(raw)?.display ?? raw).tag(raw)
                    }
                }
                if let problem = model.screenAsk?.quickBarProblem {
                    Text(problem).font(.caption).foregroundStyle(Color.warning)
                }
            }
            Toggle(isOn: Binding(get: { model.settings.pasteForMe }, set: { v in
                model.update { $0.pasteForMe = v }
                if v, !TextDelivery.canPaste { TextDelivery.askToPaste() }
            })) {
                Text("Paste for me")
                Text("When Tarn writes something for another app, it presses ⌘V there for you. macOS requires the Accessibility permission for this. Without it, Tarn copies the text and you press ⌘V.")
            }
            if model.settings.pasteForMe {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: canPaste ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(canPaste ? Color.water : .secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Accessibility").font(.system(size: 13, weight: .semibold))
                        Text(canPaste ? "Allowed. Tarn pastes what it writes, then puts your clipboard back."
                             : "Not allowed yet. Switch Tarn on under Privacy & Security → Accessibility. Until then Tarn copies, and you paste.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if !canPaste {
                        Button("Allow…") { TextDelivery.askToPaste() }.controlSize(.small)
                    }
                }
                .task {
                    while !Task.isCancelled {
                        canPaste = TextDelivery.canPaste
                        try? await Task.sleep(for: .seconds(2))
                    }
                }
            }
        } header: {
            Text("Screen")
        } footer: {
            Text("The picture is taken only while you hold ⌥⌘, and only the part you circle or the window you click in is kept. It stays on this Mac. With this on, Tarn keeps running after you close its window.")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Files

/// Settings → Files: the folders Tarn keeps searchable, the index's state, and naming new
/// screenshots. Nothing is read or watched until a folder is added here.
struct FilesPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let files = model.files {
            FilesPaneContent(files: files)
        }
    }
}

private struct FilesPaneContent: View {
    @Environment(AppModel.self) private var model
    var files: FilesController
    @State private var confirmForget: String?

    var body: some View {
        Form {
            Section {
                if files.watched.isEmpty {
                    Text("No folders yet. Add the ones you want to find things in, like Downloads or Documents.").foregroundStyle(.secondary)
                }
                ForEach(files.watched, id: \.self) { path in
                    LabeledContent {
                        Menu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                            Button("Forget This Folder…") { confirmForget = path }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuStyle(.button)
                        .buttonStyle(.borderless)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    } label: {
                        Label {
                            Text(URL(fileURLWithPath: path).lastPathComponent)
                            Text("\((path as NSString).abbreviatingWithTildeInPath) · \((files.folderCounts[path] ?? 0).formatted()) files")
                        } icon: {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 20, height: 20)
                        }
                    }
                }
                HStack {
                    Button("Add Folder…") { files.addFolderWithPanel() }
                    Spacer()
                    Menu {
                        Button("Rebuild Index") { files.rebuildIndex() }.disabled(files.watched.isEmpty)
                        Button("Undo Last Tidy") { files.undoLastTidy().map { model.showToast(FilesController.describe($0)) } }
                            .disabled(!files.canUndo)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("More")
                }
            } header: {
                Text("Searchable folders")
            } footer: {
                Text(status).foregroundStyle(.secondary)
            }
            Section {
                Toggle(isOn: Binding(get: { model.settings.autoRename }, set: { v in model.update { $0.autoRename = v } })) {
                    Text("Name new screenshots by what’s in them")
                    Text("In the folders above, a new “Screenshot … at …” becomes something like “2026-11-30 Discord profile settings.png”. Tarn waits until its AI is already loaded, and every rename can be undone.")
                }
                .disabled(files.watched.isEmpty)
            } header: {
                Text("Naming")
            } footer: {
                Text("Every tidy and rename can be undone from Tidy in the Files window, even after a restart.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { files.openIndexIfWatching(); await files.refreshCounts() }
        .confirmationDialog("Forget this folder?", isPresented: Binding(get: { confirmForget != nil }, set: { if !$0 { confirmForget = nil } })) {
            Button("Forget Folder", role: .destructive) {
                if let p = confirmForget { files.forgetFolder(p) }
                confirmForget = nil
            }
        } message: {
            Text("Tarn stops watching it and deletes what it read from it. The folder and its files stay as they are.")
        }
    }

    private var status: String {
        if files.watched.isEmpty { return "Files are read on this Mac, without the AI, and the index stays in Tarn’s data folder." }
        var parts = ["\(files.indexedCount.formatted()) files indexed"]
        if let d = files.lastUpdate { parts.append("updated \(d.formatted(.relative(presentation: .named)))") }
        if let r = files.pausedReason { parts.append(r.short) }
        else if let name = files.indexing { parts.append("reading \(name)") }
        return parts.joined(separator: " · ") + ". Files are read on this Mac, without the AI."
    }
}
