# Portable backup contract

Android 1.3.1 build 12, Room 9. Format identifier `bingee-backup`, writer v3, readers v1–v3. D-02 governs compatibility outside the canonical profile. [Baseline](../audit/BASELINE.md) · [Decisions](../docs/adr/OWNER_DECISIONS.md)

## BACKUP-001 · Wire fields

R means required and non-null. N means omission or null resolves to absent. D means omission defaults and explicit null fails. S means string, limited to 8,192 UTF-16 code units. U is URL text up to 2,048 units. I and L denote signed Int32 and Int64, B boolean, T instant, C civil date, K reference and M MOVIE or SERIES. Android uses exact BigDecimal integer conversion. Integral forms such as 1e0 and 1.0 pass, fractions, overflow, quoted numbers and booleans fail structure checks.

| Record | JSON fields | Presence and meaning |
|---|---|---|
| Root | formatId, schemaVersion, exportedAt, data | R bingee-backup, R I 1–3, R T, R object. |
| Data | media, seasons, episodes, library, movieProgress, episodeProgress, ratings | R arrays, empty valid. |
| Data | seriesProgress, abandonedSeries, preferences | First two D empty arrays in all versions. Preferences R object. |
| K | source, externalId | R TMDB. R S ASCII decimal positive signed Int64. Normalize leading zeros before graph resolution, including nested refs. |
| Media | primaryRef, externalRefs, mediaType, title | R K, R K array 1–50,000 including primary, R M, R nonblank S. Type qualifies all aliases of the entry. |
| Media | originalTitle, overview, posterUrl, releaseDate | N S, S, U, C respectively. |
| Media | isFavorite, favoriteAddedAt, runtimeMinutes, genres | D B false, N T only when favorite, N I >0, R ordered array v2/v3 and D empty in v1. Runtime read for both types, emitted only for movies. Genres ≤100. |
| Genre | name, source, genreId | R nonblank S. Both N source and N L absent, or TMDB and positive ID. Preserve order and labels. |
| Season | mediaRef, externalRef, seasonNumber, episodeCount | R K series parent and R K season ID, R I ≥0 for both numbers. |
| Season | name, overview, posterUrl, airDate, isKnownEmpty | N S, S, U, C. D B false. True requires zero declared count and no episode rows. |
| Episode | seasonRef, externalRef, episodeNumber, title | R K parent and R K episode ID, R I >0, R S, empty allowed. |
| Episode | overview, airDate, runtimeMinutes, stillUrl | N S, C, positive I, U. |
| Library | mediaRef, addedAt, mediaType | R K, R T, N M. Current writer emits M. |
| Movie progress | mediaRef, watchedAt, watchedDate | R K implies MOVIE, R T, N C. |
| Series progress | mediaRef, completedAt, watchedDate | R K implies SERIES, R T, N C. Historical completion is independent of inferred current coverage. |
| Episode progress | episodeRef, watchedAt | R K, R T. Episode edits change this instant. |
| Abandoned series | mediaRef | R K implies SERIES, must match a library reference. |
| Rating | mediaRef, rating, ratedAt, updatedAt, mediaType | R K, R I 1–10, R T twice with updatedAt ≥ ratedAt, N M. Current writer emits M. |
| Preferences, all versions | notificationLeadDays, notifyMovieReleases, notifySeasonPremieres, notifyEpisodeAirings | R I in {0,1,3,7}, R B each. |
| Preferences, v3 | theme, language, hideEpisodeSpoilers, profileDisplayModes | R SYSTEM_DEFAULT/LIGHT/DARK, R ENGLISH/ITALIAN, R B, R object. V1/v2 ignore these fields and use system, English, false and all LIST. |
| Display modes | watchedMovies, watchedTvSeries, watchLaterMovies, watchLaterTvSeries, favoritesMovies, favoritesTvSeries | Each R LIST or GRID in v3. |

The writer uses compact UTF-8 JSON with explicit nulls, default values materialized and deterministic record order. [V1](formats/V1.md) · [V2](formats/V2.md) · [V3](formats/V3.md) · [Schemas](schemas/)

## BACKUP-002 · Decode and validate

1. Read at most 52,428,800 encoded UTF-8 bytes inclusive. The reader bounds the byte array, checks UTF-8, then parses a Gson tree. The writer also bounds size before serving output. Limit each of media, membership, movie/series progress, abandonment and ratings to 50,000. Limit seasons to 100,000, v3 episodes and episode progress to 100,000 each. V1/v2 permit 500,000 each for the latter two independently, under the same byte ceiling.
2. Reject wrong format, unsupported version, malformed JSON, unknown enums in read fields, wrong types and explicit null for R/D. Preserve Unicode scalar sequences. Quoted and literal representations of one scalar are equivalent. NFC/NFD differ. Escaped unpaired surrogates, repeated object members, unknown fields and permissive Gson syntax are outside the canonical writer profile. Android ignores unknown members. Historical JVM probe saw last value win on repeated members.
3. Media key is source, type and normalized ID. A movie and series may share the same number. Untyped membership/rating needs exactly one candidate. A type mismatch with existing candidates is CONFLICTING_REFERENCE, and no candidate is MISSING_REFERENCE. Same namespace declarations that collide after normalization fail. Precise duplicate/conflict error depends on equality and declaration location.
4. Seasons/episodes each have distinct source/ID namespaces and unique position within each parent. Verify parent type, existence, known-empty evidence, favorite timestamp consistency, rating range/order and lead days. Literal-alias-keyed checks can allow two aliases of one work into Android preview before a Room uniqueness failure. An abandonment alias different from the one used by membership can be rejected despite targeting the same series. Proposed diagnostics validate resolved target collisions before preview.
5. For movie/series watchedDate, accept absent or ≤ restore-device local day. For a later civil day accept only when its UTC+14 midnight is ≤ both exportedAt and the restore instant. Equality passes and one nanosecond earlier fails. Store the original date. Earlier-than-current-release history passes. Personal instants lack an equivalent future guard. Export graph validation skips the restore-device date check.
6. Retain optional artwork only when it exactly matches https://image.tmdb.org/t/p/<size>/<file>, with w300/w342/w500/w780 and ASCII filename characters [A-Za-z0-9._-] plus jpg/jpeg/png/webp extension, insensitive extension. Unsupported in-limit URLs become null without rejecting personal facts. Above 2,048 units is semantic validation failure unless the codec's larger general string ceiling already failed. The image loader also filters persisted URLs and blocks redirects.

Schemas model shape. Actual acceptance also depends on codec, relational checks, byte/runtime limits, timezone and transaction constraints. A decoded input can be rejected by the validator or Room. Some accepted inputs cannot be represented losslessly by the current writer. v1/v2 extensions and optional typed refs may be accepted beyond their schema descriptions. Error categories include UNREADABLE, TOO_LARGE, INVALID_UTF8, MALFORMED_JSON, WRONG_FORMAT, UNSUPPORTED_VERSION, INVALID_STRUCTURE, VALIDATION, DUPLICATE_IDENTITY, CONFLICTING_REFERENCE, MISSING_REFERENCE. Distinguish read/parse, validation, write, and post-commit failures. [Risk register](../audit/RISKS.md)

| Published schema | Production boundary |
|---|---|
| TMDB ID pattern begins with a nonzero digit. | Reader accepts leading zeros and validator normalizes them. A digit string exceeding positive Int64 fails. |
| V3 genreId maximum is 9223372036854776000. | Codec uses exact signed Int64, ending at 9223372036854775807. The schema literal can admit out-of-range values. R-15. |
| V2/v3 genres require both identity properties even for a legacy label. | Reader treats each omitted property as null. Both absent are accepted, as are both explicitly null. One present and one absent is invalid. |
| JSON Schema date-time/date annotations describe ordinary interoperable forms. | Java accepts additional extended years and equivalent time spellings. Typed operational code and input policy define the supported profile. |
| Item maxima and minLength describe individual values. | Limits also apply to bytes and UTF-16 code units. Whitespace-only genre and media labels, conflicting refs, and invalid periods fail separate checks. |

## BACKUP-003 · Exact time and canonicalization

Instant.parse accepts up to nine fractional digits. Historical JVM probes accepted offset, leap-second labels and 24:00. Instant.toString emits UTC with zero, three, six or nine fractional digits. Internal value is signed seconds plus normalized 0–999,999,999 nanos. Java endpoint years ±1,000,000,000 are in scope when representable. LocalDate is proleptic Gregorian with extended ISO years in ±999,999,999. Use exact integer types and algorithms. Foundation Date serves UI adapters. Preserve civil dates independently, including pre-epoch cases, and derive episode viewing day in an explicit timezone.

Android output sorts media by source, canonical external-ID string and type, seasons/episodes by parent and position, personal records by qualified ref. Primary is the first lexicographic alias. Ignore object key order, whitespace, exportedAt and equivalent time spelling in semantic comparison. Preserve alias sets, genre order, Unicode code points, type, presence of facts, civil dates and exact instants.

## BACKUP-004 · Atomic operations

Export initializes preference bridges, reads a coherent Room snapshot in one transaction, validates the graph and encodes. Include titles with any membership, favorite, rating, movie/series/episode progress or abandonment, including eligible titles outside the library. Include all available seasons/episodes of eligible series. A cache-only title may be imported yet omitted on re-export. Positive series runtime may be imported yet omitted by the writer. Expose such cases and legacy size/count excess before offering a lossy export.

Restore parses and validates to an immutable plan, previews counts and settings, then requires explicit replace confirmation. A single Room transaction deletes portable and technical rows, cascades dependent provenance and attempts, then inserts the new graph with regenerated IDs and technical timestamps from exportedAt. Rebuild release events locally, leaving fetch freshness and cache language unknown. Transaction failure rolls back all rows including technical state and preferences. Restore generation increments at entry and exit, tracks active restores and fences stale History state including on rollback. Concurrent provider writers and Undo have the limits in the risk register. OS scheduling and file transport have separate outcomes.

## BACKUP-005 · Persistence boundary

| Class | Contents |
|---|---|
| Personal | Membership and addedAt, independent favorites and optional instant, rating and both instants, watched films and episodes including specials, independent series completion and civil dates, abandonment while in library. |
| Associated metadata | Typed TMDB aliases, basic text/date/artwork, ordered genres, movie/episode runtime, season zero, partial content and known-empty evidence. |
| Portable preference | Theme, language, spoilers, six collection modes, three notification categories and lead days. |
| Derived | History, viewing statistics, release events and Continue Watching from snapshot, clock, timezone and locale. Rich Details may require provider enrichment on Android. |
| Device-local | API token, OS notification permission, app notification enablement, font multiplier, onboarding, scheduling state. |
| Excluded technical | Rich metadata, images, local IDs, cache freshness/language, refresh attempts and cursor, last refresh, notification ledger/claims, TV Time provenance, navigation and temporary files. |

Production sources. [Models](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupModels.kt) · [Codec](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupJsonCodec.kt) · [Validator](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupValidation.kt) · [Store](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupDataStore.kt) · [Room schema](../audit/room-9.json)
