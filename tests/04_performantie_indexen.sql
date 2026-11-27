-- =====================================================================
-- 04_performantie_indexen.sql
-- Uit te voeren als MIVB, NA 05_indexen.sql, als script (F5)
-- Duurt een halve minuut tot een minuut (de meting zonder index is traag).
--
-- Hier bewijzen we dat de index uit 05 echt helpt. We meten de
-- belangrijkste vraag van de app ("wat vertrekt er hierna aan deze
-- halte?") in drie situaties:
--   A. zonder index
--   B. met een index op enkel halte_id
--   C. met de index op (halte_id, vertrek_sec), zoals in 05
--
-- Per situatie doen we twee dingen:
--   * EXPLAIN PLAN: toont hoe Oracle de query van plan is uit te voeren,
--     en hoeveel werk hij denkt dat het is (de "kost").
--   * Een tijdsmeting: dezelfde vraag voor 50 verschillende haltes.
--
-- Op het einde staat de index uit 05 er gewoon weer.
-- =====================================================================

-- Zorgt dat de tekst van DBMS_OUTPUT (de meetresultaten) getoond wordt
SET SERVEROUTPUT ON

-- ---------------------------------------------------------------------
-- Hulpprocedure voor de tijdsmeting (wordt op het einde weer verwijderd)
--   * Stelt de vraag voor 50 haltes: de 10 volgende vertrekken vanaf 8:00.
--   * Doet dat twee keer. De eerste ronde laadt de data in het geheugen,
--     enkel de tweede ronde wordt gemeten. Zo vergelijken we de indexen,
--     en niet het verschil tussen lezen van schijf en uit het geheugen.
--   * GET_TIME telt in honderdsten van een seconde, vandaar de / 100.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE meet_vertrekken (p_situatie IN VARCHAR2) IS
  v_start  PLS_INTEGER;
  v_rijen  PLS_INTEGER;
BEGIN
  FOR ronde IN 1 .. 2 LOOP
    v_rijen := 0;
    v_start := DBMS_UTILITY.GET_TIME;

    FOR h IN (SELECT halte_id FROM halte
              WHERE  locatietype = 0
              ORDER  BY halte_id
              FETCH FIRST 50 ROWS ONLY) LOOP
      FOR r IN (SELECT d.vertrek_sec, l.korte_naam, r.bestemming
                FROM   doortocht d
                JOIN   rit  r ON r.rit_id  = d.rit_id
                JOIN   lijn l ON l.lijn_id = r.lijn_id
                WHERE  d.halte_id = h.halte_id
                AND    d.vertrek_sec >= 8 * 3600
                ORDER  BY d.vertrek_sec
                FETCH FIRST 10 ROWS ONLY) LOOP
        v_rijen := v_rijen + 1;
      END LOOP;
    END LOOP;

    IF ronde = 2 THEN
      DBMS_OUTPUT.PUT_LINE(p_situatie || ': '
        || TO_CHAR((DBMS_UTILITY.GET_TIME - v_start) / 100, 'FM9990.00')
        || ' s voor 50 zoekopdrachten (' || v_rijen || ' rijen)');
    END IF;
  END LOOP;
END;
/

-- Startpunt: beide indexen op halte_id weghalen, zodat we bij nul beginnen
BEGIN
  FOR i IN (SELECT index_name FROM user_indexes
            WHERE index_name IN ('IDX_DOORTOCHT_HALTE', 'IDX_DOORTOCHT_HALTE_VERTREK')) LOOP
    EXECUTE IMMEDIATE 'DROP INDEX ' || i.index_name;
  END LOOP;
END;
/

-- =====================================================================
-- A. Zonder index
--    Verwacht in het plan: TABLE ACCESS FULL op DOORTOCHT. Oracle leest
--    dus alle 1,5 miljoen rijen voor elke vraag, en moet daarna nog
--    apart sorteren (SORT).
-- =====================================================================
EXPLAIN PLAN FOR
SELECT d.vertrek_sec, l.korte_naam, r.bestemming
FROM   doortocht d
JOIN   rit  r ON r.rit_id  = d.rit_id
JOIN   lijn l ON l.lijn_id = r.lijn_id
WHERE  d.halte_id = '0089'
AND    d.vertrek_sec >= 8 * 3600
ORDER  BY d.vertrek_sec
FETCH FIRST 10 ROWS ONLY;

SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +ROWS +COST'));

EXEC meet_vertrekken('A. Zonder index                 ')

-- =====================================================================
-- B. Index op enkel halte_id
--    Verwacht: INDEX RANGE SCAN. Al beter: Oracle vindt meteen de rijen
--    van de halte. Maar hij moet ze nog allemaal ophalen en sorteren op
--    tijd, ook al hebben we er maar 10 nodig.
-- =====================================================================
CREATE INDEX idx_doortocht_halte ON doortocht (halte_id);

EXPLAIN PLAN FOR
SELECT d.vertrek_sec, l.korte_naam, r.bestemming
FROM   doortocht d
JOIN   rit  r ON r.rit_id  = d.rit_id
JOIN   lijn l ON l.lijn_id = r.lijn_id
WHERE  d.halte_id = '0089'
AND    d.vertrek_sec >= 8 * 3600
ORDER  BY d.vertrek_sec
FETCH FIRST 10 ROWS ONLY;

SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +ROWS +COST'));

EXEC meet_vertrekken('B. Index op halte_id            ')

DROP INDEX idx_doortocht_halte;

-- =====================================================================
-- C. Index op (halte_id, vertrek_sec)
--    Verwacht: INDEX RANGE SCAN die meteen bij 8:00 begint en de rijen al
--    op volgorde teruggeeft. Geen sortering meer, en Oracle kan stoppen
--    na 10 rijen. Dit zou duidelijk de snelste moeten zijn.
-- =====================================================================
CREATE INDEX idx_doortocht_halte_vertrek ON doortocht (halte_id, vertrek_sec);

EXPLAIN PLAN FOR
SELECT d.vertrek_sec, l.korte_naam, r.bestemming
FROM   doortocht d
JOIN   rit  r ON r.rit_id  = d.rit_id
JOIN   lijn l ON l.lijn_id = r.lijn_id
WHERE  d.halte_id = '0089'
AND    d.vertrek_sec >= 8 * 3600
ORDER  BY d.vertrek_sec
FETCH FIRST 10 ROWS ONLY;

SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +ROWS +COST'));

EXEC meet_vertrekken('C. Index op (halte_id, vertrek_sec)')

-- =====================================================================
-- De prijs van een index: opslagruimte
-- Een index is niet gratis. Hier zie je hoeveel MB de tabel en de
-- indexen innemen.
-- =====================================================================
SELECT segment_name,
       segment_type,
       ROUND(bytes / 1024 / 1024, 1) AS mb
FROM   user_segments
WHERE  segment_name IN ('DOORTOCHT', 'PK_DOORTOCHT', 'IDX_DOORTOCHT_HALTE_VERTREK')
ORDER  BY segment_type DESC, segment_name;

-- Opruimen: de hulpprocedure was enkel voor deze test
DROP PROCEDURE meet_vertrekken;
