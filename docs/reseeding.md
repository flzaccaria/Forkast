# Re-seeding the catalog (ingredients + dishes)

How to regenerate the app's "starting" data (ingredients, dishes, courses,
translations) from the seed files.

## What "the seed" is

The seed is **client-side**: it is not an SQL script on the database, it lives
in the app's bundled files and is applied at the first launch of each household.

Sources (in `assets/`):
- [`seed_ingredienti.csv`](../assets/seed_ingredienti.csv) — ingredient catalog (`nome,reparto,unita,qb,seed_key`)
- [`seed_piatti_template.csv`](../assets/seed_piatti_template.csv) — dishes (`nome,portata,difficolta,tempo,ricetta_url`)
- [`seed_piatti_ingredienti_template.csv`](../assets/seed_piatti_ingredienti_template.csv) — dish→ingredient rows (`piatto,ingrediente,quantita`)
- [`seed_translations.json`](../assets/seed_translations.json) — it/en/da translations per `seed_key`

Applied by `lib/data/seed_catalog.dart` (ingredients) and
`lib/data/seed_dishes.dart` (dishes + courses). **Curating these files = changing
the seed for everyone**: every new household is seeded identically from
these files.

## When a re-seed is needed

- **New users**: nothing to do. After the deploy, anyone opening the app for the
  first time is seeded from the current CSVs. Automatic.
- **Existing installations** (e.g. your device): the anti-reseed guards
  (`household.seeded_at` for the ingredients, `dish.seed_key` for the dishes)
  prevent re-seeding an already populated household. To update it you have to
  **reset it** and let it re-seed (procedure below).
- **A new dish row needs no reset**: the dish guard is per `seed_key`, so a dish
  added to the CSV reaches existing households at their next launch. Its
  ingredients must already be in that household's catalog (unresolved rows are
  skipped). Edits to dishes already seeded still don't propagate.

## Procedure

### 1. Edit and validate the CSVs

Edit the files in `assets/`. Rules (the same ones the test checks):
- valid units and departments; dish enums = difficulty `facile/medio/difficile`,
  time `veloce/medio/lento`;
- every ingredient cited in the mapping must exist in the catalog (exact match
  on the name);
- every new ingredient has a `seed_key` and the it/en/da translation in
  `seed_translations.json`.

Validate **before committing**:

```bash
flutter test test/data/seed_integrity_test.dart test/data/seed_dishes_test.dart
```

`seed_integrity_test` checks the consistency of the files; `seed_dishes_test` tests
the end-to-end import on the real data (0 unresolved ingredients). Commit only
when green.

### 2. Publish (deploy)

```bash
git push origin main
```

It triggers `deploy.yml` → the PWA is rebuilt with the updated CSVs. Wait
for **Deploy web to Cloudflare Workers** to turn green in the Actions tab. From
this moment new users already get the new seed.

> If you don't deploy, any re-seed would still use the old bundle.

### 3. Empty the hosted database (only to update existing installations)

Supabase → **SQL Editor** (runs as superuser, RLS doesn't block it). ⚠️ **Deletes
all the app's data**:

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

`cascade` covers the FK dependencies. It does **not** touch `supabase_migrations.schema_migrations`,
so the migration baseline stays intact.

### 4. Reset the local data on every device

Clear the site data (empties the local SQLite + the anonymous session):
- **Desktop Chrome/Edge**: F12 → Application → Storage → **Clear site data**.
- **Android Chrome**: app info / site settings of the origin → **Clear data**.
- **iPhone Safari**: Settings → Safari → Advanced → Website Data → delete
  the app's origin (and remove/re-add the PWA icon from the Home Screen).

### 5. Reopen the app (network needed)

New anonymous sign-in → `bootstrap_household` creates a clean household →
empty sync-down → **the seeds run from the current CSVs**. Check: in the **Piatti**
(Dishes) tab the updated catalog appears.

## Notes

- The full reset creates a **new household** (new anonymous identity). For a
  single user it makes no difference; if you had a **second paired device**, it
  has to be **re-paired** (the old household has been truncated).
- The re-seed has to be done on **every** device (each one has its own local storage).
- **Alternative without truncating the household** (to keep the same
  household): `UPDATE household SET seeded_at = NULL;` + `truncate` of only the
  catalog tables (`ingredient, tag, dish, dish_tag, dish_ingredient`) and of the
  derived ones, then let the sync-down empty the local data and the app re-seed. It is
  more delicate (sync races, it may take two launches); use it only if you have a
  reason not to start over from a clean household.
```
