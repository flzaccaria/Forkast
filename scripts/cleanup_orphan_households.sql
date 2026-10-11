-- ============================================================================
-- cleanup_orphan_households.sql — rimuove gli household di bootstrap ORFANI
-- (identità anonime morte: reinstallazioni/pulizie-dati del PWA, run QA
-- interrotti prima del marcatore '[QA]').
--
-- PERCHÉ ESISTE
--   Ogni pulizia dei dati del sito su un device crea una NUOVA identità
--   anonima ⇒ nuovo bootstrap ⇒ un household usa-e-getta con l'intero catalogo
--   seed + batch FR-36 (~30k righe l'uno). Le identità vecchie muoiono con la
--   pulizia, i loro household restano per sempre (incidente del 04/08/2026:
--   ~5 household orfani in un giorno di debugging). Non rompono nulla, ma
--   sono zavorra per il DB e per il reprocessing delle sync rules PowerSync.
--
-- COME RICONOSCE UN ORFANO (tutte le condizioni)
--   1. al massimo UNA membership (l'household di famiglia ne ha ≥2);
--   2. nessun contenuto utente: nessun dish con seed_key IS NULL e nessuna
--      cena pianificata (plan_day_dish) — stesso criterio del guard
--      device_has_data (migration 00031; prima contava qualunque week_plan,
--      ma basta aprire una cena per crearne una vuota);
--   3. più vecchio di c_min_age — per non toccare un bootstrap in corso
--      (uno smoke run Playwright, o un device reale appena installato).
--
-- ⚠️ QUANDO È SICURO LANCIARLO
--   SOLO quando ogni device reale della famiglia è APPAIATO (membro di un
--   household con ≥2 membri). Un telefono reale bootstrappato che DEVE ancora
--   fare il pairing è indistinguibile da un orfano: cancellarlo non perde dati
--   utente (non ne ha, per il criterio 2) ma costringe il device a
--   ri-bootstrappare. Il redeem_pairing_code (00026) cancella da solo
--   l'household di bootstrap del device che si appaia: dopo un pairing
--   riuscito, ciò che resta con 1 membro è orfano per costruzione.
--
-- USO (SQL Editor della dashboard Supabase)
--   1. Esegui il SELECT di ispezione qui sotto: elenca i candidati.
--   2. Verifica che nessun id sia un device vivo non ancora appaiato.
--   3. Nel blocco DO, cambia  c_apply := false  in  true  ed eseguilo.
--   4. Rilancia il SELECT: deve tornare vuoto.
--   (Via psql funziona identico; niente variabili \set, è tutto nel file.)
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1) ISPEZIONE (non cancella nulla): i candidati e il loro peso in righe.
-- ----------------------------------------------------------------------------
SELECT h.id,
       h.created_at,
       (SELECT count(*) FROM membership m       WHERE m.household_id = h.id) AS members,
       (SELECT count(*) FROM dish d             WHERE d.household_id = h.id) AS seed_dishes,
       (SELECT count(*) FROM dish_ingredient di WHERE di.household_id = h.id) AS dish_ingredient_rows,
       (SELECT count(*) FROM shopping_list s    WHERE s.household_id = h.id) AS shopping_lists
  FROM household h
 WHERE h.created_at < now() - interval '6 hours'          -- = c_min_age sotto
   AND (SELECT count(*) FROM membership m WHERE m.household_id = h.id) <= 1
   AND NOT EXISTS (SELECT 1 FROM dish d
                    WHERE d.household_id = h.id AND d.seed_key IS NULL)
   AND NOT EXISTS (SELECT 1 FROM plan_day_dish p WHERE p.household_id = h.id)
 ORDER BY h.created_at;

-- ----------------------------------------------------------------------------
-- 2) CANCELLAZIONE. Predicato IDENTICO al SELECT sopra. Parte in dry-run:
--    metti c_apply := true per cancellare davvero.
-- ----------------------------------------------------------------------------
DO $cleanup$
DECLARE
    c_apply   CONSTANT boolean  := false;   -- ⇐ true per cancellare
    c_min_age CONSTANT interval := interval '6 hours';
    c_max     CONSTANT int      := 50;      -- rete di sicurezza sul n. di household

    -- Ordine di cancellazione: NESSUNA FK verso household(id) ha ON DELETE
    -- CASCADE (00001), quindi ogni figlia va svuotata prima di household.
    -- Rispecchia tests.household_tables_delete_order() in supabase/seed.sql
    -- e c_order in cleanup_qa_households.sql: list_* prima di shopping_list e
    -- di ingredient (FK ingredient_id NO ACTION), dish_ingredient/dish_tag
    -- prima di dish/tag/ingredient, la catena piano dal basso.
    c_order CONSTANT text[] := ARRAY[
        'list_event', 'list_check', 'list_recurring_exclusion',
        'list_override', 'list_generated_row', 'list_manual_item',
        'shopping_list', 'plan_day_dish', 'plan_day', 'week_plan',
        'dish_ingredient', 'dish_tag', 'dish', 'tag', 'ingredient',
        'membership', 'pairing_code'
    ];

    v_targets uuid[];
    v_n       int;
    v_stray   text;
    v_tbl     text;
    v_rows    bigint;
    v_total   bigint := 0;
BEGIN
    -- Tripwire: una tabella con household_id fuori da c_order farebbe fallire
    -- la DELETE finale per FK, o lascerebbe orfani silenziosi.
    SELECT string_agg(c.table_name, ', ' ORDER BY c.table_name)
      INTO v_stray
      FROM information_schema.columns c
      JOIN information_schema.tables t
        ON t.table_schema = c.table_schema AND t.table_name = c.table_name
     WHERE c.table_schema = 'public'
       AND c.column_name  = 'household_id'
       AND t.table_type   = 'BASE TABLE'
       AND c.table_name <> ALL (c_order);

    IF v_stray IS NOT NULL THEN
        RAISE EXCEPTION
            'Tabelle con household_id assenti dall''ordine di cancellazione: %. '
            'Aggiungile a c_order (e agli equivalenti in cleanup_qa_households.sql '
            'e supabase/seed.sql).', v_stray;
    END IF;

    SELECT array_agg(h.id ORDER BY h.created_at)
      INTO v_targets
      FROM household h
     WHERE h.created_at < now() - c_min_age
       AND (SELECT count(*) FROM membership m WHERE m.household_id = h.id) <= 1
       AND NOT EXISTS (SELECT 1 FROM dish d
                        WHERE d.household_id = h.id AND d.seed_key IS NULL)
       AND NOT EXISTS (SELECT 1 FROM plan_day_dish p WHERE p.household_id = h.id);

    v_n := coalesce(array_length(v_targets, 1), 0);

    IF v_n = 0 THEN
        RAISE NOTICE 'Nessun household orfano da rimuovere (età minima: %).', c_min_age;
        RETURN;
    END IF;

    IF v_n > c_max THEN
        RAISE EXCEPTION
            'Trovati % household candidati, oltre il limite di sicurezza di %. '
            'Controlla il predicato; se il numero è legittimo alza c_max.', v_n, c_max;
    END IF;

    RAISE NOTICE '% household orfani candidati: %', v_n, array_to_string(v_targets, ', ');

    FOREACH v_tbl IN ARRAY c_order LOOP
        IF c_apply THEN
            EXECUTE format('DELETE FROM %I WHERE household_id = ANY($1)', v_tbl)
              USING v_targets;
            GET DIAGNOSTICS v_rows = ROW_COUNT;
        ELSE
            EXECUTE format('SELECT count(*) FROM %I WHERE household_id = ANY($1)', v_tbl)
               INTO v_rows USING v_targets;
        END IF;
        v_total := v_total + v_rows;
        IF v_rows > 0 THEN
            RAISE NOTICE '  % %', rpad(v_tbl, 28), v_rows || ' righe';
        END IF;
    END LOOP;

    IF c_apply THEN
        DELETE FROM household WHERE id = ANY(v_targets);
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        RAISE NOTICE 'FATTO: % household rimossi, % righe figlie.', v_rows, v_total;
    ELSE
        RAISE NOTICE 'DRY-RUN: nessuna cancellazione. Metti c_apply := true per '
                     'rimuovere % household e % righe figlie.', v_n, v_total;
    END IF;
END;
$cleanup$;
