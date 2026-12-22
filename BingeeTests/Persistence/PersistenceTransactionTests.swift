import Dispatch
import Foundation
import GRDB
import Testing
@testable import Bingee

struct PersistenceTransactionTests {
    @Test(.timeLimit(.minutes(1))) func poolReadsKeepOneSnapshotAcrossWriterCommit() async throws {
        try await withDatabaseLocation { url in
            let database = try AppDatabase.makeDatabase(at: url)
            defer { try? database.close() }
            #expect(try await database.isForeignKeysEnabled())
            #expect(try await database.enforcesForeignKeyConstraints())
            let gate = TransactionGate()
            let reader = Task {
                try await database.read { db in
                    let before = try Self.view(db)
                    try gate.hold()
                    return (before, try Self.view(db))
                }
            }
            await gate.wait()
            defer { gate.release() }
            try await database.write { db in
                _ = try PortableStore.insertMedia(db, metadata: testMetadata([testMediaRef(.movie, 1)]))
                try PortableStore.setPreferences(db, testPreferences)
            }
            gate.release()
            let pair = try await reader.value
            #expect(pair.0 == pair.1)
            #expect(pair.0 == .init(media: 0, language: .english))
            #expect(try await database.read(Self.view) == .init(media: 1, language: .italian))
        }
    }

    @Test(.timeLimit(.minutes(1))) func observationSeesOnlyCommittedSnapshotsAfterRollback() async throws {
        try await withDatabaseLocation { url in
            let database = try AppDatabase.makeDatabase(at: url)
            defer { try? database.close() }
            var observation: AsyncValueObservation<ObservedView>.Iterator? = database.observe(Self.view).makeAsyncIterator()
            defer { observation = nil }
            #expect(try await observation?.next() == .init(media: 0, language: .english))

            let before = try await database.read(Self.snapshot)
            let retention = try #require(PortableStore.ImportRetention(sourceVersion: .v2, reasons: [.metadataOnly]))
            let gate = TransactionGate()
            let failedWriter = Task {
                try await database.write { db in
                    _ = try PortableStore.insertMedia(
                        db,
                        metadata: testMetadata([testMediaRef(.movie, 1)]),
                        retention: retention
                    )
                    try PortableStore.setPreferences(db, testPreferences)
                    try gate.hold()
                    throw Injection.failure
                }
            }
            await gate.wait()
            defer { gate.release() }
            #expect(try await database.read(Self.view) == .init(media: 0, language: .english))
            gate.release()
            await #expect(throws: Injection.failure) { try await failedWriter.value }
            #expect(try await database.read(Self.snapshot) == before)

            // Commit a distinct state (2 titles, .english) so observer cannot confuse it with rolled-back (1, .italian).
            try await database.write { db in
                _ = try PortableStore.insertMedia(db, metadata: testMetadata([testMediaRef(.movie, 2)]))
                _ = try PortableStore.insertMedia(db, metadata: testMetadata([testMediaRef(.movie, 3)]))
            }
            #expect(try await observation?.next() == .init(media: 2, language: .english))
            observation = nil
        }
    }

    @Test(.timeLimit(.minutes(1))) func failedAndSuccessfulReplacementInvalidateDelayedAndQueuedWrites() async throws {
        try await withDatabaseLocation { url in
            let database = try AppDatabase.makeDatabase(at: url)
            defer { try? database.close() }
            try await database.write(Self.seedReplacement)
            let before = try await database.read(Self.snapshot)
            let original = try await database.captureFence(checkLanguage: true, checkRevision: true)
            var observation: AsyncValueObservation<ObservedView>.Iterator? = database.observe(Self.view).makeAsyncIterator()
            defer { observation = nil }
            #expect(try await observation?.next() == .init(media: 1, language: .english))

            let retention = try #require(PortableStore.ImportRetention(sourceVersion: .v3, reasons: [.metadataOnly]))
            let gate = TransactionGate()
            let failedRestore = Task {
                try await database.replace(expecting: original) { db in
                    try PortableStore.clearPortableAndTechnicalTables(db)
                    _ = try PortableStore.insertMedia(
                        db,
                        metadata: testMetadata([testMediaRef(.movie, 98)]),
                        retention: retention
                    )
                    try PortableStore.setPreferences(db, testPreferences)
                    try gate.hold()
                    // Fail late after delete, preference update, and partial graph rebuild.
                    try db.execute(sql: "INSERT INTO ratings VALUES (999,1,0,0,0,0)")
                }
            }
            await gate.wait()
            defer { gate.release() }
            #expect(await database.isRestoreActive())
            #expect(try await database.read(Self.snapshot) == before)
            await #expect(throws: PersistenceError.restoreActive) { _ = try await database.captureFence() }
            await #expect(throws: PersistenceError.restoreActive) { try await database.replace { _ in } }

            // Deterministically prove the stale writer is enqueued on GRDB's writer queue before releasing the barrier.
            let failedReplaceEnqueue = AsyncStream<Void>.makeStream()
            let queuedDuringFailedReplace = Task {
                try await database.write(
                    expecting: original,
                    onEnqueued: {
                        failedReplaceEnqueue.continuation.yield(())
                        failedReplaceEnqueue.continuation.finish()
                    }
                ) { _ in throw Injection.unexpectedWrite }
            }
            var failedEnqueueIt = failedReplaceEnqueue.stream.makeAsyncIterator()
            _ = await failedEnqueueIt.next()
            gate.release()
            await #expect(throws: DatabaseError.self) { try await failedRestore.value }
            await #expect(throws: PersistenceError.staleGeneration) { try await queuedDuringFailedReplace.value }
            #expect(await !database.isRestoreActive())
            #expect(try await database.read(Self.snapshot) == before)
            let afterFailure = try await database.captureFence(checkRevision: true)
            #expect(afterFailure.generation == original.generation + 2)
            #expect(afterFailure.revision == original.revision)

            let suite = "Bingee-M12-\(UUID().uuidString)"
            try await MainActor.run {
                let defaults = try #require(UserDefaults(suiteName: suite))
                AppSettingsStore(defaults: defaults).hasCompletedOnboarding = true
            }
            defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

            for attempt in 1...2 {
                let fence = try await database.captureFence()
                let commitGate = TransactionGate()
                let replacing = Task {
                    try await database.replace(expecting: fence) { db in
                        try PortableStore.clearPortableAndTechnicalTables(db)
                        _ = try PortableStore.insertMedia(db, metadata: testMetadata([testMediaRef(.movie, 99)]))
                        _ = try PortableStore.insertMedia(db, metadata: testMetadata([testMediaRef(.movie, 100)]))
                        try PortableStore.setPreferences(db, testPreferences)
                        try commitGate.hold()
                    }
                }
                await commitGate.wait()
                defer { commitGate.release() }
                let commitEnqueue = AsyncStream<Void>.makeStream()
                let queuedDuringCommit = Task {
                    try await database.write(
                        expecting: fence,
                        onEnqueued: {
                            commitEnqueue.continuation.yield(())
                            commitEnqueue.continuation.finish()
                        }
                    ) { _ in throw Injection.unexpectedWrite }
                }
                var commitEnqueueIt = commitEnqueue.stream.makeAsyncIterator()
                _ = await commitEnqueueIt.next()
                commitGate.release()
                try await replacing.value
                await #expect(throws: PersistenceError.staleGeneration) { try await queuedDuringCommit.value }

                let newState = try await database.captureFence(checkRevision: true)
                #expect(newState.generation == afterFailure.generation + Int64(attempt) * 2)
                try await database.read { db in
                    let observed = try Self.view(db)
                    let retained = try PortableStore.retainedMedia(db)
                    let counts = try PortableStore.recordCounts(db)
                    let events = try PortableStore.releaseEvents(db)
                    let cacheRows = try Int.fetchOne(db, sql: "SELECT count(*) FROM season_cache_state")
                    let shellRows = try Int.fetchOne(db, sql: "SELECT count(*) FROM foundation_media_items")
                    let fkIssues = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
                    #expect(observed == .init(media: 2, language: .italian))
                    #expect(retained.isEmpty)
                    #expect(counts.episodes == 0)
                    #expect(events.isEmpty)
                    #expect(cacheRows == 0)
                    #expect(shellRows == 0)
                    #expect(fkIssues.isEmpty)
                }
            }
            // Observer sees committed post-replace state and never saw the rolled-back (1, .italian) attempt.
            #expect(try await observation?.next() == .init(media: 2, language: .italian))
            observation = nil

            let onboarding = try await MainActor.run {
                let defaults = try #require(UserDefaults(suiteName: suite))
                return AppSettingsStore(defaults: defaults).hasCompletedOnboarding
            }
            #expect(onboarding)
            try database.close()
            let reopened = try AppDatabase.makeDatabase(at: url)
            defer { try? reopened.close() }
            #expect(try await reopened.captureFence().generation == original.generation + 6)
        }
    }

    @Test(.timeLimit(.minutes(1))) func languageAndRevisionAreComparedInsideTheMutation() async throws {
        try await withDatabaseLocation { url in
            let database = try AppDatabase.makeDatabase(at: url)
            defer { try? database.close() }
            let language = try await database.captureFence(checkLanguage: true)
            let revision = try await database.captureFence(checkRevision: true)

            // Hold the writer before committing preference/revision changes so readers still see the old state
            // while both stale writers are proven enqueued on GRDB's serial writer queue behind prefWriter.
            let gate = TransactionGate()
            let prefWriter = Task {
                try await database.write { db in
                    try gate.hold()
                    try PortableStore.setPreferences(db, testPreferences)
                }
            }
            await gate.wait()
            defer { gate.release() }
            #expect(try await database.read(PortableStore.preferences).language == .english)

            let enqueued = AsyncStream<Void>.makeStream()
            let staleLanguageWriter = Task {
                try await database.write(
                    expecting: language,
                    onEnqueued: { enqueued.continuation.yield(()) }
                ) { _ in throw Injection.unexpectedWrite }
            }
            let staleRevisionWriter = Task {
                try await database.write(
                    expecting: revision,
                    onEnqueued: { enqueued.continuation.yield(()) }
                ) { _ in throw Injection.unexpectedWrite }
            }
            var enqueuedIterator = enqueued.stream.makeAsyncIterator()
            _ = await enqueuedIterator.next()
            _ = await enqueuedIterator.next()
            enqueued.continuation.finish()
            gate.release()

            try await prefWriter.value
            await #expect(throws: PersistenceError.staleLanguage) { try await staleLanguageWriter.value }
            await #expect(throws: PersistenceError.staleRevision) { try await staleRevisionWriter.value }
            await #expect(throws: PersistenceError.staleRevision) {
                try await database.replace(expecting: revision) { _ in throw Injection.unexpectedWrite }
            }
            #expect(try await database.read(PortableStore.preferences) == testPreferences)
            #expect(try await database.captureFence().generation == 2)
        }
    }

    @Test func reopenRecoversAnInterruptedAdmissionWithoutTouchingFacts() async throws {
        try await withDatabaseLocation { url in
            do {
                let database = try AppDatabase.makeDatabase(at: url)
                defer { try? database.close() }
                try await database.write(Self.seedReplacement)
            }
            do {
                let previousProcess = try DatabasePool(path: url.path)
                defer { try? previousProcess.close() }
                try await previousProcess.write { db in
                    try db.execute(sql: "UPDATE restore_state SET generation=1")
                }
            }
            let reopened = try AppDatabase.makeDatabase(at: url)
            defer { try? reopened.close() }
            #expect(try await reopened.captureFence().generation == 2)
            #expect(try await reopened.read(Self.view) == .init(media: 1, language: .english))
            #expect(try await reopened.read(PortableStore.retainedMedia).count == 2)
        }
    }

    private struct ObservedView: Equatable, Sendable {
        let media: Int
        let language: PortablePreferences.Language
    }

    private static func view(_ db: Database) throws -> ObservedView {
        let media = try Int.fetchOne(db, sql: "SELECT count(*) FROM media") ?? 0
        return try ObservedView(media: media, language: PortableStore.preferences(db).language)
    }

    private static func snapshot(_ db: Database) throws -> [String: [String]] {
        let tables = try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_schema WHERE type='table'
            AND name NOT IN ('grdb_migrations','restore_state') ORDER BY name
            """)
        var result: [String: [String]] = [:]
        for table in tables {
            let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info(?) ORDER BY cid",
                                              arguments: [table])
            let values = columns.map { "quote(\"\($0)\")" }.joined(separator: " || ':' || ")
            result[table] = try String.fetchAll(db, sql: "SELECT \(values) FROM \"\(table)\" ORDER BY rowid")
        }
        return result
    }

    private static func seedReplacement(_ db: Database) throws {
        try db.execute(sql: """
            INSERT INTO media (id,kind,title,runtime_minutes) VALUES (10,'SERIES',X'41',30);
            INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB','SERIES',10,10,0);
            INSERT INTO media_genres VALUES (10,0,X'41',NULL,NULL);
            INSERT INTO library_membership VALUES (10,0,0);
            INSERT INTO abandoned_series (media_id) VALUES (10);
            INSERT INTO favorites VALUES (10,NULL,NULL);
            INSERT INTO ratings VALUES (10,7,0,0,0,0);
            INSERT INTO series_completion (media_id,completed_s,completed_ns) VALUES (10,0,0);
            INSERT INTO retained_media VALUES (10,2,'METADATA_ONLY'), (10,2,'POSITIVE_SERIES_RUNTIME');
            INSERT INTO seasons (id,media_id,source,external_id,position,declared_count) VALUES (10,10,'TMDB',10,0,1);
            INSERT INTO episodes (id,season_id,source,external_id,position,title) VALUES (10,10,'TMDB',10,1,X'');
            INSERT INTO episode_viewing VALUES (10,0,0);
            INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day)
                VALUES (10,10,10,'EPISODE_AIRING',0);
            INSERT INTO season_cache_state VALUES (10,'ITALIAN',0,0);
            INSERT INTO foundation_media_items VALUES ('synthetic','tvSeries','Synthetic',NULL,'planned',NULL,0,0);
            """)
    }
}

private enum Injection: Error, Equatable { case failure, unexpectedWrite, timedOut }

/// A bounded handshake keeps a GRDB queue in a particular transaction without timing guesses.
private final class TransactionGate: Sendable {
    private let events: AsyncStream<Void>
    private let signal: AsyncStream<Void>.Continuation
    private let resume = DispatchSemaphore(value: 0)

    init() {
        (events, signal) = AsyncStream.makeStream()
    }

    func hold() throws {
        signal.yield(())
        signal.finish()
        guard resume.wait(timeout: .now() + .seconds(15)) == .success else { throw Injection.timedOut }
    }

    func wait() async {
        for await _ in events { return }
    }

    func release() { resume.signal() }
}
