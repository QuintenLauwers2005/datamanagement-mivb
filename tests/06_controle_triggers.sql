-- =====================================================================
-- 06_controle_triggers.sql
-- Uit te voeren als MIVB na 07_triggers.sql, als script (F5)
--
-- Hier testen we de twee triggers:
--   A. trg_storing_eindtijd: vult de eindtijd zichzelf in als een
--      storing opgelost wordt, en maakt ze leeg bij heropenen?
--   B. trg_favoriet_teller: klopt halte.aantal_favorieten na elke
--      toegevoegde of verwijderde favoriet?
-- Op het einde draaien we alles terug (ROLLBACK).
--
-- De verwachte aantallen bij B gaan ervan uit dat halte 0089 nog bij
-- niemand favoriet was (zo is het na 02 en 04).
-- =====================================================================

-- 1. Welke triggers bestaan er?
--    Verwacht: TRG_FAVORIET_TELLER op FAVORIETE_HALTE en
--    TRG_STORING_EINDTIJD op STORING, allebei ENABLED.
SELECT trigger_name, trigger_type, triggering_event, table_name, status
FROM   user_triggers
ORDER  BY trigger_name;

-- =====================================================================
-- A. Eindtijd
-- =====================================================================

-- 2. Twee teststoringen toevoegen
INSERT INTO storing (lijn_id, omschrijving)  VALUES ('1',    'Test A: metro 1 onderbroken');
INSERT INTO storing (halte_id, omschrijving) VALUES ('0089', 'Test B: lift buiten dienst');

-- 3. Storing A oplossen, ZONDER eindtijd mee te geven
--    De BEFORE-trigger vult de eindtijd zelf in. Zonder die trigger zou
--    de regel ck_storing_eind deze UPDATE weigeren.
--    Verwacht: A heeft een eindtijd, B niet.
UPDATE storing SET status = 'OPGELOST' WHERE omschrijving LIKE 'Test A%';

SELECT storing_id, omschrijving, status,
       TO_CHAR(start_tijd, 'HH24:MI:SS') AS start_tijd,
       TO_CHAR(eind_tijd,  'HH24:MI:SS') AS eind_tijd
FROM   storing
WHERE  omschrijving LIKE 'Test%'
ORDER  BY storing_id;

-- 4. Storing A heropenen
--    Verwacht: A is weer ACTIEF en de eindtijd is weer leeg.
UPDATE storing SET status = 'ACTIEF' WHERE omschrijving LIKE 'Test A%';

SELECT storing_id, omschrijving, status,
       TO_CHAR(eind_tijd, 'HH24:MI:SS') AS eind_tijd
FROM   storing
WHERE  omschrijving LIKE 'Test A%';

-- =====================================================================
-- B. Teller van favorieten
--    Na elke stap zetten we de teller naast een echte telling in
--    favoriete_halte. Die twee moeten altijd gelijk zijn.
-- =====================================================================

-- 5. Startpunt
--    Verwacht: teller = 0 en echt_geteld = 0.
SELECT h.halte_id, h.naam_fr, h.aantal_favorieten AS teller,
       (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id) AS echt_geteld
FROM   halte h
WHERE  h.halte_id = '0089';

-- 6. Twee testgebruikers die allebei 0089 als favoriet bewaren,
--    met ÉÉN opdracht die twee rijen toevoegt.
--    Omdat het een rij-trigger is, loopt hij twee keer.
--    Verwacht: teller = 2.
INSERT INTO gebruiker (email, naam) VALUES ('fan1@test.be', 'Fan 1');
INSERT INTO gebruiker (email, naam) VALUES ('fan2@test.be', 'Fan 2');

INSERT INTO favoriete_halte (gebruiker_id, halte_id)
SELECT gebruiker_id, '0089' FROM gebruiker WHERE email IN ('fan1@test.be', 'fan2@test.be');

SELECT h.halte_id, h.aantal_favorieten AS teller,
       (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id) AS echt_geteld
FROM   halte h
WHERE  h.halte_id = '0089';

-- 7. Fan 1 dezelfde favoriet nog eens laten bewaren
--    Dit MOET mislukken (dubbele primaire sleutel), en de teller mag dan
--    NIET mee veranderen: de hele opdracht wordt teruggedraaid, ook wat
--    de trigger deed.
--    Verwachte fout: ORA-00001: unique constraint (MIVB.PK_FAVORIETE_HALTE) violated
--    Verwacht daarna: teller = 2.
INSERT INTO favoriete_halte (gebruiker_id, halte_id)
SELECT gebruiker_id, '0089' FROM gebruiker WHERE email = 'fan1@test.be';

SELECT h.halte_id, h.aantal_favorieten AS teller,
       (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id) AS echt_geteld
FROM   halte h
WHERE  h.halte_id = '0089';

-- 8. Fan 1 verwijdert zijn favoriet
--    Verwacht: teller = 1.
DELETE FROM favoriete_halte
WHERE  halte_id = '0089'
AND    gebruiker_id = (SELECT gebruiker_id FROM gebruiker WHERE email = 'fan1@test.be');

SELECT h.halte_id, h.aantal_favorieten AS teller,
       (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id) AS echt_geteld
FROM   halte h
WHERE  h.halte_id = '0089';

-- 9. Fan 2 wordt helemaal verwijderd (recht om vergeten te worden)
--    Zijn favorieten verdwijnen via ON DELETE CASCADE. Ook dan loopt de
--    trigger.
--    Verwacht: teller = 0.
DELETE FROM gebruiker WHERE email = 'fan2@test.be';

SELECT h.halte_id, h.aantal_favorieten AS teller,
       (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id) AS echt_geteld
FROM   halte h
WHERE  h.halte_id = '0089';

-- 10. Alles terugdraaien
--     De teststoringen, testgebruikers en favorieten verdwijnen, en de
--     teller staat terug op het startpunt van stap 5.
ROLLBACK;

SELECT halte_id, aantal_favorieten AS teller_na_rollback
FROM   halte
WHERE  halte_id = '0089';
