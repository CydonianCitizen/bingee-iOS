# Cross-platform conformance

Use a fresh destination with sentinel rows for replace tests, identical synthetic snapshots and fake provider responses, pinned clock/zone/locale, and stable identity for equality. Compare the graph in exact portable facts, then compare projections from database queries and operational effects. Record Android and Swift OS versions, input hashes, commands and output. All cross-platform routes below are pending until both implementations run.

| ID | Route | Acceptance |
|---|---|---|
| CONF-A | Android export to iOS restore | Both genuine references restore offline over sentinel data. Preserve graph, dates, nanos, ordered genres, portable settings and excluded device state. Assert query outputs after commit. |
| CONF-B | iOS export to Android restore | iOS operational writer creates canonical v3. Restore with real Room, directly inspect row facts, settings and offline projections. |
| CONF-C | Android to iOS to Android | Restore/export on iOS, restore/export in independent Android DB. Compare all portable facts each leg, repeat replace and check for drift. |
| CONF-D | iOS to Android to iOS | Same assertions with the iOS operational writer first, including rate edits, Unicode and overlapping IDs. |
| CONF-E | Legacy formats | V1/v2 with and without extensions, typed/untyped, default preferences, historically allowed episode bounds, and accepted noncanonical forms under D-02. Preserve lossless facts, expose non-reexportable cases. |
| CONF-F | Invalid inputs and rollback | Verify parsing/validation errors and zero mutation. Inject late Room/GRDB failure and compare pre/post DB including technical rows, preferences and projections. Test confirmed replace after stale generation and malformed/oversize input. |
| CONF-G | Domain operations | Apply the same membership/favorite/rating operations, movie and episode toggles, Previous and bulk, abandonment/resume, personal day edits, provider refresh and Undo. Compare after each commit. Include TV Time reconciliation and offline retry. |
| CONF-H | Derived projections | On same facts/time compare history, statistics/watch time and genre Taste, progress/coverage, Continue Watching, calendar and notification candidate projections. Assert R-01/R-02/R-07/R-11 exceptions explicitly or require coordinated correction. |

Additional platform tests cover startup/credential/network and retry, navigation and history, file picker/share, scheduler reconciliation and notification taps, widgets, VoiceOver, large text and rotation on iPhone/iPad. Use failure injection and native environments as required. [Expected comparisons](../backup/expected/README.md) · [Risks](RISKS.md) · [Fixture corpus](../backup/fixtures/)
