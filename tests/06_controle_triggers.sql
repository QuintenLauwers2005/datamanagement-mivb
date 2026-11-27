-- =====================================================================
-- 06_controle_triggers.sql
-- Uit te voeren als MIVB na 07_triggers.sql, als script (F5)
--
-- Hier testen we de twee triggers op storing:
--   * vult de eindtijd zichzelf in als een storing opgelost wordt?
--   * komt elke wijziging in het logboek?
-- We maken een paar teststoringen, passen ze aan, en kijken wat er in
-- storing_log verschijnt. Op het einde draaien we alles terug (ROLLBACK).
-- =====================================================================

-- 1. Welke triggers bestaan er?
--    Je zou er twee moeten zien op STORING, allebei ENABLED.
SELECT trigger_name, trigger_type, triggering_event, table_name, status
FROM   user_triggers
ORDER  BY trigger_name;

-- 2. Drie teststoringen toevoegen
--    Elke INSERT moet een logregel met actie INSERT opleveren.
INSERT INTO storing (lijn_id, omschrijving)  VALUES ('1',    'Test A: metro 1 onderbroken');
INSERT INTO storing (halte_id, omschrijving) VALUES ('0089', 'Test B: lift buiten dienst');
INSERT INTO storing (lijn_id, omschrijving)  VALUES ('44',   'Test C: tram 44 vertraagd');

-- 3. Storing A oplossen, ZONDER eindtijd mee te geven
--    De BEFORE-trigger vult de eindtijd zelf in. Zonder die trigger zou
--    de regel ck_storing_eind deze UPDATE weigeren.
--    In het resultaat moet A dus een eindtijd hebben, B en C niet.
UPDATE storing SET status = 'OPGELOST' WHERE omschrijving LIKE 'Test A%';

SELECT storing_id, omschrijving, status,
       TO_CHAR(start_tijd, 'HH24:MI:SS') AS start_tijd,
       TO_CHAR(eind_tijd,  'HH24:MI:SS') AS eind_tijd
FROM   storing
WHERE  omschrijving LIKE 'Test%'
ORDER  BY storing_id;

-- 4. Eén UPDATE die twee rijen wijzigt
--    Omdat het een rij-trigger is (FOR EACH ROW), moeten er twee
--    logregels bijkomen. Een trigger zonder FOR EACH ROW zou hier maar
--    één keer lopen.
UPDATE storing SET status = 'OPGELOST' WHERE omschrijving LIKE 'Test B%' OR omschrijving LIKE 'Test C%';

-- 5. Storing C verwijderen
--    De storing zelf verdwijnt, maar de logregels blijven staan
--    (storing_log heeft bewust geen foreign key naar storing).
DELETE FROM storing WHERE omschrijving LIKE 'Test C%';

-- 6. Het logboek bekijken
--    Verwacht voor deze test:
--      3x INSERT (A, B, C)
--      1x UPDATE (A)
--      2x UPDATE (B en C)
--      1x DELETE (C)
--    De laatste kolom toont of de storing nog bestaat. Bij C staat
--    "verwijderd". Staan er al oudere regels in het logboek (bv. van een
--    herlaadbeurt met script 04), dan zie je die ook.
SELECT l.log_id, l.storing_id, l.actie, l.oude_status, l.nieuwe_status,
       l.gewijzigd_door, TO_CHAR(l.gewijzigd_op, 'HH24:MI:SS') AS tijdstip,
       CASE WHEN s.storing_id IS NULL THEN 'verwijderd' ELSE 'bestaat' END AS storing
FROM   storing_log l
LEFT JOIN storing s ON s.storing_id = l.storing_id
ORDER  BY l.log_id;

-- 7. Alles terugdraaien
--    Ook de logregels verdwijnen, want ze zitten in dezelfde transactie.
--    Het aantal moet terug zijn wat het was voor de test (normaal 0).
ROLLBACK;

SELECT COUNT(*) AS logregels_na_rollback FROM storing_log;
