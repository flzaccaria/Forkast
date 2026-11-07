-- ============================================================================
-- cleanup_qa_households.sql — rimuove gli household orfani creati dallo smoke
-- set Playwright (test/browser/).
--
-- PERCHÉ ESISTE
--   Ogni run dello smoke set parte da un context Playwright vergine: nuovo
--   utente anonimo Supabase ⇒ nuovo bootstrap ⇒ un household nuovo, col
--   catalogo seed completo (~190 ingredienti + piatti). È voluto — è ciò che
--   BT-01/SM-5/SM-6 devono osservare — ma girando la suite a ogni deploy si
--   accumulano indefinitamente.
--
-- COME RICONOSCE UN HOUSEHOLD DI QA (tutte e tre le condizioni)
--   1. contiene un ingrediente O un piatto il cui nome inizia per '[QA]'
--      (li crea `qaName()` in test/browser/fixtures/forkast.ts);
--   2. ha AL MASSIMO TRE membership — era "al massimo una", alzato a due il
--      04/08/2026 per la suite di pairing a due dispositivi
--      (test/browser/pairing.spec.ts), e a tre il 05/11/2026 per SM-17, che
--      unisce allo stesso household un terzo profilo dal gate di bootstrap
--      chiuso (A, B, C). Il discriminante vero resta il marker '[QA]' della
--      condizione 1; una famiglia reale con dati chiamati '[QA] …' non esiste
--      per costruzione (la vostra ne è priva);
--   3. è più vecchio di :min_age_hours — non tocca un run in corso.
--
-- ⚠️ LIMITE NOTO: un run che muore PRIMA di SM-5 non crea nessun marcatore
--   '[QA]', quindi il suo household resta e va rimosso a mano. È deliberato:
--   il marcatore è l'unico segnale sicuro, e un'euristica più larga
--   ("household con una sola membership e nessun piano") rischierebbe di
--   cancellare un dispositivo appena bootstrappato di un utente vero.
--
-- USO
--   Dry-run (default, non cancella nulla):
--     psql "$SUPABASE_DB_URL" -f scripts/cleanup_qa_households.sql
--   Cancella davvero:
--     psql "$SUPABASE_DB_URL" -v apply=true -f scripts/cleanup_qa_households.sql
--   Parametri: -v min_age_hours=6 -v max_delete=100
--
-- Gira in un'unica transazione: se l'ultima DELETE fallisce per un vincolo FK,
-- si annulla tutto e non restano household mezzi svuotati.
-- ============================================================================

\set ON_ERROR_STOP on

\if :{?apply}          \else \set apply          false \endif
\if :{?min_age_hours}  \else \set min_age_hours  2     \endif
\if :{?max_delete}     \else \set max_delete     50    \endif

-- I parametri passano da GUC di sessione: psql NON interpola le :variabili
-- dentro una stringa dollar-quoted, quindi il blocco DO non potrebbe leggerle
-- direttamente.
\o /dev/null
SELECT set_config('forkast.apply',         :'apply',         false),
       set_config('forkast.min_age_hours', :'min_age_hours', false),
       set_config('forkast.max_delete',    :'max_delete',    false);
\o

BEGIN;

DO $cleanup$
DECLARE
    -- Ordine di cancellazione. NESSUNA FK verso household(id) ha ON DELETE
    -- CASCADE (00001), quindi ogni tabella figlia va svuotata a mano prima di
    -- household. L'ordine rispecchia tests.household_tables_delete_order()
    -- in supabase/seed.sql, che la suite pgTAP già usa per smontare le
    -- fixture: le righe list_* prima di shopping_list e di ingredient
    -- (ingredient_id è NO ACTION, non CASCADE), dish_ingredient/dish_tag
    -- prima di dish/tag/ingredient, la catena piano dal basso.
    c_order CONSTANT text[] := ARRAY[
        'list_event', 'list_check', 'list_recurring_exclusion',
        'list_override', 'list_generated_row', 'list_manual_item',
        'shopping_list', 'plan_day_dish', 'plan_day', 'week_plan',
        'dish_ingredient', 'dish_tag', 'dish', 'tag', 'ingredient',
        'membership', 'pairing_code'
    ];

    v_apply   boolean  := current_setting('forkast.apply')::boolean;
    v_min_age interval := (current_setting('forkast.min_age_hours') || ' hours')::interval;
    v_max     int      := current_setting('forkast.max_delete')::int;

    v_targets uuid[];
    v_n       int;
    v_stray   text;
    v_tbl     text;
    v_rows    bigint;
    v_total   bigint := 0;
BEGIN
    ----------------------------------------------------------------
    -- Tripwire: una tabella con household_id fuori da c_order farebbe
    -- fallire la DELETE finale per FK (o, peggio, lascerebbe righe orfane
    -- se un domani acquisisse ON DELETE CASCADE). Stessa regola già scritta
    -- in CLAUDE.md per tests.household_tables_delete_order().
    ----------------------------------------------------------------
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
            'Aggiungile a c_order in scripts/cleanup_qa_households.sql '
            '(e a tests.household_tables_delete_order() in supabase/seed.sql).', v_stray;
    END IF;

    ----------------------------------------------------------------
    -- Identificazione
    ----------------------------------------------------------------
    SELECT array_agg(h.id ORDER BY h.created_at)
      INTO v_targets
      FROM household h
     WHERE h.created_at < now() - v_min_age
       -- ≤ 3: la suite di pairing (pairing.spec.ts) unisce tre profili QA
       -- (SM-15 + SM-17).
       AND (SELECT count(*) FROM membership m WHERE m.household_id = h.id) <= 3
       AND ( EXISTS (SELECT 1 FROM ingredient i
                      WHERE i.household_id = h.id AND i.name LIKE '[QA]%')
          OR EXISTS (SELECT 1 FROM dish d
                      WHERE d.household_id = h.id AND d.name LIKE '[QA]%') );

    v_n := coalesce(array_length(v_targets, 1), 0);

    IF v_n = 0 THEN
        RAISE NOTICE 'Nessun household di QA da rimuovere (età minima: %).', v_min_age;
        RETURN;
    END IF;

    -- Rete di sicurezza: se il predicato dovesse allargarsi per un errore
    -- futuro, meglio fermarsi che svuotare il database di famiglia.
    IF v_n > v_max THEN
        RAISE EXCEPTION
            'Trovati % household candidati, oltre il limite di sicurezza di %. '
            'Controlla il predicato prima di procedere; se il numero è legittimo '
            'rilancia con -v max_delete=%.', v_n, v_max, v_n;
    END IF;

    RAISE NOTICE '% household di QA candidati (età > %, max %):', v_n, v_min_age, v_max;
    RAISE NOTICE '  %', array_to_string(v_targets, ', ');

    ----------------------------------------------------------------
    -- Conteggio / cancellazione, tabella per tabella
    ----------------------------------------------------------------
    FOREACH v_tbl IN ARRAY c_order LOOP
        IF v_apply THEN
            EXECUTE format('DELETE FROM %I WHERE household_id = ANY($1)', v_tbl)
              USING v_targets;
            GET DIAGNOSTICS v_rows = ROW_COUNT;
        ELSE
            EXECUTE format('SELECT count(*) FROM %I WHERE household_id = ANY($1)', v_tbl)
               INTO v_rows USING v_targets;
        END IF;

        v_total := v_total + v_rows;
        -- rpad(), non '%-28s': RAISE di plpgsql non supporta le larghezze in
        -- stile printf — '%' è un segnaposto secco e '-28s' finirebbe stampato
        -- alla lettera.
        IF v_rows > 0 THEN
            RAISE NOTICE '  % %', rpad(v_tbl, 28), v_rows || ' righe';
        END IF;
    END LOOP;

    IF v_apply THEN
        DELETE FROM household WHERE id = ANY(v_targets);
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        RAISE NOTICE '  % %', rpad('household', 28), v_rows || ' righe';
        RAISE NOTICE 'FATTO: % household rimossi, % righe figlie.', v_rows, v_total;
    ELSE
        RAISE NOTICE '  % %', rpad('household', 28), v_n || ' righe';
        RAISE NOTICE 'DRY-RUN: nessuna cancellazione. Rilancia con -v apply=true '
                     'per rimuovere % household e % righe figlie.', v_n, v_total;
    END IF;
END;
$cleanup$;

COMMIT;
