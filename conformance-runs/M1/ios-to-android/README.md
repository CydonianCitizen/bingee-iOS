# M1.5a iOS preparation and Android handoff

The Android receiver should use this package alongside the immutable bootstrap V2 and the isolated archive of the pinned Android repository. Source, fixtures and data here are synthetic. Verify `SHA256SUMS` and `MANIFEST.json` before using the package. Run commands with Python 3.9 or later.

| Route | Status | Handoff |
|---|---|---|
| CONF-A | Pass in the scoped M1 acceptance, using approved M1.4 iOS simulator evidence and fresh macOS rechecks | `CONF-A/` contains raw SQLite assertions after restore/reopen and repeat and both operational re-exports. |
| CONF-B | Android pending | `CONF-B/ios-origin-{minimal,full}-v3.json` were generated from independently seeded Swift GRDB databases by the production Swift exporter. |
| CONF-C | Swift intermediate verified, Android pending | `CONF-C/conf-c-android-origin-{minimal,full}-after-ios.json` are Swift production re-exports, byte-identical to the verified original inputs. |
| CONF-D | Android and iOS return legs pending | Use the same original iOS-origin inputs and follow `CONF-D/README.md`. |
| CONF-E | Local Swift database evidence recorded, Android pending | `CONF-E/` contains legacy/noncanonical operational results and additional Room inputs. |
| CONF-F | Local Swift database evidence recorded, Android pending | `CONF-F/` contains the rejection/zero-mutation matrix. Rollback and crash evidence is in `verification/`. |

Read [Android receiver instructions](harness/ANDROID.md), [Swift reproduction](harness/SWIFT.md), [parser differential](parser-differential/README.md), and [source provenance](SOURCE_PROVENANCE.md). The five exact M1.4 vectors and seven positive controls are present. Android acceptance and owner disposition are pending.

The independent comparator log preserves both expected raw diffs. The leading-zero alias is canonicalized and unsupported in-limit artwork becomes null under D-02. Equivalent UTC/offset labels compare via their exact canonical instant, and v1/v2 preferences use legacy defaults. Canonical alias order, root framing, null materialization and non-genre ordering follow the immutable comparator contract. Source-only unknown declared coverage for season 5513 is null in SQLite and serialized as count 0 with `isKnownEmpty=false`. Both source and restored coverage remain unknown. The cache-only series and freshness state in the full Swift source are disposable. These cases are checked against independent expected facts and direct database queries. Full history, statistics, Continue Watching, calendar and notification parity remain outside this scoped result.

From the ZIP's parent directory, verify the extracted package with `python3 ios-to-android/harness/package.py ios-to-android --verify-zip m1-conformance-ios-to-android.zip`. Verification checks exact ZIP paths, sizes and hashes against the manifest in a fresh extraction directory, then checks the ZIP sidecar. Python verification alone requires the handoff contents. Semantic verification also uses the immutable bootstrap and its generated boundary corpus.
