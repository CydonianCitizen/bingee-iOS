# Bingee iOS · Audit 11 e 12

24–25 dicembre 2026 · Base `fd339d46ef614bf217367f2bf8f7715ee152bb93` · Modifiche locali senza commit.

## Misure sull’iPhone 11 fisico

Mediane in millisecondi di cinque esecuzioni dopo una di riscaldamento. [Tutti i campioni](misure.csv) includono anche il riscaldamento, contrassegnato come prova 0. I tempi riguardano il percorso dati in Debug e non includono il rendering SwiftUI.

| Operazione | Prima | Dopo |
| --- | ---: | ---: |
| Proiezione dettaglio di 2.000 episodi | 40,51 | 40,80 |
| Lettura del conteggio per ciascuna delle 2.000 righe | 497,52 | 0,48 |
| Dettaglio complessivo | 538,02 | 41,28 |
| Dashboard di 20.000 titoli, prima emissione | 653,93 | 33,61 |

Le mediane sono calcolate indipendentemente. Il costo di costruzione della proiezione aumenta di 0,29 ms. Il percorso completo del dettaglio è circa 13 volte più veloce e la prima emissione della dashboard circa 19,5 volte più veloce su questo campione. Una schermata che visualizza solo la prima pagina di 30 episodi esegue meno interrogazioni dei 2.000 conteggi della prova.

## Riscontro e modifiche

**11.** Ogni riga riesaminava le stagioni e gli episodi precedenti. Per N righe il lavoro totale era quadratico. Durante la lettura ordinata per stagione ed episodio, ora si memorizza il conteggio prima di incrementarlo per gli episodi regolari, già disponibili e non visti. Il conteggio prosegue fra stagioni e vale zero per gli speciali. La consultazione per ID locale nello snapshot ha costo medio costante, con memoria aggiuntiva lineare. La somma dei 2.000 conteggi è rimasta 1.997.001 in ogni prova.

**12.** La dashboard usava `observeViewing(dashboard: true)`, compresi mesi, valutazioni, generi e ordinamento di cinque collezioni complete. La vista ora chiama `observeDashboard()`. Una sola lettura osservata GRDB produce coordinate, giorno, attività totale, serie completate, cinque conteggi e le sole anteprime In visione e Preferiti. Il calcolo riusa il criterio di completamento delle statistiche. Le serie iniziate fuori libreria possono contribuire alle statistiche senza entrare nelle raccolte. Si leggono le chiavi in ordine di data e i dati delle anteprime per i primi sette posti, inclusi i pari merito necessari a decidere l’ordine. I pari merito sono elaborati in blocchi da 128 con lo stesso confronto di titolo e identità delle raccolte. La scansione delle chiavi delle serie prosegue per i conteggi. Le schermate di raccolta e le statistiche complete mantengono le API esistenti.

## Metodo

iPhone 11, iOS 18.7.8, arm64, Xcode 26.5 (17F42), Swift 6.3.2, GRDB 7.12.0, macOS 26.7.5 Intel. Copia Debug con bundle di test e firma locale separati, senza widget incorporato o entitlement App Group. Nessuna modifica alla firma del progetto. Il banco di prova preesistente per dispositivo usa copie locali delle risorse e un adattamento temporaneo per trasferire file sintetici fra runner e app nei test di backup. Nessuna modifica nel repository allo schema, alle scritture, alle migrazioni, al backup o alle liste.

Il test temporaneo `AuditTiming.measure` usa un archivio sintetico in memoria, clock e fuso di `HomeFixture`, con preparazione e confronto esclusi dai tempi. Dei 20.000 titoli con ID progressivi, gli ID congrui a 1 modulo 10 sono serie. La serie 1 ha una stagione di 2.000 episodi, le altre 1.999 hanno due episodi. Il primo episodio di ogni serie è visto. I film con ID pari sono visti, gli ID multipli di cinque sono preferiti. Tutti sono membri. I tempi sono differenze di `ProcessInfo.processInfo.systemUptime` intorno a `mediaDetailsSnapshot`, alla somma di `markPreviousEligibleCount` per tutte le righe e alla creazione e prima emissione dell’osservazione della dashboard.

In tutte le prove le raccolte complete hanno confermato 2.000 in visione, 8.000 da vedere, 10.000 visti, 4.000 preferiti e 0 abbandonati. Le due anteprime hanno gli stessi ID nello stesso ordine. Il test di regressione aggiunge 150 serie con date uguali, titoli distinti solo per maiuscole, preferiti senza data, uscita dalla libreria di una serie completata e confronto con i totali delle statistiche. La fixture M3.3 copre anche abbandoni, speciali, episodi futuri e stagioni parziali.

## Layout sul simulatore iPad A16

Sul simulatore iPadOS 26.5, in verticale e in inglese, `testDashboardAndEpisodeLayout` è andato in timeout due volte durante lo scorrimento verso S1 E4 con Accessibilità XL. Il secondo tentativo ha usato gli stessi binari del primo. Il campione del thread principale mostrava stime delle altezze della pila lazy SwiftUI. Il campione non permette di attribuire il problema a una specifica revisione.

Ho applicato una correzione locale aggiuntiva in `MediaDetailSeasonsSections.swift`. Con testo accessibile e al massimo dieci stagioni viene usata una `VStack` nativa esterna. Il limite di dieci è una scelta prudenziale per contenere il lavoro iniziale. Per gli altri casi resta la `LazyVStack`. La paginazione interna resta invariata. Sullo stesso simulatore il medesimo test è passato due volte consecutive in 282,326 s e 228,321 s senza modificare gesti o timeout. La prova copre la fixture di tre stagioni, non permette di escludere un blocco con più di dieci stagioni a testo accessibile.

| Schermata | Testo normale | Accessibilità XL |
| --- | --- | --- |
| Dashboard | [Schede affiancate](iPad-Dashboard-L.png) | [Schede verticali](iPad-Dashboard-AccessibilityXL.png) |
| Stagione | [Episodi e azioni](iPad-Episodes-L.png) | [Episodi e azioni](iPad-Episodes-AccessibilityXL.png) |

Ho controllato le immagini del primo passaggio riuscito. Le percentuali 38% e 62% sono leggibili e coincidono con il valore di accessibilità. La riga dell’episodio futuro mantiene menu e pulsante di stato. I titoli nascosti non sono esposti nelle etichette del test. I controlli misurano almeno 44 × 44 pt. L’avviso sul token TMDB è previsto nella fixture senza credenziali.

## Suite complete su iPhone 11

Prima esecuzione, con le ottimizzazioni e prima della correzione aggiuntiva del layout. Swift Testing ha superato 281 test in 48 suite, con 1 benchmark opt-in saltato e 0 fallimenti in 21,462 s. UI ha superato 50 test su 51 in 1.549,157 s. Xcode non è riuscito a creare sul dispositivo la cartella dei profili di esecuzione prima del lancio in `testMidnightTabs`. La suite ha continuato sugli altri test. Riepilogo `full12.xcresult` con 331 superati, 1 saltato e 1 fallito.

**Esecuzione finale con la correzione di layout.** Build Debug riuscita. Suite Swift completa in 21,344 s con 281 superati, 1 benchmark facoltativo saltato e 0 fallimenti. Suite UI completa con 51 su 51 superati in 1.481,807 s, inclusi `testMidnightTabs`, scorrimento rapido, testo grande e spoiler. Riepilogo `final12.xcresult` con 332 superati su 333, 1 saltato e 0 fallimenti, exit 0. Xcode ha segnalato una raccolta diagnostica devicectl parziale a fine esecuzione. Il riepilogo dei test è completo.

| iPhone 11 | Testo normale | Accessibilità XL |
| --- | --- | --- |
| Dashboard | [Schede affiancate](iPhone11-Dashboard-L.png) | [Schede verticali](iPhone11-Dashboard-AccessibilityXL.png) |
| Stagione | [Episodi e azioni](iPhone11-Episodes-L.png) | [Episodi e azioni](iPhone11-Episodes-AccessibilityXL.png) |

## Comandi

Identificativi personali parametrizzati. Il [benchmark temporaneo](benchmark.md) è stato rimosso dal target di prova prima delle suite complete. Le misure precedono la sola correzione di layout, che non cambia i percorsi dati misurati.

```zsh
D=/private/tmp/bingee-audit-71415-1798148378741
phone=(-project "$D/device/Bingee.xcodeproj" -scheme Bingee -configuration Debug
  -destination "platform=iOS,id=$DEVICE" -derivedDataPath /tmp/b11-debug
  -disableAutomaticPackageResolution -parallel-testing-enabled NO -jobs 3
  DEVELOPMENT_TEAM="$TEAM" BINGEE_BUNDLE_ID_BASE=com.cydoniancitizen.bingee.uitests
  BINGEE_APP_GROUP_ID=group.com.cydoniancitizen.bingee.lab11)
# Prima e dopo, ciascuno sulla versione corrispondente
xcodebuild "${phone[@]}" -only-testing:BingeeTests/AuditTiming test -resultBundlePath "$D/before.xcresult"
xcodebuild "${phone[@]}" -only-testing:BingeeTests/AuditTiming -only-testing:BingeeTests/DetailsAndCollectionsM33Tests test -resultBundlePath "$D/after.xcresult"
# Suite intere, prima full12 e poi final12
xcodebuild "${phone[@]}" -test-timeouts-enabled YES -maximum-test-execution-time-allowance 240 test -resultBundlePath "$D/final12.xcresult"
pad=(-project Bingee.xcodeproj -scheme Bingee -configuration Debug
  -destination "platform=iOS Simulator,id=$PAD" -disableAutomaticPackageResolution
  -parallel-testing-enabled NO -jobs 4 -only-testing:BingeeUITests/BingeeUITests/testDashboardAndEpisodeLayout)
xcodebuild "${pad[@]}" test -resultBundlePath "$D/padBounded.xcresult"
xcodebuild "${pad[@]}" test-without-building -resultBundlePath "$D/padConfirm.xcresult"
xcrun xcresulttool get test-results summary --path "$D/final12.xcresult"
git diff --check
```

Nessun commit per i punti 11 e 12 o per la correzione di layout aggiuntiva. Report ed evidenze locali sotto `docs/`, ignorati da Git.
