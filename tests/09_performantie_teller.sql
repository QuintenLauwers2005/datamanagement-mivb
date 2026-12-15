-- =====================================================================
-- 09_performantie_teller.sql
-- Uitvoeren als: MIVB, na 07_triggers.sql, als script (F5)
-- Duurt:         een paar minuten (vooral de dummydata inladen)
--
-- Vraag:  brengt de teller halte.aantal_favorieten iets op, tegenover
--         gewoon tellen met COUNT(*)?
-- Hoe:    eerst dummydata: 20.000 testgebruikers met ± 470.000 favorieten
--         (het precieze aantal verschilt een beetje per run). Dan meten:
--           1. De prijs: favorieten inladen zonder en met de trigger.
--           2. De winst: de 10 populairste haltes opvragen
--              A. door te tellen (COUNT(*) ... GROUP BY)
--              B. door halte.aantal_favorieten te lezen
-- Gemeten: lezen ± 100 keer sneller, inladen 1,3 à 3 keer trager.
-- Op het einde verdwijnt alle dummydata en klopt de teller weer.
-- =====================================================================

SET SERVEROUTPUT ON

-- ---------------------------------------------------------------------
-- 0. Opruimen van een vorige keer (als het script halverwege stopte)
--    ALTER TRIGGER ... DISABLE: trigger even uit, zo gaat het wissen veel
--    sneller. Daarna de teller in één keer gelijkzetten met COUNT(*).
-- ---------------------------------------------------------------------
ALTER TRIGGER trg_favoriet_teller DISABLE;
DELETE FROM gebruiker WHERE email LIKE 'dummy%@test.be';
ALTER TRIGGER trg_favoriet_teller ENABLE;
UPDATE halte h
SET    h.aantal_favorieten = (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id);
COMMIT;

-- ---------------------------------------------------------------------
-- 1. 20.000 dummygebruikers
--    CONNECT BY LEVEL <= 20000 maakt 20.000 rijen, LEVEL = 1, 2, 3 ...
--    'dummy' || LEVEL || '@test.be' plakt er een uniek e-mailadres van.
--    Het id vult de identity-kolom zelf in.
-- ---------------------------------------------------------------------
INSERT INTO gebruiker (email, naam)
SELECT 'dummy' || LEVEL || '@test.be', 'Dummy ' || LEVEL
FROM   dual
CONNECT BY LEVEL <= 20000;
COMMIT;

-- ---------------------------------------------------------------------
-- Hulpprocedure: dummyfavorieten toevoegen en meten hoe lang dat duurt
--   * h:     alle perrons (locatietype 0), genummerd 1, 2, 3 ... (ROW_NUMBER).
--   * keuze: elke dummygebruiker x 25 pogingen (CROSS JOIN met 25 rijen).
--            Per poging een "willekeurig" haltenummer:
--            - ORA_HASH(tekst, 999999) maakt van een tekst een getal tot
--              999999. / 1000000 maakt er een getal tussen 0 en 1 van.
--            - POWER(..., 3) duwt de keuzes naar de eerste haltes: die
--              worden populair, de rest minder, zoals in het echt.
--            - x het aantal haltes, + 1 = een haltenummer.
--   * DISTINCT: twee keer dezelfde halte telt maar één keer (anders weigert de PK).
--   * SQL%ROWCOUNT = hoeveel rijen de INSERT toevoegde.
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
--    Eerst zonder trigger (en terugdraaien met ROLLBACK), dan met trigger.
--    Met trigger doet Oracle per favoriet ook nog een UPDATE op halte,
--    dus verwacht: trager (gemeten 1,3 à 3 keer).
-- ---------------------------------------------------------------------
ALTER TRIGGER trg_favoriet_teller DISABLE;
EXEC voeg_dummyfavorieten_toe('Inladen ZONDER trigger')
ROLLBACK;
ALTER TRIGGER trg_favoriet_teller ENABLE;

EXEC voeg_dummyfavorieten_toe('Inladen MET trigger   ')
COMMIT;

-- Klopt de teller nog overal? (teller <> echte COUNT)
-- Verwacht: haltes_fout = 0.
SELECT COUNT(*) AS haltes_fout
FROM   halte h
WHERE  h.aantal_favorieten <> (SELECT COUNT(*) FROM favoriete_halte f WHERE f.halte_id = h.halte_id);

-- Statistieken bijwerken: anders weet Oracle niet dat er nu zoveel
-- favorieten zijn, en klopt het plan niet.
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
--   * De top 10 50 keer opvragen, in twee rondes; enkel de tweede telt.
--   * p_manier LIKE 'A%': tellen; anders (B): de teller lezen.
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
--    Verwacht: Oracle leest alle ± 470.000 favorieten (FULL SCAN),
--    telt per halte (HASH GROUP BY) en sorteert. Gemeten: 1,0 à 1,6 s.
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
--    Verwacht: enkel de tabel halte lezen (2.752 rijen), geen GROUP BY.
--    Gemeten: 0,00 à 0,01 s. Hoe meer favorieten, hoe groter het verschil,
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
--    met de trigger even uit, daarna de teller weer gelijkzetten.
--    Echte favorieten (als die er zijn) blijven staan.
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
