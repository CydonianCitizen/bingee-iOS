import Foundation
import Testing
@testable import Bingee

@Suite(.timeLimit(.minutes(1)))
struct LocalizationAndAccessibilityM35Tests {
    #if targetEnvironment(simulator)
    private static func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // BingeeTests
            .deletingLastPathComponent() // repo root
    }

    @Test func stringCatalogHasCompleteEnglishAndItalianTranslationsWithoutPluralHacks() throws {
        let catalogURL = Self.repoRoot()
            .appendingPathComponent("Bingee")
            .appendingPathComponent("Resources")
            .appendingPathComponent("Localizable.xcstrings")
        let data = try Data(contentsOf: catalogURL)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        #expect(!strings.isEmpty)

        var missingEnglish: [String] = []
        var missingItalian: [String] = []
        var pluralHacks: [String] = []

        for (key, entry) in strings {
            if key.contains("(s)") {
                pluralHacks.append(key)
            }
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            if localizations["en"] == nil {
                missingEnglish.append(key)
            }
            if localizations["it"] == nil {
                missingItalian.append(key)
            }
        }

        #expect(missingEnglish.isEmpty, "Missing English translations: \(missingEnglish)")
        #expect(missingItalian.isEmpty, "Missing Italian translations: \(missingItalian)")
        #expect(pluralHacks.isEmpty, "Found unpluralized '(s)' keys: \(pluralHacks)")
    }
    #endif

    @Test func localeAwareLookupAndPluralFormsResolveInEnglishAndItalian() {
        let en = Locale(identifier: "en")
        let it = Locale(identifier: "it")

        // Programmatic headings and spoiler/status labels follow the active in-app locale immediately.
        #expect(L10n.string("Specials", locale: en) == "Specials")
        #expect(L10n.string("Specials", locale: it) == "Speciali")
        #expect(L10n.string("Season \(1)", locale: en) == "Season 1")
        #expect(L10n.string("Season \(1)", locale: it) == "Stagione 1")
        #expect(L10n.string("Spoiler hidden", locale: en) == "Spoiler hidden")
        #expect(L10n.string("Spoiler hidden", locale: it) == "Spoiler nascosto")
        #expect(L10n.string("Watched", locale: en) == "Watched")
        #expect(L10n.string("Watched", locale: it) == "Visti")
        #expect(L10n.string("status.watched", locale: en) == "Watched")
        #expect(L10n.string("status.watched", locale: it) == "Visto")
        #expect(L10n.string("Not watched", locale: en) == "Not watched")
        #expect(L10n.string("Not watched", locale: it) == "Non visto")
        #expect(L10n.string("Upcoming", locale: en) == "Upcoming")
        #expect(L10n.string("Upcoming", locale: it) == "In arrivo")

        // Pluralized UI count strings resolve distinct singular & plural forms in EN and IT.
        #expect(L10n.string("\(1) episodes watched", locale: en) == "1 episode watched")
        #expect(L10n.string("\(3) episodes watched", locale: en) == "3 episodes watched")
        #expect(L10n.string("\(1) episodes watched", locale: it) == "1 episodio visto")
        #expect(L10n.string("\(3) episodes watched", locale: it) == "3 episodi visti")

        #expect(L10n.string("\(1) specials watched", locale: en) == "1 special watched")
        #expect(L10n.string("\(2) specials watched", locale: en) == "2 specials watched")
        #expect(L10n.string("\(1) specials watched", locale: it) == "1 speciale visto")
        #expect(L10n.string("\(2) specials watched", locale: it) == "2 speciali visti")

        #expect(L10n.string("\(1) of \(1) titles", locale: en) == "1 of 1 title")
        #expect(L10n.string("\(2) of \(4) titles", locale: en) == "2 of 4 titles")
        #expect(L10n.string("\(1) of \(1) titles", locale: it) == "1 di 1 titolo")
        #expect(L10n.string("\(2) of \(4) titles", locale: it) == "2 di 4 titoli")

        #expect(
            L10n.string("Marks \(1) aired episodes in this season as watched. Upcoming episodes are skipped.", locale: en)
                == "Marks 1 aired episode in this season as watched. Upcoming episodes are skipped."
        )
        #expect(
            L10n.string("Marks \(1) aired episodes in this season as watched. Upcoming episodes are skipped.", locale: it)
                == "Segna come visto 1 episodio già trasmesso in questa stagione. Gli episodi futuri vengono saltati."
        )
        #expect(
            L10n.string("Marks \(3) aired episodes in this season as watched. Upcoming episodes are skipped.", locale: it)
                == "Segna come visti 3 episodi già trasmessi in questa stagione. Gli episodi futuri vengono saltati."
        )

        // Backup error descriptions respect the explicit portable language.
        let enErr = BackupRestoreErrorPresentation.describe(.restoreAlreadyInProgress, language: .english)
        let itErr = BackupRestoreErrorPresentation.describe(.restoreAlreadyInProgress, language: .italian)
        #expect(enErr == "A restore is already in progress.")
        #expect(itErr == "Un ripristino è già in corso.")
    }

    @Test func spoilerProtectionAppliesEquallyToItalianAndEnglishVoiceOverLabels() throws {
        let secretTitle = ExactText("La rivelazione finale")
        let it = Locale(identifier: "it")

        let hiddenLabel = EpisodeSpoilerPolicy.accessibleEpisodeLabel(
            seasonNumber: try #require(SeasonNumber(1)),
            episodeNumber: try #require(EpisodeNumber(3)),
            rawTitle: secretTitle,
            isWatched: false,
            isFuture: false,
            hideEpisodeSpoilers: true,
            airDateText: nil,
            hiddenSpoilerLabel: L10n.string("Spoiler hidden", locale: it),
            watchedStatusLabel: L10n.string("status.watched", locale: it),
            unwatchedStatusLabel: L10n.string("Not watched", locale: it),
            upcomingStatusLabel: L10n.string("Upcoming", locale: it)
        )
        #expect(!hiddenLabel.contains(secretTitle.string))
        #expect(hiddenLabel.contains("Spoiler nascosto"))
        #expect(hiddenLabel.contains("Non visto"))

        let watchedLabel = EpisodeSpoilerPolicy.accessibleEpisodeLabel(
            seasonNumber: try #require(SeasonNumber(1)),
            episodeNumber: try #require(EpisodeNumber(3)),
            rawTitle: secretTitle,
            isWatched: true,
            isFuture: false,
            hideEpisodeSpoilers: true,
            airDateText: nil,
            hiddenSpoilerLabel: L10n.string("Spoiler hidden", locale: it),
            watchedStatusLabel: L10n.string("status.watched", locale: it),
            unwatchedStatusLabel: L10n.string("Not watched", locale: it),
            upcomingStatusLabel: L10n.string("Upcoming", locale: it)
        )
        #expect(watchedLabel.contains(secretTitle.string))
        #expect(watchedLabel.contains("Visto"))
    }

    @Test func localizedDatesAndRuntimesPreserveExactPortableCivilDateAndInstantValues() throws {
        let civil = try #require(CivilDate(year: 2026, month: 5, day: 31))
        #expect(AppDateFormat.allCases.map { $0.string(from: civil) } == ["31/05/2026", "05/31/2026", "2026/05/31"])
        let early = try #require(CivilDate(year: 987, month: 1, day: 2))
        #expect(AppDateFormat.yearMonthDay.string(from: early) == "0987/01/02")
        let distant = try #require(CivilDate(year: 12_000, month: 1, day: 2))
        #expect(AppDateFormat.dayMonthYear.string(from: distant) == distant.iso8601)
        #expect(civil.iso8601 == "2026-05-31")

        let pickerDate = try #require(CivilDatePickerBridge.date(from: civil))
        #expect(CivilDatePickerBridge.civilDate(from: pickerDate) == civil)

        let runtime = try #require(RuntimeMinutes(97))
        let enRuntime = CivilDatePickerBridge.formattedRuntime(runtime, locale: Locale(identifier: "en_US"))
        let itRuntime = CivilDatePickerBridge.formattedRuntime(runtime, locale: Locale(identifier: "it_IT"))
        #expect(!enRuntime.isEmpty && !itRuntime.isEmpty)

        // Exact fractional nanosecond instant formatting stays untouched by UI locale.
        let instant = try #require(PortableInstant(iso8601: "2026-06-01T12:00:00.125001009Z"))
        #expect(instant.iso8601 == "2026-06-01T12:00:00.125001009Z")
    }
}
