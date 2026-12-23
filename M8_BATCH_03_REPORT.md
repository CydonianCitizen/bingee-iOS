# M8 · Report di remediation Batch 03

19 dicembre 2026 · Bingee iOS · **NO-GO per il rilascio**

Le build Debug e Release sono riuscite. Le due esecuzioni complete su iPhone hanno superato tutti i test unitari. Nella seconda è fallito un solo test UI, poi superato isolatamente dopo la correzione. L’ultima esecuzione completa è stata interrotta su richiesta del proprietario. **A2-F06 resta aperto.**

## Interventi

| Finding | Modifica | Riscontro |
|---|---|---|
| A1-F16, A3-F09 | Eliminata la chiave vuota generata dai titoli dei dialoghi inattivi in MediaDetailView e CollectionDetailView. Tradotta anche la voce di debug “Export test backup”. | La sincronizzazione con xcstringstool conserva 618 chiavi con traduzioni EN e IT in entrambe le configurazioni. LocalizationAndAccessibilityM35Tests invariato e superato. |
| A1-F07 | SwiftUI e Quick Actions applicano la lingua salvata fin dalla prima osservazione, incluso l’inglese su sistema italiano. | Verificati entrambi gli abbinamenti tra lingua salvata e sistema, i titoli delle azioni rapide dopo il ripristino e il passaggio da italiano a inglese prima dell’esportazione. |
| A2-F06, M7.10 | Sostituiti i tap posizionali con identificatori, verificata la visibilità prima dello scorrimento e distinto il totale mensile da quello complessivo. | Giugno 2025 verificato sullo store e su entrambi i simulatori. La fixture con orologio fisso al 14 dicembre 2026, ore 12 UTC, contiene un episodio da 51 minuti e nessun film nel mese. Calcolo invariato. |

## Risultati delle esecuzioni

| Esecuzione | Esito |
|---|---|
| iPhone 17, prima suite completa | 288/288 unitari e 36/38 UI. Falliti Statistics e Centro notifiche in italiano con testo XL. |
| iPad A16, verifiche mirate | Primo avvio del runner interrotto per timeout di accessibilità prima dei test. Poi 5/6. Statistics superato separatamente dopo la correzione dell’asserzione sull’etichetta combinata. |
| iPhone 17, seconda suite completa | 288/288 unitari in 50 suite, inclusi Backup e CONF-F. 37/38 UI. Superati Statistics, Centro notifiche e ripristino. Fallito testPolishAppearance. |
| iPhone 17, testPolishAppearance | Prima correzione insufficiente. Dopo la calibrazione del trascinamento sul valore effettivo dello slider, 1/1 in 316,380 s. |
| iPhone 17, ultima suite | Interrotta durante i test unitari su richiesta del proprietario. Nessun risultato complessivo. |

## Limiti e verifiche aperte

- Manca un’esecuzione completa senza errori sulla revisione finale. Lo slider usa un trascinamento di riserva calibrato su iPhone 17. Resta da verificarlo su iPad.
- I test di avvio usano database isolati in memoria. Restano da verificare il riavvio sullo stesso archivio persistente e il menu Quick Actions su dispositivo fisico.
- Il ripristino ha superato i test con attesa massima di 60 secondi. La causa della latenza resta da accertare.
- Restano aperti i vincoli di rilascio già registrati. Batch 01 e 02 preservati. Nessun intervento sui batch successivi, commit o push.

## Tracciabilità

Base Git `2735004` con modifiche locali. Impronta finale di `git -c core.filemode=false diff -- Bingee BingeeTests BingeeUITests | shasum` pari a `bda11c88a345bce7cfec2bc8cddc5ffbb5b2e1de`. L’impronta esclude i file non tracciati.

macOS 26.7.3 Intel, Xcode 26.5 (17F42), GRDB 7.12.0, simulatori iOS/iPadOS 26.5. [Comandi ed evidenze](M8_REMEDIATION.md#batch-03-evidence--2026-12-19) · [Piano di implementazione](IMPLEMENTATION_PLAN.md#m8-remediation-batch-03--2026-12-19).
