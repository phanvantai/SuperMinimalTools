//
//  TorrentStore.swift
//  SuperMinimalTools
//

import Foundation
import Observation

/// Downloads and manages torrents.
///
/// Opt-in: the engine only runs while the feature is on, and quits with the
/// app. Turning the feature off keeps the list and the downloaded files, so
/// turning it back on carries on where it stopped.
@Observable
@MainActor
final class TorrentStore {

    enum State: Equatable {
        case off, starting, running
        case failed(String)
    }

    private(set) var state = State.off
    /// Newest first.
    private(set) var torrents: [Torrent] = []
    private(set) var options: TorrentOptions?
    /// Why the last action failed, until the user dismisses it.
    var errorMessage: String?

    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: Self.isEnabledKey)
            isEnabled ? start() : stop()
        }
    }

    var summary: TorrentSummary { TorrentSummary(torrents) }

    private static let isEnabledKey = "torrentsEnabled"
    private let defaults: UserDefaults
    private let folder: URL
    @ObservationIgnored private var engine: TorrentEngine?
    @ObservationIgnored private var runTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, folder: URL = TorrentStore.defaultFolder) {
        self.defaults = defaults
        self.folder = folder
        isEnabled = defaults.bool(forKey: Self.isEnabledKey)
        // Unit tests launch the app as their host; no downloads then.
        if isEnabled, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            start()
        }
    }

    nonisolated static var defaultFolder: URL {
        URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "SuperMinimalTools")
            .appending(path: "torrents")
    }

    // MARK: - Engine

    func start() {
        stop()
        state = .starting
        let engine = TorrentEngine(folder: folder)
        self.engine = engine
        runTask = Task { [weak self] in
            do {
                try await engine.start()
                let options = try await engine.call("session_get", ["fields": TorrentOptions.fields], as: TorrentOptions.self)
                try Task.checkCancellation()
                self?.options = options
                self?.state = .running
                while engine.isRunning {
                    await self?.refresh()
                    try await Task.sleep(for: .seconds(2))
                }
                throw TorrentError(message: "The torrent engine stopped unexpectedly.")
            } catch {
                engine.stop()
                // Cancelled means `stop()` already reset everything.
                guard !Task.isCancelled else { return }
                self?.torrents = []
                self?.state = .failed(error.localizedDescription)
            }
        }
    }

    func stop() {
        runTask?.cancel()
        runTask = nil
        engine?.stop()
        engine = nil
        torrents = []
        options = nil
        state = .off
    }

    private struct TorrentList<Item: Decodable>: Decodable { let torrents: [Item] }

    func refresh() async {
        guard let engine else { return }
        // A missed update is caught up by the next one.
        guard let list = try? await engine.call("torrent_get", ["fields": Torrent.fields], as: TorrentList<Torrent>.self),
              engine === self.engine else { return }
        let sorted = list.torrents.sorted { ($0.addedDate, $0.hashString) > ($1.addedDate, $1.hashString) }
        if sorted != torrents { torrents = sorted }
    }

    // MARK: - Actions

    /// Adds a magnet link, a web address of a .torrent file, or an info hash.
    /// Returns whether it was added.
    func add(link: String) async -> Bool {
        guard let link = TorrentLink.normalized(link) else {
            errorMessage = "That isn't a magnet link or the web address of a .torrent file."
            return false
        }
        return await add(["filename": link])
    }

    func add(files: [URL]) async {
        for file in files {
            do {
                let data = try Data(contentsOf: file)
                _ = await add(["metainfo": data.base64EncodedString()])
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private struct AddReply: Decodable {
        struct Entry: Decodable { let name: String }
        let torrentDuplicate: Entry?
    }

    private func add(_ params: [String: Any]) async -> Bool {
        await perform { engine in
            let reply = try await engine.call("torrent_add", params, as: AddReply.self)
            if let duplicate = reply.torrentDuplicate {
                throw TorrentError(message: "“\(duplicate.name)” is already in the list.")
            }
        }
    }

    func pause(_ ids: Set<String>) async {
        await perform { try await $0.call("torrent_stop", ["ids": Array(ids)]) }
    }

    func resume(_ ids: Set<String>) async {
        await perform { try await $0.call("torrent_start", ["ids": Array(ids)]) }
    }

    /// Takes torrents off the list, moving what they downloaded to the Trash
    /// if asked. The engine itself could only delete files for good.
    func remove(_ ids: Set<String>, trashingFiles: Bool) async {
        await perform { engine in
            var items: [URL] = []
            if trashingFiles {
                for torrent in self.torrents where ids.contains(torrent.id) {
                    let files = try await self.files(of: torrent.id, using: engine)
                    items += TorrentFiles.itemsToTrash(downloadDir: torrent.downloadDir, paths: files.map(\.path))
                }
            }
            try await engine.call("torrent_remove", ["ids": Array(ids), "delete_local_data": false])
            for item in items {
                try FileManager.default.trashItem(at: item, resultingItemURL: nil)
            }
        }
    }

    func setWanted(_ isWanted: Bool, files: [Int], of id: String) async {
        // An empty list would mean every file to the engine.
        guard !files.isEmpty else { return }
        await perform { try await $0.call("torrent_set", ["ids": [id], isWanted ? "files_wanted" : "files_unwanted": files]) }
    }

    func apply(_ new: TorrentOptions) async {
        guard new != options else { return }
        await perform { engine in
            try await engine.call("session_set", [
                "download_dir": new.downloadDir,
                "speed_limit_down": new.speedLimitDown,
                "speed_limit_down_enabled": new.speedLimitDownEnabled,
                "speed_limit_up": new.speedLimitUp,
                "speed_limit_up_enabled": new.speedLimitUpEnabled,
                "seed_ratio_limit": new.seedRatioLimit,
                "seed_ratio_limited": new.seedRatioLimited,
            ])
            self.options = new
        }
    }

    /// The files of one torrent; empty until a magnet link's list has arrived.
    func files(of id: String) async -> [TorrentFile]? {
        guard let engine else { return nil }
        return try? await files(of: id, using: engine)
    }

    private struct FileList: Decodable {
        struct File: Decodable { let name: String; let length: Int64; let bytesCompleted: Int64 }
        struct Stats: Decodable { let wanted: Bool }
        let files: [File]
        let fileStats: [Stats]
    }

    private func files(of id: String, using engine: TorrentEngine) async throws -> [TorrentFile] {
        let list = try await engine.call(
            "torrent_get", ["ids": [id], "fields": ["files", "file_stats"]], as: TorrentList<FileList>.self
        )
        guard let torrent = list.torrents.first else { return [] }
        return zip(torrent.files, torrent.fileStats).enumerated().map { index, file in
            TorrentFile(id: index, path: file.0.name, length: file.0.length,
                        bytesCompleted: file.0.bytesCompleted, isWanted: file.1.wanted)
        }
    }

    @discardableResult
    private func perform(_ action: (TorrentEngine) async throws -> Void) async -> Bool {
        guard state == .running, let engine else {
            errorMessage = "The torrent engine isn't running."
            return false
        }
        do {
            try await action(engine)
            await refresh()
            return true
        } catch {
            errorMessage = error.localizedDescription
            await refresh()
            return false
        }
    }
}
