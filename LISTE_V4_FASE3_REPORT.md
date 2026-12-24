# Liste v4 · Fase 3 su iOS

24 dicembre 2026 · Base `9c3ae1d`

La fase 2 è registrata nel commit `9c3ae1d` insieme a [report](LISTE_V4_FASE2_REPORT.md) e [diagnosi](LISTE_V4_DIAGNOSI_IPHONE11.md). Il commit non contiene log, certificati o modifiche al progetto e ai profili di firma. Nessuna modifica Android.

**Esito** · Build Debug su dispositivo e Release del progetto originale riuscite. Suite completa con 329 successi, zero fallimenti e un benchmark saltato per impostazione predefinita. Il benchmark è poi passato in Release separatamente. Tutti i 50 test UI hanno avuto esito positivo.

## Dove si trovano le liste

- **Il tuo bingee → Le mie liste** apre le liste nell'ordine scelto dall'utente. Il pulsante di creazione apre un modulo con validazione del nome e conteggio rispetto al limite di 120 unità UTF-16. Sono ammessi nomi uguali.
- **Dettagli di un film o di una serie → Le mie liste** mostra le appartenenze e permette di cambiarle una alla volta. Si può creare una lista vuota e poi selezionarla. Il segno di spunta conferma l'appartenenza dopo il salvataggio. Il percorso funziona anche dall'anteprima di un risultato TMDB senza aggiungerlo alla raccolta.
- **Dentro la lista** si possono aprire i dettagli, raggiungere Cerca e rimuovere titoli. Il menu di ogni lista consente rinomina ed eliminazione con conferma. La rimozione dell'ultimo riferimento non interrompe la selezione di un'altra lista.
- **Ordine manuale** separato per liste e titoli. Modifica abilita le maniglie native di List. Il menu offre anche Sposta su e Sposta giù, senza richiedere un trascinamento.

## Implementazione e accessibilità

[CustomListsView](Bingee/Features/YourBingee/CustomListsView.swift) usa NavigationStack, List, Section, EditButton, Menu, Form, TextField, sheet, alert e ContentUnavailableView nativi. Nessuna simulazione di Liquid Glass. Le rotte personali sono integrate in [RootTabView](Bingee/App/RootTabView.swift) e [YourBingeeView](Bingee/Features/YourBingee/YourBingeeView.swift). [MediaDetailsView](Bingee/Features/Details/MediaDetailView.swift) espone il selettore anche per titoli non ancora memorizzati.

Le [osservazioni GRDB](Bingee/Data/Persistence/PersonalTrackingStore+ListViews.swift) leggono riepiloghi e conteggi senza caricare tutte le schede. Il dettaglio legge solo la lista aperta con ID locale, riferimento primario, tipo, titolo e anno. Le scritture passano per le operazioni della fase 1, con generazione e revisione della lettura. Gli spostamenti convertono il punto di inserimento di SwiftUI nell'indice finale. Il selettore risolve gli alias e distingue film e serie anche a parità di ID TMDB.

Le righe raggruppano le informazioni per VoiceOver. I menu identificano il nome o il titolo, il selettore espone lo stato selezionato e il suggerimento dell'azione. L'audit su iOS 18.7.8 aveva rilevato supporto parziale a Dynamic Type per il pulsante Modifica nella barra di navigazione. Lo stesso EditButton è ora nell'intestazione della sezione e segue la dimensione del testo. Gli audit XCTest di descrizioni, Dynamic Type e testo troncato sono passati sull'elenco italiano a dimensione accessibile XL e sul dettaglio inglese.

Il [catalogo](Bingee/Resources/Localizable.xcstrings) ha 660 chiavi con voci inglesi e italiane. Completate le 11 voci inglesi e 13 italiane mancanti, inclusi stati e suggerimenti delle stagioni, progressi, percentuali e plurali. Il test esistente [LocalizationAndAccessibilityM35Tests](BingeeTests/LocalizationAndAccessibilityM35Tests.swift) è invariato.

## Ambiente e prove

iPhone 11 fisico con iOS 18.7.8, arm64, Xcode 26.5, GRDB 7.12.0. Stesso dispositivo della fase 2. Fixture sintetiche, provider di ricerca simulato, dati di prova isolati.

La build Release senza firma compila il progetto originale con l'estensione widget. Per l'esecuzione sul telefono ho usato le copie temporanee descritte nel report di fase 2, con identificatore distinto, profilo di sviluppo locale e senza estensione o entitlement App Group. In Debug i test leggono i file normalmente accessibili solo dal Mac tramite copie nella sandbox. I percorsi di backup UI trasferiscono i dati sintetici tra runner e app tramite argomenti e valore di accessibilità del banner. Le modifiche necessarie solo al banco di prova non sono nella working copy.

- [ListViewsTests](BingeeTests/Persistence/ListViewsTests.swift) verifica conversione degli indici, omonimie, alias, film e serie con lo stesso ID, data intera e anno, ordine, assenza di membership, revisione obsoleta e cancellazione.
- [BingeeUITests](BingeeUITests/BingeeUITests.swift) verifica creazione, ingresso e uscita dalla modalità di modifica, spostamento, rinomina ed eliminazione in italiano. In inglese aggiunge due film non seguiti dalla ricerca, verifica la raccolta invariata, sposta e rimuove titoli e riprova la selezione dopo l'ultima rimozione. In modalità scura controlla anche annullamento della cancellazione e permanenza di una serie già seguita dopo la conferma.

### Comandi principali

I percorsi in /tmp identificano copie e artefatti locali. Gli identificativi di firma e del dispositivo sono parametrici. La build Release del progetto originale non richiede la copia di test.

```sh
xcodebuild -project Bingee.xcodeproj -scheme Bingee -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/bingee-lists-build -disableAutomaticPackageResolution \
  -configuration Release CODE_SIGNING_ALLOWED=NO build
common=(-scheme Bingee -destination "platform=iOS,id=$DEVICE" -disableAutomaticPackageResolution -parallel-testing-enabled NO DEVELOPMENT_TEAM="$TEAM" BINGEE_BUNDLE_ID_BASE="$TEST_ID" BINGEE_APP_GROUP_ID="$TEST_GROUP")
debug=(-project /tmp/b11diag/Bingee.xcodeproj -derivedDataPath /tmp/b11-debug)
xcodebuild "${common[@]}" "${debug[@]}" -test-timeouts-enabled YES -maximum-test-execution-time-allowance 180 \
  -only-testing:BingeeTests/ListViewsTests -only-testing:BingeeTests/LocalizationAndAccessibilityM35Tests \
  -only-testing:BingeeUITests/BingeeUITests/testCustomListsItalianLargeText \
  -only-testing:BingeeUITests/BingeeUITests/testCustomListUnfollowedMoviesAndOrder test
xcodebuild "${common[@]}" "${debug[@]}" -test-timeouts-enabled YES -maximum-test-execution-time-allowance 240 \
  -resultBundlePath /tmp/b3full.xcresult test
xcrun xcresulttool get test-results summary --path /tmp/b3full.xcresult
release=(-project /tmp/b11-test/Bingee.xcodeproj -derivedDataPath /tmp/bingee-lists-build -configuration Release ENABLE_TESTABILITY=YES -only-testing:BingeeTests/BackupListsLimitBenchmark)
TEST_RUNNER_BINGEE_V4_LIMIT_BENCH=1 xcodebuild "${common[@]}" "${release[@]}" build-for-testing
TEST_RUNNER_BINGEE_V4_LIMIT_BENCH=1 xcodebuild "${common[@]}" "${release[@]}" test-without-building
```

Durante lo sviluppo Xcode ha rilevato due collisioni di simboli del catalogo. Ho riutilizzato il plurale esistente per il conteggio dei titoli e distinto la domanda di conferma dall'azione di eliminazione. Dopo la correzione di Dynamic Type, il giro mirato ha superato 6 test Swift e 2 UI. Il test aggiuntivo sulla serie seguita è stato eseguito nella suite completa. Log mirato locale `/tmp/b3ui4.log`. Build Release originale riuscita con widget incluso in `/tmp/b3releasefinal.log`.

## Risultati finali su iPhone 11

Il bundle `/tmp/b3full.xcresult` riporta 330 test, 329 superati, 1 saltato e 0 falliti, exit 0. Log locale `/tmp/b3full.log`.

| Verifica | Esito |
|---|---|
| Swift, 48 suite, 21,972 s | 279 successi su 280, limitProfile escluso per impostazione predefinita |
| UI, 1.600,417 s | 50 su 50 superati alla prima esecuzione completa |
| Liste con serie seguita | Superato in 40,010 s |
| Liste in italiano con testo grande | Superato in 42,659 s |
| Film non seguiti e ordine | Superato in 62,069 s |
| Scorrimento rapido e operazioni sulle stagioni | Entrambi superati, rispettivamente in 36,812 e 54,834 s |

Il benchmark opt-in eseguito separatamente è passato in 28,874 s, exit 0. Input ed export di 100.137.123 byte ai massimi di numerosità. Footprint fisico iniziale 26,14 MiB, picco campionato 330,33 MiB, massimo RSS 345,11 MiB. Preparazione 2,89 s, ripristino 10,99 s ed export 14,19 s. Log `/tmp/b3bench.log`. È una singola misura dei servizi di backup. Il profilo con spazi fino a 128 MiB resta quello della fase 2.

### Confronto con gli otto fallimenti iniziali

| Controllo | Fase 3 |
|---|---|
| Catalogo inglese e italiano | Superato con il test originale |
| projectDoesNotOverrideLocalSigningTeam | Compilato solo sul simulatore, non verificato su iPhone |
| Dimensioni dei controlli e rotazione | Superato il percorso iPhone in verticale |
| Spoiler e Dynamic Type | Superato |
| Destinazione a freddo | Superato |
| Destinazione dopo onboarding | Superato |
| Stagioni e progresso | Superato |
| Destinazioni in inglese a caldo | Superato |

Anche dettagli serie, statistiche, Insights e impostazioni delle notifiche sono passati. Nessun nuovo fallimento.

### Limiti della verifica

- Layout, rotazione e suite completa su iPad A16 rinviati come richiesto. Nessuna prova del simulatore, del minimo iOS 17 o dell'aspetto su iOS 26.
- Gli audit automatici non coprono una sessione manuale con VoiceOver attivo. I test verificano il riordino dai menu, la modalità Modifica e la conversione degli indici. Non simulano il trascinamento manuale delle maniglie.
- Nessuna verifica su dispositivo dell'estensione widget, degli App Group, del selettore di File di sistema o di una libreria con 50.000 righe visualizzate. Le copie di sviluppo e il runner occupano gli slot di test sul telefono.
- Nessun certificato, log, profilo personale o bundle di test aggiunto al repository.
