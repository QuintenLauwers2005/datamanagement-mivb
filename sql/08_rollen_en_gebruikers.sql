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
--    Probeert de demogebruikers en rollen te verwijderen. Bestaan ze nog
--    niet, dan geeft Oracle een fout (-1918 voor een gebruiker, -1919 voor
--    een rol). Die negeren we. Elke andere fout wordt wel getoond (RAISE).
--    DROP USER ... CASCADE verwijdert de gebruiker met alles wat hij bezit.
DECLARE
  TYPE t_namen IS TABLE OF VARCHAR2(30);
  v_users t_namen := t_namen('MIVB_APP', 'MIVB_BEHEERDER', 'MIVB_ANALIST');
  v_roles t_namen := t_namen('APP_PUBLIEK', 'BEHEERDER', 'ANALIST');
BEGIN
  FOR i IN 1 .. v_users.COUNT LOOP
    BEGIN
      EXECUTE IMMEDIATE 'DROP USER ' || v_users(i) || ' CASCADE';
    EXCEPTION
      WHEN OTHERS THEN
        IF SQLCODE != -1918 THEN RAISE; END IF;
    END;
  END LOOP;

  FOR i IN 1 .. v_roles.COUNT LOOP
    BEGIN
      EXECUTE IMMEDIATE 'DROP ROLE ' || v_roles(i);
    EXCEPTION
      WHEN OTHERS THEN
        IF SQLCODE != -1919 THEN RAISE; END IF;
    END;
  END LOOP;
END;
/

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
