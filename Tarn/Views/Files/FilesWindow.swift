import SwiftUI

/// The Files window: find a file in plain words, or tidy a folder.
struct FilesWindow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let files = model.files {
            FilesContent().environment(files)
        } else {
            Color.clear
        }
    }
}

private struct FilesContent: View {
    @Environment(FilesController.self) private var files

    var body: some View {
        @Bindable var files = files
        Group {
            if files.tab == "tidy" { TidyView() } else { FindView() }
        }
        .frame(minWidth: 720, minHeight: 460)
        .navigationTitle("Files")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: $files.tab) {
                    Text("Find").tag("find")
                    Text("Tidy").tag("tidy")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
            }
        }
    }
}

// MARK: - Find

private struct FindView: View {
    @Environment(FilesController.self) private var files
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var files = files
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Where’s my flight ticket?", text: $files.findText)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { files.find(files.findText) }
                if files.findBusy { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
            .padding([.horizontal, .top], 18)
            .padding(.bottom, 8)

            status.padding(.horizontal, 22).padding(.bottom, 6)

            if files.results.isEmpty {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(files.results) { hit in
                    FileResultRow(hit: hit)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .onAppear { focused = true; files.openIndexIfWatching() }
    }

    @ViewBuilder private var status: some View {
        HStack(spacing: 6) {
            if files.watched.isEmpty {
                Text("No folders are searchable yet.")
                Button("Choose folders…") { model.settingsTab = "files"; openSettings() }.buttonStyle(.link)
            } else {
                let names = files.watched.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")
                Text("\(files.indexedCount.formatted()) files in \(names)")
                if files.indexing != nil, files.queuedCount > 0 { Text("· reading \(files.queuedCount.formatted()) more…") }
                if files.findDone, !files.results.isEmpty {
                    Text(files.findUsedModel ? "· best matches first" : "· matched by words")
                }
            }
            Spacer()
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var emptyState: some View {
        VStack(spacing: 8) {
            if files.findDone {
                Text("Nothing matched.").font(.title3)
                Text("Try other words: what was in the file, who sent it, or roughly when.").foregroundStyle(.secondary)
            } else if !files.watched.isEmpty {
                Image(systemName: "text.magnifyingglass").font(.system(size: 34)).foregroundStyle(.tertiary)
                Text("Ask for a file the way you’d ask a person.").font(.title3)
                Text("“The tax PDF from last year”, “screenshot of the Discord settings”, “Acme invoice”.").foregroundStyle(.secondary)
            } else {
                Image(systemName: "folder.badge.plus").font(.system(size: 34)).foregroundStyle(.tertiary)
                Text("Choose the folders to keep searchable").font(.title3)
                Text("Tarn reads the files in them on this Mac, including the words in screenshots and PDFs.").foregroundStyle(.secondary)
                Button("Choose folders…") { model.settingsTab = "files"; openSettings() }.buttonStyle(.link).padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .padding(30)
    }
}

private struct FileResultRow: View {
    var hit: FileHit

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: hit.path)).resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.name).lineLimit(1).truncationMode(.middle)
                if let why = hit.why, !why.isEmpty {
                    Text(why).font(.callout).foregroundStyle(Color.water)
                }
                if !hit.snippet.isEmpty {
                    Text(Self.highlighted(hit.snippet)).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                Text(meta).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 8)
            Menu {
                Button("Open") { NSWorkspace.shared.open(hit.url) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([hit.url]) }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(hit.path, forType: .string)
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(.secondary)
            .help("More")
        }
        .padding(.vertical, 5)
        .contentShape(.rect)
        .help("Double-click to open")
        .onTapGesture(count: 2) { NSWorkspace.shared.open(hit.url) }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(hit.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([hit.url]) }
        }
    }

    private var meta: String {
        let folder = (hit.folder as NSString).abbreviatingWithTildeInPath
        let date = hit.date.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? ""
        return [folder, date, FolderAccess.size(hit.size)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The index marks matched words with « »; show them in bold instead.
    static func highlighted(_ s: String) -> AttributedString {
        var out = AttributedString()
        var bold = false
        var run = ""
        func flush() {
            var a = AttributedString(run)
            if bold { a.inlinePresentationIntent = .stronglyEmphasized }
            out += a
            run = ""
        }
        for ch in s {
            if ch == "«" || ch == "»" { flush(); bold = ch == "«" } else { run.append(ch) }
        }
        flush()
        return out
    }
}

// MARK: - Tidy

private struct TidyView: View {
    @Environment(FilesController.self) private var files
    @Environment(AppModel.self) private var model
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            if files.rows.isEmpty { dropZone } else { plan }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, !files.tidyBusy else { return false }
            files.planTidy(urls)
            return true
        } isTargeted: { targeted = $0 }
    }

    private var dropZone: some View {
        VStack(spacing: 14) {
            Spacer()
            VStack(spacing: 10) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 36)).foregroundStyle(targeted ? Color.water : .secondary)
                Text("Drop a folder or files here").font(.title3)
                Text("Tarn reads each file on this Mac and suggests a clear name and a folder. Nothing changes until you apply, and you can undo it.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                Button("Choose…") { files.chooseAndTidy() }.padding(.top, 4)
            }
            .padding(40)
            .frame(maxWidth: 560)
            .background {
                RoundedRectangle(cornerRadius: 18).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(targeted ? Color.water : Color.secondary.opacity(0.5))
            }
            if let msg = files.tidyMessage { Text(msg).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 520) }
            if files.canUndo { Button("Undo last tidy") { files.undoLastTidy() }.buttonStyle(.link) }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var plan: some View {
        // Final names (with a number where a name is taken) once naming is done; checking the
        // disk on every redraw while rows are still arriving would only slow the naming.
        let targets = files.tidyBusy ? [:] : files.destinations()
        let done = files.rows.filter { $0.state == .ready }.count
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tidy “\(files.tidyTitle)”").font(.title3)
                    if files.tidyBusy, let pause = model.backgroundPause {
                        Text(pause.line).foregroundStyle(.secondary)
                    } else if files.tidyBusy {
                        Text("Reading and naming \(done + 1 > files.rows.count ? files.rows.count : done + 1) of \(files.rows.count)…").foregroundStyle(.secondary)
                    } else {
                        Text("Check the names, untick anything to leave as it is, then apply.").foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if files.tidyBusy {
                    ProgressView(value: Double(done), total: Double(max(1, files.rows.count))).frame(width: 140)
                    Button("Stop") { files.cancelTidy() }.buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 12)

            Table(files.rows) {
                TableColumn("") { row in
                    Toggle("", isOn: binding(row, \.include)).labelsHidden().disabled(row.state != .ready)
                }
                .width(24)
                TableColumn("Now") { row in
                    HStack(spacing: 6) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: row.source.path)).resizable().frame(width: 16, height: 16)
                        Text(row.source.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
                    .help(row.source.path)
                }
                .width(min: 160, ideal: 230)
                TableColumn("New name") { row in
                    if row.state == .ready {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 2) {
                                TextField("Name", text: binding(row, \.stem)).textFieldStyle(.plain).lineLimit(1)
                                if !row.ext.isEmpty { Text(".\(row.ext)").foregroundStyle(.secondary) }
                            }
                            if row.include, let t = targets[row.id], t.lastPathComponent != row.proposedName {
                                Text("Saved as “\(t.lastPathComponent)”: the name is taken").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text(row.state == .waiting ? "Waiting" : "Reading…").foregroundStyle(.secondary)
                        }
                    }
                }
                .width(min: 200, ideal: 300)
                TableColumn("Folder") { row in
                    let folder = binding(row, \.folder)
                    Menu(row.folder.isEmpty ? "Leave here" : row.folder) {
                        Button("Leave here") { folder.wrappedValue = "" }
                        Divider()
                        ForEach(TidyNaming.folders, id: \.self) { name in Button(name) { folder.wrappedValue = name } }
                    }
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .disabled(row.state != .ready)
                }
                .width(min: 110, ideal: 130)
                TableColumn("How") { row in
                    Text(row.state == .ready ? row.how.rawValue : "").font(.caption).foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 110)
            }

            HStack(spacing: 12) {
                if let note = files.tidyNote { Label(note, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Menu {
                    Button("Start Over") { files.closePlan() }
                    Button("Tick All") { for i in files.rows.indices where files.rows[i].state == .ready { files.rows[i].include = true } }
                    Button("Untick All") { for i in files.rows.indices { files.rows[i].include = false } }
                    if files.canUndo { Divider(); Button("Undo Last Tidy") { files.undoLastTidy() } }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
                Text("\(files.plannedChanges) of \(files.rows.count) will change").foregroundStyle(.secondary).monospacedDigit()
                Button("Apply \(files.plannedChanges) Change\(files.plannedChanges == 1 ? "" : "s")") { files.applyTidy() }
                    .primaryButton()
                    .disabled(files.plannedChanges == 0 || files.tidyBusy)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
    }

    /// A row can vanish while the table still draws it (Apply clears the plan), so the getter
    /// falls back to the row as it was.
    private func binding<T>(_ row: TidyRow, _ kp: WritableKeyPath<TidyRow, T>) -> Binding<T> {
        let id = row.id
        return Binding(get: {
            (files.rows.first { $0.id == id } ?? row)[keyPath: kp]
        }, set: { v in
            if let i = files.rows.firstIndex(where: { $0.id == id }) { files.rows[i][keyPath: kp] = v }
        })
    }
}
