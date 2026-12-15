-- =====================================================================
-- 08_rollen_en_gebruikers.sql
-- Uitvoeren als: SYSTEM (connectie "Lokaal MIVB"), als script (F5)
--
-- Wat:    drie rollen en drie demogebruikers. Een rol = een pakketje
--         rechten dat je in één keer aan iemand geeft.
--         Welke tabellen en views ze mogen zien, staat in 09.
-- Waarom als SYSTEM: gebruikers en rollen maken is een systeemrecht dat
--         MIVB niet heeft.
-- Let op: verwijdert eerst de rollen, en daarmee hun rechten.
--         Draai daarna altijd 09 opnieuw.
-- =====================================================================

-- 0. Opruimen, zodat je het script opnieuw kan draaien
--    DROP USER ... CASCADE: de gebruiker met alles wat hij bezit.
--    Eerste keer: ORA-01918 (gebruiker) / ORA-01919 (rol) bestaat niet.
--    Normaal, het script loopt verder.
DROP USER mivb_app       CASCADE;
DROP USER mivb_beheerder CASCADE;
DROP USER mivb_analist   CASCADE;
DROP ROLE app_publiek;
DROP ROLE beheerder;
DROP ROLE analist;

-- 1. Drie rollen
--    * app_publiek: de reisinfo-app (reizigers)
--    * beheerder:   storingen invoeren en oplossen
--    * analist:     rapporten, enkel lezen, geen persoonsgegevens
--    CREATE SESSION: alle drie mogen inloggen.
CREATE ROLE app_publiek;
CREATE ROLE beheerder;
CREATE ROLE analist;

GRANT CREATE SESSION TO app_publiek, beheerder, analist;

-- 2. Drie demogebruikers, elk met één rol
--    Geen QUOTA nodig: ze maken zelf geen tabellen.
--    De wachtwoorden staan hier bewust, zodat test 07 eenvoudig werkt.
CREATE USER mivb_app       IDENTIFIED BY "Demo_App_1";
CREATE USER mivb_beheerder IDENTIFIED BY "Demo_Beheer_1";
CREATE USER mivb_analist   IDENTIFIED BY "Demo_Analist_1";

GRANT app_publiek TO mivb_app;
GRANT beheerder   TO mivb_beheerder;
GRANT analist     TO mivb_analist;
