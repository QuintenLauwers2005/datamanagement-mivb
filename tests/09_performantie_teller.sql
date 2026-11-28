-- =====================================================================
-- 09_performantie_teller.sql
-- Uit te voeren als MIVB, NA 07_triggers.sql, als script (F5)
-- Duurt een paar minuten (vooral het inladen van de dummydata).
--
-- Brengt de teller halte.aantal_favorieten echt iets op? Met een lege
-- favoriete_halte valt er niets te meten, dus maken we eerst dummydata:
-- 20.000 testgebruikers met elk ongeveer 20 favorieten (± 400.000 rijen).
-- Sommige haltes zijn veel populairder dan andere, zoals in het echt.
-- De dummydata hangt af van de ids, dus het aantal favorieten kan per
-- uitvoering een klein beetje verschillen (bv. 470.352 of 470.362).
--
-- Daarna meten we twee dingen:
--   1. De prijs: hoe lang duurt het inladen van de favorieten zonder en
--      met de trigger? (Net als een index is een trigger niet gratis.)
--   2. De winst: de 10 populairste haltes opvragen
--      A. door te tellen in favoriete_halte (COUNT(*) ... GROUP BY)
--      B. door gewoon halte.aantal_favorieten te lezen
--      Telkens met EXPLAIN PLAN en een tijdsmeting, zoals in test 04.
--
-- Op het einde verdwijnen alle dummygebruikers en hun favorieten weer,
-- en staat de teller terug juist.
-- =====================================================================

SET SERVEROUTPUT ON

-- ---------------------------------------------------------------------
-- 0. Opruimen van een vorige keer (als het script halverwege stopte)
--    De trigger zetten we even uit: zonder trigger gaat het wissen veel
--    sneller. Daarna zetten we de teller in één keer weer juist.
-- ---------------------------------------------------------------------
ALTER TRIGGER trg_favoriet_teller DISABLE;
DELETE FROM gebruiker WHERE email LIKE 'dummy%@test.be';
ALTER TRIGGER trg_favoriet_teller ENABLE;
UPDATE halte h
SET    h.aantal_favorieten = (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id);
COMMIT;

-- ---------------------------------------------------------------------
-- 1. 20.000 dummygebruikers
--    CONNECT BY LEVEL maakt 20.000 rijen; het id vult de identity-kolom
--    zelf in.
-- ---------------------------------------------------------------------
INSERT INTO gebruiker (email, naam)
SELECT 'dummy' || LEVEL || '@test.be', 'Dummy ' || LEVEL
FROM   dual
CONNECT BY LEVEL <= 20000;
COMMIT;

-- ---------------------------------------------------------------------
-- Hulpprocedure: de dummyfavorieten toevoegen en meten hoe lang dat duurt
--   * Elke dummygebruiker kiest 25 keer een halte (perrons, locatietype 0).
--   * ORA_HASH geeft een "willekeurig" getal op basis van het id. De ids
--     zijn bij elke uitvoering anders (de identity telt door), dus de data
--     verschilt een klein beetje, maar het beeld blijft hetzelfde.
--   * POWER(..., 3) duwt de keuzes naar de eerste haltes: die worden
--     populair, de rest minder. Zo lijkt het op echt gebruik.
--   * DISTINCT: kiest iemand twee keer dezelfde halte, dan telt dat maar
--     één keer (anders zou de primaire sleutel klagen).
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE voeg_dummyfavorieten_toe (p_situatie IN VARCHAR2) IS
  v_start PLS_INTEGER;
BEGIN
  v_start := DBMS_UTILITY.GET_TIME;

  INSERT INTO favoriete_halte (gebruiker_id, halte_id)
  WITH h AS (SELECT halte_id, ROW_NUMBER() OVER (ORDER BY halte_id) AS nr
             FROM   halte
             WHERE  locatietype = 0),
       keuze AS (SELECT g.gebruiker_id,
                        1 + TRUNC((SELECT COUNT(*) FROM h)
                                  * POWER(ORA_HASH(g.gebruiker_id || '-' || k.j, 999999) / 1000000, 3)) AS nr
                 FROM   gebruiker g
                 CROSS JOIN (SELECT LEVEL AS j FROM dual CONNECT BY LEVEL <= 25) k
                 WHERE  g.email LIKE 'dummy%@test.be')
  SELECT DISTINCT keuze.gebruiker_id, h.halte_id
  FROM   keuze
  JOIN   h ON h.nr = keuze.nr;

  DBMS_OUTPUT.PUT_LINE(p_situatie || ': ' || SQL%ROWCOUNT || ' favorieten in '
    || TO_CHAR((DBMS_UTILITY.GET_TIME - v_start) / 100, 'FM9990.00') || ' s');
END;
/

-- ---------------------------------------------------------------------
-- 2. De prijs van de trigger
--    Eerst zonder trigger (en daarna terugdraaien), dan met trigger.
--    Met trigger moet Oracle per favoriet ook nog een halte aanpassen,
--    dus verwachten we dat het trager is.
-- ---------------------------------------------------------------------
ALTER TRIGGER trg_favoriet_teller DISABLE;
EXEC voeg_dummyfavorieten_toe('Inladen ZONDER trigger')
ROLLBACK;
ALTER TRIGGER trg_favoriet_teller ENABLE;

EXEC voeg_dummyfavorieten_toe('Inladen MET trigger   ')
COMMIT;

-- Klopt de teller na 400.000 favorieten nog overal?
-- Verwacht: haltes_fout = 0.
SELECT COUNT(*) AS haltes_fout
FROM   halte h
WHERE  h.aantal_favorieten <> (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id);

-- Statistieken bijwerken, anders weet Oracle niet dat er nu zoveel
-- favorieten zijn en klopt het plan niet.
BEGIN
  DBMS_STATS.GATHER_TABLE_STATS(USER, 'FAVORIETE_HALTE');
  DBMS_STATS.GATHER_TABLE_STATS(USER, 'HALTE');
END;
/

-- ---------------------------------------------------------------------
-- 3. Beide manieren geven hetzelfde resultaat
--    Verwacht: twee keer dezelfde 10 haltes met dezelfde aantallen.
-- ---------------------------------------------------------------------
SELECT h.halte_id, h.naam_fr, COUNT(*) AS aantal
FROM   favoriete_halte f
JOIN   halte h ON h.halte_id = f.halte_id
GROUP  BY h.halte_id, h.naam_fr
ORDER  BY aantal DESC, h.halte_id
FETCH FIRST 10 ROWS ONLY;

SELECT halte_id, naam_fr, aantal_favorieten AS aantal
FROM   halte
ORDER  BY aantal_favorieten DESC, halte_id
FETCH FIRST 10 ROWS ONLY;

-- ---------------------------------------------------------------------
-- Hulpprocedure voor de tijdsmeting (zelfde aanpak als test 04)
--   * Stelt de vraag 50 keer, en doet dat twee rondes. Enkel de tweede
--     ronde telt: dan zit alles in het geheugen.
--   * p_manier begint met A (tellen) of B (teller lezen).
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE meet_populair (p_manier IN VARCHAR2) IS
  v_start PLS_INTEGER;
  v_rijen PLS_INTEGER;
BEGIN
  FOR ronde IN 1 .. 2 LOOP
    v_rijen := 0;
    v_start := DBMS_UTILITY.GET_TIME;

    FOR i IN 1 .. 50 LOOP
      IF p_manier LIKE 'A%' THEN
        FOR r IN (SELECT h.halte_id, h.naam_fr, COUNT(*) AS aantal
                  FROM   favoriete_halte f
                  JOIN   halte h ON h.halte_id = f.halte_id
                  GROUP  BY h.halte_id, h.naam_fr
                  ORDER  BY aantal DESC, h.halte_id
                  FETCH FIRST 10 ROWS ONLY) LOOP
          v_rijen := v_rijen + 1;
        END LOOP;
      ELSE
        FOR r IN (SELECT halte_id, naam_fr, aantal_favorieten
                  FROM   halte
                  ORDER  BY aantal_favorieten DESC, halte_id
                  FETCH FIRST 10 ROWS ONLY) LOOP
          v_rijen := v_rijen + 1;
        END LOOP;
      END IF;
    END LOOP;

    IF ronde = 2 THEN
      DBMS_OUTPUT.PUT_LINE(p_manier || ': '
        || TO_CHAR((DBMS_UTILITY.GET_TIME - v_start) / 100, 'FM9990.00')
        || ' s voor 50 keer de top 10 (' || v_rijen || ' rijen)');
    END IF;
  END LOOP;
END;
/

-- =====================================================================
-- A. Tellen in favoriete_halte
--    Verwacht: Oracle leest alle ± 400.000 favorieten (FULL SCAN op de
--    tabel of een index), telt per halte (HASH GROUP BY) en sorteert.
-- =====================================================================
EXPLAIN PLAN FOR
SELECT h.halte_id, h.naam_fr, COUNT(*) AS aantal
FROM   favoriete_halte f
JOIN   halte h ON h.halte_id = f.halte_id
GROUP  BY h.halte_id, h.naam_fr
ORDER  BY aantal DESC, h.halte_id
FETCH FIRST 10 ROWS ONLY;

SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +ROWS +COST'));

EXEC meet_populair('A. Tellen (COUNT + GROUP BY)      ')

-- =====================================================================
-- B. De teller lezen
--    Verwacht: enkel de tabel halte (een paar duizend rijen), geen
--    GROUP BY. Hoe meer favorieten, hoe groter het verschil met A,
--    want B hangt enkel af van het aantal haltes.
-- =====================================================================
EXPLAIN PLAN FOR
SELECT halte_id, naam_fr, aantal_favorieten
FROM   halte
ORDER  BY aantal_favorieten DESC, halte_id
FETCH FIRST 10 ROWS ONLY;

SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +ROWS +COST'));

EXEC meet_populair('B. Teller lezen (aantal_favorieten)')

-- ---------------------------------------------------------------------
-- 4. Opruimen
--    Dummygebruikers weg (hun favorieten gaan mee via ON DELETE CASCADE),
--    met de trigger even uit, en daarna de teller weer gelijkzetten.
--    De echte favorieten (als die er zijn) blijven gewoon staan.
-- ---------------------------------------------------------------------
ALTER TRIGGER trg_favoriet_teller DISABLE;
DELETE FROM gebruiker WHERE email LIKE 'dummy%@test.be';
ALTER TRIGGER trg_favoriet_teller ENABLE;
UPDATE halte h
SET    h.aantal_favorieten = (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id);
COMMIT;

BEGIN
  DBMS_STATS.GATHER_TABLE_STATS(USER, 'GEBRUIKER');
  DBMS_STATS.GATHER_TABLE_STATS(USER, 'FAVORIETE_HALTE');
  DBMS_STATS.GATHER_TABLE_STATS(USER, 'HALTE');
END;
/

DROP PROCEDURE voeg_dummyfavorieten_toe;
DROP PROCEDURE meet_populair;
