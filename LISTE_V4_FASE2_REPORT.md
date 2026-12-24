# Liste v4 · Fase 2

Base `17c65a9`. Fase 2 lasciata senza commit.

**Ultima verifica su iPhone 11** · 47/47 UI superati. Resta il fallimento unitario delle traduzioni. Benchmark Release superato separatamente. [Esiti dopo la correzione dello scorrimento](#correzione-dello-scorrimento-e-nuova-suite-su-iphone-11).

## Implementazione

Codec v4 con liste ordinate, risoluzione di primari e alias dopo la lettura, date complete o anni esclusivi. Limiti inclusivi di 128 MiB, 50.000 titoli, 50.000 alias, 1.000.000 episodi, 1.000 liste e 100.000 voci. Export da snapshot coerente con file temporaneo protetto e pubblicazione dopo chiusura. Restore transazionale con ID locali, membership solo per `addedAt`, liste e voci ricostruite. Anteprima con conteggi locali e in ingresso e avviso di sostituzione delle liste. Preferenze conservate.

La fixture del §5 è in `BingeeTests/Fixtures/valid-lists-v4.json`. Il canonico di 1.318 byte ha SHA-256 `9b80d92ec350f0dbdb01d080d0426ec74e04cf8e6fe8dc08cb16b1baf341afe9`. Test di percorso reale, alias, ordine arbitrario, proprietà ignote, grafi invalidi, rollback, azzeramento e limiti. Aggiornati gli snapshot M24 per i byte canonici e la precisione delle date.

## Misura memoria

Release su iPhone 17 simulato, macOS Intel x86_64, Xcode 26.5 (17F42), iOS 26.5, GRDB 7.12.0. Benchmark opt-in `BackupListsLimitBenchmark`. File da 100.137.123 byte, SHA-256 `ba0aab1dd689875193431603d2d11e712bf8f7e11b631bc99b0ba87ae8e8153f`. 50.000 titoli, 50.000 alias, 1.000.000 episodi, 1.000 liste, 100.000 voci. Export della stessa dimensione.

| Misura | Esito |
|---|---:|
| Footprint iniziale | 37.138.432 byte |
| Picco footprint campionato ogni 50 ms | 364.703.744 byte (347,81 MiB) |
| Incremento rispetto alla base | 327.565.312 byte |
| RSS massimo del processo, getrusage | 531.050.496 byte (506,45 MiB) |
| Preparazione | 17,97 s |
| Restore | 109,01 s |
| Export | 113,99 s |

Una sola esecuzione. Il campionamento può perdere picchi brevi. Il processo include il test runner. Non è una misura su dispositivo fisico e non stabilisce un margine di memoria per il dispositivo minimo.

```sh
TEST_RUNNER_BINGEE_V4_LIMIT_BENCH=1 xcodebuild \
  -project Bingee.xcodeproj -scheme Bingee -configuration Release \
  -destination 'platform=iOS Simulator,id=29AABA1B-5053-40E9-818E-3ACA9753F042' \
  -derivedDataPath /tmp/bingee-lists-build -disableAutomaticPackageResolution \
  ENABLE_TESTABILITY=YES -parallel-testing-enabled NO \
  -only-testing:BingeeTests/BackupListsLimitBenchmark \
  -resultBundlePath /tmp/bingee-v4-phase2-benchmark-r1.xcresult test
```

Log `/tmp/bingee-v4-phase2-benchmark-r1.log`. Il primo tentativo Release senza `ENABLE_TESTABILITY=YES` si è fermato alla compilazione dei test.

## Build e verifiche finali

Build Debug riuscita. Benchmark Release riuscito. I test mirati delle liste verificano il file di esempio, la canonicalizzazione, il rifiuto senza modifiche, i limiti e il rollback.

La suite finale è stata interrotta su richiesta del proprietario. La parte Swift ha riportato 279 test in 47 suite, 2 test falliti con 3 issue e il benchmark opt-in saltato nella suite ordinaria. Il benchmark è stato eseguito separatamente come sopra. I due fallimenti unitari coincidono con quelli della fase 1.

Della parte UI sono terminati 41 test, 35 superati e 6 falliti. I sei fallimenti corrispondono agli stessi test e punti della baseline documentata in [fase 1](docs/run-reports/LISTE_V4_FASE1.md). Restano 5 test UI senza esito finale. Xcode non ha completato il salvataggio del bundle dopo l'interruzione. Il log disponibile è `/tmp/bingee-v4-phase2-final.log`.

Comando della suite interrotta

```sh
xcodebuild -project Bingee.xcodeproj -scheme Bingee \
  -destination 'platform=iOS Simulator,id=29AABA1B-5053-40E9-818E-3ACA9753F042' \
  -derivedDataPath /tmp/bingee-lists-build -disableAutomaticPackageResolution \
  -parallel-testing-enabled NO -resultBundlePath /tmp/bingee-v4-phase2-final.xcresult test
```

Restano da verificare gli ultimi cinque test UI e il comportamento su dispositivi fisici. Nessuna prova incrociata Android o misura sul dispositivo minimo. Fase 3 non avviata. Nessun commit della fase 2.

## Verifica su iPhone 11 del 24 dicembre 2026

iOS 18.7.8, arm64, Xcode 26.5, GRDB 7.12.0. Base `17c65a9` con modifiche di fase 2 non committate. Verifica successiva alla sessione sul simulatore descritta sopra.

Per la firma con profilo personale ho usato due copie temporanee del progetto con un bundle ID di test separato, senza estensione widget incorporata e senza entitlement App Group. Non ho verificato l'installazione di produzione o la condivisione con il widget. Le fixture sintetiche e i file che i test leggono con `#filePath` sono stati resi disponibili nella sandbox. Nella copia Debug i test UI passano i backup sintetici tramite argomenti e leggono l'export tramite il valore di accessibilità del banner, perché runner e app hanno directory temporanee separate. Questo percorso non verifica il selettore di File di sistema. Le modifiche di supporto sono solo in /tmp.

Comandi principali con identificativi locali parametrizzati. Richiedono le copie adattate per il telefono.

```sh
common=(-scheme Bingee -destination "platform=iOS,id=$DEVICE" -disableAutomaticPackageResolution -parallel-testing-enabled NO DEVELOPMENT_TEAM="$TEAM" BINGEE_BUNDLE_ID_BASE=com.cydoniancitizen.bingee.uitests BINGEE_APP_GROUP_ID=group.com.cydoniancitizen.bingee.lab11)
debug=(-project /tmp/b11-ui/Bingee.xcodeproj -derivedDataPath /tmp/b11-debug -allowProvisioningUpdates)
xcodebuild "${common[@]}" "${debug[@]}" build-for-testing
xcodebuild "${common[@]}" "${debug[@]}" -only-testing:BingeeTests test-without-building
TEST_RUNNER_BINGEE_V4_LIMIT_BENCH=1 xcodebuild "${common[@]}" -project /tmp/b11-test/Bingee.xcodeproj -derivedDataPath /tmp/bingee-lists-build -configuration Release ENABLE_TESTABILITY=YES -only-testing:BingeeTests/BackupListsLimitBenchmark test
xcodebuild "${common[@]}" "${debug[@]}" -only-testing:BingeeUITests test-without-building
```

### Test Swift

Build Debug riuscita. Al primo giro quattro test hanno risentito dello schema URL temporaneo e di file mancanti nella copia. Dopo il ripristino dello schema originale e l'inclusione dei sorgenti e del catalogo AppShortcuts, la suite ripetuta integralmente ha registrato 278 test in 47 suite in 21,109 s. Sono passati 276 test, comprese le suite CustomListsPhase1Tests e BackupListsPhase2Tests. Un test è stato saltato perché il benchmark richiede l'attivazione esplicita. Unico fallimento, già noto, stringCatalogHasCompleteEnglishAndItalianTranslationsWithoutPluralHacks con due segnalazioni alle righe 41 e 42. Exit 65. Il secondo fallimento unitario di riferimento, projectDoesNotOverrideLocalSigningTeam, è compilato solo sul simulatore. Log locali `/tmp/b11build2.log` e `/tmp/b11unit3.log`.

### Memoria su dispositivo

Build Release con testabilità abilitata. Il test usa un DB nuovo su disco, dati sintetici, preparazione dell'import, conferma del replace, commit ed export. Il campionamento del footprint fisico ogni 50 ms parte dopo la generazione del file e può perdere picchi brevi. Il massimo RSS riportato da getrusage copre l'intero processo.

Il benchmark originale è passato in 27,685 s. Input ed export di 100.137.123 byte con 50.000 serie, 50.000 alias, 1.000.000 di episodi, 1.000 liste e 100.000 voci. Footprint iniziale 26,53 MiB, picco 324,81 MiB, RSS massimo 344,09 MiB. Preparazione 2,90 s, ripristino 10,01 s, export 13,97 s. Log `/tmp/b11bench.log`.

Per raggiungere esattamente 134.217.728 byte ho aggiunto alla fixture 34.080.605 spazi JSON finali in blocchi da 64 KiB nella sola copia temporanea Release del benchmark. Ho verificato la dimensione dell'input e quella dell'export canonico di 100.137.123 byte. Ho ricompilato il solo target di test ridotto al benchmark con `build-for-testing`. Il primo processo di riscaldamento ha completato sei cicli. Xcode con `-test-iterations 6 -test-repetition-relaunch-enabled YES` ha avviato un altro blocco di sei, interrotto per evitare ripetizioni ridondanti. Log `/tmp/b11pad6.log`. Seguono cinque invocazioni indipendenti del comando Release sopra con `test-without-building` al posto di `test`, tutte riuscite. Log da `/tmp/b11fresh1.log` a `/tmp/b11fresh5.log`.

| Processo | Inizio MiB | Picco fisico MiB | Delta MiB | RSS max MiB | Preparazione s | Ripristino s | Export s |
|---|---:|---:|---:|---:|---:|---:|---:|
| 1 | 25,80 | 391,67 | 365,88 | 467,17 | 2,92 | 11,40 | 14,13 |
| 2 | 25,78 | 391,64 | 365,86 | 467,28 | 2,87 | 11,13 | 14,22 |
| 3 | 25,77 | 389,64 | 363,88 | 467,14 | 2,91 | 11,66 | 14,05 |
| 4 | 25,81 | 389,47 | 363,66 | 463,62 | 4,12 | 12,50 | 16,04 |
| 5 | 25,86 | 389,58 | 363,72 | 466,97 | 3,69 | 11,64 | 15,01 |
| Mediana | 25,80 | 389,64 | 363,88 | 467,14 | 2,92 | 11,64 | 14,22 |
| Massimo | 25,86 | 391,67 | 365,88 | 467,28 | 4,12 | 12,50 | 16,04 |

Queste misure coprono il percorso dei servizi su iPhone 11. Non stabiliscono il margine sul dispositivo minimo. Restano fuori il profilo completo di §6 con Instruments e VM Tracker, la pressione di memoria, il campionamento per singola fase e dopo 30 secondi, i diversi profili di distribuzione e testo, DB già popolato, ingressi UI sotto carico e altri dispositivi. Nessuna prova Android.

### Suite UI su iOS 18.7.8

Tutti i 46 test hanno avuto un esito. 22 superati e 24 falliti in 1.280,864 s, exit 65. Log `/tmp/b11uitest.log`. Sono passati il ripristino da onboarding, il rientro dopo un backup non valido, l'anteprima italiana con annullamento e testOfflineV4PreviewRestoreAndExport.

Sedici test si sono fermati alla riga 1710 di BingeeUITests.swift cercando il pulsante di ritorno tramite l'identificatore `BackButton`. Per la diagnosi ho selezionato il primo pulsante della barra di navigazione e controllato che il bordo sinistro fosse nel primo quarto dello schermo. Il log mostra pulsanti con identificatore vuoto ed etichetta della schermata precedente. Modifica limitata alla copia temporanea dei test.

Ho ripetuto i 16 test e gli altri tre fallimenti UI aggiuntivi con `build-for-testing` e `test-without-building`, usando un argomento `-only-testing:BingeeUITests/BingeeUITests/<nome>` per ciascuno. 14 superati su 19, inclusi testM34SettingsBackupPreviewConfirmationAndRestore e testM35EndToEndOfflineBackupJourney. Cinque falliti, exit 65. Log `/tmp/b11retry.log`. Questa ripetizione diagnostica non sostituisce il risultato della suite completa.

### Confronto con gli otto fallimenti della fase 1

| Test di riferimento | Esito su iPhone 11 |
|---|---|
| stringCatalogHasCompleteEnglishAndItalianTranslationsWithoutPluralHacks | Fallito nelle stesse due verifiche |
| projectDoesNotOverrideLocalSigningTeam | Escluso su iOS fisico |
| testAuditSecondaryTargetAndRotation | Fallito alla riga 786, orientamento |
| testM33SpoilersAndLargeDynamicType | Fallito alla riga 861, scorciatoia Watched |
| testM74ColdSystemDestinationFromBackgroundLaunch | Fallito alla riga 465, Watching |
| testM74DestinationWaitsForOnboarding | Fallito alla riga 477, Search |
| testM74SeasonCardsAndProgressActions | Fallito prima della riga 709 della baseline. Timeout nel recupero della gerarchia di accessibilità alla prima stagione, riga 1718, durata 211,733 s |
| testM74WarmSystemDestinationsEnglish | Fallito sul ritorno, poi alla riga 440 come nella baseline dopo il cambio del selettore |

Rimangono quattro test UI aggiuntivi con fallimenti anche dopo la prova diagnostica. Non è stato eseguito un confronto della fase 1 sullo stesso telefono, quindi l'origine di questi errori resta da stabilire.

- testM33DetailsSeasonsEpisodesAndYourBingee supera il ritorno ma incontra lo stesso timeout delle stagioni su `details.season.header.1` dopo lo scorrimento. Durata complessiva 279,996 s.
- testM52Statistics alla riga 237 trova il totale mensile non interagibile.
- testM53Insights alla riga 158 non trova il pulsante Series.
- testM63NotificationSettings alla riga 20 supera il timeout di 10 s attendendo l'abilitazione della consegna provvisoria.

### Dettaglio delle ripetizioni UI

| Test | Prima esecuzione | Ripetizione |
|---|---|---|
| testAppLaunchesAndEntersOfflineShell | Fallito | Superato |
| testBasicNavigationAcrossTabsAndSettings | Fallito | Superato |
| testDetailHeaderScreenshotsAndRatingsWithoutBackdrop | Fallito | Superato |
| testHomeOffline | Fallito | Superato |
| testM33DetailsSeasonsEpisodesAndYourBingee | Fallito | Fallito |
| testM34SettingsBackupPreviewConfirmationAndRestore | Fallito | Superato |
| testM35EndToEndOfflineBackupJourney | Fallito | Superato |
| testM41NativeSearchFlow | Fallito | Superato |
| testM43RemoteDetails | Fallito | Superato |
| testM51History | Fallito | Superato |
| testM52Statistics | Fallito | Fallito |
| testM53Insights | Fallito | Fallito |
| testM61Calendar | Fallito | Superato |
| testM63ColdNotificationTap | Fallito | Superato |
| testM63NotificationSettings | Fallito | Fallito |
| testM74AboutEnglishAndItalian | Fallito | Superato |
| testM74WarmSystemDestinationsEnglish | Fallito | Fallito |
| testPolishAppearance | Fallito | Superato |
| testSeriesMembershipWithProgress | Fallito | Superato |

La copia di test e BingeeUITests-Runner sono rimasti installati sul telefono. Nessun commit della fase 2. Fase 3 non avviata.

## Correzione dello scorrimento e nuova suite su iPhone 11

24 dicembre 2026 · iOS 18.7.8 · Xcode 26.5 · arm64 · GRDB 7.12.0 · base `17c65a9` con fase 2 e correzioni locali. Questa verifica è successiva alla [diagnosi su dispositivo](LISTE_V4_DIAGNOSI_IPHONE11.md). I conteggi precedenti sono conservati per confronto.

### Intervento

In MediaDetailSeasonsSections.swift rimane una LazyVStack per le schede delle stagioni. Dentro la scheda espansa una VStack dispone gli episodi già richiesti. Il limite iniziale resta 30 e ogni richiesta esplicita ne aggiunge al massimo altri 30. Si evita la stima simultanea delle altezze di due pile lazy annidate durante lo scorrimento veloce. Il costo di layout cresce con gli episodi già mostrati in una stagione aperta.

Il nuovo testFastScrollingExpandedSeason esegue tre cicli completi di swipe verso l'alto e il basso, verifica lo stato espanso e chiude la stagione con un tocco. Rimane distinto dalla verifica funzionale di stagioni, speciali e progressi, che raggiunge gli elementi fuori schermo con scorrimenti brevi bidirezionali. Prima prova mirata con il runner diagnostico in `/tmp/b11fast1.log`, due successi in 35,372 e 53,186 s.

In BingeeUITests.swift i test usano il pulsante nativo di ritorno anche quando manca l'identificatore, toccano gli interruttori figli, attendono l'interattività dei menu, scorrono la griglia con testo grande, cercano il pulsante credenziali attuale e gestiscono l'onboarding alla riapertura da URL. Su iPhone verificano portrait e dimensione del bersaglio. La rotazione in entrambe le direzioni resta nel percorso iPad.

### Verifica completa

Stessa firma di sviluppo isolata descritta sopra. Nella copia Debug sono stati adattati il trasferimento dei backup sintetici e l'accesso ai file di test sul dispositivo. Il file delle stagioni è identico a quello della working copy. Anche in Release il target app usa i sorgenti della working copy. Le due copie escludono l'estensione e gli entitlement App Group. Comandi con identificativi locali parametrizzati, eseguiti dopo la preparazione delle copie.

```sh
common=(-scheme Bingee -destination "platform=iOS,id=$DEVICE" -disableAutomaticPackageResolution -parallel-testing-enabled NO DEVELOPMENT_TEAM="$TEAM" BINGEE_BUNDLE_ID_BASE=com.cydoniancitizen.bingee.uitests BINGEE_APP_GROUP_ID=group.com.cydoniancitizen.bingee.lab11)
xcodebuild -project /tmp/b11diag/Bingee.xcodeproj "${common[@]}" -derivedDataPath /tmp/b11-debug -test-timeouts-enabled YES -maximum-test-execution-time-allowance 240 -resultBundlePath /tmp/b11fixed-full.xcresult test
release=(-project /tmp/b11-test/Bingee.xcodeproj -derivedDataPath /tmp/bingee-lists-build -configuration Release ENABLE_TESTABILITY=YES -only-testing:BingeeTests/BackupListsLimitBenchmark)
TEST_RUNNER_BINGEE_V4_LIMIT_BENCH=1 xcodebuild "${common[@]}" "${release[@]}" build-for-testing
TEST_RUNNER_BINGEE_V4_LIMIT_BENCH=1 xcodebuild "${common[@]}" "${release[@]}" test-without-building
```

Build Debug e Release riuscite. In Debug 278 test Swift in 47 suite in 21,209 s. 276 superati, fra cui CustomListsPhase1Tests e BackupListsPhase2Tests. Il benchmark è opt-in. Rimane un fallimento già noto in stringCatalogHasCompleteEnglishAndItalianTranslationsWithoutPluralHacks, righe 41 e 42, con le stesse 11 voci inglesi e 13 italiane. Il controllo projectDoesNotOverrideLocalSigningTeam è escluso su dispositivo dal codice del test.

**Tutti i 47 test UI sono passati in un'unica esecuzione** (1.377,748 s). Nessun timeout del thread principale nel log. Il riepilogo di xcresulttool registra 325 test totali, 323 superati, 1 fallito e 1 saltato. Exit 65 dovuto al catalogo. Log locale `/tmp/b11fullfix.log`, bundle `/tmp/b11fixed-full.xcresult`. Il nuovo test di swipe rapido è passato in 34,558 s, M33Details in 99,177 s e M74SeasonCards in 54,613 s.

| Otto fallimenti di riferimento | Nuova suite sul telefono |
|---|---|
| Catalogo inglese e italiano | Fallito, stesse due segnalazioni |
| Firma locale | Escluso su dispositivo, nessun esito nuovo |
| Dimensioni dei controlli e rotazione | Passato per iPhone, landscape iPad da verificare |
| Spoiler e Dynamic Type | Passato |
| Destinazione a freddo | Passato |
| Destinazione dopo onboarding | Passato |
| Stagioni e progresso | Passato |
| Destinazioni in inglese a caldo | Passato |

Anche i quattro casi ulteriori del telefono (dettagli serie, statistiche, Insights e impostazioni notifiche) sono passati. Il percorso dell'episodio speciale, l'export e il ripristino v4 sono arrivati alle asserzioni finali.

### Ripetizioni e benchmark finale

Con la stessa build Debug, `-only-testing:BingeeUITests/BingeeUITests/testFastScrollingExpandedSeason -test-iterations 3 -test-timeouts-enabled YES -maximum-test-execution-time-allowance 120 test-without-building` ha registrato tre successi in 35,530, 34,527 e 34,569 s. Log `/tmp/b11recheck.log`. Includendo la prova mirata e la suite completa, cinque esecuzioni su cinque, per 15 cicli di swipe rapidi. Nessun blocco osservato.

Il benchmark Release originale è passato in 28,698 s. Input ed export di 100.137.123 byte ai massimi di numerosità. Footprint iniziale 26,17 MiB, picco fisico campionato 318,95 MiB, massimo RSS 402,11 MiB. Preparazione 2,79 s, ripristino 11,01 s ed export 14,07 s. Log `/tmp/b11postbench.log`. Misura relativa ai servizi di backup. Il profilo con spazi fino a 128 MiB resta quello della sessione precedente.

Non verificati in questa sessione il comportamento su iPad, il simulatore, l'integrazione widget e App Group, la pressione di memoria durante lo scorrimento di serie con molte pagine aperte e una nuova traccia Instruments. La copia di sviluppo e il runner restano sul telefono. Nessun commit, nessuna modifica Android e fase 3 non avviata.
