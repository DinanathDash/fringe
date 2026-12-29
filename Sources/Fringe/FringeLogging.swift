//
//  FringeLogging.swift
//  Fringe
//

import AppKit
import Foundation
import os
import UniformTypeIdentifiers
@_weakLinked import DroppyKit

public final class FringeRotatingFileLogSink: @unchecked Sendable {
    public static let shared = FringeRotatingFileLogSink()

    public static var defaultLogDirectory: URL {
        let libraryLogs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        return libraryLogs.appendingPathComponent("Logs/Fringe")
    }

    private let logDirectory: URL
    private let fileName: String = "fringe.log"
    private let maxFileSize: UInt64 = 5 * 1024 * 1024 // 5 MB
    private let maxBackups: Int = 3
    private let maxLogAgeDays: TimeInterval = 7 // Auto-purge logs older than 7 days

    private let queue = DispatchQueue(
        label: "app.getdroppy.droplet.fringe.log",
        qos: .utility
    )
    private var fileHandle: FileHandle?
    private var currentFileSize: UInt64 = 0

    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    public init(logDirectory: URL? = nil) {
        self.logDirectory = logDirectory ?? Self.defaultLogDirectory
        queue.async { [weak self] in
            self?.prepareLogFile()
            self?.purgeOlderLogs()
        }
    }

    public static func setup() {
        _ = shared
    }

    private func prepareLogFile() {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: logDirectory.path) {
            try? fileManager.createDirectory(at: logDirectory, withIntermediateDirectories: true)
        }
        let url = currentFileURL
        if !fileManager.fileExists(atPath: url.path) {
            fileManager.createFile(atPath: url.path, contents: nil)
        }
        fileHandle = try? FileHandle(forWritingTo: url)
        if let handle = fileHandle {
            currentFileSize = (try? handle.seekToEnd()) ?? 0
        }
    }

    /// Auto-purge log files older than `maxLogAgeDays` or beyond `maxBackups`
    public func purgeOlderLogs() {
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(
            at: logDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let cutoffDate = Date().addingTimeInterval(-(maxLogAgeDays * 86400))

        for file in files {
            let name = file.lastPathComponent
            guard name.hasPrefix("fringe") && name.hasSuffix(".log") else { continue }
            // Do not delete current active log file here
            if name == fileName { continue }

            if let resourceValues = try? file.resourceValues(forKeys: [.contentModificationDateKey]),
               let modDate = resourceValues.contentModificationDate,
               modDate < cutoffDate {
                try? fileManager.removeItem(at: file)
            }
        }
    }

    public func record(date: Date = Date(), level: String, message: String) {
        queue.async { [weak self] in
            guard let self else { return }
            let formattedDate = self.dateFormatter.string(from: date)
            let line = "\(formattedDate) [\(level)] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }
            self.write(data)
        }
    }

    public func flush() {
        queue.sync {
            try? fileHandle?.synchronize()
        }
    }

    public func flushAsync() async {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                try? self?.fileHandle?.synchronize()
                continuation.resume()
            }
        }
    }

    public func close() {
        queue.async { [weak self] in
            guard let self else { return }
            try? self.fileHandle?.synchronize()
            try? self.fileHandle?.close()
            self.fileHandle = nil
            self.currentFileSize = 0
        }
    }

    /// Copies current log files into `stagingDirectory` while serialized against writes and rotation.
    fileprivate func snapshotLogs(into stagingDirectory: URL) async throws -> Int {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: 0)
                    return
                }
                do {
                    try? self.fileHandle?.synchronize()
                    let count = try FringeLogExporter.copyLogFiles(from: self.logDirectory, to: stagingDirectory, initializeIfMissing: true)
                    continuation.resume(returning: count)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private var currentFileURL: URL {
        logDirectory.appendingPathComponent(fileName)
    }

    private func backupFileURL(index: Int) -> URL {
        logDirectory.appendingPathComponent("fringe.\(index).log")
    }

    private func write(_ data: Data) {
        if fileHandle == nil {
            prepareLogFile()
        }
        guard let fileHandle else { return }
        if currentFileSize + UInt64(data.count) > maxFileSize {
            rotate()
        }
        try? fileHandle.write(contentsOf: data)
        currentFileSize += UInt64(data.count)
    }

    private func rotate() {
        try? fileHandle?.synchronize()
        try? fileHandle?.close()
        fileHandle = nil

        let fileManager = FileManager.default
        let oldestBackup = backupFileURL(index: maxBackups)
        if fileManager.fileExists(atPath: oldestBackup.path) {
            try? fileManager.removeItem(at: oldestBackup)
        }

        for i in stride(from: maxBackups - 1, through: 1, by: -1) {
            let source = backupFileURL(index: i)
            let dest = backupFileURL(index: i + 1)
            if fileManager.fileExists(atPath: source.path) {
                try? fileManager.moveItem(at: source, to: dest)
            }
        }

        let firstBackup = backupFileURL(index: 1)
        if fileManager.fileExists(atPath: currentFileURL.path) {
            try? fileManager.moveItem(at: currentFileURL, to: firstBackup)
        }

        purgeOlderLogs()
        prepareLogFile()
    }
}

public enum FringeLog {
    private static let logger = Logger(subsystem: "app.getdroppy.droplet.fringe", category: "Engine")

    public static func debug(_ message: String) {
        logger.debug("\(message, privacy: .public)")
        FringeRotatingFileLogSink.shared.record(level: "DEBUG", message: message)
    }

    public static func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
        FringeRotatingFileLogSink.shared.record(level: "INFO", message: message)
    }

    public static func notice(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        FringeRotatingFileLogSink.shared.record(level: "NOTICE", message: message)
    }

    public static func warning(_ message: String) {
        logger.warning("\(message, privacy: .public)")
        FringeRotatingFileLogSink.shared.record(level: "WARNING", message: message)
    }

    public static func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
        FringeRotatingFileLogSink.shared.record(level: "ERROR", message: message)
    }
}

@MainActor
public enum FringeLogExporter {
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    nonisolated fileprivate static func copyLogFiles(
        from sourceDirectory: URL,
        to stagingDirectory: URL,
        initializeIfMissing: Bool
    ) throws -> Int {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: sourceDirectory.path) {
            try fileManager.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        }

        let mainLogURL = sourceDirectory.appendingPathComponent("fringe.log")
        if initializeIfMissing && !fileManager.fileExists(atPath: mainLogURL.path) {
            fileManager.createFile(atPath: mainLogURL.path, contents: "Fringe log session initialized\n".data(using: .utf8))
        }

        let contents = try fileManager.contentsOfDirectory(
            at: sourceDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )

        let logFiles = contents.filter { url in
            let name = url.lastPathComponent
            return name.hasPrefix("fringe") && name.hasSuffix(".log")
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }

        guard !logFiles.isEmpty else { return 0 }

        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        for fileURL in logFiles {
            try fileManager.copyItem(at: fileURL, to: stagingDirectory.appendingPathComponent(fileURL.lastPathComponent))
        }
        return logFiles.count
    }

    /// Stages in the destination's replacement directory before swapping so a
    /// failed copy never deletes an existing archive at `destinationURL`.
    nonisolated public static func copyArchiveAtomically(from sourceURL: URL, to destinationURL: URL) throws {
        try Task.checkCancellation()
        let fileManager = FileManager.default
        let stagingDir = try fileManager.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: destinationURL,
            create: true
        )
        defer { try? fileManager.removeItem(at: stagingDir) }

        let stagedURL = stagingDir.appendingPathComponent(destinationURL.lastPathComponent)
        try fileManager.copyItem(at: sourceURL, to: stagedURL)
        try Task.checkCancellation()

        if fileManager.fileExists(atPath: destinationURL.path) {
            _ = try fileManager.replaceItemAt(destinationURL, withItemAt: stagedURL)
        } else {
            do {
                try fileManager.moveItem(at: stagedURL, to: destinationURL)
            } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
                try Task.checkCancellation()
                _ = try fileManager.replaceItemAt(destinationURL, withItemAt: stagedURL)
            }
        }
    }

    nonisolated static func removeExportArtifact(at archiveURL: URL) {
        let fileManager = FileManager.default
        let exportDirectory = archiveURL.deletingLastPathComponent()
        if exportDirectory.lastPathComponent.hasPrefix("Fringe-Logs-Export-") {
            try? fileManager.removeItem(at: exportDirectory)
        } else {
            try? fileManager.removeItem(at: archiveURL)
        }
    }

    nonisolated static func removeExportArtifactOffMain(at archiveURL: URL) {
        Task.detached(priority: .utility) {
            removeExportArtifact(at: archiveURL)
        }
    }

    public static func exportLogs(
        from directory: URL = FringeRotatingFileLogSink.defaultLogDirectory,
        date: Date = Date()
    ) async throws -> URL {
        let dateString = dateFormatter.string(from: date)
        let isDefaultDirectory = directory == FringeRotatingFileLogSink.defaultLogDirectory
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let exportID = UUID().uuidString
        let stagingDirectory = tempRoot.appendingPathComponent("Fringe-Logs-Staging-\(exportID)", isDirectory: true)
        let exportDirectory = tempRoot.appendingPathComponent("Fringe-Logs-Export-\(exportID)", isDirectory: true)
        let archiveURL = exportDirectory.appendingPathComponent("Fringe-Logs-\(dateString).zip")

        let coordinator = NSFileCoordinator()
        let exportTask = Task.detached(priority: .utility) {
            do {
                let copiedCount: Int
                if isDefaultDirectory {
                    copiedCount = try await FringeRotatingFileLogSink.shared.snapshotLogs(into: stagingDirectory)
                } else {
                    copiedCount = try copyLogFiles(from: directory, to: stagingDirectory, initializeIfMissing: true)
                }

                try Task.checkCancellation()

                guard copiedCount > 0 else {
                    throw NSError(domain: "FringeLogExporter", code: 1, userInfo: [NSLocalizedDescriptionKey: "No log files found to export."])
                }

                let fileManager = FileManager.default
                try fileManager.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

                defer { try? fileManager.removeItem(at: stagingDirectory) }
                var coordinationError: NSError?
                var copyError: Error?
                // Foundation zips the frozen staging folder off the main thread so
                // compression never blocks Droppy or races with active log rotation.
                coordinator.coordinate(readingItemAt: stagingDirectory, options: .forUploading, error: &coordinationError) { zipURL in
                    do {
                        try Task.checkCancellation()
                        try copyArchiveAtomically(from: zipURL, to: archiveURL)
                    } catch {
                        copyError = error
                    }
                }
                if let error = coordinationError ?? copyError { throw error }

                try Task.checkCancellation()

                guard fileManager.fileExists(atPath: archiveURL.path) else {
                    throw NSError(domain: "FringeLogExporter", code: 2, userInfo: [NSLocalizedDescriptionKey: "The log archive was not created."])
                }
                return archiveURL
            } catch {
                let fileManager = FileManager.default
                try? fileManager.removeItem(at: stagingDirectory)
                try? fileManager.removeItem(at: exportDirectory)
                throw error
            }
        }

        return try await withTaskCancellationHandler {
            try await exportTask.value
        } onCancel: {
            exportTask.cancel()
            coordinator.cancel()
        }
    }

    public static func showLogsInFinder(directory: URL = FringeRotatingFileLogSink.defaultLogDirectory) {
        let isDefault = directory == FringeRotatingFileLogSink.defaultLogDirectory
        Task.detached(priority: .userInitiated) {
            if isDefault {
                await FringeRotatingFileLogSink.shared.flushAsync()
            }
            let fileManager = FileManager.default
            if !fileManager.fileExists(atPath: directory.path) {
                try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                if isDefault {
                    FringeLog.info("Created logs directory")
                    await FringeRotatingFileLogSink.shared.flushAsync()
                }
            }
            let currentLog = directory.appendingPathComponent("fringe.log")
            if !fileManager.fileExists(atPath: currentLog.path) {
                fileManager.createFile(atPath: currentLog.path, contents: nil)
            }
            let targetExists = fileManager.fileExists(atPath: currentLog.path)
            await MainActor.run {
                if targetExists {
                    NSWorkspace.shared.activateFileViewerSelecting([currentLog])
                } else {
                    NSWorkspace.shared.open(directory)
                }
            }
        }
    }
}

extension DropletKeyboardShortcut {
    /// The shortcut as Droppy's Shortcuts page writes it, for the settings row.
    var displayString: String {
        var result = ""
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }

        result += Self.keyName(for: keyCode)
        return result
    }

    private static func keyName(for keyCode: UInt16) -> String {
        switch keyCode {
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "O"
        case 32: return "U"
        case 33: return "["
        case 34: return "I"
        case 35: return "P"
        case 36: return "↩"
        case 37: return "L"
        case 38: return "J"
        case 39: return "'"
        case 40: return "K"
        case 41: return ";"
        case 42: return "\\"
        case 43: return ","
        case 44: return "/"
        case 45: return "N"
        case 46: return "M"
        case 47: return "."
        case 48: return "⇥"
        case 49: return "Space"
        case 50: return "`"
        case 51: return "⌫"
        case 53: return "⎋"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default: return "Key \(keyCode)"
        }
    }
}
