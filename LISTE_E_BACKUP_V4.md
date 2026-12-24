# Liste personali e backup Bingee v4
**Profilo iOS vigente** · [Contratto del backup](BACKUP_CONTRACT.md). Import ed export accettano solo Bingee JSON v4. Le liste personali sono incluse, anche se vuote. Preferenze e credenziali restano locali. Il ripristino sostituisce raccolta e liste dopo conferma. La sezione 3 descrive il formato. Le analisi iniziali, il piano Android e le decisioni di rilascio documentano il contesto storico.

Una lista è una sequenza nominata di film e serie. L'ordine delle liste e quello dei titoli sono due scelte indipendenti dell'utente. Il backup descrive ogni titolo una volta sola. Una voce in lista è un dato personale sufficiente per conservarlo. **Solo la presenza di `addedAt` significa appartenenza alla libreria.**

## 1. Riscontri storici prima dell’implementazione delle liste

Ispezione statica con `git status --short --branch`, `git rev-parse HEAD`, `rg`, `sed` e lettura dei file pubblici Android tramite GitHub (albero Git e sorgenti raw). iOS `main` a `2ee002faa785a08a859271879d127e47ded136ba`, Swift 6, GRDB, iOS/iPadOS 17+. Il file locale non tracciato `BingeeTests/Backup/BackupV4BaselineTests.swift` preesisteva e non costituisce un risultato di test. Android verificato a [8f5d301](https://github.com/CydonianCitizen/bingee/tree/8f5d30128e8fa43f82b7c43d70b176d04716088e), successivo riferimento di lavoro rispetto a `576a1d6` citato nel [piano iOS](IMPLEMENTATION_PLAN.md). Nessuna esecuzione delle app o certificazione di parità.

| Tema | Evidenza attuale | Cambiamento richiesto |
|---|---|---|
| Versione e limiti | Il percorso app in [BackupRestoreService](Bingee/Data/Backup/BackupRestoreService.swift) tenta un secondo decoder dopo errori v4. Il profilo attuale ammette fino a 512 MiB. | Solo v4. Eliminare dal prodotto decoder alternativi, fallback, writer, regole, fixture e suite dedicate ad altre versioni. Conservare le funzioni condivise utili a v4. Allineare limiti, messaggi e test al §3. |
| Profilo personale | [Codec Swift](Bingee/Data/Backup/BackupV4Codec.swift) e [contratto Android](https://github.com/CydonianCitizen/bingee/blob/8f5d30128e8fa43f82b7c43d70b176d04716088e/docs/backup-format-v4.md) prevedono `movies` e `series`, niente liste. Entrambi respingono un titolo privo di fatti diretti o episodi visti. [Restore app](Bingee/Data/Backup/BackupRestoreService.swift) preserva le preferenze. | Validare l'ammissibilità dopo la risoluzione di tutte le liste. Mantenere le preferenze locali. |
| Precisione | [Writer su file](Bingee/Data/Backup/BackupExportService.swift) riduce il giorno all'anno. [Restore Swift](Bingee/Data/Backup/BackupV4RestoreService.swift) crea il 1° gennaio per entrambi i tipi. [BackupDataStore.kt](https://github.com/CydonianCitizen/bingee/blob/8f5d30128e8fa43f82b7c43d70b176d04716088e/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupDataStore.kt) ripristina `releaseDate=null` e `releaseYear=year`, esporta solo `year`. | Aggiungere la data completa al wire e la precisione annuale al DB iOS. |
| Ordine | Swift in memoria segue gli array, su file ordina numericamente per primario, alias e coordinate. [PortableSnapshotDao.kt](https://github.com/CydonianCitizen/bingee/blob/8f5d30128e8fa43f82b7c43d70b176d04716088e/app/src/main/java/com/cydoniancitizen/bingee/data/library/local/PortableSnapshotDao.kt) pagina per ID locale, riferimenti per ruolo e valore numerico. | Stessa serializzazione canonica per tutti i writer. Cambiare anche la paginazione Android, ordinare il solo lotto non basta. |

## 2. Piano di implementazione della persistenza e delle operazioni

### Schema logico e vincoli SQLite

Partire da [PortableSchema](Bingee/Data/Persistence/PortableSchema.swift). Tabelle nuove `STRICT`, chiavi esterne attive su ogni connessione. Le colonne sono obbligatorie salvo indicazione. Le posizioni sono interi a base zero.

| Relazione | Colonne e vincoli |
|---|---|
| `custom_lists` | `id TEXT PRIMARY KEY NOT NULL COLLATE BINARY` UUID canonico del §3, stabile anche dopo restore. `name BLOB` UTF-8 esatto, lunghezza 1…360 byte, con ulteriore validazione del nome nel dominio. `position INTEGER UNIQUE CHECK(position >= 0)`. |
| `custom_list_items` | `list_id TEXT REFERENCES custom_lists(id) ON DELETE CASCADE`, `media_id INTEGER REFERENCES media(id) ON DELETE RESTRICT`, `position INTEGER CHECK(position >= 0)`. PK composta `(list_id,media_id)`, UNIQUE `(list_id,position)`. Indice inverso `(media_id,list_id)`. |
| `media` | Conservare `release_day` nullable in giorni dal 1970-01-01. Aggiungere `release_year INTEGER` nullable con CHECK `release_year IS NULL OR (release_day IS NULL AND release_year BETWEEN 1 AND 9999)`. Entrambi assenti = ignota. Anno di una data completa derivato nel calendario civile. |


Riutilizzare `media.id`, `media_aliases` (un primario obbligatorio per titolo esportato, unico per indice parziale), `library_membership` e le tabelle dei fatti. Nessuna FK verso la libreria. Vincoli UUID, UTF-8, limiti aggregati, densità delle posizioni e presenza del primario verificati anche prima del commit. Le versioni del DB locale sono indipendenti dalla versione del backup.

- Creazione in coda con UUID casuale v4, anche vuota. Rinomina conserva identità e ordine. Nomi uguali ammessi. Aggiunta in coda o alla posizione richiesta, risolvendo prima il primario o alias qualificato. Se manca il titolo, salvarne identità e scheda minima nella stessa transazione. Una seconda aggiunta locale segnala «già presente» senza spostarlo.
- Per spostare o rimuovere, verificare revisione e destinazione, spostare temporaneamente le posizioni interessate oltre il massimo corrente, poi assegnare gli indici finali contigui. Stessa operazione per le liste. Una transazione per gesto, una revisione per modifica effettiva, pubblicazione dopo commit. Bloccare al superamento dei limiti strutturali.
- Eliminare una lista cancella le sue voci. Togliere un titolo dalla libreria conserva le liste e viceversa. Estendere [pruneDisposableCacheMedia](Bingee/Data/Persistence/PortableStore.swift) e ogni pulizia con l'assenza di voci come condizione necessaria. Dopo l'ultimo riferimento resta la normale protezione di fatti e `retained_media`. Né conteggi della libreria né notifiche di uscita devono derivare dalla sola lista.
- Export, conteggi, anteprima e controlli d'integrità devono usare la stessa unione di fatti e appartenenze, tramite `EXISTS` per evitare moltiplicazioni. Conservare il titolo locale quando diventa seguito. Aggiornare letture, upsert, snapshot e refresh insieme. Una data TMDB completa verificata può sostituire l'anno, anche correggendolo. Un valore assente o meno preciso non cancella una data certa. Solo un giorno certo alimenta calendario, confronti giornalieri e notifiche. Nessun fallback al primo giorno dell'anno.

### Migrazione iOS

1. In [AppDatabase](Bingee/Data/Persistence/AppDatabase.swift) aggiungere `v2_custom_lists_release_precision` dopo `v1_baseline`. Oggi il controllo iniziale rifiuterebbe il nuovo identificatore. Ammettere solo DB nuovo, insieme storico completo v0…v7 già gestito dal merge, sola baseline, baseline più v2. Bloccare insiemi parziali, versioni future e DB popolati senza registro, senza reset. Conservare il merge esistente e far passare anche l'installazione nuova per le stesse migrazioni.
2. In transazione creare colonne, tabelle vuote e indici. Preservare ID, alias, relazioni, progressi, preferenze, retention e stato di coordinamento. Nessuna lista dedotta da preferiti o libreria.
3. Lasciare intatto ogni `release_day` esistente e inizializzare `release_year` a NULL. Non inferire la precisione dal mese o dal giorno. Per le nuove scritture, compresi restore e refresh, salvare una data completa solo quando disponibile, altrimenti il solo anno noto o entrambi NULL.
4. Verificare conteggi e identità prima/dopo, esclusività anno/giorno, `foreign_key_check` e integrità. Un errore annulla lo step e il relativo registro. Provare riapertura, interruzione, DB attuale, nuovo e futuro, data bisestile e data assente.

## 3. Contratto del formato · Bingee Backup v4

### File e scalari

Un solo file `.json`, `application/json`, UTF-8 valido senza BOM, senza compressione. RFC 8259 rigoroso, un oggetto radice, solo spazi JSON prima e dopo. Rifiutare commenti, virgole finali, token residui, surrogati isolati e chiavi duplicate a ogni livello anche ignoto. Confrontare nomi dopo decodifica degli escape per sequenza esatta di scalari, distinguendo maiuscole e minuscole, senza normalizzazione Unicode. L'ordine delle proprietà in ingresso è libero.

**R** obbligatorio, **O** facoltativo. Ogni proprietà definita rifiuta `null`. Omissione = assenza salvo default esplicito. Array senza elementi nulli. Interi I in token decimale ASCII `0|[1-9][0-9]*`, senza segno, esponente, frazione, virgolette o conversione floating point. B booleano JSON. ID = I in 1…9007199254740991. S stringa, lunghezze dopo decodifica in unità UTF-16. Etichetta = S con almeno uno scalare fuori da U+0009…000D, 001C…0020, 00A0, 1680, 2000…200A, 2028, 2029, 202F, 205F, 3000. Conservare il testo esatto.

C = stringa ASCII `YYYY-MM-DD` gregoriana prolettica valida, anni 0001…9999, bisestili inclusi, senza fuso. T = stringa `YYYY-MM-DDTHH:mm:ss[.f]Z` con stessa data, T/Z letterali maiuscole, ore 00…23, minuti e secondi 00…59, frazione facoltativa di 1…9 cifre ASCII. Conservare secondi e nanosecondi esatti. Nessun confronto con oggi o con `exportedAt` in v4. Nessuna derivazione di una data civile dall'istante.

### Oggetti

| Radice, in ordine di emissione | Tipo | Regola |
|---|---|---|
| `formatId` | R S | esattamente `bingee-backup` |
| `schemaVersion` | R I | esattamente 4 |
| `exportedAt` | R T | istante dell'export |
| `movies` | R array Film | anche vuoto |
| `series` | R array Serie | anche vuoto |
| `lists` | O array Lista | assente equivale a []. Writer finale lo emette sempre |

| Film e Serie | Tipo | Regola |
|---|---|---|
| `tmdbId` | R ID | primario |
| `title` | R etichetta | 1…8192 |
| `tmdbAliases` | O array ID | default [] |
| `releaseDate` | O C | uscita del film o prima messa in onda della serie |
| `year` | O I | 1…9999, solo in assenza di `releaseDate` |
| `addedAt` | O T | assente = fuori libreria |
| `favorite` | O B | default false |
| `favoriteAddedAt` | O T | ammesso solo con `favorite=true`, può restare ignoto |
| `watchedAt` | O T | solo Film, visione |
| `completedAt` | O T | solo Serie, completamento esplicito indipendente dagli episodi |
| `watchedDate` | O C | richiede `watchedAt` per Film o `completedAt` per Serie |
| `abandoned` | O B | solo Serie, default false, true richiede `addedAt` |
| `rating` | O Voto | assente = nessun voto |
| `watchedEpisodes` | O array Episodio | solo Serie, default [] |

Rifiutare campi esclusivi dell'altro tipo. Data e anno insieme sono invalidi anche se concordi. Se l'uscita è ignota omettere entrambi. Una data valida nota va emessa intera, compreso un autentico 1° gennaio. Nessuna data parziale, sentinella o troncamento.

| Oggetto | Campi in ordine di emissione | Vincoli |
|---|---|---|
| Voto | `value` R I, `ratedAt` R T, `updatedAt` O T | 1…10, aggiornamento ≥ creazione, default `ratedAt` |
| Episodio | `tmdbId` R ID, `season` R I, `episode` R I, `watchedAt` R T | stagione 0…2147483647, episodio 1…2147483647. Genitore = serie contenitore |
| Lista | `id` R S, `name` R etichetta, `items` R array Voce | UUID v4 minuscolo ASCII conforme a `[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}` sull'intera stringa. Nome 1…120, esclusi U+0000…001F e 007F…009F. Vuota ammessa |
| Voce | `type` R S, `tmdbId` R ID | `MOVIE` o `SERIES`, riferimento interno al documento |

### Completamento e abbandono

**Sì, possono coesistere.** `completedAt` documenta un completamento passato e `watchedDate` la sua eventuale data civile. `abandoned=true` determina lo stato attuale di una serie in libreria. Per esempio, una persona finisce gli episodi disponibili, poi decide di non seguire la stagione successiva. Lo stato visualizzato è «Abbandonata». Conservare completamento, date ed episodi. Alla ripresa togliere il solo abbandono e ricalcolare lo stato dagli episodi disponibili. Non dedurre la copertura attuale dal timestamp storico. Senza `addedAt` l'abbandono resta invalido.

Questa distinzione segue [DOMAIN-LIB-003 e DOMAIN-PROGRESS-002](ios-bootstrap-v2/specs/DOMAIN.md) e [abandonSeries](Bingee/Data/Persistence/PersonalTrackingStore+SeriesTracking.swift#L406). La fixture esercita intenzionalmente entrambi i fatti.

### Identità e validazione del grafo

Fonte implicita TMDB. Chiave di titolo = (fonte, tipo, ID). Ogni primario e alias occupa una sola chiave nel tipo, indipendentemente dall'ordine. Rifiutare primari ripetuti, alias duplicati, alias uguale al proprio primario o in conflitto con altro titolo. Stesso numero nei due tipi consentito. Mai unire per nome o anno. Gli ID locali non attraversano il wire. L'ID episodio ha spazio separato, unico globale, senza alias. Unica anche la coppia (stagione, episodio) per serie. Ripetizione identica = duplicato, ID con coordinate o genitore diversi e coordinate con ID diversi = conflitto.

Ogni voce deve risolvere esattamente un primario o alias dello stesso tipo nel file. In uscita usare il primario. ID lista univoco nel file. Vietata la ripetizione del titolo risolto nella stessa lista. Consentita tra liste diverse. L'indice nell'array è l'unico ordine, anche per `lists`.

Ogni titolo richiede almeno uno fra appartenenza a una lista, `addedAt`, preferito vero, voto, visione film, completamento serie, abbandono vero o almeno un episodio visto. Verificare a documento completo. Metadati e alias da soli non bastano. Esportare esattamente questa unione, escludendo cache, soli dati tecnici e metadati recuperabili diversi dai campi definiti. Nessuna preferenza, tema, lingua, credenziale o configurazione dispositivo. I dati personali non rappresentabili devono bloccare la consegna con motivo esplicito, senza tagli o rimappature arbitrarie.

### Limiti inclusivi, identici in entrambe le direzioni

| Ambito | Massimo |
|---|---:|
| File, inclusi spazi | 134217728 (128 MiB) byte |
| Film + serie distinti, inclusi quelli solo in lista | 50000 |
| Alias totali | 50000 |
| Episodi visti totali | 1000000 |
| Liste | 1000 |
| Voci per lista | 50000, al massimo una per titolo distinto |
| Voci complessive, contando ogni appartenenza | 100000 |
| Proprietà per oggetto / unità per chiave | 256 / 256 |
| Profondità / nodi per valore ignoto | 16 / 1024 |
| Stringa ignota | 8192 unità UTF-16 |

I limiti si applicano simultaneamente. Con N titoli distinti una lista contiene al massimo N voci. Per raggiungere 100000 voci servono almeno due liste. Verificare durante la lettura, prima di allocazioni proporzionali ai conteggi. Ignorare senza riesportare le proprietà sconosciute su **tutti** gli oggetti, incluse liste, voci ed eventuali preferenze. Validarne sintassi, Unicode, chiavi e limiti. Per ciascuna proprietà ignota il valore parte a profondità 0, ogni figlio aggiunge 1, ogni contenitore o scalare incluso `null` conta un nodo, chiavi escluse. Numeri ignoti seguono la grammatica JSON senza conversione. Un campo ignoto non soddisfa obblighi, non genera fatti e non governa il restore.

### Emissione canonica

Un unico snapshot coerente, validato come in lettura. Ordine dei campi delle tabelle, saltando quelli inapplicabili o assenti. Omettere false, alias ed episodi vuoti e `updatedAt` uguale a `ratedAt`. Conservare gli array radice e `items` anche vuoti. Film e serie per primario numerico crescente, alias numerici crescenti, episodi per stagione poi numero crescente. In ingresso accettare anche altri ordini. Mai riordinare liste o voci per ID o nome.

UTF-8 compatto senza spazi superflui né newline finale. Escape di virgolette e barra inversa, usare `\b`, `\t`, `\n`, `\f`, `\r` e `\u00xx` esadecimale minuscolo per gli altri controlli U+0000…001F. Altri scalari letterali, inclusi slash, U+2028 e U+2029. Frazione di T assente se zero, altrimenti gruppo minimo esatto di 3, 6 o 9 cifre. A parità di contenuto e istante i byte devono coincidere. Scrivere in file privato, pubblicare solo dopo verifica, sincronizzazione e chiusura riuscite.

## 4. Restore v4

1. Acquisire una volta dal provider entro 128 MiB, senza interrogare TMDB. Usare un unico decoder indipendentemente dall’ordine delle proprietà. Con `formatId` corretto, ogni versione intera diversa da 4 dà `UNSUPPORTED_VERSION`. Campo assente o tipo errato dà errore di struttura. Nessun fallback. Conservare il diagnostico specifico degli errori v4.
2. Validare interamente prima della conferma. Indicizzare primari, alias e proprietari degli episodi, conservare gli indici originali degli array. Risolvere le voci dopo la lettura, anche se `lists` precede i titoli. Verificare poi i titoli senza fatti diretti. Nessun recupero dalla libreria precedente, dalla rete o per somiglianza. Rifiuto dell'intero documento con categoria e percorso JSON, senza loggare testi personali.
3. Preparare un piano immutabile monouso. Anteprima con conteggi correnti e in ingresso di titoli, seguiti, soli in lista, liste, voci, episodi e altri fatti. Esplicitare che la sostituzione elimina anche liste locali assenti dal file, comprese quelle vuote, e lascia inalterate preferenze e credenziali. Un backup senza liste ne ripristina zero. Mostrare chiaramente l'azzeramento prima della conferma.
4. Alla conferma ricontrollare identità del DB, generazione, revisione, lingua e integrità del piano sotto lock esclusivo. Piano obsoleto o già usato respinto. In una transazione eliminare prima le liste con cascata, poi eseguire la pulizia del replace esistente. Inserire media, alias e fatti, creando membership **se e solo se** esiste `addedAt` in v4. Collegare gli episodi alla stagione della serie corretta, con ID di raggruppamento locali. Inserire liste e voci traducendo i primari in nuovi ID locali e gli indici in posizioni.
5. Confrontare conteggi e relazioni col piano, verificare FK e ordine, aggiornare revisione e completare il protocollo di generazione. Errore o cancellazione prima del commit comportano rollback integrale. Dopo commit invalidare snapshot e widget, notificare osservatori e rilasciare il piano. Nessuna rilettura dell'URL originale. Annullamento in anteprima senza modifiche.

| Caso | Esito |
|---|---|
| Stesso UUID due volte, anche con contenuto identico | Rifiuto per identità duplicata. Un UUID uguale a quello di una lista locale è invece valido nel replace |
| Stesso nome, UUID diversi | Conservare entrambe nell'ordine dato |
| Stesso titolo due volte nella lista, anche primario più alias | Rifiuto per duplicato dopo risoluzione, nessuna deduplica silenziosa |
| Alias valido usato da solo | Accettare, riesportare il primario conservando l'alias nella scheda |
| Stesso numero per film e serie, o stesso titolo in più liste | Valido. Una scheda per identità e una voce per appartenenza |
| Tipo ignoto, titolo assente o presente solo nell'altro tipo | Rifiuto per struttura o riferimento invalido, anche se disponibile sul dispositivo |
| Titolo senza fatti e senza voce, oppure lista senza `items` | Rifiuto. `items: []` è valido |
| Solo liste vuote con cataloghi vuoti | Valido. Nessuna membership |

**Perimetro.** App non ancora rilasciata. Un solo profilo v4, definitivo con v1.0.0. Un file valido senza `lists` equivale a un file con `lists: []`. Rimangono obbligatori i fatti personali per ogni titolo privo di appartenenze.

## 5. File condiviso · `valid-lists-v4.json`

Il blocco seguente è l'intero file sintetico, formattato per la lettura. Estrarre solo il contenuto del blocco come UTF-8. Stesso input su entrambi i sistemi, senza rete.

```json
{
  "formatId": "bingee-backup",
  "schemaVersion": 4,
  "exportedAt": "2026-12-24T10:00:00.123456789Z",
  "movies": [
    {
      "tmdbId": 42,
      "title": "Orbita sintetica",
      "tmdbAliases": [7, 92],
      "releaseDate": "2024-02-29",
      "addedAt": "2025-01-02T03:04:05Z",
      "favorite": true,
      "favoriteAddedAt": "2025-01-03T03:04:05.001Z",
      "watchedAt": "2025-02-02T01:00:00Z",
      "watchedDate": "2025-02-01",
      "rating": {
        "value": 9,
        "ratedAt": "2025-02-02T01:01:00Z",
        "updatedAt": "2025-02-03T01:01:00Z"
      }
    },
    {
      "tmdbId": 81,
      "title": "Film di prova",
      "year": 1998
    }
  ],
  "series": [
    {
      "tmdbId": 42,
      "title": "Serie conclusa e poi abbandonata Ω",
      "year": 2020,
      "addedAt": "2025-03-01T10:00:00Z",
      "completedAt": "2025-03-03T10:00:00Z",
      "watchedDate": "2025-03-02",
      "abandoned": true,
      "watchedEpisodes": [
        {"tmdbId": 301, "season": 0, "episode": 1, "watchedAt": "2025-03-01T11:00:00.000000001Z"},
        {"tmdbId": 302, "season": 1, "episode": 1, "watchedAt": "2025-03-02T11:00:00Z"}
      ]
    },
    {
      "tmdbId": 93,
      "title": "Primo giorno sintetico",
      "releaseDate": "2026-01-01"
    }
  ],
  "lists": [
    {
      "id": "bbbbbbbb-1111-4000-8000-000000000001",
      "name": "Weekend",
      "items": [
        {"type": "SERIES", "tmdbId": 93},
        {"type": "MOVIE", "tmdbId": 81},
        {"type": "SERIES", "tmdbId": 42},
        {"type": "MOVIE", "tmdbId": 42}
      ]
    },
    {
      "id": "aaaaaaaa-1111-4000-8000-000000000002",
      "name": "Da proporre 🎬",
      "items": [
        {"type": "MOVIE", "tmdbId": 81}
      ]
    },
    {
      "id": "cccccccc-1111-4000-8000-000000000003",
      "name": "Vuota",
      "items": []
    }
  ]
}
```

**Oracolo.** 4 titoli, 2 alias, 2 seguiti (entrambi i 42), 2 esclusivamente in lista (film 81, serie 93), 3 liste, 5 voci, 2 episodi della serie 42, un preferito e un voto. Ordine Weekend → Da proporre 🎬 → Vuota. Film 81 condiviso, una sola riga media. Nessun giorno per 1998 e 2020. Conservare 29 febbraio e 1° gennaio esatti. Tema e credenziali del destinatario invariati. Con clock fissato a `exportedAt` e refresh disabilitato, l'output atteso è il blocco compattato secondo §3.

**Verifica con Python 3.** Dimensioni e SHA-256 calcolati sui byte UTF-8 senza BOM.

| Rappresentazione | Byte | SHA-256 |
|---|---:|---|
| Blocco riportato, con un LF finale | 1838 | `78a173265d6ce54a44977d230be63984591a3208ef015ad901e3d97e7da36048` |
| File canonico compatto, senza LF finale | 1318 | `9b80d92ec350f0dbdb01d080d0426ec74e04cf8e6fe8dc08cb16b1baf341afe9` |

### Verifiche funzionali

Invertire cataloghi e proprietà, anticipare `lists`, sostituire il primario 42 del film nella lista con l'alias 7 e aggiungere campi ignoti validi. L'output canonico deve restare identico. Provare anche un file senza `lists` eliminando le due schede che dipendono solo dalle liste. Il restore deve azzerare le liste dopo conferma. Rifiutare la ripetizione del film 42 tramite alias 7 nella stessa lista, UUID ripetuto, riferimento mancante, giorno e anno insieme, data impossibile, chiave duplicata tramite escape e abbandono senza membership. Per ogni errore verificare DB invariato.

## 6. Dimensioni e memoria

### Un file con tutti i conteggi al massimo

Calcolo verificato con Python 3, serializzando in UTF-8 compatto e sommando le lunghezze in byte. Radice con `movies: []`, 50000 serie con ID 100000…149999, titolo di 40 lettere ASCII, un alias ciascuna da 200000 a 249999, `releaseDate` e `addedAt`. Ogni serie ha 20 episodi della stagione 1, numerati da 1 a 20, ID globali 1000000…1999999. Tutti gli istanti hanno 9 cifre frazionarie. Mille liste con UUID distinti, nome di 20 lettere ASCII. Le prime due contengono ciascuna tutti i 50000 primari una volta sola, le altre 998 sono vuote. Nessun altro campo opzionale.

| Componente | Calcolo, separatori inclusi | Byte |
|---|---:|---:|
| Radice con array vuoti | 127 | 127 |
| Serie con array episodi vuoto | 50000 × 182 + 49999 | 9149999 |
| Contenuto degli array episodi | 50000 × (9 × 86 + 11 × 87 + 19) | 87500000 |
| Liste con array voci vuoto | 1000 × 86 + 999 | 86999 |
| Voci delle due liste | 2 × (50000 × 33 + 49999) | 3399998 |
| **Totale** | **95,50 MiB** | **100137123** |

**Margine di 34080605 byte** rispetto a 128 × 1048576 = 134217728 byte. Questo dimostra che i massimi numerici sono raggiungibili insieme. Non garantisce che ogni combinazione di campi rientri. Con gli stessi dati e titoli di 800 lettere ASCII, ancora entro il limite individuale, si aggiungono 50000 × 760 = 38000000 byte, per un totale di 138137123 byte. Anche spazi, escape e caratteri multibyte incidono. Il limite byte è indipendente e vincolante. Contare i byte effettivi anche durante l'export, interrompere prima della consegna e spiegare lo sforamento senza omettere dati.

### Piano di import iniziale

**Partire dall'attuale percorso iOS in memoria.** [BackupFileCoordinator](Bingee/Features/Settings/BackupFileCoordinator.swift) e [BackupInputReader](Bingee/Data/Backup/BackupInputReader.swift) leggono a blocchi in un unico `Data` con tetto verificato sui byte realmente letti. Ridurre il tetto a 128 MiB. Usare il parser v4 sui byte del buffer senza conversione globale a stringa, albero JSON intermedio o seconda decodifica. Creare direttamente i valori tipizzati. Limitare le collezioni durante il parsing, compreso il totale combinato film e serie. Non preallocare i massimi per un file piccolo.

Usare mappe per tipo e ID verso l'indice del titolo, un insieme globale di ID episodio, coordinate limitate alla serie in lettura e un indicatore per titolo referenziato. Conservare le voci in ordine. Risolvere a fine lettura e liberare buffer e indici temporanei prima dell'anteprima. Trattenere solo il piano immutabile e i conteggi. Alla conferma inserire dal piano con statement riutilizzati nella transazione di replace. Nessun database temporaneo nella prima implementazione.

Il picco include input, testo decodificato, record, capacità extra degli array, indici e memoria del processo. Per ordine di grandezza, 1000000 record da 32 byte ipotetici occupano 30,5 MiB, i soli ID a 8 byte 7,6 MiB e 100000 coppie da 16 byte 1,5 MiB. Con input da 128 MiB sono già circa 168 MiB prima del resto. Misurare dimensioni effettive e picco, senza assumere che 128 MiB di file siano un budget RAM.

### Protocollo di misura e scelta

1. Release su iPhone e iPad fisici, incluso il dispositivo supportato con meno RAM, e Android fisico di fascia bassa. Stessi dati sintetici, seed 42, clock della fixture, UTC, it-IT, provider fake offline. Avvio da Impostazioni e onboarding con DB vuoto e popolato. Un riscaldamento e almeno cinque processi nuovi per scenario.
2. Misurare fixture piccola, profilo da 95,50 MiB sopra, variante con voci distribuite, una serie con un milione di episodi, testi Unicode lunghi e file da 128 MiB esatti ottenuto con spazi JSON finali. Separare stress del testo da quello del buffer. Provare ogni limite +1, errore all'ultima voce, annullamento, disco pieno e rollback.
3. Rilevare baseline, acquisizione, parsing, risoluzione, anteprima dopo 30 s, applicazione, commit e memoria dopo 30 s dal rilascio. Su iOS usare Instruments Allocations e VM Tracker, footprint fisico e RSS. Su Android usare Memory Profiler e `dumpsys meminfo`, PSS/RSS e heap Java/native. Registrare picchi assoluti e delta, memoria disponibile, pressione, tempi mediani e massimi, DB e WAL, revisioni, comandi, ambiente e impronte degli input. Non confrontare direttamente PSS e footprint.
4. Accettare la soluzione semplice se tutti i casi validi completano sul dispositivo minimo con margine di memoria ripetibile, senza terminazioni, avvisi critici, crescita trattenuta tra cicli o alterazioni del grafo. Fissare il margine numerico dopo il primo profilo. Se insufficiente, eliminare prima copie e indici ridondanti. Solo se il buffer domina ancora il picco introdurre parsing incrementale. Solo se piano e indici residenti restano eccessivi passare a staging SQLite privato, indicizzato e cancellabile con lettura a lotti e pulizia dei residui. Ripetere le stesse misure dopo ogni passo. Nessuna misura di RAM è stata eseguita in questa fase.

## 7. Piano Android separato

1. **Room.** Da [Room 1](https://github.com/CydonianCitizen/bingee/blob/8f5d30128e8fa43f82b7c43d70b176d04716088e/app/src/main/java/com/cydoniancitizen/bingee/data/library/local/BingeeDatabase.kt) a 2 con migrazione esplicita, liste inizialmente vuote, FK a `media_entries.local_media_id`, indici e vincoli del §2. Riutilizzare `release_date` e `release_year` con precedenza della data completa. Verificare migrazione, creazione ex novo, riapertura e conservazione dei dati.
2. **Dominio e schermate.** Aggiungere operazioni transazionali per liste e voci, riordino manuale ed eliminazione. Risolvere `external_refs` prima di creare una scheda. Estendere protezione dalla pulizia, conteggi e refresh, mantenendo separata la libreria. Mostrare solo la precisione disponibile.
3. **Codec e selezione file.** Allineare `BackupV4Models`, `BackupV4JsonDecoder`, `BackupV4JsonWriter`, gateway e anteprima al §3. Rimuovere percorsi e test degli altri formati. Conservare il lettore incrementale già esistente. Rinviare la verifica dei titoli senza fatti diretti alla risoluzione delle liste anche con ordine arbitrario dei campi.
4. **Snapshot ed export.** In `PortableSnapshotDao` e `BackupDataStore` includere titoli presenti solo nelle liste, data completa o anno, alias e voci. Paginare per primario numerico e adattare la lettura degli episodi allo stesso ordine. Scrivere liste e voci per posizione. Confrontare i byte con la fixture.
5. **Replace.** Aggiornare conteggi, conferma e cancellazione. Svuotare le liste prima dei media, ricostruire gli ID locali e poi le voci nella stessa transazione Room. Preservare DataStore, preferenze e credenziali. Verificare rollback, annullamento, ripresa di una serie abbandonata e assenza di chiamate TMDB.
6. **Conformità.** Allineare schema JSON, risorse di test e benchmark Android ai §§3–6. Eseguire import ed export reali in entrambe le direzioni con dati sintetici, clock fisso, ID locali diversi, preferenze diverse, riavvio e confronto dei byte. Registrare revisioni, dispositivi e risultati.

## 8. Decisioni aperte alla stesura della proposta

| Tema | Raccomandazione |
|---|---|
| Nomi e identità delle liste | Confermare UUID v4 persistente, nomi anche uguali fino a 120 unità UTF-16 e ordine manuale degli array. L'unicità dei titoli nella stessa lista è già decisa. |
| Margine di memoria sul dispositivo minimo | Fissare una soglia misurabile dopo il primo benchmark Release. Mantenere il piano in memoria se supera le verifiche del §6. |
| Congelamento con v1.0.0 | Approvare insieme contratto, schema JSON, fixture, risultati attesi e manifest dopo le prove incrociate del §7. Usare il solo profilo v4 su entrambe le piattaforme. |
