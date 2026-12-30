# Product decisions

The owner's decisions that shape the current behavior. Comments in the code cite them by number.

| ID | Decision | Status |
|---|---|---|
| **D-05** | License, final branding, distribution channel and App Group need the owner's confirmation before any public release. | Open |
| **D-07** | Marking more episodes, Undo and unmarking episodes watched after a series was completed keep its completion. | Approved 2026-12-25 |
| **D-10** | A completion from a database older than migration v5, or from a restored backup, has an unknown origin. Removing viewings never deletes it: only the **Remove completion** command does. A new completion records the viewings that produced it, and removing one of them still clears it. Backup JSON v4 stays the same. | Approved 2026-12-28 |
| **D-11** | While TMDB asks to wait (`Retry-After`), a manual refresh sends no request and shows when to retry. With more than 24 hours left, the user may confirm a single attempt. Automatic refreshes always wait for the full deadline. | Approved 2026-12-28 |
| **D-12** | **Check for updates** reads the latest stable GitHub release, only on request. It never downloads or installs anything. | Approved 2026-12-29 |
