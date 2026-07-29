-- 00024 — plan_day.day_of_week: allinea il CHECK alla convenzione del client.
--
-- Bug: lo schema iniziale (00001) definiva
--     day_of_week INT NOT NULL CHECK (day_of_week BETWEEN 0 AND 6)
-- ma il client usa la convenzione `DateTime.weekday` (1 = lunedì … 7 = domenica),
-- documentata in CLAUDE.md e implementata in `lib/core/week.dart`
-- (`orderedWeekdays`, `dateOfIsoWeek`, `isPlanDayInHorizon`).
--
-- Conseguenza: ogni riga di domenica (day_of_week = 7) violava il CHECK.
-- Essendo un errore di classe 23 (integrity constraint), `isFatalUploadError`
-- in `lib/data/powersync_connector.dart` la classifica come permanente: la
-- operazione viene loggata e SALTATA per non bloccare la coda. Il server non
-- riceve mai la riga e il sync-down successivo la revoca in locale.
-- Effetto per l'utente: la cena di domenica (piatti e commensali) sparisce da
-- sola dopo pochi secondi, senza nessun errore visibile. Lunedì→sabato
-- funzionavano perché 1..6 rientrano nel CHECK.
--
-- Il valore 0 non è mai stato scritto da nessun client: la convenzione 0..6 non
-- è mai esistita nel codice. L'UPDATE difensivo qui sotto rimappa comunque
-- eventuali righe legacy 0 → 7 (in entrambe le convenzioni 0 sarebbe domenica),
-- saltando i casi in cui esiste già la domenica per quella settimana, che
-- violerebbero UNIQUE(week_plan_id, day_of_week).

UPDATE plan_day p
SET day_of_week = 7
WHERE p.day_of_week = 0
  AND NOT EXISTS (
    SELECT 1 FROM plan_day q
    WHERE q.week_plan_id = p.week_plan_id
      AND q.day_of_week = 7
  );

ALTER TABLE plan_day
  DROP CONSTRAINT IF EXISTS plan_day_day_of_week_check;

ALTER TABLE plan_day
  ADD CONSTRAINT plan_day_day_of_week_check
  CHECK (day_of_week BETWEEN 1 AND 7);
