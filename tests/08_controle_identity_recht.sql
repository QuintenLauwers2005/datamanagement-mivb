-- =====================================================================
-- 08_controle_identity_recht.sql
-- Uitvoeren als: SYSTEM (connectie "Lokaal MIVB"), als script (F5)
--
-- Vraag:  heb je CREATE SEQUENCE nodig om een tabel met een IDENTITY-kolom
--         te maken? Oracle maakt er achter de schermen een sequence voor,
--         maar de documentatie noemt enkel CREATE TABLE.
-- Hoe:    twee tijdelijke gebruikers (MIVB blijft onaangeroerd) maken
--         dezelfde tabel:
--           TEST_ZONDER_SEQ: CREATE SESSION + CREATE TABLE
--           TEST_MET_SEQ:    CREATE SESSION + CREATE TABLE + CREATE SEQUENCE
-- Resultaat (Oracle 21c XE): zonder -> ORA-01031, met -> "Table T_IDENTITY
--         created". Het recht is dus WEL nodig (daarom staat het in 00).
-- Opruimen: deel 3 onderaan, na afloop apart uitvoeren.
-- =====================================================================

SET ECHO ON
SET FEEDBACK ON

DEFINE db = "localhost:1521/XEPDB1"

-- =====================================================================
-- 0. Veiligheidscheck: zijn we echt SYSTEM?
--    WHENEVER SQLERROR EXIT: bij een fout stopt het script.
--    RAISE_APPLICATION_ERROR geeft een eigen fout als USER niet SYSTEM is.
--    Daarna terug op CONTINUE: verwachte fouten mogen het script niet stoppen.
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
--    De lus zoekt in ALL_USERS of ze nog bestaan van een vorige keer,
--    en verwijdert ze dan eerst.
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
--     USER_SYS_PRIVS toont welke rechten de gebruiker echt heeft.
--     Verwacht: ORA-01031 (insufficient privileges) bij de CREATE TABLE.
--     Daardoor geven de INSERT en SELECT erna ook een fout: de tabel bestaat niet.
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
--     Verwacht: Table T_IDENTITY created.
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
--    Tijdens de run: "SP2-0640: Not connected" (na DISCONNECT). Normaal.
--    Selecteer deze twee regels daarna en voer ze apart uit met
--    Lokaal MIVB (Ctrl+Enter). Vergeten? Deel 1 ruimt ze ook op.
-- =====================================================================
DROP USER test_zonder_seq CASCADE;
DROP USER test_met_seq CASCADE;
