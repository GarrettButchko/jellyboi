//
//  AppLogRecorder.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 11/4/26.
//

import Foundation
import SwiftData
import LoggingKit
import Darwin

public enum SystemMetrics: Sendable {
    public static var residentMemoryMB: Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return 0.0 }
        return Double(info.resident_size) / (1024.0 * 1024.0)
    }
}

/// A single persisted diagnostic log line.
///
/// `LogLevel` is an enum from LoggingKit, so it is stored as its raw value and
/// exposed through the computed `level` property.
@Model
final class LogEntry {
    var timestamp: Date
    var levelRawValue: String
    var message: String

    init(timestamp: Date = .now, level: LogLevel, message: String) {
        self.timestamp = timestamp
        self.levelRawValue = level.rawValue
        self.message = message
    }

    var level: LogLevel {
        LogLevel(rawValue: levelRawValue) ?? .info
    }
}

/// Owns the SwiftData store that backs the Diagnostics & Logs screen.
///
/// `SwiftData` is the single source of truth: SwiftUI observes the store with
/// `@Query`, so this type only has to write, prune, and export entries.
@MainActor
public final class AppLogRecorder {
    public static let shared = AppLogRecorder()

    public let modelContainer: ModelContainer

    private let maxEntries = 1000
    private let pruneBatchSize = 50
    private var insertsSincePrune = 0

    private init() {
        // A new store name avoids a schema mismatch with the earlier
        // `PersistedLogRecord` store, whose files are simply left unreferenced.
        let configuration = ModelConfiguration("DiagnosticsLogsV2")
        if let container = try? ModelContainer(for: LogEntry.self, configurations: configuration) {
            modelContainer = container
        } else {
            let fallback = ModelConfiguration(isStoredInMemoryOnly: true)
            do {
                modelContainer = try ModelContainer(for: LogEntry.self, configurations: fallback)
            } catch {
                fatalError("Unable to create the diagnostics log container: \(error)")
            }
        }
        modelContainer.mainContext.autosaveEnabled = true
    }

    public func start() {
        // AppLogger can log from any thread; SwiftData writes stay on the main actor.
        AppLogger.logHandler = { level, message in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    AppLogRecorder.shared.append(level: level, message: message)
                }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        AppLogRecorder.shared.append(level: level, message: message)
                    }
                }
            }
        }
    }

    public func append(level: LogLevel, message: String) {
        let context = modelContainer.mainContext
        context.insert(LogEntry(level: level, message: message))

        // Prune in batches instead of counting on every single log line.
        insertsSincePrune += 1
        guard insertsSincePrune >= pruneBatchSize else { return }
        insertsSincePrune = 0
        prune(context: context)
    }

    public func clear() {
        let context = modelContainer.mainContext
        try? context.delete(model: LogEntry.self)
        try? context.save()
        insertsSincePrune = 0
    }

    public func exportLogText() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"

        return fetchEntries().map { entry in
            "[\(formatter.string(from: entry.timestamp))] [\(entry.level.rawValue)] \(entry.message)"
        }.joined(separator: "\n")
    }

    public func exportLogFileURL() -> URL? {
        let text = exportLogText()
        let tempDir = FileManager.default.temporaryDirectory
        let fileName = "JellyBoi-Diagnostics-\(Int(Date().timeIntervalSince1970)).log"
        let fileURL = tempDir.appendingPathComponent(fileName)

        do {
            try text.write(to: fileURL, atomically: true, encoding: .utf8)
            return fileURL
        } catch {
            return nil
        }
    }

    // MARK: - Private

    private func fetchEntries() -> [LogEntry] {
        let descriptor = FetchDescriptor<LogEntry>(sortBy: [SortDescriptor(\.timestamp, order: .forward)])
        return (try? modelContainer.mainContext.fetch(descriptor)) ?? []
    }

    /// Keeps the store at `maxEntries` by deleting the oldest overflow.
    private func prune(context: ModelContext) {
        var descriptor = FetchDescriptor<LogEntry>(sortBy: [SortDescriptor(\.timestamp, order: .forward)])
        guard let total = try? context.fetchCount(descriptor), total > maxEntries else { return }

        descriptor.fetchLimit = total - maxEntries
        guard let expired = try? context.fetch(descriptor) else { return }
        for entry in expired {
            context.delete(entry)
        }
        try? context.save()
    }
}
