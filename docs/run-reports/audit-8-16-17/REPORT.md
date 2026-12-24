# Bingee iOS · Audit 8, 16 e 17

25 dicembre 2026 · Base 3f08122aabdbdfa8592c53f6c1ede0cd74437cf1 più modifiche locali. Il commit di base comprende 17 file dei punti 11 e 12 e del blocco sul simulatore iPad, con report, benchmark, misure CSV e otto schermate.

## 8 · Certificato

Ho controllato solo i nomi dei percorsi, inclusi quelli ignorati, l’indice Git e i commit raggiungibili dai riferimenti e dai reflog locali. Zero percorsi con estensione .p12, anche con la P maiuscola. Nessun file da spostare. Aggiunta la regola `*.p12` e verificata con nomi sintetici nella radice e in una sottocartella. La verifica riguarda i nomi e la storia locale disponibile.

## 16 · Backup

Il codec e il ripristino rispettavano già il profilo richiesto. Il README prometteva lettura di tre versioni e scrittura v3, la sezione delle preferenze le indicava come portabili e i testi di trasferimento omettevano le liste. Ho allineato impostazioni e flusso di ripristino condiviso con l’onboarding, catalogo inglese e italiano, [README](../../../README.md), [contratto iOS](../../../BACKUP_CONTRACT.md) e [specifica delle liste](../../../LISTE_E_BACKUP_V4.md).

Il profilo usa solo JSON Bingee v4. L’export comprende le liste personali ordinate, incluse quelle vuote. Il ripristino confermato sostituisce le liste locali anche quando il file omette l’array. Preferenze e credenziali rimangono locali. Il codice del codec, del ripristino e della persistenza è quello del commit di base. Il riferimento storico del bootstrap è immutato. Le copie locali ignorate da Git di ARCHITECTURE.md, IMPLEMENTATION_PLAN.md, AGENTS.md e docs/adr/OWNER_DECISIONS.md indicano il profilo corrente. Il catalogo è JSON valido e tutte le 659 chiavi hanno inglese e italiano.

## 17 · Riferimenti controllati

Per ciascuna dichiarazione ho verificato i riferimenti in app, codice condiviso, widget, test Swift e UI. Ho ripetuto il conteggio degli identificatori Swift escludendo i commenti di riga e controllato i riferimenti indiretti.

| Simbolo eliminato | Riscontro |
| --- | --- |
| `L10n.searchTitle` | La ricerca risolve direttamente `search.title`. La chiave attiva resta nel catalogo. |
| `L10n.searchOfflineNotice` | Nessun uso. Rimossa anche la chiave isolata `search.offline_notice` che dichiarava indisponibile la ricerca. |
| `TMDBEpisodeListPresence.isExplicitlyEmpty` | Nessun chiamante. Il codice riconosce direttamente il caso con array presente. |
| `TMDBEpisodeListPresence.episodesOrNil` | Nessun chiamante. Restano distinti campo assente, valore nullo e array presente. |
| `LibraryTrackingStatus.collectionKind` | Nessun uso della conversione nel progetto. Restano gli stati e la logica di proiezione delle raccolte. |

Ho conservato il punto di ingresso dell’app, App Shortcuts, i requisiti dei protocolli SwiftUI e Transferable, i callback di layout, le chiavi d’ambiente e i percorsi di migrazione. Il controllo statico rileva i simboli privi di riferimenti diretti. La copertura delle migrazioni deriva anche dai test di persistenza.

## Ambiente ed esecuzione

iPhone 11 fisico con iOS 18.7.8, macOS Intel, Xcode 26.5, GRDB 7.12.0. Build Debug del progetto originale per iOS generico con widget, firma disattivata per quel comando. Build ed esecuzione arm64 sull’iPhone mediante progetto temporaneo con bundle di test dedicato, senza widget incorporato o gruppo condiviso. Adattamenti del banco di prova precedente per file sintetici nella sandbox e passaggio dati tra runner e app. Il confronto ricorsivo dei sorgenti dell’app ha rilevato la sola differenza prevista in BackupRestoreView.swift per il trasferimento delle fixture. Nessun log o materiale di firma nel report.

- Build originale e build per il dispositivo riuscite.
- Swift Testing ha eseguito 282 casi in 48 suite in 21,432 s. 281 superati e un benchmark facoltativo saltato. Nessun fallimento.
- UI completa in 1.677,914 s. 49 su 51 superati inclusi impostazioni, anteprima, conferma e ripristino, export v4 offline e scorrimento rapido delle stagioni. Due fallimenti. In `testM62ForegroundCalendarRefresh` mancava il messaggio di aggiornamento dopo 45 secondi. In `testM74SeasonCardsAndProgressActions` XCTest ha segnalato thread principale occupato per 30 secondi durante il recupero della gerarchia. Uscita 65.
- Ripetizione mirata con gli stessi binari e `test-without-building`, entrambi i test superati in 80,140 s, exit 0. I due timeout della suite completa restano documentati. La causa è indeterminata.

## Riproduzione

Comandi dal progetto originale e dalla copia di test per il dispositivo. Le variabili DEVICE e TEAM indicano il dispositivo e il team locale. I percorsi temporanei sono quelli dell’esecuzione.

```zsh
D=/private/tmp/bingee-audit-71415-1798148378741
xcodebuild -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /tmp/bingee-lists-build -disableAutomaticPackageResolution -jobs 3 CODE_SIGNING_ALLOWED=NO build -resultBundlePath "$D/original817.xcresult"
phone=(-project "$D/device/Bingee.xcodeproj" -scheme Bingee -configuration Debug
  -destination "platform=iOS,id=$DEVICE" -derivedDataPath /tmp/b11-debug
  -disableAutomaticPackageResolution -parallel-testing-enabled NO -jobs 3
  DEVELOPMENT_TEAM="$TEAM" BINGEE_BUNDLE_ID_BASE=com.cydoniancitizen.bingee.uitests
  BINGEE_APP_GROUP_ID=group.com.cydoniancitizen.bingee.lab11)
xcodebuild "${phone[@]}" -test-timeouts-enabled YES -maximum-test-execution-time-allowance 240 test -resultBundlePath "$D/full817.xcresult"
xcodebuild "${phone[@]}" -only-testing:BingeeUITests/BingeeUITests/testM62ForegroundCalendarRefresh -only-testing:BingeeUITests/BingeeUITests/testM74SeasonCardsAndProgressActions test-without-building -resultBundlePath "$D/retry817.xcresult"
find . -iname '*.p12' -print
git ls-files ':(glob,icase)**/*.p12'
git log --all --reflog --full-history --format=%h --name-only -- ':(glob,icase)**/*.p12'
git check-ignore -v config/test.p12 Test.P12
git diff --check
```

Controllo degli spazi superato. I punti 8, 16 e 17 restano nella copia di lavoro, indice vuoto. Il file preesistente delle verifiche iPad 6 resta separato. Report locale nella cartella docs ignorata da Git.
