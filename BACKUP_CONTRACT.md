# Contratto del backup Bingee per iOS

Nell’interfaccia il backup si chiama **Bingee v1**. La versione visibile è indipendente dalla versione tecnica dello schema JSON. Le copertine delle liste sono ricavate dai titoli in ordine manuale e non vengono esportate. Per ordinare le anteprime, il dispositivo conserva localmente la revisione dell’ultima modifica di ciascuna lista. Dopo il ripristino le anteprime seguono l’ordine delle liste nel file finché non vengono modificate.

Impostazioni e primo avvio accettano **solo JSON Bingee v4**. Il file è un documento UTF-8 con `formatId` uguale a `bingee-backup`, `schemaVersion` intero uguale a 4, `exportedAt` in UTC e gli array `movies` e `series`. Il lettore controlla formato e versione prima dei titoli, in qualunque punto del file si trovino, e rifiuta versioni diverse da 4 prima della sostituzione. Il limite complessivo è 128 MiB inclusi.

## Dati trasferiti

Il file conserva raccolta, progressi ed episodi visti, valutazioni, preferiti, abbandoni e liste personali. L’export scrive sempre `lists`. Le liste mantengono identità, nome e ordine, comprese le liste vuote. Ogni voce conserva la posizione e fa riferimento a un film o a una serie del file. Un titolo presente solo in una lista resta fuori dalla libreria finché manca `addedAt`.

## Backup automatico

È facoltativo e spento finché l’utente non lo attiva. Salva lo stesso file JSON v4 nella cartella Documenti dell’app, ogni giorno, ogni settimana oppure ogni 30 giorni, quando l’app torna in primo piano. Restano le ultime 5 copie, visibili in File e incluse nel backup del dispositivo. Le liste personali, anche vuote, vengono salvate. Solo un archivio senza titoli e senza liste salta la copia. La rotazione elimina esclusivamente le copie contrassegnate dall’app. Le copie precedenti prive del contrassegno restano disponibili per il recupero. Disattivare il backup interrompe anche la copia in preparazione.

## Ripristino

L’app valida il documento e mostra in anteprima i conteggi locali e in ingresso. Dopo conferma, il ripristino sostituisce raccolta e liste in una sola transazione. Una lista locale assente dal file viene eliminata, anche se vuota. Se manca `lists`, il risultato equivale a `lists: []`. Annullare prima della conferma conserva i dati locali.

Il file non indica quali visioni hanno prodotto il completamento di una serie. Un completamento ripristinato resta quindi anche se si tolgono episodi visti, finché la persona non sceglie **Rimuovi completamento** ([D-10](DECISIONS.md)).

Preferenze e credenziali restano sul dispositivo. Tema, lingua, protezione spoiler, dimensione del testo, modalità di visualizzazione, impostazioni delle notifiche e token TMDB restano esclusi dal file. Eventuali campi sconosciuti come `preferences` vengono controllati entro i limiti del parser e ignorati al ripristino.

## Riferimenti

- [Campi, ordine, limiti e validazione del formato](LISTE_E_BACKUP_V4.md#3-contratto-del-formato--bingee-backup-v4)
- [Codec e limiti Swift](Bingee/Data/Backup/BackupV4Codec.swift)
- [Ripristino transazionale](Bingee/Data/Backup/BackupV4RestoreService.swift)
- [Esempi e prove di compatibilità](BingeeTests/Backup)

Il pacchetto di bootstrap conserva il profilo Android storico per riprodurre le verifiche di origine. Questo contratto descrive il comportamento attuale del prodotto iOS. Per trasferire dati da un’altra app occorre un file conforme a questo profilo, comprese le liste da conservare.
