# Reference selection

Use Android 1.3.1 build 12 at `f204d8ec23f43b10d6500093676f83369b8bcaf2`. This is the latest committed maintenance baseline on main. HEAD, origin/main and a read-only remote main lookup agreed. Android CI reported success for this SHA. The latest remote release tag is `bingee-v1.3.0` at `9fa684bae9ec01ee91e8d58607e1f5b99f43f041`. Local tags stopped at 1.2.5. Version 1.3.1 has no remote release tag. The claim here concerns committed source. [CI run](https://github.com/CydonianCitizen/bingee/actions/runs/46416273607) · [build configuration](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/build.gradle.kts)

The working tree contained uncommitted changes across CI, build, source, schema, backup parsing, tests and docs, including an untracked Room 10 export. Those changes are outside the pin. Room 9 and portable writer 3/readers 1–3 remain the reference. The previous bootstrap ZIP SHA-256 is `8a76dda329aa752c9a432d5f8166b2eff66799c002b155bfb03d7718393901de`. All 74 old manifest entries matched their archived bytes. Previous measurements are historical unless separately recorded as rerun.

## Complete committed delta

| Commit | Scope |
|---|---|
| [`a1277d8e`](https://github.com/CydonianCitizen/bingee/commit/a1277d8e3147b234292a22a016e333f8f6d39a9f) | fix(backup): preserve watch dates and bump to 1.3.1 |
| [`18ffaa58`](https://github.com/CydonianCitizen/bingee/commit/18ffaa58282c585dc53a98e12da22ec177f31bc2) | test(android): fix Espresso on API 37 |
| [`bccc8625`](https://github.com/CydonianCitizen/bingee/commit/bccc8625d81751f4669fc999ec9fb85d9f1faf66) | fix(backup): normalize TMDB IDs |
| [`c2b11a79`](https://github.com/CydonianCitizen/bingee/commit/c2b11a79336fdde0816c89058ff8f955fbeb9a47) | fix(rating): handle clock rollback |
| [`7d70bfec`](https://github.com/CydonianCitizen/bingee/commit/7d70bfec604593f7f6b079933c54be2effab02d2) | fix(statistics): adapt filter to large text |
| [`c76b628d`](https://github.com/CydonianCitizen/bingee/commit/c76b628dfef701135a1dbbe7ab0e1ddb29d2a493) | fix(backup): pluralize restore preview counts |
| [`3669ffb5`](https://github.com/CydonianCitizen/bingee/commit/3669ffb59bc0aa52e5f77f78172641ed6748b03c) | fix(calendar): expose accessible refresh actions |
| [`f204d8ec`](https://github.com/CydonianCitizen/bingee/commit/f204d8ec23f43b10d6500093676f83369b8bcaf2) | fix(backup): restrict restored image URLs to TMDB |

The date fix distinguishes an export graph check from restore-day validation. Preserve the civil date even when a timezone change makes it tomorrow locally, subject to the UTC+14 cutoff. Numeric TMDB normalization applies to every reference namespace before graph resolution. Rating edits keep the prior update instant when the clock moves backwards. The final change filters optional artwork on restore and at image load, and disables HTTP image redirects. These changes affect compatibility even with an unchanged wire version.

Statistics filters adapt to large text. Preview counts support EN/IT plurals. Home and Notification Center offer a labeled and disabled-while-busy refresh control sharing the gesture action. The Espresso update is test infrastructure. The diff contains no production change to TV Time, widgets, the scheduler, notification delivery, discovery/search APIs, Room DDL, or persisted settings. These features remain in scope through the feature matrix. Local source and remote artifact checks must cite their own revision on any future baseline bump.
