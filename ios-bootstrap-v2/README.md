# Bingee iOS bootstrap V2

Implementation reference for the existing native iOS project. Android 1.3.1 build 12 is pinned at `f204d8ec23f43b10d6500093676f83369b8bcaf2`, Room 9, backup writer v3 and readers v1–v3. This package includes two Android-generated synthetic exports with provenance. [Baseline and delta](audit/BASELINE.md) · [M0 report](M0_REPORT.md)

| Need | Start here |
|---|---|
| Adopt within existing iOS checkout | [Integration report](docs/INTEGRATION.md) · [Approved architecture](ARCHITECTURE.md) |
| Implement domain, feature and accessibility behavior | [Domain](specs/DOMAIN.md) · [Feature matrix](specs/FEATURE_MATRIX.md) |
| Implement SQLite and backup compatibility | [Contract](backup/CONTRACT.md) · [Schema reference](audit/room-9.json) · [Fixtures](backup/fixtures/) |
| Run conformance | [A–H](audit/CONFORMANCE.md) · [Comparator and expected outcomes](backup/expected/README.md) · [Android reference provenance and harness](backup/reference/PROVENANCE.md) |
| Resolve divergences and owner decisions | [Risks](audit/RISKS.md) · [Decisions](docs/adr/OWNER_DECISIONS.md) |
| Add import and visual identity | [TV Time](tv-time/README.md) · [Branding](branding/README.md) · [Licenses](licenses/README.md) |

Use the included material as the implementation reference without requiring the Android development machine. Pinned GitHub links provide audit traceability. Keep iOS implementation progress in the existing plan. M0 review, remaining decisions, and authorization for M1 belong to the owner.

Evidence labels refer to separate scopes. Native Android means instrumentation on the pinned implementation. Host verification means JVM, SQLite or packaging execution. Static means inspected pinned source. Historical denotes evidence from the earlier baseline. Targets and proposals require future iOS execution or owner review. [Run reports](docs/run-reports/)
