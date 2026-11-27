-- =====================================================================
-- 08_controle_identity_recht.sql
-- Uit te voeren met de connectie "Lokaal MIVB" (= SYSTEM), als script (F5)
--
-- De vraag: heb je het recht CREATE SEQUENCE nodig om een tabel met een
-- IDENTITY-kolom te maken? Oracle maakt achter de schermen een sequence
-- voor die kolom, dus het zou kunnen. De documentatie van CREATE TABLE
-- noemt bij de vereisten enkel CREATE TABLE.
--
-- In plaats van te gokken, testen we het met twee tijdelijke gebruikers.
-- Zo blijft MIVB zelf onaangeroerd.
--   TEST_ZONDER_SEQ: CREATE SESSION + CREATE TABLE
--   TEST_MET_SEQ:    CREATE SESSION + CREATE TABLE + CREATE SEQUENCE
-- Beide proberen dezelfde tabel met een identity-kolom te maken.
--
-- Resultaat (Oracle 21c XE): zonder CREATE SEQUENCE -> ORA-01031,
-- met CREATE SEQUENCE -> "Table T_IDENTITY created". Het recht is dus
-- WEL nodig, ook al staat dat niet bij de vereisten in de documentatie.
--
-- Er wordt geen wachtwoord gevraagd: de worksheet is al SYSTEM, en de
-- testgebruikers hebben een vast wachtwoord. Opruimen doe je na afloop
-- met deel 3 (zie onderaan).
-- =====================================================================

SET ECHO ON
SET FEEDBACK ON

DEFINE db = "localhost:1521/XEPDB1"

-- =====================================================================
-- 0. Veiligheidscheck: zijn we echt SYSTEM?
--    Zo niet (verkeerde connectie gekozen), dan stopt het script meteen.
-- =====================================================================
WHENEVER SQLERROR EXIT
BEGIN
  IF USER != 'SYSTEM' THEN
    RAISE_APPLICATION_ERROR(-20000,
      'Voer dit script uit met de connectie Lokaal MIVB (SYSTEM). Script gestopt.');
  END IF;
END;
/
WHENEVER SQLERROR CONTINUE

-- =====================================================================
-- 1. Als SYSTEM: twee testgebruikers aanmaken
--    Bestaan ze nog van een vorige keer, dan gooien we ze eerst weg
--    (-1918 = gebruiker bestaat niet, die fout negeren we).
-- =====================================================================
PROMPT
PROMPT ===== 1. Testgebruikers aanmaken (als SYSTEM) =====
BEGIN
  FOR u IN (SELECT username FROM all_users
            WHERE username IN ('TEST_ZONDER_SEQ', 'TEST_MET_SEQ')) LOOP
    EXECUTE IMMEDIATE 'DROP USER ' || u.username || ' CASCADE';
  END LOOP;
END;
/

CREATE USER test_zonder_seq IDENTIFIED BY "Test_Zonder_1" QUOTA UNLIMITED ON users;
CREATE USER test_met_seq    IDENTIFIED BY "Test_Met_1"    QUOTA UNLIMITED ON users;

GRANT CREATE SESSION, CREATE TABLE                  TO test_zonder_seq;
GRANT CREATE SESSION, CREATE TABLE, CREATE SEQUENCE TO test_met_seq;

-- =====================================================================
-- 2a. ZONDER CREATE SEQUENCE
--     Lukt de CREATE TABLE? Dan is het recht niet nodig.
--     Krijg je ORA-01031 (insufficient privileges)? Dan wel.
--     USER_SYS_PRIVS toont welke rechten de gebruiker echt heeft.
-- =====================================================================
PROMPT
PROMPT ===== 2a. Zonder CREATE SEQUENCE =====
CONNECT test_zonder_seq/"Test_Zonder_1"@&db

SELECT privilege FROM user_sys_privs ORDER BY privilege;

PROMPT [vraag] lukt een identity-kolom met enkel CREATE TABLE?
CREATE TABLE t_identity (
  id     NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tekst  VARCHAR2(20)
);

PROMPT [als de tabel bestaat] werkt de nummering ook?
INSERT INTO t_identity (tekst) VALUES ('eerste rij');
SELECT id, tekst FROM t_identity;
SELECT table_name, column_name, generation_type, sequence_name FROM user_tab_identity_cols;
ROLLBACK;

-- =====================================================================
-- 2b. MET CREATE SEQUENCE (ter vergelijking)
-- =====================================================================
PROMPT
PROMPT ===== 2b. Met CREATE SEQUENCE =====
CONNECT test_met_seq/"Test_Met_1"@&db

SELECT privilege FROM user_sys_privs ORDER BY privilege;

CREATE TABLE t_identity (
  id     NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tekst  VARCHAR2(20)
);

DISCONNECT

-- =====================================================================
-- 3. Opruimen (na afloop)
--    Na de DISCONNECT is het script niet meer verbonden, dus tijdens de
--    run geven deze twee regels "SP2-0640: Not connected". Dat is normaal.
--    Selecteer ze daarna en voer ze apart uit met de connectie
--    Lokaal MIVB (Ctrl+Enter).
--    Vergeet je dit, geen probleem: deel 1 ruimt ze ook op bij een
--    volgende run.
-- =====================================================================
DROP USER test_zonder_seq CASCADE;
DROP USER test_met_seq CASCADE;
