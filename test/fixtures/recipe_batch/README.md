# Synthetic recipe batch (test fixture)

Eight **invented** recipes in the exact format of the FR-36 import
(`assets/import_ricette.csv` + `assets/import_ricette_ingredienti.csv`). No
third-party content: names, quantities and `example.org` links are made up, and
the `recipe_source` slug `esempio` names no real site.

The real batch is not in the repository. Each deployer generates their own with
`tool/recipe_import.dart`, for private use. This fixture stands in for it:

- **Dart tests** (`import_recipes_test`, `seed_integrity_test`,
  `powersync_query_plan_test`) import it to exercise deterministic ids, base-4
  rescaling, creation of missing catalog ingredients and idempotent re-runs.
- **A from-zero deploy** can copy both files into `assets/` to see the import
  work end to end. Do not do this on an instance whose households hold real
  data: the recipes would be imported into them.

Every ingredient name must exist in `assets/seed_ingredienti.csv`. Quantities
are for `dosi_per` people (the import rescales them to base 4), and q.b.
ingredients have an empty quantity.
