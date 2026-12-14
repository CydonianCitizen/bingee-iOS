# CONF-D return leg pending

Send both original backups in `../CONF-B/` through a separate pinned Room restore/export run. Return the original and repeat Android writer bytes plus direct DAO, preference and projection assertions as specified in `../harness/ANDROID.md`.

Restore the returned primary files on iOS through `BackupRestoreService` over fresh sentinel data at the same fixed validation context. Recheck all facts in `../expected/`, close/reopen, repeat the restore and export with `BackupExportService`. Compare each production output and repeat against the original using the immutable comparator. The local Swift-only self-restore used during fixture generation verifies reproducibility of the source artifact. The Android receiving leg and the iOS return leg are pending.
