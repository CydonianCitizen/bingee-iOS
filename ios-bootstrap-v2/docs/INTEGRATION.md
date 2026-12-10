# Integration with the existing iOS repository

Place the extracted ios-bootstrap-v2 folder where the iOS repository can link to it. Verify MANIFEST.json against extracted bytes with the packaged Python verifier. Keep the existing AGENTS.md as permanent guidance and IMPLEMENTATION_PLAN.md as the sole progress record. Read them in the destination checkout before amending the plan. This package supplies references and proposed amendments.

| Milestone | Proposed plan amendment |
|---|---|
| M0 | Link the baseline, report and owner decisions. Record owner-confirmed Xcode/Swift/GRDB and simulator runs. Review genuine artifact provenance and checksums. Confirm D-02/D-03/D-04, and decide the M1 gate. |
| M1 | Point portable work to BACKUP-001…005 and CONF-A…F. Require UTC+14 cutoff, exact decimal IDs, artwork filtering, legacy handling and alias/atomic rollback policy. Pin GRDB via the existing project. |
| M2 | Carry membership and independent personal facts, regular episode coverage, offline detail fallback and generation-safe actions. Add R-01/02/07/13 regressions and CONF-G/H slices. |
| M3 | Map feature IDs to native adaptive iPhone/iPad navigation. Include EN/IT, VoiceOver, Dynamic Type, iOS 17/18 materials and Liquid Glass availability. |
| M4 | Record TMDB URL policy, cancellation, stale language/restore writes and partial refresh. |
| M5 | Add original civil date and exact nanos tests across timezone/DST, aggregates and pagination. |
| M6 | Add refresh affordance, calendar alias dedup and local-notification reconciliation checks. |
| M7 | Add TV Time source-profile and provenance checks, Widgets/AppIntents and typed entry points. Confirm distribution channel, ZIP and app-group decisions where applicable. |
| M8 | Run complete A–H and the agreed native platform matrix. Record outcomes/divergences in the existing plan. |

Actual iOS build, launch and plan progress belong to the owner’s iOS checkout. This Windows session did not inspect the current Xcode project or current plan. The historical plan is evidence of prior planning only.

[Package verifier](run-reports/verify-package.py)
