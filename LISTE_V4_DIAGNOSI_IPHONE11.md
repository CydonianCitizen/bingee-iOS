# Diagnosi dei fallimenti su iPhone 11

24 dicembre 2026 · iOS 18.7.8 · Xcode 26.5 · arm64 · Debug

Confronto fra l'app del commit `17c65a9` (fase 1, estratta con `git archive`) e il lavoro di fase 2 non committato. Stesso iPhone e stesso identificatore di sviluppo isolato. Restano le limitazioni di firma, widget e App Group del [report di fase 2](LISTE_V4_FASE2_REPORT.md). Le prove diagnostiche sono selettive e non sostituiscono la suite completa. Durante la diagnosi iniziale tutte le variazioni di codice erano confinate alle copie in /tmp.

## Verifica successiva alla correzione

Il 24 dicembre 2026 la suite completa su iPhone 11 ha superato **47 test UI su 47**. Nel progetto è stata mantenuta la pila lazy delle stagioni e sostituita soltanto quella interna degli episodi paginati. I test ora usano gesti e selettori adeguati ai controlli nativi. La regressione con swipe rapidi ha superato cinque esecuzioni, ognuna con tre cicli e verifica finale di chiusura. Rimane il fallimento unitario delle traduzioni. Il [report aggiornato](LISTE_V4_FASE2_REPORT.md#correzione-dello-scorrimento-e-nuova-suite-su-iphone-11) riporta i dettagli. Le osservazioni seguenti descrivono lo stato precedente alla correzione.

## Esito della diagnosi iniziale

Otto percorsi mirati superati sul codice applicativo della fase 2 con il solo runner adattato, in due esecuzioni. Il blocco durante lo scorrimento rapido delle stagioni resta riproducibile anche sulla fase 1 e richiede indagine separata. Non emerge una regressione attribuibile al backup v4. Nessuna correzione applicata al progetto.

## Risultati indipendenti dalla fase 2

- **Catalogo.** Una lettura JSON del catalogo a `3027d5a`, `17c65a9` e nella working copy restituisce gli stessi insiemi mancanti. Undici chiavi senza voce esplicita né inglese né italiana (`%lld out of 10`, `%lld seasons`, `1`, `10`, `Collapsed`, `Expanded`, `Refresh`, `Refreshing…`, `Season progress`, `Shows or hides this season’s episodes`, `·`). Altre due senza italiano (`%lld of %lld watched`, `Movies %lld%%, TV Series %lld%%`). Il test controlla la presenza delle voci anche per i simboli. Le quattro nuove chiavi della fase 2 sono complete.
- **Firma.** PackagingM8Tests.swift richiede che il file di progetto non contenga `DEVELOPMENT_TEAM`. Ne contiene quattro occorrenze. Test compilato solo sul simulatore. Una modifica alla configurazione condivisa richiede di verificare la firma locale di app e widget.
- **Rotazione.** Test di landscape su iPhone configurato solo per portrait in Debug e Release. Il progetto permette landscape su iPad. Verificare su iPad e differenziare il test per orientamenti supportati.
- **Indietro.** Su iOS 18 il pulsante nativo osservato porta l'etichetta della schermata precedente e un identificatore vuoto. Nel [primo confronto](LISTE_V4_FASE2_REPORT.md) 14 test su 16 passano cercando il pulsante iniziale della barra e verificandone la posizione. Gli altri due raggiungono un errore successivo. Questo selettore è diagnostico, richiede una verifica della destinazione e del verso di lettura prima di adottarlo nella suite.

## Fase 1 sullo stesso telefono

In `/tmp/b11diag.log` la suite mirata esegue otto metodi con il selettore Indietro diagnostico e stampe della gerarchia di accessibilità. M33Details passa in 100,879 s. Falliscono M33Spoilers, M52Statistics, M53Insights, M63NotificationSettings, M74Cold, M74DestinationWaits e M74SeasonCards. Quest'ultimo viene chiuso dal timeout di 120 s dopo il primo swipe sulle stagioni.

**Blocco da trattare con priorità.** Il campionamento del thread principale dell'app durante M74SeasonCards in fase 1 indica 4,995 s di CPU e 421 campioni su 422 dentro il rendering SwiftUI. In fase 2 M33Details ha mostrato 5,001 s e 430 campioni su 430 nello stesso percorso. Entrambi includono la stima delle dimensioni di LazyVStack. La traccia indica lavoro di layout durante lo scorrimento. Non dimostra da sola quale vista lo provochi. M33Details è intermittente fra le prove. Il timeout impedisce di raggiungere la verifica dell'episodio speciale che falliva sul simulatore.

## Controprove mirate

La prima variante della fase 2 (`/tmp/b11probe.log`) cambia solo il layout interno della pagina di episodi da LazyVStack a VStack nell'app. Conserva la pila esterna delle stagioni e la paginazione iniziale di 30 episodi. I cambiamenti ai gesti e alle verifiche sono nel solo runner. Sei test passano su otto.

| Caso | Osservazione e controprova |
|---|---|
| M33SpoilersAndLargeDynamicType | La griglia con testo accessibile genera una colonna. Watch Later inizia già a y 817,5 su 896 punti, Watched non è ancora materializzato. Scorrendo prima di cercare Watched, tornando alla serie e aprendo la stagione solo se chiusa, passano anche le verifiche di oscuramento degli spoiler. |
| M52Statistics | Lo scorrimento ripetuto verso il basso nel contenuto oltrepassa il totale e arriva al radar dei generi. Trascinamenti da 170 punti sulla lista con verifica intermedia ritrovano il totale atteso di 51 minuti. Il test supera tutte e quattro le configurazioni. |
| M53Insights | Dopo Movies il tocco sul menu ottiene un punto non valido (-1, -1). Series è presente nel primo menu, ma il secondo menu non si apre. Attendere la chiusura del precedente, il ritorno dell'interattività e la presenza dell'opzione fa passare il percorso completo. |
| M63NotificationSettings | Su questo iPhone la riga va da x 20 a 394 e il controllo nativo da 325 a 376. Il punto fisso x 374 è vicino al bordo. Dopo il gesto originale il valore resta 0. Toccando il controllo figlio passa a 1 e funziona l'autorizzazione provvisoria simulata. Il successivo gesto a coordinate sul filtro film riproduce il problema. |
| M74ColdSystemDestinationFromBackgroundLaunch | Il test termina l'app che aveva saltato l'onboarding con argomenti e preferenze temporanee. La riapertura di sistema dall'URL avvia un nuovo processo con un altro archivio. Rilevato e completato l'onboarding della copia isolata, si apre Watching. Per una prova a freddo ripetibile serve preparare lo stato persistente di test. |
| M74DestinationWaitsForOnboarding e M74WarmSystemDestinationsEnglish | Il primo dump dopo l'onboarding mostra la barra Search, il tab selezionato e il pulsante search.manage_credentials. Entrambi i test passano verificando la barra Search al posto del vecchio identificatore search.toolbar.credentials. |
| M74SeasonCardsAndProgressActions | Con la sola pila interna modificata, la prima stagione diventa accessibile senza blocco. Il test legge subito il valore di una seconda stagione che non figura nella gerarchia. Esito negativo dopo 15,725 s. |

### Seconda variante e ripristino del codice app

La seconda prova (`/tmp/b11probeb.log`) tocca anche l'interruttore figlio dei film. M63NotificationSettings supera l'intero percorso in 26,011 s. Nella stessa build sono state rese entrambe le pile non lazy a fini diagnostici. M74 trova così la seconda stagione e l'episodio speciale Behind the Compass (y 984,3, sotto lo schermo da 896 punti) e modifica lo stato dell'episodio. Fallisce poi il tocco sul menu della stagione, ormai sopra l'area visibile. Il metodo originale scrollUntilVisible scorre in una sola direzione. Non propongo di rendere entrambe le pile eager in produzione. Questo esperimento non misura il costo su serie grandi.

Ho ripristinato il sorgente originale della fase 2 e verificato l'uguaglianza con `diff -qr Bingee /tmp/b11diag/Bingee`. Nella terza prova (`/tmp/b11probec.log`) il solo runner scorre di 215 punti alla volta in entrambe le direzioni, controlla il riquadro di ogni elemento e raggiunge anche la seconda stagione e l'episodio speciale prima di verificarli. **M74SeasonCardsAndProgressActions passa in 52,670 s**, incluse le modifiche a episodio e stagione e l'ultima riga sopra la barra dei tab. La prova verifica il percorso funzionale e lascia aperto il blocco con swipe rapido.

### Conferma finale

Con la stessa build della terza prova, `test-without-building` ha superato gli altri sette test su sette in 187,116 s, exit 0 (`/tmp/b11confirm.log`). M33SpoilersAndLargeDynamicType, M52Statistics, M53Insights, M63NotificationSettings e i tre test M74 sulle destinazioni sono passati. In questo giro l'avvio a freddo ha trovato già completato l'onboarding persistente della copia di test. Non è stato toccato l'archivio di un'app personale.

**Limiti e priorità.** Mantenere una regressione separata con scorrimento rapido, acquisire una traccia con Instruments e verificare una modifica di layout su serie grandi e con Dynamic Type prima di adottarla. Correggere separatamente i selettori e la preparazione dello stato del runner. Restano da verificare la rotazione su iPad, il comportamento sul simulatore dopo gli adattamenti e la suite completa dopo eventuali modifiche. I casi mirati non sono una nuova baseline. Nessuna fase 3, modifica Android o operazione di commit.

### Comandi e ambiente

Comandi parametrizzati eseguiti nelle copie temporanee, con scheme limitato alla UI. I test sono stati selezionati con un argomento per metodo. Usare il nome completo dopo il prefisso test. Gli script e i log in /tmp sono locali ed effimeri, non sono inclusi nella repository.

```sh
git archive 17c65a9 Bingee | tar -xf - -C /tmp/b11diag
common=(-project /tmp/b11diag/Bingee.xcodeproj -scheme Bingee -destination "platform=iOS,id=$DEVICE" -derivedDataPath /tmp/b11-debug -disableAutomaticPackageResolution -parallel-testing-enabled NO DEVELOPMENT_TEAM="$TEAM" BINGEE_BUNDLE_ID_BASE=com.cydoniancitizen.bingee.uitests BINGEE_APP_GROUP_ID=group.com.cydoniancitizen.bingee.lab11 -test-timeouts-enabled YES -maximum-test-execution-time-allowance 120)
xcodebuild "${common[@]}" -only-testing:BingeeUITests/BingeeUITests/testM74SeasonCardsAndProgressActions test
xcrun xcresulttool export attachments --only-failures --path "$RESULT" --output-path "$ATTACHMENTS"
```
