// ScriptsFolder.swift — the user scripts folder, bridge v6 (ADR 0042 §3).
//
// `NSUserUnixTask` and the Application Scripts search-path directory are `API_UNAVAILABLE(ios)`, so only this AppKit
// bundle can reach them. This file is the only place in the repo that looks the folder up or runs a script
// (`scripts/check-imports.sh` rules v and vii), and it uses read-only file APIs: `lstat`, `open(O_RDONLY |
// O_NOFOLLOW)`, `fstat`, `read`, directory listing, and `NSWorkspace` to show the folder in Finder. It never creates
// the folder (ADR 0042 open question 4) and never changes anything in it.
//
// A run is checked twice by this file on its own descriptor, whatever FlowServices already checked: before the task
// starts (name, file type, owner execute bit, SHA-256 of the bytes read through `O_NOFOLLOW`) and after it ends (the
// file's device, inode, size, mtime, ctime and SHA-256 against the pre-run values). Nothing here logs arguments,
// output, file contents or the error text; the slug is `.private`.

import AppKit
import CryptoKit
import Darwin
import Foundation
import os

// MARK: - MacBridge v6 members

public extension MacBridge {
    @objc func applicationScriptsDirectory() -> URL? {
        scriptsFolder.folderURL()
    }

    @objc func scriptsListing() -> [[String: Any]] {
        scriptsFolder.listing()
    }

    @objc func readUserScript(_ name: String) -> [String: Any]? {
        scriptsFolder.entry(named: name)
    }

    // swiftlint:disable:next function_parameter_count
    @objc func runUserScript(
        _ name: String,
        expectedSHA256: String,
        arguments: [String],
        standardOutput: FileHandle,
        standardError: FileHandle,
        completion: @escaping ([String: Any]) -> Void
    ) -> String? {
        scriptsFolder.run(
            name, expectedSHA256: expectedSHA256, arguments: arguments,
            standardOutput: standardOutput, standardError: standardError, completion: completion
        )
    }

    @objc func revealScript(_ name: String) {
        scriptsFolder.reveal(name)
    }

    @objc func openScriptsFolder() {
        scriptsFolder.openFolder()
    }
}

// MARK: - ScriptsFolder

@MainActor
final class ScriptsFolder {
    private static let logger = Logger(subsystem: "sereno.macosbridge", category: "scripts")

    /// A command file is at most 256 KiB (ADR 0042 §4 check 2).
    static let maxFileBytes = 262_144
    /// At most this many directory entries (by name order) are listed; the rest are left out and counted in one
    /// log line (security review 2026-12-06, L2: the listing runs on the main thread).
    static let maxListedEntries = 256
    /// The slug rule `[a-z][a-z0-9_]{0,47}` (ADR 0042 §4; FlowEngine's `CommandFileName`, which this bundle cannot
    /// link).
    static let maxSlugLength = 48
    private static let readChunkBytes = 65536

    /// The refusal codes `runUserScript` returns (FlowEngine's `RunCommandErrorCode` raw values).
    enum Refusal {
        static let invalid = "command_invalid"
        static let unknown = "command_unknown"
        static let notExecutable = "command_not_executable"
        static let changed = "command_changed"
    }

    /// What identifies the bytes that were approved: the `fstat` of the descriptor that was hashed, and the hash.
    private struct Identity: Equatable {
        var device: UInt64
        var inode: UInt64
        var size: Int64
        var modified: timespec
        var changed: timespec
        var sha256: String?

        static func == (lhs: Identity, rhs: Identity) -> Bool {
            lhs.device == rhs.device && lhs.inode == rhs.inode && lhs.size == rhs.size
                && lhs.modified.tv_sec == rhs.modified.tv_sec && lhs.modified.tv_nsec == rhs.modified.tv_nsec
                && lhs.changed.tv_sec == rhs.changed.tv_sec && lhs.changed.tv_nsec == rhs.changed.tv_nsec
                && lhs.sha256 == rhs.sha256
        }
    }

    /// One regular file read through an `O_NOFOLLOW` descriptor.
    private enum FileRead {
        case read(Identity, contents: Data?, ownerExecutable: Bool)
        case failed(String)
    }

    /// A started task, kept until its completion handler fires: the task itself, the pre-run identity and the
    /// host's completion.
    private struct PendingRun {
        let url: URL
        let identity: Identity
        let task: NSUserUnixTask
        let completion: ([String: Any]) -> Void
    }

    /// What `lstat` reports about a regular file; a listing reuses a cached entry only while all five match
    /// (any change to the bytes, name or mode changes ctime, so a match means the bytes were not touched).
    private struct StatKey: Equatable {
        var device: UInt64
        var inode: UInt64
        var size: Int64
        var modified: timespec
        var changed: timespec

        init(_ info: stat) {
            device = UInt64(bitPattern: Int64(info.st_dev))
            inode = info.st_ino
            size = info.st_size
            modified = info.st_mtimespec
            changed = info.st_ctimespec
        }

        init(_ identity: Identity) {
            device = identity.device
            inode = identity.inode
            size = identity.size
            modified = identity.modified
            changed = identity.changed
        }

        static func == (lhs: StatKey, rhs: StatKey) -> Bool {
            lhs.device == rhs.device && lhs.inode == rhs.inode && lhs.size == rhs.size
                && lhs.modified.tv_sec == rhs.modified.tv_sec && lhs.modified.tv_nsec == rhs.modified.tv_nsec
                && lhs.changed.tv_sec == rhs.changed.tv_sec && lhs.changed.tv_nsec == rhs.changed.tv_nsec
        }
    }

    private var pending: [UUID: PendingRun] = [:]
    /// Listing entries of regular files by name, keyed by the `fstat` of the descriptor they were read from. Used
    /// by `listing()` only: `entry(named:)` (approval) and `run` (the pre-run hash) always read the file again.
    private var listingCache: [String: (key: StatKey, entry: [String: Any])] = [:]
    /// The folder, resolved once (see `folderURL()`).
    private var resolvedFolder: URL?
    /// Whether the one log line for a failed lookup was written.
    private var loggedLookupFailure = false

    /// Resolves the folder at once, while the bundle on disk is still the one this process was launched from.
    init() {
        resolvedFolder = Self.lookUpFolder()
    }

    // MARK: Folder

    /// `~/Library/Application Scripts/<code-signing identifier>`, whether or not it exists. Never created here.
    ///
    /// Looked up once and kept: the identifier cannot change while the process runs, but the lookup can start
    /// failing. Foundation re-reads the code signature from the executable on disk on every call, and once the app
    /// is rebuilt in place under a running process (a universal binary replaced), Security fails with ENOEXEC and
    /// the call throws for the rest of the process's life. Every Run Command then read `command_unknown` until a
    /// relaunch (2026-12-06 incident). A failed lookup is retried on the next call, never cached.
    func folderURL() -> URL? {
        if let resolvedFolder {
            return resolvedFolder
        }
        resolvedFolder = Self.lookUpFolder()
        if resolvedFolder == nil, !loggedLookupFailure {
            loggedLookupFailure = true
            Self.logger.error("scripts folder: the Application Scripts folder could not be looked up")
        }
        return resolvedFolder
    }

    private static func lookUpFolder() -> URL? {
        try? FileManager.default.url(
            for: .applicationScriptsDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        )
    }

    /// One dictionary per entry (`MacBridgeScriptKey`), `.` and `..` excluded, hidden names included; empty when the
    /// folder is missing or unreadable.
    func listing() -> [[String: Any]] {
        guard let folder = folderURL(),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        else {
            listingCache = [:]
            return []
        }
        let sorted = names.sorted()
        if sorted.count > Self.maxListedEntries {
            let skipped = sorted.count - Self.maxListedEntries
            Self.logger.notice("scripts folder: \(skipped, privacy: .public) entries over the listing cap left out")
        }
        let listed = sorted.prefix(Self.maxListedEntries)
        let kept = Set(listed)
        listingCache = listingCache.filter { kept.contains($0.key) }
        return listed.compactMap { cachedEntry(named: $0, in: folder) }
    }

    private func cachedEntry(named name: String, in folder: URL) -> [String: Any]? {
        let path = folder.appendingPathComponent(name, isDirectory: false).path
        var info = stat()
        guard lstat(path, &info) == 0 else {
            listingCache[name] = nil
            return nil
        }
        if info.st_mode & S_IFMT == S_IFREG, let cached = listingCache[name], cached.key == StatKey(info) {
            return cached.entry
        }
        listingCache[name] = nil
        var key: StatKey?
        let fresh = entry(named: name, in: folder, readKey: &key)
        if let fresh, let key, key == StatKey(info) {
            listingCache[name] = (key, fresh)
        }
        return fresh
    }

    /// One entry re-read through a fresh descriptor; `nil` for a name that fails the slug rule or does not exist.
    func entry(named name: String) -> [String: Any]? {
        guard Self.isValidSlug(name), let folder = folderURL() else { return nil }
        return entry(named: name, in: folder)
    }

    private func entry(named name: String, in folder: URL) -> [String: Any]? {
        var unused: StatKey?
        return entry(named: name, in: folder, readKey: &unused)
    }

    /// `readKey` is the `fstat` of the descriptor the bytes were hashed from, when they were.
    private func entry(named name: String, in folder: URL, readKey: inout StatKey?) -> [String: Any]? {
        let path = folder.appendingPathComponent(name, isDirectory: false).path
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        var entry: [String: Any] = [
            MacBridgeScriptKey.name: name,
            MacBridgeScriptKey.kind: Self.kind(of: info.st_mode),
        ]
        Self.record(info, ownerExecutable: info.st_mode & S_IXUSR != 0, into: &entry)
        guard info.st_mode & S_IFMT == S_IFREG else { return entry }
        guard info.st_size <= Int64(Self.maxFileBytes) else {
            entry[MacBridgeScriptKey.tooLarge] = true
            return entry
        }
        switch Self.readRegularFile(at: path) {
        case let .read(identity, contents, ownerExecutable):
            // The descriptor's `fstat` is what was hashed, so it wins over the `lstat` above.
            entry[MacBridgeScriptKey.ownerExecutable] = ownerExecutable
            entry[MacBridgeScriptKey.size] = NSNumber(value: identity.size)
            entry[MacBridgeScriptKey.modifiedAt] = NSNumber(value: Self.seconds(identity.modified))
            entry[MacBridgeScriptKey.inode] = NSNumber(value: identity.inode)
            entry[MacBridgeScriptKey.device] = NSNumber(value: identity.device)
            if let contents, let sha256 = identity.sha256 {
                entry[MacBridgeScriptKey.sha256] = sha256
                entry[MacBridgeScriptKey.contents] = contents
                readKey = StatKey(identity)
            } else {
                entry[MacBridgeScriptKey.tooLarge] = true
            }
        case let .failed(reason):
            entry[MacBridgeScriptKey.readError] = reason
        }
        return entry
    }

    // MARK: Run

    // swiftlint:disable function_parameter_count
    /// Starts one script, or returns a refusal code without starting it (see `MacBridgeProtocol.runUserScript`).
    func run(
        _ name: String,
        expectedSHA256: String,
        arguments: [String],
        standardOutput: FileHandle,
        standardError: FileHandle,
        completion: @escaping ([String: Any]) -> Void
    ) -> String? {
        guard Self.isValidSlug(name) else { return refuse(Refusal.invalid, name) }
        guard let folder = folderURL() else { return refuse(Refusal.unknown, name) }
        let url = folder.appendingPathComponent(name, isDirectory: false)
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            return refuse(Refusal.unknown, name)
        }
        guard info.st_mode & S_IXUSR != 0 else { return refuse(Refusal.notExecutable, name) }
        guard case let .read(identity, _, ownerExecutable) = Self.readRegularFile(at: url.path) else {
            return refuse(Refusal.unknown, name)
        }
        guard ownerExecutable else { return refuse(Refusal.notExecutable, name) }
        guard let sha256 = identity.sha256, sha256 == expectedSHA256.lowercased() else {
            return refuse(Refusal.changed, name)
        }
        let task: NSUserUnixTask
        do {
            task = try NSUserUnixTask(url: url)
        } catch {
            let failure = error as NSError
            let reason = "\(failure.domain) \(failure.code)"
            Self.logger.error("script \(name, privacy: .private) not started: \(reason, privacy: .public)")
            return Refusal.unknown
        }
        // `nil` standard input is /dev/null: Sereno never feeds a script (ADR 0042 §5).
        task.standardInput = nil
        task.standardOutput = standardOutput
        task.standardError = standardError
        let token = UUID()
        pending[token] = PendingRun(url: url, identity: identity, task: task, completion: completion)
        task.execute(withArguments: arguments) { error in
            Task { @MainActor in self.finish(token, error: error) }
        }
        let running = pending.count
        Self.logger.notice("script \(name, privacy: .private) started (\(running, privacy: .public) running)")
        return nil
    }

    // swiftlint:enable function_parameter_count

    /// The task's completion, on the main actor: post-run identity check, then the host's completion, exactly once.
    private func finish(_ token: UUID, error: (any Error)?) {
        guard let run = pending.removeValue(forKey: token) else { return }
        var result: [String: Any] = [:]
        if let error {
            let failure = error as NSError
            let reason = failure.localizedFailureReason ?? failure.localizedDescription
            result[MacBridgeScriptKey.errorDomain] = failure.domain
            result[MacBridgeScriptKey.errorCode] = NSNumber(value: failure.code)
            result[MacBridgeScriptKey.errorReason] = reason
            if let status = Self.exitStatus(in: reason) ?? Self.exitStatus(in: failure.localizedDescription) {
                result[MacBridgeScriptKey.exitCode] = NSNumber(value: status)
            }
        }
        let identityChanged = Self.identity(at: run.url.path) != run.identity
        if identityChanged {
            result[MacBridgeScriptKey.identityChanged] = true
        }
        let outcome = error == nil ? "ok" : "error"
        let slug = run.url.lastPathComponent
        let summary = "\(outcome) identityChanged=\(identityChanged)"
        Self.logger.notice("script \(slug, privacy: .private) finished \(summary, privacy: .public)")
        run.completion(result)
    }

    private func refuse(_ code: String, _ name: String) -> String {
        Self.logger.notice("script \(name, privacy: .private) refused \(code, privacy: .public)")
        return code
    }

    // MARK: Finder

    /// Selects one entry in Finder; ignored for a bad name or a missing entry.
    func reveal(_ name: String) {
        guard Self.isValidSlug(name), let folder = folderURL() else { return }
        let url = folder.appendingPathComponent(name, isDirectory: false)
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Opens the folder in Finder; ignored when it does not exist.
    func openFolder() {
        guard let folder = folderURL() else { return }
        var info = stat()
        guard stat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return }
        NSWorkspace.shared.open(folder)
    }

    // MARK: Helpers

    /// Opens `path` with `O_NOFOLLOW` (a link fails with `ELOOP`) and `O_NONBLOCK` (a FIFO swapped in after the
    /// `lstat` cannot hang the main thread), checks the descriptor is a regular file, reads at most 256 KiB + 1
    /// byte and hashes what it read.
    private static func readRegularFile(at path: String) -> FileRead {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return .failed(errnoName(errno)) }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return .failed(errnoName(errno)) }
        guard info.st_mode & S_IFMT == S_IFREG else { return .failed("ENOTREG") }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: readChunkBytes)
        while data.count <= maxFileBytes {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                data.append(contentsOf: buffer[0 ..< count])
            } else if count == 0 {
                break
            } else if errno != EINTR {
                return .failed(errnoName(errno))
            }
        }
        let tooLarge = data.count > maxFileBytes
        let identity = Identity(
            device: UInt64(bitPattern: Int64(info.st_dev)),
            inode: info.st_ino,
            size: info.st_size,
            modified: info.st_mtimespec,
            changed: info.st_ctimespec,
            sha256: tooLarge ? nil : hex(SHA256.hash(data: data))
        )
        return .read(identity, contents: tooLarge ? nil : data, ownerExecutable: info.st_mode & S_IXUSR != 0)
    }

    /// The post-run identity: `nil` when the path is no longer a readable regular file.
    private static func identity(at path: String) -> Identity? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              case let .read(identity, _, _) = readRegularFile(at: path) else { return nil }
        return identity
    }

    private static func record(_ info: stat, ownerExecutable: Bool, into entry: inout [String: Any]) {
        entry[MacBridgeScriptKey.ownerExecutable] = ownerExecutable
        entry[MacBridgeScriptKey.size] = NSNumber(value: info.st_size)
        entry[MacBridgeScriptKey.modifiedAt] = NSNumber(value: seconds(info.st_mtimespec))
        entry[MacBridgeScriptKey.inode] = NSNumber(value: info.st_ino)
        entry[MacBridgeScriptKey.device] = NSNumber(value: UInt64(bitPattern: Int64(info.st_dev)))
    }

    private static func kind(of mode: mode_t) -> String {
        switch mode & S_IFMT {
        case S_IFREG: "regular"
        case S_IFLNK: "link"
        case S_IFDIR: "directory"
        default: "other"
        }
    }

    private static func seconds(_ time: timespec) -> Double {
        Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func errnoName(_ code: Int32) -> String {
        switch code {
        case ENOENT: "ENOENT"
        case EACCES: "EACCES"
        case EPERM: "EPERM"
        case ELOOP: "ELOOP"
        case EISDIR: "EISDIR"
        case EIO: "EIO"
        default: "errno \(code)"
        }
    }

    static func isValidSlug(_ name: String) -> Bool {
        let scalars = name.unicodeScalars
        guard let first = scalars.first, ("a" ... "z").contains(first), scalars.count <= maxSlugLength else {
            return false
        }
        return scalars.allSatisfy { ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || $0 == "_" }
    }

    /// The status in "Script task exited with status N" (FlowEngine's `CommandExitStatus.parse`, which this bundle
    /// cannot link).
    static func exitStatus(in reason: String) -> Int? {
        guard let range = reason.range(of: "exited with status ") else { return nil }
        let digits = reason[range.upperBound...].prefix { $0.isASCII && $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }
}
