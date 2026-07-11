# Re-seeding del catalogo (ingredienti + piatti)

Come rigenerare i dati "di partenza" dell'app (ingredienti, piatti, portate,
traduzioni) a partire dai file di seed.

## Cos'è "il seed"

Il seed è **client-side**: non è uno script SQL sul database, ma vive nei file
bundle dell'app e viene applicato al primo avvio di ogni household.

Sorgenti (in `assets/`):
- [`seed_ingredienti.csv`](../assets/seed_ingredienti.csv) — catalogo ingredienti (`nome,reparto,unita,qb,seed_key`)
- [`seed_piatti_template.csv`](../assets/seed_piatti_template.csv) — piatti (`nome,portata,difficolta,tempo,ricetta_url`)
- [`seed_piatti_ingredienti_template.csv`](../assets/seed_piatti_ingredienti_template.csv) — righe piatto→ingrediente (`piatto,ingrediente,quantita`)
- [`seed_translations.json`](../assets/seed_translations.json) — traduzioni it/en/da per `seed_key`

Applicati da `lib/data/seed_catalog.dart` (ingredienti) e
`lib/data/seed_dishes.dart` (piatti + portate). **Curare questi file = cambiare
il seed per tutti**: ogni nuovo household viene seminato in modo identico da
questi file.

## Quando serve un re-seed

- **Nuovi utenti**: niente da fare. Dopo il deploy, chiunque apra l'app per la
  prima volta viene seminato dai CSV correnti. Automatico.
- **Installazioni già esistenti** (es. il tuo device): le guardie anti-riseed
  (`household.seeded_at` per gli ingredienti, `dish.seed_key` per i piatti)
  impediscono di ri-seminare un household già popolato. Per aggiornarlo bisogna
  **azzerarlo** e lasciarlo ri-seminare (procedura sotto).

## Procedura

### 1. Modifica e valida i CSV

Modifica i file in `assets/`. Regole (le stesse che verifica il test):
- unità e reparti validi; enum piatti = difficoltà `facile/medio/difficile`,
  tempo `veloce/medio/lento`;
- ogni ingrediente citato nel mapping deve esistere nel catalogo (match esatto
  del nome);
- ogni nuovo ingrediente ha un `seed_key` e la traduzione it/en/da in
  `seed_translations.json`.

Valida **prima di committare**:

```bash
flutter test test/data/seed_integrity_test.dart test/data/seed_dishes_test.dart
```

`seed_integrity_test` controlla la coerenza dei file; `seed_dishes_test` prova
l'import end-to-end sui dati reali (0 ingredienti irrisolti). Committa solo a
verde.

### 2. Pubblica (deploy)

```bash
git push origin main
```

Fa partire `deploy.yml` → la PWA viene ricostruita con i CSV aggiornati. Aspetta
che **Deploy web to Cloudflare Workers** sia verde nel tab Actions. Da questo
momento i nuovi utenti hanno già il seed nuovo.

> Se non deployi, un eventuale re-seed userebbe ancora il bundle vecchio.

### 3. Svuota il database hosted (solo per aggiornare installazioni esistenti)

Supabase → **SQL Editor** (gira come superuser, RLS non blocca). ⚠️ **Cancella
tutti i dati dell'app**:

```sql
truncate table
  household, membership,
  ingredient, tag, dish, dish_tag, dish_ingredient,
  week_plan, plan_day, plan_day_dish,
  shopping_list, list_generated_row, list_override,
  list_manual_item, list_check, list_recurring_exclusion,
  pairing_code, pairing_attempt
cascade;
```

`cascade` copre le dipendenze FK. **Non** tocca `supabase_migrations.schema_migrations`,
quindi il baseline delle migration resta intatto.

### 4. Azzera i dati locali su ogni device

Cancella i dati del sito (svuota SQLite locale + sessione anonima):
- **Desktop Chrome/Edge**: F12 → Application → Storage → **Clear site data**.
- **Android Chrome**: info app / impostazioni sito dell'origine → **Cancella dati**.
- **iPhone Safari**: Impostazioni → Safari → Avanzate → Dati siti web → elimina
  l'origine dell'app (e rimuovi/riaggiungi l'icona PWA dalla Home).

### 5. Riapri l'app (serve rete)

Nuovo sign-in anonimo → `bootstrap_household` crea un household pulito →
sync-down vuoto → **i seed girano dai CSV attuali**. Verifica: nel tab **Piatti**
compare il catalogo aggiornato.

## Note

- Il full reset crea un **household nuovo** (nuova identità anonima). Per un
  utente singolo è irrilevante; se avevi un **secondo device abbinato**, va
  **ri-abbinato** (l'household vecchio è stato truncato).
- Il re-seed va fatto su **ogni** device (ognuno ha il suo storage locale).
- **Alternativa senza truncate dell'household** (per conservare lo stesso
  household): `UPDATE household SET seeded_at = NULL;` + `truncate` solo delle
  tabelle catalogo (`ingredient, tag, dish, dish_tag, dish_ingredient`) e delle
  derivate, poi lascia che il sync-down svuoti il locale e l'app ri-semini. È
  più delicata (race di sync, può servire un doppio avvio); usala solo se hai un
  motivo per non ripartire da un household pulito.
```
