-- 00027 — Correzione dati: quantità del seed scritte nell'unità sbagliata.
--
-- Segnalato l'08/08/2026: la lista della spesa chiedeva "250 pz di peperoni".
-- `assets/seed_piatti_ingredienti_template.csv` portava il piatto "Barbeque"
-- scritto interamente in GRAMMI, ma Peperoni/Zucchine/Melanzane il catalogo li
-- conta a PEZZI; la colonna `quantita` non porta l'unità e l'importer scrive il
-- numero così com'è, quindi niente lo intercettava. Stessa svista su Lasagne
-- (500 g di sfoglie su un ingrediente `pz`) e, nel verso opposto, su Carote e
-- Zucca (un CONTEGGIO scritto su un ingrediente in grammi: "2" voleva dire due
-- carote, e in lista diventava 2 g).
--
-- Il CSV è già corretto, ma `seedDishesIfNeeded` è idempotente per `seed_key`:
-- salta i piatti già presenti, quindi da solo non tocca gli household esistenti.
-- Questa migration porta la correzione ai dati già seminati.
--
-- Le conversioni usano i pesi-pezzo curati nel mapping locale della sorgente italiana
-- (Peperoni 200 g, Zucchine 200 g, Melanzane 300 g, Lasagne 250 g/confezione,
-- Carote 80 g), non stime improvvisate.
--
-- Proprietà volute:
--  · **Idempotente**: aggiorna solo le righe ancora ferme al valore sbagliato.
--    Rieseguirla non fa nulla.
--  · **Non distruttiva**: se qualcuno ha già corretto a mano — o ha adattato la
--    ricetta ai propri gusti — il valore non corrisponde più e la riga viene
--    lasciata stare. Una correzione automatica non deve sovrascrivere una
--    decisione dell'utente.
--  · **Su tutti gli household**: la chiave è (dish.seed_key, ingredient.seed_key),
--    non l'id — stabile fra dispositivi, e insensibile a rinomine e traduzioni
--    (`name_modified`), che agiscono solo sul nome visualizzato.
--  · **No-op su database vuoto**: su un `supabase db reset` pulito non c'è nulla
--    da aggiornare, quindi non serve nessun test pgTAP nuovo.
--
-- Da qui in avanti la classe di difetto è coperta da una sentinella nei test:
-- `seed_integrity_test`, gruppo "quantità coerenti con l'unità".
--
-- ─────────────────────────────────────────────────────────────────────────────
-- ANTEPRIMA (facoltativa, da lanciare a mano nel SQL Editor prima di applicare):
-- mostra esattamente le righe che verrebbero toccate, senza scrivere nulla.
--
--   SELECT d.household_id, d.name AS piatto, i.name AS ingrediente,
--          di.qty_base4 AS adesso, f.corretto AS diventa, i.unit
--     FROM (VALUES
--       ('barbeque','peperoni',250::real,1::real),
--       ('barbeque','zucchine',250::real,1::real),
--       ('barbeque','melanzane',250::real,1::real),
--       ('lasagne','lasagne-sheets',500::real,2::real),
--       ('pasta-al-ragu','carote',2::real,160::real),
--       ('lasagne','carote',2::real,160::real),
--       ('risotto-alla-zucca','zucca',1::real,500::real)
--     ) AS f(dish_key, ing_key, sbagliato, corretto)
--     JOIN dish d       ON d.seed_key = f.dish_key
--     JOIN ingredient i ON i.seed_key = f.ing_key
--                      AND i.household_id = d.household_id
--     JOIN dish_ingredient di ON di.dish_id = d.id
--                            AND di.ingredient_id = i.id
--    WHERE di.qty_base4 IS NOT DISTINCT FROM f.sbagliato;
--
-- Atteso: fino a 7 righe per household seminato.
-- ─────────────────────────────────────────────────────────────────────────────

WITH fix(dish_key, ing_key, sbagliato, corretto) AS (
    VALUES
        -- grammi scritti su un ingrediente contato a pezzi
        ('barbeque',           'peperoni',       250::real,   1::real),
        ('barbeque',           'zucchine',       250::real,   1::real),
        ('barbeque',           'melanzane',      250::real,   1::real),
        ('lasagne',            'lasagne-sheets', 500::real,   2::real),
        -- verso opposto: un conteggio scritto su un ingrediente in grammi
        ('pasta-al-ragu',      'carote',           2::real, 160::real),
        ('lasagne',            'carote',           2::real, 160::real),
        ('risotto-alla-zucca', 'zucca',            1::real, 500::real)
)
UPDATE dish_ingredient di
   SET qty_base4  = f.corretto,
       updated_at = now()
  FROM fix f
  JOIN dish d       ON d.seed_key = f.dish_key
  JOIN ingredient i ON i.seed_key = f.ing_key
                   -- Il vincolo di unicità di `seed_key` è per household: senza
                   -- questo, due household seminati si incrocerebbero fra loro.
                   AND i.household_id = d.household_id
 WHERE di.dish_id       = d.id
   AND di.ingredient_id = i.id
   AND di.qty_base4 IS NOT DISTINCT FROM f.sbagliato;
