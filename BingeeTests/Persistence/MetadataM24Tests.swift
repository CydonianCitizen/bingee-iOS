import Foundation
import GRDB
import Testing

@testable import Bingee

struct MetadataM24Tests {
    @Test func operationalTrace() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }
            let now = try instant("2026-06-15T12:00:00.123456789Z")
            let zone = TimeZone(secondsFromGMT: 0)!
            let store = PersonalTrackingStore(database: db, clock: { now }, timeZone: { zone })
            let exporter = BackupExportService(database: db, clock: { now })
            let restore = BackupRestoreService(database: db)
            let out = ProcessInfo.processInfo.environment["BINGEE_M24_COMPARE_EXPORT_DIR"].map {
                URL(fileURLWithPath: $0)
            }
            func load(_ file: URL) async throws {
                let plan = try await restore.prepareImport(from: file)
                let result = try await restore.applyRestore(
                    plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
                #expect(result.didCommitDatabaseChanges)
            }
            func fence() async throws -> WriteFence {
                try await db.captureFence(checkLanguage: true, checkRevision: true)
            }
            let series = try mediaRef(.tvSeries, "3001")
            let movie = try mediaRef(.movie, "3001")
            let first = try episodeRef("300111")
            let season = try seasonRef("30011")
            let day = try civilDate(2026, 6, 14)
            let future = try civilDate(2027, 1, 1)
            func capture(_ name: String) async throws {
                let data = try await exporter.testExport().data
                let cols = try await store.collectionsSnapshot()
                let cw = try await store.continueWatchingSnapshot()
                let groups = [cols.watching, cols.watchLater, cols.watched, cols.favorites, cols.abandoned]
                var lines = groups.map { $0.map(Self.refKey).joined(separator: ",") }
                lines += cw.entries.map {
                    [
                        $0.seriesReference.identifier.canonical.string,
                        $0.nextEpisode.reference.identifier.canonical.string,
                        $0.lastWatched.episode.reference.identifier.canonical.string, $0.lastWatched.watchedAt.iso8601,
                    ].joined(separator: " ")
                }
                var refs = Set<MediaReference>()
                for group in groups {
                    for item in group where item.primaryReference.kind == .tvSeries {
                        refs.insert(item.primaryReference)
                    }
                }
                let ordered = refs.sorted { a, b in a.identifier.canonical.string < b.identifier.canonical.string }
                for ref in ordered {
                    let p = try #require(try await store.seriesProgress(for: ref)).evaluation
                    lines.append(
                        "series \(ref.identifier.canonical.string) \(p.trackingStatus.map { String(describing:$0) } ?? "-") \(p.hasSufficientCoverage) \(p.isDerivedComplete) \(p.watchedTrackableRegularEpisodeCount)/\(p.trackableRegularEpisodeCount)"
                    )
                    for s in [p.specialSeason].compactMap({ $0 }) + p.regularSeasons {
                        lines.append(
                            "season \(s.seasonNumber.value) \(s.coverageStatus) \(s.storedEpisodeCount) \(s.watchedTrackableEpisodeCount)/\(s.trackableEpisodeCount) \(s.watchedFutureEpisodeCount)/\(s.futureEpisodeCount)"
                        )
                    }
                }
                for (suffix, bytes) in [(".json", data), (".txt", Data(lines.joined(separator: "\n").utf8))] {
                    if let out { try bytes.write(to: out.appendingPathComponent(name + suffix)) }
                    if out == nil {
                        let expected = try ConformanceHarnessSupport.fixture(name + suffix)
                        #expect(try Data(contentsOf: expected) == bytes, "Mismatch in \(name)\(suffix)")
                    } else if let expected = try? ConformanceHarnessSupport.fixture(name + suffix) {
                        #expect(try Data(contentsOf: expected) == bytes, "Mismatch in \(name)\(suffix)")
                    }
                }
            }
            for (index, n) in [21, 23, 22].enumerated() {
                let origin = try ConformanceHarnessSupport.fixture("m\(n)-origin-v4.json")
                try await load(origin)
                if n != 21 { try await ConformanceHarnessSupport.enrich(db, fixture: origin) }
                try await capture("0\(index+1)-restore-m\(n)")
            }
            let meta = try makeMeta([movie], title: "Café 🎞", releaseDate: day)
            _ = try await store.addToLibrary(metadata: meta)
            try await capture("04-add-movie")
            _ = try await store.addFavorite(reference: movie)
            try await capture("05-favorite")
            _ = try await store.setRating(7, for: movie)
            try await capture("06-rate7")
            _ = try await store.setRating(9, for: movie)
            try await capture("07-rate9")
            _ = try await store.removeRating(for: movie)
            try await capture("08-clear-rating")
            _ = try await store.markMovieWatched(reference: movie)
            try await capture("09-watch")
            _ = try await store.setMovieWatchedDate(.custom(day), for: movie)
            try await capture("10-date")
            _ = try await store.markMovieUnwatched(for: movie)
            try await capture("11-unwatch")
            _ = try await store.markMovieWatched(reference: movie, watchedDate: .custom(day))
            try await capture("12-rewatch")
            _ = try await store.markSeasonUnwatched(reference: season)
            try await capture("13-clear-season")
            _ = try await store.markPreviousEpisodesWatched(before: episodeRef("300112"))
            try await capture("14-previous")
            _ = try await store.markEpisodeUnwatched(reference: first)
            try await capture("15-unmark")
            _ = try await store.markEpisodeWatched(reference: first)
            try await capture("16-mark")
            _ = try await store.editEpisodeWatchedDate(for: first, expectedWatchedAt: now, to: day)
            try await capture("17-edit")
            _ = try await store.markSeasonWatched(reference: season)
            try await capture("18-bulk")
            _ = try await store.setSeriesCompletionDate(.custom(day), for: series)
            try await capture("19-completion")
            _ = try await store.abandonSeries(reference: series)
            try await capture("20-abandon")
            _ = try await store.resumeSeries(reference: series)
            try await capture("21-resume")
            _ = try await store.setCollectionDisplayMode(.grid, for: .watchedTvSeries)
            try await capture("22-grid")
            let before = try #require(try await store.essentialDetails(for: series))
            let historical = try await store.seriesCompletion(for: series)
            let watched = try await store.episodeViewing(for: first)
            let base = try makeMeta([series, mediaRef(.tvSeries, "9900")], title: "Revised")
            func response(_ sid: String, _ pos: Int32, _ count: Int32, _ rows: [(String, Int32, CivilDate)]) throws
                -> SeasonResponse
            {
                let ref = try seasonRef(sid)
                let key = try #require(SeasonIdentity(reference: ref, series: series, number: SeasonNumber(pos)!))
                return try SeasonResponse(
                    identity: key, metadata: .init(name: ExactText("Season"), airDate: day), declared: count,
                    episodes: rows.map { id, n, date in
                        EpisodeResponse(
                            identity: .init(reference: try episodeRef(id), season: ref, number: EpisodeNumber(n)!),
                            metadata: .init(title: ExactText("Episode " + id), airDate: date))
                    })
            }
            var observation = store.observeContinueWatching().makeAsyncIterator()
            let initial = try await observation.next()
            #expect(initial?.entries.isEmpty == true)
            let stale = try await fence()
            let patch = try response("901", 1, 4, [("911", 1, future), ("913", 3, day), ("914", 4, future)])
            let empty = try response("902", 3, 0, [])
            try await store.reconcileMetadata(base, seasons: [patch, empty], expecting: stale)
            let observed = try await observation.next()
            #expect(observed?.entries.first?.nextEpisode.reference == (try episodeRef("913")))
            try await capture("23-reconcile")
            let after = try #require(try await store.essentialDetails(for: series))
            #expect(before.1[1].id == after.1[1].id)
            #expect(before.2.map(\.id) == Array(after.2.prefix(3)).map(\.id))
            #expect(try await store.episodeViewing(for: episodeRef("911")) == watched)
            #expect(try await store.seriesCompletion(for: series) == historical)
            let p = try #require(try await store.seriesProgress(for: series)).evaluation
            #expect(p.watchedFutureRegularEpisodeCount == 1 && !p.isDerivedComplete)
            #expect(p.regularSeasons.last?.isKnownEmpty == true)
            let events = try await db.read { try PortableStore.releaseEvents($0) }
            #expect(events.filter { $0.eventDate == future }.count == 2)
            let current = try await fence()
            #expect(current.revision == stale.revision.map { $0 + 1 })
            #expect(
                events.contains { event in
                    guard case .episodeAiring(_, let owner, let target) = event.target else { return false }
                    return owner == before.1[1].id && target == before.2[1].id && event.eventDate == future
                })
            let repeatResult = try await store.reconcileMetadata(base, seasons: [patch, empty], expecting: current)
            #expect(!repeatResult)
            await #expect(throws: PersistenceError.staleRevision) {
                try await store.reconcileMetadata(base, seasons: [], expecting: stale)
            }
            let wrong = WriteFence(generation: current.generation, language: .italian, revision: current.revision)
            await #expect(throws: PersistenceError.staleLanguage) {
                try await store.reconcileMetadata(base, seasons: [], expecting: wrong)
            }
            let bad = try makeMeta([series], title: "Must roll back")
            var broken = try response("999", 5, 1, [("995", 1, day)])
            broken.episodes?[0].metadata.overview = ExactText(String(repeating: "x", count: 8193))
            let errors = try [
                [patch, response("998", 1, 0, [])], [patch, response("901", 5, 0, [])],
                [patch, patch], [response("901", 2, 0, [])], [response("30021", 5, 0, [])],
                [response("901", 1, 2, [("911", 2, day)])], [response("901", 1, 1, [("300211", 1, day)])],
                [response("901", 1, 2, [("991", 5, day), ("992", 5, day)])],
                [response("901", 1, 2, [("991", 5, day), ("991", 6, day)])], [broken],
            ]
            for batch in errors {
                await #expect(throws: PersistenceError.invalidRecord) {
                    try await store.reconcileMetadata(bad, seasons: batch, expecting: current)
                }
                #expect(try await fence() == current)
                #expect(try await db.read { try PortableStore.releaseEvents($0) } == events)
            }
            try await capture("24-rejected")
            let entry = try #require(
                try await store.continueWatchingSnapshot().entries.first { $0.seriesReference == series })
            #expect(entry.nextEpisode.reference == (try episodeRef("913")))
            guard case .marked(let mark) = try await store.markNextEpisodeWatched(for: entry) else {
                Issue.record("Expected next")
                return
            }
            let token = try #require(mark.undoToken)
            try await capture("25-next")
            guard case .undone = try await store.undoEpisodeMark(token) else {
                Issue.record("Undo failed")
                return
            }
            try await capture("26-undo")
            try await store.reconcileMetadata(base, seasons: [response("901", 1, 0, [])], expecting: fence())
            let retained = try #require(try await store.seriesProgress(for: series)).evaluation
            #expect(retained.regularSeasons.first?.coverageStatus == .partial)
            try await capture("27-retain")
            try await store.reconcileMetadata(
                base, seasons: [response("901", 4, 4, [("911", 5, future)])], expecting: fence())
            let moved = try #require(try await store.essentialDetails(for: series))
            #expect(moved.1.last?.id == after.1[1].id && moved.2.last?.id == after.2[1].id)
            let postMove = try await fence()
            guard
                case .rejected(.staleMutationRevision) = try await store.markNextEpisodeWatched(
                    for: entry, requireExactRevision: true
                )
            else {
                Issue.record("Stale action accepted")
                return
            }
            guard case .rejected(.staleMutationRevision) = try await store.undoEpisodeMark(token)
            else {
                Issue.record("Stale undo accepted")
                return
            }
            #expect(try await fence() == postMove)
            try await capture("28-move")
            let file = url.deletingLastPathComponent().appendingPathComponent("final.json")
            let data = try await exporter.testExport().data
            try data.write(to: file)
            let old = try await fence()
            try await load(file)
            await #expect(throws: PersistenceError.staleGeneration) {
                try await store.reconcileMetadata(base, seasons: [], expecting: old)
            }
            #expect(try await exporter.testExport().data == data)
            try await capture("29-restored")
        }
    }
    private static func refKey(_ item: CollectionItem) -> String {
        "\(item.primaryReference.kind.portableName):\(item.primaryReference.identifier.canonical.string)"
    }

    private func tmdbID(_ literal: String) throws -> ExternalIdentifier {
        try #require(ExternalIdentifier(provider: .tmdb, literal: literal))
    }

    private func mediaRef(_ kind: MediaKind, _ literal: String) throws -> MediaReference {
        MediaReference(kind: kind, identifier: try tmdbID(literal))
    }

    private func seasonRef(_ literal: String) throws -> SeasonReference {
        SeasonReference(identifier: try tmdbID(literal))
    }

    private func episodeRef(_ literal: String) throws -> EpisodeReference {
        EpisodeReference(identifier: try tmdbID(literal))
    }

    private func makeMeta(
        _ refs: [MediaReference],
        title: String,
        originalTitle: String? = nil,
        releaseDate: CivilDate? = nil
    ) throws -> MediaItem.PortableMetadata {
        let aliases = try #require(MediaAliases(refs))
        return try #require(
            MediaItem.PortableMetadata(
                aliases: aliases,
                title: ExactText(title),
                originalTitle: originalTitle.map(ExactText.init),
                releaseDate: releaseDate
            ))
    }

    private func civilDate(_ year: Int32, _ month: Int32, _ day: Int32) throws -> CivilDate {
        try #require(CivilDate(year: year, month: month, day: day))
    }

    private func instant(_ iso: String) throws -> PortableInstant {
        try #require(PortableInstant(iso8601: iso))
    }
}

extension MetadataM24Tests {
    @Test func retainedImportAndMovieEvents() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }
            let store = PersonalTrackingStore(database: db)
            let series = try mediaRef(.tvSeries, "81")
            let movie = try mediaRef(.movie, "81")
            let protected = try #require(
                MediaItem.PortableMetadata(
                    aliases: MediaAliases([series])!, title: ExactText("Old"), runtime: RuntimeMinutes(48)))
            let tag = try #require(
                PortableStore.ImportRetention(sourceVersion: .v3, reasons: [.metadataOnly, .positiveSeriesRuntime]))
            let movieMeta = try makeMeta([movie], title: "Movie")
            let ids = try await db.write { db in
                try (
                    PortableStore.insertMedia(db, metadata: protected, retention: tag),
                    PortableStore.insertMedia(db, metadata: movieMeta)
                )
            }
            let before = try await db.read { try PortableStore.retainedMedia($0) }
            let meta = try makeMeta([series], title: "New")
            try await store.reconcileMetadata(
                meta, seasons: [], expecting: db.captureFence(checkLanguage: true, checkRevision: true))
            let ref = try seasonRef("55")
            let key = SeasonIdentity(reference: ref, series: series, number: SeasonNumber(1)!)!
            let absent = SeasonResponse(identity: key, metadata: .init(), declared: 0, episodes: nil)
            try await store.reconcileMetadata(
                meta, seasons: [absent], expecting: db.captureFence(checkLanguage: true, checkRevision: true))
            let unknown = try await store.seasonProgress(for: ref)
            #expect(unknown?.summary.coverageStatus == .unknown)
            let date = try civilDate(2025, 2, 1)
            let film = try makeMeta([movie, mediaRef(.movie, "80")], title: "New", releaseDate: date)
            try await store.reconcileMetadata(
                film, seasons: [], expecting: db.captureFence(checkLanguage: true, checkRevision: true))
            let facts = try await db.read { db in
                try (
                    PortableStore.media(db, id: ids.0), PortableStore.retainedMedia(db), PortableStore.releaseEvents(db)
                )
            }
            #expect(facts.0?.runtime == RuntimeMinutes(48))
            #expect(facts.0?.title == ExactText("New"))
            #expect(facts.1 == before)
            #expect(facts.2 == [.init(target: .movieRelease(media: ids.1), eventDate: date)])
        }
    }
}
