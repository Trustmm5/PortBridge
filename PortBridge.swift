// PortBridge — Single-file native macOS Swift & SwiftUI app
// Transfers files between Mac and Android over USB using ADB.
// Requires macOS 13 Ventura or later.
//
// Created by Ankush
// GitHub:   https://github.com/Trustmm5
// LinkedIn: https://www.linkedin.com/in/ankush-28b0a4360/
//
// Compile directly on macOS (Intel):
//   swiftc -O -parse-as-library -target x86_64-apple-macos13.0 PortBridge.swift -o PortBridge
//
// Compile directly on macOS (Apple Silicon):
//   swiftc -O -parse-as-library -target arm64-apple-macos13.0 PortBridge.swift -o PortBridge
//
// Compile universal binary (Intel + Apple Silicon):
//   swiftc -O -parse-as-library -target arm64-apple-macos13.0 PortBridge.swift -o PortBridge-arm64
//   swiftc -O -parse-as-library -target x86_64-apple-macos13.0 PortBridge.swift -o PortBridge-x86_64
//   lipo -create PortBridge-arm64 PortBridge-x86_64 -output PortBridge
//
// Bundled ADB notice: Android Debug Bridge (adb) is part of Android SDK
// Platform-Tools by The Android Open Source Project (Apache License, Version 2.0).

import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if canImport(Darwin)
import Darwin
#endif


// MARK: - Models.swift

public enum DeviceState: Hashable, Sendable {
    case device
    case unauthorized
    case offline
    case authorizing
    case noPermissions
    case unknown(String)

    public init(rawValue: String) {
        switch rawValue.lowercased() {
        case "device":
            self = .device
        case "unauthorized":
            self = .unauthorized
        case "offline":
            self = .offline
        case "authorizing":
            self = .authorizing
        case "no permissions", "nopermissions":
            self = .noPermissions
        default:
            self = .unknown(rawValue)
        }
    }

    public var label: String {
        switch self {
        case .device: return "Connected"
        case .unauthorized: return "Allow USB Debugging"
        case .offline: return "Offline"
        case .authorizing: return "Authorizing…"
        case .noPermissions: return "Permission Needed"
        case .unknown(let value): return value.capitalized
        }
    }

    public var isReady: Bool {
        self == .device
    }
}

public struct AndroidDevice: Identifiable, Hashable, Sendable {
    public let serial: String
    public let state: DeviceState
    public let model: String?
    public let product: String?
    public let deviceCode: String?
    public let transportId: String?

    public var id: String { serial }

    public init(
        serial: String,
        state: DeviceState,
        model: String? = nil,
        product: String? = nil,
        deviceCode: String? = nil,
        transportId: String? = nil
    ) {
        self.serial = serial
        self.state = state
        self.model = model
        self.product = product
        self.deviceCode = deviceCode
        self.transportId = transportId
    }

    public var displayName: String {
        if let model = model, !model.isEmpty {
            return model.replacingOccurrences(of: "_", with: " ")
        }
        if let product = product, !product.isEmpty {
            return product.replacingOccurrences(of: "_", with: " ")
        }
        if let deviceCode = deviceCode, !deviceCode.isEmpty {
            return deviceCode.replacingOccurrences(of: "_", with: " ")
        }
        return serial
    }

    public var isReady: Bool {
        state.isReady
    }
}

public struct RemoteItem: Identifiable, Hashable, Sendable {
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let size: Int64
    public let modifiedDate: Date?
    public let permissions: String

    public var id: String { path }

    public init(
        name: String,
        path: String,
        isDirectory: Bool,
        isSymlink: Bool = false,
        size: Int64,
        modifiedDate: Date?,
        permissions: String = ""
    ) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.size = size
        self.modifiedDate = modifiedDate
        self.permissions = permissions
    }

    public var fileExtension: String {
        guard !isDirectory else { return "" }
        return URL(fileURLWithPath: name).pathExtension.lowercased()
    }

    public var displaySize: String {
        if isDirectory { return "--" }
        return ByteCountFormatter.string(fromByteCount: max(0, size), countStyle: .file)
    }

    public var displayDate: String {
        guard let modifiedDate = modifiedDate else { return "--" }
        return modifiedDate.formatted(date: .abbreviated, time: .shortened)
    }

    public var symbolName: String {
        if isDirectory {
            switch name.lowercased() {
            case "dcim", "camera": return "camera.fill"
            case "pictures", "screenshots": return "photo.on.rectangle"
            case "download", "downloads": return "arrow.down.circle.fill"
            case "documents": return "doc.fill"
            case "music", "audio", "ringtones": return "music.note"
            case "movies", "videos": return "film.fill"
            default: return "folder.fill"
            }
        }
        switch fileExtension {
        case "jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "bmp", "dng", "raw":
            return "photo"
        case "mp4", "mov", "mkv", "avi", "webm", "m4v", "3gp":
            return "film"
        case "mp3", "m4a", "flac", "wav", "ogg", "aac", "opus":
            return "waveform"
        case "pdf":
            return "doc.richtext"
        case "zip", "tar", "gz", "7z", "rar":
            return "doc.zipper"
        case "apk":
            return "shippingbox"
        case "txt", "md", "json", "xml", "csv", "log", "swift":
            return "doc.text"
        default:
            return "doc"
        }
    }
}

public enum TransferDirection: Sendable {
    case toDevice
    case toMac

    public var label: String {
        switch self {
        case .toDevice: return "Copying to Phone"
        case .toMac: return "Copying to Mac"
        }
    }

    public var symbolName: String {
        switch self {
        case .toDevice: return "arrow.up.circle.fill"
        case .toMac: return "arrow.down.circle.fill"
        }
    }
}

public enum TransferState: Equatable, Sendable {
    case running
    case completed
    case cancelled
    case failed(String)
}

public struct TransferStatus: Identifiable, Sendable {
    public let id: UUID
    public let itemName: String
    public let direction: TransferDirection
    public var progress: Double?
    public var detail: String
    public var state: TransferState

    public init(
        id: UUID = UUID(),
        itemName: String,
        direction: TransferDirection,
        progress: Double? = nil,
        detail: String = "Preparing…",
        state: TransferState = .running
    ) {
        self.id = id
        self.itemName = itemName
        self.direction = direction
        self.progress = progress
        self.detail = detail
        self.state = state
    }
}

public enum SortField: String, CaseIterable, Identifiable, Sendable {
    case name
    case date
    case size

    public var id: String { rawValue }
}

public struct SidebarLocation: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let path: String
    public let symbolName: String

    public init(title: String, path: String, symbolName: String) {
        self.id = path
        self.title = title
        self.path = path
        self.symbolName = symbolName
    }

    public static let defaults: [SidebarLocation] = [
        SidebarLocation(title: "Internal Storage", path: "/sdcard", symbolName: "internaldrive"),
        SidebarLocation(title: "DCIM", path: "/sdcard/DCIM", symbolName: "camera"),
        SidebarLocation(title: "Pictures", path: "/sdcard/Pictures", symbolName: "photo"),
        SidebarLocation(title: "Downloads", path: "/sdcard/Download", symbolName: "arrow.down.circle"),
        SidebarLocation(title: "Documents", path: "/sdcard/Documents", symbolName: "doc.text"),
        SidebarLocation(title: "Music", path: "/sdcard/Music", symbolName: "music.note"),
        SidebarLocation(title: "Movies", path: "/sdcard/Movies", symbolName: "film")
    ]
}

public enum PortBridgeError: LocalizedError, Sendable {
    case adbNotFound
    case deviceNotReady(String)
    case invalidName(String)
    case commandFailed(String)
    case cancelled
    case alreadyExists(String)
    case timeout(String)

    public var errorDescription: String? {
        switch self {
        case .adbNotFound:
            return "ADB could not be found inside PortBridge or on this Mac. Reinstall PortBridge or install Android platform-tools."
        case .deviceNotReady(let message):
            return message
        case .invalidName(let message):
            return message
        case .commandFailed(let message):
            return message
        case .cancelled:
            return "Transfer cancelled."
        case .alreadyExists(let name):
            return "“\(name)” already exists in this folder."
        case .timeout(let message):
            return message
        }
    }
}

// MARK: - ShellEscaping.swift

public enum ShellEscaping {
    /// Escapes any string for safe single-quoted passage into a POSIX shell (Android `sh`).
    /// Safely preserves spaces, single/double quotes, `$`, backticks, `;`, newlines, and UTF-8.
    public static func posixQuote(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }
}

public enum RemotePath {
    public static let root = "/sdcard"

    public static func normalize(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return root }
        var normalized = trimmed
        if !normalized.hasPrefix("/") {
            normalized = "/" + normalized
        }
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }

    public static func join(_ directory: String, _ name: String) -> String {
        let cleanDir = normalize(directory)
        if cleanDir == "/" {
            return "/" + name
        }
        return cleanDir + "/" + name
    }

    public static func parent(of path: String) -> String {
        let clean = normalize(path)
        guard clean != "/" else { return "/" }
        guard let slashIndex = clean.lastIndex(of: "/") else { return "/" }
        if slashIndex == clean.startIndex {
            return "/"
        }
        return String(clean[..<slashIndex])
    }

    public static func lastComponent(of path: String) -> String {
        let clean = normalize(path)
        guard clean != "/" else { return "/" }
        guard let slashIndex = clean.lastIndex(of: "/") else { return clean }
        return String(clean[clean.index(after: slashIndex)...])
    }

    public static func breadcrumbs(for path: String) -> [(title: String, path: String)] {
        let clean = normalize(path)
        if clean == "/" {
            return [("/", "/")]
        }
        let parts = clean.split(separator: "/").map(String.init)
        var result: [(String, String)] = []
        var acc = ""
        for part in parts {
            acc += "/" + part
            result.append((part, acc))
        }
        return result
    }

    public static func validateEntryName(_ raw: String) throws -> String {
        if raw.isEmpty {
            throw PortBridgeError.invalidName("Name cannot be empty.")
        }
        if raw == "." || raw == ".." {
            throw PortBridgeError.invalidName("“\(raw)” is reserved and cannot be used as a name.")
        }
        if raw.contains("/") {
            throw PortBridgeError.invalidName("Name cannot contain a forward slash (/).")
        }
        if raw.contains("\0") {
            throw PortBridgeError.invalidName("Name contains an invalid null character.")
        }
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw PortBridgeError.invalidName("Name cannot contain only spaces.")
        }
        return raw
    }
}

// MARK: - ADBParsers.swift

public enum ADBParsers {
    public static let recordSeparator = "\u{1E}"
    public static let fieldSeparator = "\u{1F}"

    /// Parses output from `adb devices -l`.
    public static func parseDevices(output: String) -> [AndroidDevice] {
        var devices: [AndroidDevice] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("List of devices attached") { continue }
            if line.hasPrefix("*") { continue }

            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard tokens.count >= 2 else { continue }

            let serial = tokens[0]
            var stateRaw = tokens[1]
            var metaStart = 2

            // Handle multi-word state "no permissions"
            if tokens.count >= 3 && tokens[1] == "no" && tokens[2] == "permissions" {
                stateRaw = "no permissions"
                metaStart = 3
            }

            var model: String?
            var product: String?
            var deviceCode: String?
            var transportId: String?

            if metaStart < tokens.count {
                for token in tokens[metaStart...] {
                    let pair = token.split(separator: ":", maxSplits: 1).map(String.init)
                    guard pair.count == 2 else { continue }
                    switch pair[0] {
                    case "model": model = pair[1]
                    case "product": product = pair[1]
                    case "device": deviceCode = pair[1]
                    case "transport_id": transportId = pair[1]
                    default: break
                    }
                }
            }

            devices.append(
                AndroidDevice(
                    serial: serial,
                    state: DeviceState(rawValue: stateRaw),
                    model: model,
                    product: product,
                    deviceCode: deviceCode,
                    transportId: transportId
                )
            )
        }
        return devices
    }

    /// Parses structured output emitted by our `stat` shell script:
    /// `\u{1E}<isDirFlag>\u{1F}<type>\u{1F}<size>\u{1F}<epochSeconds>\u{1F}<perms>\u{1F}<name>`
    /// Because `<name>` is placed last and split with maxSplits = 5, filenames containing
    /// spaces, quotes, pipes, tabs, emojis, non-English scripts, or even newlines are preserved verbatim.
    public static func parseStatListing(output: String, parentPath: String) -> [RemoteItem] {
        var items: [RemoteItem] = []
        let cleanParent = RemotePath.normalize(parentPath)
        let records = output.split(separator: Character(recordSeparator), omittingEmptySubsequences: true)

        for record in records {
            let trimmedRecord = record.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
            guard !trimmedRecord.isEmpty else { continue }

            let fields = trimmedRecord.split(
                separator: Character(fieldSeparator),
                maxSplits: 5,
                omittingEmptySubsequences: false
            ).map(String.init)

            guard fields.count == 6 else { continue }

            let isDirFlag = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let typeDesc = fields[1].lowercased()
            let size = Int64(fields[2].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let epoch = TimeInterval(fields[3].trimmingCharacters(in: .whitespacesAndNewlines))
            let perms = fields[4].trimmingCharacters(in: .whitespacesAndNewlines)
            var name = fields[5]

            // Strip a single trailing carriage return / newline added by adb shell line ending
            while name.hasSuffix("\r") || name.hasSuffix("\n") {
                name.removeLast()
            }

            guard !name.isEmpty, name != ".", name != ".." else { continue }

            let isSymlink = typeDesc.contains("symbolic link") || perms.hasPrefix("l")
            let isDirectory = isDirFlag == "1" || typeDesc.contains("directory") || perms.hasPrefix("d")
            let modifiedDate = epoch.map { Date(timeIntervalSince1970: $0) }
            let fullPath = RemotePath.join(cleanParent, name)

            items.append(
                RemoteItem(
                    name: name,
                    path: fullPath,
                    isDirectory: isDirectory,
                    isSymlink: isSymlink,
                    size: size,
                    modifiedDate: modifiedDate,
                    permissions: perms
                )
            )
        }

        return items
    }

    /// Fallback parser for `ls -la` output on older Android devices without GNU/toybox `stat -c`.
    public static func parseLsListing(output: String, parentPath: String) -> [RemoteItem] {
        var items: [RemoteItem] = []
        let cleanParent = RemotePath.normalize(parentPath)

        let fullTimeFormatter = DateFormatter()
        fullTimeFormatter.locale = Locale(identifier: "en_US_POSIX")
        fullTimeFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        let shortDateFormatter = DateFormatter()
        shortDateFormatter.locale = Locale(identifier: "en_US_POSIX")
        shortDateFormatter.dateFormat = "yyyy-MM-dd HH:mm"

        let lines = output.components(separatedBy: .newlines)
        for raw in lines {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            guard !line.isEmpty else { continue }
            if line.hasPrefix("total ") { continue }
            guard line.count > 10 else { continue }

            let firstChar = line[line.startIndex]
            guard ["d", "-", "l", "b", "c", "p", "s"].contains(String(firstChar)) else { continue }

            // Try matching `--full-time`: perms links owner group size YYYY-MM-DD HH:MM:SS(.frac)? (+/-HHMM)? name
            if let match = matchFullTimeLsLine(line, formatter: fullTimeFormatter) {
                let name = cleanSymlinkName(match.name, isSymlink: firstChar == "l")
                guard !name.isEmpty, name != ".", name != ".." else { continue }
                items.append(
                    RemoteItem(
                        name: name,
                        path: RemotePath.join(cleanParent, name),
                        isDirectory: firstChar == "d",
                        isSymlink: firstChar == "l",
                        size: match.size,
                        modifiedDate: match.date,
                        permissions: match.perms
                    )
                )
                continue
            }

            // Try standard Android `ls -la`: perms links owner group size YYYY-MM-DD HH:MM name
            if let match = matchStandardLsLine(line, formatter: shortDateFormatter) {
                let name = cleanSymlinkName(match.name, isSymlink: firstChar == "l")
                guard !name.isEmpty, name != ".", name != ".." else { continue }
                items.append(
                    RemoteItem(
                        name: name,
                        path: RemotePath.join(cleanParent, name),
                        isDirectory: firstChar == "d",
                        isSymlink: firstChar == "l",
                        size: match.size,
                        modifiedDate: match.date,
                        permissions: match.perms
                    )
                )
            }
        }
        return items
    }

    private struct LsMatch {
        let perms: String
        let size: Int64
        let date: Date?
        let name: String
    }

    private static func matchFullTimeLsLine(_ line: String, formatter: DateFormatter) -> LsMatch? {
        let pattern = #"^([dlbcps\-][rwxstST\-]{9}\S*)\s+\d+\s+\S+\s+\S+\s+(\d+)\s+(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2})(?:\.\d+)?\s+[+\-]\d{4}\s+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let result = regex.firstMatch(in: line, range: range),
              let permsRange = Range(result.range(at: 1), in: line),
              let sizeRange = Range(result.range(at: 2), in: line),
              let dateRange = Range(result.range(at: 3), in: line),
              let nameRange = Range(result.range(at: 4), in: line)
        else { return nil }

        return LsMatch(
            perms: String(line[permsRange]),
            size: Int64(line[sizeRange]) ?? 0,
            date: formatter.date(from: String(line[dateRange])),
            name: String(line[nameRange])
        )
    }

    private static func matchStandardLsLine(_ line: String, formatter: DateFormatter) -> LsMatch? {
        let pattern = #"^([dlbcps\-][rwxstST\-]{9}\S*)\s+\d+\s+\S+\s+\S+\s+(\d+)\s+(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})\s+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let result = regex.firstMatch(in: line, range: range),
              let permsRange = Range(result.range(at: 1), in: line),
              let sizeRange = Range(result.range(at: 2), in: line),
              let dateRange = Range(result.range(at: 3), in: line),
              let nameRange = Range(result.range(at: 4), in: line)
        else { return nil }

        return LsMatch(
            perms: String(line[permsRange]),
            size: Int64(line[sizeRange]) ?? 0,
            date: formatter.date(from: String(line[dateRange])),
            name: String(line[nameRange])
        )
    }

    private static func cleanSymlinkName(_ raw: String, isSymlink: Bool) -> String {
        guard isSymlink, let arrow = raw.range(of: " -> ") else { return raw }
        return String(raw[..<arrow.lowerBound])
    }

    /// Parses adb push/pull progress lines like `[ 42%] /sdcard/DCIM/IMG_001.jpg`
    public static func parseTransferProgress(line: String) -> (fraction: Double, label: String)? {
        let pattern = #"\[\s*(\d{1,3})%\]\s*(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              let pctRange = Range(match.range(at: 1), in: line),
              let pct = Double(line[pctRange])
        else { return nil }
        let clamped = min(max(pct / 100.0, 0.0), 1.0)
        var label = ""
        if let labelRange = Range(match.range(at: 2), in: line) {
            label = String(line[labelRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (clamped, label)
    }
}

// MARK: - ADBClient.swift

public struct CommandResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public var combinedMessage: String {
        let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !err.isEmpty { return err }
        return stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Thread-safe handle allowing the UI to cancel a running ADB transfer immediately.
public final class ProcessCancellationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    fileprivate func attach(_ process: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { return false }
        self.process = process
        return true
    }

    fileprivate func detach() {
        lock.lock()
        defer { lock.unlock() }
        self.process = nil
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let active = process
        lock.unlock()

        guard let active = active, active.isRunning else { return }
        active.terminate()
        // Fallback SIGKILL if adb does not exit promptly on SIGTERM
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.45) {
            if active.isRunning {
                kill(active.processIdentifier, SIGKILL)
            }
        }
    }
}

private final class DataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func snapshot() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

private final class LineAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = ""

    func push(_ text: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        pending.append(text)
        let parts = pending.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
        pending = parts.last ?? ""
        return parts.dropLast().filter { !$0.isEmpty }
    }
}

public actor ADBClient {
    private let explicitADBURL: URL?

    public init(adbURL: URL? = nil) {
        self.explicitADBURL = adbURL
    }

    /// Finds the bundled `adb` binary inside `PortBridge.app/Contents/Resources/adb` first,
    /// then falls back to common macOS developer locations.
    public static func locateADB() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent("adb"))
        }
        if let bundleADB = Bundle.main.url(forResource: "adb", withExtension: nil) {
            candidates.append(bundleADB)
        }
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/adb"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/adb"))
        candidates.append(
            fm.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Android/sdk/platform-tools/adb")
        )

        for url in candidates {
            if fm.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    public func resolvedADBURL() throws -> URL {
        if let explicitADBURL = explicitADBURL,
           FileManager.default.isExecutableFile(atPath: explicitADBURL.path) {
            return explicitADBURL
        }
        guard let located = Self.locateADB() else {
            throw PortBridgeError.adbNotFound
        }
        return located
    }

    /// Checks whether the ADB binary is available without throwing.
    public func isADBAvailable() -> Bool {
        (try? resolvedADBURL()) != nil
    }

    /// Executes `adb` with an exact argument array (never via a local shell).
    /// All work runs asynchronously off the main thread.
    public func run(
        _ arguments: [String],
        cancellationBox: ProcessCancellationBox? = nil,
        onOutputLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> CommandResult {
        let adbURL = try resolvedADBURL()
        if cancellationBox?.isCancelled == true {
            throw PortBridgeError.cancelled
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = adbURL
                process.arguments = arguments

                var env = ProcessInfo.processInfo.environment
                env["LC_ALL"] = "en_US.UTF-8"
                env["LANG"] = "en_US.UTF-8"
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let stdoutBuffer = DataBuffer()
                let stderrBuffer = DataBuffer()

                let lineAccumulator = LineAccumulator()

                let emitLines: @Sendable (Data) -> Void = { chunk in
                    guard let onOutputLine = onOutputLine,
                          let text = String(data: chunk, encoding: .utf8)
                    else { return }
                    for line in lineAccumulator.push(text) {
                        onOutputLine(line)
                    }
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { return }
                    stdoutBuffer.append(chunk)
                    emitLines(chunk)
                }
                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { return }
                    stderrBuffer.append(chunk)
                    emitLines(chunk)
                }

                process.terminationHandler = { finished in
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil

                    let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    if !remainingOut.isEmpty { stdoutBuffer.append(remainingOut) }
                    let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    if !remainingErr.isEmpty { stderrBuffer.append(remainingErr) }

                    cancellationBox?.detach()

                    if cancellationBox?.isCancelled == true {
                        continuation.resume(throwing: PortBridgeError.cancelled)
                        return
                    }

                    let outStr = String(data: stdoutBuffer.snapshot(), encoding: .utf8) ?? ""
                    let errStr = String(data: stderrBuffer.snapshot(), encoding: .utf8) ?? ""

                    continuation.resume(
                        returning: CommandResult(
                            exitCode: finished.terminationStatus,
                            stdout: outStr,
                            stderr: errStr
                        )
                    )
                }

                if let box = cancellationBox, !box.attach(process) {
                    continuation.resume(throwing: PortBridgeError.cancelled)
                    return
                }

                do {
                    try process.run()
                } catch {
                    cancellationBox?.detach()
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(
                        throwing: PortBridgeError.commandFailed("Failed to launch ADB: \(error.localizedDescription)")
                    )
                }
            }
        }
    }

    public func listDevices() async throws -> [AndroidDevice] {
        let result = try await run(["devices", "-l"])
        if result.exitCode != 0 {
            throw PortBridgeError.commandFailed(friendlyError(result.combinedMessage))
        }
        return ADBParsers.parseDevices(output: result.stdout)
    }

    public func listDirectory(serial: String, path: String) async throws -> [RemoteItem] {
        let cleanPath = RemotePath.normalize(path)
        let quotedPath = ShellEscaping.posixQuote(cleanPath)

        // Uses ASCII RS (0x1E) and US (0x1F) with filename placed last so spaces,
        // quotes, non-English characters, and special symbols never break parsing.
        let statScript = """
        DIR=\(quotedPath); \
        if [ ! -e "$DIR" ]; then echo "__PB_MISSING__" >&2; exit 2; fi; \
        if [ ! -d "$DIR" ]; then echo "__PB_NOTDIR__" >&2; exit 3; fi; \
        RS=$(printf '\\036'); US=$(printf '\\037'); \
        if ! command -v stat >/dev/null 2>&1; then exit 4; fi; \
        for f in "$DIR"/* "$DIR"/.[!.]* "$DIR"/..?*; do \
          [ -e "$f" ] || [ -L "$f" ] || continue; \
          [ -d "$f" ] && d=1 || d=0; \
          out=$(stat -c "%F${US}%s${US}%Y${US}%A${US}" -- "$f" 2>/dev/null) || continue; \
          b=${f##*/}; \
          printf '%s%s%s%s%s' "$RS" "$d" "$US" "$out" "$b"; \
        done
        """

        let statResult = try await run(["-s", serial, "shell", statScript])
        if statResult.exitCode == 2 {
            throw PortBridgeError.commandFailed("Folder not found: \(cleanPath)")
        }
        if statResult.exitCode == 3 {
            throw PortBridgeError.commandFailed("“\(RemotePath.lastComponent(of: cleanPath))” is not a folder.")
        }
        if statResult.exitCode == 0 {
            let parsed = ADBParsers.parseStatListing(output: statResult.stdout, parentPath: cleanPath)
            // Also check for permission failure on empty result if ls reports denied
            return parsed
        }

        // Fallback to `ls -la --full-time`, then `ls -la`
        let fullLs = try await run(["-s", serial, "shell", "ls -la --full-time \(quotedPath)"])
        if fullLs.exitCode == 0 {
            return ADBParsers.parseLsListing(output: fullLs.stdout, parentPath: cleanPath)
        }
        let basicLs = try await run(["-s", serial, "shell", "ls -la \(quotedPath)"])
        if basicLs.exitCode != 0 {
            throw PortBridgeError.commandFailed(friendlyError(basicLs.combinedMessage))
        }
        return ADBParsers.parseLsListing(output: basicLs.stdout, parentPath: cleanPath)
    }

    public func remoteExists(serial: String, path: String) async throws -> Bool {
        let quoted = ShellEscaping.posixQuote(RemotePath.normalize(path))
        let res = try await run(["-s", serial, "shell", "[ -e \(quoted) ] || [ -L \(quoted) ]"])
        return res.exitCode == 0
    }

    public func makeDirectory(serial: String, parent: String, name: String) async throws {
        let validName = try RemotePath.validateEntryName(name)
        let target = RemotePath.join(parent, validName)
        if try await remoteExists(serial: serial, path: target) {
            throw PortBridgeError.alreadyExists(validName)
        }
        let res = try await run(["-s", serial, "shell", "mkdir -p -- \(ShellEscaping.posixQuote(target))"])
        if res.exitCode != 0 {
            throw PortBridgeError.commandFailed(friendlyError(res.combinedMessage))
        }
    }

    public func renameItem(serial: String, path: String, newName: String) async throws {
        let validName = try RemotePath.validateEntryName(newName)
        let cleanSource = RemotePath.normalize(path)
        let parent = RemotePath.parent(of: cleanSource)
        let target = RemotePath.join(parent, validName)
        guard cleanSource != target else { return }

        if try await remoteExists(serial: serial, path: target) {
            throw PortBridgeError.alreadyExists(validName)
        }
        let cmd = "mv -- \(ShellEscaping.posixQuote(cleanSource)) \(ShellEscaping.posixQuote(target))"
        let res = try await run(["-s", serial, "shell", cmd])
        if res.exitCode != 0 {
            throw PortBridgeError.commandFailed(friendlyError(res.combinedMessage))
        }
    }

    public func deleteItem(serial: String, item: RemoteItem) async throws {
        let quoted = ShellEscaping.posixQuote(RemotePath.normalize(item.path))
        let flag = item.isDirectory && !item.isSymlink ? "-rf" : "-f"
        let res = try await run(["-s", serial, "shell", "rm \(flag) -- \(quoted)"])
        if res.exitCode != 0 {
            throw PortBridgeError.commandFailed(friendlyError(res.combinedMessage))
        }
    }

    public func remoteByteSize(serial: String, item: RemoteItem) async -> Int64? {
        if !item.isDirectory && item.size > 0 {
            return item.size
        }
        let quoted = ShellEscaping.posixQuote(RemotePath.normalize(item.path))
        if item.isDirectory {
            // `du -sk` works across all Android versions (toybox & toolbox); convert KiB -> bytes
            if let res = try? await run(["-s", serial, "shell", "du -sk -- \(quoted) 2>/dev/null"]),
               res.exitCode == 0 {
                let firstToken = res.stdout.split(whereSeparator: { $0 == "\t" || $0 == " " || $0 == "\n" }).first
                if let kb = firstToken.flatMap({ Int64($0) }) {
                    return kb * 1024
                }
            }
        }
        return nil
    }

    public func push(
        serial: String,
        localURL: URL,
        remoteDirectory: String,
        cancellationBox: ProcessCancellationBox,
        onProgress: @escaping @Sendable (Double?, String) -> Void
    ) async throws -> String {
        let name = localURL.lastPathComponent
        let cleanDir = RemotePath.normalize(remoteDirectory)
        let isDir = (try? localURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let targetPath = RemotePath.join(cleanDir, name)

        // When target directory already exists, push into parent to avoid `/foo/foo` nesting.
        let exists = (try? await remoteExists(serial: serial, path: targetPath)) ?? false
        let adbDest = (isDir && exists) ? cleanDir : targetPath

        onProgress(nil, "Starting upload of \(name)…")

        let res = try await run(
            ["-s", serial, "push", localURL.path, adbDest],
            cancellationBox: cancellationBox,
            onOutputLine: { line in
                if let prog = ADBParsers.parseTransferProgress(line: line) {
                    onProgress(prog.fraction, "\(Int((prog.fraction * 100).rounded()))% — \(name)")
                }
            }
        )

        if res.exitCode != 0 {
            throw PortBridgeError.commandFailed(friendlyError(res.combinedMessage))
        }
        onProgress(1.0, "Copied \(name)")
        return targetPath
    }

    public func pull(
        serial: String,
        item: RemoteItem,
        localDirectory: URL,
        cancellationBox: ProcessCancellationBox,
        onProgress: @escaping @Sendable (Double?, String) -> Void
    ) async throws -> URL {
        let destURL = localDirectory.appendingPathComponent(item.name)
        let fm = FileManager.default
        let destExistsAsDir = item.isDirectory && {
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: destURL.path, isDirectory: &isDir) && isDir.boolValue
        }()
        let adbDest = destExistsAsDir ? localDirectory.path : destURL.path

        let totalBytes = await remoteByteSize(serial: serial, item: item)
        let monitorTask: Task<Void, Never>?

        if let totalBytes = totalBytes, totalBytes > 0 {
            monitorTask = Task.detached(priority: .utility) {
                while !Task.isCancelled && !cancellationBox.isCancelled {
                    try? await Task.sleep(nanoseconds: 220_000_000)
                    guard !Task.isCancelled else { break }
                    let current = Self.localByteSize(at: destURL)
                    if current > 0 {
                        let frac = min(0.99, Double(current) / Double(totalBytes))
                        let doneStr = ByteCountFormatter.string(fromByteCount: current, countStyle: .file)
                        let allStr = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
                        onProgress(frac, "\(doneStr) of \(allStr)")
                    }
                }
            }
        } else {
            monitorTask = nil
        }

        defer { monitorTask?.cancel() }

        onProgress(nil, "Starting copy of \(item.name)…")

        let res = try await run(
            ["-s", serial, "pull", item.path, adbDest],
            cancellationBox: cancellationBox,
            onOutputLine: { line in
                if let prog = ADBParsers.parseTransferProgress(line: line) {
                    onProgress(prog.fraction, "\(Int((prog.fraction * 100).rounded()))% — \(item.name)")
                }
            }
        )

        if res.exitCode != 0 {
            throw PortBridgeError.commandFailed(friendlyError(res.combinedMessage))
        }
        onProgress(1.0, "Copied \(item.name)")
        return destURL
    }

    public static func localByteSize(at url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true {
                total += Int64(values.fileSize ?? 0)
            }
        }
        return total
    }

    private func friendlyError(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("unauthorized") {
            return "Phone not authorized. Unlock your phone, tap “Allow” on the USB debugging prompt, and try again."
        }
        if lower.contains("device offline") || lower.contains("offline") {
            return "The phone appears offline. Unplug the USB cable, reconnect it, and make sure the screen is unlocked."
        }
        if lower.contains("device") && lower.contains("not found") {
            return "The phone was disconnected. Reconnect the USB cable and try again."
        }
        if lower.contains("permission denied") {
            return "Android blocked access to this folder or file. Newer Android versions restrict system folders like Android/data."
        }
        if lower.contains("no space left") {
            return "Not enough storage space to finish the copy."
        }
        if lower.contains("read-only file system") {
            return "This location is read-only and cannot be modified."
        }
        return raw.isEmpty ? "The operation failed." : raw
    }
}

// MARK: - BrowserViewModel.swift

@MainActor
final class BrowserViewModel: ObservableObject {
    @Published var devices: [AndroidDevice] = []
    @Published var selectedDeviceSerial: String?
    @Published var adbAvailable: Bool = true

    @Published var currentPath: String = RemotePath.root
    @Published var items: [RemoteItem] = []
    @Published var selectedIDs: Set<String> = []
    @Published var isLoadingDirectory: Bool = false
    @Published var directoryError: String?

    @Published var searchQuery: String = ""
    @Published var showHiddenFiles: Bool = false
    @Published var sortField: SortField = .name
    @Published var sortAscending: Bool = true

    @Published var activeTransfer: TransferStatus?
    @Published var isBusyTransferring: Bool = false

    @Published var errorMessage: String?
    @Published var showErrorAlert: Bool = false

    @Published var showHelpSheet: Bool = false
    @Published var showAboutSheet: Bool = false
    @Published var showNewFolderSheet: Bool = false
    @Published var itemToRename: RemoteItem?
    @Published var pendingDeleteItems: [RemoteItem] = []
    @Published var showDeleteConfirmation: Bool = false

    @Published private(set) var backStack: [String] = []
    @Published private(set) var forwardStack: [String] = []

    let adb = ADBClient()
    private var monitorTask: Task<Void, Never>?
    private var directoryTask: Task<Void, Never>?
    private var transferCancellation: ProcessCancellationBox?
    private var lastDeviceSignature: String = ""

    var selectedDevice: AndroidDevice? {
        guard let serial = selectedDeviceSerial else { return nil }
        return devices.first(where: { $0.serial == serial })
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var canGoUp: Bool { RemotePath.normalize(currentPath) != "/" }

    var selectedItems: [RemoteItem] {
        items.filter { selectedIDs.contains($0.id) }
    }

    var filteredAndSortedItems: [RemoteItem] {
        var list = items
        if !showHiddenFiles {
            list = list.filter { !$0.name.hasPrefix(".") }
        }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(query) }
        }

        list.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            let comparison: ComparisonResult
            switch sortField {
            case .name:
                comparison = lhs.name.localizedStandardCompare(rhs.name)
            case .date:
                let ld = lhs.modifiedDate ?? .distantPast
                let rd = rhs.modifiedDate ?? .distantPast
                comparison = ld.compare(rd)
            case .size:
                if lhs.size == rhs.size {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lhs.size < rhs.size ? .orderedAscending : .orderedDescending
                }
            }
            if comparison == .orderedSame {
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return sortAscending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
        return list
    }

    var breadcrumbs: [(title: String, path: String)] {
        RemotePath.breadcrumbs(for: currentPath)
    }

    func startMonitoring() {
        guard monitorTask == nil else { return }
        monitorTask = Task { [weak self] in
            guard let self = self else { return }
            while !Task.isCancelled {
                await self.pollDevices()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stopMonitoring() {
        monitorTask?.cancel()
        monitorTask = nil
        directoryTask?.cancel()
        directoryTask = nil
    }

    func pollDevices() async {
        let available = await adb.isADBAvailable()
        adbAvailable = available
        guard available else {
            devices = []
            selectedDeviceSerial = nil
            items = []
            directoryError = PortBridgeError.adbNotFound.localizedDescription
            return
        }

        do {
            let detected = try await adb.listDevices()
            let signature = detected.map { "\($0.serial):\($0.state.label)" }.joined(separator: "|")
            let previousSelectedReady = selectedDevice?.isReady ?? false

            devices = detected

            if let current = selectedDeviceSerial,
               !detected.contains(where: { $0.serial == current }) {
                selectedDeviceSerial = nil
            }

            if selectedDeviceSerial == nil {
                selectedDeviceSerial = detected.first(where: { $0.isReady })?.serial ?? detected.first?.serial
            } else if !previousSelectedReady,
                      let readyFirst = detected.first(where: { $0.isReady })?.serial,
                      selectedDevice?.isReady != true {
                selectedDeviceSerial = readyFirst
            }

            if signature != lastDeviceSignature {
                lastDeviceSignature = signature
                if let active = selectedDevice, active.isReady {
                    loadDirectory(at: currentPath, pushHistory: false)
                } else {
                    items = []
                    selectedIDs = []
                    directoryError = nil
                }
            }
        } catch {
            // Keep polling quietly unless no devices are present
            if devices.isEmpty {
                directoryError = error.localizedDescription
            }
        }
    }

    func selectDevice(_ device: AndroidDevice) {
        guard selectedDeviceSerial != device.serial else { return }
        selectedDeviceSerial = device.serial
        backStack = []
        forwardStack = []
        currentPath = RemotePath.root
        selectedIDs = []
        items = []
        if device.isReady {
            loadDirectory(at: RemotePath.root, pushHistory: false)
        }
    }

    func navigate(to path: String) {
        let clean = RemotePath.normalize(path)
        guard clean != currentPath || items.isEmpty else {
            refresh()
            return
        }
        loadDirectory(at: clean, pushHistory: true)
    }

    func openItem(_ item: RemoteItem) {
        guard item.isDirectory else { return }
        navigate(to: item.path)
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(currentPath)
        loadDirectory(at: previous, pushHistory: false)
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(currentPath)
        loadDirectory(at: next, pushHistory: false)
    }

    func goUp() {
        guard canGoUp else { return }
        navigate(to: RemotePath.parent(of: currentPath))
    }

    func refresh() {
        loadDirectory(at: currentPath, pushHistory: false)
    }

    func toggleSort(_ field: SortField) {
        if sortField == field {
            sortAscending.toggle()
        } else {
            sortField = field
            sortAscending = true
        }
    }

    private func loadDirectory(at path: String, pushHistory: Bool) {
        guard let device = selectedDevice, device.isReady else {
            items = []
            selectedIDs = []
            return
        }

        let targetPath = RemotePath.normalize(path)
        if pushHistory && targetPath != currentPath {
            backStack.append(currentPath)
            forwardStack = []
        }
        currentPath = targetPath
        selectedIDs = []
        directoryError = nil
        isLoadingDirectory = true

        directoryTask?.cancel()
        let serial = device.serial
        let adbClient = adb

        directoryTask = Task { [weak self] in
            do {
                let fetched = try await adbClient.listDirectory(serial: serial, path: targetPath)
                guard !Task.isCancelled, let self = self else { return }
                self.items = fetched
                self.isLoadingDirectory = false
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self = self else { return }
                self.items = []
                self.directoryError = error.localizedDescription
                self.isLoadingDirectory = false
            }
        }
    }

    // MARK: - File Operations

    func createFolder(named rawName: String) {
        guard let device = selectedDevice, device.isReady else { return }
        let serial = device.serial
        let parent = currentPath
        let adbClient = adb

        Task { [weak self] in
            do {
                try await adbClient.makeDirectory(serial: serial, parent: parent, name: rawName)
                self?.refresh()
            } catch {
                self?.presentError(error.localizedDescription)
            }
        }
    }

    func renameItem(_ item: RemoteItem, to rawName: String) {
        guard let device = selectedDevice, device.isReady else { return }
        let serial = device.serial
        let adbClient = adb

        Task { [weak self] in
            do {
                try await adbClient.renameItem(serial: serial, path: item.path, newName: rawName)
                self?.refresh()
            } catch {
                self?.presentError(error.localizedDescription)
            }
        }
    }

    func requestDelete(_ targets: [RemoteItem]) {
        guard !targets.isEmpty else { return }
        pendingDeleteItems = targets
        showDeleteConfirmation = true
    }

    func confirmDelete() {
        guard let device = selectedDevice, device.isReady else { return }
        let targets = pendingDeleteItems
        pendingDeleteItems = []
        showDeleteConfirmation = false
        guard !targets.isEmpty else { return }

        let serial = device.serial
        let adbClient = adb

        Task { [weak self] in
            do {
                for item in targets {
                    try await adbClient.deleteItem(serial: serial, item: item)
                }
                self?.refresh()
            } catch {
                self?.presentError(error.localizedDescription)
                self?.refresh()
            }
        }
    }

    // MARK: - Transfers (Never on main thread)

    func chooseAndUploadToPhone() {
        guard let device = selectedDevice, device.isReady else { return }
        let panel = NSOpenPanel()
        panel.title = "Copy to \(device.displayName)"
        panel.prompt = "Copy to Phone"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        uploadURLs(panel.urls, to: currentPath)
    }

    func chooseFolderAndDownload(_ targets: [RemoteItem]) {
        guard !targets.isEmpty else { return }
        guard let device = selectedDevice, device.isReady else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Destination on Mac"
        panel.prompt = "Copy Here"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let destination = panel.url else { return }
        downloadItems(targets, to: destination)
    }

    func uploadURLs(_ urls: [URL], to remoteDirectory: String? = nil) {
        guard let device = selectedDevice, device.isReady else {
            presentError("Connect and unlock an Android phone before copying files.")
            return
        }
        guard !isBusyTransferring else {
            presentError("Wait for the current transfer to finish or cancel it first.")
            return
        }
        let localURLs = urls.filter { $0.isFileURL }
        guard !localURLs.isEmpty else { return }

        let serial = device.serial
        let destDir = RemotePath.normalize(remoteDirectory ?? currentPath)
        let adbClient = adb
        let box = ProcessCancellationBox()
        transferCancellation = box
        isBusyTransferring = true

        Task.detached(priority: .userInitiated) { [weak self] in
            var failedMessage: String?
            let totalCount = localURLs.count

            for (index, url) in localURLs.enumerated() {
                let name = url.lastPathComponent
                let prefix = totalCount > 1 ? "(\(index + 1)/\(totalCount)) " : ""

                await MainActor.run {
                    self?.activeTransfer = TransferStatus(
                        itemName: "\(prefix)\(name)",
                        direction: .toDevice,
                        progress: nil,
                        detail: "Preparing…",
                        state: .running
                    )
                }

                do {
                    _ = try await adbClient.push(
                        serial: serial,
                        localURL: url,
                        remoteDirectory: destDir,
                        cancellationBox: box
                    ) { fraction, detail in
                        Task { @MainActor [weak self] in
                            guard var current = self?.activeTransfer, current.state == .running else { return }
                            current.progress = fraction
                            current.detail = detail
                            self?.activeTransfer = current
                        }
                    }
                } catch PortBridgeError.cancelled {
                    await MainActor.run {
                        self?.activeTransfer?.state = .cancelled
                        self?.activeTransfer?.detail = "Cancelled"
                        self?.isBusyTransferring = false
                        self?.transferCancellation = nil
                        self?.refresh()
                    }
                    return
                } catch {
                    failedMessage = error.localizedDescription
                    break
                }
            }

            await MainActor.run {
                self?.isBusyTransferring = false
                self?.transferCancellation = nil
                if let failedMessage = failedMessage {
                    self?.activeTransfer?.state = .failed(failedMessage)
                    self?.activeTransfer?.detail = failedMessage
                    self?.presentError(failedMessage)
                } else {
                    let noun = totalCount == 1 ? localURLs[0].lastPathComponent : "\(totalCount) items"
                    self?.activeTransfer?.state = .completed
                    self?.activeTransfer?.progress = 1.0
                    self?.activeTransfer?.detail = "Finished copying \(noun) to phone"
                    self?.refresh()
                    self?.autoClearCompletedBanner()
                }
            }
        }
    }

    func downloadItems(_ targets: [RemoteItem], to localDirectory: URL) {
        guard let device = selectedDevice, device.isReady else {
            presentError("Connect and unlock an Android phone before copying files.")
            return
        }
        guard !isBusyTransferring else {
            presentError("Wait for the current transfer to finish or cancel it first.")
            return
        }
        guard !targets.isEmpty else { return }

        let serial = device.serial
        let adbClient = adb
        let box = ProcessCancellationBox()
        transferCancellation = box
        isBusyTransferring = true

        Task.detached(priority: .userInitiated) { [weak self] in
            var failedMessage: String?
            let totalCount = targets.count

            for (index, item) in targets.enumerated() {
                let prefix = totalCount > 1 ? "(\(index + 1)/\(totalCount)) " : ""

                await MainActor.run {
                    self?.activeTransfer = TransferStatus(
                        itemName: "\(prefix)\(item.name)",
                        direction: .toMac,
                        progress: nil,
                        detail: "Preparing…",
                        state: .running
                    )
                }

                do {
                    _ = try await adbClient.pull(
                        serial: serial,
                        item: item,
                        localDirectory: localDirectory,
                        cancellationBox: box
                    ) { fraction, detail in
                        Task { @MainActor [weak self] in
                            guard var current = self?.activeTransfer, current.state == .running else { return }
                            current.progress = fraction
                            current.detail = detail
                            self?.activeTransfer = current
                        }
                    }
                } catch PortBridgeError.cancelled {
                    await MainActor.run {
                        self?.activeTransfer?.state = .cancelled
                        self?.activeTransfer?.detail = "Cancelled"
                        self?.isBusyTransferring = false
                        self?.transferCancellation = nil
                    }
                    return
                } catch {
                    failedMessage = error.localizedDescription
                    break
                }
            }

            await MainActor.run {
                self?.isBusyTransferring = false
                self?.transferCancellation = nil
                if let failedMessage = failedMessage {
                    self?.activeTransfer?.state = .failed(failedMessage)
                    self?.activeTransfer?.detail = failedMessage
                    self?.presentError(failedMessage)
                } else {
                    let noun = totalCount == 1 ? targets[0].name : "\(totalCount) items"
                    self?.activeTransfer?.state = .completed
                    self?.activeTransfer?.progress = 1.0
                    self?.activeTransfer?.detail = "Saved \(noun) to \(localDirectory.lastPathComponent)"
                    self?.autoClearCompletedBanner()
                }
            }
        }
    }

    func cancelActiveTransfer() {
        transferCancellation?.cancel()
    }

    func dismissTransferBanner() {
        guard !isBusyTransferring else { return }
        activeTransfer = nil
    }

    private func autoClearCompletedBanner() {
        let capturedID = activeTransfer?.id
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self = self else { return }
            if self.activeTransfer?.id == capturedID, self.activeTransfer?.state == .completed {
                self.activeTransfer = nil
            }
        }
    }

    /// Creates an NSItemProvider for dragging a remote file or folder directly out to Finder.
    /// The actual ADB pull runs on a background thread when Finder accepts the drop.
    func makeDragProvider(for item: RemoteItem) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = item.name

        guard let device = selectedDevice, device.isReady else {
            return provider
        }

        let serial = device.serial
        let adbClient = adb
        let typeIdentifier = item.isDirectory ? UTType.folder.identifier : UTType.data.identifier

        provider.registerFileRepresentation(
            forTypeIdentifier: typeIdentifier,
            fileOptions: [],
            visibility: .all
        ) { [weak self] completion in
            let progress = Progress(totalUnitCount: 100)
            let box = ProcessCancellationBox()
            progress.cancellationHandler = {
                box.cancel()
            }

            Task.detached(priority: .userInitiated) {
                let tempBase = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PortBridge-Drag", isDirectory: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: tempBase, withIntermediateDirectories: true)
                    await MainActor.run {
                        self?.transferCancellation = box
                        self?.isBusyTransferring = true
                        self?.activeTransfer = TransferStatus(
                            itemName: item.name,
                            direction: .toMac,
                            progress: nil,
                            detail: "Dragging to Mac…"
                        )
                    }

                    let pulledURL = try await adbClient.pull(
                        serial: serial,
                        item: item,
                        localDirectory: tempBase,
                        cancellationBox: box
                    ) { frac, detail in
                        if let frac = frac {
                            progress.completedUnitCount = Int64((frac * 100).rounded())
                        }
                        Task { @MainActor [weak self] in
                            guard var current = self?.activeTransfer, current.state == .running else { return }
                            current.progress = frac
                            current.detail = detail
                            self?.activeTransfer = current
                        }
                    }

                    await MainActor.run {
                        self?.isBusyTransferring = false
                        self?.transferCancellation = nil
                        self?.activeTransfer?.state = .completed
                        self?.activeTransfer?.progress = 1.0
                        self?.activeTransfer?.detail = "Dragged \(item.name) to Mac"
                        self?.autoClearCompletedBanner()
                    }
                    completion(pulledURL, false, nil)
                } catch {
                    await MainActor.run {
                        self?.isBusyTransferring = false
                        self?.transferCancellation = nil
                        if case PortBridgeError.cancelled = error {
                            self?.activeTransfer?.state = .cancelled
                            self?.activeTransfer?.detail = "Cancelled"
                        } else {
                            self?.activeTransfer?.state = .failed(error.localizedDescription)
                            self?.activeTransfer?.detail = error.localizedDescription
                            self?.presentError(error.localizedDescription)
                        }
                    }
                    completion(nil, false, error)
                }
            }
            return progress
        }

        return provider
    }

    func presentError(_ message: String) {
        errorMessage = message
        showErrorAlert = true
    }

    func handleFileDrop(providers: [NSItemProvider], into directory: String? = nil) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }

        let targetDir = directory ?? currentPath
        let group = DispatchGroup()
        let collector = URLCollector()

        for provider in matching {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let url = item as? URL {
                    collector.append(url)
                } else if let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil) {
                    collector.append(url)
                } else if let nsURL = item as? NSURL,
                          let url = nsURL as URL? {
                    collector.append(url)
                }
            }
        }

        group.notify(queue: .main) { [weak self] in
            let urls = collector.urls()
            if !urls.isEmpty {
                self?.uploadURLs(urls, to: targetDir)
            }
        }
        return true
    }
}

private final class URLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        storage.append(url)
        lock.unlock()
    }

    func urls() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

// MARK: - VisualEffectView.swift

/// Native macOS translucent glass backing matching Finder's sidebar in light and dark mode.
struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    init(
        material: NSVisualEffectView.Material = .sidebar,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

// MARK: - SidebarView.swift

struct SidebarView: View {
    @ObservedObject var viewModel: BrowserViewModel

    var body: some View {
        VStack(spacing: 0) {
            List {
                Section("Devices") {
                    if viewModel.devices.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "cable.connector")
                                .foregroundColor(.secondary.opacity(0.7))
                            Text("No phone detected")
                                .font(.callout)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 2)
                    } else {
                        ForEach(viewModel.devices) { device in
                            Button {
                                viewModel.selectDevice(device)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "candybarphone")
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundColor(device.isReady ? .accentColor : .secondary)
                                        .frame(width: 18)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(device.displayName)
                                            .font(.body)
                                            .lineLimit(1)
                                            .foregroundColor(.primary)
                                        Text(device.state.label)
                                            .font(.caption2)
                                            .foregroundColor(device.isReady ? .secondary : .orange)
                                    }

                                    Spacer()

                                    Circle()
                                        .fill(statusColor(for: device.state))
                                        .frame(width: 7, height: 7)
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(
                                viewModel.selectedDeviceSerial == device.serial
                                    ? Color.accentColor.opacity(0.16)
                                    : Color.clear
                            )
                        }
                    }
                }

                Section("Locations") {
                    ForEach(SidebarLocation.defaults) { location in
                        Button {
                            viewModel.navigate(to: location.path)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: location.symbolName)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.accentColor)
                                    .frame(width: 18)
                                Text(location.title)
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.selectedDevice?.isReady != true)
                        .listRowBackground(
                            isCurrentLocation(location)
                                ? Color.accentColor.opacity(0.16)
                                : Color.clear
                        )
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            Divider()

            HStack(spacing: 8) {
                Button {
                    viewModel.showHelpSheet = true
                } label: {
                    Label("Setup Help", systemImage: "questionmark.circle")
                        .font(.callout)
                }
                .buttonStyle(.plain)
                .foregroundColor(.secondary)

                Spacer()

                Button {
                    viewModel.showAboutSheet = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(.callout)
                }
                .buttonStyle(.plain)
                .foregroundColor(.secondary)
                .help("About PortBridge & Credits")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(VisualEffectView(material: .sidebar, blendingMode: .behindWindow))
    }

    private func isCurrentLocation(_ location: SidebarLocation) -> Bool {
        RemotePath.normalize(viewModel.currentPath) == RemotePath.normalize(location.path)
    }

    private func statusColor(for state: DeviceState) -> Color {
        switch state {
        case .device: return .green
        case .unauthorized, .authorizing: return .orange
        case .offline, .noPermissions, .unknown: return .red
        }
    }
}

// MARK: - FileBrowserView.swift

struct FileBrowserView: View {
    @ObservedObject var viewModel: BrowserViewModel

    var body: some View {
        VStack(spacing: 0) {
            columnHeader
            Divider()

            if viewModel.isLoadingDirectory && viewModel.items.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Loading folder…")
                        .font(.callout)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = viewModel.directoryError {
                VStack(spacing: 12) {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 36, weight: .light))
                        .foregroundColor(.secondary)
                    Text(error)
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    Button("Try Again") {
                        viewModel.refresh()
                    }
                    .buttonStyle(.bordered)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.filteredAndSortedItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 36, weight: .light))
                        .foregroundColor(.secondary.opacity(0.75))
                    Text(viewModel.searchQuery.isEmpty ? "This folder is empty" : "No matching items")
                        .font(.callout)
                        .fontWeight(.medium)
                    Text("Drop files or folders from Finder here to copy them to your phone.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $viewModel.selectedIDs) {
                    ForEach(viewModel.filteredAndSortedItems) { item in
                        fileRow(item)
                            .tag(item.id)
                            .onDrag {
                                viewModel.makeDragProvider(for: item)
                            }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .contextMenu(forSelectionType: String.self) { ids in
                    let targets = viewModel.items.filter { ids.contains($0.id) }
                    if let first = targets.first {
                        rowContextMenu(for: first, targets: targets)
                    } else {
                        Button("New Folder…") { viewModel.showNewFolderSheet = true }
                        Button("Copy Files from Mac…") { viewModel.chooseAndUploadToPhone() }
                        Divider()
                        Button("Refresh") { viewModel.refresh() }
                    }
                } primaryAction: { ids in
                    let targets = viewModel.items.filter { ids.contains($0.id) }
                    if targets.count == 1, targets[0].isDirectory {
                        viewModel.openItem(targets[0])
                    } else {
                        viewModel.chooseFolderAndDownload(targets)
                    }
                }
            }
        }
    }

    private var columnHeader: some View {
        HStack(spacing: 12) {
            sortButton(title: "Name", field: .name)
                .frame(maxWidth: .infinity, alignment: .leading)

            sortButton(title: "Date Modified", field: .date)
                .frame(width: 170, alignment: .leading)

            sortButton(title: "Size", field: .size)
                .frame(width: 90, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func sortButton(title: String, field: SortField) -> some View {
        Button {
            viewModel.toggleSort(field)
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(viewModel.sortField == field ? .primary : .secondary)
                if viewModel.sortField == field {
                    Image(systemName: viewModel.sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func fileRow(_ item: RemoteItem) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: item.symbolName)
                    .font(.system(size: 14))
                    .foregroundColor(item.isDirectory ? .accentColor : .secondary)
                    .frame(width: 20)

                Text(item.name)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(item.displayDate)
                .font(.callout)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .frame(width: 170, alignment: .leading)

            Text(item.displaySize)
                .font(.callout)
                .monospacedDigit()
                .foregroundColor(.secondary)
                .lineLimit(1)
                .frame(width: 90, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func rowContextMenu(for item: RemoteItem, targets actionTargets: [RemoteItem]) -> some View {
        if item.isDirectory {
            Button("Open Folder") {
                viewModel.openItem(item)
            }
            Divider()
        }

        Button(actionTargets.count > 1 ? "Copy \(actionTargets.count) Items to Mac…" : "Copy to Mac…") {
            viewModel.chooseFolderAndDownload(actionTargets)
        }
        .disabled(viewModel.isBusyTransferring)

        if actionTargets.count == 1 {
            Button("Rename…") {
                viewModel.itemToRename = item
            }
        }

        Button(actionTargets.count > 1 ? "Delete \(actionTargets.count) Items…" : "Delete…", role: .destructive) {
            viewModel.requestDelete(actionTargets)
        }

        Divider()

        Button("New Folder…") {
            viewModel.showNewFolderSheet = true
        }
    }
}

// MARK: - TransferBarView.swift

struct TransferBarView: View {
    let transfer: TransferStatus
    let onCancel: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 16))
                .foregroundColor(iconColor)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(transfer.direction.label)
                        .font(.caption)
                        .fontWeight(.semibold)
                    Text("·")
                        .foregroundColor(.secondary)
                    Text(transfer.itemName)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if transfer.state == .running {
                    if let progress = transfer.progress {
                        ProgressView(value: progress, total: 1.0)
                            .progressViewStyle(.linear)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }
                }

                Text(transfer.detail)
                    .font(.caption2)
                    .foregroundColor(detailColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if transfer.state == .running {
                Button("Cancel", action: onCancel)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else {
                Button("Dismiss", action: onDismiss)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var iconName: String {
        switch transfer.state {
        case .running: return transfer.direction.symbolName
        case .completed: return "checkmark.circle.fill"
        case .cancelled: return "xmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var iconColor: Color {
        switch transfer.state {
        case .running: return .accentColor
        case .completed: return .green
        case .cancelled: return .secondary
        case .failed: return .red
        }
    }

    private var detailColor: Color {
        if case .failed = transfer.state {
            return .red
        }
        return .secondary
    }
}

// MARK: - HelpView.swift

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("USB Debugging Setup")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text("One-time setup to connect your Android phone to this Mac over USB.")
                        .font(.callout)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    stepRow(
                        number: "1",
                        symbol: "gearshape.fill",
                        title: "Unlock Developer Options",
                        detail: "Open Settings → About phone (on Samsung: About phone → Software information). Tap “Build number” 7 times until your phone says you are a developer."
                    )

                    stepRow(
                        number: "2",
                        symbol: "wrench.and.screwdriver.fill",
                        title: "Turn on USB Debugging",
                        detail: "Go back to Settings → System → Developer options (on Xiaomi: Additional settings → Developer options). Switch on “USB debugging” and confirm."
                    )

                    stepRow(
                        number: "3",
                        symbol: "cable.connector",
                        title: "Plug In with a Data Cable",
                        detail: "Connect your phone directly to your Mac. Swipe down your phone’s notification shade, tap the USB notification, and pick “File Transfer” (MTP)."
                    )

                    stepRow(
                        number: "4",
                        symbol: "checkmark.shield.fill",
                        title: "Allow This Mac on Your Phone",
                        detail: "Keep your phone unlocked. When “Allow USB debugging?” pops up, tick “Always allow from this computer” and tap Allow. PortBridge will detect it automatically."
                    )

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Troubleshooting")
                            .font(.headline)
                        bullet("Use a USB cable that supports data transfer — some cheap cables only charge.")
                        bullet("If the prompt never appears, go to Developer options → “Revoke USB debugging authorisations”, then unplug and replug.")
                        bullet("On Xiaomi/Poco phones, you may also need to enable “Install via USB” or “USB debugging (Security settings)” if access is restricted.")
                        bullet("Newer Android versions block third-party access to Android/data and Android/obb for privacy.")
                    }
                    .font(.callout)
                    .foregroundColor(.secondary)
                }
                .padding(20)
            }

            Divider()

            HStack {
                Text("Built by Ankush")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Link("GitHub", destination: URL(string: "https://github.com/Trustmm5")!)
                    .font(.caption)
                Text("·").foregroundColor(.secondary)
                Link("LinkedIn", destination: URL(string: "https://www.linkedin.com/in/ankush-28b0a4360/")!)
                    .font(.caption)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 540, height: 520)
    }

    private func stepRow(number: String, symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 34, height: 34)
                Text(number)
                    .font(.callout)
                    .fontWeight(.bold)
                    .foregroundColor(.accentColor)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.callout)
                        .foregroundColor(.accentColor)
                    Text(title)
                        .font(.headline)
                }
                Text(detail)
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•")
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - ActionSheets.swift

struct NewFolderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String = "Untitled Folder"
    let onCreate: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Folder")
                .font(.headline)

            TextField("Folder name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: submit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func submit() {
        let trimmed = name
        guard !trimmed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        dismiss()
        onCreate(trimmed)
    }
}

struct RenameSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: RemoteItem
    @State private var name: String
    let onRename: (String) -> Void

    init(item: RemoteItem, onRename: @escaping (String) -> Void) {
        self.item = item
        self._name = State(initialValue: item.name)
        self.onRename = onRename
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename “\(item.name)”")
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)

            TextField("New name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Rename", action: submit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == item.name)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func submit() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name != item.name else { return }
        dismiss()
        onRename(name)
    }
}

struct AboutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showLicense = false

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.left.arrow.right.circle.fill")
                .font(.system(size: 52))
                .foregroundColor(.accentColor)

            VStack(spacing: 4) {
                Text("PortBridge")
                    .font(.title2)
                    .fontWeight(.semibold)
                Text("Version \(appVersion)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Text("Fast, native USB file transfer between macOS and Android over ADB.")
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            Divider()

            VStack(spacing: 6) {
                Text("Created by Ankush")
                    .font(.callout)
                    .fontWeight(.medium)
                HStack(spacing: 14) {
                    Link("GitHub · Trustmm5", destination: URL(string: "https://github.com/Trustmm5")!)
                    Link("LinkedIn", destination: URL(string: "https://www.linkedin.com/in/ankush-28b0a4360/")!)
                }
                .font(.caption)
            }

            Button(showLicense ? "Hide ADB Licence Notice" : "View Bundled ADB Licence Notice") {
                showLicense.toggle()
            }
            .buttonStyle(.link)
            .font(.caption)

            if showLicense {
                ScrollView {
                    Text(loadLicenseNotice())
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(height: 150)
                .background(Color(nsColor: .textBackgroundColor))
                .cornerRadius(6)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2)))
            }

            Button("Close") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(width: 420)
    }

    private func loadLicenseNotice() -> String {
        if let url = Bundle.main.url(forResource: "ADB-LICENSE", withExtension: "txt"),
           let content = try? String(contentsOf: url, encoding: .utf8) {
            return content
        }
        return """
        Android Debug Bridge (adb)
        Copyright (C) The Android Open Source Project
        Licensed under the Apache License, Version 2.0.
        See ADB-NOTICE.txt in PortBridge.app/Contents/Resources/ for the full upstream notice.
        """
    }
}

// MARK: - ContentView.swift

struct ContentView: View {
    @ObservedObject var viewModel: BrowserViewModel
    @State private var isDropTargeted = false

    var body: some View {
        NavigationSplitView {
            SidebarView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 205, ideal: 230, max: 290)
        } detail: {
            VStack(spacing: 0) {
                breadcrumbBar
                Divider()

                ZStack {
                    if !viewModel.adbAvailable {
                        statePlaceholder(
                            symbol: "exclamationmark.triangle.fill",
                            tint: .orange,
                            title: "ADB Not Found",
                            message: "PortBridge couldn’t locate its bundled adb tool. Reinstall PortBridge from the official GitHub release.",
                            primaryTitle: "Setup Help",
                            primaryAction: { viewModel.showHelpSheet = true }
                        )
                    } else if let device = viewModel.selectedDevice {
                        if device.isReady {
                            FileBrowserView(viewModel: viewModel)
                        } else if device.state == .unauthorized {
                            statePlaceholder(
                                symbol: "lock.iphone",
                                tint: .orange,
                                title: "Allow USB Debugging on \(device.displayName)",
                                message: "Unlock your phone and tap “Allow” on the USB debugging prompt. Check “Always allow from this computer” so you won’t be asked again.",
                                primaryTitle: "USB Debugging Help",
                                primaryAction: { viewModel.showHelpSheet = true }
                            )
                        } else {
                            statePlaceholder(
                                symbol: "exclamationmark.circle",
                                tint: .red,
                                title: "\(device.displayName) Is \(device.state.label)",
                                message: "Reconnect the USB cable, unlock your phone, and make sure File Transfer (MTP) mode is selected.",
                                primaryTitle: "Check Again",
                                primaryAction: {
                                    Task { await viewModel.pollDevices() }
                                }
                            )
                        }
                    } else {
                        statePlaceholder(
                            symbol: "cable.connector",
                            tint: .accentColor,
                            title: "Connect an Android Phone",
                            message: "Plug your Android phone into this Mac with a USB data cable and turn on USB debugging.",
                            primaryTitle: "How to Enable USB Debugging",
                            primaryAction: { viewModel.showHelpSheet = true }
                        )
                    }

                    if isDropTargeted && viewModel.selectedDevice?.isReady == true {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                            .background(Color.accentColor.opacity(0.08).cornerRadius(10))
                            .overlay(
                                VStack(spacing: 8) {
                                    Image(systemName: "arrow.up.doc.fill")
                                        .font(.system(size: 30))
                                        .foregroundColor(.accentColor)
                                    Text("Drop to copy to \(RemotePath.lastComponent(of: viewModel.currentPath))")
                                        .font(.headline)
                                        .foregroundColor(.primary)
                                }
                            )
                            .padding(10)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
                    guard viewModel.selectedDevice?.isReady == true else { return false }
                    return viewModel.handleFileDrop(providers: providers)
                }

                if let transfer = viewModel.activeTransfer {
                    Divider()
                    TransferBarView(
                        transfer: transfer,
                        onCancel: { viewModel.cancelActiveTransfer() },
                        onDismiss: { viewModel.dismissTransferBanner() }
                    )
                } else {
                    Divider()
                    statusFooter
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .navigationTitle(windowTitle)
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button {
                        viewModel.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .help("Back (⌘[)")
                    .disabled(!viewModel.canGoBack)

                    Button {
                        viewModel.goForward()
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .help("Forward (⌘])")
                    .disabled(!viewModel.canGoForward)
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        viewModel.showNewFolderSheet = true
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                    }
                    .help("New Folder (⇧⌘N)")
                    .disabled(viewModel.selectedDevice?.isReady != true)

                    Button {
                        viewModel.chooseAndUploadToPhone()
                    } label: {
                        Label("To Phone", systemImage: "arrow.up.doc")
                    }
                    .help("Copy Files or Folders from Mac to Phone (⌘U)")
                    .disabled(viewModel.selectedDevice?.isReady != true || viewModel.isBusyTransferring)

                    Button {
                        viewModel.chooseFolderAndDownload(viewModel.selectedItems)
                    } label: {
                        Label("To Mac", systemImage: "arrow.down.doc")
                    }
                    .help("Copy Selected Items to Mac (⌘D)")
                    .disabled(viewModel.selectedItems.isEmpty || viewModel.isBusyTransferring)

                    Button {
                        viewModel.refresh()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .help("Refresh (⌘R)")
                    .disabled(viewModel.selectedDevice?.isReady != true)

                    Button {
                        viewModel.showHelpSheet = true
                    } label: {
                        Label("Help", systemImage: "questionmark.circle")
                    }
                    .help("USB Debugging Setup Help (⌘?)")
                }
            }
            .searchable(text: $viewModel.searchQuery, placement: .toolbar, prompt: "Filter folder")
        }
        .sheet(isPresented: $viewModel.showHelpSheet) {
            HelpView()
        }
        .sheet(isPresented: $viewModel.showAboutSheet) {
            AboutSheet()
        }
        .sheet(isPresented: $viewModel.showNewFolderSheet) {
            NewFolderSheet { folderName in
                viewModel.createFolder(named: folderName)
            }
        }
        .sheet(item: $viewModel.itemToRename) { item in
            RenameSheet(item: item) { newName in
                viewModel.renameItem(item, to: newName)
            }
        }
        .alert(
            deleteAlertTitle,
            isPresented: $viewModel.showDeleteConfirmation
        ) {
            Button("Cancel", role: .cancel) {
                viewModel.pendingDeleteItems = []
            }
            Button("Delete", role: .destructive) {
                viewModel.confirmDelete()
            }
        } message: {
            Text(deleteAlertMessage)
        }
        .alert("Something Went Wrong", isPresented: $viewModel.showErrorAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "An unknown error occurred.")
        }
    }

    private var windowTitle: String {
        if let device = viewModel.selectedDevice {
            return device.displayName
        }
        return "PortBridge"
    }

    private var deleteAlertTitle: String {
        let count = viewModel.pendingDeleteItems.count
        if count == 1, let first = viewModel.pendingDeleteItems.first {
            return "Delete “\(first.name)”?"
        }
        return "Delete \(count) items?"
    }

    private var deleteAlertMessage: String {
        if viewModel.pendingDeleteItems.contains(where: { $0.isDirectory }) {
            return "This permanently removes the selected items and everything inside any deleted folders from your phone. This cannot be undone."
        }
        return "This permanently removes the selected items from your phone. This cannot be undone."
    }

    private var breadcrumbBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(viewModel.breadcrumbs.enumerated()), id: \.element.path) { index, crumb in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundColor(.secondary.opacity(0.6))
                        }
                        Button {
                            viewModel.navigate(to: crumb.path)
                        } label: {
                            Text(crumb.title)
                                .font(.callout)
                                .fontWeight(index == viewModel.breadcrumbs.count - 1 ? .semibold : .regular)
                                .foregroundColor(
                                    index == viewModel.breadcrumbs.count - 1 ? .primary : .secondary
                                )
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.selectedDevice?.isReady != true)
                    }
                }
            }

            Spacer()

            Toggle(isOn: $viewModel.showHiddenFiles) {
                Text("Hidden")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help("Show hidden files and folders starting with a dot")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    private var statusFooter: some View {
        HStack(spacing: 12) {
            let total = viewModel.filteredAndSortedItems.count
            let selected = viewModel.selectedIDs.count
            Text(selected > 0 ? "\(selected) of \(total) selected" : "\(total) \(total == 1 ? "item" : "items")")
                .font(.caption)
                .foregroundColor(.secondary)

            Spacer()

            if viewModel.selectedDevice?.isReady == true {
                Text("Drag files in or out, or use the toolbar buttons")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    private func statePlaceholder(
        symbol: String,
        tint: Color,
        title: String,
        message: String,
        primaryTitle: String,
        primaryAction: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 46, weight: .light))
                .foregroundColor(tint)

            VStack(spacing: 6) {
                Text(title)
                    .font(.title3)
                    .fontWeight(.semibold)
                Text(message)
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            Button(primaryTitle, action: primaryAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - PortBridgeApp.swift

@main
struct PortBridgeApp: App {
    @StateObject private var viewModel = BrowserViewModel()

    var body: some Scene {
        WindowGroup("PortBridge") {
            ContentView(viewModel: viewModel)
                .frame(minWidth: 780, minHeight: 480)
                .onAppear {
                    viewModel.startMonitoring()
                }
                .onDisappear {
                    viewModel.stopMonitoring()
                }
        }
        .defaultSize(width: 1020, height: 640)
        .windowStyle(.automatic)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About PortBridge") {
                    viewModel.showAboutSheet = true
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("New Folder…") {
                    viewModel.showNewFolderSheet = true
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(viewModel.selectedDevice?.isReady != true)
            }
            CommandMenu("Transfer") {
                Button("Copy from Mac to Phone…") {
                    viewModel.chooseAndUploadToPhone()
                }
                .keyboardShortcut("u", modifiers: [.command])
                .disabled(viewModel.selectedDevice?.isReady != true || viewModel.isBusyTransferring)

                Button("Copy Selected to Mac…") {
                    viewModel.chooseFolderAndDownload(viewModel.selectedItems)
                }
                .keyboardShortcut("d", modifiers: [.command])
                .disabled(viewModel.selectedItems.isEmpty || viewModel.isBusyTransferring)

                Divider()

                Button("Cancel Transfer") {
                    viewModel.cancelActiveTransfer()
                }
                .keyboardShortcut(".", modifiers: [.command])
                .disabled(!viewModel.isBusyTransferring)
            }
            CommandMenu("Go") {
                Button("Back") {
                    viewModel.goBack()
                }
                .keyboardShortcut("[", modifiers: [.command])
                .disabled(!viewModel.canGoBack)

                Button("Forward") {
                    viewModel.goForward()
                }
                .keyboardShortcut("]", modifiers: [.command])
                .disabled(!viewModel.canGoForward)

                Button("Enclosing Folder") {
                    viewModel.goUp()
                }
                .keyboardShortcut(.upArrow, modifiers: [.command])
                .disabled(!viewModel.canGoUp)

                Divider()

                Button("Refresh") {
                    viewModel.refresh()
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(viewModel.selectedDevice?.isReady != true)
            }
            CommandGroup(replacing: .help) {
                Button("USB Debugging Help…") {
                    viewModel.showHelpSheet = true
                }
                .keyboardShortcut("?", modifiers: [.command])

                Divider()

                Button("PortBridge on GitHub") {
                    if let url = URL(string: "https://github.com/Trustmm5") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }
}
