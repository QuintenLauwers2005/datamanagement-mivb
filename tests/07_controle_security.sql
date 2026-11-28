-- =====================================================================
-- 07_controle_security.sql
--
-- Hier testen we de rechten uit 09_grants.sql. Het script logt
-- achtereenvolgens in als elke demogebruiker (met CONNECT) en probeert
-- dingen die wel en niet mogen.
--
-- Hoe uitvoeren? In SQL*Plus, in een PowerShell-terminal vanuit de
-- projectmap (in VS Code: Terminal -> New Terminal):
--         sqlplus /nolog "@tests/07_controle_security.sql"
--
-- Bij de eerste CONNECT vraagt het script één keer het wachtwoord van
-- MIVB. De uitvoer komt ook in load\logs\security_test.txt.
--
-- Niet met F5 in VS Code: daar wordt de vraag naar het wachtwoord
-- geannuleerd ("Substitution cancelled"). Het script blijft dan ingelogd
-- als de vorige gebruiker, en deel 5 (REVOKE en GRANT) test niets.
--
-- Bij elke stap toont PROMPT wat je moet zien:
--   OK         -> moet lukken
--   ORA-00942  -> geen enkel recht: Oracle doet alsof het object niet bestaat
--   ORA-01031  -> je ziet het object wel, maar deze actie mag niet
-- Alles wordt teruggedraaid met ROLLBACK.
-- =====================================================================

-- Instellingen voor een leesbare uitvoer
-- * ECHO en FEEDBACK: toon elke opdracht en hoeveel rijen ze raakte.
-- * VERIFY OFF: toon niet hoe &variabelen ingevuld worden (dus ook het
--   wachtwoord niet).
-- * COLUMN ... FORMAT: maakt kolommen smaller, zodat alles op één lijn past.
SET ECHO ON
SET FEEDBACK ON
SET VERIFY OFF
SET LINESIZE 200
SET PAGESIZE 100
COLUMN grantee         FORMAT A12
COLUMN table_name      FORMAT A28
COLUMN column_name     FORMAT A14
COLUMN privilege       FORMAT A10
COLUMN lijn            FORMAT A5
COLUMN bestemming      FORMAT A20
COLUMN vertrektijd_gtfs FORMAT A8
COLUMN halte_id        FORMAT A8
COLUMN naam_fr         FORMAT A30

-- Alle uitvoer ook naar een bestand schrijven
SPOOL load/logs/security_test.txt

-- Wachtwoord en databank
-- * Geen ACCEPT gebruikt: in VS Code vraagt dat niets en blijft het
--   wachtwoord leeg.
-- * Met && vraagt het script het wachtwoord de eerste keer en onthoudt
--   het daarna.
-- * db is het adres van de databank.
UNDEFINE mivb_pw
DEFINE db = "localhost:1521/XEPDB1"

-- =====================================================================
-- 1. Als MIVB: welke rechten heb ik uitgedeeld?
--    Eerst de gewone rechten per rol, daarna de kolomrechten
--    (UPDATE op enkel bepaalde kolommen).
-- =====================================================================
PROMPT
PROMPT ===== 1. Overzicht van de gegeven rechten (als MIVB) =====
CONNECT mivb/"&&mivb_pw"@&db

SELECT grantee, table_name, privilege
FROM   user_tab_privs_made
WHERE  grantee IN ('APP_PUBLIEK', 'BEHEERDER', 'ANALIST')
ORDER  BY grantee, table_name, privilege;

SELECT grantee, table_name, column_name, privilege
FROM   user_col_privs_made
ORDER  BY grantee, table_name, column_name;

-- =====================================================================
-- 2. Als de app
--    Mag: vertrekken via de view, gebruikers en favorieten bewaren,
--         de naam van een gebruiker wijzigen. Bij een nieuwe favoriet
--         verhoogt de trigger halte.aantal_favorieten, ook al heeft de
--         app geen UPDATE-recht op halte (de trigger werkt met de rechten
--         van MIVB).
--    Mag niet: het e-mailadres wijzigen, de tabel doortocht rechtstreeks
--              lezen, de teller van favorieten zelf aanpassen.
-- =====================================================================
PROMPT
PROMPT ===== 2. De app (MIVB_APP, rol APP_PUBLIEK) =====
CONNECT mivb_app/"Demo_App_1"@&db

PROMPT [verwacht: OK] vertrekken via de view
SELECT vertrektijd_gtfs, lijn, bestemming
FROM   mivb.v_vertrekken
WHERE  dienstdag = DATE '2026-03-18' AND halte_id = '0089' AND vertrek_sec >= 8 * 3600
ORDER  BY vertrek_sec
FETCH FIRST 3 ROWS ONLY;

PROMPT [verwacht: OK] gebruiker registreren en favoriete halte bewaren
INSERT INTO mivb.gebruiker (email, naam) VALUES ('reiziger@test.be', 'Reiziger');
INSERT INTO mivb.favoriete_halte (gebruiker_id, halte_id)
SELECT gebruiker_id, '0089' FROM mivb.gebruiker WHERE email = 'reiziger@test.be';

PROMPT [verwacht: OK] de teller van halte 0089 is mee verhoogd (normaal naar 1)
SELECT halte_id, aantal_favorieten FROM mivb.halte WHERE halte_id = '0089';

PROMPT [verwacht: ORA-01031] de teller zelf aanpassen mag niet (enkel de trigger doet dat)
UPDATE mivb.halte SET aantal_favorieten = 999 WHERE halte_id = '0089';

PROMPT [verwacht: OK] naam wijzigen (kolomrecht op naam)
UPDATE mivb.gebruiker SET naam = 'Reiziger Twee' WHERE email = 'reiziger@test.be';

PROMPT [verwacht: ORA-01031] e-mailadres wijzigen mag niet (geen kolomrecht)
UPDATE mivb.gebruiker SET email = 'ander@test.be' WHERE email = 'reiziger@test.be';

PROMPT [verwacht: ORA-00942] doortocht is enkel bereikbaar via de view
SELECT COUNT(*) FROM mivb.doortocht;

ROLLBACK;

-- =====================================================================
-- 3. Als beheerder
--    Mag: storingen invoeren en oplossen (de eindtijd vult de trigger in).
--    Mag niet: storingen verwijderen, de starttijd wijzigen, gebruikers
--              bekijken.
-- =====================================================================
PROMPT
PROMPT ===== 3. Een beheerder (MIVB_BEHEERDER, rol BEHEERDER) =====
CONNECT mivb_beheerder/"Demo_Beheer_1"@&db

PROMPT [verwacht: OK] storing invoeren en oplossen
INSERT INTO mivb.storing (lijn_id, omschrijving) VALUES ('1', 'Test security: metro 1 onderbroken');
UPDATE mivb.storing SET status = 'OPGELOST' WHERE omschrijving LIKE 'Test security%';

PROMPT [verwacht: OK] de opgeloste storing heeft automatisch een eindtijd
SELECT status, eind_tijd FROM mivb.storing WHERE omschrijving LIKE 'Test security%';

PROMPT [verwacht: ORA-01031] storingen verwijderen mag niet
DELETE FROM mivb.storing WHERE omschrijving LIKE 'Test security%';

PROMPT [verwacht: ORA-01031] de starttijd wijzigen mag niet (geen kolomrecht)
UPDATE mivb.storing SET start_tijd = SYSTIMESTAMP WHERE omschrijving LIKE 'Test security%';

PROMPT [verwacht: ORA-00942] gebruikersgegevens zijn onzichtbaar
SELECT COUNT(*) FROM mivb.gebruiker;

ROLLBACK;

-- =====================================================================
-- 4. Als analist
--    Mag: het rapport en de tabellen lezen, en zien hoe populair een
--         halte is (halte.aantal_favorieten).
--    Mag niet: gebruikers of favorieten bekijken (wie welke halte
--              bewaart), of iets wijzigen.
-- =====================================================================
PROMPT
PROMPT ===== 4. Een analist (MIVB_ANALIST, rol ANALIST) =====
CONNECT mivb_analist/"Demo_Analist_1"@&db

PROMPT [verwacht: OK] rapport ritten per uur
SELECT uur, aantal_ritten
FROM   mivb.v_ritten_per_lijn_per_uur
WHERE  dienstdag = DATE '2026-03-18' AND lijn_id = '1' AND uur BETWEEN 7 AND 9
ORDER  BY uur;

PROMPT [verwacht: OK] rechtstreeks op de tabellen lezen
SELECT COUNT(*) AS doortochten FROM mivb.doortocht;

PROMPT [verwacht: OK] populairste haltes, zonder persoonsgegevens
SELECT halte_id, naam_fr, aantal_favorieten
FROM   mivb.halte
ORDER  BY aantal_favorieten DESC, halte_id
FETCH FIRST 3 ROWS ONLY;

PROMPT [verwacht: ORA-00942] persoonsgegevens zijn onzichtbaar
SELECT COUNT(*) FROM mivb.gebruiker;

PROMPT [verwacht: ORA-00942] wie welke halte bewaart, is ook onzichtbaar
SELECT COUNT(*) FROM mivb.favoriete_halte;

PROMPT [verwacht: ORA-01031] een analist wijzigt niets
UPDATE mivb.lijn SET korte_naam = 'X' WHERE lijn_id = '1';

ROLLBACK;

-- =====================================================================
-- 5. Een recht afnemen en terug geven
--    MIVB neemt de app het recht op v_actieve_storingen af (REVOKE).
--    De app ziet de view dan niet meer. Daarna geeft MIVB het recht
--    terug (GRANT) en werkt het weer. Zo staat alles terug zoals in 09.
-- =====================================================================
PROMPT
PROMPT ===== 5. REVOKE: een recht intrekken en terug geven =====
CONNECT mivb/"&mivb_pw"@&db
REVOKE SELECT ON mivb.v_actieve_storingen FROM app_publiek;

CONNECT mivb_app/"Demo_App_1"@&db
PROMPT [verwacht: ORA-00942] na REVOKE is de view onzichtbaar voor de app
SELECT COUNT(*) FROM mivb.v_actieve_storingen;

CONNECT mivb/"&mivb_pw"@&db
GRANT SELECT ON mivb.v_actieve_storingen TO app_publiek;

CONNECT mivb_app/"Demo_App_1"@&db
PROMPT [verwacht: OK] na GRANT werkt het weer
SELECT COUNT(*) FROM mivb.v_actieve_storingen;

-- Afsluiten: uitloggen, het logbestand sluiten en SQL*Plus verlaten
DISCONNECT
SPOOL OFF
EXIT
