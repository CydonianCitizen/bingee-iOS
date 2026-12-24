# Contratto del backup Bingee per iOS

Impostazioni e primo avvio accettano **solo JSON Bingee v4**. Il file è un documento UTF-8 con `formatId` uguale a `bingee-backup`, `schemaVersion` intero uguale a 4, `exportedAt` in UTC e gli array `movies` e `series`. Il lettore rifiuta versioni diverse da 4 prima della sostituzione. Il limite complessivo è 128 MiB inclusi.

## Dati trasferiti

Il file conserva raccolta, progressi ed episodi visti, valutazioni, preferiti, abbandoni e liste personali. L’export scrive sempre `lists`. Le liste mantengono identità, nome e ordine, comprese le liste vuote. Ogni voce conserva la posizione e fa riferimento a un film o a una serie del file. Un titolo presente solo in una lista resta fuori dalla libreria finché manca `addedAt`.

## Ripristino

L’app valida il documento e mostra in anteprima i conteggi locali e in ingresso. Dopo conferma, il ripristino sostituisce raccolta e liste in una sola transazione. Una lista locale assente dal file viene eliminata, anche se vuota. Se manca `lists`, il risultato equivale a `lists: []`. Annullare prima della conferma conserva i dati locali.

Preferenze e credenziali restano sul dispositivo. Tema, lingua, protezione spoiler, dimensione del testo, modalità di visualizzazione, impostazioni delle notifiche e token TMDB restano esclusi dal file. Eventuali campi sconosciuti come `preferences` vengono controllati entro i limiti del parser e ignorati al ripristino.

## Riferimenti

- [Campi, ordine, limiti e validazione del formato](LISTE_E_BACKUP_V4.md#3-contratto-del-formato--bingee-backup-v4)
- [Codec e limiti Swift](Bingee/Data/Backup/BackupV4Codec.swift)
- [Ripristino transazionale](Bingee/Data/Backup/BackupV4RestoreService.swift)
- [Esempi e prove di compatibilità](BingeeTests/Backup)

Il pacchetto di bootstrap conserva il profilo Android storico per riprodurre le verifiche di origine. Questo contratto descrive il comportamento attuale del prodotto iOS. Per trasferire dati da un’altra app occorre un file conforme a questo profilo, comprese le liste da conservare.
