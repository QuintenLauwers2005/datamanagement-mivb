-- =====================================================================
-- 00_users_en_rollen.sql
-- Uitvoeren als: SYSTEM (connectie "Lokaal MIVB"), als script (F5)
-- Eerst:         <wachtwoord> vervangen door een eigen wachtwoord
--
-- Wat:    maakt de gebruiker MIVB aan. Alles wat we bouwen (tabellen,
--         views, triggers ...) komt in zijn schema.
-- Waarom: SYSTEM mag alles, dus één fout kan veel kapotmaken. Een aparte
--         gebruiker met enkel de nodige rechten is veiliger.
-- =====================================================================

-- 1. Gebruiker aanmaken
--    QUOTA UNLIMITED ON users: MIVB mag plaats gebruiken in de opslag
--    "users". Zonder quota kan hij geen rijen opslaan.
CREATE USER mivb IDENTIFIED BY "<wachtwoord>" QUOTA UNLIMITED ON users;

-- 2. Rechten geven (systeemrechten: iets mogen MAKEN)
--    Een nieuwe gebruiker mag niets, zelfs niet inloggen.
--    * CREATE SESSION            inloggen
--    * CREATE TABLE / VIEW / ... die objecten maken
--    * CREATE SEQUENCE           nodig voor de IDENTITY-kolommen in 02:
--                                Oracle maakt daar zelf een sequence voor
--                                (getest in tests/08_controle_identity_recht.sql)
--    * CREATE MATERIALIZED VIEW  voor mv_actieve_dienst in 06
--    Geen DBA-rol: MIVB kan geen gebruikers maken, daarom draait 08 als SYSTEM.
GRANT CREATE SESSION, CREATE TABLE, CREATE VIEW, CREATE SEQUENCE,
      CREATE TRIGGER, CREATE PROCEDURE, CREATE MATERIALIZED VIEW TO mivb;
