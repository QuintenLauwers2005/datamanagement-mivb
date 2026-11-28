-- =====================================================================
-- 00_users_en_rollen.sql
-- Uit te voeren als SYSTEM (connectie "Lokaal MIVB")
-- Vervang <wachtwoord> door een eigen wachtwoord
--
-- We maken de gebruiker MIVB aan. Alles wat we later bouwen (tabellen,
-- views, triggers, ...) komt bij hem terecht.
-- Waarom niet alles als SYSTEM? Die mag alles, dus één fout kan veel
-- kapotmaken. Een aparte gebruiker met enkel de nodige rechten is veiliger.
-- =====================================================================

-- 1. Gebruiker aanmaken
--    QUOTA UNLIMITED: MIVB mag zoveel plaats gebruiken als nodig.
--    Zonder quota kan hij geen rijen in zijn tabellen opslaan.
CREATE USER mivb IDENTIFIED BY "<wachtwoord>" QUOTA UNLIMITED ON users;

-- 2. Rechten geven
--    Een nieuwe gebruiker mag niks, zelfs niet inloggen. Daarom:
--    CREATE SESSION om in te loggen, de rest om objecten te maken.
--    CREATE SEQUENCE lijkt overbodig (we maken zelf geen sequences meer),
--    maar is nodig voor de IDENTITY-kolommen in 02: Oracle maakt daar
--    achter de schermen een sequence voor. Zonder dit recht geeft de
--    CREATE TABLE ORA-01031 (getest in tests/08_controle_identity_recht.sql).
--    CREATE MATERIALIZED VIEW: voor mv_actieve_dienst in 06. MIVB kan
--    zichzelf dat recht niet geven, dus ook dat doet SYSTEM hier.
--    Geen DBA-rol: MIVB kan dus geen andere gebruikers aanmaken
--    (daarom draait script 08 weer als SYSTEM).
GRANT CREATE SESSION, CREATE TABLE, CREATE VIEW, CREATE SEQUENCE,
      CREATE TRIGGER, CREATE PROCEDURE, CREATE MATERIALIZED VIEW TO mivb;
