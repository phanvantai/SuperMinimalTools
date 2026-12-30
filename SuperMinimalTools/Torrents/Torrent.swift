//
//  Torrent.swift
//  SuperMinimalTools
//

import Foundation

/// One torrent as the engine reports it. Property names match the RPC's
/// snake_case fields.
nonisolated struct Torrent: Identifiable, Decodable, Equatable {

    enum Status: Int, Decodable {
        case stopped, checkQueued, checking, downloadQueued, downloading, seedQueued, seeding
    }

    /// Stays the same across engine restarts, unlike the engine's numeric id.
    let hashString: String
    let name: String
    let status: Status
    let error: Int
    let errorString: String
    /// 0…1, of the files that are wanted.
    let percentDone: Double
    /// 0…1; below 1 while a magnet link's file list is still being fetched.
    let metadataPercentComplete: Double
    let sizeWhenDone: Int64
    let leftUntilDone: Int64
    let rateDownload: Double
    let rateUpload: Double
    /// Seconds, negative when unknown.
    let eta: Int
    let peersConnected: Int
    /// Negative when nothing was downloaded yet.
    let uploadRatio: Double
    let addedDate: Int
    let downloadDir: String

    var id: String { hashString }

    static let fields = [
        "hash_string", "name", "status", "error", "error_string", "percent_done", "metadata_percent_complete",
        "size_when_done", "left_until_done", "rate_download", "rate_upload", "eta", "peers_connected",
        "upload_ratio", "added_date", "download_dir",
    ]

    var isPaused: Bool { status == .stopped }
    var hasMetadata: Bool { metadataPercentComplete >= 1 }
    var isComplete: Bool { hasMetadata && leftUntilDone == 0 }

    var statusText: String {
        if error != 0, !errorString.isEmpty { return errorString }
        switch status {
        case .stopped:
            return isComplete ? "Done" : "Paused"
        case .checkQueued, .checking:
            return "Checking files"
        case .downloadQueued, .seedQueued:
            return "Waiting"
        case .downloading:
            guard hasMetadata else { return "Getting file list" }
            guard peersConnected > 0 || rateDownload > 0 else { return "Looking for peers" }
            var parts = ["↓ " + ByteFormatting.rate(rateDownload)]
            if let remaining = Self.remainingText(seconds: eta) { parts.append(remaining + " left") }
            return parts.joined(separator: " · ")
        case .seeding:
            return "Seeding · ↑ " + ByteFormatting.rate(rateUpload)
        }
    }

    /// "3 min", "2 hr 5 min", "4 days"; `nil` when the engine can't tell.
    static func remainingText(seconds: Int) -> String? {
        guard seconds >= 0 else { return nil }
        if seconds < 60 { return "under 1 min" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        if hours < 48 {
            return minutes % 60 == 0 ? "\(hours) hr" : "\(hours) hr \(minutes % 60) min"
        }
        return "\(hours / 24) days"
    }
}

/// A file inside a torrent.
nonisolated struct TorrentFile: Identifiable, Equatable {
    /// The engine's index for the file.
    let id: Int
    /// Path below the torrent's download folder.
    let path: String
    let length: Int64
    let bytesCompleted: Int64
    let isWanted: Bool

    var progress: Double { length > 0 ? Double(bytesCompleted) / Double(length) : 1 }
}

/// The engine settings shown in the Torrents window. Speeds are in kB/s.
nonisolated struct TorrentOptions: Decodable, Equatable {
    var downloadDir: String
    var speedLimitDown: Int
    var speedLimitDownEnabled: Bool
    var speedLimitUp: Int
    var speedLimitUpEnabled: Bool
    var seedRatioLimit: Double
    var seedRatioLimited: Bool

    static let fields = [
        "download_dir", "speed_limit_down", "speed_limit_down_enabled", "speed_limit_up", "speed_limit_up_enabled",
        "seed_ratio_limit", "seed_ratio_limited",
    ]
}

/// What the dropdown says about all torrents together.
nonisolated struct TorrentSummary: Equatable {
    let text: String
    /// Combined progress of the active downloads; `nil` when nothing is downloading.
    let progress: Double?

    init(_ torrents: [Torrent]) {
        let downloading = torrents.filter { $0.status == .downloading || $0.status == .downloadQueued }
        let seeding = torrents.filter { $0.status == .seeding || $0.status == .seedQueued }
        let failed = torrents.filter { $0.error != 0 }.count

        if !downloading.isEmpty {
            text = "\(downloading.count) downloading · ↓ " + ByteFormatting.rate(downloading.reduce(0) { $0 + $1.rateDownload })
            let total = downloading.reduce(Int64(0)) { $0 + $1.sizeWhenDone }
            let left = downloading.reduce(Int64(0)) { $0 + $1.leftUntilDone }
            progress = total > 0 ? Double(total - left) / Double(total) : 0
            return
        }
        progress = nil
        if failed > 0 {
            text = failed == 1 ? "1 needs attention" : "\(failed) need attention"
        } else if !seeding.isEmpty {
            text = "\(seeding.count) seeding · ↑ " + ByteFormatting.rate(seeding.reduce(0) { $0 + $1.rateUpload })
        } else if torrents.contains(where: { $0.status == .checking || $0.status == .checkQueued }) {
            text = "Checking files"
        } else if torrents.isEmpty {
            text = "No torrents"
        } else {
            let paused = torrents.filter { !$0.isComplete }.count
            text = paused > 0 ? "\(paused) paused" : "All done"
        }
    }
}

nonisolated enum TorrentLink {

    /// The link to hand the engine for what the user typed: a magnet link, a
    /// web address of a .torrent file, or a bare info hash. `nil` for
    /// anything else, including local paths.
    static func normalized(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count == 40, text.allSatisfy(\.isHexDigit) {
            return "magnet:?xt=urn:btih:" + text
        }
        guard let url = URLComponents(string: text) else { return nil }
        switch url.scheme?.lowercased() {
        case "magnet":
            return text.lowercased().contains("xt=urn:bt") ? text : nil
        case "http", "https":
            return url.host?.isEmpty == false ? text : nil
        default:
            return nil
        }
    }
}

/// Finds what to move to the Trash when a torrent is removed with its files.
nonisolated enum TorrentFiles {

    /// A torrent's whole folder when nothing else lives in it, otherwise
    /// only the torrent's own files. A torrent can share its name with a
    /// folder the user already had, so the folder is never assumed to be ours.
    static func itemsToTrash(downloadDir: String, paths: [String]) -> [URL] {
        let root = URL(filePath: downloadDir, directoryHint: .isDirectory).standardizedFileURL
        let fileManager = FileManager.default

        // Unfinished files carry a ".part" suffix.
        let files = paths.flatMap { path -> [URL] in
            let components = path.split(separator: "/")
            guard !components.isEmpty, !components.contains(".."), !components.contains(".") else { return [] }
            return [path, path + ".part"].map { root.appending(path: $0).standardizedFileURL }
        }.filter { fileManager.fileExists(atPath: $0.path) }

        var items: [URL] = []
        let owned = Set(files.map(\.path))
        let groups = Dictionary(grouping: files) { file in
            file.path.dropFirst(root.path.count).split(separator: "/").first.map(String.init) ?? ""
        }
        for (top, members) in groups where !top.isEmpty {
            let folder = root.appending(path: top).standardizedFileURL
            if members.contains(where: { $0.path == folder.path }) {
                items += members // a single file, right in the download folder
            } else if containsOnly(owned, in: folder) {
                items.append(folder)
            } else {
                items += members
            }
        }
        return items.sorted { $0.path < $1.path }
    }

    private static func containsOnly(_ owned: Set<String>, in folder: URL) -> Bool {
        // Relative paths, since an enumerator may resolve symlinks (/var → /private/var).
        guard let contents = FileManager.default.enumerator(atPath: folder.path) else { return false }
        for case let path as String in contents {
            if contents.fileAttributes?[.type] as? FileAttributeType == .typeDirectory { continue }
            if (path as NSString).lastPathComponent == ".DS_Store" { continue }
            if !owned.contains(folder.appending(path: path).standardizedFileURL.path) { return false }
        }
        return true
    }
}
