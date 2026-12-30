//
//  TorrentEngine.swift
//  SuperMinimalTools
//

import Foundation
import Darwin

nonisolated struct TorrentError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Runs the bundled transmission-daemon and talks to it over its JSON-RPC,
/// on a loopback port with a password made up for each run.
@MainActor
final class TorrentEngine {

    private let folder: URL
    private let process = Process()
    /// The engine lives as long as this pipe stays open; see `start`.
    private let lifeline = Pipe()
    private let password = UUID().uuidString
    private var port: UInt16 = 0
    private var sessionID = ""
    private let session: URLSession

    init(folder: URL) {
        self.folder = folder
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        // A system-wide proxy must not see (or break) calls to this Mac.
        configuration.connectionProxyDictionary = [:]
        session = URLSession(configuration: configuration)
    }

    var isRunning: Bool { process.isRunning }

    // MARK: - Lifecycle

    /// Starts the engine and returns once it answers.
    func start() async throws {
        guard let executable = Bundle.main.url(forAuxiliaryExecutable: "transmission-daemon") else {
            throw TorrentError(message: "The torrent engine is missing from the app. Reinstall SuperMinimalTools.")
        }
        try await waitForPreviousEngine()
        try Task.checkCancellation()
        port = try Self.freePort()
        try writeSettings()

        // The shell stops the engine when the pipe closes, which also happens
        // when this app crashes or is force-quit, so it's never left running.
        let script = """
        exec 3<&0
        "$0" "$@" 3<&- &
        engine=$!
        (cat <&3 >/dev/null; kill $engine) &
        exec 3<&-
        wait $engine
        """
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [
            "-c", script, executable.path,
            "--foreground", "--config-dir", folder.path, "--pid-file", pidFile.path,
            "--logfile", folder.appending(path: "engine.log").path, "--log-level", "error",
        ]
        process.standardInput = lifeline
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let lifelineEnd = lifeline.fileHandleForWriting
        process.terminationHandler = { _ in try? lifelineEnd.close() }
        try? FileManager.default.removeItem(at: folder.appending(path: "engine.log"))
        try process.run()

        let deadline = ContinuousClock.now + .seconds(20)
        while true {
            try Task.checkCancellation()
            guard process.isRunning else {
                throw TorrentError(message: "The torrent engine couldn't start.")
            }
            if (try? await call("session_get", ["fields": ["version"]])) != nil { return }
            guard ContinuousClock.now < deadline else {
                throw TorrentError(message: "The torrent engine isn't responding.")
            }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Asks the engine to save its state and quit; it does so on its own time.
    func stop() {
        try? lifeline.fileHandleForWriting.close()
        session.invalidateAndCancel()
    }

    private var pidFile: URL { folder.appending(path: "engine.pid") }

    /// Two engines on one folder would overwrite each other's state, so let
    /// one that is still quitting finish first.
    private func waitForPreviousEngine() async throws {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 else { return }
        let deadline = ContinuousClock.now + .seconds(20)
        while Self.isEngine(pid) {
            if ContinuousClock.now >= deadline {
                kill(pid, SIGKILL)
                return
            }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    private static func isEngine(_ pid: pid_t) -> Bool {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
        return String(cString: buffer).hasSuffix("/transmission-daemon")
    }

    /// A loopback port nothing is using right now.
    private static func freePort() throws -> UInt16 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, length) == 0 ? getsockname(descriptor, $0, &length) : -1
            }
        }
        guard descriptor >= 0, result == 0 else {
            throw TorrentError(message: "The torrent engine couldn't get a local port.")
        }
        return UInt16(bigEndian: address.sin_port)
    }

    /// Keeps the settings the engine saved and sets how this run is reached.
    private func writeSettings() throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        // Holds the RPC password and the list of torrents: for the user only.
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)

        let file = folder.appending(path: "settings.json")
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        let settings = Self.settings(from: saved as? [String: Any], port: port, password: password)
        try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
            .write(to: file, options: .atomic)
    }

    nonisolated static func settings(from saved: [String: Any]?, port: UInt16, password: String) -> [String: Any] {
        // The engine reads "rpc_port" but saves "rpc-port"; with both in the
        // file, the old one could win.
        var settings = Dictionary(
            (saved ?? [
                "download_dir": URL.downloadsDirectory.path,
                // Give back as much as was taken, then stop.
                "ratio_limit": 1.0,
                "ratio_limit_enabled": true,
            ]).map { ($0.key.replacingOccurrences(of: "-", with: "_"), $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
        settings["rpc_enabled"] = true
        settings["rpc_bind_address"] = "127.0.0.1"
        settings["rpc_port"] = Int(port)
        settings["rpc_authentication_required"] = true
        settings["rpc_username"] = rpcUser
        settings["rpc_password"] = password
        settings["rpc_whitelist_enabled"] = true
        settings["rpc_whitelist"] = "127.0.0.1"
        return settings
    }

    private nonisolated static let rpcUser = "SuperMinimalTools"

    // MARK: - RPC

    private struct Reply<Result: Decodable>: Decodable {
        struct Failure: Decodable {
            struct Detail: Decodable { let errorString: String? }
            let message: String
            let data: Detail?
        }
        let result: Result?
        let error: Failure?
    }

    private struct Nothing: Decodable {}

    func call(_ method: String, _ params: [String: Any] = [:]) async throws {
        _ = try await reply(method, params, as: Nothing.self)
    }

    func call<Result: Decodable>(_ method: String, _ params: [String: Any], as type: Result.Type) async throws -> Result {
        guard let result = try await reply(method, params, as: type) else {
            throw TorrentError(message: "The torrent engine sent an unexpected answer.")
        }
        return result
    }

    private func reply<Result: Decodable>(_ method: String, _ params: [String: Any], as type: Result.Type) async throws -> Result? {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/transmission/rpc")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let credentials = Data("\(Self.rpcUser):\(password)".utf8).base64EncodedString()
        request.setValue("Basic " + credentials, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": method, "params": params,
        ])

        // The first call, or one after the id expired, is refused with the id to use.
        for _ in 0..<2 {
            request.setValue(sessionID, forHTTPHeaderField: "X-Transmission-Session-Id")
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { break }
            if response.statusCode == 409 {
                sessionID = response.value(forHTTPHeaderField: "X-Transmission-Session-Id") ?? ""
                continue
            }
            guard response.statusCode == 200 else { break }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let reply = try decoder.decode(Reply<Result>.self, from: data)
            if let error = reply.error {
                let detail = error.data?.errorString ?? ""
                throw TorrentError(message: detail.isEmpty ? error.message : detail)
            }
            return reply.result
        }
        throw TorrentError(message: "The torrent engine refused the request.")
    }
}
