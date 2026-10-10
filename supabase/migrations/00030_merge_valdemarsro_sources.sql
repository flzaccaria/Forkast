-- 00030 — Correzione dati: tre sorgenti ricetta scritte a mano diventano
-- `valdemarsro` (FR-35).
--
-- Chiesto dal PO il 10/10/2026. Nel foglio filtri del catalogo, sezione
-- "Sorgente", comparivano accanto a "Valdemarsro" tre chip che sono la stessa
-- fonte: "Familieliv Paa Budget", "Valdemarsro D" e "Valdemarsro Dk". Non
-- vengono dal batch FR-36/37 (i CSV spediti hanno solo `giallozafferano`,
-- `arla` e `valdemarsro`): sono valori digitati nel campo "Sorgente"
-- dell'editor su piatti del nucleo. L'editor li salva normalizzati
-- (`recipeSourceKey`) e la label di uno slug sconosciuto è lo slug con le
-- iniziali maiuscole, quindi i valori in tabella sono esattamente quelli sotto.
-- `recipeSourceKey` piega su una chiave nota solo la forma senza trattini
-- ("Giallo Zafferano" → `giallozafferano`), non un dominio come
-- "valdemarsro.dk" né un nome di rubrica: per questo serviva una correzione dei
-- dati e non del codice.
--
-- Proprietà volute:
--  · **Idempotente**: dopo il primo giro nessuna riga ha più quei valori.
--  · **Su tutti gli household**, per valore: lo slug è lo stesso ovunque.
--  · **Si propaga da sola**: `dish` è nella pubblicazione `powersync`, quindi
--    l'UPDATE arriva a ogni dispositivo in sync-down. `updated_at` si aggiorna
--    come in 00027.
--  · **Nessun cambio di visibilità**: un piatto creato a mano (`seed_key` null)
--    resta in "Miei" (FR-41) qualunque sia la sorgente.
--  · **No-op su database vuoto**: su un `supabase db reset` pulito non c'è nulla
--    da aggiornare, quindi non serve un test pgTAP nuovo. Niente tabelle, RLS o
--    pubblicazione toccate; nessun vincolo d'ordine col deploy del client.
--
-- ─────────────────────────────────────────────────────────────────────────────
-- ANTEPRIMA (facoltativa, da lanciare a mano nel SQL Editor prima di applicare):
--
--   SELECT household_id, name, recipe_source
--     FROM dish
--    WHERE recipe_source IN
--          ('familieliv-paa-budget', 'valdemarsro-d', 'valdemarsro-dk')
--    ORDER BY recipe_source, name;
-- ─────────────────────────────────────────────────────────────────────────────

UPDATE dish
   SET recipe_source = 'valdemarsro',
       updated_at    = now()
 WHERE recipe_source IN ('familieliv-paa-budget', 'valdemarsro-d', 'valdemarsro-dk');
