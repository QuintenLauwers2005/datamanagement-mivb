-- =====================================================================
-- 08_rollen_en_gebruikers.sql
-- Uit te voeren als SYSTEM (connectie "Lokaal MIVB"), als script (F5)
--
-- Het project heeft drie soorten gebruikers, elk met andere noden.
-- In plaats van rechten aan elke persoon apart te geven, maken we rollen:
-- een pakketje rechten dat je in één keer aan iemand kan geven.
--
-- Hier maken we enkel de rollen en drie demogebruikers aan. Welke tabellen
-- en views ze mogen zien, staat in 09_grants.sql.
--
-- Let op: dit script verwijdert eerst de bestaande rollen, en daarmee ook
-- al hun rechten. Draai daarna dus altijd 09_grants.sql opnieuw.
-- =====================================================================

-- 0. Opruimen
--    Verwijdert de demogebruikers en de rollen, zodat je het script
--    opnieuw kan draaien. DROP USER ... CASCADE verwijdert de gebruiker met
--    alles wat hij bezit.
--    De allereerste keer bestaan ze nog niet. Dan geeft Oracle een fout
--    (ORA-01918 voor een gebruiker, ORA-01919 voor een rol). Dat is
--    normaal: het script loopt verder.
DROP USER mivb_app       CASCADE;
DROP USER mivb_beheerder CASCADE;
DROP USER mivb_analist   CASCADE;
DROP ROLE app_publiek;
DROP ROLE beheerder;
DROP ROLE analist;

-- 1. Drie rollen
--    * app_publiek: de reisinfo-app (reizigers)
--    * beheerder:   medewerkers die storingen invoeren en oplossen
--    * analist:     rapporten maken, enkel lezen, geen persoonsgegevens
--    Alle drie mogen inloggen (CREATE SESSION).
CREATE ROLE app_publiek;
CREATE ROLE beheerder;
CREATE ROLE analist;

GRANT CREATE SESSION TO app_publiek, beheerder, analist;

-- 2. Drie demogebruikers, elk met één rol
--    Geen QUOTA nodig: ze maken zelf geen tabellen, ze werken enkel met
--    de tabellen en views van MIVB.
CREATE USER mivb_app       IDENTIFIED BY "Demo_App_1";
CREATE USER mivb_beheerder IDENTIFIED BY "Demo_Beheer_1";
CREATE USER mivb_analist   IDENTIFIED BY "Demo_Analist_1";

GRANT app_publiek TO mivb_app;
GRANT beheerder   TO mivb_beheerder;
GRANT analist     TO mivb_analist;
