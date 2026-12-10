# Android reference exports

The two JSON files are the actual bytes from Android’s production `BackupDataStore.createPortableBackup` using the production Room store and codec. They were retrieved byte-for-byte with ADB exec-out, without rewriting. [Checksums](SHA256SUMS) · [Harness](harness/README.md)

| Environment | Value |
|---|---|
| Android source | f204d8ec23f43b10d6500093676f83369b8bcaf2, 1.3.1 build 12, Room 9 |
| Build variant | Debug app and debugAndroidTest instrumentation, original app ID, isolated emulator |
| Build toolchain | Gradle 9.6.1, JDK 21, AGP 9.3.2, compile SDK 36.1, target SDK 36, minimum SDK 33 |
| Runner | Android Emulator 37.3.10.0 build 16970787, fresh Pixel 9a-derived AVD, Android 17 API 37 (37.2 Play image), x86_64, Windows WHPX |
| Emulator wall clock | 2026-12-09 18:25:34 UTC at preflight, OS timezone Europe/Berlin |
| Fixture clock | 2026-06-02T00:00:00Z in UTC for export, validation and projections |
| Network | Wi-Fi and cellular data disabled during native reference runs. No credential supplied. |
| Instrumentation | AndroidJUnitRunner, full and minimal, 2 passed |

The local test serial was emulator-5584. The workspace-local AVD used the Pixel 9a template with new user data and was started headless with `-read-only -no-window -no-snapshot -no-boot-anim -no-audio -gpu swiftshader`, using the emulator console to accept the one-session ADB authorization on that isolated guest. Neither the personal Android package nor its data participated.

Debug app APK SHA-256 `1f620f820aea7646d51cfd6171e88b17c91d6d22560077f36059dbd4aa9912b4`. AndroidTest APK SHA-256 `22383baefa71c05cc86028a348c4e308eb17b5cb92775da4fa2fb5e70a8e6994b`.

Minimal is an empty library and default portable preferences. Full is the synthetic parity seed from the first bootstrap. Values exercise same TMDB number for unrelated movie and series, ordered known/legacy genres, Japanese and emoji text, movie runtime, episode runtime including absent, independent off-library watched movie, rating, favorite and completed series, explicit and unknown coverage, abandoned series, watched special, timestamp fractions, portable preferences and derivable calendar/continuation rows. Synthetic is a description of provenance. References are identifiers in a deliberate fixture graph and have no association with actual users.

The test loaded each input through the production decoder and validator, committed with the production store into an empty Room database, and exported through the same writer used by settings. It then restored into a separate fresh Room database and required byte-identical re-export at the same clock, a stricter assertion than semantic equivalence for this deterministic fixture. Independent native row and DAO assertions checked typed collisions, watch dates/fractions, genres/order, outside-membership facts, specials, partial and known-empty seasons, lack of fabricated freshness, portable preferences, Continue Watching inclusion and a derived episode release. The harness directly exercised the production store. Android's system picker/share UI was outside this reference run.
