//
//  TorrentsView.swift
//  SuperMinimalTools
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The Torrents window: the list, the selected torrent's files, and options.
struct TorrentsView: View {
    @Bindable var store: TorrentStore
    @State private var selection: Set<String> = []
    @State private var isAddingLink = false
    @State private var isShowingOptions = false
    @State private var removal: Set<String> = []

    private var selected: [Torrent] { store.torrents.filter { selection.contains($0.id) } }

    var body: some View {
        content
            .frame(minWidth: 560, minHeight: 360)
            .toolbar { toolbar }
            .sheet(isPresented: $isAddingLink) { AddLinkSheet(store: store) }
            .confirmationDialog(removalTitle, isPresented: isRemoving) {
                Button("Remove from List") { remove(trashingFiles: false) }
                Button("Remove and Move Files to Trash", role: .destructive) { remove(trashingFiles: true) }
            } message: {
                Text("Removing from the list keeps the downloaded files.")
            }
            .alert("Torrents", isPresented: hasError) {
                Button("OK") {}
            } message: {
                Text(store.errorMessage ?? "")
            }
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "torrent" }
                guard store.state == .running, !files.isEmpty else { return false }
                Task { await store.add(files: files) }
                return true
            }
    }

    @ViewBuilder
    private var content: some View {
        switch store.state {
        case .off:
            ContentUnavailableView {
                Label("Torrents Are Off", systemImage: "arrow.down.circle")
            } actions: {
                Button("Turn On") { store.isEnabled = true }
            }
        case .starting:
            ProgressView("Starting")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Torrents Stopped", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { store.start() }
            }
        case .running where store.torrents.isEmpty:
            ContentUnavailableView {
                Label("No Torrents", systemImage: "arrow.down.circle")
            } description: {
                Text("Add a magnet link, or drop a .torrent file here.")
            } actions: {
                Button("Add Link…") { isAddingLink = true }
                Button("Open File…", action: openFiles)
            }
        case .running:
            VSplitView {
                list
                    .frame(minHeight: 140, maxHeight: .infinity)
                if selected.count == 1, let torrent = selected.first {
                    TorrentFilesView(store: store, torrent: torrent)
                        .id(torrent.id)
                        .frame(minHeight: 120, idealHeight: 200, maxHeight: .infinity)
                }
            }
        }
    }

    private var list: some View {
        List(store.torrents, selection: $selection) { torrent in
            TorrentRow(torrent: torrent) {
                Task { torrent.isPaused ? await store.resume([torrent.id]) : await store.pause([torrent.id]) }
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty {
                Button("Resume") { Task { await store.resume(ids) } }
                Button("Pause") { Task { await store.pause(ids) } }
                Button("Show in Finder") { showInFinder(ids) }
                Divider()
                Button("Remove…", role: .destructive) { removal = ids }
            }
        } primaryAction: { ids in
            showInFinder(ids)
        }
        .onDeleteCommand { removal = selection }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button("Add Link", systemImage: "link.badge.plus") { isAddingLink = true }
                .keyboardShortcut("n")
                .help("Add a magnet link")
                .disabled(store.state != .running)
            Button("Open File", systemImage: "doc.badge.plus", action: openFiles)
                .keyboardShortcut("o")
                .help("Add a .torrent file")
                .disabled(store.state != .running)
        }
        ToolbarItemGroup {
            Button("Resume", systemImage: "play.fill") { Task { await store.resume(selection) } }
                .help("Resume the selected torrents")
                .disabled(!selected.contains(where: \.isPaused))
            Button("Pause", systemImage: "pause.fill") { Task { await store.pause(selection) } }
                .help("Pause the selected torrents")
                .disabled(selected.allSatisfy(\.isPaused))
            Button("Remove", systemImage: "trash") { removal = selection }
                .help("Remove the selected torrents")
                .disabled(selected.isEmpty)
        }
        ToolbarItem {
            Button("Options", systemImage: "slider.horizontal.3") { isShowingOptions.toggle() }
                .help("Download folder and limits")
                .disabled(store.options == nil)
                .popover(isPresented: $isShowingOptions, arrowEdge: .bottom) {
                    if let options = store.options {
                        TorrentOptionsView(store: store, options: options)
                    }
                }
        }
    }

    // MARK: - Actions

    private var hasError: Binding<Bool> {
        // The add sheet shows its own errors.
        Binding(get: { store.errorMessage != nil && !isAddingLink }, set: { if !$0 { store.errorMessage = nil } })
    }

    private var isRemoving: Binding<Bool> {
        Binding(get: { !removal.isEmpty }, set: { if !$0 { removal = [] } })
    }

    private var removalTitle: String {
        if removal.count == 1, let torrent = store.torrents.first(where: { removal.contains($0.id) }) {
            return "Remove “\(torrent.name)”?"
        }
        return "Remove \(removal.count) torrents?"
    }

    private func remove(trashingFiles: Bool) {
        let ids = removal
        selection.subtract(ids)
        Task { await store.remove(ids, trashingFiles: trashingFiles) }
    }

    private func openFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let files = panel.urls
        Task { await store.add(files: files) }
    }

    private func showInFinder(_ ids: Set<String>) {
        let urls = store.torrents.filter { ids.contains($0.id) }.map { torrent in
            let folder = URL(filePath: torrent.downloadDir, directoryHint: .isDirectory)
            // Nothing by that name yet, or still a ".part" file: show the folder.
            let item = folder.appending(path: torrent.name)
            return FileManager.default.fileExists(atPath: item.path) ? item : folder
        }
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }
}

private struct TorrentRow: View {
    var torrent: Torrent
    var toggle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(torrent.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text(torrent.hasMetadata ? ByteFormatting.size(torrent.sizeWhenDone) : "")
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: min(max(torrent.percentDone, 0), 1))
                    .tint(tint)
                HStack {
                    Text(torrent.statusText)
                        .foregroundStyle(torrent.error == 0 ? Color.secondary : .orange)
                        .lineLimit(1)
                    Spacer()
                    Text(torrent.percentDone, format: .percent.precision(.fractionLength(0)).rounded(rule: .down))
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }
            .monospacedDigit()
            Button(torrent.isPaused ? "Resume" : "Pause", systemImage: torrent.isPaused ? "play.circle" : "pause.circle", action: toggle)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .font(.title3)
        }
        .padding(.vertical, 4)
    }

    private var tint: Color {
        if torrent.isPaused { return .gray }
        return torrent.isComplete ? .green : .blue
    }
}

/// The files of one torrent, with a checkbox for each to download or skip it.
private struct TorrentFilesView: View {
    var store: TorrentStore
    var torrent: Torrent
    @State private var files: [TorrentFile] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                Text(files.count == 1 ? "1 file" : "\(files.count) files")
                Spacer()
                Text("\(torrent.peersConnected) peers")
                Text("↑ " + ByteFormatting.rate(torrent.rateUpload))
                Text("Ratio \(max(0, torrent.uploadRatio), format: .number.precision(.fractionLength(2)))")
                if files.count > 1 {
                    Button("All") { setWanted(true, files) }
                    Button("None") { setWanted(false, files) }
                }
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            if files.isEmpty {
                Text(torrent.hasMetadata ? "" : "The file list appears once a peer has sent it.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(files) { file in
                    HStack {
                        Toggle(isOn: Binding(get: { file.isWanted }, set: { setWanted($0, [file]) })) {
                            Text(file.path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        // A finished file can't be un-downloaded.
                        .disabled(file.progress >= 1)
                        Spacer()
                        Text(file.progress, format: .percent.precision(.fractionLength(0)).rounded(rule: .down))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                        Text(ByteFormatting.size(file.length))
                            .foregroundStyle(.secondary)
                            .frame(width: 76, alignment: .trailing)
                    }
                    .font(.callout)
                    .monospacedDigit()
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func reload() async {
        if let latest = await store.files(of: torrent.id), latest != files { files = latest }
    }

    private func setWanted(_ isWanted: Bool, _ changed: [TorrentFile]) {
        Task {
            await store.setWanted(isWanted, files: changed.filter { $0.progress < 1 }.map(\.id), of: torrent.id)
            await reload()
        }
    }
}

private struct AddLinkSheet: View {
    @Bindable var store: TorrentStore
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var isAdding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Torrent")
                .font(.headline)
            TextField("Magnet link or address of a .torrent file", text: $link, axis: .vertical)
                .lineLimit(3...5)
                .textFieldStyle(.roundedBorder)
                .onSubmit(add)
            if let message = store.errorMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            if let folder = store.options?.downloadDir {
                Text("Saves to \((folder as NSString).abbreviatingWithTildeInPath)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add", action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(link.isEmpty || isAdding)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { store.errorMessage = nil }
        .onDisappear { store.errorMessage = nil }
    }

    private func add() {
        guard !isAdding else { return }
        isAdding = true
        store.errorMessage = nil
        Task {
            if await store.add(link: link) { dismiss() }
            isAdding = false
        }
    }
}

private struct TorrentOptionsView: View {
    var store: TorrentStore
    @State var options: TorrentOptions

    var body: some View {
        Form {
            LabeledContent("Save to") {
                Button((options.downloadDir as NSString).abbreviatingWithTildeInPath, action: chooseFolder)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            limit("Limit download", isOn: $options.speedLimitDownEnabled, value: $options.speedLimitDown)
            limit("Limit upload", isOn: $options.speedLimitUpEnabled, value: $options.speedLimitUp)
            LabeledContent {
                TextField("Ratio", value: $options.seedRatioLimit, format: .number.precision(.fractionLength(0...2)))
                    .labelsHidden()
                    .frame(width: 70)
                    .disabled(!options.seedRatioLimited)
            } label: {
                Toggle("Stop seeding at ratio", isOn: $options.seedRatioLimited)
            }
            Section {
                Link("Powered by Transmission (GPL)", destination: URL(string: "https://github.com/transmission/transmission")!)
                    .font(.caption)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.checkbox)
        .multilineTextAlignment(.trailing)
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: options) { _, new in
            guard new.speedLimitDown >= 0, new.speedLimitUp >= 0, new.seedRatioLimit >= 0 else {
                if let saved = store.options { options = saved }
                return
            }
            Task { await store.apply(new) }
        }
    }

    private func limit(_ title: String, isOn: Binding<Bool>, value: Binding<Int>) -> some View {
        LabeledContent {
            HStack(spacing: 4) {
                TextField(title, value: value, format: .number)
                    .labelsHidden()
                    .frame(width: 70)
                Text("kB/s")
                    .foregroundStyle(.secondary)
            }
            .disabled(!isOn.wrappedValue)
        } label: {
            Toggle(title, isOn: isOn)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(filePath: options.downloadDir)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        options.downloadDir = url.path
    }
}
