import Darwin
import Foundation
import Testing
@testable import Bingee

/// Opt-in process-level simulator benchmark. Run with TEST_RUNNER_BINGEE_V4_LIMIT_BENCH=1.
struct BackupListsLimitBenchmark {
    private static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    private static func makeLimitFile(_ url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        func write(_ value: String) throws { try file.write(contentsOf: Data(value.utf8)) }
        let instant = "2026-12-24T10:00:00.123456789Z"
        try write("{\"formatId\":\"bingee-backup\",\"schemaVersion\":4,\"exportedAt\":\"\(instant)\",\"movies\":[],\"series\":[")
        for index in 0..<50_000 {
            var line = index == 0 ? "" : ","
            line += "{\"tmdbId\":\(100_000 + index),\"title\":\"" + String(repeating: "A", count: 40)
            line += "\",\"tmdbAliases\":[\(200_000 + index)],\"releaseDate\":\"2024-02-29\",\"addedAt\":\"\(instant)\",\"watchedEpisodes\":["
            for episode in 1...20 {
                if episode > 1 { line += "," }
                line += "{\"tmdbId\":\(1_000_000 + index * 20 + episode - 1),\"season\":1,\"episode\":\(episode),\"watchedAt\":\"\(instant)\"}"
            }
            line += "]}"
            try write(line)
        }
        try write("],\"lists\":[")
        for index in 0..<1000 {
            let suffix = String(format: "%012x", index)
            var line = index == 0 ? "" : ","
            line += "{\"id\":\"00000000-0000-4000-8000-\(suffix)\",\"name\":\"" + String(repeating: "B", count: 20) + "\",\"items\":["
            if index < 2 {
                for title in 0..<50_000 {
                    if title > 0 { line += "," }
                    line += "{\"type\":\"SERIES\",\"tmdbId\":\(100_000 + title)}"
                }
            }
            line += "]}"
            try write(line)
        }
        try write("]}")
        try file.synchronize()
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BINGEE_V4_LIMIT_BENCH"] == "1"))
    func limitProfile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("input.json")
        try Self.makeLimitFile(input)
        let size = try #require(input.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        #expect(size <= BackupV4Limits.maxBackupBytes)
        let baseline = Self.footprint()
        let sampler = Task.detached {
            var peak = Self.footprint()
            while !Task.isCancelled {
                peak = max(peak, Self.footprint())
                try? await Task.sleep(for: .milliseconds(50))
            }
            return max(peak, Self.footprint())
        }
        let start = ContinuousClock.now
        let db = try AppDatabase.makeDatabase(at: directory.appendingPathComponent("benchmark.sqlite"))
        defer { try? db.close() }
        let service = BackupRestoreService(database: db)
        let plan = try await service.prepareImport(from: input)
        let prepared = ContinuousClock.now
        #expect(plan.preview.incoming?.titles == 50_000)
        #expect(plan.preview.incoming?.episodes == 1_000_000)
        #expect(plan.preview.incoming?.items == 100_000)
        let outcome = try await service.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        #expect(outcome.didCommitDatabaseChanges)
        let committed = ContinuousClock.now
        let output = directory.appendingPathComponent("output.json")
        let exported = try await BackupExportService(database: db, clock: { plan.preview.exportedAt }).exportV4(to: output)
        let end = ContinuousClock.now
        sampler.cancel()
        let peak = await sampler.value
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        print("V4LIMIT bytes=\(size) exported=\(exported.byteCount) baselineFootprint=\(baseline) sampledPeakFootprint=\(peak) processPeakRSS=\(usage.ru_maxrss) prepare=\(start.duration(to: prepared)) restore=\(prepared.duration(to: committed)) export=\(committed.duration(to: end))")
    }
}
