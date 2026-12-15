-- =====================================================================
-- 06_controle_triggers.sql
-- Uitvoeren als: MIVB, na 07_triggers.sql, als script (F5)
--
-- Wat:    test de twee triggers uit 07:
--           A. trg_storing_eindtijd: eindtijd ingevuld bij OPGELOST,
--              weer leeg bij heropenen?
--           B. trg_favoriet_teller: klopt halte.aantal_favorieten na elke
--              toegevoegde of verwijderde favoriet?
-- Let op: query 7 MOET een fout geven. Op het einde wordt alles
--         teruggedraaid (ROLLBACK). De verwachte aantallen bij B gaan
--         ervan uit dat halte 0089 nog bij niemand favoriet is.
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
--    De BEFORE-trigger vult de eindtijd zelf in. Zonder trigger zou
--    ck_storing_eind deze UPDATE weigeren.
--    Verwacht: A heeft een eindtijd, B niet.
--    TO_CHAR(tijd, 'HH24:MI:SS') toont enkel het uur.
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
--    Na elke stap: de teller (halte.aantal_favorieten) naast een echte
--    telling met COUNT(*) in favoriete_halte. Die moeten altijd gelijk zijn.
-- =====================================================================

-- 5. Startpunt
--    Verwacht: teller = 0 en echt_geteld = 0.
SELECT h.halte_id, h.naam_fr, h.aantal_favorieten AS teller,
       (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id) AS echt_geteld
FROM   halte h
WHERE  h.halte_id = '0089';

-- 6. Twee testgebruikers bewaren allebei 0089 als favoriet, met ÉÉN
--    INSERT ... SELECT die twee rijen toevoegt.
--    Rij-trigger (FOR EACH ROW): hij loopt twee keer.
--    Verwacht: teller = 2.
INSERT INTO gebruiker (email, naam) VALUES ('fan1@test.be', 'Fan 1');
INSERT INTO gebruiker (email, naam) VALUES ('fan2@test.be', 'Fan 2');

INSERT INTO favoriete_halte (gebruiker_id, halte_id)
SELECT gebruiker_id, '0089' FROM gebruiker WHERE email IN ('fan1@test.be', 'fan2@test.be');

SELECT h.halte_id, h.aantal_favorieten AS teller,
       (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id) AS echt_geteld
FROM   halte h
WHERE  h.halte_id = '0089';

-- 7. Fan 1 bewaart dezelfde favoriet nog eens -> MOET mislukken (dubbele PK)
--    Verwacht: ORA-00001: unique constraint (MIVB.PK_FAVORIETE_HALTE) violated
--    Daarna nog altijd teller = 2: een mislukte opdracht wordt volledig
--    teruggedraaid, ook wat de trigger deed.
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
--    Zijn favorieten verdwijnen via ON DELETE CASCADE, en ook dan loopt
--    de trigger. Verwacht: teller = 0.
DELETE FROM gebruiker WHERE email = 'fan2@test.be';

SELECT h.halte_id, h.aantal_favorieten AS teller,
       (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id) AS echt_geteld
FROM   halte h
WHERE  h.halte_id = '0089';

-- 10. Alles terugdraaien
--     Teststoringen, testgebruikers en favorieten verdwijnen.
--     Verwacht: teller terug op 0, zoals in stap 5.
ROLLBACK;

SELECT halte_id, aantal_favorieten AS teller_na_rollback
FROM   halte
WHERE  halte_id = '0089';
