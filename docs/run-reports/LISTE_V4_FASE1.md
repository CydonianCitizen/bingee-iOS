# Liste v4 · Fase 1

Base `3027d5a9fa4734acb96d9c937b08d3b7ceb8f1ca`. Il documento `LISTE_E_BACKUP_V4.md` era non tracciato all'ingresso ed è rimasto invariato. Nessun commit.

## Modifiche

Migrazione `v2_custom_lists_release_precision`, tabelle e indici delle liste, validazione di nomi, UUID, posizioni, limiti e primari. Operazioni ordinate con controllo della revisione e transazione unica. I riferimenti alle liste proteggono i titoli dalla pulizia. Giorno e anno sono memorizzati separatamente, con precedenza del giorno certo. Restore e lettura dell'anno non creano un 1° gennaio artificiale.

Il formato wire completo, il grafo delle liste nel backup e la fixture condivisa restano alla fase 2. Il wire esistente continua a esportare l'anno per le date complete fino a quella fase. UI e localizzazioni delle liste restano alla fase 3.

## Verifiche

macOS Intel x86_64, Xcode 26.5 (17F42), iPhone 17 iOS 26.5 `29AABA1B-5053-40E9-818E-3ACA9753F042`, GRDB 7.12.0. Firma predefinita del simulatore per la suite completa.

Build Debug riuscita. Test mirati di liste e migrazione riusciti. La suite completa finale ha eseguito 271 test Swift in 45 suite, con 2 test falliti e 3 issue, e 46 test UI con 6 fallimenti. Exit Xcode 65.

Confronto mirato su un archivio pulito di HEAD in `/tmp/bingee-lists-head-baseline`. Gli stessi otto test falliscono negli stessi punti.

| Test | Esito sulla base e sulla fase 1 |
|---|---|
| LocalizationAndAccessibilityM35Tests.stringCatalogHasCompleteEnglishAndItalianTranslationsWithoutPluralHacks | Fallito, chiavi mancanti |
| PackagingM8Tests.projectDoesNotOverrideLocalSigningTeam | Fallito, DEVELOPMENT_TEAM presente nel progetto |
| testAuditSecondaryTargetAndRotation | Fallito, orientamento, riga 786 |
| testM33SpoilersAndLargeDynamicType | Fallito, scorciatoia Watched, riga 861 |
| testM74ColdSystemDestinationFromBackgroundLaunch | Fallito, destinazione Watching, riga 465 |
| testM74DestinationWaitsForOnboarding | Fallito, destinazione Search, riga 477 |
| testM74SeasonCardsAndProgressActions | Fallito, episodio speciale, riga 709 |
| testM74WarmSystemDestinationsEnglish | Fallito, destinazione Search, riga 440 |

Comando della suite completa

```sh
xcodebuild -project Bingee.xcodeproj -scheme Bingee \
  -destination 'platform=iOS Simulator,id=29AABA1B-5053-40E9-818E-3ACA9753F042' \
  -derivedDataPath /tmp/bingee-lists-build -disableAutomaticPackageResolution \
  -parallel-testing-enabled NO -resultBundlePath /tmp/bingee-lists-full-r4.xcresult test
```

Log della suite `/tmp/bingee-lists-full-r4.log`. Confronto UI `/tmp/bingee-lists-head-compare.log` e `/tmp/bingee-lists-head-compare.xcresult`. Confronto unitario `/tmp/bingee-lists-head-unit.log` e `/tmp/bingee-lists-head-unit.xcresult`. Nel confronto sono state selezionate le sei UI fallite e, separatamente, le due suite unitarie interessate.

Non verificati dispositivi fisici, altre versioni iOS e conformità end-to-end del nuovo wire. Nessuna modifica Android.
