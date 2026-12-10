# Owner decisions

D-01 is confirmed. Use the existing native Swift/SwiftUI project, GRDB 7.12.0, Swift 6 mode, iOS/iPadOS 17+, the stated Xcode and existing project settings. iPad support is confirmed. See the architecture record. [Architecture](../../ARCHITECTURE.md)

## D-02 · Compatibility profile

Approve this profile or select narrower documented compatibility with an explicit re-review of M1 criteria.

| Input | Proposed result |
|---|---|
| Canonical Android v3 and canonical Swift v3 | Restore and re-export all portable facts. Enforce same schema/enums and graph/byte limits. |
| Valid legacy v1/v2 | Read using historic bounds and defaults, preserving accepted facts. Export canonical v3 only if representable. |
| Valid noncanonical input | Allow proven deterministic normalization such as leading-zero TMDB IDs, exact integral numeric forms and equivalent timestamps. Document parse-only equivalences separately. Disclose optional artwork normalization and require resolution of import-only metadata before claiming a round trip. |
| Invalid or ambiguous input | No transaction before confirmation. Reject conflicting identities, invalid bounds and unreachable references. Propose rejecting duplicate JSON members, malformed Unicode and resolved-key collisions early. Preserve user data and report actionable category. |
| Accepted, non-reexportable | Legacy record count over writer limit, metadata-only entries and positive series runtime accepted by Android but lost on its writer, plus any unapproved loss. Surface a diagnostic before commitment or export, retain source facts and block lossy export. Owner to choose explicit import-only UI versus preflight rejection for such inputs. |

## D-03 · Corrective divergence

Approve exact instant ordering (R-01), essential offline detail (R-02), explicit-empty evidence (R-07), generation/locale fencing (R-08), event dedup (R-11), conditional Undo (R-13) and provider-specific version grammar (R-14). Compare documented Android outputs separately from corrected expected behavior in CONF-G/H. Unexpected discrepancies block their gate. Changes to exported facts require updated compatibility tests plus a coordinated Android change or explicit version/scope decision. Decide for each case whether Android receives a separately authorized fix or carries a documented projection exception. An output that loses a supported fact cannot be waived as a cosmetic divergence. [Risks](../../audit/RISKS.md)

## D-04 · Reference runner and evidence

Approve the pinned, CI-green committed 1.3.1 baseline and local fresh AVD as the reference origin. Preserve writer bytes, fixture and harness hashes, commands and exact environment details. Require a second clean run for baseline refresh and store sanitized artifacts under tracked specs or a controlled artifact store per owner policy. CI already covers pinned Android tests but custom harness publication would require separate authorization/workflow. Confirm the iOS checkout and reference-run access for M1, and give explicit M1 authorization after reviewing M0.

D-05 remains scoped to native packaging. Confirm iOS distribution license, final brand packaging, release channel, any App Group and ZIP library before the affected milestone. No architecture decision here appoints a distribution license.
