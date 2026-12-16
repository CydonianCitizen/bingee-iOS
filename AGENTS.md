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

## Apple Native UI and Liquid Glass (Mandatory Permanent Policy)

Bingee iOS must use Apple's native UI components and official Liquid Glass APIs instead of manually recreating their appearance. All current and future milestones must enforce this policy.

### System-first controls and presentation

- SwiftUI system components are the mandatory first choice for every UI control, navigation element, presentation, and interaction.
- Follow Apple's Human Interface Guidelines and official SwiftUI documentation.
- Prefer native `NavigationStack`, `NavigationSplitView`, `TabView`, `ToolbarItem`, `Button`, `Menu`, `Picker`, `Toggle`, `Slider`, `TextField`, `SecureField`, `DatePicker`, `Form`, `List`, `Section`, `DisclosureGroup`, `searchable`, sheets, alerts, and confirmation dialogs.
- Allow standard system components to adopt Liquid Glass automatically on iOS/iPadOS 26 and later.
- Use official native button styles, including `.glass` and `.glassProminent` where available and appropriate.
- Use `glassEffect`, `GlassEffectContainer`, and other official Apple Liquid Glass APIs only when a genuinely application-specific control requires them.
- Prefer native SF Symbols, typography, spacing, animations, transitions, accessibility, and system interaction behavior.
- Preserve the system's automatic adaptation to appearance, accessibility settings, and platform capabilities.

### Prohibited practices

- Do not manually recreate native tab bars, navigation bars, toolbars, buttons, menus, pickers, toggles, dialogs, or sheets when equivalent system components exist.
- Do not simulate Liquid Glass using custom blur layers, gradients, opacity, shadows, borders, shaders, or manually drawn highlights.
- Do not replace native system interactions with custom gesture implementations without a demonstrated functional requirement.
- Do not introduce third-party Liquid Glass imitation libraries.
- Do not mechanically reproduce Android Material Design components.
- Do not override system component styling merely to imitate Apple system styling manually.
- Do not disable the modern system appearance through compatibility settings (e.g., `UIDesignRequiresCompatibility`).

### Custom content

- Application-specific content layouts remain permitted, including movie posters, media cards, episode rows, progress summaries, charts, and branded artwork.
- Keep content and navigation/control layers visually distinct.
- Do not apply Liquid Glass indiscriminately to content cards or entire screens.
- Custom components must compose native SwiftUI primitives and controls wherever possible.
- When an equivalent native component exists, use it instead of creating a custom implementation.

### Backward compatibility

- Preserve the iOS/iPadOS 17 minimum deployment target.
- Availability-guard newer Apple APIs.
- On older systems, use their native controls, styles, and supported system materials.
- Do not emulate Liquid Glass on unsupported OS versions.
- Maintain one adaptive codebase rather than separate manually styled interfaces.

### Implementation and review requirements

For every new or modified UI component:

1. Check whether Apple provides an appropriate native component or API.
2. Prefer that native implementation.
3. Preserve its automatic system styling and behavior.
4. Introduce customization only for genuine Bingee-specific requirements.
5. Document the reason when replacing an available native component is unavoidable.

Consult the official documentation before introducing new UI primitives:

- https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass
- https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views
- https://developer.apple.com/design/human-interface-guidelines/materials
