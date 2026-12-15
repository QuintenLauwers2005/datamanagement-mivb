-- =====================================================================
-- 04_performantie_indexen.sql
-- Uitvoeren als: MIVB, na 05_indexen.sql, als script (F5)
-- Duurt:         een halve tot een hele minuut (A zonder index is traag)
--
-- Wat:    bewijst dat de kernindex uit 05 helpt. De vraag van de app
--         ("de 10 volgende vertrekken aan deze halte vanaf 8:00") in 3 situaties:
--           A. zonder index
--           B. met een index op enkel halte_id
--           C. met de index op (halte_id, vertrek_sec), zoals in 05
--         Per situatie:
--           * EXPLAIN PLAN: hoe Oracle de query wil uitvoeren, en de "kost"
--             (geschat werk, geen tijd);
--           * een tijdsmeting voor 50 haltes.
-- Op het einde staat de index uit 05 er gewoon weer.
-- =====================================================================

-- Toon de tekst van DBMS_OUTPUT (de meetresultaten)
SET SERVEROUTPUT ON

-- ---------------------------------------------------------------------
-- Hulpprocedure voor de tijdsmeting (wordt op het einde verwijderd)
--   * Buitenste lus (h): de eerste 50 haltes.
--   * Binnenste lus (r): per halte de 10 volgende vertrekken vanaf 8:00
--     (FETCH FIRST 10 ROWS ONLY). v_rijen telt mee.
--   * Twee rondes: de eerste laadt de data in het geheugen, enkel de
--     tweede telt. Zo vergelijken we de indexen, niet schijf met geheugen.
--   * DBMS_UTILITY.GET_TIME telt in honderdsten van een seconde: / 100.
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

-- Startpunt: de indexen op halte_id weghalen (enkel als ze bestaan),
-- zodat we bij nul beginnen. De lus zoekt ze op in USER_INDEXES.
BEGIN
  FOR i IN (SELECT index_name FROM user_indexes
            WHERE index_name IN ('IDX_DOORTOCHT_HALTE', 'IDX_DOORTOCHT_HALTE_VERTREK')) LOOP
    EXECUTE IMMEDIATE 'DROP INDEX ' || i.index_name;
  END LOOP;
END;
/

-- =====================================================================
-- A. Zonder index
--    Verwacht: TABLE ACCESS FULL op DOORTOCHT (alle 1,5 miljoen rijen
--    lezen) en daarna sorteren. Gemeten: kost 2648, ± 1 s.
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

-- Toon het plan: BASIC = de stappen, +ROWS = geschatte rijen, +COST = kost
SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +ROWS +COST'));

EXEC meet_vertrekken('A. Zonder index                 ')

-- =====================================================================
-- B. Index op enkel halte_id
--    Verwacht: INDEX RANGE SCAN. Oracle vindt meteen de rijen van de halte,
--    maar moet ze nog allemaal (± 540) ophalen en sorteren op tijd.
--    Gemeten: kost 327, ± 0,09 s.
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
--    Verwacht: INDEX RANGE SCAN die bij 8:00 begint, de rijen al op
--    volgorde, en stopt na 10 rijen (WINDOW NOSORT STOPKEY).
--    Gemeten: kost 34, < 0,01 s.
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
-- De prijs van een index: opslagruimte (in MB, uit USER_SEGMENTS)
-- Gemeten: tabel 72 MB, kernindex 37 MB, pk_doortocht 56 MB.
-- =====================================================================
SELECT segment_name,
       segment_type,
       ROUND(bytes / 1024 / 1024, 1) AS mb
FROM   user_segments
WHERE  segment_name IN ('DOORTOCHT', 'PK_DOORTOCHT', 'IDX_DOORTOCHT_HALTE_VERTREK')
ORDER  BY segment_type DESC, segment_name;

-- Opruimen: de hulpprocedure was enkel voor deze test
DROP PROCEDURE meet_vertrekken;
