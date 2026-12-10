# M0 bootstrap execution report

Android 1.3.1 build 12 at `f204d8ec23f43b10d6500093676f83369b8bcaf2`, Room 9, backup writer v3, readers v1/v2/v3. Selected the CI-green committed main maintenance baseline. The newest version tag verified from remote refs is 1.3.0 at the historical bootstrap commit. The user’s working changes, including Room 10, did not enter the reference. The isolated production source was byte-compared against its Git archive after building. [Baseline and exact commit delta](audit/BASELINE.md)

## Delivered

- Independent domain specification and F-01–F-41 traceability, TMDB adapter, native iOS architecture and integration amendments for the existing M0–M8 plan. [Domain](specs/DOMAIN.md) · [Feature matrix](specs/FEATURE_MATRIX.md) · [Architecture](ARCHITECTURE.md) · [Integration](docs/INTEGRATION.md)
- Portable wire and transaction contract, three format notes and exact schema copies, existing and generated fixtures, expected outcomes, semantic comparator and CONF-A…H. [Contract](backup/CONTRACT.md) · [Conformance](audit/CONFORMANCE.md)
- Two production Android v3 exports, native instrumentation harness, synthetic seeds, hashes and reproduction instructions. [Provenance](backup/reference/PROVENANCE.md)
- TV Time, original branding/font assets and notices, pinned evidence, risk register and owner decision package. [TV Time](tv-time/README.md) · [Branding](branding/README.md) · [Licenses](licenses/README.md) · [Risks](audit/RISKS.md) · [Decisions](docs/adr/OWNER_DECISIONS.md)

## What changed since V1

Cross-zone personal dates now survive eligible restores while keeping the original calendar day. TMDB IDs canonicalize consistently across namespaces. Rating edits retain monotonic updatedAt after clock rollback. Restore and image loading apply the TMDB image policy. Statistics large-text adaptation, restore preview plurals and accessible calendar refresh are included. Espresso support changed for API 37. The committed database and wire version are unchanged. Calendar dispatch, widget logic and TV Time internals have no production delta in the pinned range.

## Evidence

- Native Android reference gate passed. Two synthetic exports were captured from the real Room writer on Android 17 API 37 offline. Separate clean Room restore and byte-identical re-export passed for each. Independent DAO checks verified typed identity, outside-library facts, dates, nanos, prefs, coverage and local calendar/Continue Watching projections. The 457-test isolated run had 456 passes and one save/share timeout. The timed-out case passed on targeted retry. [Native results](docs/run-reports/ANDROID_REFERENCE.txt)
- Host evidence covers 559 freshly rerun JVM cases, 46 production codec/validator probe executions, semantic comparison of the two seeds against genuine exports, and SQLite checks for R-01, R-04 and R-11. Spotless, lint and debug/test APK build passed in the isolated copy. [Android run report](docs/run-reports/ANDROID.md) · [Corpus results](docs/run-reports/ANDROID_CORPUS.tsv) · [SQLite results](docs/run-reports/HOST_SQL.md)
- Cross-platform execution and Swift implementation remain pending. Owner-reported Xcode build/launch evidence is recorded in architecture. No CONF-A…H gate is passed by this delivery.

## Risks and M0 disposition

The cross-zone date, leading-zero ID, clock rollback and artwork fixes are in the pin and backed by relevant regressions. R-03 and R-12 still have compatibility and precision edges. R-15 records a verified v3 schema ceiling above the runtime Int64 genre-ID bound. R-01/02/07/08/11/13 and R-14 drive correction/exception choices. Transaction, storage, notifications and TV Time issues remain in the register. Android host probes and native checks cover a subset of those findings. [Risk register](audit/RISKS.md)

The genuine-export acquisition blocker is cleared. M0 remains open for owner approval of D-02 compatibility, D-03 divergence policy and D-04 reproducibility/baseline selection plus explicit M1 authorization. The owner should integrate by linking this reference from the existing IMPLEMENTATION_PLAN.md. D-01 environment and architecture are confirmed, with native Swift conformance and iOS distribution decisions still pending at their milestones. [Integration](docs/INTEGRATION.md)

[Package verification and extracted-file verifier](docs/run-reports/PACKAGING.md)
