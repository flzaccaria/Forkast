# Forkast — Browser Test Suite (E2E manuale)

**Checklist di regressione per la web app deployata.** Non gira in `flutter test`: copre infrastruttura, sync,
RLS, reattività e localizzazione — cose verificabili solo dal vivo. Tienila in repo e aggiornala a ogni feature.

_v1.0 · giugno 2026 · URL: il tuo deploy (`https://forkast.<subdomain>.workers.dev/`, lo stesso valore di `FORKAST_URL`)_

---

## Come si usa (protocollo — leggere sempre)

1. **Sempre in una finestra INCOGNITO NUOVA.** Lo store locale PowerSync (IndexedDB) si trascina stati vecchi
   tra i deploy: un profilo "sporco" maschera i bug del primo sync e ti fa testare la coda avvelenata di ieri.
   L'incognito = device nuovo, ogni volta.
2. **Apri DevTools → Network PRIMA di caricare**, con **Preserve log** attivo. Filtra su Fetch/XHR.
3. **Esegui lo SMOKE SET dopo OGNI deploy.** Il resto della suite quando tocchi quell'area.
4. Per ogni FAIL, annota status/messaggio esatto dalla Network o cosa vedi a schermo. Non "non va": il `code`/`message`.

### Il "freshness gate" — verifica che stai testando il deploy giusto

Prima di dare colpa al codice, conferma che il browser serve la build nuova:

- **Console:** `crossOriginIsolated` → deve essere `true`. Se `false`, stai su build/SW vecchio → Application →
  Service Workers → Unregister + Storage → Clear site data (o incognito).
- **Header dal server** (PowerShell, bypassa la cache con un URL random):
  ```powershell
  (Invoke-WebRequest "$($env:FORKAST_URL)?nocache=$(Get-Random)" -Method Head -UseBasicParsing).Headers
  ```
  Devono comparire `Cross-Origin-Opener-Policy: same-origin` e `Cross-Origin-Embedder-Policy: credentialless`.

---

## 🔴 SMOKE SET — da rieseguire a OGNI deploy (~5 min)

| ID | Check | Atteso | Previene (bug storico) |
| --- | --- | --- | --- |
| **SM-1** | Header COOP/COEP nella response (comando sopra) | Entrambi presenti | header persi → DB non parte |
| **SM-2** | Console: `crossOriginIsolated` | `true` | SW/build vecchio servito |
| **SM-3** | `powersync_db.worker.js` in Network | 200, non resta "pending" all'infinito | worker che non si avvia |
| **SM-4** | Apri il catalogo Ingredienti | Si popola, niente spinner eterno | store stantio / DB non init |
| **SM-5** | Crea un ingrediente → guarda Supabase tabella `ingredient` | La riga compare (al primo avvio può volerci qualche minuto: è in coda dietro le ~27.600 righe dell'import FR-36, che PowerSync carica in ordine) | coda upload bloccata |
| **SM-6** | Network durante il primo sync: POST `/rest/v1/ingredient` | Status 201, **zero 400** | 23502 rounding_kind, RLS 403 |
| **SM-7** | Crea un piatto | Compare nel catalogo entro ~2s **senza refresh** | reattività stream rotta |
| **SM-8** | Ingrediente usato in un piatto → prova a eliminarlo | Eliminazione bloccata (snackbar) | FR-17 delete protetta |
| **SM-9** | Ingrediente usato in un piatto → apri modifica | Dropdown unità disabilitato | FR-16 unità bloccata |
| **SM-10** | Copia settimana precedente su vuota → Lista | Piatti copiati + Lista si rigenera | FR-19 copia settimana |
| **SM-11** | Cambia ospiti 4→6 → Lista | Quantità riscalate senza refresh | ospiti → riscalo reattivo |
| **SM-12** | Apri l'app → tab attivo | Il tab attivo è **Piano** (non Ingredienti) | default landing tab (v0.7) |
| **SM-13** | Pianifica una cena di **domenica**, quella di **due settimane avanti** (vuota) → aspetta ~15s (un giro di sync) | Il piatto è ancora lì | `plan_day.day_of_week` con `CHECK 0..6` contro la convenzione client `DateTime.weekday` 1..7 → la domenica veniva rifiutata, saltata come errore fatale e revocata dal sync-down (fix: migration 00024). Due settimane avanti perché SM-10 mette lo stesso piatto sulla cena di **oggi** e lo copia sulla settimana dopo: di domenica il picker lo mostrava "Già in questa cena", disabilitato, e il caso restava appeso 10 minuti (run rosso dell'11/10/2026) |
| **SM-14** | Crea il piatto di SM-7 con sorgente `Giallo Zafferano` → Piatti → filtri → "Sorgente" → `GialloZafferano` → Conferma | Nel foglio filtri il chip sorgente porta la **label curata** `GialloZafferano` (non `Giallo Zafferano`); col filtro attivo resta **solo** quel piatto ("1 piatto") | FR-35: `recipe_source` non persistito (migration `00025` non applicata), canonicalizzazione assente (una fonte → due chip) o filtro ignorato. Dal FR-39 (09/10/2026) la riga del catalogo non mostra più la sorgente: la label curata si verifica sul chip del filtro, non più sulla riga in SM-7 |
| **SM-15** | **Due dispositivi** (due profili vergini): A crea un ingrediente e una cena → genera il codice → B lo redime via deep-link `?code=` | Il redeem riesce; i dati di A compaiono su B entro ~2 min | l'intera classe del 04/08/2026: pairing rotto dal v0.7.1 (00026), coda avvelenata, livelock del ri-seed — `test/browser/pairing.spec.ts` |
| **SM-16** | Continuazione: A crea un altro ingrediente mentre B guarda il catalogo (e viceversa) | Compare sull'altro device entro ~30s **SENZA reload** | reattività cross-device senza copertura: dati in SQLite ma UI ferma — il "devo refreshare per vederlo" (segnalato 04/08/2026). **I bug che ha trovato**, due nello stesso fallback di `database.dart`: (04/08) il throttle *scartava* la notifica invece di rimandarla, e su un device fermo la modifica restava invisibile per sempre; (05/08) il listener reagiva solo a `lastSyncedAt`, che l'SDK avanza solo a sync **completo su tutte le priorità** — con le due bucket un device appena abbinato non ci arriva per minuti, quindi il guard usciva prima ancora di consultare il throttle e i checkpoint di priorità 1 restavano invisibili fino al reload. Fix: il trigger è `newestCheckpoint` (massimo fra completo e parziali) e il throttle vale per `uploading || downloading`; servono entrambe le metà, una sola peggiora le cose. ⚠️ Il caso attende prima che i due device abbiano finito il carico di primo avvio: con ~30k righe in coda PowerSync non applica i checkpoint, e senza quel punto di sincronizzazione il test accusa la reattività per un problema di volume. Servono **due** gate in sequenza, e sono le due fasi distinte del primo avvio: (1) `waitForRecipeImport` — l'import FR-36 ha finito di SCRIVERE in locale (~134 s col worker SQLite saturo), **solo su A**: dopo il redeem `stillCurrent()` in `main.dart` è falso su B e la catena seed/import viene saltata, quindi aspettare le ricette su B significa aspettare che A abbia importato *e* caricato ~30k righe — la catena più lenta del sistema, e circolare col gate successivo; (2) coda di upload ferma — nessuna scrittura REST per 30 s, prima su A (finché è piena PowerSync non applica checkpoint) poi su B. ⚠️ **Non leggere la coda dalla schermata Sincronizzazione**: il flag `uploading` dell'SDK descrive il singolo batch, non la coda, e lampeggia su "Inattivo" tra un batch e l'altro — ha prodotto due falsi verdi (04 e 05/08/2026) con verdetti "bug di SCRITTURA/SYNC" completamente falsi. E il solo gate sulla coda non basta: il silenzio di rete è ambiguo ("ho finito" vs "non ho cominciato"). **Verde dal 29/09/2026**, dopo due correzioni che non riguardavano la reattività: il terzo gate (`attendiDownloadFermo`) cercava un nodo che *cominciasse* per "Download", ma dal 10/08 Flutter fonde le righe del pannello Sincronizzazione in un solo `group` ("Connesso … Download In corso… Upload Inattivo …") — il caso falliva con "il pannello non si è aperto" a pannello aperto; e il primo avvio durava ~5 minuti per una query del catalogo Ingredienti (vedi riga "`ing` cresciuto ma `Catalogo` fermo" qui sotto) |

Se SM-1/2/3/4 falliscono: è **infrastruttura**, fermati e sistema quella prima di testare le feature.

⚠️ **Tarature: due lezioni del run #25 (08/08/2026, 8 PASS · 2 FAIL · 9 SKIP).** Nessuno dei due FAIL era il bug che il messaggio d'errore indicava, e in `mode: 'serial'` sono bastati a lasciare 9 casi **non eseguiti** — non verdi, ignoti.

- **Un'attesa non può stare sotto un costo già misurato.** SM-5 verificava in 15 s la comparsa della riga nel catalogo, mentre CLAUDE.md documenta ~15 s di latenza proprio mentre la coda di primo avvio drena: falliva per costruzione su un runner freddo. Il trace lo dimostra — il salvataggio era andato **24 s prima** (il click sulla searchbox, che esiste solo a foglio chiuso, ha atteso 24,3 s), quindi né la scrittura né la coda — cioè l'invariante che SM-5 protegge — erano in discussione. Ora è un tetto di 90 s, come già fa la poll sull'upload nello stesso caso.
- **Come si legge la "Diagnostica reattività" (BT-54b).** Impostazioni → Sincronizzazione ne mostra una riga sola, e `statoSync()` la copia dentro il messaggio di fallimento di SM-16 — quindi il prossimo run rosso è già una diagnosi. Formato: `Bridge N (ing M, ult hh:mm:ss [tabelle]) · Fallback N (ult hh:mm:ss) · Catalogo N emissioni (ult hh:mm:ss, R righe)`. I tre esiti possibili e cosa significano, in ordine lungo la catena:

| Cosa si legge | Dove è rotta la catena | Dove guardare |
| --- | --- | --- |
| `Catalogo` **ha ri-emesso di recente** ma le righe non includono la nuova | **Non è reattività**: la UI ri-queryava, il dato non era nel database → problema di SYNC | il campo `Download` del lettore e il contatore `ing` del bridge (se resta fermo mentre crescono i `dish_ingredient`, è il bucket bulk che monopolizza — BT-54c) |
| `ing` cresciuto ma **`Catalogo` fermo** | La notifica arriva, l'invalidazione non fa ri-partire la query | `notifyUpdates` → `StreamQueryStore`; da guardare: lo stream del catalogo era un LEFT JOIN con `GROUP BY` su `dish_ingredient`, e il sospetto era giusto — **misurato il 29/09/2026 a ~27 s per esecuzione** sul web (l'indice di PowerSync è su un'espressione e un LEFT JOIN non lo usa). Ora è una subquery correlata da millisecondi; se questa riga torna a comparire, controlla il piano delle query con `powersync_query_plan_test` |
| `ing` **non è cresciuto** dopo una scrittura locale | PowerSync non ha mai segnalato la modifica: `db.updates` muto | `_listenPowerSyncUpdates` e il mapping `ps_data__*` → nome logico |

  ⚠️ **"dopo il reload c'è" NON prova che la UI fosse stantia**, e per due run ha fatto emettere il verdetto sbagliato. Il percorso di reload costa da solo fino a ~150 s (fino a 90 s di `page.reload` + 60 s di nuova attesa): in quella finestra una riga che semplicemente non era ancora arrivata fa in tempo ad arrivare. Da qui il verdetto di `diagnosticaRiga` si basa sulla diagnostica, non sul reload — e quando non riesce a leggerla **dichiara l'incertezza** invece di dedurre.

  ⚠️ I tempi sono **relativi** ("ult 3s fa"), non orari: l'app formatta in ora locale e il runner CI gira in UTC, quindi un `hh:mm:ss` obbligherebbe a un confronto fra due orologi che nessuno ha verificato. È volatile e si azzera a ogni avvio, quindi va letta **prima** del reload — `diagnosticaRiga` lo fa, ed è l'unico motivo per cui il dato esiste ancora quando serve.
- **`toHaveValue` non prova che Flutter abbia ricevuto il testo.** SM-16 aveva una guardia esplicita sul valore del campo: è passata, e subito dopo il salvataggio è stato rifiutato per "nome vuoto" con lo snapshot che mostrava il nome scritto. Legge il DOM, non il `TextEditingController`: quando l'input connection non si aggancia i due divergono. L'unico oracolo sullo stato del framework è la **conseguenza** (il foglio si chiude solo se il validatore ha letto un nome). Vedi `scriviNomeESalva()` in `fixtures/forkast.ts`, ora condiviso fra `smoke.spec.ts` e `pairing.spec.ts` — i due file avevano preso strade diverse e l'indurimento era finito in uno solo.

### Versione automatizzata dello smoke set

Lo SMOKE SET esiste anche come suite Playwright in **[`test/browser/`](../test/browser/)** — stessi 14 ID nei
titoli dei test, più BT-06/07/08 e il freshness gate. Non sostituisce questa tabella: la esegue.

```bash
cd test/browser && npm ci && npx playwright install chromium
npm test                                          # produzione, batch ricette a campione
FORKAST_SEED=completo npm test                    # batch ricette completo (volume reale)
FORKAST_URL=https://staging.example/ npm test     # altro target
node report.mjs results.json > smoke.md           # markdown per "Storico esecuzioni"
```

Il vantaggio non è solo la velocità: il protocollo qui sopra impone "sempre una finestra incognito nuova" perché
lo store OPFS di PowerSync si trascina stato tra i deploy, e quel requisito dipende dal ricordarsene. Con
Playwright ogni `newContext()` è un profilo vergine **per costruzione**, quindi ogni run fa un bootstrap
household vero — che è precisamente ciò che BT-01/SM-5/SM-6 vogliono osservare. In più SM-1, SM-2, SM-3 e SM-6
diventano assert sugli header e sugli status invece di letture a occhio della tab Network.

⚠️ **Due cose da sapere prima di fidarsi del verde:**

- **Calibrata sul deploy il 29/07/2026 (16/16) e ririgirata su build locale il 31/07/2026: 16/16 verdi in
  1,7 min, SM-14 compreso.** Un FAIL ora è una regressione, non rumore di taratura. SM-14 (filtro per
  sorgente, FR-35) era l'unico caso mai eseguito: ora lo è, senza ritocchi ai locator. ⚠️ I casi che scrivono in un campo puntato
  **per posizione** hanno bisogno di un punto di sincronizzazione sulla superficie appena aperta: senza, in
  locale passano e su un runner CI (più lento) scrivono nella schermata sottostante — è così che SM-7 si è
  schiantato alla prima run su GitHub. Dettagli e regola in `test/browser/README.md`. Le convenzioni dell'albero semantico Flutter su cui poggiano i selettori
  (bottom nav = `tablist`/`tab`, FAB senza nome accessibile, campi di testo che vanno scritti con eventi
  tastiera veri e non con `fill`, righe del dish picker = `checkbox`, nomi esposti come `aria-label` e non come
  testo) sono documentate in testa a `test/browser/smoke.spec.ts`: è lì che si torna se una release di Flutter
  cambia il markup.
- **Osservazione CHIUSA (31/07/2026):** l'eccezione Dart non catturata che compariva durante il flusso smoke
  (`pageerror: Error`, frame minificati) era `PlanRepository.weekStartDay()` → `getSingle()` su una riga
  `household` **non ancora arrivata in sync-down** (`ensureHousehold` non la scrive in locale: la crea il
  server e arriva via PowerSync). `plan_screen.dart` la chiama con `.then()` senza `catchError`, quindi
  finiva come errore asincrono non gestito. Stessa causa del fallimento di SM-10 — vedi BT-260/262. Oggi le
  letture household degradano sui default di schema; BT-07 continua a stampare come nota gli errori non-boot,
  ma non ne stampa più nessuno.
- **Ogni run crea un household nuovo** sul progetto Supabase puntato dal build, con ingrediente e piatto marcati
  `[QA]`. Li rimuove `scripts/cleanup_qa_households.sql`, che gira come ultimo step del workflow (anche quando i
  test falliscono: un run fallito lascia comunque l'household). Cancella solo se valgono tutte e tre le
  condizioni — marcatore `[QA]`, **al massimo una** membership (una casa appaiata ne ha ≥2), età > 2h — quindi
  un run non pulisce sé stesso ma il residuo dei precedenti. Un run morto **prima di SM-5** non lascia
  marcatori: quello va rimosso a mano.
- ⚠️ **Il batch ricette del run è un CAMPIONE, salvo flag (10/10/2026).** Un household vergine importerebbe
  l'intero batch FR-36 — 3.961 ricette, ~42.000 righe ingrediente — e quelle righe passano da PowerSync più
  volte (upload, sync-down su ogni dispositivo, cancellazione alla pulizia): pochi run esaurivano la quota
  del piano Free. Di default la suite serve all'app **4 ricette per fonte** (12 in tutto, scelte per hash del
  `seed_key`, quindi sempre le stesse), filtrando i due CSV dell'import con le route di Playwright: l'app non
  cambia e l'household resta vero. Il **volume reale** si riaccende senza toccare codice — variabile di
  repository `BROWSER_SMOKE_SEED=completo`, input `seed` del lancio manuale o `FORKAST_SEED=completo` in
  locale — e va usato prima dei rilasci che toccano query, stream o import: è il volume che a luglio ha
  fatto emergere quattro bug veri. Il report dichiara la modalità di ogni run: **un verde sul campione non
  dice nulla sul comportamento a scala.** In modalità completo valgono le note di prima: SM-5/SM-6 osservano
  una coda di upload satura di ricette (un fallimento intermittente lì va guardato prima come volume, non
  come regressione di sync) e la pulizia `[QA]` cancella decine di migliaia di righe per household.
  ⛔ **Non** rigenerare il batch spedito più piccolo per alleggerire la suite: è il tetto che CLAUDE.md
  dice di non rimettere. Dettagli in `test/browser/README.md`, "Volume dei dati".

In CI: `.github/workflows/browser-smoke.yml`, agganciato via `workflow_run` al deploy del Worker (gira solo sui
deploy riusciti) più `workflow_dispatch` per i lanci manuali. Non blocca il deploy — a quel punto è già avvenuto.

Restano **manuali** e non automatizzati: il pairing multi-dispositivo (BT-50…54), BT-51 (QR col telefono),
BT-72 ("Aggiungi a Home"), BT-202 (cambio giorno a mezzanotte, richiede di manipolare l'orologio), lo strato
HTTP di BT-55…60b (già coperti a livello Postgres da `supabase/tests/`) e l'**import ricette da CSV**
(BT-235…242): BT-236 richiede due dispositivi abbinati e più riavvii, BT-241/242 vogliono un profilo pulito e
il tempo di un import completo — tutte cose fuori dalla portata dello smoke set, che deve restare di ~5 minuti.
Il meccanismo è comunque coperto a livello unit (`test/data/import_recipes_test.dart`, che importa in un
database il **batch sintetico** committato in `test/fixtures/recipe_batch/` e, se presente in locale, anche un
batch vero) e gli stessi CSV sono validati da `seed_integrity_test`. Dal 17/10/2026 il batch generato **non è più
nel repository** (contenuto di siti terzi, ognuno genera il proprio con `tool/recipe_import.dart`): una build fatta
dal repository non ne contiene, l'import all'avvio è un no-op e lo smoke set salta il gate `waitForRecipeImport`
(se ne accorge perché l'URL del CSV restituisce `index.html`).

---

## 1. Infrastruttura & primo sync

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-01 | 🔴 | Incognito nuovo → carica l'app | bootstrap: `auth/v1/signup` → `rpc/bootstrap_household` → seed | bootstrap household |
| BT-02 | 🔴 | Network: cerca `POST /rest/v1/household` | **Non deve esistere** (l'household lo crea l'RPC) | insert locale household → 403 |
| BT-03 | 🔴 | Network: POST su `/rest/v1/ingredient` durante il seed | Status 201, **nessun 400/403** | 23502, RLS recursion 42P17 |
| BT-04 | 🟡 | Conta le POST di upload del seed | **Poche** richieste (upsert in blocco), non ~190 | upload riga-per-riga lento |
| BT-05 | 🟡 | Crea un ingrediente, controlla Supabase `ingredient` | Riga presente entro ~30s | coda bloccata da op fatale |
| BT-05a | 🔴 | Primo avvio pulito → apri **Piatti** dopo il seed | Il catalogo piatti è popolato (es. Pasta al ragu', Okonomiyaki…) con portata e ingredienti; le portate (Primo/Secondo/Unico) compaiono nel vocabolario | importer piatti `seed_dishes.dart` (deve girare dopo il seed ingredienti) |
| BT-05b | 🟡 | Riavvia l'app più volte / apri un secondo device pairato | I piatti **non** si duplicano | idempotenza per `dish.seed_key` |
| BT-06 | 🟡 | Response del document HTML: header di sicurezza | `X-Content-Type-Options: nosniff`, `Strict-Transport-Security`, `Referrer-Policy`, `Permissions-Policy`, `Content-Security-Policy-Report-Only` presenti; COOP/COEP invariati | P2.2 security headers nel Worker |
| BT-07 | 🟡 | Console del browser sul primo caricamento | **Zero** violazioni CSP bloccanti (siamo in Report-Only: eventuali report non devono corrispondere a risorse davvero necessarie) prima di passare a enforce | P2.2 CSP tarata su CanvasKit/Supabase/PowerSync. Report concreti già trovati: (a) lo script passkeys da release GitHub in `<head>`, fuori allowlist — **risolto**, vedi BT-08 (risorsa da rimuovere, non da allowlistare); (b) `connect-src` verso `https://fonts.gstatic.com` (Flutter carica Roboto/NotoSansSymbols in fetch), **ancora aperto**: va allowlistato o il font va self-hostato prima di passare a enforce |
| BT-08 | 🔴 | Network al cold start, filtro sugli host esterni | Nessuna richiesta a `github.com` / `release-assets.githubusercontent.com`; solo self, `*.supabase.co`, `*.journeyapps.com`, gstatic. In console `typeof PasskeyAuthenticator === 'object'` (lo stub same-origin è caricato) e la `flutter-view` monta | Script di terze parti bloccante in `<head>` (bundle passkeys da release GitHub, `passkeys` è solo transitivo via supabase_flutter): dipendenza supply-chain/disponibilità a ogni cold start e origine fuori dalla CSP, che avrebbe rotto il boot passando a enforce. **Non basta cancellare il tag**: `PasskeysWeb.registerWith()` gira a ogni boot dal plugin registrant e chiama `PasskeyAuthenticator.init()` incondizionatamente → senza global il boot muore con `TypeError: … reading 'init'` e la `flutter-view` non monta. Sostituito da `web/passkeys_stub.js` (same-origin, coperto da `script-src 'self'`) |

## 2. Reattività (stesso dispositivo, MAI fare refresh)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-10 | 🔴 | Crea un piatto | Compare nel catalogo Piatti entro ~2s | watch() che non riemette |
| BT-11 | 🔴 | Aggiungi un piatto al piano → vai su Lista | La lista si aggiorna da sola entro ~2s | rigenerazione non reattiva |
| BT-12 | 🟡 | Spunta (**tap sulla riga**) e override (**pressione lunga** → «Modifica quantità») su una riga della Lista | Cambio visibile subito, persiste | stream Lista incompleto (gesti: FR-44) |
| BT-13 | 🔴 | Apri Impostazioni → cambia lingua → osserva la schermata montata | Tutte le etichette (titolo, intestazioni sezione, voci) si traducono **in-place** senza navigare via; nessun LateInitializationError in console; verifica IT↔EN↔DA in entrambe le direzioni | LateInitializationError su rebuild da cambio locale → schermata montata non ri-localizzata |

## 3. Calcolo (l'oracolo)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-20 | 🔴 | Hamburger (4 pomodori pz, 600g carne, sale q.b.) per 6 + Insalata (2 pomodori) per 2 | pomodori **7 pz** in una riga, carne **900 g**, sale q.b. senza qty | riscalo/aggregazione |
| BT-21 | 🟡 | uovo (1, Pezzo intero) per 6 | **2 uova** (1×1,5 → ↑ intero), non 1,5 | allowlist arrotondamento |
| BT-22 | 🟡 | patate (1 kg, Peso) per 5 | **1,3 kg** (↑ 0,1), con la **virgola** non il punto | granularità + separatore IT |
| BT-23 | 🟡 | latte (500 ml, Volume) per 3 | **380 ml** (375 → ↑ 10) | granularità volume |

## 4. Lista a due strati (FR-21)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-30 | 🟡 | Aggiungi una voce dal catalogo (FAB "Voce manuale") | Se non è nel piano appare come riga aggiuntiva nel reparto giusto; se è già in lista si somma (vedi BT-210/211) | strato manuale / FR-13 v0.7.1 |
| BT-31 | 🟡 | Override quantità di una riga generata, poi "ripristina" | Override persiste; ripristino torna al calcolo | reversibilità override |
| BT-32 | 🟡 | Spunta voci, poi cambia il piano | Lista si rigenera; spunte e voci manuali sopravvivono | rigenerazione invisibile |

## 5. Localizzazione seed

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-40 | 🔴 | Cambia lingua IT→EN→DA, guarda i **nomi** seed nel catalogo | Cambiano (es. Aglio→Garlic→Hvidløg) | anello seed_key→locale mancante |
| BT-41 | 🟡 | Stessa cosa nelle **righe della Lista** della spesa | Nomi tradotti anche lì | traduzione non applicata ovunque |
| BT-42 | 🟡 | Stessa cosa nel **selettore ingredienti** dell'editor piatti | Nomi tradotti anche lì | idem |
| BT-43 | 🟡 | Un ingrediente creato a mano (no seed_key) | Resta invariato in tutte le lingue | name_modified / fallback |
| BT-44 | 🟡 | Ingrediente usato in **1 solo** piatto → prova a eliminarlo; poi stessa cosa con un ingrediente usato in **2** piatti. Ripeti in IT / EN / DA | Lo snackbar concorda: "usato in 1 piatto" al singolare, "usato in 2 piatti" al plurale, con anche la coda della frase declinata | plurali ICU mancanti in `ingredientsUsedInCount` / `tagsInUse`: stampavano "1 piatti" |

## 6. Pairing & sync multi-dispositivo (due sessioni)

> Serve un **secondo dispositivo o una seconda sessione separata** (telefono, o secondo profilo/incognito). Due tab
> normali condividono identità e store, quindi NON valgono come "due dispositivi".

> **RLS ora ha una suite automatica** (`supabase/tests/`, pgTAP, gira in CI su ogni PR che tocca `supabase/**` —
> vedi CLAUDE.md "Test RLS"). I casi BT-55/56/57/58/59/60b sotto sono marcati **automatizzato** dove pgTAP prova
> lo stesso comportamento a livello Postgres — non cancellarli: pgTAP non passa dallo strato PostgREST/HTTP
> (status code, corpo dell'errore), quindi questi BT restano l'unico modo per verificarlo dal vivo.

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-50 | 🔴 | Device A: genera codice di abbinamento | 6 cifre + countdown + immagine QR, niente 400/403 | create_pairing_code, household 403 |
| BT-51 | 🟡 | Inquadra il QR col telefono | Apre la PWA con il campo codice precompilato (non ricerca Google) | APP_URL nel build |
| BT-52 | 🟡 | Dopo l'abbinamento, fai refresh sul telefono | Resta sull'app, **non** torna ad "Abbina"; URL senza `?code=` | replaceState deep-link |
| BT-53 | 🔴 | Device B inserisce il codice → si unisce | B vede **solo** i dati di A (niente set vuoto "suo" in più) | doppio household |
| BT-53b | 🔴 | Device B appena installato (avviato, catalogo+piatti seed generati) inserisce il codice → si unisce | Successo (adotta l'household di A); **non** compare "Questo dispositivo ha già dati propri" | migration 00020: il guard `device_has_data` contava anche i piatti seed → nessun device riusciva mai ad accoppiarsi; ora ignora `seed_key IS NOT NULL` — `supabase/tests/06_pairing_seed_dishes.sql` |
| BT-53c | 🔴 | Device B appena installato (basta l'avvio: la Lista globale si auto-crea al mount della tab, secondo frame) → pairing col codice | Successo; nessun "Abbinamento non riuscito" | migration 00026: il teardown dell'household abbandonato non puliva la catena lista — dal 00021 la lista nasce da sola ~1s dopo il primo avvio, la sua FK NO ACTION faceva fallire `DELETE FROM household` → **nessun device nuovo poteva appaiarsi** (scoperto live 04/08/2026, primo pairing reale dopo v0.7.1) — `supabase/tests/09_redeem_list_chain.sql` |
| BT-53d | 🔴 | Device B: lascia passare 2-3 min dal primo avvio (la catena di seed/import accoda migliaia di righe) → POI fai il pairing → osserva la schermata Sincronizzazione | Upload torna **a riposo entro ~1 minuto** e i dati della famiglia arrivano subito dopo; niente ore di "Upload in corso" | coda avvelenata post-pairing (04/08/2026): il redeem cancella l'household di bootstrap, le ~30k righe di seed in coda venivano respinte dal server UNA A UNA (fallback per-riga) bloccando anche i download. Doppio fix: `discardUploadQueue()` al cambio household + skip client-side nel connector dei PUT verso household estranei (zero HTTP) — `powersync_connector_test`, gruppo "skip client-side" |
| BT-53e | 🔴 | Device B appena appaiato, **riavvia l'app** (o abbina e lascia fare): osserva Sincronizzazione nei primi 2 minuti | Il primo checkpoint si applica (piano/catalogo compaiono in secondi) e Upload resta **a riposo**: la catena di seed NON riparte per l'household di famiglia | livelock del ri-seed (04/08/2026, atto finale): senza la riga `household` locale (arriva col primo checkpoint) `seedCatalogIfNeeded` vedeva catalogo vuoto + `seeded_at` ignoto e ri-seedava l'household di famiglia (~30k righe respinte come duplicate, una a una) → coda mai vuota → download mai applicati → riga household mai arrivata → ri-seed al riavvio. Fix: la catena di avvio **attende la riga household locale** prima di decidere (main.dart, gate documentato) |
| BT-53f | 🟡 | Device B appena installato: apri una cena **senza aggiungere piatti** (crea `week_plan` + `plan_day` vuoti); poi su B **genera un codice** (Mostra codice) e subito dopo inserisci su B il codice di A | Si unisce **senza** dialogo; nessun "Abbinamento non riuscito" | migration 00031: (1) il guard `device_has_data` contava qualunque `week_plan`, e basta aprire una cena per crearne una → device bloccato senza avere nulla da perdere; (2) il codice ancora vivo di B, con FK NO ACTION su `household`, faceva fallire il teardown (23503) — esattamente il "provo nell'altro verso" di chi è rimasto bloccato. `supabase/tests/12_redeem_discard.sql` |
| BT-53g | 🟡 | Device B usato **prima** del pairing: crea un piatto a mano e pianifica 2 cene; poi inserisci il codice di A → nel dialogo prima **Annulla**, poi ripeti e **Elimina e unisciti** | Il dialogo elenca "1 piatto creato a mano", "2 cene pianificate" e il suggerimento di fare il contrario; Annulla non cambia nulla (B resta sui suoi dati, il codice resta valido); dopo la conferma B vede **solo** i dati di A, i suoi spariscono entro il primo sync, Sincronizzazione torna a riposo. Al contrario (A inserisce il codice di B) il dialogo mostra i numeri **di A**: è lì che ci si accorge del verso sbagliato | migration 00031, segnalato 11/10/2026: telefono nuovo usato prima dell'abbinamento → `device_has_data` in entrambi i versi e nessuna via d'uscita dall'app. `pairing_screen_test`, `supabase/tests/12_redeem_discard.sql` |
| BT-54 | 🔴 | Modifica su A → osserva B (e viceversa), senza refresh | Si propaga entro pochi secondi nei due sensi | bridge sync / coda — **automatizzato**: SM-16 in `test/browser/pairing.spec.ts` (due context, assert senza reload nei due sensi) |
| BT-54b | 🟡 | **Sullo stesso device**: crea un ingrediente → resta sul catalogo, non ricaricare | La riga compare **entro pochi secondi**, senza reload | Visto una volta (run #26, 10/08/2026) e **non riprodotto** nel run #27, dove lo stesso passo è passato. Resta come caso perché il sintomo — vedere la propria scrittura solo dopo un reload — è quello che l'utente segnalerebbe. ⚠️ Se ricapita, il fallback di `database.dart` non può salvarlo: scatta solo quando un checkpoint avanza, e un device che sta solo caricando non ne riceve. Diagnosi: Impostazioni → Sincronizzazione → riga **"Diagnostica reattività"** (vedi sotto) |
| BT-54c | 🟡 | Device appena abbinato, **mentre sta ancora scaricando** (Sincronizzazione → Download "In corso…"): fai una modifica sull'altro device e osserva | ⚠️ **Comportamento da decidere.** Oggi la modifica **non arriva** finché il bucket bulk non ha finito — con il batch FR-36 sono ~10 minuti | Osservato nel run #27 (10/08/2026) e **non è un bug di reattività**: lo stream del lettore ri-emetteva 56 volte al secondo di distanza, ma restituiva 334 righe contro 335, e il bridge aveva ricevuto **un solo** evento su `ingredient` in tutta la sessione (10 minuti prima) contro 59 su `dish_ingredient`. Il dato non era nel database. La priorità 1 garantisce il **primo** checkpoint veloce (BT-277), non le delta successive durante lo streaming del bucket bulk. Da valutare se è accettabile o se le sync rules vanno riviste — **decisione di prodotto/architettura, non da chiudere in un test** |
| BT-55 | 🔴 | Con un JWT anonimo (es. `curl` con anon key + access token) fai `GET /rest/v1/pairing_code?select=*` | 0 righe / `permission denied` — nessun codice di altre famiglie leggibile | P0.1 pairing_code senza RLS (migration 00015) — **automatizzato a livello Postgres/RLS**, `supabase/tests/01_pairing_code.sql`; questo BT resta per lo strato HTTP/PostgREST (status/body reale), non coperto da pgTAP |
| BT-56 | 🔴 | Con un JWT anonimo, `POST /rest/v1/membership` con un `household_id` di cui NON sei membro | Rifiutato (403 / `42501`); bootstrap e redeem del codice continuano a funzionare | P0.2 self-join in membership_insert (migration 00016) — **automatizzato**, `supabase/tests/02_membership_insert.sql`; BT mantenuto per lo strato HTTP |
| BT-57 | 🟡 | Loop di redeem con ~6 codici casuali sbagliati dallo stesso device | Dopo 5 tentativi falliti in 10 min → `too_many_attempts` (blocco ~15 min); il messaggio UI è "Troppi tentativi", non il generico | P1.1 throttle brute-force (migration 00017) — **automatizzato**, `supabase/tests/05_pairing_hardening.sql`; BT mantenuto per il messaggio UI (fuori portata di pgTAP) |
| BT-58 | 🟡 | Device A genera un codice, poi ne genera un secondo; prova a redimere il **primo** | Il primo codice non è più valido (uno solo attivo per household) | P1.1 single-active-code (migration 00017) — **automatizzato**, `supabase/tests/05_pairing_hardening.sql` |
| BT-59 | 🟡 | Con un JWT anonimo, `PATCH /rest/v1/membership?id=eq.<tua>` con `{"role":"owner"}` | Rifiutato (`membership_immutable_field`); il ruolo non cambia | P2.1 anti-escalation (migration 00018) — **automatizzato**, `supabase/tests/04_membership_anti_escalation.sql`; BT mantenuto per lo strato HTTP |
| BT-60b | 🟡 | Con un JWT anonimo, `DELETE /rest/v1/membership?id=eq.<unico membro>` sul tuo household a singolo device | Rifiutato (`cannot_remove_last_member`); bootstrap/pairing intatti | P2.1 no last-member delete (migration 00018) — **automatizzato**, `supabase/tests/04_membership_anti_escalation.sql`; BT mantenuto per lo strato HTTP |

## 7. Eliminazione e protezioni (FR-16/17)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-60 | 🟡 | Elimina un piatto (cestino nell'editor) → osserva l'altro device | Sparisce live su entrambi | propagazione delete |
| BT-61 | 🟡 | Elimina un piatto che è in un piano | Avviso "usato in N cene" prima di procedere; poi la Lista mostra "Aggiorna" | delete protetta / FR-21 |
| BT-62 | 🔴 | Crea un piatto con un ingrediente → vai in Ingredienti → prova a eliminare quell'ingrediente | Snackbar "Usato in N piatti", eliminazione bloccata | FR-17 delete protetta ingrediente |
| BT-63 | 🟡 | Stesso ingrediente → tap "Dove è usato" | Mostra la lista dei piatti che lo usano | FR-17 info uso |
| BT-64 | 🟡 | Crea una portata, assegnala a un piatto → prova a eliminarla | Snackbar "Usato in N piatti", eliminazione bloccata | FR-14 tag protetti |
| BT-65 | 🟡 | Elimina una portata **non** usata in nessun piatto | Si elimina con successo | falso positivo su tag deletion |

## 8. Specifici web (bassa priorità)

| ID | Pri | Passi | Atteso |
| --- | --- | --- | --- |
| BT-70 | ⚪ | Modifica dati, poi F5 | I dati persistono al reload |
| BT-71 | ⚪ | Due tab aperte, modifiche in entrambe | Nessuna perdita dati |
| BT-72 | ⚪ | "Aggiungi a Home" (iPhone/Android), apri da lì | A tutto schermo, barra/titolo corretti |

## 9. Ingredienti — vincoli e gestione (FR-16/18)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-80 | 🔴 | Crea un ingrediente (es. "Farina", g) → usalo in un piatto → torna in Ingredienti → apri la modifica | Il dropdown **unità** e il toggle **q.b.** sono disabilitati; helper text "unità bloccata" | FR-16 unità bloccata |
| BT-81 | 🟡 | Crea un ingrediente **non** usato in nessun piatto → apri la modifica | Dropdown unità e toggle q.b. restano **abilitati** | falso positivo su unit lock |
| BT-82 | 🟡 | Crea due ingredienti con la stessa unità (es. "Pomodoro A" pz, "Pomodoro B" pz), usa entrambi in un piatto → unisci A in B | Merge riuscito: A sparisce, B ha le quantità sommate nel piatto | FR-18 merge duplicati |
| BT-83 | 🟡 | Crea due ingredienti con unità **diverse** (es. "Latte" ml, "Latte" pz) → prova a unire | Merge bloccato: snackbar "le unità devono coincidere" | FR-18 guard merge |
| BT-84 | 🔴 | Su un piano con guest presenti, genera la Lista in modo che l'ingrediente sorgente compaia in una riga generata (`list_generated_row`) o abbia un check/override; poi unisci il sorgente nel target. Dopo il merge attendi la sync (o ricarica su un secondo device/tab) | L'ingrediente sorgente non riappare nel catalogo dopo la sync; il conteggio ingredienti resta diminuito di 1. (Verifica anche in Supabase che la riga sia stata effettivamente cancellata, non solo localmente) | ghost duplicate dopo merge: delete rifiutata da FK su Supabase (list_generated_row/list_override/list_recurring_exclusion) e classificata come fatal da `isFatalUploadError`, riga sorgente sopravvive lato server e riappare al prossimo sync-down |

## 10. Catalogo piatti — filtri (FR-14/15)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-90 | 🟡 | Crea un piatto con difficoltà "Facile" e tempo "Veloce", un altro con "Difficile" e "Lento" | Entrambi visibili nel catalogo con i badge corretti | difficoltà/tempo non salvati |
| BT-91 | 🟡 | Nella barra filtri, seleziona difficoltà "Difficile" | Solo il piatto "Difficile" resta visibile | filtro difficoltà rotto |
| BT-92 | 🟡 | Seleziona tempo "Veloce" | Solo il piatto "Veloce" resta visibile | filtro tempo rotto |
| BT-93 | 🟡 | Assegna una portata (es. "Primo") a un piatto → filtra per quella portata | Solo i piatti con quella portata restano visibili | filtro portata rotto |
| BT-94 | 🟡 | Combina due filtri (portata + difficoltà) | Intersezione: solo i piatti che soddisfano entrambi | filtri combinati |

## 11. Piano settimanale — navigazione, ospiti, copia (FR-19/20)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-100 | 🟡 | Piano → freccia destra | Intestazione mostra la settimana successiva (numero ISO + date) | navigazione settimane |
| BT-101 | 🟡 | Vai avanti di 3 settimane → tap "Oggi" | Torna alla settimana corrente | pulsante Oggi |
| BT-102 | 🔴 | Pianifica 2 cene nella settimana corrente → vai alla settimana dopo (vuota) → "Copia settimana precedente" | I piatti e il numero ospiti compaiono **subito nella vista corrente, senza navigare via e tornare**; la Lista si aggiorna | FR-19 copia su vuoto; copyWeek non atomico → notifiche di scrittura interlacciate lasciavano la card "Nessun piatto" finché non si ri-apriva la settimana (fix: `copyWeek` avvolto in `_db.transaction()`, un solo commit/notifica finale) |
| BT-103 | 🟡 | Pianifica un piatto anche nella settimana di destinazione → "Copia settimana precedente" | Dialog chiede "Aggiungi" o "Sostituisci"; scegli Aggiungi → i piatti si sommano | FR-19 copia su non-vuoto |
| BT-104 | 🔴 | Apri un giorno del piano → cambia ospiti da 4 a 6 → vai su Lista | Le quantità si riscalano (es. 600 g → 900 g per 6 ospiti) **senza refresh** | UI ospiti → riscalo reattivo |
| BT-105 | 🟡 | Stesso di BT-104, poi rimetti ospiti a 4 | Le quantità tornano ai valori base | riscalo bidirezionale |
| BT-228 | 🔴 | Pianifica un piatto sulla cena di **domenica** → resta sulla schermata ~15s (un giro di sync) → torna al Piano | Il piatto resta nella cena di domenica, come per gli altri sei giorni | **Bug 29/07/2026:** `plan_day.day_of_week` nasceva (00001) con `CHECK (day_of_week BETWEEN 0 AND 6)`, mentre il client usa la convenzione `DateTime.weekday` (1 = lunedì … 7 = domenica, vedi `lib/core/week.dart`). La riga di domenica violava il CHECK: errore di classe 23 → `isFatalUploadError` la classifica come permanente e la **salta** per non bloccare la coda → il server non la riceve mai e il sync-down successivo la revoca in locale. Effetto: la cena di domenica (piatti *e* commensali) spariva da sola dopo pochi secondi, senza errori a schermo; lunedì→sabato funzionavano. Fix: migration `00024`, regressione SQL in `supabase/tests/08_plan_day_dow.sql` |
| BT-186 | 🔴 | Apri l'app in finestra incognito nuova (IndexedDB pulito), con piatti già pianificati sul backend per la settimana corrente e quella successiva → osserva il primo caricamento della vista Piano, poi naviga 27→28→29 con le frecce e torna con "Oggi" | Al cold start le card mostrano subito i piatti pianificati (nessuna card vuota residua); ad ogni cambio settimana le card riflettono esclusivamente la settimana selezionata, senza contenuto stantìo della settimana precedente | card Piano stantie su navigazione/cold start (stream giornaliero ricreato ad ogni rebuild invece di essere memoizzato per weekPlanId) |
| BT-260 | 🔴 | Con il catalogo pieno (batch FR-36, ~1.500 ricette): Piano → apri una cena → "Aggiungi piatto" → digita qualche lettera nella ricerca del picker | La lista dei piatti **resta a schermo** e si restringe mentre digiti; non torna mai a uno spinner, e la ricerca trova anche scrivendo senza accenti (`ragu` → "Ragù") | `DishPickerScreen` passava la query allo stream (`watchAll(query:)`) **creandolo dentro `build()`**: ogni tasto produceva uno stream nuovo, e `StreamBuilder` su uno stream diverso scarta lo snapshot precedente e torna a `hasData == false`. Con ~1.500 ricette + coda di upload PowerSync attiva, il picker restava sullo spinner per tutta la digitazione e sembrava bloccato — è così che SM-10 falliva. Stesso difetto già corretto in `DishesScreen`; qui il `LIKE` SQL rendeva anche la ricerca sensibile agli accenti (FR-23) |
| BT-261 | 🟡 | Cena con 2-3 piatti → cambia i commensali → osserva la lista dei piatti sotto | I piatti **non lampeggiano**: nessuno spinner intermedio al cambio ospiti | `watchDayDishes` creato dentro `build()`: ogni `setState` (compreso il cambio commensali) ne creava uno nuovo e la lista tornava a caricare |
| BT-262 | 🟡 | Forza un errore all'apertura di una cena (es. household non ancora sincronizzato su un device appena abbinato) | Compare "Impossibile aprire questa cena" con il dettaglio e un bottone **Riprova**; niente spinner infinito | `_ensureDay()` senza try/catch: un throw lasciava `_loading` a true per sempre — schermata bloccata, nessun errore visibile, niente su cui agire |
| BT-275 | 🟡 | Catalogo pieno (batch FR-36) e cene pianificate → apri l'app a freddo → osserva il Piano; poi tocca SUBITO Piatti, prima che il catalogo sia comparso; ripeti lasciando passare >5 s prima del tocco | Le card del Piano si popolano per prime (non aspettano il catalogo); Piatti toccata subito monta comunque e si popola; toccata dopo il warm-up (~5 s) è già pronta | tab montate tutte nello stesso frame dall'`IndexedStack`: le query di Ingredienti/Piatti (catalogo ×3 + GROUP BY su ~27.6k `dish_ingredient`) entravano nella coda del worker SQLite prima di quelle del Piano e in concorrenza col burst del primo sync. Ora `app_shell` monta Piano subito, Lista al frame dopo, Ingredienti/Piatti dopo ~5 s (un tocco anticipa il montaggio); la catena seed/import di `main.dart` parte con ~3 s di ritardo e il bootstrap (Supabase init ∥ WASM PowerSync ∥ traduzioni) è parallelizzato con tempi loggati `boot[...]` (visibili in `--profile`) |
| BT-187 | 🔴 | Apri l'app in finestra incognito nuova con piatti già pianificati sul backend per la settimana corrente → **resta fermo sulla vista Piano senza toccare nulla** (niente frecce, niente "Oggi") → aspetta almeno 10-15s che il primo sync (`hasSynced`) completi | Le card si popolano da sole con i piatti pianificati non appena il primo sync termina, senza alcuna interazione di navigazione | idratazione al cold start: gli stream drift aperti prima del completamento del primo sync restavano bloccati sul primo risultato vuoto perché la notifica per-tabella del bridge PowerSync→drift può perdersi durante il burst iniziale (vedi `statusStream`/`hasSynced` fallback in `_listenPowerSyncStatus`) |

## 12. Navigazione e atterraggio (FR-23 v0.7)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-120 | 🔴 | Apri l'app in incognito (primo avvio) | Il tab attivo è **Piano**, non Ingredienti | A: default landing su tab sbagliato |
| BT-121 | 🟡 | Osserva l'ordine dei tab nella barra di navigazione | Ingredienti · Piatti · Piano · Lista (da sinistra) | A: ordine tab invertito |

## 13. Link ricetta sul piatto (FR-14/P9)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-130 | 🟡 | Crea un piatto con un URL ricetta (es. `https://example.com/ricetta`) → salva → riaprilo | Il campo "Link alla ricetta" mostra l'URL salvato | C: recipe_url non persistito |
| BT-131 | 🟡 | Piatto con URL → tap sull'icona di apertura | Si apre il browser esterno con l'URL | C: url_launcher non funziona |
| BT-132 | 🟡 | Crea un piatto **senza** URL ricetta | Il campo resta vuoto, nessuna icona di apertura | C: campo obbligatorio per errore |
| BT-133 | 🟡 | Inserisci `javascript:alert(1)` (o `file:///etc/passwd`) come URL → tap apertura | **Non** apre nulla; SnackBar "Link non valido: usa un indirizzo http(s)" | P2.3 allowlist schema recipe_url |
| BT-134 | ⚪ | Inserisci `example.com/ricetta` senza schema → tap apertura | Apre `https://example.com/ricetta` (schema aggiunto) | P2.3 prepend https solo se sicuro |

## 14. Autocomplete ingredienti nell'editor piatto (D3)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-140 | 🟡 | Nell'editor piatto, tap "Aggiungi" ingrediente → digita "pomo" | La lista filtra mostrando solo ingredienti con "pomo" nel nome | D3: filtro non attivo |
| BT-141 | 🟡 | Digita "pomodroi" (typo) → tap "Crea nuovo ingrediente" | Dialog avviso "Ingredienti simili: Pomodori" → l'utente può annullare o creare comunque | D3: anti-doppioni assente |
| BT-142 | 🟡 | Seleziona un ingrediente esistente dal catalogo | La riga eredita unità/q.b. dal catalogo; non viene creata una nuova voce | D3: selezione crea duplicato |
| BT-143 | 🔴 | Crea un piatto con 2 ingredienti (A e B) → riaprilo in "Modifica piatto" → aggiungi un 3° ingrediente C, impostane la quantità → salva → riapri il piatto | Tutti e 3 gli ingredienti (A, B, C) sono presenti con le rispettive quantità | perdita ingredienti in editor piatto: batch() dopo DELETE nella stessa transazione su web PowerSync |

## 15. Reparti e raggruppamento (FR-22/23)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-110 | 🟡 | Crea 3 ingredienti in reparti diversi (Ortofrutta, Carne, Dispensa) | Reparto visibile nella scheda ingrediente | reparto non salvato |
| BT-111 | 🟡 | In Ingredienti, attiva "Raggruppa per reparto" | Le voci si raggruppano con intestazioni sticky per reparto, nell'ordine del percorso del supermercato | raggruppamento reparti |
| BT-112 | 🟡 | Usa gli ingredienti in un piatto → vai alla Lista della spesa | Le righe sono raggruppate per reparto, stessa sequenza dei reparti | raggruppamento lista |
| BT-113 | 🟡 | Crea un ingrediente **senza** reparto | Appare sotto "Senza reparto" (o in fondo alla lista) | fallback reparto null |

---

## Manutenzione (importante)

Questa suite è **viva**: ogni feature o fix che tocca un'area qui sotto deve aggiungere/aggiornare un caso BT.

**Convenzione per ogni nuovo caso:**
- ID progressivo `BT-NN` nella sezione giusta.
- Colonna **"Previene"**: il bug/feature che il caso protegge (così non viene cancellato per sbaglio e si capisce perché esiste).
- Priorità: 🔴 = entra nello SMOKE SET (regressione critica, ogni deploy) · 🟡 = standard · ⚪ = opzionale.

**Se il caso è nello SMOKE SET, tocca anche `test/browser/smoke.spec.ts`.** I due sono la stessa cosa scritta
due volte: il test porta l'ID nel titolo (`SM-7 — …`) proprio perché il report generato si legga come la tabella
qui sopra. Un caso 🔴 aggiunto qui e non lì è uno smoke set che mente sulla propria copertura; un test che
cambia comportamento senza aggiornare la riga qui rende la checklist manuale inaffidabile. Se il caso non è
automatizzabile in modo sensato (secondo device, orologio, fotocamera), dillo esplicitamente nell'elenco dei
"restano manuali" in fondo alla sezione automatizzata dello smoke set, invece di lasciarlo scoperto in silenzio.

**Da incollare nel `CLAUDE.md` del repo**, così l'agente la tiene aggiornata da solo:

```
Esiste una browser test suite manuale in docs/Forkast_Browser_Test_Suite.md per i comportamenti verificabili solo dal
vivo (infrastruttura, header COOP/COEP, sync PowerSync, RLS, reattività degli stream, localizzazione, pairing
multi-dispositivo). Regola: quando scrivi codice che tocca una di queste aree — schema/migration, powersync_connector,
bootstrap, RLS/policy, bridge db.updates, rigenerazione lista, localizzazione, deploy/wrangler/header — aggiungi o
aggiorna il caso BT corrispondente in quel file, con la colonna "Previene" che cita il bug/feature. Se il cambiamento
introduce una regressione critica, marca il caso 🔴 (smoke set). Non rimuovere casi BT senza motivo esplicito.
```

## Storico piani e reset spesa (P12, FR-30/31)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-150 | 🟡 | Pianifica piatti in settimana 25, avanza a settimana 26, torna a 25 via freccia sinistra | I piatti della settimana 25 sono ancora visibili | FR-30: ritenzione storico |
| BT-151 | 🟡 | Piano → icona storico (orologio) | Si apre la vista storico con le settimane passate in ordine decrescente | FR-30: navigazione storico |
| BT-152 | 🟡 | Storico: tocca una settimana passata | Si espande mostrando piatti e commensali per giorno (sola lettura) | FR-30: dettaglio storico |
| BT-153 | 🟡 | Lista → menu ⋮ → "Reset spesa", conferma | Tutte le spunte spariscono **e** i ricorrenti esclusi tornano in lista; righe generate, override e voci manuali restano | FR-31 v0.7.1: reset spesa (spunte + riattiva ricorrenti) |

## Da quanto non lo facciamo (P13, FR-24/25)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-160 | 🟡 | Crea un piatto, pianificalo 3 settimane fa, apri catalogo Piatti | Sotto il piatto appare "3 settimane fa" | FR-24: da quanto |
| BT-161 | 🟡 | Crea un piatto senza pianificarlo, apri catalogo | Sotto il piatto **non** compare nessuna riga di recenza (niente "mai") | FR-24 + FR-39 (09/10/2026): prima compariva "mai", che sulle ~4k ricette importate mai cucinate era rumore su ogni riga. Ordinamento "Meno recenti" e filtro "Non fatto da…" trattano ancora il mai-pianificato come il più vecchio (BT-162/163) |
| BT-162 | 🟡 | Attiva filtro "Non fatto da oltre 2 settimane" | Solo piatti con ≥2 settimane o mai appaiono | FR-25: filtro settimane |
| BT-163 | 🟡 | Attiva ordinamento "Meno recenti" | Piatti ordinati per data crescente, mai-pianificati in cima | FR-25: ordinamento |

## Sorprendimi (P14, FR-26/27)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-170 | 🟡 | Piano con 2 giorni pieni e 5 vuoti → tocca "Sorprendimi" | Solo i 5 giorni vuoti vengono riempiti; i 2 pieni restano invariati | FR-26: non sovrascrive |
| BT-171 | 🟡 | Dopo Sorprendimi, verifica che non ci siano piatti ripetuti nella settimana | Ogni piatto appare al massimo una volta | FR-26: no ripetizioni |
| BT-172 | 🟡 | Dopo Sorprendimi, tocca "Annulla" | I piatti auto-assegnati spariscono; quelli manuali restano | FR-27: annulla |
| BT-173 | 🟡 | Con pochi piatti nel catalogo (meno dei giorni vuoti), tocca "Sorprendimi" | Riempimento parziale + snackbar di avviso | FR-26: riempimento parziale |

## Ricorrenti / Sempre in lista (P15, FR-28/29)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-180 | 🔴 | Ingredienti → modifica → attiva "Sempre in lista" con qty 500g, genera lista | L'ingrediente appare nella lista con almeno 500g (sommato se anche in un piatto) | FR-28: ricorrente in lista |
| BT-181 | 🟡 | Ingrediente ricorrente q.b., genera lista | Appare come promemoria senza quantità | FR-28: ricorrente q.b. |
| BT-182 | 🟡 | Stesso ingrediente ricorrente (200g) + in un piatto (300g per 4, 4 commensali) → genera | Una sola riga con 500g | FR-28: aggregazione |
| BT-183 | 🟡 | Lista → **tieni premuta** la riga ricorrente (il tap la spunta, FR-44) → "Escludi dalla lista" | L'ingrediente scompare dalla lista globale | FR-29 v0.7.1: esclusione |
| BT-184 | 🟡 | Dopo l'esclusione, cambia il piano / rigenera più volte | L'ingrediente resta escluso (l'esclusione **persiste** tra le rigenerazioni); torna solo dopo "Reset spesa" | FR-29 v0.7.1: esclusione persiste fino al reset |
| BT-185 | 🟡 | Ingredienti → filtro "Ricorrenti" | Mostra solo gli ingredienti con "Sempre in lista" attivo | FR-28: filtro ricorrenti |

## Lista globale (FR-10/12/21 v0.7.1)

> La Lista non naviga più per settimana (la vecchia FR-32 è superata): è **una sola lista globale** che aggrega tutte le cene future (data ≥ oggi). I casi BT-200…204 sulla navigazione per settimana sono stati rimossi con la revisione v0.7.1.

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-200 | 🔴 | Pianifica cene in **due settimane diverse** (questa e la prossima) → apri Lista | Una **sola** lista mostra gli ingredienti aggregati di **tutte** le cene future; nessuna intestazione/freccia di navigazione per settimana | FR-10: lista globale |
| BT-201 | 🔴 | Aggiungi un piatto a una cena futura (qualsiasi settimana) → Lista | La lista si aggiorna da sola includendo i nuovi ingredienti, senza refresh | FR-10/21: rigenerazione globale |
| BT-202 | 🟡 | Pianifica una cena **per oggi**, poi lascia l'app aperta oltre la mezzanotte (o riaprila il giorno dopo) | Gli ingredienti di quella cena **escono** da soli dalla lista; spunte/override/voci manuali restano | FR-10: orizzonte data≥oggi + rigenerazione al cambio giorno |
| BT-203 | 🟡 | Una cena **di ieri** con un ingrediente non presente in nessuna cena futura | Quell'ingrediente **non** compare nella lista | FR-10: cene passate escluse |
| BT-204 | 🟡 | Modifica il piano (aggiungi un piatto a una cena futura) → torna su Lista e osserva la rigenerazione | La lista **resta a schermo** e si aggiorna sul posto; non sparisce lasciando uno spinner | `watchList()` creato dentro `build()`: `_generate()` fa due `setState` (spinner on/off) e ognuno rigenerava lo stream, quindi a ogni rigenerazione la spesa spariva — proprio quando il worker SQLite è più occupato e l'attesa più lunga |

## Aggiunte manuali dal catalogo (FR-13 v0.7.1)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-210 | 🔴 | Lista → FAB "Voce manuale" → digita parte di un nome | Compaiono suggerimenti dal catalogo (sottostringa, accent-insensitive); selezionando una voce si eredita reparto e unità | FR-13: lookup catalogo (niente testo libero di default) |
| BT-211 | 🔴 | Aggiungi a mano un ingrediente **già presente** in lista (dal piano) con una quantità | **Una sola** riga, quantità **sommata** (nessun doppione), raggruppata nel reparto corretto | FR-12/13: aggregazione voce manuale |
| BT-212 | 🟡 | Aggiungi a mano un ingrediente **q.b.** dal catalogo | Compare come q.b. senza quantità, nel reparto corretto; nessuna richiesta di quantità | FR-13: q.b. manuale |
| BT-213 | 🟡 | Nel picker digita un nome nuovo → "Crea «xyz»" | Se esistono simili (fuzzy) chiede conferma, poi apre il mini-form nuovo ingrediente (reparto/unità/q.b.); il testo libero passa **solo** da qui | FR-13: creazione deliberata + anti-doppione |

## Spuntati nascosti, imbuto e audit log (Addendum tab Lista, FR-32/33/34 v0.7.1)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-220 | 🔴 | Con imbuto su "nascondi" (default), spunta una voce (tap sulla riga o sulla casella, FR-44) | La voce **sparisce** dalla vista e la lista si **accorcia**; `list_check` NON viene toccato (resta spuntata sotto); compare la snackbar «✓ nome — Annulla» (BT-318) | FR-32: hide-checked è solo vista |
| BT-221 | 🟡 | Spunta **tutte** le voci di un reparto (con nascondi attivo) | Sparisce anche l'**intestazione** di quel reparto | FR-33: header reparto vuoto nascosto |
| BT-222 | 🔴 | Tap sull'**imbuto** → "mostra spuntati" | Gli spuntati riappaiono barrati e si possono **de-spuntare**; ritap → tornano nascosti | FR-33: toggle imbuto |
| BT-223 | 🟡 | Imposta "mostra", chiudi e riapri l'app | La preferenza è **ricordata** (per-dispositivo, non sincronizzata: l'altro device può differire) | FR-33: pref `shared_preferences` |
| BT-224 | 🔴 | Aggiungi a mano una voce, poi rimuovine un'altra → tap **occhio** | L'audit log mostra un evento `Aggiunto` e uno `Rimosso` con nome/quantità snapshot e ora locale, più recente in cima | FR-34: audit log append-only |
| BT-225 | 🟡 | Su Device A aggiungi una voce → osserva l'**occhio** su Device B | L'evento appare anche su B (log condiviso household) | FR-34: sync del log |
| BT-226 | 🟡 | Elimina l'ingrediente di una voce loggata → riapri l'audit log | L'evento resta **leggibile** grazie allo snapshot di nome/quantità | FR-34: snapshot durevole |
| BT-227 | ⚪ | Cambia il piano (rigenerazione automatica) e spunta/de-spunta voci | **Nessun** evento generato dalla churn automatica né da check/uncheck | FR-34: ambito limitato alle azioni utente |
| BT-280 | 🟡 | Con imbuto su "nascondi" (default): pianifica un piatto in una sera futura → **spunta** un suo ingrediente (sparisce) → pianifica **lo stesso piatto** anche la settimana prossima | L'ingrediente **ritorna visibile**, non spuntato, con la quantità **sommata** (es. 500 g → 1000 g) | Il fabbisogno raddoppiava correttamente ma `list_check` sopravviveva alla rigenerazione, e l'imbuto (default: nascondi) faceva sparire la riga **senza alcun segnale** — segnalato 08/08/2026 ("ho aggiunto la pizza a settimana prossima e gli ingredienti non sono comparsi"). Vedi `staleManualIngredientIds`. ⚠️ **Non è 🔴 per una ragione precisa**: il difetto vive interamente in `ListRepository.generate()` + una funzione pura, senza niente di specifico del browser, ed è coperto end-to-end da `list_stale_checks_test`. Metterlo nello smoke set significherebbe aggiungere a `smoke.spec.ts` un caso mai calibrato su un deploy — e un FAIL da locator lì dentro non si distingue da una regressione vera, che è esattamente la garanzia che quella suite vende |
| BT-281 | 🟡 | Spunta un ingrediente di una cena **di oggi/domani** → lascia passare il giorno (o sposta la cena nel passato) → ripianifica lo stesso piatto in una sera futura | La riga rientra in lista **non spuntata** e visibile | Spunta orfana di una lista scorrevole: la riga rinasceva già spuntata e restava invisibile per sempre (fino a "Reset spesa") |
| BT-328 | 🟡 | Imbuto di default → **+** → aggiungi dal catalogo **Carote 500 g** → **spunta** la riga (sparisce) → pianifica in una sera futura un piatto con carote (es. Polenta e brasato: 200 g a 4 coperti) → torna in Lista. Poi aggiungi a mano **Latte** e **Pane**, spunta solo il latte → ⋮ → **Reset spesa** (imbuto su "mostra spuntati") | Le carote **ritornano** visibili, non spuntate, con **200 g** (solo il piatto), **non 700**. Dopo il reset il **latte non c'è più**, il pane **sì** | Voci manuali eterne nella lista globale: una voce aggiunta a mano e già comprata non usciva mai (la ✕ c'è solo sulle voci a testo libero, il reset le conservava), si **sommava** a ogni piatto futuro con lo stesso ingrediente e la spunta azzerata (BT-280) la riportava a galla — segnalato 17/10/2026 («700 g di carote» con un piatto da 200 g), verificato sui dati dell'household. Vedi `boughtManualItemIds`; test `list_stale_checks_test` gruppo G (G1 è il caso segnalato). 🟡 per la stessa ragione di BT-280 |
| BT-282 | 🟡 | **Rimuovi** una riga generata (pressione lunga → bottom sheet → "Rimuovi dalla lista") → pianifica una nuova cena che richiede quello stesso ingrediente | La riga **ritorna** normale (non più barrata "rimosso") | L'override `removed` era permanente: una cena nuova non riusciva più a far ricomparire l'ingrediente |
| BT-283 | 🟡 | Spunta una voce, poi cambia il piano **senza toccare quell'ingrediente** (altra cena, altro ingrediente) | La voce spuntata **resta spuntata** (e nascosta) | Regressione opposta: azzerare le spunte a ogni rigenerazione violerebbe FR-21 e ricomincerebbe la spesa da capo a ogni modifica del piano |

## Sorgente ricetta e import CSV (Addendum import ricette, FR-35/36)

> BT-235…242 e BT-297…303 valgono solo per una build che **include** un batch ricette in `assets/`: dal
> 17/10/2026 il batch non è nel repository, quindi una build fatta dal repository (CI compresa) non ne ha e
> quei casi non si applicano. Per una build senza batch vale BT-329.

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-230 | 🟡 | Editor piatto → compila "Sorgente" con `Giallo Zafferano` → salva → riapri il piatto | Il campo mostra `GialloZafferano` (label curata) e nel foglio filtri del catalogo, sezione "Sorgente", c'è il chip `GialloZafferano` con l'icona libro. La **riga** del catalogo non mostra la sorgente (FR-39) | FR-35: `recipe_source` non persistito / migration `00025` non applicata |
| BT-231 | 🟡 | Ripeti su un secondo piatto scrivendo `giallozafferano`, e su un terzo scrivendo `Ricette di mamma` | I primi due finiscono sullo **stesso** valore (un solo chip nel filtro); il terzo compare come sorgente propria, senza migrazione | FR-35: vocabolario estensibile + canonicalizzazione (`giallo-zafferano` ≠ `GialloZafferano` produrrebbe due filtri per la stessa fonte) |
| BT-232 | 🔴 | Piatti → filtri → sezione "Sorgente" → seleziona una sorgente → Conferma | Restano **solo** i piatti di quella sorgente (i piatti senza sorgente sono esclusi); il badge "filtri attivi" si accende e "Azzera filtri" lo svuota | FR-35: filtro per sorgente |
| BT-233 | 🟡 | Con **nessun** piatto dotato di sorgente, apri i filtri Piatti | La sezione "Sorgente" **non compare** (niente sezione vuota) | FR-35: opzioni derivate dal catalogo (`watchDistinctSources`) |
| BT-234 | 🟡 | Piatto con sorgente **e** URL → tap sull'icona di apertura | Si apre la ricetta originale nel browser esterno; la sorgente resta solo un'etichetta | FR-35: sorgente e link sono complementari, non alternativi |
| BT-235 | 🔴 | Su un household **già seedato** (app usata da giorni), avvia una build che spedisce il batch → attendi l'import → apri Piatti | Compaiono ~2.800 ricette con portata/difficoltà/tempo e badge `GialloZafferano`; il catalogo pre-esistente è **intatto** e il seed run-once **non** viene rieseguito | FR-36: import slegato da `household.seeded_at` |
| BT-241 | 🔴 | Primo avvio su profilo pulito con il batch completo: osserva l'app durante l'import (~30.000 righe) | L'app resta **usabile** (l'import è fire-and-forget, non blocca il primo frame); i piatti compaiono progressivamente; nessun freeze della UI | import in `batch()` invece che riga per riga: con insert singole su web sarebbero decine di migliaia di round-trip al worker SQLite e l'avvio resterebbe occupato per minuti |
| BT-242 | 🟡 | Dopo l'import, Supabase → tabella `dish`: conta le righe; poi osserva un **secondo dispositivo** abbinato | Le ricette arrivano su Supabase e in sync-down sul secondo device senza errori in coda (la coda regge ~30k righe; può volerci parecchio) | volume del batch: coda di upload PowerSync bloccata o errori fatali che saltano righe |
| BT-236 | 🔴 | Riavvia l'app 2-3 volte, poi ripeti su un secondo dispositivo abbinato | Le ricette importate **non si duplicano** (né in locale né su Supabase), nemmeno con due dispositivi che importano lo stesso batch offline | FR-36: idempotenza per `(household_id, seed_key)` + id deterministico (con id random due dispositivi creerebbero due copie). **Manuale, non automatizzabile**: richiede due dispositivi abbinati e più riavvii |
| BT-237 | 🟡 | Apri una ricetta importata "per 6" nell'editor | Le quantità mostrate sono in **base 4** (es. 300 g nel CSV → 200 g), e la nota "Le quantità sono per 4 persone" è coerente | FR-36: riscalo `× 4/dosi_per` + arrotondamento centralizzato |
| BT-238 | 🟡 | Se il batch cita un ingrediente nuovo, apri Ingredienti dopo l'import | L'ingrediente esiste **una sola volta**, con reparto e unità dal seed (non "Senza reparto", non unità libera) | FR-36: creazione ingredienti mancanti, idempotente per `seed_key` |
| BT-239 | 🟡 | Rinomina una ricetta importata → riavvia l'app | Il nome modificato **resta** (l'import non sovrascrive una riga esistente) | FR-36(e): piatti importati normali ed editabili |
| BT-240 | ⚪ | Build con un batch volutamente rotto (unità fuori enum o `dosi_per=0`) → avvia | L'app **parte normalmente**; in console compare "Import ricette non valido" con l'elenco dei problemi e **nessuna** riga scritta | FR-36: errore esplicito, validazione prima della transazione, import non fatale all'avvio |
| BT-329 | 🟡 | Build fatta dal repository (**senza** batch in `assets/`), build `--profile` → primo avvio su profilo pulito → console; poi Impostazioni → Manutenzione → «Rilancia import ricette» | In console `importRecipes: RecipeImportResult(no recipe batch bundled in this build)`; nessun errore, catalogo e piatti di famiglia seedati come sempre. Lo SnackBar dice «Questa build non include un pacchetto di ricette», **non** «Import non riuscito». In Network **nessuna** richiesta a `assets/assets/import_ricette.csv` | Batch tolto dal repository (17/10/2026): l'assenza va letta dall'`AssetManifest`, non da un caricamento fallito — sul Worker un asset mancante risponde `index.html` con 200 (`not_found_handling = "single-page-application"`), e il CSV «caricato» sarebbe HTML |
| BT-330 | ⚪ | Deploy da zero **senza dati veri**: copia `test/fixtures/recipe_batch/*.csv` in `assets/` → build → primo avvio → Piatti → vista **Tutti** | Compaiono le **8** ricette «(esempio)» con portata e chip sorgente `Esempio` nel foglio filtri; «Risotto al limone (esempio)» ha 320 g di riso (480 g per 6 → base 4). Mai su un'istanza con household veri: le ricette verrebbero importate lì | Percorso dell'import su una build reale con il batch sintetico (fase 4 del rilascio): prova che il formato del fixture è quello dell'app |
| BT-316 | 🟡 | Dopo il deploy della migration `00030`: Piatti → vista **Tutti** → filtri → sezione "Sorgente"; poi seleziona **Valdemarsro** → Conferma. Ripeti sul secondo dispositivo | Nella sezione c'è un solo chip **Valdemarsro**: spariti "Familieliv Paa Budget", "Valdemarsro D" e "Valdemarsro Dk". I piatti che li avevano compaiono sotto Valdemarsro su **entrambi** i dispositivi (l'UPDATE arriva in sync-down), e quelli creati a mano restano in "Miei" | Migration `00030` (10/10/2026): sorgenti digitate a mano che spezzavano la stessa fonte in quattro chip. `recipeSourceKey` piega su una chiave nota solo la forma senza trattini, non un dominio (`valdemarsro.dk` → `valdemarsro-dk`) né il nome di una rubrica |

## Import da altre fonti (Addendum v0.9, FR-37)

> Il batch spedito unisce GialloZafferano e le ricette danesi (Valdemarsro, Arla). Le regole di conversione sono
> coperte dai test Dart (`test/tool/`); qui si verifica ciò che si vede solo nell'app.

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-297 | 🟡 | Piatti → filtri → sezione "Sorgente" | Oltre a `GialloZafferano` compaiono i chip **`Valdemarsro`** e **`Arla`** (label curate, non slug); selezionando `Arla` restano solo ricette Arla, ognuna col badge | FR-37.9: `recipe_source` non portato dal batch, o label mancanti in `knownRecipeSources` (il filtro mostrerebbe lo slug grezzo) |
| BT-298 | 🟡 | Impostazioni → lingua **English**, poi **Italiano** → Piatti → cerca `Frikadeller` e aprilo | Il nome del piatto resta **"Frikadeller"** in ogni lingua; gli **ingredienti** invece si traducono (es. `Carne macinata mista` / `Mixed mince` / `Blandingsfars`) | FR-37.7: nomi dei piatti mai tradotti; un `seed_key` di ricetta che collidesse con uno di ingrediente ne erediterebbe la traduzione (namespace condiviso, vedi `CLAUDE.md`) |
| BT-299 | 🟡 | Apri la ricetta Arla **"Lasagne"** (sorgente Arla) nell'editor | Fra gli ingredienti **non** c'è "Tomatsalat" (era la sezione Tilbehør); il concentrato di pomodoro è **140 g** (dal peso indicato "1 dåse (ca. 140 g)"), il latte **0,6 l** | FR-37.5 (contorno dentro il piatto) e FR-37.4 (indicazione di peso ignorata: "1 dåse" sarebbe diventata 400 g) |
| BT-300 | 🟡 | Pianifica **"Bøf stroganoff"** (Arla) per una cena futura → Lista | In lista **non** compare acqua (`Kildevand` / `Acqua naturale`); compaiono sedano rapa, patate e cavolo riccio della sezione "Grov selleri-kartoffelmos"/"Grønkålschips" | decisioni del PO sul PoC: righe `vand` saltate; sezioni con nome proprio tenute |
| BT-301 | 🟡 | Household già popolato col batch GZ → build che spedisce il batch esteso → attendi l'import → Piatti → filtro `GialloZafferano` | Le ricette GialloZafferano ci sono **tutte** (~2.810, nessuna sparita, nessun duplicato); le danesi si **aggiungono** | `--apply` del generatore che riscrive il CSV solo con le sorgenti dell'esecuzione: senza `PreservedRows` un batch solo danese avrebbe tolto le ricette GZ ai dispositivi nuovi. Guardato anche da `test/tool/recipe_import_test` (conteggio GZ nel CSV spedito) |
| BT-302 | 🟡 | Primo avvio su profilo pulito, build `--profile` → console. **Annota T in CLAUDE.md** («Measured cost on web») | `importRecipes: RecipeImportResult(created: 3961, …) in T ms` con T nell'ordine dei **30 s** (29,6 s il 29/09/2026: build `--profile`, Chromium headless in locale); l'app resta usabile durante l'import | costo di primo avvio del batch più grande. Un T di minuti è quasi certamente una query delle schermate aperte che si riesegue a ogni blocco, non l'import: prima della correzione era 283 s, di cui il 93% nel conteggio d'uso del catalogo Ingredienti (LEFT JOIN che non poteva usare l'indice di PowerSync) |
| BT-303 | 🟡 | Avvio **normale** (batch già importato), build `--profile` → console, poi tocca subito le tab | `importRecipes: RecipeImportResult(created: 0, skipped: 3961, …) in T ms` con T di **poche decine di ms**; nessun blocco della UI nei secondi dopo l'avvio | percorso rapido dell'import a vuoto (29/09/2026): prima costruiva il piano completo (~42k righe di CSV, ~50k id SHA-1) e leggeva tutti i piatti per scoprire che non c'era niente da fare — ~520 ms misurati sul web, sul thread principale, a ogni avvio |

## Cosa posso fare? (Addendum v0.9, FR-38)

Tutti 🟡, e non per distrazione. La modalità non scrive nulla (niente sync, niente dati a rischio). Le regole stanno in un modulo puro coperto da `what_can_i_make_test`, e il collegamento con la UI da `test/ui/what_can_i_make_screen_test.dart`. Un caso 🔴 andrebbe aggiunto a `smoke.spec.ts` senza essere mai stato calibrato su un deploy: la stessa ragione di BT-280.

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-290 | 🟡 | Piatti → chip **"Cosa posso fare?"** → nel selettore spunta due ingredienti comuni (es. `Uova`, `Zucchine`) → "Aggiungi (2)" | Il selettore si apre **da solo**, a scelta multipla, **senza** "Crea nuovo ingrediente". Al posto della ricerca compaiono i due chip. I risultati sono **ordinati per copertura**: prima "Hai tutto", poi "N di M ingredienti · Manca/Mancano K", e a parità di copertura prima chi ha meno mancanti. Tocca "Mancano K": compaiono i nomi localizzati dei mancanti, **senza** i q.b. Il conteggio "N piatti" torna | FR-38.2/3/4: ordinamento, conteggio e nomi dei mancanti, q.b. esclusi dal confronto |
| BT-291 | 🟡 | Con la modalità attiva → filtri → Sorgente `GialloZafferano` (poi aggiungi Tempo `Veloce`) → Conferma | Restano solo i piatti di quella sorgente (e veloci), **sempre in ordine di copertura**. Nel foglio filtri la sezione "Ordina per" **non c'è**. Con zero risultati: "Nessun piatto con questi ingredienti rispetta i filtri attivi" + "Azzera filtri" | FR-38.5: la modalità si compone con i filtri esistenti (AND), senza un secondo sistema di filtri |
| BT-292 | 🟡 | Scegli 2-3 ingredienti → tocca di nuovo il chip "Cosa posso fare?" (esci) → rientra. Tieni aperta la tab Network (Fetch/XHR) | All'uscita tornano la ricerca per nome e il catalogo completo. Al rientro la selezione è **vuota**: il selettore si riapre senza spunte e, se lo chiudi, la schermata chiede gli ingredienti. **Nessuna** scrittura REST (`POST`/`PATCH` su `/rest/v1/`) mentre usi la modalità, e niente compare sull'altro device | FR-38.6: selezione effimera, mai persistita né sincronizzata (fuori dalla gestione dispensa) |
| BT-293 | 🟡 | Catalogo pieno (batch FR-36, ~2.800 ricette) → modalità → aggiungi e togli in rapida successione ingredienti molto comuni (`Cipolle`, `Uova`, `Patate`) | Dopo il primo caricamento dell'indice la lista si riordina **subito** a ogni tocco: niente spinner, niente lista che resta ferma sul risultato precedente | un indice ricostruito o una query SQL per tocco (W2), oppure uno stream creato dentro `build()`: col batch completo sarebbe la stessa "schermata bloccata" di BT-260 |
| BT-294 | 🟡 | Scegli **solo** ingredienti q.b. (es. `Sale fino`, `Pinoli`) | I chip sono **attenuati**, con la spiegazione alla pressione lunga. La schermata continua a chiedere un ingrediente, con la nota sui q.b. **Non** dice "nessun piatto" | FR-38.3: i q.b. contano sempre come disponibili e non restringono nulla |
| BT-295 | ⚪ | Nella modalità tocca un risultato → si apre la **scheda** del piatto → "Modifica" → aggiungi o togli un ingrediente del piatto → salva, torna alla scheda, poi al catalogo | Si apre la scheda (FR-40), con gli ingredienti che hai marcati da un segno di spunta; "Modifica" apre il normale editor. Al rientro la copertura di quel piatto riflette la modifica e la selezione è intatta | FR-38.7 + indice riagganciato al rientro (`_reloadAfter`), per la stessa precauzione dello stream del catalogo. Dal 09/10/2026 il tap apre la scheda, non più l'editor (FR-40) |
| BT-296 | 🟡 | Nella modalità, con 2-3 ingredienti scelti → tocca la tab **Piano** → torna su **Piatti** | La modalità è **chiusa**: ricerca per nome e catalogo completo, chip "Cosa posso fare?" spento. Rientrando nella modalità la selezione è vuota. Invece aprire un piatto (BT-295) o le Impostazioni e tornare **non** chiude nulla | FR-38.6 (deciso col PO il 28/09/2026): la selezione finisce al cambio tab. L'`IndexedStack` di `app_shell` tiene viva la tab nascosta senza avvisarla, quindi senza `DishesScreen(isCurrentTab:)` la selezione sopravviverebbe al cambio tab |

## Audit 01/08/2026 — regressioni dei fix (sync, calcolo, catalogo)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-263 | 🔴 | Pianifica 2 cene con ≥3 ingredienti distinti → apri Lista → modifica il piano → lascia rigenerare | La lista mostra TUTTE le righe aggregate dopo ogni rigenerazione, non solo l'ultima | `generate()` usava `batch()` dopo il DELETE nella stessa transazione — la forma che sul backend web committava solo l'ultimo statement; con 1-2 righe il sintomo era invisibile |
| BT-264 | 🔴 | Settimana con un giorno da 3 piatti → "Copia settimana precedente" su settimana NON vuota → "Sostituisci" | Tutti e 3 i piatti compaiono nel giorno di destinazione (anche dopo un reload) | `addDishes` usava `batch()` dentro la transazione di `copyWeek`, dopo il DELETE del replace |
| BT-265 | 🔴 | PWA in background >1h (token scaduto) → riapri → spunta 2-3 voci in lista → attendi il sync | Le spunte ARRIVANO su Supabase (al più in ritardo); niente revoca silenziosa al sync-down | 401/403 classificati fatali: ogni riga in coda veniva saltata come permanente e poi revocata — le spunte del supermercato sparivano senza errori |
| BT-266 | ⚪ | Elimina un piatto importato → Impostazioni → "Rilancia import ricette" → attendi sync → reload | Il piatto reimportato RESTA (stesso id deterministico) | il raggruppamento upsert-prima/delete-dopo collassava delete-then-recreate dello stesso id in "cancellato" |
| BT-267 | 🔴 | Ingrediente "Sempre in lista" mai usato in un piatto → eliminalo dal catalogo → attendi ~15s | Resta eliminato: NON ricompare al giro di sync | `deleteIfUnused` non puliva i riferimenti lista: la FK respingeva il DELETE server-side e il sync-down resuscitava l'ingrediente |
| BT-268 | 🟡 | Aggiungi a mano "Latte intero" alla lista → fondi "Latte intero" in "Latte" → attendi ~15s | Il duplicato resta fuso; la voce manuale segue il target | `merge()` ripuntava tutto TRANNE `list_manual_item` — la FK respingeva il DELETE e il "fuso" riappariva |
| BT-269 | 🟡 | Piatto con 0,2 kg di un ingrediente (base 4) → cena da 6 → Lista | 0,3 kg, NON 0,4 | ceil secco sul drift binario: 0.2×1.5 = 0.30000000000000004 → 0,4 kg (+33%) |
| BT-270 | 🟡 | Device A: escludi un ricorrente dalla lista → guarda Device B; poi "Reset spesa" su B | B rigenera da solo (il ricorrente sparisce); dopo il reset il ricorrente RIENTRA subito su entrambi | `watchPlanHash` non osservava `list_recurring_exclusion` e il reset non rigenerava |
| BT-271 | 🟡 | Piatto con sorgente "Ricetta di famiglia" → riaprilo nell'editor → Salva senza toccare nulla → filtri | La sorgente resta UNA (`famiglia`), un solo chip | il round-trip label→slug corrompeva la chiave in `ricetta-di-famiglia` e sdoppiava il filtro |
| BT-272 | 🟡 | Settimana che inizia di domenica (Impostazioni) → guarda l'intestazione del Piano e dello Storico | Piano: intervallo = prime/ultime date della FINESTRA mostrata (dom→sab), numero settimana = settimana ISO del lunedì in finestra. Storico: sempre lun→dom ISO | `_rangeLabel` passava `week_start_day` come weekday a `dateOfIsoWeek`: header spostato fino a 6 giorni avanti rispetto alle date reali |
| BT-273 | ⚪ | "Sorprendimi" → rimuovi A MANO il piatto auto-assegnato dalla cena | Il bottone "Annulla" si spegne da solo | lo stream osservava solo `week_plan`, non `plan_day_dish` |
| BT-274 | 🟡 | Impostazioni → "Inizio settimana" → domenica → torna al Piano (senza reload); poi cambialo dall'ALTRO device | La griglia diventa SUBITO la finestra dom→sab con **date crescenti** (es. dom 2 → sab 8, la domenica PRECEDENTE al lunedì ISO), in entrambi i casi; intestazione = intervallo della finestra | due bug: (1) `weekStartDay` letto one-shot in `didChangeDependencies` — col Piano in un IndexedStack "l'impostazione non faceva niente" fino a un reload; ora `watchWeekStartDay()` (stream). (2) il vecchio riordino della settimana ISO mostrava la domenica DI CHIUSURA in testa: "dom 9" sopra "lun 3", date fuori sequenza (segnalato 04/08/2026); ora la vista è una finestra di 7 date consecutive (`planWindow`), a cavallo di due settimane ISO |
| BT-276 | 🟡 | Inizio settimana = domenica, cena pianificata sabato della finestra visibile → "Sorprendimi" → "Annulla"; poi "Copia settimana precedente" | Sorprendimi riempie SOLO i giorni visibili (inclusa la domenica a cavallo, che finisce nella settimana ISO precedente); Annulla svuota solo quelli; la copia porta la finestra precedente su quella visibile giorno-per-giorno | le azioni del Piano operavano sulla settimana ISO intera: con la finestra spostata avrebbero riempito/svuotato/copiato anche giorni non mostrati (es. la domenica di chiusura fuori vista). Primitive window-aware in `PlanRepository` (`surpriseMeWindow`, `undoSurpriseMeWindow`, `copyWindow`), test `plan_repository_test` gruppo "finestra spostata" |

## Sync più veloce 04/08/2026 — priorità bucket e batch di upload

> Contesto: un re-pair col batch FR-36 (~30k righe) lasciava il telefono "in download" per minuti prima di mostrare
> QUALSIASI cosa (segnalato 04/08/2026 su device Android reale). Le sync rules ora hanno **due bucket con priorità**
> (menu-first: tutto tranne `dish_ingredient` a priorità 1) e il connector drena la coda di upload a blocchi da 1000
> (prima 100), con la SINGOLA richiesta HTTP però limitata (250 righe/upsert, 100 id/delete): una POST monolitica da
> 1000 righe moriva "Failed to fetch" su rete mobile debole e, ritentata identica, inchiodava la prima sync (04/08). ⚠️ Il file nel repo è la **fonte di verità**: `powersync-deploy.yml` lo applica all'istanza Cloud a ogni
> push su `main` che tocca `powersync/**` (niente modifiche a mano in dashboard: verrebbero sovrascritte). Cambiare i
> bucket fa ri-sincronizzare i bucket ridefiniti anche ai device esistenti (costo una-tantum).
> Nota storage: dal SDK 2.2.0 i **nuovi** database web usano OPFS (veloce); un DB creato con SDK più vecchi resta su
> IndexedDB (lento) finché non si cancellano i dati del sito.

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-277 | 🔴 | Abbina un device pulito a un household col batch completo (o profilo vergine + bootstrap) → guarda Piano/Piatti appena l'app parte | Menu, catalogo piatti e lista compaiono in **secondi** (checkpoint priorità 1); `dish_ingredient` (~27.6k righe) continua a scaricare dietro senza bloccare la UI | bucket unico senza priorità: niente a schermo finché l'intero checkpoint da ~30k righe non è scaricato e applicato — minuti di app "vuota" (il bug vissuto il 04/08/2026) |
| BT-278 | 🟡 | Stesso scenario: apri Lista subito dopo il primo render, poi attendi il completamento del sync | La lista può nascere **parziale** ma si rigenera **da sola** quando `dish_ingredient` completa (il fingerprint diverge → FR-21); nessuna azione utente | lista generata su dati parziali che resta sbagliata dopo la fine del sync |
| BT-279 | 🟡 | Device A: escludi un ricorrente + aggiungi/rimuovi una voce manuale → Device B: osserva lista e occhio (audit log) | Esclusione ed eventi arrivano su B (sovrapposto a BT-270/BT-225, che restano i casi operativi) | sync rules in dashboard prive di `list_recurring_exclusion`/`list_event`: il repo ne era privo fino al 04/08/2026 — esclusioni e log **non sincronizzavano affatto**. Tripwire automatico: `test/sync_rules_test.dart` (ogni tabella dello schema client deve comparire nelle rules) |

## iOS PWA — safe area e viewport (bug segnalato 01/08/2026)

> Strumentazione per il telefono: apri l'app con **`?debugInsets=1`** — overlay live con `env()`, `padding`, `viewPadding`, `viewInsets` e size; niente console necessaria. I casi vanno eseguiti su iPhone REALE, in (a) tab Safari e (b) PWA installata.

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-280 | 🔴 | PWA standalone: apri a freddo → guarda la bottom nav e il FAB | Nav e FAB SOPRA l'home indicator; l'app bar sotto la status bar; nessun contenuto tagliato dal notch | l'engine Flutter web ignora `env(safe-area-inset-*)`: senza `viewport_fix.js` + `SafeAreaMediaQuery`, SafeArea è un no-op e il full-bleed copre i controlli |
| BT-281 | 🔴 | Apri un form (nuovo ingrediente) → tastiera su → scrivi → chiudi la tastiera → ripeti 4-5 volte | Il layout torna SEMPRE al suo posto: niente contenuti "slittati" sotto le barre | lo scroll del layout viewport che iOS non riavvolge al blur — l'intermittenza segnalata; recovery in `viewport_fix.js` + body `position:fixed` |
| BT-282 | 🟡 | Safari tab: scrolla per collassare la barra → torna in cima → ruota il device → ruota indietro | Header e bottom nav restano dentro l'area visibile in ogni transizione | inset non ricalcolati su rotazione (evento `forkast-safearea-changed`) |
| BT-283 | 🟡 | Manda l'app in background → riaprila (anche dopo minuti) | Nessuno shift residuo; con `?debugInsets=1` i valori tornano coerenti | scroll stantio ripristinato da iOS al resume (recovery su `visibilitychange`) |
| BT-284 | 🟡 | Picker ingredienti dalla Lista (tastiera su dall'apertura) | La voce "Crea «…»" e il fondo lista NON sono coperti dalla tastiera | `viewInsets.bottom` non applicato al foglio del picker |
| BT-285 | ⚪ | Android/desktop: giro completo dello smoke set manuale | Nessuna regressione: su non-iOS `__forkastSafeArea` vale 0 e l'override è un passthrough | il fix iOS che sborda sulle altre piattaforme |

## Manutenzione: aggiorna app e re-import (Impostazioni)

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-250 | 🔴 | Con l'app aperta, pubblica un nuovo deploy → Impostazioni → Manutenzione → "Aggiorna l'app" → Conferma | L'app si ricarica e **esegue il build nuovo** (le funzionalità appena pubblicate ci sono); i dati locali restano | PWA bloccata su un `main.dart.js` vecchio: il server serve gli asset nuovi ma il codice che li legge non gira, quindi le novità "non esistono" senza nessun errore. Serve deregistrare i SW **e** svuotare CacheStorage: solo uno dei due non basta |
| BT-251 | 🟡 | Su iPhone/Android (app nativa, non PWA) apri Impostazioni → Manutenzione | La voce "Aggiorna l'app" **non compare** (niente voce inattiva) | `canForceAppUpdate` via conditional import: su native non c'è service worker da aggiornare |
| BT-252 | 🔴 | Household già popolato → Impostazioni → "Rilancia import ricette" | SnackBar "Nessuna ricetta nuova: sono già tutte in catalogo"; **nessun duplicato** in Piatti | FR-36 idempotente per `seed_key`: un re-import manuale non deve mai duplicare |
| BT-253 | 🟡 | Device B appena abbinato, prima che il catalogo ingredienti sia sincronizzato → "Rilancia import ricette"; poi riprova a sync avvenuta | Prima: "Nessuna ricetta nuova" (l'import esce per catalogo vuoto, non scrive niente); dopo la sync: import eseguito con il conteggio | guardia sul catalogo vuoto: senza, un device appena abbinato creerebbe un catalogo parallelo |
| BT-254 | 🟡 | Durante il re-import osserva la voce di menu | Mostra uno spinner ed è non toccabile finché non finisce | doppio tap → due import concorrenti |
| BT-255 | 🔴 | Pubblica un deploy nuovo → sul telefono chiudi del tutto la PWA e riaprila (cold start, con rete) | Entro pochi secondi l'app si ricarica **da sola** ed esegue la build nuova (verifica: una funzionalità appena pubblicata c'è); i dati locali restano | auto-update silente (04/08/2026): PWA ferma a una build vecchia di settimane = "la sync è rotta" senza nessun errore — il guasto più costoso da diagnosticare finora. `maybeAutoUpdate` confronta `APP_BUILD_ID` con `/build_id.txt` (no-store) e chiama `forceAppUpdate()`; anti-loop in sessionStorage; offline → no-op |
| BT-256 | 🟡 | Con l'app aperta, riavvia/ridisegna l'istanza PowerSync (redeploy sync rules) → NON toccare il telefono per ~3 minuti | La sync si riprende **da sola**: "ultima sincronizzazione" torna fresca senza reload manuale | `SyncWatchdog` (04/08/2026): dopo un redeploy gli stream cadono e il backoff dell'SDK teneva il client "Forbundet" ma fermo per decine di minuti; il watchdog fa disconnect+connect quando c'è errore + niente checkpoint da >2 min (logica pura in `sync_health_test`) |
| BT-257 | 🟡 | Impostazioni → Manutenzione → riga "Versione build": leggila su entrambi i device, poi tap con l'app già aggiornata; ritap subito dopo un deploy nuovo | La riga mostra `#N · sha · data` (uguale sui device aggiornati — è il confronto a voce che mancava il 04/08); tap da aggiornati → "Sei già alla versione più recente"; tap con build nuova pubblicata → si aggiorna e ricarica | versioning visibile + controllo intelligente: il check manuale ignora l'anti-loop dell'auto-update (il tap è intento esplicito) e non tocca SW/cache quando non serve; "Aggiorna l'app" resta come riserva bruta in fondo |

## Keep-alive PowerSync (piano Free) e chiusura delle registrazioni (07/10/2026)

> Contesto: sul piano Free di PowerSync un'istanza **senza deploy né connessioni client per più di 7 giorni viene
> deprovisionata**; ripristinarla è un redeploy, che riprocessa tutto e ri-sincronizza ogni device (~30k righe con i
> batch ricette). `.github/workflows/powersync-keepalive.yml` (lun + gio 04:17 UTC, più a mano) si connette come
> client PowerSync reale con un'identità **senza household**: login → `/sync/stream` → primo checkpoint (zero bucket,
> zero righe) → disconnessione → logout. L'identità accede con email/password, quindi il provider Email è acceso: le
> registrazioni pubbliche restano chiuse solo grazie all'hook `before_user_created` (migration `00028`). Runbook:
> `docs/powersync_keepalive.md`; setup una-tantum: `docs/setup.md` §6. Nessuno dei due casi è nello smoke set: non
> riguardano il bundle deployato, ma config di Supabase/PowerSync/GitHub.
>
> BT-315 (10/10/2026) protegge la **quota** dello stesso piano Free dai run di questa suite: vedi "Versione
> automatizzata dello smoke set", il punto sul campione.

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-304 | 🟡 | GitHub → Actions → "PowerSync keep-alive" → *Run workflow* (`main`) → apri la run; poi dashboard PowerSync → istanza → log all'orario della run | Job `unit` e `keepalive` verdi; summary «✅ … first checkpoint in N ms — 0 buckets, 0 rows»; in PowerSync una connessione sync con client id `forkast-keepalive` (user agent `forkast-keepalive/1`) e **nessuna** operazione scaricata; l'istanza risulta attiva | Deprovisioning del piano Free dopo >7 giorni senza connessioni (una vacanza basta): il ripristino è un redeploy con reprocess completo e re-sync di tutti i device. E il keep-alive che scarica dati in silenzio: se l'identità finisce in un household o le sync rules acquisiscono un bucket non legato a `membership`, lo script fallisce con stage `payload` invece di proseguire. Alternativa scartata: redeploy schedulato delle sync rules (conta come attività ma causa proprio il reprocess) |
| BT-305 | 🟡 | Con l'hook collegato (Authentication → Hooks → Before User Created → `public.hook_before_user_created`): `curl -s -w "\n%{http_code}\n" -X POST "https://<ref>.supabase.co/auth/v1/signup" -H "apikey: <publishable key>" -H "content-type: application/json" -d '{"email":"<un tuo alias +bt305>","password":"<random lunga>"}'`; poi finestra incognito nuova → carica l'app | La signup risponde **403** `{"code":403,…,"msg":"Sign-ups are closed: only anonymous device sign-in is allowed."}` (oppure 400 `email_provider_disabled` se il provider Email è ancora spento — prima del passo 4 del setup); **nessun** utente nuovo in Authentication → Users e nessuna mail ricevuta. L'app in incognito fa comunque il bootstrap (BT-01: `auth/v1/signup` anonima → `rpc/bootstrap_household`). Se la signup email risponde 200 → **spegni subito il provider Email** e cancella l'utente creato | Provider Email acceso per l'identità keep-alive = registrazioni email pubbliche: lo switch globale "Allow new users to sign up" non si può spegnere perché blocca anche l'accesso anonimo (GoTrue controlla lo stesso flag). L'hook è l'unico cancello, ed è anche sul percorso di **ogni** bootstrap: un hook rotto o che rifiuta il payload anonimo bloccherebbe ogni device nuovo. Logica e grant dell'hook: pgTAP Group 11; il collegamento in dashboard è verificabile solo così. Verificato end to end sullo stack locale il 07/10/2026 (`supabase/config.toml` lo cabla allo stesso modo) |
| BT-315 | 🟡 | GitHub → Actions → "Browser smoke set" → *Run workflow* con `seed` = **predefinito** (variabile `BROWSER_SMOKE_SEED` non impostata) → summary e log dello step "Smoke set"; dashboard PowerSync → utilizzo prima e dopo. Poi di nuovo con `seed` = **completo** | Run predefinito: summary con «dati **campione**» e la nota che il run non misura il volume reale; nel log `[seed] batch ricette a CAMPIONE: 12 di N (giallozafferano 4, valdemarsro 4, arla 4)`; SM-7 e SM-15/16 passano lo stesso (l'attesa dell'import punta all'ultima ricetta del campione); l'utilizzo PowerSync cresce di qualche migliaio di operazioni, non di ~50k. Run completo: «dati **completo**» e `[seed] batch ricette COMPLETO: N ricette` | Quota del piano Free di PowerSync esaurita dai run della suite: ogni profilo vergine importava l'intero batch FR-36 (~50k righe fra piatti, ingredienti e tag), passate da PowerSync in upload, in sync-down su ogni device e alla pulizia. Un campione incoerente (righe ingrediente di ricette tolte) farebbe fallire l'import **in silenzio** lato app: `waitForRecipeImport` lo riporta con la causa. E la modalità completo che sparisce o non si raggiunge più senza codice: è quella che trova i bug di volume (luglio 2026) |
| BT-331 | 🟡 | (a) Repository **senza** la variabile `FORKAST_URL` (un fork, o prima di impostarla): GitHub → Actions → "Browser smoke set" → *Run workflow* con `url` vuoto. (b) Imposta la variabile al tuo deploy e rilancia. (c) In locale: `npm test` senza `FORKAST_URL` | (a) Gira solo il job **no-target**, verde, con la notice «Smoke set skipped — set the repository variable FORKAST_URL…»; il job `smoke` è *skipped*, nessun household creato. (b) Il job `smoke` gira contro quell'URL e il summary lo cita come target. (c) La suite non parte: `FORKAST_URL is not set: point it at your deployed Worker…` | Igiene della configurazione per il rilascio pubblico (18/10/2026): l'URL dell'istanza del proprietario era il default del workflow e dei fixture, quindi un fork avrebbe testato — e riempito di household di QA — l'istanza di qualcun altro. Un default silenzioso al posto dell'errore lo riporterebbe |

## Catalogo a scala (FR-39…FR-43, 09/10/2026)

> Contesto: il catalogo è passato da ~40 piatti di famiglia a **3.961 ricette** (FR-36/37), ma la UI era pensata
> per 40. Questi casi proteggono le modifiche che la riallineano alla nuova scala.
>
> Tutti 🟡: nessuno è ancora stato eseguito su un deploy, e un 🔴 in `smoke.spec.ts` mai calibrato sarebbe rumore
> (la stessa ragione di BT-280 e della sezione FR-38). La logica è coperta dai test Dart: `dish_scope_test`,
> `surprise_me_test`, `catalog_at_scale_repository_test`, `list_stale_checks_test` (gruppo F), e i widget test
> `dish_detail_screen_test`, `dish_picker_screen_test`, `dish_catalog_row_test`. L'unico effetto sullo smoke set è
> il default **"Miei"**: le ricette importate non sono più nella vista iniziale, quindi `waitForRecipeImport` passa a
> "Tutti" e poi rimette "Miei" (helper `scegliVistaPiatti`, ruolo del segmento non ancora calibrato). Il piatto di
> SM-7 è creato a mano, quindi è "Miei" anche con la sorgente GialloZafferano: SM-7, SM-10, SM-13 e SM-14 lo
> trovano nella vista di default.

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-306 | 🟡 | Catalogo pieno (batch FR-36/37) + un piatto di famiglia cucinato qualche settimana fa → Piatti → vista **Tutti** → scorri; poi apri i filtri | Le righe delle ricette importate mai cucinate mostrano **solo** nome e chip portata/difficoltà/tempo: niente "mai", niente badge sorgente. Il piatto di famiglia mostra ancora "N settimane fa". Nel foglio filtri la sezione "Sorgente" c'è ancora | FR-39: rumore di riga a 4k ricette ("mai" e la stessa sorgente ripetuti su ogni riga importata, ~2 righe di testo in più per voce). Il ritorno del badge o del "mai" sulla riga |
| BT-307 | 🟡 | Piatti → tocca una ricetta importata con link → leggi la scheda → "Apri la ricetta originale" → torna → "Modifica" → indietro. Poi il **+** in basso | La scheda è in sola lettura (nessun campo): nome, chip portata/difficoltà/tempo **e sorgente**, "N settimane fa" solo se il piatto è stato pianificato, ingredienti in base 4 con unità e la pillola q.b., la riga "Le quantità sono per 4 persone". Il link mostra il dominio e apre il sito nel browser esterno. "Modifica" apre l'editor. Il **+** apre ancora l'editor di un piatto nuovo, senza passare dalla scheda | FR-40: con 4k ricette l'atterraggio era un form modificabile; ora consultare è il default e modificare un'azione voluta. Un link non `http(s)` (es. `javascript:`) **non** compare come riga (P2.3, `parseRecipeUri`) |
| BT-308 | 🟡 | Impostazioni → inizio settimana **domenica**, commensali predefiniti **6** → scheda di un piatto → "Pianifica…" → scegli l'ultimo giorno del foglio → tab Piano | Il foglio mostra le 7 date della finestra del Piano (da domenica a sabato), con i piatti già presenti per sera e i giorni passati **disabilitati**; le frecce portano alle settimane successive (non a quelle passate). Snackbar "Pianificato per sab …". Nel Piano il piatto è su quel sabato con **6** commensali. Ripetere sullo stesso giorno → "Già pianificato per …", nessun doppione | FR-40: pianificare dalla scheda. Finestra spostata (FR-20) con coordinate ISO per giorno, commensali dal default letto in modo degradante (mai `getSingle()` sulla riga household, CLAUDE.md) |
| BT-309 | 🟡 | Piatti con il batch importato → osserva la vista di default → **Tutti** → ricarica la pagina → **Preferiti** senza stelle | Default **Miei**: i piatti di famiglia, quelli creati a mano e i preferiti; nessuna ricetta importata. "Tutti" mostra il ricettario e **resta scelto** dopo il reload (preferenza del dispositivo, non sincronizzata: l'altro device tiene la sua). "Preferiti" vuoto spiega come aggiungerne e offre "Cerca in tutti". Una ricerca che "Miei" non trova offre lo stesso "Cerca in tutti" | FR-41: con ~4k ricette il catalogo si apriva sul ricettario intero invece che sui piatti della famiglia |
| BT-310 | 🟡 | Vista **Tutti** → stella su una ricetta Valdemarsro → vista **Miei** → sull'altro dispositivo, entro ~30 s, apri Piatti → Miei | La ricetta stellata compare in "Miei" su **entrambi** i device (la stella è un dato del nucleo, sincronizzato). La stella resta accesa subito dopo il tap, senza tornare spenta per un istante | FR-41 + migration `00029` (`dish.is_favorite`): se il client va in produzione prima della migration l'upload riceve PGRST204 e la coda si ferma **per tutte le tabelle** finché la migration non arriva (by design, CLAUDE.md "Deploy ordering"). Il "torna spenta" era un rischio reale: un UPDATE attraverso le viste PowerSync non fa ri-emettere drift da solo, quindi la stella si conferma con una lettura diretta |
| BT-311 | 🟡 | Settimana vuota → **Sorprendimi** → nel foglio scegli **Miei** → Annulla → Sorprendimi → **Preferiti** con una sola stella → Annulla → riapri Sorprendimi | Con "Miei" arrivano piatti di famiglia/propri, nessuna ricetta importata mai provata. Con "Preferiti" riempie un giorno e lo dice ("Riempito 1 giorno su 7…"). Riaprendo, il foglio ha già marcata l'**ultima** scelta. "Tutti" ripropone il comportamento di prima (anche ricette mai fatte) | FR-42: con "mai pianificato" in cima e ~3,9k ricette mai cucinate, Sorprendimi proponeva sconosciuti invece di far ruotare i piatti di casa |
| BT-312 | 🟡 | Piano → una cena → "Aggiungi piatto" → osserva il picker → vista **Tutti** → filtri → portata "Unico" + "Meno recenti" → Conferma → cerca | Il picker ha la stessa vista Miei/Preferiti/Tutti del catalogo (**stessa** preferenza: cambiarla qui la cambia anche in Piatti), lo stesso foglio filtri, e righe con chip e recenza. Le righe restano caselle di spunta; "Aggiungi (N)" funziona come prima | FR-15 nel picker (M4): era una lista alfabetica piatta di ~4k caselle, con la sola ricerca per nome, nel momento in cui si decide |
| BT-313 | 🟡 | Lista con la Spesa resettata → Piatti → "Cosa posso fare?" → scegli 5 ingredienti → su un risultato "N di M · Mancano K" tocca **"Pianifica…"** → oggi → tab **Lista** (imbuto "mostra spuntati" acceso) | Snackbar "Pianificato per … · N ingredienti che hai già sono spuntati". In Lista gli ingredienti del piatto che avevi sono **spuntati**, i mancanti no. Con l'imbuto di default (spuntati nascosti) restano visibili **solo i mancanti**. Pochi secondi dopo (rigenerazione automatica) le spunte sono ancora lì | FR-43: il giro "cosa ho in casa → cosa cucino → cosa compro" si chiude pianificando. ⚠️ L'ordine pianifica → rigenera → spunta è la feature: una spunta scritta prima della rigenerazione viene azzerata da `staleManualIngredientIds` (il fabbisogno è appena comparso). Test: `list_stale_checks_test` gruppo F |
| BT-314 | 🟡 | Come BT-313, ma con un ingrediente posseduto (es. mozzarella) che serve **anche** a un'altra cena già pianificata | Quell'ingrediente resta **non spuntato**, con la quantità sommata, e la snackbar aggiunge "1 ingrediente che hai resta in lista: serve anche a un'altra cena" | FR-43: le spunte sono per ingrediente, non per cena: spuntarlo nasconderebbe anche il fabbisogno dell'altra cena — la riga che sparisce in silenzio contro cui FR-21 è stato rivisto. Si sbaglia verso la visibilità |

## Ergonomia touch (FR-44/FR-45, 10/10/2026)

> Origine: revisione UX touch col PO sull'app usata a una mano al supermercato (Requisiti §17). Niente schema, niente sync rules: la logica è coperta da `list_screen_touch_test`, `qty_field_test`, `plan_swipe_test`, `dish_editor_save_bar_test`, `screen_wakelock_test`. Qui restano le cose che solo un telefono vero dice: schermo che non si spegne, vibrazione, tastiera e home indicator, swipe dal bordo. **Nessun caso 🔴, per la stessa ragione di BT-280**: un caso mai calibrato su un deploy nello smoke set non si distingue da una regressione vera. Nessun caso dello smoke set tocca una riga della Lista per *modificarla* (SM-10/11 leggono soltanto), quindi `smoke.spec.ts` non cambia; SM-7 trova ancora «Salva» con `.first()` (è quello dell'app bar).

| ID | Pri | Passi | Atteso | Previene |
| --- | --- | --- | --- | --- |
| BT-317 | 🟡 | Lista con imbuto di default → **tocca una riga** (non la casella) | La riga si spunta e **sparisce** (nascondi spuntati); la casella fa lo stesso; le righe sono alte ≥ 56 px | FR-44: il gesto più frequente ha il bersaglio più grande (prima spuntava solo la casella e il tap apriva la modifica) |
| BT-318 | 🟡 | Subito dopo: snackbar «✓ nome — **Annulla**» → tocca Annulla | La riga **ritorna**, non spuntata; due spunte in rapida successione: la snackbar mostra **l'ultima** | FR-44: senza annullo un tocco involontario fa sparire una voce senza segnale — la snackbar è parte del gesto, non rifinitura. `list_screen_touch_test` |
| BT-319 | 🟡 | **Tieni premuta** una riga | Si apre il foglio (Modifica quantità / Rimuovi / Escludi / Ripristina); un tap **non** lo apre mai | FR-44: modificare è un'azione voluta |
| BT-320 | 🟡 | Riga **rimossa** (foglio → Rimuovi) → tocca la riga | Si apre il foglio con «Ripristina valore calcolato»; nessuna spunta | FR-44: una riga rimossa non si spunta, il tap ricade sul foglio |
| BT-321 | 🟡 | iPhone PWA (o Android Chrome): Lista a schermo → lascia il telefono fermo oltre il timeout di blocco automatico; poi vai su Piano e ripeti; poi metti l'app in background e torna su Lista | Su Lista lo schermo **resta acceso**; su Piano si spegne come al solito; tornando dal background il blocco si riprende | FR-45: `wakelock_plus` solo con Lista corrente + app in primo piano (`isCurrentTab` dalla shell, come FR-38.6) |
| BT-322 | 🟡 | Android Chrome: spunta una voce, usa lo stepper commensali, un chip dei filtri, «Sorprendimi»; conferma un «Elimina piatto» | Click leggero sulle selezioni, impatto più deciso sulla conferma distruttiva. Su iOS Safari/PWA **nessuna vibrazione e nessun errore** (il visivo — l'onda sulla riga — c'è su entrambi) | T3: `HapticFeedback` era assente; la vibrazione web non esiste su iOS |
| BT-323 | 🟡 | Editor piatto con molti ingredienti, tastiera aperta su una quantità; iOS standalone | «Salva» è anche in una **barra in basso**, sopra la tastiera e sopra l'home indicator (non coperto); quello nell'app bar resta | T4: «Salva» solo in alto a destra dopo aver scorso una lista lunga |
| BT-324 | 🟡 | Piano → swipe orizzontale **sul corpo** della griglia, a sinistra e a destra; poi swipe **dal bordo sinistro** su iOS | Il corpo cambia settimana (come ‹ ›); dal bordo è la navigazione indietro del sistema/Safari, **non** un cambio settimana, e l'app non si rompe | T4: swipe ancorato al bordo in conflitto col back di iOS |
| BT-325 | 🟡 | Editor piatto → tocca il campo quantità di una riga con «600» (e l'override in Lista, l'aggiunta manuale, la quantità di default di un ricorrente) | Tastiera decimale; il valore è **tutto selezionato**: digitare «9» dà «9», non «6009» | T5: selezione al fuoco (su web Flutter la fa già; ora è esplicita e identica su nativo) |
| BT-326 | ⚪ | Piatti: segmenti Miei/Preferiti/Tutti e «Pianifica…» sulla riga dei risultati | Bersagli a dimensione piena (niente `VisualDensity.compact`) | T5: regola «niente densità compatta» |
| BT-327 | 🟡 | BT-07 dopo la prima spunta in Lista (il wake lock carica `no_sleep.js` di `wakelock_plus` al primo uso) | Nessuna violazione CSP: lo script è same-origin (`script-src 'self'`); un report `media-src` comparirebbe **solo** su un browser senza Screen Wake Lock API (fallback a video `data:`), non sui device target | FR-45 vs CSP P2.2 |

## Storico esecuzioni (compila a ogni giro)

| Data | Build / Version ID | Smoke | Note / fail |
| --- | --- | --- | --- |
| | | | |
