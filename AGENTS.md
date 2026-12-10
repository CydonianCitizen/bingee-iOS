# AGENTS.md · Bingee iOS

## Stato del progetto

M0 completata e approvata dal proprietario il 2026-12-09 ([report M0](M0_REPORT.md), [decisioni proprietario](docs/adr/OWNER_DECISIONS.md)); M1 autorizzata. Baseline approvata (D-01): Swift 6 con isolamento esplicito, SwiftUI, deployment target iOS/iPadOS 17.0+, bundle ID canonico `com.cydoniancitizen.bingee` e GRDB `7.12.0` (MIT) su SQLite.

## Fonti e precedenza

1. Applicare le [decisioni approvate dal proprietario](docs/adr/OWNER_DECISIONS.md) registrate nella repository Swift.
2. Per il wire e gli esiti portabili seguire [BACKUP-001…005](ios-bootstrap-v2/backup/CONTRACT.md) e [DOMAIN-*](ios-bootstrap-v2/specs/DOMAIN.md). Lo schema descrive la forma, il validatore semantico verifica anche limiti, relazioni e coerenza.
3. Usare [architettura](ARCHITECTURE.md), [piano](IMPLEMENTATION_PLAN.md) e [matrice F](ios-bootstrap-v2/specs/FEATURE_MATRIX.md) per scegliere lo scope della milestone.
4. Usare il pacchetto immutabile `ios-bootstrap-v2/` ([baseline & delta](ios-bootstrap-v2/audit/BASELINE.md), [rischi](ios-bootstrap-v2/audit/RISKS.md)) e il commit Android pinnato (`1.3.1` build `12`, Room 9, backup writer v3) come evidenza. Registrare eventuali divergenze e l’esito approvato prima di stabilire una nuova promessa di parità. [Baseline Android](https://github.com/CydonianCitizen/bingee/commit/f204d8ec23f43b10d6500093676f83369b8bcaf2)

## Invarianti

- Dati, progressi e preferenze personali utilizzabili offline. TMDB è l’unico provider runtime. Credenziali, cache ricca e tecnica locale restano separate dal portabile.
- Identità esterne qualificate da fonte, tipo e ID wire letterale, con ID locale stabile finché l’entità esiste. Conservare i riferimenti e il genitore corretto di stagioni ed episodi.
- Spiegare il replace prima della conferma, con file acquisito entro i limiti, piano immutabile e validazione completa. Applicare preferenze e dati nella stessa transazione con rollback, snapshot coerenti e migrazioni esplicite.
- Esportare v3 e leggere v1/v2/v3 secondo il contratto. Preservare istanti esatti e date civili. Se il formato di destinazione ha limiti più stretti, fallire esplicitamente prima di consegnare un file incompleto.
- Usare operazioni strutturate e cancellabili. Chiudere fetch prima della scrittura, verificare generazione e revisione quando si applicano risultati asincroni, pubblicare stato coerente dopo commit.
- Qualificare i dati sintetici e usare clock, fuso, lingua e provider fake riproducibili. Escludere segreti, dati reali e archivi TV Time privati da repo, log e artefatti.

## Verifiche e consegne

Leggere stato Git e scope prima di intervenire. Scrivere regressioni mirate sulle regole coinvolte e verificare dal normale punto d’uso. Registrare comandi, revisioni, target, ambiente ed esiti reali. Il passaggio host sul codec si ferma al confine del codec. Per conformità end-to-end servono i percorsi [CONF-A…H](ios-bootstrap-v2/audit/CONFORMANCE.md) sulle implementazioni previste, secondo milestone. Aggiornare fixture, expected e manifest insieme quando cambia il profilo (mantenendo immutabile `ios-bootstrap-v2/`). Commit, distribuzione ed evoluzioni del formato seguono autorizzazioni esplicite.
