# Bingee iOS · Audit 7, 14 e 15

24 dicembre 2026 · Revisione `3175e5f89fd11408ad765c0bf0acfe663ac939d2` con modifiche locali. Nessun commit.

## Riscontro prima delle modifiche

| Punto | Problema confermato | Correzione |
| --- | --- | --- |
| 7 | La dashboard usava font in punti e due schede affiancate anche con testo accessibile. Durate e titoli avevano un limite di una riga e le durate si riducevano fino al 75%. | Stili semantici SwiftUI con i pesi esistenti. A dimensioni di accessibilità, il riepilogo, le quote e i conteggi della libreria passano in verticale. |
| 14 | L’immagine da 112 × 63 pt, i metadati, il menu e il pulsante di stato si contendevano una sola riga. | `ViewThatFits` consente di disporre immagine e testo in verticale. Con testo accessibile anche le azioni passano sotto. Restano i controlli nativi, le etichette e la protezione spoiler. Restano invariati la pila lazy delle stagioni, la pila ordinaria degli episodi e le pagine di 30 episodi. |
| 15 | Per 15 minuti di film e 105 di serie gli arrotondamenti separati davano 13% e 88%. | Si arrotonda la quota film e si calcola il complemento per le serie. Il risultato è 13% e 87%. Con zero minuti entrambe le quote valgono zero. Le schede e il valore accessibile del grafico leggono la stessa coppia. |

## Ambiente

Mac Intel x86_64, macOS 26.7.5 (25G450), Xcode 26.5 (17F42), Swift 6.3.2, GRDB 7.12.0. Scheme `Bingee`, configurazione Debug, deployment target 17.0.

- Build del progetto originale per simulatore iOS con widget. Verifica UI iPad interrotta su richiesta del proprietario, esclusa dagli esiti.
- iPhone 11 fisico con iOS 18.7.8, copia di test arm64 separata, firma locale, senza incorporare widget o entitlement App Group. I sorgenti dell’app e dei test UI sono identici a quelli di lavoro. Per i test Swift che leggono file del Mac, la copia usa le stesse risorse nella sandbox del dispositivo.
- Percorso UI con dati sintetici offline M3.3, tema chiaro e lingua inglese. La ripartizione delle durate note della fixture è 118 minuti di film e 191 di serie. Il caso 15 e 105 è isolato nel test Swift `dashboardWatchTimePercentagesRoundOnlyOnce`.

## Risultati su iPhone 11

| Verifica | Esito |
| --- | --- |
| Build Debug | Progetto originale compilato per simulatore, build di test arm64 installata su iPhone 11 |
| Swift Testing | 280 superati su 281 in 48 suite, 1 benchmark facoltativo `limitProfile` saltato, 0 fallimenti. Durata 21,174 s |
| UI mirata | 4 su 4 superati in 203,249 s. La suite UI completa non è stata eseguita |
| `testDashboardAndEpisodeLayout` | 88,383 s. Con L e Accessibilità XL le schede e il valore accessibile del grafico indicano 38% e 62%. Verificate posizione delle schede, etichette, stato futuro e dimensioni minime di 44 × 44 pt per link, menu e pulsante |
| `testFastScrollingExpandedSeason` | 31,017 s. Tre cicli di scorrimento su e giù con stagione espansa e chiusura finale senza blocco |
| `testM33SpoilersAndLargeDynamicType` | 34,167 s. Apertura episodio con titolo e trama nascosti, anche nella gerarchia di accessibilità |
| `testM74SeasonCardsAndProgressActions` | 49,682 s. Espansione, speciali, modifica dello stato di episodio e stagione, controllo dell’ultimo episodio rispetto alla barra delle schede |

La verifica VoiceOver riguarda i dati esposti tramite XCTest. L’audio di VoiceOver non è stato ascoltato. La build dei test ha emesso un avviso di Xcode sull’estrazione dei metadati senza dipendenza da AppIntents. Il riepilogo di `phone.xcresult` riporta 284 superati, 1 saltato e 0 fallimenti.

Dopo la prima esecuzione ho aggiunto al solo test UI un controllo che porta in vista il menu dell’ultimo episodio e ne verifica la raggiungibilità. Ripetizione superata in 95,233 s su iPhone 11, con entrambe le taglie di testo. La schermata degli episodi con Accessibilità XL proviene da questa ripetizione. Le altre tre provengono da `phone.xcresult`. Ho controllato le quattro immagini. Le due quote sono leggibili per intero e le azioni dell’episodio futuro restano visibili sopra la barra dei tab.

## Schermate originali su iPhone 11

| Schermata | Testo normale | Accessibilità XL |
| --- | --- | --- |
| Dashboard | [Schede affiancate](iPhone11-Dashboard-L.png) | [Schede in verticale](iPhone11-Dashboard-AccessibilityXL.png) |
| Episodi | [Stagione espansa](iPhone11-Episodes-L.png) | [Episodio con spoiler nascosto](iPhone11-Episodes-AccessibilityXL.png) |

Il tempo incompleto segnalato nella dashboard dipende da un episodio sintetico privo di durata. L’avviso TMDB è previsto nella prova offline senza credenziali.

## Comandi di verifica

Nei comandi seguenti `D` indica la directory temporanea locale delle prove. Dispositivo e team di firma sono parametrizzati. Il progetto temporaneo riusa la configurazione per iPhone descritta in `LISTE_V4_FASE3_REPORT.md` con i sorgenti correnti e i soli adattamenti di lettura file nei test Swift.

```sh
D=/private/tmp/bingee-audit-71415-1798148378741
xcodebuild -project Bingee.xcodeproj -scheme Bingee -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 11,OS=26.5' \
  -disableAutomaticPackageResolution -parallel-testing-enabled NO -jobs 4 \
  build -resultBundlePath "$D/build.xcresult"
xcodebuild -project "$D/device/Bingee.xcodeproj" -scheme Bingee -configuration Debug \
  -destination "platform=iOS,id=$DEVICE" -derivedDataPath /tmp/b11-debug \
  -disableAutomaticPackageResolution -parallel-testing-enabled NO -jobs 3 \
  DEVELOPMENT_TEAM="$TEAM" BINGEE_BUNDLE_ID_BASE=com.cydoniancitizen.bingee.uitests \
  BINGEE_APP_GROUP_ID=group.com.cydoniancitizen.bingee.lab11 \
  -only-testing:BingeeTests \
  -only-testing:BingeeUITests/BingeeUITests/testDashboardAndEpisodeLayout \
  -only-testing:BingeeUITests/BingeeUITests/testFastScrollingExpandedSeason \
  -only-testing:BingeeUITests/BingeeUITests/testM33SpoilersAndLargeDynamicType \
  -only-testing:BingeeUITests/BingeeUITests/testM74SeasonCardsAndProgressActions \
  test -resultBundlePath "$D/phone.xcresult"
xcrun xcresulttool get test-results summary --path "$D/phone.xcresult"
xcrun xcresulttool export attachments --path "$D/phone.xcresult" --output-path "$D/phone-attachments"
# Ripetizione con le stesse opzioni di firma e destinazione
xcodebuild -project "$D/device/Bingee.xcodeproj" -scheme Bingee -configuration Debug \
  -destination "platform=iOS,id=$DEVICE" -derivedDataPath /tmp/b11-debug \
  -disableAutomaticPackageResolution -parallel-testing-enabled NO -jobs 3 \
  DEVELOPMENT_TEAM="$TEAM" BINGEE_BUNDLE_ID_BASE=com.cydoniancitizen.bingee.uitests \
  BINGEE_APP_GROUP_ID=group.com.cydoniancitizen.bingee.lab11 \
  -only-testing:BingeeUITests/BingeeUITests/testDashboardAndEpisodeLayout \
  test -resultBundlePath "$D/layout.xcresult"
xcrun xcresulttool export attachments --path "$D/layout.xcresult" --output-path "$D/layout-attachments"
git diff --check
```

Controllo finale superato. Nessuna modifica a database, backup, liste o dipendenze. Report e schermate sono locali nella directory `docs/` ignorata da Git.
